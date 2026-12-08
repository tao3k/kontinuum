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

(import :std/sync/atomic
        :std/sync/threads)

(export +gambit-fixnum-bits+
        +gambit-fixnum-limit+
        +gambit-fixnum-mask+
        +emmu-slab-cell-words+
        +emmu-max-seqlock-retries+
        +emmu-probation-hits-required+
        +emmu-default-trust-radius+
        mask-unboxed-lane
        dusa-pack-lanes
        dusa-unpack-lane
        fwht-pack-five-lanes
        fwht-hamming-five-lanes
        pad-u64-slots-cacheline
        seqlock-next-even
        %emmu-deopt-sentinel
        (struct-out gambit-emmu-slab)
        gambit-emmu-slab-create
        gambit-emmu-slab-cell-offset
        gambit-emmu-slab-pin-doorbell!
        gambit-emmu-slab-unpin-doorbell!
        gambit-emmu-slab-doorbell-pins
        gambit-emmu-slab-install-morphism!
        gambit-emmu-slab-revoke-morphism!
        gambit-emmu-slab-dispatch
        gambit-emmu-slab-lookup-tlb
        gambit-emmu-slab-record-counterexample!
        gambit-emmu-slab-record-clean-hit!
        gambit-emmu-slab-graduated?
        gambit-emmu-slab-trust-radius
        gambit-emmu-slab-stats)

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
;;   [12..15] reserved metadata (0)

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

