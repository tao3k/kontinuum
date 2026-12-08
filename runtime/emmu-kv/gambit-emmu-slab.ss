;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Gambit Zero-FFI EMMU Short-Circuit Substrate
;;; (`runtime/emmu-kv/gambit-emmu-slab.ss`, ADR-0191).
;;;
;;; Directly realizes `docs/designs/epistemic-mmu-short-circuit-architecture.org`,
;;; `dev/proofs/lean/GambitZeroFfiEmmuSlabSafety.lean`, and
;;; `dev/proofs/quint/gambit_zero_ffi_emmu_slab_spec.qnt`:
;;;   - Exact 60-bit unboxed Gambit fixnum ceiling (`< 2^60`, 0 Bignum boxing)
;;;     and 30-dimension 2-bit Dusa choice packing (`30 * 2 = 60`).
;;;   - Lossless 5-lane 256-bit FWHT (`4 * 60 + 1 * 16 = 256`) + Hamming distance.
;;;   - 128-byte cache-line header-compensated `still` `u64vector` slab
;;;     (`0` GC-scanned pointer words) with hardware-doorbell pin refcount.
;;;   - Modulo-`2^60` even-parity Seqlock via `:std/sync/atomic` with IRQ-enabled
;;;     bounded retry (`max-retries = 8`) preventing True-SMP STW-GC deadlocks.
;;;   - Power-of-two flat dispatch table prefilled with fail-closed
;;;     `%emmu-deopt-sentinel` (never `#f`, zero SIGSEGV) + Dual-Anchor
;;;     shrink-only FWHT trust radius & Probationary Upward Compilation (`N = 3`).

(import :std/control
        :std/sync/atomic
        :std/sync/threads)

(declare (not safe) (block))

(export +gambit-fixnum-bits+
        +gambit-fixnum-limit+
        +gambit-fixnum-mask+
        +emmu-slab-cell-words+
        +emmu-max-seqlock-retries+
        +emmu-probation-hits-required+
        +emmu-default-trust-radius+
        +epistemic-fault-prompt-tag+
        emmu-slab-cell-base
        emmu-slab-cell-ref
        emmu-slab-cell-set!
        emmu-slab-fwht-hamming-inline
        mask-unboxed-lane
        dusa-pack-lanes
        dusa-unpack-lane
        fwht-pack-five-lanes
        fwht-hamming-five-lanes
        pad-u64-slots-cacheline
        seqlock-next-even
        %emmu-deopt-sentinel
        with-epistemic-fault-prompt
        epistemic-suspend-l2-fault!
        (struct-out gambit-emmu-slab)
        gambit-emmu-slab-create
        gambit-emmu-slab-cell-offset
        gambit-emmu-slab-dir-put!
        gambit-emmu-slab-dir-clear!
        gambit-emmu-slab-dir-lookup
        gambit-emmu-slab-pin-doorbell!
        gambit-emmu-slab-unpin-doorbell!
        gambit-emmu-slab-doorbell-pins
        gambit-emmu-slab-install-morphism!
        gambit-emmu-slab-revoke-morphism!
        gambit-emmu-slab-dispatch
        gambit-emmu-slab-tail-dispatch
        gambit-emmu-slab-tail-cascade
        gambit-emmu-slab-lookup-tlb
        gambit-emmu-slab-lookup-proc-fast
        gambit-emmu-slab-record-counterexample!
        gambit-emmu-slab-record-clean-hit!
        gambit-emmu-slab-graduated?
        gambit-emmu-slab-trust-radius
        gambit-emmu-slab-cell-rule-id
        gambit-emmu-slab-cell-guard-ir
        gambit-emmu-slab-cell-choice-context
        gambit-emmu-slab-snapshot-words
        gambit-emmu-slab-hydrate-words!
        gambit-emmu-slab-stats
        make-padded-cpu-stripes
        padded-cpu-stripe-add!
        padded-cpu-stripe-inc!
        padded-cpu-stripe-sum)

