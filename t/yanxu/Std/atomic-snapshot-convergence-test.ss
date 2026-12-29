;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End & Multi-Thread Concurrency Verification for Atomic Snapshot
;;; Convergence and `StrataQsbrHooksCap.` POO CLOS-MOP
;;; (`t/yanxu/Std/atomic-snapshot-convergence-test.ss`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/capability-mop
        :tao3k/kontinuum/std/contracts/strata-qsbr-hooks-capability
        :tao3k/kontinuum/runtime/concurrency/continuation-registry
        :tao3k/kontinuum/runtime/emmu-kv/moe-strata-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/server/wire/hw-calibration
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/self-spec-core
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/server/scheduler-plane/online-profile-tuner)

(export atomic-snapshot-convergence-test)

(def atomic-snapshot-convergence-test
  (test-suite "Atomic Snapshot Convergence & StrataQsbrHooksCap POO-MOP"
    (test-case "StrataQsbrHooksCap CLOS-MOP contract, scoped unwind & orthogonal CAS"
      (unregister-strata-qsbr-hooks-capability!)
      ;; Reject malformed non-struct / non-procedure slots fail-closed (ZERO Any).
      (check-exception
        (make-strata-qsbr-hooks-capability 'bad-reg 42 #f #f)
        true)
      (check-exception
        (make-strata-qsbr-hooks-capability 'bad-probe #f "not-a-proc" #f)
        true)
      (check-exception
        (make-strata-qsbr-hooks-capability 'bad-fib #f #f 99)
        true)

      (let* ((reg (make-parked-continuation-registry))
             (cur-fn (lambda () reg))
             (fib-fn (lambda () 77)))
        (moe-strata-attach-continuation-registry! reg)
        (moe-strata-attach-current-registry-probe! cur-fn)
        (moe-strata-attach-actor-min-epoch-probe! fib-fn)

        (check (eq? (moe-strata-attached-continuation-registry) reg) => #t)
        (let-values (((r c f) (active-strata-qsbr-hooks-values)))
          (check (eq? r reg) => #t)
          (check (eq? c cur-fn) => #t)
          (check (eq? f fib-fn) => #t))

        ;; Scoped actor override must restore prior capability even on exception.
        (let* ((reg2 (make-parked-continuation-registry))
               (ov-cap (make-strata-qsbr-hooks-capability 'scoped-ov reg2 #f #f)))
          (check-exception
            (with-strata-qsbr-hooks-capability
              ov-cap
              (lambda ()
                (check (eq? (moe-strata-attached-continuation-registry) reg2) => #t)
                (error "intentional-scoped-failure")))
            true)
          (check (eq? (moe-strata-attached-continuation-registry) reg) => #t))

        ;; 4-thread concurrent orthogonal CAS stress: thread 1 toggles registry,
        ;; thread 2 toggles fiber probe, threads 3-4 read tear-free snapshots.
        (let* ((iters 400)
               (bad? (box #f))
               (t1 (spawn
                     (lambda ()
                       (let lp ((i 0))
                         (when (< i iters)
                           (moe-strata-attach-continuation-registry!
                             (if (even? i) reg #f))
                           (lp (+ i 1)))))))
               (t2 (spawn
                     (lambda ()
                       (let lp ((i 0))
                         (when (< i iters)
                           (moe-strata-attach-actor-min-epoch-probe!
                             (if (even? i) fib-fn #f))
                           (lp (+ i 1)))))))
               (t3 (spawn
                     (lambda ()
                       (let lp ((i 0))
                         (when (< i iters)
                           (let-values (((r c f) (active-strata-qsbr-hooks-values)))
                             (unless (and (or (not r) (eq? r reg))
                                          (eq? c cur-fn)
                                          (or (not f) (eq? f fib-fn)))
                               (set-box! bad? #t)))
                           (lp (+ i 1))))))))
          (thread-join! t1)
          (thread-join! t2)
          (thread-join! t3)
          (check (unbox bad?) => #f))

        (moe-strata-attach-continuation-registry! #f)
        (moe-strata-attach-current-registry-probe! #f)
        (moe-strata-attach-actor-min-epoch-probe! #f)))

    (test-case "SpecPolicySnapshot lock-free CAS fail-closed digest & monotonic gen"
      (spec-policy-reset!)
      (check (spec-policy-active-generation) => 0)
      (check (spec-policy-active-digest) => 0)

      (let ((w1 (u32vector 1 2 3 4)))
        ;; Bad expected digest must fail closed without advancing generation.
        (check (spec-policy-install-u32! w1 4 999999999) => 0)
        (check (spec-policy-active-generation) => 0)
        (check (spec-policy-active-digest) => 0)

        ;; Auto-digest (0) succeeds and increments generation monotonically.
        (check (spec-policy-install-u32! w1 4 0) => 1)
        (let ((d1 (spec-policy-active-digest)))
          (check (> d1 0) => #t)
          (check (spec-policy-active-generation) => 1)
          ;; Concurrent writers + wait-free readers must maintain monotonic gen.
          (let* ((t1 (spawn
                       (lambda ()
                         (let lp ((i 0))
                           (when (< i 100)
                             (spec-policy-install-u32! w1 4 d1)
                             (lp (+ i 1)))))))
                 (t2 (spawn
                       (lambda ()
                         (let lp ((i 0))
                           (when (< i 100)
                             (spec-policy-install-u32! w1 4 d1)
                             (lp (+ i 1)))))))
                 (monotone? (box #t))
                 (t3 (spawn
                       (lambda ()
                         (let lp ((i 0) (last-g 0))
                           (when (< i 200)
                             (let ((g (spec-policy-active-generation))
                                   (d (spec-policy-active-digest)))
                               (unless (and (>= g last-g) (= d d1))
                                 (set-box! monotone? #f))
                               (lp (+ i 1) g))))))))
            (thread-join! t1)
            (thread-join! t2)
            (thread-join! t3)
            (check (unbox monotone?) => #t)
            (check (spec-policy-active-generation) => 201))))
      (spec-policy-reset!)
      (check (spec-policy-active-generation) => 0))

    (test-case "HwCalibState lock-free CAS EWMA, Phase N1 self-heal & tear-free metrics"
      (reset-hw-calibration-stats!)
      (record-prefill-wave-feedback! 64 512 42.0)
      (let ((m1 (adaptive-prefill-config-metrics)))
        (check (hash-ref m1 "pf_last_obs_ms") => 42.0)
        (check (> (hash-ref m1 "pf_last_pred_ms") 0.0) => #t)
        (check (>= (hash-ref m1 "pf_feedback_updates") 1) => #t))

      ;; Phase N1 self-heal contracts t1_min_env_ms monotonically and keeps
      ;; itl_budget_ms strictly within [55.0, 220.0].
      (let ((before (hash-ref (adaptive-prefill-config-metrics) "t1_min_env_ms")))
        (record-plain-wave-feedback! 1 8.0 #t)
        (let* ((after-m (adaptive-prefill-config-metrics))
               (after-env (hash-ref after-m "t1_min_env_ms"))
               (after-itl (hash-ref after-m "itl_budget_ms")))
          (check (<= after-env before) => #t)
          (check (and (>= after-itl 55.0) (<= after-itl 220.0)) => #t)))

      ;; Concurrent feedback writers + metrics reader must never tear.
      (let* ((ok? (box #t))
             (tw (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (< i 150)
                         (record-prefill-wave-feedback! 64 512 (+ 30.0 (exact->inexact (modulo i 20))))
                         (record-plain-wave-feedback! 2 (+ 9.0 (exact->inexact (modulo i 5))) #t)
                         (lp (+ i 1)))))))
             (tr (spawn
                   (lambda ()
                     (let lp ((i 0))
                       (when (< i 150)
                         (let* ((m (adaptive-prefill-config-metrics))
                                (sc (hash-ref m "pf_scale_ewma"))
                                (b  (hash-ref m "itl_budget_ms")))
                           (unless (and (>= sc 0.65) (<= sc 2.50)
                                        (>= b 55.0) (<= b 220.0))
                             (set-box! ok? #f)))
                         (lp (+ i 1))))))))
        (thread-join! tw)
        (thread-join! tr)
        (check (unbox ok?) => #t))
      (reset-hw-calibration-stats!))

    (test-case "SelfSpecConfig, RuntimeProfileState & OnlineProfileTuner atomic snapshots"
      (configure-self-spec! "looped" 1.8 0.75 12 0)
      (check (self-spec-mode) => "looped")
      (check (self-spec-enabled?) => #t)
      (check (self-spec-window) => 8)
      (check (self-spec-target-passes) => 1)
      (check (set-self-spec-window-cap! 20) => 15)
      (check (self-spec-window) => 15)
      (check (self-spec-mode) => "looped")
      (configure-self-spec! "off" 1.5 0.70 1 3)

      (reset-server-runtime-profile!)
      (let ((hp (runtime-profile-health-payload)))
        (check (hash-ref hp "installed") => #f)
        (check (hash-ref hp "generation") => 0))
      (let-values (((ok? _reason) (hotswap-server-runtime-profile! '())))
        (check ok? => #f))
      (let-values (((ok? _reason) (rollback-server-runtime-profile!)))
        (check ok? => #f))

      (reset-online-profile-tuner!)
      (check (online-tuner-preempted-count) => 0))))
