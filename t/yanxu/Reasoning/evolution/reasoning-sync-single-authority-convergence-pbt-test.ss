;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Reasoning Epistemic Sync Governor & Total Zero-Raw-Mutex
;;; Reasoning Closure Verification Suite
;;; (`t/yanxu/Reasoning/evolution/reasoning-sync-single-authority-convergence-pbt-test.ss`).
;;;
;;; Verifies:
;;;   1. Declarative `Std.Testing` Property-Based Tests, O-const complexity law,
;;;      and hotpath microbenchmark via `define-algorithm-spec`.
;;;   2. Yuanxu Feature `(evolution +reasoning-sync-governor)` contract &
;;;      tracked CLOS-MOP specialization across serving regimes.
;;;   3. All six defect closures across `reasoning/evolution/`,
;;;      `reasoning/lineage/`, and `reasoning/temporal-causality/`:
;;;      - Unconditional atomic counters & fault-unwind evolution publish/reset
;;;      - Channel-drained once-stopped self-evolution daemon, off-lock apply
;;;        callback reentrancy, and no-follow bounded lineage/snapshot I/O
;;;      - Continuation-abort-safe federation locks across directory/mesh/gov
;;;      - Escape-safe delta/EMA telemetry samplers and wave-window harvest
;;;      - Acquire/release atomic lazy-once Ascent oracles & wait-free effect box
;;;      - Escape-safe exclusive device-mount lease & causal-world clone
;;;   4. Multi-actor concurrent contention stress tests on native `:std/sync`.

(export ReasoningEpistemicSyncConvergenceSpec.
        reasoning-sync-single-authority-pbt-test
        reasoning-sync-single-authority-redteam-and-stress-test)

(import :std/test
        :std/sync/atomic
        :std/sync/threads
        :tao3k/kontinuum/std/ops/completion-gate
        (only-in :clan/poo/object .@ .o .mix .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/decision-head-uma-lease-governor
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/reasoning/evolution/engine
        :tao3k/kontinuum/reasoning/evolution/overclock-pareto
        :tao3k/kontinuum/reasoning/evolution/regime-champion-memory
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/lineage/declarative-engine
        :tao3k/kontinuum/reasoning/evolution/workload-feedback-mutator
        :tao3k/kontinuum/reasoning/evolution/wave-window-meter
        :tao3k/kontinuum/reasoning/evolution/ascent-evolution-federation-oracle
        :tao3k/kontinuum/reasoning/evolution/reasoning-sync-governor
        :tao3k/kontinuum/reasoning/evolution/features/reasoning-sync-governor/types
        :tao3k/kontinuum/reasoning/evolution/features/reasoning-sync-governor/objects
        :tao3k/kontinuum/reasoning/evolution/features/reasoning-sync-governor/interface
        :tao3k/kontinuum/reasoning/lineage/ascent-lineage-oracle
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/runtime/decode/expert-trigger
        :tao3k/kontinuum/reasoning/decision-head/decision-head-backend
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop)

(def (%make-temp-dir tag)
  (let ((d (string-append "/tmp/kont-reasoning-sync-" tag "-"
                          (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000)))))))
    (create-directory* d)
    d))

(def (%write-text! path str)
  (call-with-output-file path
    (lambda (p)
      (display str p)
      (force-output p))))

;; ============================================================================
;; 1. Declarative Std.Testing Algorithm Verification Specification
;; ============================================================================