(def +gambit-fixnum-bits+          60)
(def +gambit-fixnum-limit+         (arithmetic-shift 1 60))
(def +gambit-fixnum-mask+          (- +gambit-fixnum-limit+ 1))
(def +fwht-tail-mask+              #xFFFF)
(def +emmu-slab-cell-words+        16) ;; 16 * 8B = 128B per cognitive cell
(def +emmu-max-seqlock-retries+    8)
(def +emmu-probation-hits-required+ 3)
(def +emmu-default-trust-radius+   16)

;; Cell word layout (16 x 60-bit-safe u64 lanes per 128B cell):
;;   [0]  bisim-hash (60b)
;;   [1]  invariant-mask (60b)
;;   [2]  domain-tag (60b)
;;   [3]  fwht lane 0 (60b)
;;   [4]  fwht lane 1 (60b)
;;   [5]  fwht lane 2 (60b)
;;   [6]  fwht lane 3 (60b)
;;   [7]  fwht lane 4 (16b)
;;   [8]  trust-radius (60b)
;;   [9]  probation-clean-hits (60b)
;;   [10] graduated-flag (0 = probation, 1 = graduated)
;;   [11] dusa-choice-word (30 x 2b = 60b)
;;   [12] canonical rule-id (60b, ASLR-safe persistence handle)
;;   [13] canonical guard-ir-digest (60b, ASLR-safe persistence handle)
;;   [14] canonical choice-context (60b, EVA slot-index reconstruction)
;;   [15] reserved metadata (0)

;; ── Compile-Time Offset Addressing Macros (0 ns GC scan, register-native shift) ──
(defrules emmu-slab-cell-base ()
  ((_ pad idx)
   (##fx+ pad (##fxarithmetic-shift-left idx 4))))

(defrules emmu-slab-cell-ref ()
  ((_ vec base field-off)
   (##u64vector-ref vec (##fx+ base field-off))))

(defrules emmu-slab-cell-set! ()
  ((_ vec base field-off val)
   (##u64vector-set! vec (##fx+ base field-off) val)))

(defrules emmu-slab-fwht-hamming-inline ()
  ((_ vec base q5)
   (##fx+ (bit-count (##fxxor (emmu-slab-cell-ref vec base 3) (##u64vector-ref q5 0)))
          (bit-count (##fxxor (emmu-slab-cell-ref vec base 4) (##u64vector-ref q5 1)))
          (bit-count (##fxxor (emmu-slab-cell-ref vec base 5) (##u64vector-ref q5 2)))
          (bit-count (##fxxor (emmu-slab-cell-ref vec base 6) (##u64vector-ref q5 3)))
          (bit-count (##fxxor (emmu-slab-cell-ref vec base 7) (##u64vector-ref q5 4))))))

;; ── SRFI-226 Native Delimited-Continuation Epistemic Fault Prompt ──
(def +epistemic-fault-prompt-tag+
  (make-continuation-prompt-tag 'epistemic-l2-fault))

(def (with-epistemic-fault-prompt thunk on-fault)
  (call-with-continuation-prompt
    thunk
    +epistemic-fault-prompt-tag+
    on-fault))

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
      ;; Convert 32 bytes (256 bits LE) into exact 4x60b + 1x16b unboxed lanes.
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

;; Fail-closed flat dispatch sentinel (NEVER `#f`, 0 SIGSEGV on revoked slots).
(def (%emmu-deopt-sentinel ctx)
  (values 'deopt ctx))

(def (%next-pow2 (n : :fixnum)) => :fixnum
  (let lp ((p 1))
    (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

(def +emmu-counter-stripes+ 16)
(def +emmu-counter-stripe-mask+ 15)

;; Allocate 16 `atomic-fxbox` counters physically separated by 128-byte `still`
;; padding slabs so each Apple Silicon M-series CPU core updates its own
;; dedicated 128B cache line (`0` cross-core false sharing, `0` FFI).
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
  (let ((idx (##fxand (processor-id (current-processor)) +emmu-counter-stripe-mask+)))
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
  ((capacity       : :fixnum)
   (index-mask     : :fixnum)
   (pad-slots      : :fixnum)
   (cells-u64      : :u64vector)    ;; non-pointer `still` u64vector (`0` GC pointers)
   (dir-mask       : :fixnum)       ;; open-addressed flat still directory mask (`2*cap - 1`)
   (dir-keys       : :u64vector)    ;; non-pointer `still` u64vector (`0` = empty, `key | 1`)
   (dir-slots      : :s32vector)    ;; non-pointer `still` s32vector (`-1` = empty)
   (dir-seqlock    : :t)            ;; SRFI-230 atomic-fxbox for lock-free directory reads
   (seqlocks       : :vector)       ;; vector of atomic-fxbox (modulo-2^60 even parity)
   (dispatch-table : :vector)       ;; power-of-two flat table prefilled with `%emmu-deopt-sentinel`
   (doorbell-pins-box : :t)         ;; atomic-fxbox pinning `still` slab across GPU doorbells
   (l0-hits        : :t)
   (l0-hit-stripes : :vector)       ;; 16-way 128B-separated Per-CPU hit counters
   (l0-hit-pads    : :vector)       ;; retained 128B `still` spacers preventing GC compaction
   (deopt-count    : :t)
   (radius-shrinks : :t)
   (graduations    : :t)
   (mu             : :t))
  final: #t)

(def (gambit-emmu-slab-create (want-cells : :fixnum := 256)) => gambit-emmu-slab
  (let* ((cap (fxmax 4 (%next-pow2 (fxmax 1 want-cells))))
         (pad (pad-u64-slots-cacheline 1)) ;; compensate 8B Gambit header -> 128B cache-line
         (raw (make-u64vector (fx+ pad (fx* cap +emmu-slab-cell-words+)) 0))
         (still-raw (##still-copy raw))
         (dcap (fxarithmetic-shift-left cap 1))
         (dkeys (##still-copy (make-u64vector dcap 0)))
         (dslots (##still-copy (make-s32vector dcap -1)))
         (seqs (make-vector cap))
         (disp (make-vector cap %emmu-deopt-sentinel))
         (sp-pair (make-padded-cpu-stripes)))
    (let lp ((i 0))
      (when (fx< i cap)
        (vector-set! seqs i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    (make-gambit-emmu-slab cap (fx- cap 1) pad still-raw
                           (fx- dcap 1) dkeys dslots (make-atomic-fxbox 0)
                           seqs disp
                           (make-atomic-fxbox 1)
                           (make-atomic-fxbox 0)
                           (car sp-pair)
                           (cdr sp-pair)
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-mutex 'gambit-emmu-slab))))

(def (gambit-emmu-slab-cell-offset (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (let ((idx (##fxand slot s.index-mask)))
    (emmu-slab-cell-base s.pad-slots idx)))

(def (%dir-encode-key key) => :fixnum
  (##fxior (mask-unboxed-lane key) 1))

;; Flat `still` open-addressed EVA directory update (`0` heap hash-table, `0` GC pointers).
;; Returns `#t` if a new entry was inserted, `#f` if an existing key was updated.
(def (gambit-emmu-slab-dir-put! (s : gambit-emmu-slab) key (slot : :fixnum)) => :boolean
  (let* ((ekey  (%dir-encode-key key))
         (dmask s.dir-mask)
         (dkeys s.dir-keys)
         (dsl   s.dir-slots)
         (box   s.dir-seqlock)
         (added? #f))
    (with-lock s.mu
      (lambda ()
        (let* ((even (atomic-fxbox-ref box (memory-order acquire)))
               (odd  (##fxand (##fx+ even 1) +gambit-fixnum-mask+)))
          (atomic-fxbox-set! box odd (memory-order release))
          (try
            (let lp ((p 0) (idx (##fxand ekey dmask)))
              (when (##fx<= p dmask)
                (let ((k (##u64vector-ref dkeys idx)))
                  (cond
                    ((##fx= k 0)
                     (##u64vector-set! dkeys idx ekey)
                     (##s32vector-set! dsl idx slot)
                     (set! added? #t))
                    ((##fx= k ekey)
                     (##s32vector-set! dsl idx slot))
                    (else
                     (lp (##fx+ p 1) (##fxand (##fx+ idx 1) dmask)))))))
            (finally
              (atomic-fxbox-set! box (seqlock-next-even even) (memory-order release)))))))
    added?))

(def (gambit-emmu-slab-dir-clear! (s : gambit-emmu-slab)) => :void
  (let ((dkeys s.dir-keys)
        (dsl   s.dir-slots)
        (dcap  (##fx+ s.dir-mask 1))
        (box   s.dir-seqlock))
    (with-lock s.mu
      (lambda ()
        (let* ((even (atomic-fxbox-ref box (memory-order acquire)))
               (odd  (##fxand (##fx+ even 1) +gambit-fixnum-mask+)))
          (atomic-fxbox-set! box odd (memory-order release))
          (try
            (let lp ((i 0))
              (when (##fx< i dcap)
                (##u64vector-set! dkeys i 0)
                (##s32vector-set! dsl i -1)
                (lp (##fx+ i 1))))
            (finally
              (atomic-fxbox-set! box (seqlock-next-even even) (memory-order release))))))))
  (void))

;; Lock-free, zero-allocation L0 EVA directory lookup over flat `still` arrays.
;; Returns slot fixnum (`>= 0`) or `-1` on miss (`0` mutexes, `0` heap allocs).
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
            (begin (thread-yield!) (retry (##fx+ att 1)))
            (let lp ((p 0 :- :fixnum) (idx (##fxand ekey dmask) :- :fixnum)) => :fixnum
              (if (##fx> p dmask)
                -1
                (let ((k (##u64vector-ref dkeys idx)))
                  (cond
                    ((##fx= k 0)
                     (if (##fx= s1 (atomic-fxbox-ref box (memory-order acquire)))
                       -1
                       (retry (##fx+ att 1))))
                    ((##fx= k ekey)
                     (let ((sl (:- (##s32vector-ref dsl idx) :fixnum)))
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

(def (%seqlock-write! (s : gambit-emmu-slab) (idx : :fixnum) body-thunk)
  (let ((box (vector-ref s.seqlocks idx)))
    (with-lock s.mu
      (lambda ()
        (let* ((even (atomic-fxbox-ref box (memory-order acquire)))
               (odd  (fxand (fx+ even 1) +gambit-fixnum-mask+)))
          (atomic-fxbox-set! box odd (memory-order release))
          (try
            (body-thunk)
            (finally
              (atomic-fxbox-set! box (seqlock-next-even even) (memory-order release)))))))))

(def (gambit-emmu-slab-install-morphism! (s : gambit-emmu-slab) (slot : :fixnum)
                                         bisim-hash inv-mask domain-tag
                                         (fwht5 : :u64vector) morphism-proc
                                         trust-radius: (radius : :fixnum := +emmu-default-trust-radius+)
                                         dusa-word: (dusa : :fixnum := 0)
                                         rule-id: (rule-id : :fixnum := 0)
                                         guard-ir-digest: (guard-ir : :fixnum := 0)
                                         choice-context: (choice-ctx : :fixnum := 0))
  => :void
  (let* ((idx  (fxand slot s.index-mask))
         (off  (fx+ s.pad-slots (fx* idx +emmu-slab-cell-words+)))
         (v    s.cells-u64)
         (proc (if (procedure? morphism-proc) morphism-proc %emmu-deopt-sentinel))
         (rad  (fxmax 0 (fxmin radius +emmu-default-trust-radius+))))
    (%seqlock-write! s idx
      (lambda ()
        (u64vector-set! v off            (mask-unboxed-lane bisim-hash))
        (u64vector-set! v (fx+ off 1)    (mask-unboxed-lane inv-mask))
        (u64vector-set! v (fx+ off 2)    (mask-unboxed-lane domain-tag))
        (u64vector-set! v (fx+ off 3)    (mask-unboxed-lane (u64vector-ref fwht5 0)))
        (u64vector-set! v (fx+ off 4)    (mask-unboxed-lane (u64vector-ref fwht5 1)))
        (u64vector-set! v (fx+ off 5)    (mask-unboxed-lane (u64vector-ref fwht5 2)))
        (u64vector-set! v (fx+ off 6)    (mask-unboxed-lane (u64vector-ref fwht5 3)))
        (u64vector-set! v (fx+ off 7)    (bitwise-and (u64vector-ref fwht5 4) +fwht-tail-mask+))
        (u64vector-set! v (fx+ off 8)    rad)
        (u64vector-set! v (fx+ off 9)    0)
        (u64vector-set! v (fx+ off 10)   0)
        (u64vector-set! v (fx+ off 11)   (mask-unboxed-lane dusa))
        (u64vector-set! v (fx+ off 12)   (mask-unboxed-lane rule-id))
        (u64vector-set! v (fx+ off 13)   (mask-unboxed-lane guard-ir))
        (u64vector-set! v (fx+ off 14)   (mask-unboxed-lane choice-ctx))
        (u64vector-set! v (fx+ off 15)   0)
        (vector-set! s.dispatch-table idx proc))))
  (void))

;; Revocation ALWAYS installs `%emmu-deopt-sentinel` (NEVER `#f`, 0 SIGSEGV).
(def (gambit-emmu-slab-revoke-morphism! (s : gambit-emmu-slab) (slot : :fixnum)) => :void
  (let* ((idx (fxand slot s.index-mask))
         (off (fx+ s.pad-slots (fx* idx +emmu-slab-cell-words+)))
         (v   s.cells-u64))
    (%seqlock-write! s idx
      (lambda ()
        (vector-set! s.dispatch-table idx %emmu-deopt-sentinel)
        (u64vector-set! v off 0)
        (u64vector-set! v (fx+ off 9) 0)
        (u64vector-set! v (fx+ off 10) 0)
        (u64vector-set! v (fx+ off 12) 0)
        (u64vector-set! v (fx+ off 13) 0)
        (u64vector-set! v (fx+ off 14) 0))))
  (void))

(def (gambit-emmu-slab-dispatch (s : gambit-emmu-slab) (slot : :fixnum) ctx)
  (let* ((idx  (##fxand slot s.index-mask))
         (proc (##vector-ref s.dispatch-table idx)))
    (proc ctx)))

;; AOT register-native tail-call morphism dispatch with SRFI-226 L2 fault suspension.
;; If the slot holds `%emmu-deopt-sentinel`, suspends cleanly via `epistemic-suspend-l2-fault!`
;; so the Fault Elevator resolves the fault and resumes directly into `next-k`.
(def (gambit-emmu-slab-tail-dispatch (s : gambit-emmu-slab) (slot : :fixnum) ctx next-k)
  (let* ((idx  (##fxand slot s.index-mask))
         (proc (##vector-ref s.dispatch-table idx)))
    (if (eq? proc %emmu-deopt-sentinel)
      (next-k (epistemic-suspend-l2-fault! idx ctx))
      (next-k (proc ctx)))))

;; AOT tail-call cascaded morphism pipeline over an ordered list of L0 slab slots.
;; Executes in strict tail position with zero stack growth; suspends seamlessly on
;; any revoked/missing slot via SRFI-226 composable continuation.
(def (gambit-emmu-slab-tail-cascade (s : gambit-emmu-slab) (slots : :list) init-ctx)
  (let lp ((rem slots) (acc init-ctx))
    (if (null? rem)
      acc
      (let* ((idx  (##fxand (car rem) s.index-mask))
             (proc (##vector-ref s.dispatch-table idx)))
        (if (eq? proc %emmu-deopt-sentinel)
          (lp (cdr rem) (epistemic-suspend-l2-fault! idx acc))
          (lp (cdr rem) (proc acc)))))))

;; Dual-Anchor L0 Morphism TLB probe with compile-time offset macros & IRQ-enabled
;; bounded Seqlock retry (`<= 8`). Returns `(values 'l0-hit proc)` or `(values 'l2-fault #f)`.
(def (gambit-emmu-slab-lookup-tlb (s : gambit-emmu-slab) (slot : :fixnum)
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
        (begin
          (atomic-fxbox-fetch-add! s.deopt-count 1 (memory-order relaxed))
          (values 'l2-fault #f))
        (let ((s1 (atomic-fxbox-ref box (memory-order acquire))))
          (if (##fx= (##fxand s1 1) 1)
            (begin (thread-yield!) (lp (##fx+ attempt 1)))
            (let* ((c-bh   (emmu-slab-cell-ref v off 0))
                   (c-im   (emmu-slab-cell-ref v off 1))
                   (c-dt   (emmu-slab-cell-ref v off 2))
                   (rad    (emmu-slab-cell-ref v off 8))
                   (dist   (emmu-slab-fwht-hamming-inline v off query-fwht5))
                   (proc   (##vector-ref s.dispatch-table idx))
                   (s2     (atomic-fxbox-ref box (memory-order acquire))))
              (if (not (##fx= s1 s2))
                (lp (##fx+ attempt 1))
                (if (and (not (eq? proc %emmu-deopt-sentinel))
                         (##fx= c-bh bh)
                         (##fx= (##fxand c-im im) im)
                         (##fx= c-dt dt)
                         (##fx<= dist rad))
                  (begin
                    (padded-cpu-stripe-inc! s.l0-hit-stripes)
                    (values 'l0-hit proc))
                  (begin
                    (atomic-fxbox-fetch-add! s.deopt-count 1 (memory-order relaxed))
                    (values 'l2-fault #f)))))))))))

;; Monotonic shrink-only trust-radius calibration on counterexample (`R' = min R (delta - 1)`).
(def (gambit-emmu-slab-record-counterexample! (s : gambit-emmu-slab) (slot : :fixnum) (delta : :fixnum))
  => :fixnum
  (let* ((idx (fxand slot s.index-mask))
         (off (fx+ s.pad-slots (fx* idx +emmu-slab-cell-words+)))
         (v   s.cells-u64)
         (res 0))
    (%seqlock-write! s idx
      (lambda ()
        (let* ((cur (:- (u64vector-ref v (fx+ off 8)) :fixnum))
               (cap (if (fx> delta 0) (fx- delta 1) 0))
               (nxt (fxmin cur cap)))
          (when (fx< nxt cur)
            (u64vector-set! v (fx+ off 8) nxt)
            (atomic-fxbox-fetch-add! s.radius-shrinks 1 (memory-order relaxed)))
          (u64vector-set! v (fx+ off 9) 0)
          (u64vector-set! v (fx+ off 10) 0)
          (set! res nxt))))
    res))

;; Ceiling XXX (M22d): Zero-alloc single-return L0 TLB lookup for the hot path.
;; Returns the morphism closure directly on hit, or `#f` on miss (`0` values-tuple alloc).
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
            (begin (thread-yield!) (lp (##fx+ attempt 1)))
            (let* ((c-bh (emmu-slab-cell-ref v off 0))
                   (c-im (emmu-slab-cell-ref v off 1))
                   (c-dt (emmu-slab-cell-ref v off 2))
                   (rad  (emmu-slab-cell-ref v off 8))
                   (dist (emmu-slab-fwht-hamming-inline v off query-fwht5))
                   (proc (##vector-ref s.dispatch-table idx))
                   (s2   (atomic-fxbox-ref box (memory-order acquire))))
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
                  #f)))))))))

;; Probationary Upward Compilation: graduate strictly after `>= 3` consecutive clean hits.
;; Wave-13 / Ceiling XXX (M22d): Zero-mutex, zero-seqlock fast-exit once graduated (`0 B/op`).
(def (gambit-emmu-slab-record-clean-hit! (s : gambit-emmu-slab) (slot : :fixnum)) => :boolean
  (let* ((idx (##fxand slot s.index-mask))
         (off (emmu-slab-cell-base s.pad-slots idx))
         (v   s.cells-u64))
    (if (##fx= (emmu-slab-cell-ref v off 10) 1)
      #t
      (let ((grad? #f))
        (%seqlock-write! s idx
          (lambda ()
            (let* ((was-grad (fx= (:- (u64vector-ref v (fx+ off 10)) :fixnum) 1))
                   (hits     (fx+ (:- (u64vector-ref v (fx+ off 9)) :fixnum) 1)))
              (u64vector-set! v (fx+ off 9) hits)
              (when (and (not was-grad) (fx>= hits +emmu-probation-hits-required+))
                (u64vector-set! v (fx+ off 10) 1)
                (atomic-fxbox-fetch-add! s.graduations 1 (memory-order relaxed)))
              (set! grad? (fx= (:- (u64vector-ref v (fx+ off 10)) :fixnum) 1)))))
        grad?))))

(def (gambit-emmu-slab-graduated? (s : gambit-emmu-slab) (slot : :fixnum)) => :boolean
  (let ((off (gambit-emmu-slab-cell-offset s slot)))
    (fx= (:- (u64vector-ref s.cells-u64 (fx+ off 10)) :fixnum) 1)))

(def (gambit-emmu-slab-trust-radius (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (let ((off (gambit-emmu-slab-cell-offset s slot)))
    (:- (u64vector-ref s.cells-u64 (fx+ off 8)) :fixnum)))

(def (gambit-emmu-slab-cell-rule-id (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (let ((off (gambit-emmu-slab-cell-offset s slot)))
    (:- (u64vector-ref s.cells-u64 (fx+ off 12)) :fixnum)))

(def (gambit-emmu-slab-cell-guard-ir (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (let ((off (gambit-emmu-slab-cell-offset s slot)))
    (:- (u64vector-ref s.cells-u64 (fx+ off 13)) :fixnum)))

(def (gambit-emmu-slab-cell-choice-context (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (let ((off (gambit-emmu-slab-cell-offset s slot)))
    (:- (u64vector-ref s.cells-u64 (fx+ off 14)) :fixnum)))

;; Lock-consistent snapshot of all `capacity * 16` unboxed 60-bit cell words
;; (zero header padding, zero raw Gambit pointers — ASLR-safe for PackStore commit).
(def (gambit-emmu-slab-snapshot-words (s : gambit-emmu-slab)) => :u64vector
  (let* ((cap (gambit-emmu-slab-capacity s))
         (pad (gambit-emmu-slab-pad-slots s))
         (v   (gambit-emmu-slab-cells-u64 s))
         (n-w (fx* cap +emmu-slab-cell-words+))
         (out (make-u64vector n-w 0)))
    (with-lock s.mu
      (lambda ()
        (let lp ((i 0))
          (when (fx< i n-w)
            (##u64vector-set! out i (mask-unboxed-lane (##u64vector-ref v (fx+ pad i))))
            (lp (fx+ i 1))))))
    out))

;; Zero-copy verified bulk hydration into the immortal `still` `u64vector` slab
;; with canonical `(rule-id, guard-ir-digest)` closure re-binding (`REQ-EZPR-2`).
;; Returns `(values restored-cells rebound-closures sentinel-slots restored-entries)`
;; where `restored-entries` is a list of `(slot bisim-hash domain-tag choice-ctx)`.
(def (gambit-emmu-slab-hydrate-words! (s : gambit-emmu-slab)
                                      (src-words : :u64vector)
                                      (src-cap : :fixnum)
                                      (resolve-morphism #f))
  (let* ((cap   (gambit-emmu-slab-capacity s))
         (pad   (gambit-emmu-slab-pad-slots s))
         (v     (gambit-emmu-slab-cells-u64 s))
         (disp  (gambit-emmu-slab-dispatch-table s))
         (seqs  (gambit-emmu-slab-seqlocks s))
         (limit (fxmin cap (fxmin src-cap (fxquotient (##u64vector-length src-words) +emmu-slab-cell-words+))))
         (restored 0)
         (rebound  0)
         (sentinels 0)
         (entries '()))
    (with-lock s.mu
      (lambda ()
        ;; Clear all cells & dispatch slots fail-closed before bulk load.
        (let lp-clr ((slot 0))
          (when (fx< slot cap)
            (let* ((box (vector-ref seqs slot))
                   (even (atomic-fxbox-ref box (memory-order acquire)))
                   (odd  (fxand (fx+ even 1) +gambit-fixnum-mask+))
                   (off  (fx+ pad (fx* slot +emmu-slab-cell-words+))))
              (atomic-fxbox-set! box odd (memory-order release))
              (vector-set! disp slot %emmu-deopt-sentinel)
              (let lp-z ((w 0))
                (when (fx< w +emmu-slab-cell-words+)
                  (##u64vector-set! v (fx+ off w) 0)
                  (lp-z (fx+ w 1))))
              (atomic-fxbox-set! box (seqlock-next-even even) (memory-order release)))
            (lp-clr (fx+ slot 1))))
        ;; Bulk hydrate verified cells and re-bind canonical `(rule-id, guard-ir-digest)`.
        (let lp-load ((slot 0))
          (when (fx< slot limit)
            (let* ((box  (vector-ref seqs slot))
                   (even (atomic-fxbox-ref box (memory-order acquire)))
                   (odd  (fxand (fx+ even 1) +gambit-fixnum-mask+))
                   (soff (fx* slot +emmu-slab-cell-words+))
                   (doff (fx+ pad soff)))
              (atomic-fxbox-set! box odd (memory-order release))
              (let lp-cp ((w 0))
                (when (fx< w +emmu-slab-cell-words+)
                  (##u64vector-set! v (fx+ doff w)
                                    (mask-unboxed-lane (##u64vector-ref src-words (fx+ soff w))))
                  (lp-cp (fx+ w 1))))
              (let* ((bh       (:- (##u64vector-ref v doff) :fixnum))
                     (dt       (:- (##u64vector-ref v (fx+ doff 2)) :fixnum))
                     (rule-id  (:- (##u64vector-ref v (fx+ doff 12)) :fixnum))
                     (guard-ir (:- (##u64vector-ref v (fx+ doff 13)) :fixnum))
                     (ch-ctx   (:- (##u64vector-ref v (fx+ doff 14)) :fixnum)))
                (if (and (fx= bh 0) (fx= rule-id 0))
                  (vector-set! disp slot %emmu-deopt-sentinel)
                  (let* ((fn  (and (procedure? resolve-morphism)
                                   (resolve-morphism rule-id guard-ir)))
                         (ok? (procedure? fn)))
                    (set! restored (fx+ restored 1))
                    (if ok?
                      (begin
                        (vector-set! disp slot fn)
                        (set! rebound (fx+ rebound 1))
                        (set! entries (cons (list slot bh dt ch-ctx) entries)))
                      (begin
                        (vector-set! disp slot %emmu-deopt-sentinel)
                        (set! sentinels (fx+ sentinels 1)))))))
              (atomic-fxbox-set! box (seqlock-next-even even) (memory-order release)))
            (lp-load (fx+ slot 1))))))
    (values restored rebound sentinels (reverse entries))))

(def (gambit-emmu-slab-stats (s : gambit-emmu-slab)) => :list
  `((capacity . ,s.capacity)
    (doorbell-pins . ,(atomic-fxbox-ref s.doorbell-pins-box (memory-order acquire)))
    (l0-hits . ,(fx+ (atomic-fxbox-ref s.l0-hits (memory-order acquire))
                     (padded-cpu-stripe-sum s.l0-hit-stripes)))
    (deopt-count . ,(atomic-fxbox-ref s.deopt-count (memory-order acquire)))
    (radius-shrinks . ,(atomic-fxbox-ref s.radius-shrinks (memory-order acquire)))
    (graduations . ,(atomic-fxbox-ref s.graduations (memory-order acquire)))))
