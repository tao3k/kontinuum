;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Gambit Lock-Free Cell Codec, FWHT/Dusa Bit-Packing, Seqlock Helpers,
;;; Epistemic Fault Prompt & Cache-Line-Padded CPU Stripes
;;; (`runtime/emmu-kv/gambit-emmu-slab-codec.ss`).
;;;
;;; Extracted from `gambit-emmu-slab.ss` (Vyzo `26.02` modularization, `100%`
;;; re-exported with zero `.o1` struct ABI change).

(import :std/control :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-current-processor-id))

(declare (not safe) (block))

(export
  +gambit-fixnum-bits+ +gambit-fixnum-limit+ +gambit-fixnum-mask+
  +fwht-tail-mask+
  +emmu-slab-cell-words+ +emmu-max-seqlock-retries+
  +emmu-probation-hits-required+ +emmu-default-trust-radius+
  +epistemic-fault-prompt-tag+
  emmu-slab-cell-base emmu-slab-cell-ref emmu-slab-cell-set!
  emmu-slab-fwht-hamming-inline
  mask-unboxed-lane
  dusa-pack-lanes dusa-unpack-lane
  fwht-pack-five-lanes fwht-hamming-five-lanes
  pad-u64-slots-cacheline seqlock-next-even %emmu-deopt-sentinel %next-pow2
  with-epistemic-fault-prompt epistemic-suspend-l2-fault!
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
