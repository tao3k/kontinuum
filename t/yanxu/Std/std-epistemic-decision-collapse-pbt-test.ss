;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXIV Hygienic `Std.Testing` POO PBT, Asymptotic Complexity &
;;; Micro-Benchmark Suite (`t/yanxu/Std/std-epistemic-decision-collapse-pbt-test.ss`).
;;;
;;; Demonstrates pure component/algorithm micro-benchmarks living directly
;;; inside `Std.Testing` (`define-algorithm-spec`: `property`, `complexity-law`,
;;; `benchmark`) rather than as unmanaged scripts under `benchmarks/`.

(import :std/test
        (only-in :clan/poo/object .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/epistemic-decision-collapse)

(export epistemic-decision-collapse-pbt-test)

(define-algorithm-spec EpistemicDecisionCollapseSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicDecisionCollapseEngine.)
  (feature: 'epistemic-decision-collapse)
  (zero-ulp?: #t)

  (properties
    (property "zero-stale-l0-serve-and-surgical-disjoint-cone-preservation" (spec)
      (trials: 160)
      (seed: 34001)
      ((b1 (gen-fixnum-range 0 24))
       (b2 (gen-fixnum-range 25 50))
       (w1 (gen-fixnum-range 0 7))
       (w2 (gen-fixnum-range 0 7)))
      (let* ((dc   (epistemic-decision-collapse-create 64 0.75))
             (m1   (fxarithmetic-shift-left 1 b1))
             (m2   (fxarithmetic-shift-left 1 b2))
             (k1   (decision-collapse-canonical-key
                     "anchor-a" "delta-a" "q1" '("opt0" "opt1") "m" "bilinear" 1))
             (k2   (decision-collapse-canonical-key
                     "anchor-b" "delta-b" "q2" '("opt0" "opt1") "m" "bilinear" 1))
             (s1   (epistemic-decision-collapse-seal! dc k1 m1 1 1 w1 0.91 "opt0" #f #f))
             (s2   (epistemic-decision-collapse-seal! dc k2 m2 1 1 w2 0.94 "opt1" #f #f)))
        ;; Surgical retraction of m1 MUST block k1 while preserving k2 at L0!
        (epistemic-decision-collapse-retract-facts! dc m1)
        (let-values (((h1 st1 _w1 _p1 _t1 _l1 _c1 _we1 _pe1) (epistemic-decision-collapse-lookup! dc k1 0.5 #f))
                     ((h2 st2 rw2 _p2 _t2 _l2 _c2 _we2 _pe2) (epistemic-decision-collapse-lookup! dc k2 0.5 #f)))
          ;; Re-verifying m1 restores clean cone
          (epistemic-decision-collapse-reverify-facts! dc m1)
          (let-values (((h1r st1r rw1 _pr _tr _lr _cr _wer _per) (epistemic-decision-collapse-lookup! dc k1 0.5 #f)))
            (and s1 s2
                 (not h1) (eq? st1 'cone-dirty)
                 h2 (eq? st2 'fast-hit) (fx= rw2 w2)
                 h1r (eq? st1r 'fast-hit) (fx= rw1 w1)
                 (epistemic-decision-collapse-safe? dc))))))

    (property "confidence-gated-toctou-safe-auto-seal" (spec)
      (trials: 160)
      (seed: 34002)
      ((b1 (gen-fixnum-range 0 50))
       (low-bp (gen-fixnum-range 1000 7400))
       (hi-bp  (gen-fixnum-range 7600 9900)))
      (let* ((dc   (epistemic-decision-collapse-create 64 0.75))
             (m1   (fxarithmetic-shift-left 1 b1))
             (k1   (decision-collapse-canonical-key
                     "st" "dl" "q" '("a" "b") "m" "probe" 1))
             (p-lo (fl/ (exact->inexact low-bp) 10000.0))
             (p-hi (fl/ (exact->inexact hi-bp) 10000.0))
             ;; Low confidence MUST fail closed
             (s-lo (epistemic-decision-collapse-seal! dc k1 m1 1 1 0 p-lo "a" #f #f))
             ;; Contaminated MUST fail closed
             (s-ct (epistemic-decision-collapse-seal! dc k1 m1 1 1 0 p-hi "a" #f #t))
             ;; Advance world epoch -> stale eval-world-epoch MUST fail closed (TOCTOU)
             (_w2  (epistemic-decision-collapse-retract-facts! dc m1))
             (s-st (epistemic-decision-collapse-seal! dc k1 m1 1 1 0 p-hi "a" #f #f))
             ;; Dirty cone even at current world epoch MUST fail closed
             (s-dr (epistemic-decision-collapse-seal! dc k1 m1 2 1 0 p-hi "a" #f #f))
             ;; Reverify -> clean epoch 3 + high confidence MUST succeed
             (_w3  (epistemic-decision-collapse-reverify-facts! dc m1))
             (s-ok (epistemic-decision-collapse-seal! dc k1 m1 3 1 0 p-hi "a" #f #f)))
        (and (not s-lo) (not s-ct) (not s-st) (not s-dr) s-ok
             (epistemic-decision-collapse-safe? dc))))

    (property "semantic-policy-epoch-bump-invalidates-old-entries" (spec)
      (trials: 160)
      (seed: 34003)
      ((b1 (gen-fixnum-range 0 50)))
      (let* ((dc  (epistemic-decision-collapse-create 64 0.75))
             (m1  (fxarithmetic-shift-left 1 b1))
             (k1  (decision-collapse-canonical-key
                    "st" "" "q" '("x" "y") "m" "mlp" 1))
             (s1  (epistemic-decision-collapse-seal! dc k1 m1 1 1 1 0.88 "y" #f #f)))
        (let-values (((h0 _s0 _w0 _p0 _t0 _l0 _c0 _we0 _pe0) (epistemic-decision-collapse-lookup! dc k1 0.5 #f)))
          (epistemic-decision-collapse-bump-policy-epoch! dc)
          (let-values (((h1 st1 _w1 _p1 _t1 _l1 _c1 _we1 _pe1) (epistemic-decision-collapse-lookup! dc k1 0.5 #f)))
            (and s1 h0 (not h1) (eq? st1 'policy-stale)
                 (epistemic-decision-collapse-safe? dc)))))))

  (complexity
    (complexity-law "l0-decision-collapse-lookup-O1" (spec)
      (class: 'O-const)
      (sizes: (32 128 512 2048))
      (min-sample-ms: 1.5)
      (samples: 5)
      (setup: (n)
        (let ((dc (epistemic-decision-collapse-create (fx* n 2) 0.75)))
          (let lp ((i 1))
            (when (fx<= i n)
              (epistemic-decision-collapse-seal!
                dc (fx+ 100000 i) #b10 1 1 (fxremainder i 4) 0.95 "ok" #f #f)
              (lp (fx+ i 1))))
          dc))
      (op: (dc n)
        (let-values (((h _s _w _p _t _l _c _we _pe)
                      (epistemic-decision-collapse-lookup!
                        dc (fx+ 100000 (fxquotient n 2)) 0.5 #f)))
          h))))

  (benchmarks
    (benchmark "l0-decision-collapse-hot-lookup" (spec)
      (iters: 2000)
      (warmup: 200)
      (samples: 5)
      (setup: ()
        (let ((dc (epistemic-decision-collapse-create 256 0.75))
              (k  (decision-collapse-canonical-key
                    "Incident A" "Node B active" "Who serves primary?"
                    '("Node A" "Node B" "Node C") "openjev-4b" "bilinear" 1)))
          (epistemic-decision-collapse-seal! dc k #b101 1 1 1 0.93 "Node B" #f #f)
          (cons dc k)))
      (op: (fx)
        (let-values (((h _s _w _p _t _l _c _we _pe)
                      (epistemic-decision-collapse-lookup! (car fx) (cdr fx) 0.5 #f)))
          h)))

    (benchmark "canonical-key-and-cone-mask-hash" (spec)
      (iters: 1000)
      (warmup: 100)
      (samples: 5)
      (setup: ()
        (list "Node A quarantined; Node B serving primary; Node C standby."
              "Rollback blocked on Node A."
              "Which node handles primary traffic?"
              '("Node A" "Node B" "Node C")
              '("node_a_quarantined" "node_b_primary")))
      (op: (fx)
        (let ((k (decision-collapse-canonical-key
                   (list-ref fx 0) (list-ref fx 1) (list-ref fx 2)
                   (list-ref fx 3) "openjev-4b" "option-set-interactor-bilinear" 1))
              (m (decision-collapse-fact-labels->cone-mask (list-ref fx 4))))
          (fxior k m))))))

(define-algorithm-test-suite epistemic-decision-collapse-pbt-test
  "Ceiling XXXIV Std.Testing: EpistemicDecisionCollapseEngine PBT + O(1) + Hot Bench"
  EpistemicDecisionCollapseSpec.)

(export epistemic-decision-collapse-sealed-contract-test)

(def epistemic-decision-collapse-sealed-contract-test
  (test-suite "Ceiling XXXIV Sealed Record + .mix + Function. Contract"
    (test-case "EpistemicDecisionCollapseEngine. and .mix derivation satisfy sealed Record+Function. contract"
      (check (element? EpistemicDecisionCollapseEngineContract EpistemicDecisionCollapseEngine.) => #t)
      (let ((custom (derive-epistemic-decision-collapse-engine
                      (.o implementation-name: 'bitemporal-cone-tagged-custom-slab))))
        (check (element? EpistemicDecisionCollapseEngineContract custom) => #t)))))