(defstruct gambit-emmu-slab
  ((capacity       : :fixnum)
   (index-mask     : :fixnum)
   (pad-slots      : :fixnum)
   (cells-u64      : :u64vector)    ;; non-pointer `still` u64vector (`0` GC pointers)
   (seqlocks       : :vector)       ;; vector of atomic-fxbox (modulo-2^60 even parity)
   (dispatch-table : :vector)       ;; power-of-two flat table prefilled with `%emmu-deopt-sentinel`
   (doorbell-pins-box : :t)         ;; atomic-fxbox pinning `still` slab across GPU doorbells
   (l0-hits        : :t)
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
         (seqs (make-vector cap))
         (disp (make-vector cap %emmu-deopt-sentinel)))
    (let lp ((i 0))
      (when (fx< i cap)
        (vector-set! seqs i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    (make-gambit-emmu-slab cap (fx- cap 1) pad still-raw seqs disp
                           (make-atomic-fxbox 1)
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-atomic-fxbox 0)
                           (make-mutex 'gambit-emmu-slab))))

(def (gambit-emmu-slab-cell-offset (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (let ((idx (fxand slot s.index-mask)))
    (fx+ s.pad-slots (fx* idx +emmu-slab-cell-words+))))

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
                                         dusa-word: (dusa : :fixnum := 0))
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
        (u64vector-set! v (fx+ off 10) 0))))
  (void))

(def (gambit-emmu-slab-dispatch (s : gambit-emmu-slab) (slot : :fixnum) ctx)
  (let* ((idx  (fxand slot s.index-mask))
         (proc (vector-ref s.dispatch-table idx)))
    (proc ctx)))

;; Dual-Anchor L0 Morphism TLB probe with IRQ-enabled bounded Seqlock retry (`<= 8`).
;; Returns `(values 'l0-hit proc)` or `(values 'l2-fault #f)`.
(def (gambit-emmu-slab-lookup-tlb (s : gambit-emmu-slab) (slot : :fixnum)
                                  bisim-hash inv-mask domain-tag (query-fwht5 : :u64vector))
  (let* ((idx  (fxand slot s.index-mask))
         (off  (fx+ s.pad-slots (fx* idx +emmu-slab-cell-words+)))
         (v    s.cells-u64)
         (box  (vector-ref s.seqlocks idx))
         (bh   (mask-unboxed-lane bisim-hash))
         (im   (mask-unboxed-lane inv-mask))
         (dt   (mask-unboxed-lane domain-tag)))
    (let lp ((attempt 0))
      (if (fx>= attempt +emmu-max-seqlock-retries+)
        (begin
          (atomic-fxbox-fetch-add! s.deopt-count 1 (memory-order relaxed))
          (values 'l2-fault #f))
        (let ((s1 (atomic-fxbox-ref box (memory-order acquire))))
          (if (fx= (fxand s1 1) 1)
            (begin (thread-yield!) (lp (fx+ attempt 1)))
            (let* ((c-bh   (:- (u64vector-ref v off) :fixnum))
                   (c-im   (:- (u64vector-ref v (fx+ off 1)) :fixnum))
                   (c-dt   (:- (u64vector-ref v (fx+ off 2)) :fixnum))
                   (rad    (:- (u64vector-ref v (fx+ off 8)) :fixnum))
                   (dist   (fx+ (bit-count (fxxor (:- (u64vector-ref v (fx+ off 3)) :fixnum) (:- (u64vector-ref query-fwht5 0) :fixnum)))
                                (bit-count (fxxor (:- (u64vector-ref v (fx+ off 4)) :fixnum) (:- (u64vector-ref query-fwht5 1) :fixnum)))
                                (bit-count (fxxor (:- (u64vector-ref v (fx+ off 5)) :fixnum) (:- (u64vector-ref query-fwht5 2) :fixnum)))
                                (bit-count (fxxor (:- (u64vector-ref v (fx+ off 6)) :fixnum) (:- (u64vector-ref query-fwht5 3) :fixnum)))
                                (bit-count (fxxor (:- (u64vector-ref v (fx+ off 7)) :fixnum) (:- (u64vector-ref query-fwht5 4) :fixnum)))))
                   (proc   (vector-ref s.dispatch-table idx))
                   (s2     (atomic-fxbox-ref box (memory-order acquire))))
              (if (not (fx= s1 s2))
                (lp (fx+ attempt 1))
                (if (and (not (eq? proc %emmu-deopt-sentinel))
                         (fx= c-bh bh)
                         (fx= (fxand c-im im) im)
                         (fx= c-dt dt)
                         (fx<= dist rad))
                  (begin
                    (atomic-fxbox-fetch-add! s.l0-hits 1 (memory-order relaxed))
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

;; Probationary Upward Compilation: graduate strictly after `>= 3` consecutive clean hits.
(def (gambit-emmu-slab-record-clean-hit! (s : gambit-emmu-slab) (slot : :fixnum)) => :boolean
  (let* ((idx (fxand slot s.index-mask))
         (off (fx+ s.pad-slots (fx* idx +emmu-slab-cell-words+)))
         (v   s.cells-u64)
         (grad? #f))
    (%seqlock-write! s idx
      (lambda ()
        (let* ((was-grad (fx= (:- (u64vector-ref v (fx+ off 10)) :fixnum) 1))
               (hits     (fx+ (:- (u64vector-ref v (fx+ off 9)) :fixnum) 1)))
          (u64vector-set! v (fx+ off 9) hits)
          (when (and (not was-grad) (fx>= hits +emmu-probation-hits-required+))
            (u64vector-set! v (fx+ off 10) 1)
            (atomic-fxbox-fetch-add! s.graduations 1 (memory-order relaxed)))
          (set! grad? (fx= (:- (u64vector-ref v (fx+ off 10)) :fixnum) 1)))))
    grad?))

(def (gambit-emmu-slab-graduated? (s : gambit-emmu-slab) (slot : :fixnum)) => :boolean
  (let ((off (gambit-emmu-slab-cell-offset s slot)))
    (fx= (:- (u64vector-ref s.cells-u64 (fx+ off 10)) :fixnum) 1)))

(def (gambit-emmu-slab-trust-radius (s : gambit-emmu-slab) (slot : :fixnum)) => :fixnum
  (let ((off (gambit-emmu-slab-cell-offset s slot)))
    (:- (u64vector-ref s.cells-u64 (fx+ off 8)) :fixnum)))

(def (gambit-emmu-slab-stats (s : gambit-emmu-slab)) => :list
  `((capacity . ,s.capacity)
    (doorbell-pins . ,(atomic-fxbox-ref s.doorbell-pins-box (memory-order acquire)))
    (l0-hits . ,(atomic-fxbox-ref s.l0-hits (memory-order acquire)))
    (deopt-count . ,(atomic-fxbox-ref s.deopt-count (memory-order acquire)))
    (radius-shrinks . ,(atomic-fxbox-ref s.radius-shrinks (memory-order acquire)))
    (graduations . ,(atomic-fxbox-ref s.graduations (memory-order acquire)))))
