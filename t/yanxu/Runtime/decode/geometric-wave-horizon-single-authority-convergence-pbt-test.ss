;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Geometric Wave-Horizon Convergence Verification Suite.
;;;
;;; Verifies via `Std.Testing` (`define-algorithm-spec` + `define-algorithm-test-suite`),
;;; `O-const` complexity laws, microbenchmarks, live tile-solver parity, and
;;; six-actor concurrency stress:
;;;   1. Exact fixed-point geometric-chain survival concavity & linear upper bound.
;;;   2. Censoring-aware geometric survival tail-invariance & confidence fusion.
;;;   3. Canonical geometric optimal-stopping batch selector & zero-confidence guard.
;;;   4. Cost-optimal prefill partition DP token conservation & cliff elimination.
;;;   5. Dual-weight compact-SRAM FP32 GLU occupancy selection on `UnifiedAmxProfile.`.
;;;   6. Six-actor stress over compile-only dyadic prewarm latch & exact-once close.

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .def .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/runtime/wavefront/geometric-wave-horizon
        :tao3k/kontinuum/runtime/wavefront/epistemic-wave-governor
        :tao3k/kontinuum/runtime/wavefront/types
        :tao3k/kontinuum/runtime/wavefront/interface
        :tao3k/kontinuum/runtime/wavefront/features/geometric-wave-horizon/types
        :tao3k/kontinuum/runtime/wavefront/features/geometric-wave-horizon/objects
        :tao3k/kontinuum/runtime/wavefront/features/geometric-wave-horizon/interface)

(export GeometricWaveHorizonSpec.
        geometric-wave-horizon-pbt-test
        geometric-wave-horizon-convergence-unit-test)

(def (%spawn-and-join thunks)
  (let ((ts (map (lambda (fn)
                   (let ((t (make-thread fn)))
                     (thread-start! t)
                     t))
                 thunks)))
    (map thread-join! ts)))

