;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT & Red-Team Witness Suite for Wave D17 Shift-Invariant Probability-Space
;;; GQA Group Aggregation (`'prob-sum` & `'prob-max`) and Direct Probability-Space
;;; Cross-Layer Water-Filling (`ShiftInvariantGqaAggregationSafety.lean`,
;;; Theorems 1-6 & `[RED-NEG 111..115]`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/pyramidal-index
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/thermodynamic-router
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/cross-layer-allocator
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/objects)

(export shift-invariant-gqa-aggregation-pbt-test)

(def (make-logit-monopoly-keys n-toks head-dim needle-blk)
  ;; Construct `n-toks` keys (stride 32):
  ;;   - Every token carries a huge baseline offset `k[d-1] = 8.0`, with Blocks 1 & 2
  ;;     nudged slightly to `8.2` (so a diffuse Head 1 along dim `d-1` produces huge
  ;;     raw logits `~16.0..16.4` across all blocks).
  ;;   - `needle-blk` carries Head 0's sharp needle along orthogonal slow dim `d-2` (`+5.0`).
  (let ((keys (make-f32vector (fx* n-toks head-dim) 0.0)))
    (do ((t 0 (fx+ t 1))) ((fx>= t n-toks) keys)
      (let ((off (fx* t head-dim))
            (blk (fxquotient t 32)))
        (f32vector-set! keys (fx+ off (fx- head-dim 1))
          (if (or (fx= blk 1) (fx= blk 2)) 8.2 8.0))
        (when (fx= blk needle-blk)
          (f32vector-set! keys (fx+ off (fx- head-dim 2)) 5.0))))))

(def (make-slow-query head-dim dim-idx val)
  (let ((q (make-f32vector head-dim 0.0)))
    (f32vector-set! q dim-idx val)
    q))

