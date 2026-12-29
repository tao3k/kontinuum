;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout Integration Suite: ADR-0059 Stage X-1 Unified Scheme Concurrency
;;; Substrate (`runtime/concurrency/features/actor-executor/executor.ss`), POO Concurrency/MemoryEnvelope
;;; Hot-Swap Propagation, Lane A/B/C Execution, and SRFI-226 Delimited-
;;; Continuation Memory-Pressure Preemption & 1-Shot Guard Custody.

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/os/pid
        :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/kv-slice-worker/worker
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile)

(export unified-actor-executor-and-continuation-test)

(def (%mk-exec-test-env)
  (let* ((tok-path (string-append "/tmp/kont-exec-tok-" (number->string (getpid)) "-"
                                  (number->string (inexact->exact (floor (* (now-s) 1000)))) ".json"))
         (_ (call-with-output-file tok-path
              (lambda (op)
                (display
                  (string-append
                    "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
                    "\"model\":{\"type\":\"BPE\",\"vocab\":{"
                    "\"<|im_end|>\":0,\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"e\":5,\"f\":6,\"g\":7"
                    "},\"merges\":[]}}")
                  op))))
         (tok (c-kont-tok-load tok-path))
         (_ (when (file-exists? tok-path) (delete-file tok-path)))
         (V (c-kont-tok-vocab-size tok))
         (m (c-kont-model-create-hybrid-ssm 4 32 4 2 1 4 8 8 4 "SSSA" 0 0 0 64 V 4 9059))
         (_ (check (c-kont-model-set-ssm-pool-config m 0 1) => 0))
         (bpb (c-kont-model-kv-block-bytes m))
         (ssb (c-kont-model-ssm-pool-slot-bytes m))
         (a (emmu-arena-create 64 bpb))
         (_ (check (emmu-arena-attach-ssm-pool! a 16 ssb) => 0))
         (eng (c-kont-engine-create "cpu" m a 32 64))
         (bctx (c-kont-batch-ctx-create m 32 64))
         (bctx-pf (c-kont-batch-ctx-create m 32 64))
         (radix (radix-create a 128))
         (st (make-server-state
               "synth-exec-hybrid-ssm" m tok (make-vector 10 -1) a eng bctx bctx-pf radix
               16 64 64 bpb 4 32
               (make-hash-table) (make-hash-table)
               (create-fact-store) (create-graph-kv-store) #f
               (make-completion-fifo-gate 'kont-exec-q) #f '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               "audit" "native_0ulp" #t 1
               '() '() (make-atomic-fxbox 0)
               #f -1 #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values st tok m a eng bctx bctx-pf radix)))

(def (%destroy-exec-test-env! tok m a eng bctx bctx-pf radix)
  (reset-server-runtime-profile!)
  (reset-memory-governor!)
  (actor-exec-shutdown!)
  (radix-destroy! radix)
  (c-kont-batch-ctx-destroy bctx-pf)
  (c-kont-batch-ctx-destroy bctx)
  (c-kont-engine-destroy eng)
  (emmu-arena-destroy! a)
  (c-kont-model-destroy m)
  (c-kont-tok-destroy tok))

(def unified-actor-executor-and-continuation-test
  (test-suite "ADR-0059 Stage X-1: Unified Scheme Concurrency Substrate & SRFI-226 Fiber Plane"

    (test-case "1. POO Concurrency + MemoryEnvelope hot-swap propagates live & fails closed"
      (reset-server-runtime-profile!)
      (reset-memory-governor!)
      (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-exec-test-env)))
        (dynamic-wind
          void
          (lambda ()
            (let ((cp1 (install-server-runtime-profile! st)))
              (check (actor-exec-policy-installed?) => #t)
              (check (actor-exec-cutoff 'cold-dfa) => 4)
              (check (actor-exec-cutoff 'warm-dfa) => 64)
              (check (kv-slice-slabs-config) => 192)
              (check (actor-exec-cont-vm-quanta) => 1)
              ;; Atomic multi-axis hot-swap: concurrency + memory-envelope + serving
              (let-values (((ok? cp2)
                            (hotswap-server-runtime-profile!
                              '((min-batch-cold-dfa . 8)
                                (min-batch-sample . 6)
                                (kv-slice-slabs . 96)
                                (cont-vm-quanta-per-tick . 3)
                                (max-unified-mb . 4096)
                                (soft-pct . 78)
                                (hard-pct . 90)
                                (crit-pct . 97)
                                (rolling-cold-layers . 12)))))
                (check ok? => #t)
                (check (not (= (compiled-runtime-profile-bundle-digest cp1)
                               (compiled-runtime-profile-bundle-digest cp2))) => #t)
                (check (actor-exec-cutoff 'cold-dfa) => 8)
                (check (actor-exec-cutoff 'sample) => 6)
                (check (kv-slice-slabs-config) => 96)
                (check (actor-exec-cont-vm-quanta) => 3)
                (check (memory-governor-budget-mb) => 4096)
                (check (memory-governor-rolling-cold-layers) => 12)
                ;; Health payload exposes unified concurrency_policy & memory_envelope
                (let ((hp (runtime-profile-health-payload)))
                  (check (hash-table? (hash-get hp "concurrency_policy")) => #t)
                  (check (hash-get (hash-get hp "memory_envelope") "max_unified_mb") => 4096)
                  (check (hash-get (hash-get hp "memory_envelope") "rolling_cold_layers") => 12)))
              ;; Fail-closed: non-monotonic watermarks MUST reject without mutating live state!
              (let-values (((ok-bad err)
                            (hotswap-server-runtime-profile!
                              '((soft-pct . 95) (hard-pct . 90)))))
                (check ok-bad => #f)
                (check (cadr err) => 'non-monotonic-watermarks)
                (check (memory-governor-budget-mb) => 4096))
              ;; Fail-closed: non-hot-swappable concurrency slots MUST reject!
              (let-values (((ok-bad2 err2)
                            (hotswap-server-runtime-profile! '((pool-workers . 12)))))
                (check ok-bad2 => #f)
                (check (cadr err2) => 'slot-not-hot-swappable))))
          (lambda ()
            (%destroy-exec-test-env! tok m a eng bctx bctx-pf radix)))))

    (test-case "2. Lane A: Persistent CPU pool honors live POO cutoffs with 100% deterministic parity"
      (actor-exec-reset!)
      (let* ((n 64)
             (out-par (make-s32vector n 0))
             (out-inl (make-s32vector n 0))
             (pol-par (make-concurrency-profile-desc 'par-4 4 64 4 4 4 64 2 2 192 1 1))
             (pol-inl (make-concurrency-profile-desc 'inl-100 4 64 4 4 4 64 100 2 192 1 1)))
        (actor-exec-install-policy! pol-par +ref-mem-envelope-unbounded+)
        (let ((ran-p? (actor-exec-parallel-range!
                        'sample n
                        (lambda (_tid _sbuf lo hi)
                          (let lp ((i lo))
                            (when (fx< i hi)
                              (s32vector-set! out-par i (fx+ (fx* i i) 7))
                              (lp (fx+ i 1))))))))
          (check ran-p? => #t))
        ;; Hot-swap cutoff above `n` -> MUST execute inline with zero wakeup and identical output!
        (actor-exec-install-policy! pol-inl +ref-mem-envelope-unbounded+)
        (let ((ran-p2? (actor-exec-parallel-range!
                         'sample n
                         (lambda (_tid _sbuf lo hi)
                           (let lp ((i lo))
                             (when (fx< i hi)
                               (s32vector-set! out-inl i (fx+ (fx* i i) 7))
                               (lp (fx+ i 1))))))))
          (check ran-p2? => #f))
        (let cmp ((i 0))
          (when (fx< i n)
            (check (s32vector-ref out-par i) => (s32vector-ref out-inl i))
            (cmp (fx+ i 1))))
        (let ((m (actor-exec-metrics)))
          (check (>= (hash-get m "lane_a_parallel_waves") 1) => #t)
          (check (>= (hash-get m "lane_a_inline_waves") 1) => #t))
        (actor-exec-shutdown!)))

    (test-case "3. Lane B: Unified async IO lane executes thunks + custom handlers & joins cleanly"
      (actor-exec-reset!)
      (let* ((pol (make-concurrency-profile-desc 'io-2 4 64 4 4 4 64 2 2 192 2 1))
             (_ (actor-exec-install-policy! pol +ref-mem-envelope-unbounded+))
             (started (actor-exec-start-io-lanes!))
             (c1 (actor-exec-io-submit! 'f-rdadvise (lambda () (+ 52 12))))
             (c2 (actor-exec-io-submit! 'bad-io (lambda () (error "simulated io fault"))))
             (c-custom (make-completion)))
        (check started => 2)
        (actor-exec-io-register-handler!
          'mock-slice
          (lambda (msg)
            (completion-post! (vector-ref msg 1) (* (vector-ref msg 2) 3))))
        (channel-put (actor-exec-io-channel) (vector 'mock-slice c-custom 14))
        (check (completion-wait! c1) => '(ok . 64))
        (check (car (completion-wait! c2)) => 'err)
        (check (completion-wait! c-custom) => 42)
        (let ((m (actor-exec-metrics)))
          (check (hash-get m "io_prefetch_lanes_active") => 2)
          (check (>= (hash-get m "lane_b_completed") 2) => #t)
          (check (>= (hash-get m "lane_b_errors") 1) => #t))
        ;; Idempotent clean shutdown joins all Lane B threads
        (actor-exec-shutdown-io-lanes!)
        (actor-exec-shutdown-io-lanes!)
        (check (actor-exec-io-channel) => #f)
        (check (hash-get (actor-exec-metrics) "io_prefetch_lanes_active") => 0)))

    (test-case "4. Lane C: SRFI-226 Delimited-Continuation layer-slice yield, 92% preemption & 1-shot guard"
      (actor-exec-reset!)
      (actor-exec-install-policy! +ref-concurrency-default+ +ref-mem-envelope-27b-4g+)
      (let ((sched (create-kont-actor-scheduler 'test-27b-wave)))
        ;; (a) Multi-step delimited yield/resume simulating hot [0..52) -> F_RDADVISE -> cold [52..64)
        (let-values (((st1 fb1)
                      (actor-exec-run-actor!
                        sched 0
                        (lambda ()
                          (let* ((hot-sum 520)
                                 (ev1 (actor-exec-actor-yield! sched 'layer-slice '(52 . 64)))
                                 (cold-sum (+ hot-sum (if (eq? ev1 'cold-ready) 120 0)))
                                 (ev2 (actor-exec-actor-yield! sched 'io-wait 'evict-cold)))
                            (list cold-sum ev2))))))
          (check st1 => 'suspended)
          (check (suspended-actor? fb1) => #t)
          (check (suspended-actor-reason fb1) => 'layer-slice)
          (check (suspended-actor-payload fb1) => '(52 . 64))
          (check (actor-exec-scheduler-suspended-count sched) => 1)
          ;; Resume step 1 -> yields again at 'io-wait
          (let-values (((st2 fb2) (actor-exec-resume-actor! sched fb1 'cold-ready)))
            (check st2 => 'suspended)
            (check (suspended-actor-reason fb2) => 'io-wait)
            ;; Double-resume of fb1 MUST fail closed via lock-free 3-state one-shot guard!
            (let-values (((st-dup _) (actor-exec-resume-actor! sched fb1 'cold-ready)))
              (check st-dup => 'already-settled))
            ;; Resume step 2 -> completes cleanly with preserved lexical state!
            (let-values (((st3 res3) (actor-exec-resume-actor! sched fb2 'evicted)))
              (check st3 => 'done)
              (check res3 => '(640 evicted))
              (check (actor-exec-scheduler-suspended-count sched) => 0))))

        ;; (b) 92% Hard-watermark preemption: priority=0 yields, priority=1 runs uninterrupted!
        (let-values (((st-hi res-hi)
                      (actor-exec-run-actor!
                        sched 1
                        (lambda ()
                          (let ((gate (actor-exec-maybe-preempt-on-pressure! sched 2 1)))
                            (cons 'high-prio gate))))))
          (check st-hi => 'done)
          (check res-hi => '(high-prio . continued)))

        (let-values (((st-lo fb-lo)
                      (actor-exec-run-actor!
                        sched 0
                        (lambda ()
                          (let ((gate (actor-exec-maybe-preempt-on-pressure! sched 2 0)))
                            (cons 'low-prio gate))))))
          (check st-lo => 'suspended)
          (check (suspended-actor-reason fb-lo) => 'mem-pressure)
          ;; While still at hard pressure (2), drain resumes 0 fibers
          (let-values (((rc0 _outs0) (actor-exec-drain-mem-preempted! sched 2 8)))
            (check rc0 => 0))
          ;; Once MemoryGovernor drops back to normal/soft (1), drain resumes & completes fiber!
          (let-values (((rc1 outs1) (actor-exec-drain-mem-preempted! sched 1 8)))
            (check rc1 => 1)
            (check (cadr (car outs1)) => 'done)
            (check (caddr (car outs1)) => '(low-prio . pressure-cleared))))

        ;; (c) Abort prevents late resume fail-closed
        (let-values (((st-ab fb-ab)
                      (actor-exec-run-actor!
                        sched 0
                        (lambda () (actor-exec-actor-yield! sched 'mem-pressure 2)))))
          (check st-ab => 'suspended)
          (check (actor-exec-abort-actor! sched fb-ab) => #t)
          (check (actor-exec-abort-actor! sched fb-ab) => #f)
          (let-values (((st-late _) (actor-exec-resume-actor! sched fb-ab 'too-late)))
            (check st-late => 'already-settled)))

        (let ((m (actor-exec-metrics)))
          (check (>= (hash-get m "lane_c_yields") 4) => #t)
          (check (>= (hash-get m "lane_c_resumes") 3) => #t)
          (check (>= (hash-get m "lane_c_mem_preemptions") 2) => #t)
          (check (>= (hash-get m "lane_c_aborts") 1) => #t))))))