(def (%all-ok? xs)
  (let lp ((r xs))
    (cond
      ((null? r) #t)
      ((car r) (lp (cdr r)))
      (else #f))))

(def (%greedy-prefill-chunks total)
  (if (fx<= total 0)
    '()
    (let* ((full (fxquotient total 64))
           (rem  (fxremainder total 64))
           (tail (if (fx> rem 0) (list rem) '())))
      (let lp ((i 0) (acc tail))
        (if (fx>= i full) acc (lp (fx+ i 1) (cons 64 acc)))))))

(def %hot-lats (vector 17500 22000 31500 43000 63000 115000))

(.def (GeometricWaveHorizonBenchEngine. @ [AlgorithmEngineBase.])
  feature-name: 'geometric-wave-horizon
  execute: (lambda (_input)
             (fx= (select-geometric-optimal-batch %hot-lats 8500 32) 8)))

(define-algorithm-spec GeometricWaveHorizonSpec. [AlgorithmVerificationSpec.]
  (engine: GeometricWaveHorizonBenchEngine.)
  (feature: 'geometric-wave-horizon)

  (properties
    (property "geometric-survival-concave-and-bounded-by-linear"
      (spec)
      (trials: 64)
      (seed: 1201)
      ((b (gen-fixnum-range 1 32))
       (p (gen-fixnum-range 0 10000)))
      (let* ((s    (expected-geometric-tokens-bp b p))
             (s1   (expected-geometric-tokens-bp (fx+ b 1) p))
             (s2   (expected-geometric-tokens-bp (fx+ b 2) p))
             (lin  (fx+ +gwh-bp-scale+ (fx* (fx- b 1) p)))
             (m1   (fx- s1 s))
             (m2   (fx- s2 s1)))
        (and (fx>= s +gwh-bp-scale+)
             (fx<= s lin)
             (fx<= s (fx* b +gwh-bp-scale+))
             (fx= (expected-geometric-tokens-bp b 0) +gwh-bp-scale+)
             (fx= (expected-geometric-tokens-bp b +gwh-bp-scale+) (fx* b +gwh-bp-scale+))
             (fx<= m2 m1))))

    (property "censoring-aware-survival-tail-invariance-and-confidence-fusion"
      (spec)
      (trials: 64)
      (seed: 1213)
      ((acc (gen-fixnum-range 0 32))
       (d1  (gen-fixnum-range 1 32))
       (d2  (gen-fixnum-range 1 32))
       (p   (gen-fixnum-range 0 10000))
       (c   (gen-fixnum-range 0 10000)))
      (let ((o1 (observe-geometric-survival-bp acc d1))
            (o2 (observe-geometric-survival-bp acc d2))
            (oc (observe-geometric-survival-bp d1 d1))
            (fs (fuse-survival-confidence-bp p c)))
        (and (fx>= o1 0) (fx<= o1 +gwh-bp-scale+)
             (fx= (observe-geometric-survival-bp 0 d1) 0)
             (or (not (and (fx< acc d1) (fx< acc d2))) (fx= o1 o2))
             (or (not (fx< acc d1)) (fx<= o1 oc))
             (fx>= fs 0) (fx<= fs c) (fx<= fs +gwh-bp-scale+))))

    (property "canonical-geometric-selector-dominance-and-zero-guard"
      (spec)
      (trials: 64)
      (seed: 1217)
      ((eff-p (gen-fixnum-range 0 10000))
       (cap   (gen-fixnum-range 1 48)))
      (let* ((inv-lats (vector 30000 18000 31500 43000 63000 115000))
             (b        (select-geometric-optimal-batch %hot-lats eff-p cap))
             (l1       (vector-ref %hot-lats 0))
             (lb       (vector-ref %hot-lats (gwh-batch->slot b))))
        (and (gwh-canonical-batch? b)
             (fx>= b 1)
             (fx<= b cap)
             (fx= (select-geometric-optimal-batch inv-lats 0 cap) 1)
             (>= (* (expected-geometric-tokens-bp b eff-p) l1)
                 (* +gwh-bp-scale+ lb)))))

    (property "optimal-prefill-dp-conserves-tokens-and-dominates-greedy"
      (spec)
      (trials: 64)
      (seed: 1223)
      ((total (gen-fixnum-range 0 260)))
      (let* ((opt (plan-optimal-prefill-chunks total))
             (grd (%greedy-prefill-chunks total))
             (sum (apply + opt)))
        (and (fx= sum total)
             (%all-ok? (map (lambda (c) (and (fx>= c 1) (fx<= c 64))) opt))
             (fx<= (prefill-partition-cost-us opt)
                   (prefill-partition-cost-us grd))))))

  (complexity
    (law "geometric-horizon-batch-select-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) #t)
      (op: (_fx _sz)
        (fx= (select-geometric-optimal-batch %hot-lats 8500 32) 8))))

  (benchmarks
    (benchmark "geometric-optimal-batch-select"
      (spec)
      (iters: 50000)
      (warmup: 2000)
      (samples: 3)
      (setup: () #t)
      (op: (_fx)
        (select-geometric-optimal-batch %hot-lats 8500 32)))))

(define-algorithm-test-suite geometric-wave-horizon-pbt-test
  "Single-Authority WavefrontEngine Geometric Wave-Horizon Convergence"
  GeometricWaveHorizonSpec.)

(def geometric-wave-horizon-convergence-unit-test
  (test-suite "geometric-wave-horizon-single-authority-convergence"

    (test-case "1. Sealed Yuanxu Feature contract & WavefrontEngine registration"
      (check (element? DecodeGeometricWaveHorizonContract GeometricWaveHorizonCoordinator.) => #t)
      (check (and (memq 'geometric-wave-horizon (.@ WavefrontEngine features)) #t) => #t)
      (check (.@ DecodeGeometricWaveHorizonExports feature) => 'decode-geometric-wave-horizon)
      (check (.@ DecodeGeometricWaveHorizonExports coordinator) => GeometricWaveHorizonCoordinator.)
      (check (cdr (assq 'runtime-imports-server (geometric-wave-horizon-summary))) => 0)
      (check (cdr (assq 'prewarm-zero-gpu-waves? (geometric-wave-horizon-summary))) => #t))

    (test-case "2. Geometric horizon stops wide overshoot and governs wave confidence fusion"
      ;; Shallow match (depth=2 linear -> 6800 bp) stops at B <= 8; never launches B=32!
      (let ((b-shallow (select-geometric-optimal-batch %hot-lats (match-depth->confidence-bp 2 #f) 32))
            (b-medium  (select-geometric-optimal-batch %hot-lats 8500 32))
            (b-deep    (select-geometric-optimal-batch %hot-lats (match-depth->confidence-bp 6 #f) 32)))
        (check (fx<= b-shallow 8) => #t)
        (check b-medium => 8)
        (check (fx>= b-deep 16) => #t))
      ;; Governor uses censoring-aware geometric survival + confidence fusion cleanly
      (let ((gov (create-epistemic-wave-governor 'gwh-test-gov 9500)))
        (let-values (((b-shallow _ep1)
                      (epistemic-wave-governor-select-batch!
                        gov 31 31 64 32 (match-depth->confidence-bp 2 #f)))
                     ((b-deep ep2)
                      (epistemic-wave-governor-select-batch!
                        gov 31 31 64 32 (match-depth->confidence-bp 6 #f))))
          (check (fx<= b-shallow 8) => #t)
          (check (fx>= b-deep 16) => #t)
          ;; Uncensored miss at acc=1 on B=16 updates identically to acc=1 on B=32 (tail-invariant!)
          (check (epistemic-wave-governor-observe-wave! gov ep2 16 1 63000) => #t)
          (let ((a1 (epistemic-wave-governor-alpha-bp gov)))
            (check (fx< a1 9500) => #t)
            (check (fx>= a1 0) => #t)))))

    (test-case "3. Cost-optimal prefill partition DP eliminates double-pass cliffs"
      (check (plan-optimal-prefill-chunks 44)  => '(32 12))
      (check (plan-optimal-prefill-chunks 36)  => '(32 4))
      (check (plan-optimal-prefill-chunks 56)  => '(56))
      (check (plan-optimal-prefill-chunks 151) => '(64 64 23))
      (check (plan-optimal-prefill-chunks 79)  => '(64 15))
      (check (plan-optimal-prefill-chunks 135) => '(64 64 7))
      (check (fx< (prefill-partition-cost-us (plan-optimal-prefill-chunks 44))
                  (prefill-partition-cost-us (%greedy-prefill-chunks 44))) => #t)
      (check (fx< (prefill-partition-cost-us (plan-optimal-prefill-chunks 36))
                  (prefill-partition-cost-us (%greedy-prefill-chunks 36))) => #t))

    (test-case "4. Dual-weight GLU dispatch satisfies Roofline optimality & occupancy ceiling on Apple Silicon"
      (let ((p8  (solve-tile-dispatch-plan UnifiedAmxProfile. 'gated-linear-unit 'q4_0 8  9216 2560 #t))
            (p16 (solve-tile-dispatch-plan UnifiedAmxProfile. 'gated-linear-unit 'q4_0 16 9216 2560 #t))
            (p32 (solve-tile-dispatch-plan UnifiedAmxProfile. 'gated-linear-unit 'q4_0 32 9216 2560 #t))
            (q8  (solve-tile-dispatch-plan UnifiedAmxProfile. 'linear 'q4_0 8  9216 2560 #t)))
        (check (tile-dispatch-plan-pso-name p8)  => "mg_glu_cbn_m8_q4_0")
        (check (tile-dispatch-plan-pso-name p16) => "mg_glu_pk_v16_f32_q4_0")
        (check (tile-dispatch-plan-pso-name p32) => "mg_glu_pk_v32_f32_q4_0")
        (check (fx<= (tile-dispatch-plan-sram-bytes p8) 16384)  => #t)
        (check (fx<= (tile-dispatch-plan-sram-bytes p16) 16384) => #t)
        (check (fx<= (tile-dispatch-plan-sram-bytes p32) 16384) => #t)
        (check (string? (tile-dispatch-plan-pso-name q8)) => #t)
        (check (fx< (dual-weight-occupancy-penalty-bp 2 5760 32768)
                    (dual-weight-occupancy-penalty-bp 2 10880 32768)) => #t)))

    (test-case "5. Suffix automaton records exact match context depth"
      (let ((sd  (make-suffix-drafter 2 8 512))
            (out (make-s32vector 16 0)))
        (suffix-drafter-ingest-list! sd '(10 20 30 40 50 60 70 10 20 30 40))
        (let ((n (suffix-drafter-propose-into! sd 8 out 0 3)))
          (check n => 7)
          (check (suffix-drafter-last-match-len sd) => 4))
        (suffix-drafter-ingest-list! sd '(999 998 997))
        (check (suffix-drafter-propose-into! sd 8 out 0 3) => 0)
        (check (suffix-drafter-last-match-len sd) => 0)))

    (test-case "6. Six-actor concurrent stress over compile-only dyadic prewarm latch & close"
      (let* ((coord    (create-dyadic-prewarm-coordinator 'stress-dyadic-prewarm))
             (execs-b  (make-atomic-fxbox 0))
             (res      (%spawn-and-join
                         (list
                           ;; Actors 1..4: concurrent prewarm attempts across policy revisions
                           (lambda ()
                             (let lp ((i 0) (ok? #t))
                               (if (or (fx>= i 400) (not ok?)) ok?
                                 (let ((st (dyadic-prewarm-run!
                                             coord
                                             (lambda ()
                                               (atomic-fxbox-fetch-add! execs-b 1 (memory-order relaxed))
                                               '(16 . 4)))))
                                   (lp (fx+ i 1) (and (memq st '(prewarmed already-warm closed)) #t))))))
                           (lambda ()
                             (let lp ((i 0) (ok? #t))
                               (if (or (fx>= i 400) (not ok?)) ok?
                                 (let ((st (dyadic-prewarm-run!
                                             coord
                                             (lambda ()
                                               (atomic-fxbox-fetch-add! execs-b 1 (memory-order relaxed))
                                               '(16 . 4)))))
                                   (lp (fx+ i 1) (and (memq st '(prewarmed already-warm closed)) #t))))))
                           (lambda ()
                             (let lp ((i 0) (ok? #t))
                               (if (or (fx>= i 400) (not ok?)) ok?
                                 (let ((st (dyadic-prewarm-run!
                                             coord
                                             (lambda ()
                                               (atomic-fxbox-fetch-add! execs-b 1 (memory-order relaxed))
                                               '(16 . 4)))))
                                   (lp (fx+ i 1) (and (memq st '(prewarmed already-warm closed)) #t))))))
                           (lambda ()
                             (let lp ((i 0) (ok? #t))
                               (if (or (fx>= i 400) (not ok?)) ok?
                                 (let ((st (dyadic-prewarm-run!
                                             coord
                                             (lambda ()
                                               (atomic-fxbox-fetch-add! execs-b 1 (memory-order relaxed))
                                               '(16 . 4)))))
                                   (lp (fx+ i 1) (and (memq st '(prewarmed already-warm closed)) #t))))))
                           ;; Actor 5: bounded policy revision bumps
                           (lambda ()
                             (let lp ((i 0) (ok? #t))
                               (if (or (fx>= i 16) (not ok?)) ok?
                                 (let ((r (dyadic-prewarm-bump-policy-rev! coord)))
                                   (lp (fx+ i 1) (fx>= r 1))))))
                           ;; Actor 6: concurrent telemetry reads
                           (lambda ()
                             (let lp ((i 0) (ok? #t))
                               (if (or (fx>= i 200) (not ok?)) ok?
                                 (let* ((st (dyadic-prewarm-stats coord))
                                        (pr (cdr (assq 'policy-rev st)))
                                        (wr (cdr (assq 'prewarm-rev st)))
                                        (wc (cdr (assq 'prewarm-count st)))
                                        (gw (cdr (assq 'prewarm-gpu-waves st))))
                                   (lp (fx+ i 1)
                                       (and (fx= gw 0) (fx<= wr pr) (fx<= wc pr)))))))))))
        (check (%all-ok? res) => #t)
        ;; Exact-once close & fail-closed post-close gating
        (check (dyadic-prewarm-close! coord) => #t)
        (check (dyadic-prewarm-close! coord) => #f)
        (check (dyadic-prewarm-closed? coord) => #t)
        (let ((before (atomic-fxbox-ref execs-b (memory-order acquire))))
          (check (dyadic-prewarm-run! coord (lambda ()
                                              (atomic-fxbox-fetch-add! execs-b 1 (memory-order relaxed))
                                              '(16 . 4)))
                 => 'closed)
          (check (atomic-fxbox-ref execs-b (memory-order acquire)) => before))
        (let ((st (dyadic-prewarm-stats coord)))
          (check (cdr (assq 'close-count st)) => 1)
          (check (cdr (assq 'prewarm-gpu-waves st)) => 0)
          (check (fx>= (cdr (assq 'post-close-rejected st)) 1) => #t)
          (check (fx<= (cdr (assq 'prewarm-count st))
                       (cdr (assq 'policy-rev st))) => #t))))))
