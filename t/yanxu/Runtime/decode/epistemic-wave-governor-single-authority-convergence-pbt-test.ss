;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority DecodeEngine Epistemic Wave-Execution & Pareto Roofline
;;; Batch Governor Convergence Verification Suite.
;;;
;;; Verifies via `Std.Testing` (`define-algorithm-spec` + `define-algorithm-test-suite`),
;;; deterministic property tests, `O-const` complexity laws, microbenchmarks,
;;; and six-actor adversarial concurrency stress across all six governed domains:
;;;   1. Canonical Pareto batch lattice quantization with zero dummy padding.
;;;   2. Exact integer yield-per-microsecond break-even batch selection & EWMA bounds.
;;;   3. Fused single-CB recurrent restore-and-replay + decoupled non-recurrent linear chain.
;;;   4. Profile-revision-fenced tile shape-plan memoization (zero stale reads).
;;;   5. Generation-versioned Ascent lineage DAG verification cache equivalence & speedup.
;;;   6. Monotonic epoch fencing, exact-once atomic close, and Yuanxu Feature contract.

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/runtime/decode/epistemic-wave-governor
        :tao3k/kontinuum/runtime/decode/graph-dispatch-spec
        :tao3k/kontinuum/runtime/decode/types
        :tao3k/kontinuum/runtime/decode/interface
        :tao3k/kontinuum/runtime/decode/features/epistemic-wave-governor/types
        :tao3k/kontinuum/runtime/decode/features/epistemic-wave-governor/objects
        :tao3k/kontinuum/runtime/decode/features/epistemic-wave-governor/interface
        :tao3k/kontinuum/runtime/emmu-kv/tree
        :tao3k/kontinuum/runtime/emmu-kv/objects
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-bridge)

(export EpistemicWaveGovernorSpec.
        epistemic-wave-governor-pbt-test
        epistemic-wave-governor-convergence-unit-test)