(define-algorithm-spec ReasoningEpistemicSyncConvergenceSpec. [AlgorithmVerificationSpec.]
  (engine: ReasoningSyncGovernorCoordinator.)
  (feature: 'reasoning-sync-governor)

  (properties
    (property "snapshot-read-admission-rejects-symlinks-and-oversize"
      (spec)
      (trials: 64)
      (seed: 801)
      ((byte-len (gen-fixnum-range 0 200000))
       (max-cap  (gen-fixnum-range 1 100000)))
      (and (not (reasoning-sync-snapshot-read-admitted? #f byte-len max-cap))
           (eq? (reasoning-sync-snapshot-read-admitted? #t byte-len max-cap)
                (fx<= byte-len max-cap))))

    (property "snapshot-write-admission-rejects-existing-non-regular"
      (spec)
      (trials: 32)
      (seed: 802)
      ((ex?  (gen-bool))
       (reg? (gen-bool)))
      (eq? (reasoning-sync-snapshot-write-admitted? ex? reg?)
           (or (not ex?) reg?)))

    (property "publish-budget-conserves-peer-reserve"
      (spec)
      (trials: 64)
      (seed: 803)
      ((free  (gen-fixnum-range 0 2048))
       (extra (gen-fixnum-range -64 1024))
       (res   (gen-fixnum-range 0 512)))
      (if (fx< extra 0)
        (not (reasoning-sync-publish-budget-admitted? free extra res #t))
        (eq? (reasoning-sync-publish-budget-admitted? free extra res #t)
             (fx>= (fx- free extra) res))))

    (property "daemon-tick-and-oracle-and-device-lease-gates-fail-closed"
      (spec)
      (trials: 32)
      (seed: 804)
      ((stopped? (gen-bool))
       (closed?  (gen-bool))
       (built?   (gen-bool))
       (pub?     (gen-bool))
       (owner    (gen-fixnum-range 0 4))
       (cid      (gen-fixnum-range 0 4)))
      (and (eq? (reasoning-sync-daemon-tick-admitted? stopped? closed?)
                (and (not stopped?) (not closed?)))
           (eq? (reasoning-sync-oracle-read-tear-free? built? pub?)
                (or (not pub?) built?))
           (eq? (reasoning-sync-device-lease-admitted? #t owner cid)
                (and (fx= owner 0) (fx> cid 0)))
           (not (reasoning-sync-device-lease-admitted? #f 0 1))
           (not (reasoning-sync-off-lock-apply-admitted? #t))
           (reasoning-sync-off-lock-apply-admitted? #f))))

  (complexity
    (law "wait-free-think-effect-dispatch-o-const"
      (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (_sz)
        (set-ascent-think-effect-dispatcher! #f)
        #t)
      (op: (_st _sz)
        (ascent-think-dispatch-effect! 'probe-tag #f (lambda () 42)))))

  (benchmarks
    (benchmark "wait-free-think-effect-atomic-dispatch"
      (spec)
      (iters: 20000)
      (warmup: 2000)
      (samples: 3)
      (setup: ()
        (set-ascent-think-effect-dispatcher! #f)
        #t)
      (op: (_st)
        (ascent-think-dispatch-effect! 'probe-tag #f (lambda () 42))))))

(define-algorithm-test-suite reasoning-sync-single-authority-pbt-test
  "Reasoning.Evolution Single-Authority Epistemic Sync Governor PBT, O-const & Benchmark"
  ReasoningEpistemicSyncConvergenceSpec.)

;; ============================================================================
;; 2. Feature Contract, CLOS-MOP, Red-Team Closures & Multi-Actor Stress Tests
;; ============================================================================

(def reasoning-sync-single-authority-redteam-and-stress-test
  (test-suite "ReasoningEpistemicSync: Feature Contract, 6 Defect Closures & Multi-Actor Stress"

    (test-case "Yuanxu Feature (+reasoning-sync-governor) sealed contract & tracked CLOS-MOP dispatch"
      (check (element? ReasoningEpistemicSyncContract ReasoningSyncGovernorCoordinator.) => #t)
      (let ((refined (EnableReasoningSyncGovernor (.o))))
        (check (element? ReasoningSyncGovernorFeatureScopeType refined) => #t)
        (check (.@ (.@ refined reasoning-sync-governor) feature) => +reasoning-sync-governor-feature-id+)
        (check (eq? (.@ (.@ refined reasoning-sync-governor) engine) ReasoningSyncGovernorCoordinator.) => #t))
      (check (engine-contract-admissible? ReasoningSyncGovernorCoordinator.
                                          '((raw-reasoning-mutexes . 0) (max-lock-depth . 1)
                                            (off-lock-apply? . #t) (oracle-acquire-release? . #t)))
             => #t)
      (check (engine-contract-admissible? ReasoningSyncGovernorCoordinator.
                                          '((raw-reasoning-mutexes . 1) (max-lock-depth . 1)
                                            (off-lock-apply? . #t) (oracle-acquire-release? . #t)))
             => #f)
      (let ((cold-spec (engine-specialize ReasoningSyncGovernorCoordinator. ColdNoveltyServingRegime.))
            (barr-spec (engine-specialize ReasoningSyncGovernorCoordinator. RecurrentBarrierServingRegime.)))
        (check (cdr (assq 'strategy cold-spec)) => 'wait-free-atomic-oracle-and-effect-dispatch)
        (check (cdr (assq 'strategy barr-spec)) => 'channel-drained-daemon-and-prompt-safe-federation))
      (let ((caps (engine-capabilities ReasoningSyncGovernorCoordinator.)))
        (check (and (memq 'zero-raw-reasoning-mutexes caps)
                    (memq 'unwind-safe-evolution-publish caps)
                    (memq 'channel-drained-self-evolution-daemon caps)
                    (memq 'acquire-release-ascent-oracle-publish caps)
                    #t)
               => #t)))

    (test-case "Closure 1: Unconditional atomic counters & fault-unwind evolution publish/reset never leak locks"
      ;; 6-actor concurrent counter + oneshot contention storm
      (let ((ctr  (make-fx-counter 0))
            (cell (make-oneshot-cell))
            (wins (make-fx-counter 0)))
        (let ((actors
               (map (lambda (_i)
                      (spawn/name 'reasoning-atomic-storm
                        (lambda ()
                          (when (oneshot-cell-claim! cell)
                            (fx-counter-add! wins 1))
                          (let lp ((k 0))
                            (when (fx< k 100)
                              (fx-counter-add! ctr 1)
                              (lp (fx+ k 1)))))))
                    '(0 1 2 3 4 5))))
          (for-each thread-join! actors)
          (check (fx-counter-ref ctr) => 600)
          (check (fx-counter-ref wins) => 1)
          (check (oneshot-cell-state cell) => 'consumed)))
      ;; Actuator fault inside evolution-engine-reset-worker! MUST unwind publish-mutex cleanly!
      (let* ((boom? (box #t))
             (hw    (make-evolution-hw-actuator
                      (lambda () #f)
                      (lambda (_op _src _fn _d _bs _to) (hash ("worker_healthy" #t)))
                      (lambda (_op _src _fn _d _bs) 1)
                      (lambda ()
                        (when (unbox boom?)
                          (set-box! boom? #f)
                          (error "injected-rollback-reset-fault")))
                      (lambda () 0)))
             (eng   (make-live-evolution-engine 16 4 hw))
             (threw? (with-catch (lambda (_) #t)
                                 (lambda () (evolution-engine-reset-worker! eng) #f))))
        (check threw? => #t)
        ;; Subsequent reset + admit MUST proceed immediately without deadlock!
        (let ((r-ok (evolution-engine-reset-worker! eng)))
          (check (hash-get r-ok "status") => "reset-ok"))
        (let ((adm (evolution-engine-admit!
                     eng
                     (hash ("artifact_sha256" "sha256:post-fault-admit")
                           ("trust_domain" "managed-logic")
                           ("certified" #t)
                           ("expected_epoch" 1)
                           ("extra_workspace_cells" 2)
                           ("producer_digest" (producer-digest->hash (make-producer-digest 1 0 1 16)))))))
          (check (hash-get adm "status") => "published")
          (check (hash-get adm "published_epoch") => 2))))

    (test-case "Closure 2: Self-evolution daemon off-lock apply, FIFO stop drain, post-stop reject & symlink guard"
      (let* ((base-strat (.mix (.o name: 'baseline-safe
                                   amx-pretrans-pct: 25
                                   spec-tree-pct: 25
                                   cow-prefix-pct: 25
                                   lookahead-ring-pct: 25
                                   cooldown-epochs: 2
                                   host-reserve-bytes: 134217728
                                   predicted-tok-s: 120
                                   predicted-host-avail-bytes: 536870912
                                   ulp0-clean?: #t)
                               OverclockStrategyCandidate.))
             (ctrl     (new-self-evolution-controller base-strat 67108864 2))
             (snap-ok? (box #f))
             (apply-fn (lambda (_strat)
                         ;; Re-enters controller snapshot directly: MUST NOT deadlock (off-lock apply)!
                         (let ((s (self-evolution-controller-snapshot ctrl)))
                           (when (hash-table? s)
                             (set-box! snap-ok? #t)))))
             (cand     (.mix (.o name: 'fast-promoted
                                 amx-pretrans-pct: 40
                                 spec-tree-pct: 30
                                 cow-prefix-pct: 15
                                 lookahead-ring-pct: 15
                                 cooldown-epochs: 2
                                 host-reserve-bytes: 134217728
                                 predicted-tok-s: 250
                                 predicted-host-avail-bytes: 536870912
                                 ulp0-clean?: #t)
                             OverclockStrategyCandidate.))
             (win      (make-overclock-telemetry-window 120 100 0 0 0 0 536870912 0 #t))
             (dm       (start-self-evolution-daemon! ctrl apply-fn)))
        (let ((r1 (trigger-self-evolution-tick! dm win (list cand))))
          (check (self-evolution-step-result-promoted? r1) => #t)
          (check (unbox snap-ok?) => #t))
        ;; Stop daemon cleanly; post-stop tick MUST fail closed immediately instead of hanging!
        (stop-self-evolution-daemon! dm)
        (let ((post-err? (with-catch (lambda (_) #t)
                                     (lambda () (trigger-self-evolution-tick! dm win '()) #f))))
          (check post-err? => #t))
        ;; No-follow symlink rejection on lineage save/load & declarative snapshot save/load
        (let* ((dir     (%make-temp-dir "lineage"))
               (real-f  (string-append dir "/real.json"))
               (sym-f   (string-append dir "/link.json")))
          (%write-text! real-f "{}")
          (create-symbolic-link real-f sym-f)
          (check (with-catch (lambda (_) #t) (lambda () (self-evolution-save-lineage! ctrl sym-f) #f)) => #t)
          (check (with-catch (lambda (_) #t) (lambda () (self-evolution-load-lineage sym-f) #f)) => #t)
          (check (self-evolution-restore-lineage! ctrl sym-f) => #f)
          (check (with-catch (lambda (_) #t)
                             (lambda () (evolution-save-snapshot! EvolutionEngineSpec sym-f EvolutionEngine.) #f))
                 => #t)
          (check (with-catch (lambda (_) #t)
                             (lambda () (evolution-load-snapshot EvolutionEngineSpec sym-f EvolutionEngine.) #f))
                 => #t))))

    (test-case "Closure 3 & 4: Escape-safe telemetry samplers, wave meter & concurrent harvest stress"
      (let* ((raw-box (box (hash ("hits" 10) ("gauge" 5))))
             (ds      (make-delta-metrics-sampler (lambda () (unbox raw-box)) '("hits")))
             (ef      (make-ema-metrics-filter ds 50 '("hits"))))
        (let ((m1 (ef)))
          (check (hash-get m1 "hits") => 10))
        (set-box! raw-box (hash ("hits" 30) ("gauge" 7)))
        (let ((m2 (ef)))
          (check (hash-get m2 "hits") => 15)))
      ;; 4-actor concurrent wave-meter recording + harvest with negative host-avail clamp
      (let* ((meter   (new-wave-window-meter))
             (err-box (box #f))
             (actors
              (map (lambda (_i)
                     (spawn/name 'wave-meter-stress
                       (lambda ()
                         (with-catch
                           (lambda (e) (set-box! err-box e))
                           (lambda ()
                             (let lp ((k 0))
                               (when (fx< k 50)
                                 (wave-meter-record-wave! meter 8 1000)
                                 (lp (fx+ k 1)))))))))
                   '(0 1 2 3))))
        (for-each thread-join! actors)
        (check (unbox err-box) => #f)
        (let ((w (wave-meter-harvest-window! meter (hash ("hot_pool_dispatch_hits" 5)) -100 0 #t)))
          (check (overclock-telemetry-window-host-avail-bytes w) => 0)
          (check (>= (overclock-telemetry-window-tok-s w) 0) => #t))))

    (test-case "Closure 5: Concurrent Ascent oracle acquire/release init storm & wait-free effect dispatch"
      ;; Invalid non-procedure effect dispatcher MUST be rejected fail-closed
      (check (with-catch (lambda (_) #t) (lambda () (set-ascent-think-effect-dispatcher! 'bad-fn) #f)) => #t)
      (set-ascent-think-effect-dispatcher! (lambda (tag _p _d) tag))
      (check (ascent-think-dispatch-effect! 'verified-effect #f (lambda () 'fallback)) => 'verified-effect)
      (set-ascent-think-effect-dispatcher! #f)
      (check (ascent-think-dispatch-effect! 'verified-effect #f (lambda () 'fallback)) => 'fallback)
      ;; 6 concurrent actors hammering all 4 Ascent oracle modules simultaneously
      (let* ((err-box (box #f))
             (spec    (make-ascent-think-spec
                        '((s a o))
                        '((a b))
                        '()
                        '((s b o))))
             (actors
              (map (lambda (aid)
                     (spawn/name 'ascent-oracle-storm
                       (lambda ()
                         (with-catch
                           (lambda (e) (set-box! err-box e))
                           (lambda ()
                             (let lp ((k 0))
                               (when (fx< k 15)
                                 (case (fxmodulo (fx+ aid k) 4)
                                   ((0)
                                    (let* ((res  (ascent-verify-federation-peer-eligibility
                                                   (list '((same-subcluster? . #t)) '((same-subcluster? . #t)))
                                                   defederated-sovereign?: #f))
                                           (elig (cdr (assq 'eligible-indices res))))
                                      (unless (equal? elig '(0 1)) (error "fed-oracle-unexpected" res))))
                                   ((1)
                                    (let ((v (ascent-verify-lineage-dag
                                               (list (hash ("generation" 0) ("policy_name" "root")
                                                           ("parent_policy_name" "root")
                                                           ("parity_pct" 100) ("drift_ppm" 0))
                                                     (hash ("generation" 1) ("policy_name" "g1")
                                                           ("parent_policy_name" "root")
                                                           ("parity_pct" 100) ("drift_ppm" 0)))
                                               1 rollback-target: 0)))
                                      (unless (cdr (assq 'valid? v)) (error "lin-oracle-failed" v))))
                                   ((2)
                                    (let ((tv (ascent-deduce-think-state spec '())))
                                      (unless (and (ascent-think-verdict? tv)
                                                   (pair? (ascent-think-verdict-solved-goals tv)))
                                        (error "think-oracle-failed"))))
                                   (else
                                    (let ((cr (ascent-analyze-causal-experts
                                                '(1 2) '(1) '() '((1 . 2)) '(1) '() '())))
                                      (unless (causal-expert-trigger-report? cr)
                                        (error "causal-expert-oracle-failed")))))
                                 (lp (fx+ k 1)))))))))
                   '(0 1 2 3 4 5))))
        (for-each thread-join! actors)
        (check (unbox err-box) => #f)))

    (test-case "Closure 6: Device-mount lease unwind & non-resident rejection + concurrent causal-world clone"
      (let* ((mu    (make-completion-fifo-gate 'test-dev-lease))
             (ul    (uma-lease-create))
             (mnt   (make-decision-head-device-mount
                      #f 'portable-cpu #f 'linear-probe #f #f 8 64
                      #f #f #f #f #f #f #f
                      0 0 0 0 0 0 '() 0 0 #f 0 0 #f 0 0 #f
                      0 0 0 0 0 0 0 0 0 0 0 0
                      (make-u8vector 64 0) (make-f32vector 8 0.0) 0.0
                      mu ul #t))
             (boom? (with-catch (lambda (_) #t)
                                (lambda ()
                                  (with-decision-head-device-lease! mnt (lambda (_a _g) (error "lease-body-boom")))
                                  #f))))
        (check boom? => #t)
        ;; Both mutex AND UMA lease MUST be released cleanly after exception!
        (check (uma-lease-owner ul) => 0)
        (check (with-decision-head-device-lease! mnt (lambda (_a g) (fx> g 0))) => #t)
        ;; Non-resident mount MUST be rejected fail-closed!
        (set! (decision-head-device-mount-resident? mnt) #f)
        (check (with-catch (lambda (_) #t)
                           (lambda () (with-decision-head-device-lease! mnt (lambda (_a _g) #f)) #f))
               => #t))
      ;; 4-actor concurrent causal-world clone stress
      (let* ((w       (create-causal-world '()))
             (err-box (box #f))
             (actors
              (map (lambda (_i)
                     (spawn/name 'world-clone-stress
                       (lambda ()
                         (with-catch
                           (lambda (e) (set-box! err-box e))
                           (lambda ()
                             (let lp ((k 0))
                               (when (fx< k 30)
                                 (let ((c (causal-world-clone w)))
                                   (unless (causal-world? c) (error "clone-failed")))
                                 (lp (fx+ k 1)))))))))
                   '(0 1 2 3))))
        (for-each thread-join! actors)
        (check (unbox err-box) => #f)))

    (test-case "Closure 7: Persisted RegimeChampionMemory..load-json! isolates & atomically accounts corrupt/non-hash faults"
      (let* ((dir      (%make-temp-dir "rcm-load-fault"))
             (absent-p (string-append dir "/absent.json"))
             (bad-p    (string-append dir "/corrupt.json"))
             (arr-p    (string-append dir "/non-hash.json"))
             (good-p   (string-append dir "/valid.json"))
             (rm       (make-regime-champion-memory '())))
        (%write-text! bad-p "{truncated-json")
        (%write-text! arr-p "[1, 2, 3]")
        ;; 1. Absent file is a clean zero-fault cold start.
        (check (.call rm .load-json! absent-p 0 1) => 0)
        (check (hash-get (.call rm .snapshot) "load_faults_total") => 0)
        ;; 2. Corrupted JSON fails closed with 0 restored and increments load_faults_total to 1.
        (check (.call rm .load-json! bad-p 0 1) => 0)
        (check (hash-get (.call rm .snapshot) "load_faults_total") => 1)
        ;; 3. Non-hash JSON payload fails closed with 0 restored and increments load_faults_total to 2.
        (check (.call rm .load-json! arr-p 0 1) => 0)
        (check (hash-get (.call rm .snapshot) "load_faults_total") => 2)
        ;; 4. Valid saved checkpoint loads cleanly without incrementing load_faults_total.
        (check (.call rm .save-json! good-p) => #t)
        (check (.call rm .load-json! good-p 0 1) => 0)
        (check (hash-get (.call rm .snapshot) "load_faults_total") => 2)
        (for-each (lambda (p) (when (file-exists? p) (delete-file p)))
                  (list bad-p arr-p good-p))
        (when (file-exists? dir) (delete-directory dir))))))
