;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unit & mathematical exactness tests for top-level Yuanxu `Std` plane:
;;;   - `Std.Contracts` (`AlgorithmContract`, `AlgorithmEngineBase.`, `SpinlockMemoizedMixin.`)
;;;   - `Std.Algorithms` (`+smooth-roofline`, `+csr-graph`, `+spherical-cone-gumbel`,
;;;     `+sherman-morrison-rls`)
;;;   - POO inheritance into `UnifiedTileEngine.` & `CsrSccGraphAnalyzer.`

(import :std/test
        (only-in :clan/poo/object .@ .call .ref)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/smooth-roofline
        :tao3k/kontinuum/std/algorithms/csr-graph
        :tao3k/kontinuum/std/algorithms/spherical-cone-gumbel
        :tao3k/kontinuum/std/algorithms/sherman-morrison-rls
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/kernel/tile-schedule/graph-dag-analyzer)

(export std-algorithms-and-contracts-test)

(def (make-clustered-vocab V H C seed)
  (let ((w      (make-f32vector (* V H) 0.0))
        (assign (make-u32vector V 0))
        (bases  (make-f32vector (* C H) 0.0)))
    (let lp-c ((c 0) (st seed))
      (if (>= c C)
        (let lp-v ((v 0) (st2 st))
          (if (>= v V)
            (values w assign)
            (let ((c (modulo v C)))
              (u32vector-set! assign v c)
              (let lp-d ((d 0) (s st2))
                (if (>= d H)
                  (lp-v (+ v 1) s)
                  (let-values (((u ns) (splitmix64-uniform-open01 s)))
                    (let ((base (f32vector-ref bases (+ (* c H) d)))
                          (jit  (* 0.12 (- (* 2.0 u) 1.0))))
                      (f32vector-set! w (+ (* v H) d) (+ base jit))
                      (lp-d (+ d 1) ns))))))))
        (let lp-d ((d 0) (s st))
          (if (>= d H)
            (lp-c (+ c 1) s)
            (let-values (((u ns) (splitmix64-uniform-open01 s)))
              (f32vector-set! bases (+ (* c H) d) (* 2.0 (- (* 2.0 u) 1.0)))
              (lp-d (+ d 1) ns))))))))

(def (dense-dot w v H h)
  (let ((base (* v H)))
    (let lp ((d 0) (s 0.0))
      (if (>= d H) s
        (lp (+ d 1) (+ s (* (f32vector-ref w (+ base d)) (f32vector-ref h d))))))))