(def %hot-gov (create-epistemic-wave-governor 'hot-bench-gov))
(def %hot-memo (create-shape-plan-memo 'hot-bench-memo))
(shape-plan-memo-get-or-solve! %hot-memo '(linear q4_0 8 2560 2560 #t) (lambda () '(tile 32 1 128)))

(.def (EpistemicWaveGovernorBenchEngine. @ [AlgorithmEngineBase.])
  feature-name: 'epistemic-wave-governor
  execute: (lambda (_input)
             (let-values (((b _ep) (epistemic-wave-governor-select-batch! %hot-gov 15 31 64 32)))
               (and (canonical-batch? b)
                    (pair? (shape-plan-memo-get-or-solve!
                             %hot-memo '(linear q4_0 8 2560 2560 #t)
                             (lambda () '(tile 32 1 128))))))))

(define-algorithm-spec EpistemicWaveGovernorSpec. [AlgorithmVerificationSpec.]
  (engine: EpistemicWaveGovernorBenchEngine.)
  (feature: 'epistemic-wave-governor)

  (properties
    (property "canonical-pareto-quantizer-zero-dummy-padding-and-breakeven"
      (spec)
      (trials: 64)
      (seed: 901)
      ((dl (gen-fixnum-range 0 40))
       (mg (gen-fixnum-range 0 32))
       (sr (gen-fixnum-range 1 128))
       (al (gen-fixnum-range 0 10000)))
      (let* ((gov (create-epistemic-wave-governor 'pbt-gov al))
             (cap (effective-wave-batch-cap dl mg sr 32))
             (l1  (epistemic-wave-governor-bucket-lat-us gov 1)))
        (let-values (((b _ep) (epistemic-wave-governor-select-batch! gov dl mg sr 32)))
          (let ((lb (epistemic-wave-governor-bucket-lat-us gov b)))
            (and (canonical-batch? b)
                 (fx>= b 1)
                 (fx<= b cap)
                 (fx<= b (fx+ dl 1))
                 (fx<= b (fx+ mg 1))
                 (fx<= b sr)
                 (>= (* (expected-wave-tokens-bp b al) l1)
                     (* +wave-bp-scale+ lb)))))))

    (property "zero-acceptance-always-falls-back-to-single-token"
      (spec)
      (trials: 32)
      (seed: 907)
      ((dl (gen-fixnum-range 0 31))
       (sr (gen-fixnum-range 1 64)))
      (let ((gov (create-epistemic-wave-governor 'zero-alpha-gov 0)))
        (let-values (((b _ep) (epistemic-wave-governor-select-batch! gov dl 31 sr 32)))
          (fx= b 1))))

    (property "ewma-observations-stay-strictly-bounded"
      (spec)
      (trials: 48)
      (seed: 911)
      ((obs-us (gen-fixnum-range 10 2000000))
       (acc    (gen-fixnum-range 0 32)))
      (let ((gov (create-epistemic-wave-governor 'ewma-gov 6500)))
        (let-values (((b ep) (epistemic-wave-governor-select-batch! gov 15 31 64 32)))
          (let ((ok? (epistemic-wave-governor-observe-wave! gov ep b acc obs-us))
                (al  (epistemic-wave-governor-alpha-bp gov))
                (lb  (epistemic-wave-governor-bucket-lat-us gov b)))
            (and ok?
                 (fx>= al 0) (fx<= al +wave-bp-scale+)
                 (fx>= lb +wave-min-lat-us+) (fx<= lb +wave-max-lat-us+))))))

    (property "shape-plan-memo-revision-fence-and-conservation"
      (spec)
      (trials: 24)
      (seed: 919)
      ((n (gen-fixnum-range 1 8)))
      (let ((m (create-shape-plan-memo 'pbt-memo))
            (solves (make-atomic-fxbox 0)))
        (let lp ((i 0))
          (when (fx< i n)
            (shape-plan-memo-get-or-solve!
              m (list 'linear 'q4_0 8 2560 2560 #t)
              (lambda () (atomic-fxbox-fetch-add! solves 1 (memory-order relaxed)) 'plan-v1))
            (lp (fx+ i 1))))
        (let ((s1 (atomic-fxbox-ref solves (memory-order acquire))))
          (shape-plan-memo-bump-rev! m)
          (let ((v2 (shape-plan-memo-get-or-solve!
                      m (list 'linear 'q4_0 8 2560 2560 #t)
                      (lambda () (atomic-fxbox-fetch-add! solves 1 (memory-order relaxed)) 'plan-v2))))
            (and (fx= s1 1)
                 (eq? v2 'plan-v2)
                 (fx= (atomic-fxbox-ref solves (memory-order acquire)) 2)))))))

  (complexity
    (law "wait-free-shape-memo-and-canonical-batch-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_n) #t)
      (op: (_fx _sz)
        (and (canonical-batch? (floor-canonical-batch 15))
             (pair? (shape-plan-memo-get-or-solve!
                      %hot-memo '(linear q4_0 8 2560 2560 #t)
                      (lambda () '(tile 32 1 128))))))))

  (benchmarks
    (benchmark "wait-free-shape-plan-memo-lookup"
      (spec)
      (iters: 50000)
      (warmup: 2000)
      (samples: 3)
      (setup: () #t)
      (op: (_fx)
        (shape-plan-memo-get-or-solve!
          %hot-memo '(linear q4_0 8 2560 2560 #t)
          (lambda () '(tile 32 1 128)))))))

(define-algorithm-test-suite epistemic-wave-governor-pbt-test
  "Single-Authority DecodeEngine Epistemic Wave Governor Convergence"
  EpistemicWaveGovernorSpec.)

(def (%spawn-and-join thunks)
  (let ((threads (map (lambda (fn)
                        (spawn
                          (lambda ()
                            (with-exception-catcher
                              (lambda (e) (cons 'err e))
                              (lambda () (cons 'ok (fn)))))))
                      thunks)))
    (map thread-join! threads)))

(def (%all-ok? results)
  (let lp ((xs results))
    (cond
      ((null? xs) #t)
      ((and (pair? (car xs)) (eq? (caar xs) 'ok) (cdar xs)) (lp (cdr xs)))
      (else #f))))

(def epistemic-wave-governor-convergence-unit-test
  (test-suite "Single-Authority DecodeEngine Epistemic Wave Governor & 6-Actor Stress"

    (test-case "1. Yuanxu Feature contract, sealed coordinator & DecodeEngine registration"
      (check (element? DecodeEpistemicWaveGovernorContract EpistemicWaveGovernorCoordinator.) => #t)
      (check (element? AlgorithmContract EpistemicWaveGovernorCoordinator.) => #t)
      (check (and (memq 'epistemic-wave-governor (.@ DecodeEngine features)) #t) => #t)
      (check (eq? (.@ Feature refine) EnableDecodeEpistemicWaveGovernor) => #t)
      (check (eq? (.@ Feature contract) DecodeEpistemicWaveGovernorFeatureContract) => #t)
      (let* ((base (.o registered-decode-strategies: (lambda () '())
                       resolve-decode-strategy: (lambda (_s) #f)
                       entropy-governed-wave-width: (lambda (_a _b _c _d) 1)
                       run-decode-lossless-parity-check: (lambda (_s) #f)))
             (ref  (EnableDecodeEpistemicWaveGovernor base)))
        (check (element? DecodeEpistemicWaveGovernorFeatureContract ref) => #t)
        (check (element? DecodeEngineScopeType ref) => #t)
        (check (eq? (.@ (.@ ref epistemic-wave-governor) feature)
                    'decode-epistemic-wave-governor) => #t)
        (check (eq? (.@ (.@ ref epistemic-wave-governor) coordinator)
                    EpistemicWaveGovernorCoordinator.) => #t)))

    (test-case "2. Decoupled EmmuKvLinearChain zero-recurrent-ops on pure GQA & fused single-CB on GDN"
      (let ((gqa-snaps (box 0))
            (gqa-rests (box 0))
            (gqa-repls (box 0))
            (gqa-fused (box 0))
            (pos-b     (box 0))
            (st-gqa    (.call EmmuKvLinearChain. .make-state 128))
            (toks      (s32vector 10 20 30 40))
            (pars      (s32vector -1 0 1 2))
            (out-acc   (make-s32vector 4 0))
            (meta4     (make-u32vector 4 0)))
        (let-values (((na nf)
                      (.call EmmuKvLinearChain. .verify-on-actuator!
                        st-gqa toks pars #f 4 0 0.0 1 out-acc meta4
                        (lambda (_tk n _lm _akb _pl preds m4)
                          (s32vector-set! preds 0 20)
                          (s32vector-set! preds 1 99)
                          (s32vector-set! preds 2 99)
                          (s32vector-set! preds 3 99)
                          (u32vector-set! m4 0 0)
                          0)
                        (lambda (_pl) 0)
                        (lambda (np) (set-box! pos-b np))
                        (lambda () (unbox pos-b))
                        (lambda () #f)
                        (lambda () (set-box! gqa-snaps (+ (unbox gqa-snaps) 1)) 0)
                        (lambda () (set-box! gqa-rests (+ (unbox gqa-rests) 1)) 0)
                        (lambda (_n) (set-box! gqa-repls (+ (unbox gqa-repls) 1)) 0)
                        (lambda (_t _tp _sd) (values 20 0))
                        #t
                        (lambda (_n) (set-box! gqa-fused (+ (unbox gqa-fused) 1)) 0))))
          (check na => 2)
          (check nf => 0)
          (check (unbox pos-b) => 2)
          (check (unbox gqa-snaps) => 0)
          (check (unbox gqa-rests) => 0)
          (check (unbox gqa-repls) => 0)
          (check (unbox gqa-fused) => 0)))
      ;; Verify recurrent GDN model (`B <= 8`, non-PLE) uses Zero-Blit Read-Only GDN
      ;; (0 snapshot blits, 0 restore blits, 1 winning-path replay)!
      (let ((gdn-snaps (box 0))
            (gdn-rests (box 0))
            (gdn-repls (box 0))
            (gdn-fused (box 0))
            (pos-b     (box 5))
            (st-gdn    (.call EmmuKvLinearChain. .make-state 128))
            (toks      (s32vector 10 20 30 40))
            (pars      (s32vector -1 0 1 2))
            (out-acc   (make-s32vector 4 0))
            (meta4     (make-u32vector 4 0)))
        (let-values (((na nf)
                      (.call EmmuKvLinearChain. .verify-on-actuator!
                        st-gdn toks pars #f 4 0 0.0 1 out-acc meta4
                        (lambda (_tk n _lm _akb _pl preds m4)
                          (s32vector-set! preds 0 20)
                          (s32vector-set! preds 1 30)
                          (s32vector-set! preds 2 99)
                          (s32vector-set! preds 3 99)
                          (u32vector-set! m4 0 0)
                          0)
                        (lambda (_pl) 0)
                        (lambda (np) (set-box! pos-b np))
                        (lambda () (unbox pos-b))
                        (lambda () #t)
                        (lambda () (set-box! gdn-snaps (+ (unbox gdn-snaps) 1)) 0)
                        (lambda () (set-box! gdn-rests (+ (unbox gdn-rests) 1)) 0)
                        (lambda (_n . _r) (set-box! gdn-repls (+ (unbox gdn-repls) 1)) 0)
                        (lambda (_t _tp _sd) (values 20 0))
                        #t
                        (lambda (n) (set-box! gdn-fused (+ (unbox gdn-fused) n)) 0))))
          (check na => 3)
          (check nf => 0)
          (check (unbox pos-b) => 8)
          (check (unbox gdn-snaps) => 0)
          (check (unbox gdn-rests) => 0)
          (check (unbox gdn-repls) => 1)
          (check (unbox gdn-fused) => 0)))
      ;; Verify wide recurrent GDN batch (`B = 10 > 8`) uses fused single-CB restore+replay
      ;; (1 snapshot, 0 separate restore/replay, 1 fused restore+replay)!
      (let ((gdn-snaps (box 0))
            (gdn-rests (box 0))
            (gdn-repls (box 0))
            (gdn-fused (box 0))
            (pos-b     (box 5))
            (st-gdn    (.call EmmuKvLinearChain. .make-state 128))
            (toks      (s32vector 10 20 30 40 50 60 70 80 90 100))
            (pars      (s32vector -1 0 1 2 3 4 5 6 7 8))
            (out-acc   (make-s32vector 10 0))
            (meta4     (make-u32vector 4 0)))
        (let-values (((na nf)
                      (.call EmmuKvLinearChain. .verify-on-actuator!
                        st-gdn toks pars #f 10 0 0.0 1 out-acc meta4
                        (lambda (_tk n _lm _akb _pl preds m4)
                          (s32vector-set! preds 0 20)
                          (s32vector-set! preds 1 30)
                          (do ((i 2 (+ i 1))) ((>= i n)) (s32vector-set! preds i 99))
                          (u32vector-set! m4 0 0)
                          0)
                        (lambda (_pl) 0)
                        (lambda (np) (set-box! pos-b np))
                        (lambda () (unbox pos-b))
                        (lambda () #t)
                        (lambda () (set-box! gdn-snaps (+ (unbox gdn-snaps) 1)) 0)
                        (lambda () (set-box! gdn-rests (+ (unbox gdn-rests) 1)) 0)
                        (lambda (_n . _r) (set-box! gdn-repls (+ (unbox gdn-repls) 1)) 0)
                        (lambda (_t _tp _sd) (values 20 0))
                        #t
                        (lambda (n) (set-box! gdn-fused (+ (unbox gdn-fused) n)) 0))))
          (check na => 3)
          (check nf => 0)
          (check (unbox pos-b) => 8)
          (check (unbox gdn-snaps) => 1)
          (check (unbox gdn-rests) => 0)
          (check (unbox gdn-repls) => 0)
          (check (unbox gdn-fused) => 3))))

    (test-case "3. Graph-dispatch-spec revision-fenced shape memo speedup & invalidation"
      (flush-graph-dispatch-spec-cache!)
      (let* ((st0 (graph-dispatch-spec-cache-stats))
             (p1  (spec-qmm-plan 2 8 #t 2560 2560)))
        (do ((i 0 (fx+ i 1))) ((fx= i 482))
          (spec-qmm-plan 2 8 #t 2560 2560))
        (let ((st1 (graph-dispatch-spec-cache-stats)))
          (check (pair? p1) => #t)
          (check (cdr (assq 'entries st1)) => 1)
          (check (fx>= (fx- (cdr (assq 'hits st1)) (cdr (assq 'hits st0))) 482) => #t))
        (flush-graph-dispatch-spec-cache!)
        (let ((st2 (graph-dispatch-spec-cache-stats)))
          (check (cdr (assq 'entries st2)) => 0)
          (check (fx> (cdr (assq 'live-rev st2)) (cdr (assq 'live-rev st0))) => #t))))

    (test-case "4. Generation-versioned Ascent lineage DAG verification cache equivalence & O(1) hit"
      (let* ((sess (create-causal-lineage-session 8 3))
             (r1   (causal-lineage-verify-dag sess 0))
             (t0   (time->seconds (current-time)))
             (r2   (causal-lineage-verify-dag sess 0))
             (s1   (causal-lineage-session-summary sess))
             (s2   (causal-lineage-session-summary sess))
             (dt-ms (* (- (time->seconds (current-time)) t0) 1000.0)))
        (check (equal? r1 r2) => #t)
        (check (hash-ref s1 "ascent_dag_valid") => #t)
        (check (hash-ref s2 "ascent_dag_valid") => #t)
        ;; Cached summary + verify must complete in well under 50 ms (vs ~2500 ms uncached!)
        (check (< dt-ms 50.0) => #t)
        ;; Verify mutation bumps generation version and refreshes Ascent cleanly
        (causal-lineage-step-and-seal! sess 1 1 #f)
        (let ((r3 (causal-lineage-verify-dag sess 0)))
          (check (cdr (assq 'valid? r3)) => #t))))

    (test-case "5. 6-Actor concurrent stress across wave governor, resets, close, and shape memo"
      (let* ((gov   (create-epistemic-wave-governor 'stress-gov 6500))
             (memo  (create-shape-plan-memo 'stress-memo))
             (res   (%spawn-and-join
                      (list
                        ;; Actors 1..3: rapid select + observe under varying draft lengths & latencies
                        (lambda ()
                          (let lp ((i 0) (ok? #t))
                            (if (or (fx>= i 400) (not ok?)) ok?
                              (let-values (((b ep) (epistemic-wave-governor-select-batch!
                                                     gov (fxmodulo i 32) 31 64 32)))
                                (epistemic-wave-governor-observe-wave!
                                  gov ep b (fxmodulo i (fxmax 1 b)) (fx+ 15000 (fx* b 2000)))
                                (lp (fx+ i 1)
                                    (and (canonical-batch? b)
                                         (fx<= b (fx+ (fxmodulo i 32) 1))))))))
                        (lambda ()
                          (let lp ((i 0) (ok? #t))
                            (if (or (fx>= i 400) (not ok?)) ok?
                              (let-values (((b ep) (epistemic-wave-governor-select-batch!
                                                     gov (fxmodulo (fx* i 3) 32) 15 32 32)))
                                (epistemic-wave-governor-observe-wave!
                                  gov ep b 0 45000)
                                (lp (fx+ i 1)
                                    (and (canonical-batch? b)
                                         (fx<= b 16)))))))
                        (lambda ()
                          (let lp ((i 0) (ok? #t))
                            (if (or (fx>= i 300) (not ok?)) ok?
                              (begin
                                (when (fx= (fxmodulo i 50) 0)
                                  (epistemic-wave-governor-reset! gov))
                                (let ((tel (epistemic-wave-governor-telemetry gov)))
                                  (lp (fx+ i 1)
                                      (fx= (cdr (assq 'waves-governed tel))
                                           (fx+ (cdr (assq 'b1-waves tel))
                                                (cdr (assq 'batched-waves tel))))))))))
                        ;; Actors 4..5: concurrent shape-plan-memo reads + solves
                        (lambda ()
                          (let lp ((i 0) (ok? #t))
                            (if (or (fx>= i 500) (not ok?)) ok?
                              (let* ((k (list 'linear 'q4_0 (if (even? i) 8 16) 2560 2560 #t))
                                     (v (shape-plan-memo-get-or-solve! memo k (lambda () (cons 'plan k)))))
                                (lp (fx+ i 1) (and (pair? v) (eq? (car v) 'plan)))))))
                        (lambda ()
                          (let lp ((i 0) (ok? #t))
                            (if (or (fx>= i 500) (not ok?)) ok?
                              (let* ((k (list 'glu 'q4_0 (if (even? i) 4 16) 9216 2560 #t))
                                     (v (shape-plan-memo-get-or-solve! memo k (lambda () (cons 'glu-plan k)))))
                                (lp (fx+ i 1) (and (pair? v) (eq? (car v) 'glu-plan)))))))
                        ;; Actor 6: periodic profile revision bumps
                        (lambda ()
                          (let lp ((i 0) (ok? #t))
                            (if (or (fx>= i 40) (not ok?)) ok?
                              (let ((r (shape-plan-memo-bump-rev! memo)))
                                (lp (fx+ i 1) (fx>= r 2))))))))))
        (check (%all-ok? res) => #t)
        ;; Verify turn-boundary rearm lifts collapsed alpha-bp while preserving learned latencies
        (let* ((rg (create-epistemic-wave-governor 'rearm-gov 1000))
               (l8 (epistemic-wave-governor-bucket-lat-us rg 8)))
          (check (epistemic-wave-governor-begin-turn! rg) => +wave-default-alpha-bp+)
          (check (epistemic-wave-governor-bucket-lat-us rg 8) => l8))
        ;; Close governor atomically & verify sticky closed invariants
        (check (epistemic-wave-governor-close! gov) => #t)
        (check (epistemic-wave-governor-close! gov) => #f)
        (check (epistemic-wave-governor-closed? gov) => #t)
        (let-values (((b ep) (epistemic-wave-governor-select-batch! gov 31 31 64 32)))
          (check b => 1)
          (check (epistemic-wave-governor-observe-wave! gov ep 8 7 40000) => #f))
        (let ((tel (epistemic-wave-governor-telemetry gov)))
          (check (cdr (assq 'waves-governed tel))
                 => (fx+ (cdr (assq 'b1-waves tel)) (cdr (assq 'batched-waves tel)))))))))
