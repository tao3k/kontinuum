;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT for Columnar Outward-Rounded FP16 Interval Pruner
;;; (`std/algorithms/interval-pruner.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/algorithms/interval-pruner)

(export interval-pruner-pure-pbt-test)

(def (%make-const-f32 n val)
  (let ((v (make-f32vector n val))) v))

(def interval-pruner-pure-pbt-test
  (test-suite "Std.Algorithms: interval-pruner outward-rounded FP16 & margin-safe certificate"

    (test-case "1. Create validation, eligibility fence, and sink/local prunability bounds"
      (check (interval-pruner-create 0 8) => #f)
      (check (interval-pruner-create 4 0) => #f)
      (check (interval-pruner-create 4 7) => #f)
      (check (interval-pruner-slab? (interval-pruner-create 4 8)) => #t)
      ;; Domain & 2-bit seqlock eligibility
      (check (interval-block-eligible? 7 7 0) => #t)
      (check (interval-block-eligible? 7 7 4) => #t)
      (check (interval-block-eligible? 0 0 0) => #f)
      (check (interval-block-eligible? 7 8 0) => #f)
      (check (interval-block-eligible? 7 7 1) => #f)
      (check (interval-block-eligible? 7 7 2) => #f)
      ;; Sink/local unconditional retention + strict `<` threshold
      (check (interval-block-prunable? 0 6 1 1 -500 0) => #f)
      (check (interval-block-prunable? 5 6 1 1 -500 0) => #f)
      (check (interval-block-prunable? 2 6 1 1 999 1000) => #t)
      (check (interval-block-prunable? 2 6 1 1 1000 1000) => #f)
      (check (interval-block-prunable? 2 6 1 1 1001 1000) => #f))

    (test-case "2. Outward FP16 rounding guarantees 0 false negatives across positive & negative query signs"
      (let* ((slab (interval-pruner-create 6 8))
             (k0   (make-f32vector 16 0.0))
             (k1   (make-f32vector 16 0.0))
             (k2   (make-f32vector 16 0.0))
             (k3   (make-f32vector 16 0.0))
             (k4   (make-f32vector 16 0.0))
             (k5   (make-f32vector 16 0.0))
             (q    (make-f32vector 8 0.0))
             (kept (make-u32vector 6 99))
             (st   (make-u32vector 5 0)))
        ;; Populate 2 tokens per block with distinct min/max across dims
        (do ((j 0 (fx+ j 1))) ((fx= j 8))
          ;; Block 0 (sink): tiny negative keys
          (f32vector-set! k0 j -2.0)
          (f32vector-set! k0 (fx+ 8 j) -1.5)
          ;; Block 1 (prunable low score): all keys around -1.0
          (f32vector-set! k1 j -1.25)
          (f32vector-set! k1 (fx+ 8 j) -0.75)
          ;; Block 2 (kept high score via sub-ULP value 1.0004883 > 1.0): outward round-up!
          (f32vector-set! k2 j 0.5)
          (f32vector-set! k2 (fx+ 8 j) 1.0004883)
          ;; Block 3 (wrong domain -> ineligible)
          (f32vector-set! k3 j 2.0)
          (f32vector-set! k3 (fx+ 8 j) 2.5)
          ;; Block 4 (dirty seqlock bit -> ineligible)
          (f32vector-set! k4 j 2.0)
          (f32vector-set! k4 (fx+ 8 j) 2.5)
          ;; Block 5 (local tail): negative keys, unconditionally kept
          (f32vector-set! k5 j -3.0)
          (f32vector-set! k5 (fx+ 8 j) -2.5)
          ;; Mixed-sign query tests both `q_j * kmin` and `q_j * kmax` branches
          (f32vector-set! q j (if (fx= (fxand j 1) 0) 1.0 -0.25)))
        ;; Build all 6 blocks
        (check (interval-pruner-build-block! slab 0 k0 2 9 0) => 1)
        (check (interval-pruner-build-block! slab 1 k1 2 9 0) => 1)
        (check (interval-pruner-build-block! slab 2 k2 2 9 0) => 1)
        (check (interval-pruner-build-block! slab 3 k3 2 10 0) => 1)
        (check (interval-pruner-build-block! slab 4 k4 2 9 1) => 1)
        (check (interval-pruner-build-block! slab 5 k5 2 9 0) => 1)
        ;; Verify outward-rounded f32 cache encloses exact input (kmin <= 0.5, kmax >= 1.0004883)
        (let ((base2 (fx* 2 8)))
          (check (fl<= (f32vector-ref (interval-pruner-slab-k-min-f32 slab) base2) 0.5) => #t)
          (check (fl>= (f32vector-ref (interval-pruner-slab-k-max-f32 slab) base2) 1.0004883) => #t))
        ;; Fail-closed build rejections (NaN, Inf, OOB, short keys, non-pos tokens)
        (let ((kbad (make-f32vector 8 1.0)))
          (f32vector-set! kbad 3 +nan.0)
          (check (interval-pruner-build-block! slab 0 kbad 1 9 0) => 0)
          (f32vector-set! kbad 3 +inf.0)
          (check (interval-pruner-build-block! slab 0 kbad 1 9 0) => 0))
        (check (interval-pruner-build-block! slab -1 k0 1 9 0) => 0)
        (check (interval-pruner-build-block! slab 6 k0 1 9 0) => 0)
        (check (interval-pruner-build-block! slab 0 k0 0 9 0) => 0)
        (check (interval-pruner-build-block! slab 0 (make-f32vector 4 1.0) 1 9 0) => 0)
        ;; Prune with threshold 0.0: sink(0) + kept(2) + local(5) kept; blk(1) pruned; blk(3,4) ineligible
        (check (interval-pruner-prune! slab q 6 9 1 1 0.0 kept st) => 1)
        (check (u32vector-ref st 0) => 6)  ;; scanned
        (check (u32vector-ref st 1) => 4)  ;; eligible (0,1,2,5)
        (check (u32vector-ref st 2) => 3)  ;; kept (0,2,5)
        (check (u32vector-ref st 3) => 1)  ;; pruned (1)
        (check (u32vector-ref st 4) => 2)  ;; sink-or-local (0,5)
        (check (u32vector-ref kept 0) => 0)
        (check (u32vector-ref kept 1) => 2)
        (check (u32vector-ref kept 2) => 5)
        ;; Also exercise strict `n-blocks < cap` (4 < 6)
        (check (interval-pruner-prune! slab q 4 9 1 1 0.0 kept st) => 1)
        (check (u32vector-ref st 0) => 4)
        ;; Fail-closed prune rejections (invalid args, NaN query, NaN threshold, short buffers)
        (check (interval-pruner-prune! slab q 0 9 1 1 0.0 kept st) => 0)
        (check (interval-pruner-prune! slab q 7 9 1 1 0.0 kept st) => 0)
        (check (interval-pruner-prune! slab q 6 0 1 1 0.0 kept st) => 0)
        (check (interval-pruner-prune! slab q 6 9 -1 1 0.0 kept st) => 0)
        (check (interval-pruner-prune! slab q 6 9 1 -1 0.0 kept st) => 0)
        (check (interval-pruner-prune! slab q 6 9 1 1 +nan.0 kept st) => 0)
        (check (interval-pruner-prune! slab (make-f32vector 4 0.0) 6 9 1 1 0.0 kept st) => 0)
        (let ((qnan (make-f32vector 8 1.0)))
          (f32vector-set! qnan 5 +nan.0)
          (check (interval-pruner-prune! slab qnan 6 9 1 1 0.0 kept st) => 0))
        (check (interval-pruner-prune! slab q 6 9 1 1 0.0 (make-u32vector 2 0) st) => 0)
        (check (interval-pruner-prune! slab q 6 9 1 1 0.0 kept (make-u32vector 3 0)) => 0)
        ;; Post-close fence rejects build & prune fail-closed
        (interval-pruner-close! slab)
        (check (interval-pruner-build-block! slab 0 k0 1 9 0) => 0)
        (check (interval-pruner-prune! slab q 6 9 1 1 0.0 kept st) => 0)))

    (test-case "3. Epistemic margin-safe attention certificate & POO prototype dispatch"
      ;; Strict `logit-top - logit-second > 2.0 * max-perturb` required for skip-safe
      (check (margin-safe-attention-certify 5.0 2.0 1.0) => 'skip-safe)
      (check (margin-safe-attention-certify 5.0 3.0 1.0) => 'audit-full-ulp)
      (check (margin-safe-attention-certify 5.0 3.5 1.0) => 'audit-full-ulp)
      (check (margin-safe-attention-certify 5.0 2.0 -0.1) => 'audit-full-ulp)
      (check (.@ IntervalBoundPruner. zero-ulp-exact?) => #t)
      (check ((.@ IntervalBoundPruner. certify-margin) 4.0 1.0 1.0) => 'skip-safe))))