(def std-algorithms-and-contracts-test
  (test-suite "Std.Contracts & Std.Algorithms (POO + 0-ULP Spherical-Cone Gumbel + RLS)"
    (test-case "POO AlgorithmContract & inheritance chain across Std -> Kernel"
      (check (element? AlgorithmContract SmoothRooflineOptimizer.) => #t)
      (check (element? AlgorithmContract CsrGraphAnalyzerBase.) => #t)
      (check (element? AlgorithmContract SphericalConeGumbelPruner.) => #t)
      (check (element? AlgorithmContract ShermanMorrisonRlsProjector.) => #t)
      (check (element? AlgorithmContract UnifiedTileEngine.) => #t)
      (check (element? AlgorithmContract CsrSccGraphAnalyzer.) => #t)
      (check (.@ UnifiedTileEngine. feature-name) => 'roofline-tile-engine)
      (check (.@ CsrSccGraphAnalyzer. feature-name) => 'csr-dag-analyzer)
      (check (pair? (.call UnifiedTileEngine. describe)) => #t)
      (check (pair? (.call CsrSccGraphAnalyzer. describe)) => #t))

    (test-case "SmoothRooflineOptimizer strict tie-break and Little's Law occupancy"
      (let ((t1 (.call SmoothRooflineOptimizer. step-us 1e6 1e9 200.0 10.0 0.85 1.0))
            (t2 (.call SmoothRooflineOptimizer. step-us 2e6 1e9 200.0 10.0 0.85 1.0)))
        (check (< t1 t2) => #t))
      (check (.call SmoothRooflineOptimizer. occupancy 32768 6912 8) => 4)
      (check (.call SmoothRooflineOptimizer. bw-scale 4 4) => 1.0)
      (check (< (.call SmoothRooflineOptimizer. bw-scale 2 4) 1.0) => #t))

    (test-case "SphericalConeGumbelPruner T=0 exact 0-ULP bit-match with >70% cone skip"
      (let* ((V 1024) (H 32) (C 32))
        (let-values (((w assign) (make-clustered-vocab V H C 1234567)))
          (let ((idx (.call SphericalConeGumbelPruner. build-index w V H C assign)))
            (let lp-q ((q 0) (st 987654321) (tot-skipped 0) (tot-cones 0))
              (if (>= q 20)
                (begin
                  ;; Require high pruning efficiency (>70% cones skipped!)
                  (check (> (/ (exact->inexact tot-skipped) (exact->inexact tot-cones)) 0.70) => #t))
                (let ((h (make-f32vector H 0.0)))
                  (let lp-d ((d 0) (s st))
                    (if (>= d H)
                      (let* ((eval-logit (lambda (v) (dense-dot w v H h)))
                             ;; Brute-force exact reference argmax
                             (ref-best
                               (let lp-v ((v 0) (bv -1) (bs -inf.0))
                                 (if (>= v V) bv
                                   (let ((sc (eval-logit v)))
                                     (if (or (< bv 0) (> sc bs))
                                       (lp-v (+ v 1) v sc)
                                       (lp-v (+ v 1) bv bs))))))
                             (res (.call SphericalConeGumbelPruner. exact-argmax
                                         idx h eval-logit 0.0 (+ 42 q))))
                        (check (cone-prune-result-winning-token res) => ref-best)
                        (lp-q (+ q 1) s
                              (+ tot-skipped (cone-prune-result-skipped-cones res))
                              (+ tot-cones C)))
                      (let-values (((u ns) (splitmix64-uniform-open01 s)))
                        (f32vector-set! h d (- (* 2.0 u) 1.0))
                        (lp-d (+ d 1) ns)))))))))))

    (test-case "SphericalConeGumbelPruner T>0 Max-Stable Gumbel upper-bound soundness & exact Softmax distribution"
      (let* ((V 256) (H 16) (C 16))
        (let-values (((w assign) (make-clustered-vocab V H C 77777)))
          (let* ((idx (.call SphericalConeGumbelPruner. build-index w V H C assign))
                 (h   (make-f32vector H 0.0)))
            (do ((d 0 (+ d 1))) ((= d H))
              (f32vector-set! h d (if (even? d) 0.7 -0.5)))
            (let* ((eval-logit (lambda (v) (dense-dot w v H h)))
                   (temp 0.8))
              ;; Check strict upper-bound soundness across all cones for T>0
              (let-values (((ub-vec gmax-vec st1)
                            (.call SphericalConeGumbelPruner. upper-bounds idx h temp 55555)))
                (let lp-c ((c 0) (st st1))
                  (when (< c C)
                    (let-values (((best-v best-sc ns)
                                  (cone-expand-exact-gumbel-scores
                                    idx c eval-logit (f64vector-ref gmax-vec c) temp st)))
                      ;; Every expanded noisy score in cone c MUST be <= UB_c + G_{max, c}!
                      (check (<= best-sc (+ (f64vector-ref ub-vec c) 1.0e-5)) => #t)
                      (lp-c (+ c 1) ns)))))
              ;; Empirical distribution check: 2000 A* draws vs exact top-1 Softmax prob
              (let* ((logits (let ((v (make-f64vector V 0.0)))
                               (do ((i 0 (+ i 1))) ((= i V) v)
                                 (f64vector-set! v i (eval-logit i)))))
                     (max-l  (let lp ((i 0) (m -inf.0))
                               (if (>= i V) m (lp (+ i 1) (max m (f64vector-ref logits i))))))
                     (top-v  (let lp ((i 0) (bv 0) (m -inf.0))
                               (if (>= i V) bv
                                 (let ((x (f64vector-ref logits i)))
                                   (if (> x m) (lp (+ i 1) i x) (lp (+ i 1) bv m))))))
                     (Z      (let lp ((i 0) (s 0.0))
                               (if (>= i V) s
                                 (lp (+ i 1) (+ s (exp (/ (- (f64vector-ref logits i) max-l) temp)))))))
                     (p-top  (/ (exp (/ (- (f64vector-ref logits top-v) max-l) temp)) Z))
                     (N-draws 2000)
                     (hits   (let lp ((k 0) (acc 0) (skipped 0))
                               (if (>= k N-draws)
                                 (begin
                                   (check (> skipped 0) => #t)
                                   acc)
                                 (let ((r (.call SphericalConeGumbelPruner. exact-argmax
                                                 idx h eval-logit temp (+ 1000001 (* k 97)))))
                                   (lp (+ k 1)
                                       (if (= (cone-prune-result-winning-token r) top-v) (+ acc 1) acc)
                                       (+ skipped (cone-prune-result-skipped-cones r)))))))
                     (emp-p  (/ (exact->inexact hits) (exact->inexact N-draws)))
                     (se     (sqrt (/ (* p-top (- 1.0 p-top)) (exact->inexact N-draws)))))
                (check (< (abs (- emp-p p-top)) (* 4.0 (max se 0.01))) => #t)))))))

    (test-case "ShermanMorrisonRlsProjector rank-1 closed-form online convergence & PD invariant"
      (let* ((d 8) (m 4)
             (rls (.call ShermanMorrisonRlsProjector. make-state d m
                         forgetting: 0.99 reg-lambda: 0.01))
             (x   (make-f64vector d 0.0))
             (y   (make-f64vector m 0.0))
             (out (make-f64vector m 0.0)))
        (let lp ((step 0) (st 314159) (first-err #f) (last-err 0.0))
          (if (>= step 60)
            (begin
              (check (> first-err 0.1) => #t)
              (check (< last-err 1.0e-3) => #t)
              ;; Verify P diagonal strictly positive & symmetric
              (let ((P (rls-projector-state-P rls)))
                (do ((i 0 (+ i 1))) ((= i d))
                  (check (> (f64vector-ref P (+ (* i d) i)) 0.0) => #t)
                  (do ((j (+ i 1) (+ j 1))) ((= j d))
                    (check (< (abs (- (f64vector-ref P (+ (* i d) j))
                                      (f64vector-ref P (+ (* j d) i))))
                              1.0e-12) => #t)))))
            (let lp-d ((i 0) (s st))
              (if (>= i d)
                (begin
                  ;; True hidden linear relation: y_j = x_j - 0.5 * x_{(j+1)%d} + 0.25 * x_{(j+2)%d}
                  (do ((j 0 (+ j 1))) ((= j m))
                    (f64vector-set! y j
                      (+ (f64vector-ref x j)
                         (* -0.5 (f64vector-ref x (modulo (+ j 1) d)))
                         (* 0.25 (f64vector-ref x (modulo (+ j 2) d))))))
                  (let ((err (.call ShermanMorrisonRlsProjector. update! rls x y)))
                    (.call ShermanMorrisonRlsProjector. predict! rls x out)
                    (lp (+ step 1) s (or first-err err) err)))
                (let-values (((u ns) (splitmix64-uniform-open01 s)))
                  (f64vector-set! x i (- (* 2.0 u) 1.0))
                  (lp-d (+ i 1) ns))))))))))