(def shift-invariant-gqa-aggregation-pbt-test
  (test-suite "Wave D17: Shift-Invariant Probability-Space GQA Aggregation"

    (test-case "[RED-NEG 111] Shift-invariant prob-sum & prob-max defeat cross-head logit-scale monopoly"
      (let* ((d 64)
             (n-toks 256) ;; 8 blocks of 32
             (needle-blk 3)
             (keys (make-logit-monopoly-keys n-toks d needle-blk))
             (idx  (ics-build-pyramidal-index keys n-toks d rope-theta: 10000.0))
             ;; Head 0: sharp needle on Block 3 (logit ~ 5.0 vs 0.0)
             (q0   (make-slow-query d (fx- d 2) 1.0))
             ;; Head 1: huge baseline offset +16.0 on all blocks, +16.4 on Blocks 1 & 2
             (q1   (make-slow-query d (fx- d 1) 2.0))
             (qgrp (list q0 q1))
             (scale 1.0)
             ;; Budget M = 3 (pins = {0, 7}, ONLY 1 free slot!)
             (rt-raw  (ics-pyramidal-stage-one-route-gqa
                        idx qgrp scale 3
                        score-mode: +ics-stage-one-score-hybrid-ucb+
                        gqa-agg-mode: +ics-gqa-agg-raw-max+))
             (rt-psum (ics-pyramidal-stage-one-route-gqa
                        idx qgrp scale 3
                        score-mode: +ics-stage-one-score-hybrid-ucb+
                        gqa-agg-mode: +ics-gqa-agg-prob-sum+))
             (rt-pmax (ics-pyramidal-stage-one-route-gqa
                        idx qgrp scale 3
                        score-mode: +ics-stage-one-score-hybrid-ucb+
                        gqa-agg-mode: +ics-gqa-agg-prob-max+))
             (c-raw  (ics-certify-gqa-group-thermodynamic-route idx keys qgrp scale rt-raw))
             (c-psum (ics-certify-gqa-group-thermodynamic-route idx keys qgrp scale rt-psum))
             (c-pmax (ics-certify-gqa-group-thermodynamic-route idx keys qgrp scale rt-pmax)))
        ;; Raw max is hijacked by Head 1's +16.4 baseline offset and STARVES Head 0!
        (check (not (memv needle-blk (ics-silicon-thermo-route-selected-leaves rt-raw))) => #t)
        (check (fl< (ics-gqa-group-thermo-cert-worst-retained-mass c-raw) 0.1) => #t)
        ;; BOTH shift-invariant prob-sum and prob-max defeat the monopoly and select Block 3!
        (check (and (memv needle-blk (ics-silicon-thermo-route-selected-leaves rt-psum)) #t) => #t)
        (check (and (memv needle-blk (ics-silicon-thermo-route-selected-leaves rt-pmax)) #t) => #t)
        (check (fl> (ics-gqa-group-thermo-cert-mean-retained-mass c-psum)
                    (ics-gqa-group-thermo-cert-mean-retained-mass c-raw)) => #t)
        (check (fl< (ics-gqa-group-thermo-cert-mean-l1-error-bound c-psum)
                    (ics-gqa-group-thermo-cert-mean-l1-error-bound c-raw)) => #t)
        (check (fl> (ics-gqa-group-thermo-cert-worst-retained-mass c-pmax)
                    (ics-gqa-group-thermo-cert-worst-retained-mass c-raw)) => #t)))

    (test-case "[RED-NEG 112] prob-sum exact normalization & prob-max/prob-sum sandwich bounds (PBT)"
      (let* ((d 64)
             (n-toks 256)
             (keys (make-f32vector (fx* n-toks d) 0.0)))
        ;; Deterministic pseudo-random keys across slow dims
        (do ((t 0 (fx+ t 1))) ((fx>= t n-toks))
          (let ((off (fx* t d)))
            (do ((j (fx- d 8) (fx+ j 1))) ((fx>= j d))
              (f32vector-set! keys (fx+ off j)
                (flsin (exact->inexact (fx+ (fx* t 13) (fx* j 7))))))))
        (let ((idx (ics-build-pyramidal-index keys n-toks d rope-theta: 10000.0)))
          (for-each
            (lambda (g)
              (let* ((qgrp (let loop ((h 0) (acc '()))
                             (if (fx>= h g)
                               (reverse acc)
                               (let ((q (make-f32vector d 0.0)))
                                 (do ((j (fx- d 8) (fx+ j 1))) ((fx>= j d))
                                   (f32vector-set! q j
                                     (fl* (exact->inexact (fx+ h 1))
                                          (flcos (exact->inexact (fx+ (fx* h 17) (fx* j 5)))))))
                                 (loop (fx+ h 1) (cons q acc))))))
                     (ps (ics-gqa-group-shift-invariant-leaf-scores
                           idx qgrp 0.25 agg-mode: +ics-gqa-agg-prob-sum+))
                     (pm (ics-gqa-group-shift-invariant-leaf-scores
                           idx qgrp 0.25 agg-mode: +ics-gqa-agg-prob-max+))
                     (n0 (f64vector-length ps))
                     (sum-ps 0.0))
                (do ((b 0 (fx+ b 1))) ((fx>= b n0))
                  (let ((s (f64vector-ref ps b))
                        (m (f64vector-ref pm b)))
                    (set! sum-ps (fl+ sum-ps s))
                    ;; Exact sandwich bounds: (1/G)*probMax <= probSum <= probMax <= 1.0
                    (check (fl>= s -1e-12) => #t)
                    (check (fl<= s (fl+ m 1e-12)) => #t)
                    (check (fl<= m (fl+ (fl* (exact->inexact g) s) 1e-12)) => #t)
                    (check (fl<= m 1.000000000001) => #t)))
                ;; Exact unit probability sum for prob-sum
                (check (fl< (flabs (fl- sum-ps 1.0)) 1e-9) => #t)))
            '(1 2 4 8)))))

    (test-case "[RED-NEG 113] 8-Head Gemma-4 Pareto complementarity: prob-max protects lone sharp head"
      (let* ((d 64)
             (n-toks 256) ;; 8 blocks
             (keys (make-f32vector (fx* n-toks d) 0.0)))
        ;; Block 2: lone sharp needle for Head 0 (dim d-2 = +8.0)
        ;; Block 4: mild shared affinity for Heads 1..7 (dim d-1 = +1.1)
        (do ((t 0 (fx+ t 1))) ((fx>= t n-toks))
          (let ((off (fx* t d))
                (blk (fxquotient t 32)))
            (when (fx= blk 2) (f32vector-set! keys (fx+ off (fx- d 2)) 8.0))
            (when (fx= blk 4) (f32vector-set! keys (fx+ off (fx- d 1)) 1.1))))
        (let* ((idx  (ics-build-pyramidal-index keys n-toks d rope-theta: 10000.0))
               (q0   (make-slow-query d (fx- d 2) 1.0))
               (qdif (make-slow-query d (fx- d 1) 1.0))
               (qgrp (list q0 qdif qdif qdif qdif qdif qdif qdif))
               (ps   (ics-gqa-group-shift-invariant-leaf-scores
                       idx qgrp 1.0 agg-mode: +ics-gqa-agg-prob-sum+))
               (pm   (ics-gqa-group-shift-invariant-leaf-scores
                       idx qgrp 1.0 agg-mode: +ics-gqa-agg-prob-max+)))
          ;; prob-max strictly ranks Head 0's lone sharp needle (Block 2) above Block 4!
          (check (fl> (f64vector-ref pm 2) (f64vector-ref pm 4)) => #t)
          ;; prob-sum weights all 8 heads equally (Block 4 carries 7 diffuse heads!)
          (check (fl> (f64vector-ref ps 4) (f64vector-ref ps 2)) => #t))))

    (test-case "[RED-NEG 114] Direct probability-space Water-Filling conserves M_total without double-softmax"
      ;; Layer 0: sharp probability distribution (Block 0 + Block 7 hold 0.98)
      ;; Layer 1: diffuse probability distribution (Blocks 0..7 uniform 0.125 each)
      (let* ((p0 (f64vector 0.50 0.003 0.003 0.003 0.003 0.004 0.004 0.48))
             (p1 (f64vector 0.125 0.125 0.125 0.125 0.125 0.125 0.125 0.125))
             (alloc (ics-allocate-cross-layer-waterfilling
                      (list p0 p1) 6 m-min: 2
                      pin-sink?: #t pin-recent?: #t
                      scores-are-probs?: #t)))
        (check (ics-cross-layer-allocation-admitted? alloc) => #t)
        (check (ics-cross-layer-allocation-allocated-sum alloc) => 6)
        (check (ics-cross-layer-allocation-layer-budgets alloc) => '(2 4)))
      ;; Randomized budget conservation sweep over direct probability vectors
      (do ((trial 1 (fx+ trial 1))) ((fx> trial 20))
        (let* ((nl (fx+ 2 (fxmodulo trial 5)))
               (n0 (fx+ 6 (fxmodulo (fx* trial 3) 10)))
               (pvecs (let loop ((l 0) (acc '()))
                        (if (fx>= l nl)
                          (reverse acc)
                          (let ((v (make-f64vector n0 0.0))
                                (z 0.0))
                            (do ((b 0 (fx+ b 1))) ((fx>= b n0))
                              (let ((w (fl+ 0.01 (flabs (flsin (exact->inexact (fx+ (fx* trial 11) (fx* l 7) (fx* b 5))))))))
                                (f64vector-set! v b w)
                                (set! z (fl+ z w))))
                            (do ((b 0 (fx+ b 1))) ((fx>= b n0))
                              (f64vector-set! v b (fl/ (f64vector-ref v b) z)))
                            (loop (fx+ l 1) (cons v acc))))))
               (m-min 2)
               (tot (fx+ (fx* nl m-min) (fxmodulo (fx* trial 5) (fx* nl (fx- n0 m-min)))))
               (alloc (ics-allocate-cross-layer-waterfilling
                        pvecs tot m-min: m-min scores-are-probs?: #t))
               (bs (ics-cross-layer-allocation-layer-budgets alloc)))
          (check (ics-cross-layer-allocation-admitted? alloc) => #t)
          (check (ics-cross-layer-allocation-allocated-sum alloc) => tot)
          (check (apply fx+ bs) => tot)
          (check (andmap (lambda (m) (and (fx>= m m-min) (fx<= m n0))) bs) => #t))))

    (test-case "[RED-NEG 115] Fail-closed track separation & PyramidalSuperBlockIndex. POO surface"
      (check (ics-gqa-agg-mode-admissible? +ics-routing-flat-strict-zero-ulp+ +ics-gqa-agg-prob-sum+) => #f)
      (check (ics-gqa-agg-mode-admissible? +ics-routing-flat-strict-zero-ulp+ +ics-gqa-agg-prob-max+) => #f)
      (check (ics-gqa-agg-mode-admissible? +ics-routing-flat-strict-zero-ulp+ +ics-gqa-agg-raw-max+) => #f)
      (check (ics-gqa-agg-mode-admissible? +ics-routing-star-causal-routed-top-m+ +ics-gqa-agg-prob-sum+) => #t)
      (check (ics-gqa-agg-mode-admissible? +ics-routing-star-causal-routed-top-m+ +ics-gqa-agg-prob-max+) => #t)
      (check (ics-gqa-agg-mode-admissible? +ics-routing-star-causal-routed-top-m+ 'bogus-mode) => #f)
      (check (procedure? (.@ PyramidalSuperBlockIndex. gqa-agg-mode-admissible?)) => #t)
      (check (procedure? (.@ PyramidalSuperBlockIndex. gqa-group-shift-invariant-leaf-scores)) => #t))))
