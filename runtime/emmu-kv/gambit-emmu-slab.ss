;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Gambit Zero-FFI EMMU Short-Circuit Substrate
;;; (`runtime/emmu-kv/gambit-emmu-slab.ss`, ADR-0191 / Ceiling XXXIX).
;;;
;;; Directly realizes:
;;;   - `docs/designs/epistemic-mmu-short-circuit-architecture.org`
;;;   - `docs/designs/emmu-seqlock-directory-and-atomic-hydrate-architecture.org`
;;;   - `dev/proofs/lean/EmmuSeqlockDirectoryAndAtomicHydrateSafety.lean`
;;;   - `dev/proofs/quint/emmu_seqlock_directory_atomic_hydrate_spec.qnt`
;;;
;;; Guarantees:
;;;   - Exact 60-bit unboxed Gambit fixnum ceiling (`< 2^60`, 0 Bignum boxing)
;;;     and 30-dimension 2-bit Dusa choice packing (`30 * 2 = 60`).
;;;   - Lossless 5-lane 256-bit FWHT (`4 * 60 + 1 * 16 = 256`) + Hamming distance.
;;;   - 128-byte cache-line header-compensated `still` `u64vector` slab (`0` GC pointers).
;;;   - Textbook ARM64-fenced even-parity Seqlocks via `:std/sync/atomic`
;;;     (`atomic-fence release` after odd publish; `atomic-fence acquire` before `s2`).
;;;   - Knuth Algorithm R tombstone-free backward-shift open-addressed flat `still`
;;;     directory with exact 1-to-1 live-slot bijection (`slot-dir-keys`, `dir-count-box`).
;;;   - Single-pass atomic slab+directory hydration (`hydrate-atomic-with-dir!`)
;;;     and exact-once probationary graduation (`record-clean-hit-ex!`).

(import :std/control :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-current-processor-id)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate call-with-completion-fifo-gate) (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-yield!))

(declare (not safe) (block))

(export +gambit-fixnum-bits+ +gambit-fixnum-limit+ +gambit-fixnum-mask+
        +emmu-slab-cell-words+ +emmu-max-seqlock-retries+
        +emmu-probation-hits-required+ +emmu-default-trust-radius+
        +epistemic-fault-prompt-tag+
        emmu-slab-cell-base emmu-slab-cell-ref emmu-slab-cell-set!
        emmu-slab-fwht-hamming-inline mask-unboxed-lane
        dusa-pack-lanes dusa-unpack-lane
        fwht-pack-five-lanes fwht-hamming-five-lanes
        pad-u64-slots-cacheline seqlock-next-even %emmu-deopt-sentinel
        with-epistemic-fault-prompt epistemic-suspend-l2-fault!
        (struct-out gambit-emmu-slab)
        gambit-emmu-slab-create gambit-emmu-slab-cell-offset
        gambit-emmu-slab-dir-put! gambit-emmu-slab-dir-delete!
        gambit-emmu-slab-dir-clear! gambit-emmu-slab-dir-lookup
        gambit-emmu-slab-dir-count
        gambit-emmu-slab-pin-doorbell! gambit-emmu-slab-unpin-doorbell!
        gambit-emmu-slab-doorbell-pins
        gambit-emmu-slab-install-morphism! gambit-emmu-slab-install-with-dir!
        gambit-emmu-slab-revoke-morphism! gambit-emmu-slab-revoke-with-dir!
        gambit-emmu-slab-dispatch gambit-emmu-slab-tail-dispatch
        gambit-emmu-slab-tail-cascade
        gambit-emmu-slab-lookup-tlb gambit-emmu-slab-lookup-proc-fast
        gambit-emmu-slab-record-counterexample!
        gambit-emmu-slab-record-clean-hit! gambit-emmu-slab-record-clean-hit-ex!
        gambit-emmu-slab-graduated? gambit-emmu-slab-trust-radius
        gambit-emmu-slab-cell-rule-id gambit-emmu-slab-cell-guard-ir
        gambit-emmu-slab-cell-choice-context
        gambit-emmu-slab-snapshot-words
        gambit-emmu-slab-hydrate-words! gambit-emmu-slab-hydrate-atomic-with-dir!
        gambit-emmu-slab-stats
        make-padded-cpu-stripes padded-cpu-stripe-add!
        padded-cpu-stripe-inc! padded-cpu-stripe-sum)

(def +gambit-fixnum-bits+           60)
(def +gambit-fixnum-limit+          (arithmetic-shift 1 60))
(def +gambit-fixnum-mask+           (- +gambit-fixnum-limit+ 1))
(def +fwht-tail-mask+               #xFFFF)
(def +emmu-slab-cell-words+         16) ;; 16 * 8B = 128B per cognitive cell
(def +emmu-max-seqlock-retries+     8)
(def +emmu-probation-hits-required+ 3)
(def +emmu-default-trust-radius+    16)

;; Cell word layout (16 x 60-bit-safe u64 lanes per 128B cell):
;;   [0] bisim-hash [1] invariant-mask [2] domain-tag [3..7] fwht5
;;   [8] trust-radius [9] probation-clean-hits [10] graduated-flag
;;   [11] dusa-choice-word [12] rule-id [13] guard-ir-digest [14] choice-context [15] rsv

(defrules emmu-slab-cell-base ()
  ((_ pad idx) (##fx+ pad (##fxarithmetic-shift-left idx 4))))

(defrules emmu-slab-cell-ref ()
  ((_ vec base field-off) (##u64vector-ref vec (##fx+ base field-off))))

(defrules emmu-slab-cell-set! ()
  ((_ vec base field-off val) (##u64vector-set! vec (##fx+ base field-off) val)))

(defrules emmu-slab-fwht-hamming-inline ()
  ((_ vec base q5)
   (##fx+ (bit-count (##fxxor (emmu-slab-cell-ref vec base 3) (##u64vector-ref q5 0)))
          (bit-count (##fxxor (emmu-slab-cell-ref vec base 4) (##u64vector-ref q5 1)))
          (bit-count (##fxxor (emmu-slab-cell-ref vec base 5) (##u64vector-ref q5 2)))
          (bit-count (##fxxor (emmu-slab-cell-ref vec base 6) (##u64vector-ref q5 3)))
          (bit-count (##fxxor (emmu-slab-cell-ref vec base 7) (##u64vector-ref q5 4))))))

(def +epistemic-fault-prompt-tag+
  (make-continuation-prompt-tag 'epistemic-l2-fault))

(def (with-epistemic-fault-prompt thunk on-fault)
  (call-with-continuation-prompt thunk +epistemic-fault-prompt-tag+ on-fault))

(def (epistemic-suspend-l2-fault! slot ctx)
  (call-with-one-shot-composable-continuation
    (lambda (resume-k)
      (abort-current-continuation +epistemic-fault-prompt-tag+
        (list 'l2-fault slot ctx resume-k)))
    +epistemic-fault-prompt-tag+))

(def (mask-unboxed-lane x) => :fixnum
  (:- (bitwise-and x +gambit-fixnum-mask+) :fixnum))

(def (dusa-pack-lanes (dims : :u8vector)) => :fixnum
  (let ((n (fxmin 30 (u8vector-length dims))))
    (let lp ((i 0) (acc 0))
      (if (fx>= i n)
        (:- acc :fixnum)
        (lp (fx+ i 1)
            (bitwise-ior acc (arithmetic-shift (fxand (u8vector-ref dims i) 3) (fx* i 2))))))))

(def (dusa-unpack-lane (word : :fixnum) (dim : :fixnum)) => :fixnum
  (if (or (fx< dim 0) (fx>= dim 30))
    0
    (fxand (fxarithmetic-shift-right word (fx* dim 2)) 3)))

(def (fwht-pack-five-lanes (sig32 : :u8vector)) => :u64vector
  (let ((out (make-u64vector 5 0)))
    (when (fx>= (u8vector-length sig32) 32)
      (let ((full
             (let lp ((i 31) (acc 0))
               (if (fx< i 0)
                 acc
                 (lp (fx- i 1) (bitwise-ior (arithmetic-shift acc 8) (u8vector-ref sig32 i)))))))
        (u64vector-set! out 0 (bitwise-and full +gambit-fixnum-mask+))
        (u64vector-set! out 1 (bitwise-and (arithmetic-shift full -60) +gambit-fixnum-mask+))
        (u64vector-set! out 2 (bitwise-and (arithmetic-shift full -120) +gambit-fixnum-mask+))
        (u64vector-set! out 3 (bitwise-and (arithmetic-shift full -180) +gambit-fixnum-mask+))
        (u64vector-set! out 4 (bitwise-and (arithmetic-shift full -240) +fwht-tail-mask+))))
    out))

(def (fwht-hamming-five-lanes (a5 : :u64vector) (b5 : :u64vector)) => :fixnum
  (fx+ (bit-count (fxxor (:- (u64vector-ref a5 0) :fixnum) (:- (u64vector-ref b5 0) :fixnum)))
       (bit-count (fxxor (:- (u64vector-ref a5 1) :fixnum) (:- (u64vector-ref b5 1) :fixnum)))
       (bit-count (fxxor (:- (u64vector-ref a5 2) :fixnum) (:- (u64vector-ref b5 2) :fixnum)))
       (bit-count (fxxor (:- (u64vector-ref a5 3) :fixnum) (:- (u64vector-ref b5 3) :fixnum)))
       (bit-count (fxxor (:- (u64vector-ref a5 4) :fixnum) (:- (u64vector-ref b5 4) :fixnum)))))

(def (pad-u64-slots-cacheline (base-words : :fixnum)) => :fixnum
  (fxremainder (fx- 16 (fxremainder base-words 16)) 16))

(def (seqlock-next-even (seq : :fixnum)) => :fixnum
  (:- (bitwise-and (fx+ seq 2) +gambit-fixnum-mask+) :fixnum))

(def (%emmu-deopt-sentinel ctx)
  (values 'deopt ctx))

(def (%next-pow2 (n : :fixnum)) => :fixnum
  (let lp ((p 1)) (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

(def +emmu-counter-stripes+ 16)
(def +emmu-counter-stripe-mask+ 15)

(def (make-padded-cpu-stripes)
  (let ((stripes (make-vector +emmu-counter-stripes+))
        (pads    (make-vector +emmu-counter-stripes+)))
    (let lp ((i 0))
      (when (fx< i +emmu-counter-stripes+)
        (vector-set! pads i (##still-copy (make-u64vector 16 0)))
        (vector-set! stripes i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    (cons stripes pads)))

(def (padded-cpu-stripe-add! (stripes : :vector) (delta : :fixnum)) => :void
  (let ((idx (##fxand (host-os-port-current-processor-id) +emmu-counter-stripe-mask+)))
    (atomic-fxbox-fetch-add! (##vector-ref stripes idx) delta (memory-order relaxed))
    (void)))

(def (padded-cpu-stripe-inc! (stripes : :vector)) => :void
  (padded-cpu-stripe-add! stripes 1))

(def (padded-cpu-stripe-sum (stripes : :vector)) => :fixnum
  (let lp ((i 0 :- :fixnum) (acc 0 :- :fixnum)) => :fixnum
    (if (##fx>= i +emmu-counter-stripes+)
      acc
      (lp (##fx+ i 1)
          (##fx+ acc (atomic-fxbox-ref (##vector-ref stripes i) (memory-order acquire)))))))

(defstruct gambit-emmu-slab
  ((capacity          : :fixnum)
   (index-mask        : :fixnum)
   (pad-slots         : :fixnum)
   (cells-u64         : :u64vector) ;; non-pointer `still` u64vector (`0` GC pointers)
   (dir-mask          : :fixnum)    ;; open-addressed flat still directory mask (`2*cap - 1`)
   (dir-keys          : :u64vector) ;; non-pointer `still` u64vector (`0` = empty, `key | 1`)
   (dir-slots         : :s32vector) ;; non-pointer `still` s32vector (`-1` = empty)
   (slot-dir-keys     : :u64vector) ;; reverse map `slot -> ekey | 0` (exact 1-to-1 bijection)
   (dir-count-box     : :t)         ;; SRFI-230 atomic-fxbox live directory occupancy
   (dir-seqlock       : :t)         ;; SRFI-230 atomic-fxbox for ARM64-fenced dir reads
   (seqlocks          : :vector)    ;; per-slot atomic-fxbox seqlocks
   (dispatch-table    : :vector)    ;; flat dispatch table prefilled with `%emmu-deopt-sentinel`
   (doorbell-pins-box : :t)
   (l0-hits           : :t)
   (l0-hit-stripes    : :vector)
   (l0-hit-pads       : :vector)
   (deopt-count       : :t)
   (radius-shrinks    : :t)
   (graduations       : :t)
   (mu                : :t))
  final: #t)

(def (gambit-emmu-slab-create (want-cells : :fixnum := 256)) => gambit-emmu-slab
  (let* ((cap       (fxmax 4 (%next-pow2 (fxmax 1 want-cells))))
         (pad       (pad-u64-slots-cacheline 1))
         (still-raw (##still-copy (make-u64vector (fx+ pad (fx* cap +emmu-slab-cell-words+)) 0)))
         (dcap      (fxarithmetic-shift-left cap 1))
         (dkeys     (##still-copy (make-u64vector dcap 0)))
         (dslots    (##still-copy (make-s32vector dcap -1)))
         (skeys     (##still-copy (make-u64vector cap 0)))
         (seqs      (make-vector cap))
         (disp      (make-vector cap %emmu-deopt-sentinel))
         (sp-pair   (make-padded-cpu-stripes)))
    (let lp ((i 0))
      (when (fx< i cap)
        (vector-set! seqs i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    (make-gambit-emmu-slab cap (fx- cap 1) pad still-raw
                           (fx- dcap 1) dkeys dslots skeys
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                           seqs disp (make-atomic-fxbox 1)
                           (make-atomic-fxbox 0) (car sp-pair) (cdr sp-pair)
                           (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0) (make-completion-fifo-gate 'gambit-emmu-slab))))

(def (gambit-emmu-slab-cell-offset (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (emmu-slab-cell-base s.pad-slots (##fxand slot s.index-mask)))

(def (gambit-emmu-slab-dir-count (s : gambit-emmu-slab)) => :fixnum
  (atomic-fxbox-ref s.dir-count-box (memory-order acquire)))

(def (%dir-encode-key key) => :fixnum
  (##fxior (mask-unboxed-lane key) 1))

;; ── ARM64-Fenced Seqlock Writer Helpers (REQ-ESDH-1 / M38a) ──
;; Caller MUST hold `s.mu`. Publishes odd seq + `atomic-fence release` BEFORE
;; mutating payload words, then publishes next even seq with `release`.
(def (%with-seqlock-locked! box thunk)
  (let* ((even (atomic-fxbox-ref box (memory-order acquire)))
         (odd  (##fxand (##fx+ even 1) +gambit-fixnum-mask+)))
    (atomic-fxbox-set! box odd (memory-order release))
    (atomic-fence (memory-order release))
    (try
      (thunk)
      (finally
        (atomic-fxbox-set! box (seqlock-next-even even) (memory-order release))))))

(def (%seqlock-write! (s : gambit-emmu-slab) (idx : :fixnum) body-thunk)
  (let ((box (##vector-ref s.seqlocks idx)))
    (call-with-completion-fifo-gate s.mu (lambda () (%with-seqlock-locked! box body-thunk)))))

;; ── Knuth Algorithm R Tombstone-Free Backward-Shift Directory Ops (REQ-ESDH-2 / M38b) ──
;; All `*-locked!` helpers require caller to hold `s.mu` and an odd `dir-seqlock`.

(def (%dir-find-slot-locked (s : gambit-emmu-slab) (ekey : :fixnum)) => :fixnum
  (let ((dmask s.dir-mask) (dkeys s.dir-keys) (dsl s.dir-slots))
    (let lp ((p 0 :- :fixnum) (idx (##fxand ekey dmask) :- :fixnum)) => :fixnum
      (if (##fx> p dmask)
        -1
        (let ((k (:- (##u64vector-ref dkeys idx) :fixnum)))
          (cond
            ((##fx= k 0) -1)
            ((##fx= k ekey) (:- (##s32vector-ref dsl idx) :fixnum))
            (else (lp (##fx+ p 1) (##fxand (##fx+ idx 1) dmask)))))))))

(def (%dir-delete-key-locked! (s : gambit-emmu-slab) (ekey : :fixnum)) => :boolean
  (let* ((dmask s.dir-mask)
         (dkeys s.dir-keys)
         (dsl   s.dir-slots)
         (start
           (let find ((p 0 :- :fixnum) (idx (##fxand ekey dmask) :- :fixnum)) => :fixnum
             (if (##fx> p dmask)
               -1
               (let ((k (:- (##u64vector-ref dkeys idx) :fixnum)))
                 (cond
                   ((##fx= k 0) -1)
                   ((##fx= k ekey) idx)
                   (else (find (##fx+ p 1) (##fxand (##fx+ idx 1) dmask)))))))))
    (if (##fx< start 0)
      #f
      (begin
        (##u64vector-set! dkeys start 0)
        (##s32vector-set! dsl start -1)
        (let shift ((hole start :- :fixnum)
                    (cur  (##fxand (##fx+ start 1) dmask) :- :fixnum)
                    (step 0 :- :fixnum))
          (when (##fx< step dmask)
            (let ((ck (:- (##u64vector-ref dkeys cur) :fixnum)))
              (unless (##fx= ck 0)
                (let ((home (##fxand ck dmask)))
                  (if (##fx< (##fxand (##fx- hole home) dmask)
                             (##fxand (##fx- cur home) dmask))
                    (begin
                      (##u64vector-set! dkeys hole ck)
                      (##s32vector-set! dsl hole (##s32vector-ref dsl cur))
                      (##u64vector-set! dkeys cur 0)
                      (##s32vector-set! dsl cur -1)
                      (shift cur (##fxand (##fx+ cur 1) dmask) (##fx+ step 1)))
                    (shift hole (##fxand (##fx+ cur 1) dmask) (##fx+ step 1))))))))
        (let ((cur-cnt (atomic-fxbox-ref s.dir-count-box (memory-order acquire))))
          (when (##fx> cur-cnt 0)
            (atomic-fxbox-set! s.dir-count-box (##fx- cur-cnt 1) (memory-order release))))
        #t))))

(def (%dir-insert-locked! (s : gambit-emmu-slab) (ekey : :fixnum) (idx : :fixnum)) => :boolean
  (let* ((dmask s.dir-mask)
         (dkeys s.dir-keys)
         (dsl   s.dir-slots)
         (skeys s.slot-dir-keys)
         (old-k (:- (##u64vector-ref skeys idx) :fixnum)))
    ;; Evict any previous key bound to `idx` so overwriting a slot NEVER leaves a ghost key.
    (when (and (not (##fx= old-k 0)) (not (##fx= old-k ekey)))
      (%dir-delete-key-locked! s old-k))
    (let lp ((p 0 :- :fixnum) (di (##fxand ekey dmask) :- :fixnum)) => :boolean
      (if (##fx> p dmask)
        #f
        (let ((k (:- (##u64vector-ref dkeys di) :fixnum)))
          (cond
            ((##fx= k 0)
             (##u64vector-set! dkeys di ekey)
             (##s32vector-set! dsl di idx)
             (##u64vector-set! skeys idx ekey)
             (atomic-fxbox-fetch-add! s.dir-count-box 1 (memory-order release))
             #t)
            ((##fx= k ekey)
             (let ((prev-sl (:- (##s32vector-ref dsl di) :fixnum)))
               (when (and (##fx>= prev-sl 0) (not (##fx= prev-sl idx)))
                 (##u64vector-set! skeys prev-sl 0)))
             (##s32vector-set! dsl di idx)
             (##u64vector-set! skeys idx ekey)
             #f)
            (else
             (lp (##fx+ p 1) (##fxand (##fx+ di 1) dmask)))))))))

(def (%dir-clear-locked! (s : gambit-emmu-slab)) => :void
  (let ((dkeys s.dir-keys) (dsl s.dir-slots) (skeys s.slot-dir-keys)
        (dcap (##fx+ s.dir-mask 1)) (cap s.capacity))
    (let lp ((i 0))
      (when (##fx< i dcap)
        (##u64vector-set! dkeys i 0)
        (##s32vector-set! dsl i -1)
        (lp (##fx+ i 1))))
    (let lp2 ((j 0))
      (when (##fx< j cap)
        (##u64vector-set! skeys j 0)
        (lp2 (##fx+ j 1))))
    (atomic-fxbox-set! s.dir-count-box 0 (memory-order release))
    (void)))

(def (gambit-emmu-slab-dir-put! (s : gambit-emmu-slab) key (slot : :fixnum)) => :boolean
  (let ((ekey (%dir-encode-key key))
        (idx  (##fxand slot s.index-mask))
        (added? #f))
    (call-with-completion-fifo-gate s.mu
      (lambda ()
        (%with-seqlock-locked! s.dir-seqlock
          (lambda () (set! added? (%dir-insert-locked! s ekey idx))))))
    added?))

(def (gambit-emmu-slab-dir-delete! (s : gambit-emmu-slab) key) => :boolean
  (let ((ekey (%dir-encode-key key))
        (removed? #f))
    (call-with-completion-fifo-gate s.mu
      (lambda ()
        (%with-seqlock-locked! s.dir-seqlock
          (lambda ()
            (let ((sl (%dir-find-slot-locked s ekey)))
              (when (##fx>= sl 0)
                (##u64vector-set! s.slot-dir-keys (##fxand sl s.index-mask) 0))
              (set! removed? (%dir-delete-key-locked! s ekey)))))))
    removed?))

(def (gambit-emmu-slab-dir-clear! (s : gambit-emmu-slab)) => :void
  (call-with-completion-fifo-gate s.mu
    (lambda () (%with-seqlock-locked! s.dir-seqlock (lambda () (%dir-clear-locked! s)))))
  (void))

;; Lock-free, zero-allocation, ARM64-fenced L0 EVA directory lookup (`0` mutex, `0` alloc).
(def (gambit-emmu-slab-dir-lookup (s : gambit-emmu-slab) key) => :fixnum
  (let* ((ekey  (%dir-encode-key key))
         (dmask s.dir-mask)
         (dkeys s.dir-keys)
         (dsl   s.dir-slots)
         (box   s.dir-seqlock))
    (let retry ((att 0 :- :fixnum)) => :fixnum
      (if (##fx>= att +emmu-max-seqlock-retries+)
        -1
        (let ((s1 (atomic-fxbox-ref box (memory-order acquire))))
          (if (##fx= (##fxand s1 1) 1)
            (begin (host-thread-yield!) (retry (##fx+ att 1)))
            (let lp ((p 0 :- :fixnum) (idx (##fxand ekey dmask) :- :fixnum)) => :fixnum
              (if (##fx> p dmask)
                (begin
                  (atomic-fence (memory-order acquire))
                  (if (##fx= s1 (atomic-fxbox-ref box (memory-order acquire)))
                    -1
                    (retry (##fx+ att 1))))
                (let ((k (:- (##u64vector-ref dkeys idx) :fixnum)))
                  (cond
                    ((##fx= k 0)
                     (atomic-fence (memory-order acquire))
                     (if (##fx= s1 (atomic-fxbox-ref box (memory-order acquire)))
                       -1
                       (retry (##fx+ att 1))))
                    ((##fx= k ekey)
                     (let ((sl (:- (##s32vector-ref dsl idx) :fixnum)))
                       (atomic-fence (memory-order acquire))
                       (if (##fx= s1 (atomic-fxbox-ref box (memory-order acquire)))
                         sl
                         (retry (##fx+ att 1)))))
                    (else
                     (lp (##fx+ p 1) (##fxand (##fx+ idx 1) dmask)))))))))))))

(def (gambit-emmu-slab-pin-doorbell! (s : gambit-emmu-slab)) => :fixnum
  (fx+ (atomic-fxbox-fetch-add! s.doorbell-pins-box 1 (memory-order acquire-release)) 1))

(def (gambit-emmu-slab-unpin-doorbell! (s : gambit-emmu-slab)) => :fixnum
  (let lp ()
    (let ((cur (atomic-fxbox-ref s.doorbell-pins-box (memory-order acquire))))
      (if (fx<= cur 1)
        cur
        (if (fx= (atomic-fxbox-compare-and-swap! s.doorbell-pins-box cur (fx- cur 1) (memory-order acquire-release)) cur)
          (fx- cur 1)
          (lp))))))

(def (gambit-emmu-slab-doorbell-pins (s : gambit-emmu-slab)) => :fixnum
  (atomic-fxbox-ref s.doorbell-pins-box (memory-order acquire)))

(def (%write-cell-locked! (s : gambit-emmu-slab) (idx : :fixnum)
                          bisim-hash inv-mask domain-tag (fwht5 : :u64vector)
                          proc (rad : :fixnum) dusa rule-id guard-ir choice-ctx)
  (let ((off (emmu-slab-cell-base s.pad-slots idx)) (v s.cells-u64))
    (%with-seqlock-locked! (##vector-ref s.seqlocks idx)
      (lambda ()
        (##u64vector-set! v off           (mask-unboxed-lane bisim-hash))
        (##u64vector-set! v (##fx+ off 1) (mask-unboxed-lane inv-mask))
        (##u64vector-set! v (##fx+ off 2) (mask-unboxed-lane domain-tag))
        (##u64vector-set! v (##fx+ off 3) (mask-unboxed-lane (##u64vector-ref fwht5 0)))
        (##u64vector-set! v (##fx+ off 4) (mask-unboxed-lane (##u64vector-ref fwht5 1)))
        (##u64vector-set! v (##fx+ off 5) (mask-unboxed-lane (##u64vector-ref fwht5 2)))
        (##u64vector-set! v (##fx+ off 6) (mask-unboxed-lane (##u64vector-ref fwht5 3)))
        (##u64vector-set! v (##fx+ off 7) (bitwise-and (##u64vector-ref fwht5 4) +fwht-tail-mask+))
        (##u64vector-set! v (##fx+ off 8) rad)
        (##u64vector-set! v (##fx+ off 9) 0)
        (##u64vector-set! v (##fx+ off 10) 0)
        (##u64vector-set! v (##fx+ off 11) (mask-unboxed-lane dusa))
        (##u64vector-set! v (##fx+ off 12) (mask-unboxed-lane rule-id))
        (##u64vector-set! v (##fx+ off 13) (mask-unboxed-lane guard-ir))
        (##u64vector-set! v (##fx+ off 14) (mask-unboxed-lane choice-ctx))
        (##u64vector-set! v (##fx+ off 15) 0)
        (##vector-set! s.dispatch-table idx proc)))))

(def (%revoke-cell-locked! (s : gambit-emmu-slab) (idx : :fixnum))
  (let ((off (emmu-slab-cell-base s.pad-slots idx)) (v s.cells-u64))
    (%with-seqlock-locked! (##vector-ref s.seqlocks idx)
      (lambda ()
        (##vector-set! s.dispatch-table idx %emmu-deopt-sentinel)
        (##u64vector-set! v off 0)
        (##u64vector-set! v (##fx+ off 9) 0)  (##u64vector-set! v (##fx+ off 10) 0)
        (##u64vector-set! v (##fx+ off 12) 0) (##u64vector-set! v (##fx+ off 13) 0)
        (##u64vector-set! v (##fx+ off 14) 0)))))

(def (gambit-emmu-slab-install-morphism! (s : gambit-emmu-slab) (slot : :fixnum)
                                         bisim-hash inv-mask domain-tag
                                         (fwht5 : :u64vector) morphism-proc
                                         trust-radius: (radius : :fixnum := +emmu-default-trust-radius+)
                                         dusa-word: (dusa : :fixnum := 0)
                                         rule-id: (rule-id : :fixnum := 0)
                                         guard-ir-digest: (guard-ir : :fixnum := 0)
                                         choice-context: (choice-ctx : :fixnum := 0))
  => :void
  (let ((idx  (fxand slot s.index-mask))
        (proc (if (procedure? morphism-proc) morphism-proc %emmu-deopt-sentinel))
        (rad  (fxmax 0 (fxmin radius +emmu-default-trust-radius+))))
    (call-with-completion-fifo-gate s.mu
      (lambda ()
        (%write-cell-locked! s idx bisim-hash inv-mask domain-tag fwht5 proc rad
                             dusa rule-id guard-ir choice-ctx))))
  (void))

;; Atomic fused cell install + tombstone-free directory update under ONE `s.mu` hold (`REQ-ESDH-2`).
;; Returns `#t` if directory count increased, `#f` if updated in-place.
(def (gambit-emmu-slab-install-with-dir! (s : gambit-emmu-slab) (slot : :fixnum) key
                                         bisim-hash inv-mask domain-tag
                                         (fwht5 : :u64vector) morphism-proc
                                         trust-radius: (radius : :fixnum := +emmu-default-trust-radius+)
                                         dusa-word: (dusa : :fixnum := 0)
                                         rule-id: (rule-id : :fixnum := 0)
                                         guard-ir-digest: (guard-ir : :fixnum := 0)
                                         choice-context: (choice-ctx : :fixnum := 0))
  => :boolean
  (let ((idx   (fxand slot s.index-mask))
        (ekey  (%dir-encode-key key))
        (proc  (if (procedure? morphism-proc) morphism-proc %emmu-deopt-sentinel))
        (rad   (fxmax 0 (fxmin radius +emmu-default-trust-radius+)))
        (added? #f))
    (call-with-completion-fifo-gate s.mu
      (lambda ()
        (%with-seqlock-locked! s.dir-seqlock
          (lambda ()
            ;; If `ekey` was bound to a different slot, revoke that prior slot cleanly for 1-to-1 bijection.
            (let ((prev-sl (%dir-find-slot-locked s ekey)))
              (when (and (##fx>= prev-sl 0) (not (##fx= prev-sl idx)))
                (##u64vector-set! s.slot-dir-keys prev-sl 0)
                (%revoke-cell-locked! s prev-sl)))
            (%write-cell-locked! s idx bisim-hash inv-mask domain-tag fwht5 proc rad
                                 dusa rule-id guard-ir choice-ctx)
            (set! added? (%dir-insert-locked! s ekey idx))))))
    added?))

;; Atomic fused cell revocation + Knuth backward-shift directory cleanup (`REQ-ESDH-2`).
;; Returns `#t` if a live directory key was removed for `slot`.
(def (gambit-emmu-slab-revoke-with-dir! (s : gambit-emmu-slab) (slot : :fixnum)) => :boolean
  (let ((idx (fxand slot s.index-mask))
        (removed? #f))
    (call-with-completion-fifo-gate s.mu
      (lambda ()
        (let ((ekey (:- (##u64vector-ref s.slot-dir-keys idx) :fixnum)))
          (if (not (##fx= ekey 0))
            (%with-seqlock-locked! s.dir-seqlock
              (lambda ()
                (##u64vector-set! s.slot-dir-keys idx 0)
                (set! removed? (%dir-delete-key-locked! s ekey))
                (%revoke-cell-locked! s idx)))
            (%revoke-cell-locked! s idx)))))
    removed?))

;; Revocation ALWAYS installs `%emmu-deopt-sentinel` and removes any bound directory ghost key.
(def (gambit-emmu-slab-revoke-morphism! (s : gambit-emmu-slab) (slot : :fixnum)) => :void
  (gambit-emmu-slab-revoke-with-dir! s slot)
  (void))

(def (gambit-emmu-slab-dispatch (s : gambit-emmu-slab) (slot : :fixnum) ctx)
  (let* ((idx  (##fxand slot s.index-mask))
         (proc (##vector-ref s.dispatch-table idx)))
    (proc ctx)))

(def (gambit-emmu-slab-tail-dispatch (s : gambit-emmu-slab) (slot : :fixnum) ctx next-k)
  (let* ((idx  (##fxand slot s.index-mask))
         (proc (##vector-ref s.dispatch-table idx)))
    (if (eq? proc %emmu-deopt-sentinel)
      (next-k (epistemic-suspend-l2-fault! idx ctx))
      (next-k (proc ctx)))))

(def (gambit-emmu-slab-tail-cascade (s : gambit-emmu-slab) (slots : :list) init-ctx)
  (let lp ((rem slots) (acc init-ctx))
    (if (null? rem)
      acc
      (let* ((idx  (##fxand (car rem) s.index-mask))
             (proc (##vector-ref s.dispatch-table idx)))
        (if (eq? proc %emmu-deopt-sentinel)
          (lp (cdr rem) (epistemic-suspend-l2-fault! idx acc))
          (lp (cdr rem) (proc acc)))))))

;; Dual-Anchor L0 Morphism TLB probe with textbook ARM64 acquire-fenced Seqlock (`REQ-ESDH-1`).
(def (gambit-emmu-slab-lookup-tlb (s : gambit-emmu-slab) (slot : :fixnum)
                                  bisim-hash inv-mask domain-tag (query-fwht5 : :u64vector))
  (let ((proc (gambit-emmu-slab-lookup-proc-fast s slot bisim-hash inv-mask domain-tag query-fwht5)))
    (if proc
      (values 'l0-hit proc)
      (begin
        (atomic-fxbox-fetch-add! s.deopt-count 1 (memory-order relaxed))
        (values 'l2-fault #f)))))

(def (gambit-emmu-slab-record-counterexample! (s : gambit-emmu-slab) (slot : :fixnum) (delta : :fixnum))
  => :fixnum
  (let* ((idx (fxand slot s.index-mask))
         (off (emmu-slab-cell-base s.pad-slots idx))
         (v   s.cells-u64)
         (res 0))
    (%seqlock-write! s idx
      (lambda ()
        (let* ((cur (:- (##u64vector-ref v (##fx+ off 8)) :fixnum))
               (cap (if (##fx> delta 0) (##fx- delta 1) 0))
               (nxt (##fxmin cur cap)))
          (when (##fx< nxt cur)
            (##u64vector-set! v (##fx+ off 8) nxt)
            (atomic-fxbox-fetch-add! s.radius-shrinks 1 (memory-order relaxed)))
          (##u64vector-set! v (##fx+ off 9) 0)
          (##u64vector-set! v (##fx+ off 10) 0)
          (set! res nxt))))
    res))

;; Zero-alloc single-return L0 TLB lookup with ARM64 acquire-fenced Seqlock (`REQ-ESDH-1`).
(def (gambit-emmu-slab-lookup-proc-fast (s : gambit-emmu-slab) (slot : :fixnum)
                                        bisim-hash inv-mask domain-tag (query-fwht5 : :u64vector))
  (let* ((idx  (##fxand slot s.index-mask))
         (off  (emmu-slab-cell-base s.pad-slots idx))
         (v    s.cells-u64)
         (box  (##vector-ref s.seqlocks idx))
         (bh   (mask-unboxed-lane bisim-hash))
         (im   (mask-unboxed-lane inv-mask))
         (dt   (mask-unboxed-lane domain-tag)))
    (let lp ((attempt 0))
      (if (##fx>= attempt +emmu-max-seqlock-retries+)
        #f
        (let ((s1 (atomic-fxbox-ref box (memory-order acquire))))
          (if (##fx= (##fxand s1 1) 1)
            (begin (host-thread-yield!) (lp (##fx+ attempt 1)))
            (let* ((c-bh (emmu-slab-cell-ref v off 0))
                   (c-im (emmu-slab-cell-ref v off 1))
                   (c-dt (emmu-slab-cell-ref v off 2))
                   (rad  (emmu-slab-cell-ref v off 8))
                   (dist (emmu-slab-fwht-hamming-inline v off query-fwht5))
                   (proc (##vector-ref s.dispatch-table idx)))
              (atomic-fence (memory-order acquire))
              (let ((s2 (atomic-fxbox-ref box (memory-order acquire))))
                (if (not (##fx= s1 s2))
                  (lp (##fx+ attempt 1))
                  (if (and (not (eq? proc %emmu-deopt-sentinel))
                           (##fx= c-bh bh)
                           (##fx= (##fxand c-im im) im)
                           (##fx= c-dt dt)
                           (##fx<= dist rad))
                    (begin
                      (padded-cpu-stripe-add! s.l0-hit-stripes 1)
                      proc)
                    #f))))))))))

;; Fast-exit ARM64 acquire-fenced graduated check (`0 B/op`, `0` mutex) with bounded retry.
(def (%slot-graduated-fenced? (s : gambit-emmu-slab) (idx : :fixnum)) => :boolean
  (let ((off (emmu-slab-cell-base s.pad-slots idx))
        (box (##vector-ref s.seqlocks idx)))
    (let lp ((att 0 :- :fixnum)) => :boolean
      (if (##fx>= att +emmu-max-seqlock-retries+)
        #f
        (let ((s1 (atomic-fxbox-ref box (memory-order acquire))))
          (if (##fx= (##fxand s1 1) 1)
            (begin (host-thread-yield!) (lp (##fx+ att 1)))
            (let ((g (##fx= (:- (emmu-slab-cell-ref s.cells-u64 off 10) :fixnum) 1)))
              (atomic-fence (memory-order acquire))
              (if (##fx= s1 (atomic-fxbox-ref box (memory-order acquire)))
                g
                (lp (##fx+ att 1))))))))))

;; Exact-once probationary graduation (`REQ-ESDH-4 / M38d`):
;; Returns `(values now-grad? transitioned-now?)` strictly for the single linearized Actor.
(def (gambit-emmu-slab-record-clean-hit-ex! (s : gambit-emmu-slab) (slot : :fixnum))
  (let* ((idx (##fxand slot s.index-mask))
         (off (emmu-slab-cell-base s.pad-slots idx))
         (v   s.cells-u64))
    (if (%slot-graduated-fenced? s idx)
      (values #t #f)
      (let ((grad? #f) (trans? #f))
        (call-with-completion-fifo-gate s.mu
          (lambda ()
            ;; Check `graduated` under `s.mu` BEFORE opening odd seqlock (zero spurious contention!).
            (if (##fx= (:- (##u64vector-ref v (##fx+ off 10)) :fixnum) 1)
              (set! grad? #t)
              (%with-seqlock-locked! (##vector-ref s.seqlocks idx)
                (lambda ()
                  (let ((hits (##fx+ (:- (##u64vector-ref v (##fx+ off 9)) :fixnum) 1)))
                    (##u64vector-set! v (##fx+ off 9) hits)
                    (when (##fx>= hits +emmu-probation-hits-required+)
                      (##u64vector-set! v (##fx+ off 10) 1)
                      (atomic-fxbox-fetch-add! s.graduations 1 (memory-order relaxed))
                      (set! grad? #t)
                      (set! trans? #t))))))))
        (values grad? trans?)))))

;; Backward-compatible single-return fast-exit (`0 B/op`, `0 GC` once graduated).
(def (gambit-emmu-slab-record-clean-hit! (s : gambit-emmu-slab) (slot : :fixnum)) => :boolean
  (let ((idx (##fxand slot s.index-mask)))
    (if (%slot-graduated-fenced? s idx)
      #t
      (let-values (((grad? _trans?) (gambit-emmu-slab-record-clean-hit-ex! s idx)))
        grad?))))

(def (gambit-emmu-slab-graduated? (s : gambit-emmu-slab) (slot : :fixnum)) => :boolean
  (%slot-graduated-fenced? s (##fxand slot s.index-mask)))

(def (gambit-emmu-slab-trust-radius (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (:- (u64vector-ref s.cells-u64 (fx+ (gambit-emmu-slab-cell-offset s slot) 8)) :fixnum))

(def (gambit-emmu-slab-cell-rule-id (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (:- (u64vector-ref s.cells-u64 (fx+ (gambit-emmu-slab-cell-offset s slot) 12)) :fixnum))

(def (gambit-emmu-slab-cell-guard-ir (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (:- (u64vector-ref s.cells-u64 (fx+ (gambit-emmu-slab-cell-offset s slot) 13)) :fixnum))

(def (gambit-emmu-slab-cell-choice-context (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (:- (u64vector-ref s.cells-u64 (fx+ (gambit-emmu-slab-cell-offset s slot) 14)) :fixnum))

;; Lock-consistent snapshot of all `capacity * 16` unboxed 60-bit cell words.
(def (gambit-emmu-slab-snapshot-words (s : gambit-emmu-slab)) => :u64vector
  (let* ((cap (gambit-emmu-slab-capacity s))
         (pad (gambit-emmu-slab-pad-slots s))
         (v   (gambit-emmu-slab-cells-u64 s))
         (n-w (fx* cap +emmu-slab-cell-words+))
         (out (make-u64vector n-w 0)))
    (call-with-completion-fifo-gate s.mu
      (lambda ()
        (let lp ((i 0))
          (when (fx< i n-w)
            (##u64vector-set! out i (mask-unboxed-lane (##u64vector-ref v (fx+ pad i))))
            (lp (fx+ i 1))))))
    out))

;; Single-pass per-slot ARM64-fenced hydration helper (`REQ-ESDH-3 / M38c`).
;; Caller MUST hold `s.mu`. Never exposes an intermediate all-zero empty-slab window!
(def (%hydrate-single-pass-locked! (s : gambit-emmu-slab) src-words (src-cap : :fixnum)
                                   resolve-morphism key-fn)
  (let* ((cap      s.capacity)
         (pad      s.pad-slots)
         (v        s.cells-u64)
         (disp     s.dispatch-table)
         (seqs     s.seqlocks)
         (limit    (if (u64vector? src-words)
                     (fxmin cap (fxmin src-cap (fxquotient (##u64vector-length src-words) +emmu-slab-cell-words+)))
                     0))
         (restored 0)
         (rebound  0)
         (sentinels 0)
         (entries  '()))
    (let lp-slot ((slot 0))
      (when (fx< slot cap)
        (let ((doff (emmu-slab-cell-base pad slot))
              (soff (fx* slot +emmu-slab-cell-words+)))
          (%with-seqlock-locked! (##vector-ref seqs slot)
            (lambda ()
              (if (fx< slot limit)
                (begin
                  (let lp-cp ((w 0))
                    (when (fx< w +emmu-slab-cell-words+)
                      (##u64vector-set! v (##fx+ doff w)
                                        (mask-unboxed-lane (##u64vector-ref src-words (##fx+ soff w))))
                      (lp-cp (##fx+ w 1))))
                  (let* ((bh       (:- (##u64vector-ref v doff) :fixnum))
                         (dt       (:- (##u64vector-ref v (##fx+ doff 2)) :fixnum))
                         (rule-id  (:- (##u64vector-ref v (##fx+ doff 12)) :fixnum))
                         (guard-ir (:- (##u64vector-ref v (##fx+ doff 13)) :fixnum))
                         (ch-ctx   (:- (##u64vector-ref v (##fx+ doff 14)) :fixnum)))
                    (if (and (##fx= bh 0) (##fx= rule-id 0))
                      (##vector-set! disp slot %emmu-deopt-sentinel)
                      (let* ((fn  (and (procedure? resolve-morphism)
                                       (resolve-morphism rule-id guard-ir)))
                             (ok? (procedure? fn)))
                        (set! restored (fx+ restored 1))
                        (if ok?
                          (begin
                            (##vector-set! disp slot fn)
                            (set! rebound (fx+ rebound 1))
                            (set! entries (cons (list slot bh dt ch-ctx) entries))
                            (when (procedure? key-fn)
                              (%dir-insert-locked! s (%dir-encode-key (key-fn bh dt ch-ctx)) slot)))
                          (begin
                            (##vector-set! disp slot %emmu-deopt-sentinel)
                            (set! sentinels (fx+ sentinels 1))))))))
                (begin
                  (##vector-set! disp slot %emmu-deopt-sentinel)
                  (let lp-z ((w 0))
                    (when (fx< w +emmu-slab-cell-words+)
                      (##u64vector-set! v (##fx+ doff w) 0)
                      (lp-z (##fx+ w 1)))))))))
        (lp-slot (fx+ slot 1))))
    (values restored rebound sentinels (reverse entries))))

;; Single-pass bulk hydration into the immortal `still` slab (`REQ-ESDH-3`).
(def (gambit-emmu-slab-hydrate-words! (s : gambit-emmu-slab)
                                      (src-words : :u64vector)
                                      (src-cap : :fixnum)
                                      (resolve-morphism #f))
  (call-with-completion-fifo-gate s.mu
    (lambda () (%hydrate-single-pass-locked! s src-words src-cap resolve-morphism #f))))

;; Atomic single-pass slab + directory hydration under ONE `s.mu` + ONE odd `dir-seqlock` (`REQ-ESDH-3`).
;; Concurrent readers NEVER see mixed old-directory/new-slab or half-populated directories!
(def (gambit-emmu-slab-hydrate-atomic-with-dir! (s : gambit-emmu-slab)
                                                src-words
                                                (src-cap : :fixnum)
                                                (resolve-morphism #f)
                                                (key-fn #f))
  (let ((r 0) (rb 0) (sn 0) (ent '()))
    (call-with-completion-fifo-gate s.mu
      (lambda ()
        (%with-seqlock-locked! s.dir-seqlock
          (lambda ()
            (%dir-clear-locked! s)
            (let-values (((res reb sent es)
                          (%hydrate-single-pass-locked! s src-words src-cap resolve-morphism key-fn)))
              (set! r res) (set! rb reb) (set! sn sent) (set! ent es))))))
    (values r rb sn ent)))

(def (gambit-emmu-slab-stats (s : gambit-emmu-slab)) => :list
  `((capacity . ,s.capacity)
    (dir-count . ,(gambit-emmu-slab-dir-count s))
    (doorbell-pins . ,(atomic-fxbox-ref s.doorbell-pins-box (memory-order acquire)))
    (l0-hits . ,(fx+ (atomic-fxbox-ref s.l0-hits (memory-order acquire))
                     (padded-cpu-stripe-sum s.l0-hit-stripes)))
    (deopt-count . ,(atomic-fxbox-ref s.deopt-count (memory-order acquire)))
    (radius-shrinks . ,(atomic-fxbox-ref s.radius-shrinks (memory-order acquire)))
    (graduations . ,(atomic-fxbox-ref s.graduations (memory-order acquire)))))
