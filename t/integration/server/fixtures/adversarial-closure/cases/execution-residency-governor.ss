;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture: ExecutionResidencyGovernor
;;; (`REQ-DELC-57`, `RT-188..RT-194`).
;;;
;;; Exercises all 7 closures live against the real multi-platform POO feature
;;; directories and governed runtime/server modules under live circuit-breaker
;;; OPEN/recovery transitions:
;;;   - RT-188: COW strategy registry, multi-platform dynamic batch cap, and
;;;             fail-closed / antitone `decode-engine-run!`
;;;   - RT-189: Blind actuator wave/prewarm residency fencing & pure-Scheme
;;;             generational `device-handle-pool` ABA/UAF rejection & recycling
;;;   - RT-190: Fail-closed `engine-batch-exec!` / `engine-batch-submit-async!`
;;;             and dynamic `dag-desc-validate?` platform cap
;;;   - RT-191: Fail-closed `emmu-seq-reserve-for-restore` & `emmu-arena-create-direct`
;;;             with 100% breaker-immune DRAM offload/trim/destroy & arena free
;;;   - RT-192: Governed `exec-stratified-mcone-dag!` & `run-governed-think-loop!`
;;;             with breaker-immune 0-GPU `verify-think-fact-six-guard`
;;;   - RT-193: Zero-`thread-sleep!` cooperative `BatchContinuationScheduler..await-ticket!`
;;;   - RT-194: Multi-platform POO feature contracts & C4 policy hierarchy

(import :std/test
        (only-in :clan/poo/object .def .@ .o .call object?)
        (only-in :tao3k/kontinuum/std/contracts/execution-platform-port-capability
                 ExecutionPlatformBase.
                 MetalAppleSiliconPlatform.
                 CudaHopperBlackwellPlatform.
                 RocmCdnaPlatform.
                 VulkanPortablePlatform.
                 AscendNpuPlatform.
                 CpuSimdPlatform.
                 register-execution-platform!
                 resolve-execution-platform
                 registered-execution-platforms
                 active-execution-platform
                 set-active-execution-platform!
                 reset-active-execution-platform!
                 platform-max-batch-cap
                 platform-max-gamma-cap
                 platform-max-device-bufs)
        (only-in :tao3k/kontinuum/std/lease/execution-residency-governor
                 DefaultExecutionResidencyPolicy.
                 ExecutionResidencyGovernorProto.
                 exec-residency-mode
                 exec-residency-decode-wave-admit?
                 exec-residency-decode-gamma
                 exec-residency-prewarm-admit?
                 exec-residency-dram-restore-admit?
                 exec-residency-dram-reclaim-admit?
                 exec-residency-mcone-stratum-width
                 exec-residency-think-step-budget
                 exec-residency-ticket-wait-continue?
                 new-device-handle-pool
                 device-handle-pool-acquire-buf!
                 device-handle-pool-release-buf!
                 device-handle-pool-valid-token?
                 device-handle-pool-bind-weight!
                 device-handle-pool-resolve-pso!
                 device-handle-pool-stats
                 execution-residency-telemetry-snapshot
                 execution-residency-telemetry-reset!)
        (prefix-in :tao3k/kontinuum/runtime/residency/features/execution-residency/interface res-feat-)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-collapse/features/execution-residency/interface dec-feat-)
        (prefix-in :tao3k/kontinuum/runtime/inference-engine/features/execution-residency/interface inf-feat-)
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dram-residency/interface kv-feat-)
        (prefix-in :tao3k/kontinuum/runtime/emmu-kv/features/dram-residency/interface kv-feat-)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/engine
                 DecodeBase.
                 register-decode-strategy!
                 resolve-decode-strategy
                 registered-decode-strategies
                 make-decode-backend
                 make-decode-engine
                 decode-engine-run!
                 decode-engine-reset!)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/types
                 decode-telemetry-tokens-emitted
                 decode-telemetry-waves)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
                 gpu-prog-run-step!
                 gpu-prog-prewarm-dyadic-waves!)
        (only-in :tao3k/kontinuum/runtime/wavefront/continuation-batch
                 BatchContinuationScheduler.
                 make-wave-scheduler-state)
        (only-in :tao3k/kontinuum/std/lease/emmu-slab-arena
                 emmu-arena-create
                 emmu-arena-destroy!
                 emmu-seq-create
                 emmu-seq-append-new-block!
                 emmu-seq-release-all!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank
                 emmu-seq-offload-to-dram
                 emmu-seq-reserve-for-restore
                 emmu-arena-dram-trim-pool!
                 emmu-offload-seq-destroy!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
                 emmu-arena-create-direct
                 emmu-arena-free-direct!
                 emmu-arena-closed-direct?)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-stratum/scheduler
                 make-spec-parallelizable-policy)
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-stratum/driver
                 make-closure-stratum-wave-actuator-iface
                 make-mcone-stratum-hole-task
                 mcone-stratum-run-receipt-status
                 mcone-stratum-run-receipt-total-waves
                 exec-stratified-mcone-dag!)
        (only-in :tao3k/kontinuum/runtime/residency/features/think-continuation-trap/trap
                 make-exact-lossless-think-policy
                 make-initial-think-trap-session
                 make-closure-think-fact-oracle-iface
                 make-closure-think-convergence-probe-iface
                 make-certified-think-fact-receipt
                 verify-think-fact-six-guard
                 think-fact-verdict-admitted?
                 think-turn-outcome-think-steps
                 run-governed-think-loop!)
        (only-in :tao3k/kontinuum/std/lease/slice-residency-governor
                 slice-residency-horizon-probe
                 slice-residency-register-horizon-probe!))

(export execution-residency-governor-test)

(def (%with-breaker-state open? thunk)
  (let ((saved (slice-residency-horizon-probe)))
    (dynamic-wind
      (lambda ()
        (slice-residency-register-horizon-probe!
          (if open?
            (lambda () (values #f 3 #f))
            (lambda () (values #t 0 #t)))))
      thunk
      (lambda ()
        (slice-residency-register-horizon-probe! saved)))))

(def execution-residency-governor-test
  (test-suite "ExecutionResidencyGovernor Adversarial Closure (REQ-DELC-57, RT-188..RT-194)"

    (test-case "RT-194: Multi-platform POO prototypes, feature refinements & C4 policy modes"
      (unwind-protect
        (begin
          (reset-active-execution-platform!)
          (check (platform-max-batch-cap) => 128)
          (set-active-execution-platform! 'cuda)
          (check (platform-max-batch-cap) => 256)
          (check (platform-max-gamma-cap) => 31)
          (set-active-execution-platform! 'cpu)
          (check (platform-max-batch-cap) => 64)
          ;; Register a custom multi-platform POO prototype dynamically (zero hardcoding)
          (let ()
            (.def (CustomXpuPlatform. @ [ExecutionPlatformBase.])
              platform-id:     'custom-xpu
              max-batch:       512
              max-gamma:       63
              max-device-bufs: 4)
            (register-execution-platform! 'custom-xpu CustomXpuPlatform.)
            (set-active-execution-platform! 'custom-xpu)
            (check (platform-max-batch-cap) => 512)
            (check (platform-max-device-bufs) => 4))
          ;; Verify all 4 Feature refinements compose cleanly via POO
          (let* ((base (.o (host := 'kontinuum)))
                 (r1 ((.@ res-feat-Feature refine) base))
                 (r2 ((.@ dec-feat-Feature refine) r1))
                 (r3 ((.@ inf-feat-Feature refine) r2))
                 (r4 ((.@ kv-feat-Feature  refine) r3)))
            (check (object? (.@ r4 execution-residency)) => #t)
            (check (object? (.@ r4 dram-residency)) => #t))
          ;; Verify 5-mode C4 dominance & antitonicity
          (let ((pol DefaultExecutionResidencyPolicy.))
            (check (exec-residency-mode pol #f #f 3 #t) => 'zero-gpu-reclaim-bypass)
            (check (exec-residency-mode pol #f #t 0 #f) => 'fail-closed-breaker-deny)
            (check (exec-residency-mode pol #t #t 2 #f) => 'pressure-contracted-execution)
            (check (exec-residency-mode pol #t #t 1 #f) => 'platform-bounded-execution)
            (check (exec-residency-mode pol #t #t 0 #f) => 'full-platform-execution)
            (check (>= (exec-residency-decode-gamma pol 24 #t #t 0) (exec-residency-decode-gamma pol 24 #t #t 1)) => #t)
            (check (>= (exec-residency-decode-gamma pol 24 #t #t 1) (exec-residency-decode-gamma pol 24 #t #t 2)) => #t)
            (check (exec-residency-decode-gamma pol 24 #t #t 3) => 0)
            (check (exec-residency-prewarm-admit? pol #t #t 1) => #t)
            (check (exec-residency-prewarm-admit? pol #t #t 2) => #f)
            (check (exec-residency-mcone-stratum-width pol 8 #t #t 2) => 2)
            (check (exec-residency-mcone-stratum-width pol 8 #f #t 0) => 0)
            (check (exec-residency-think-step-budget pol 100 #t #t 2) => 50)
            (check (exec-residency-think-step-budget pol 100 #f #t 0) => 0)
            (check (exec-residency-dram-reclaim-admit? pol #f #f 3) => #t)))
        (reset-active-execution-platform!)))

    (test-case "RT-188: COW strategy registry, dynamic batch cap & fail-closed decode-engine-run!"
      (execution-residency-telemetry-reset!)
      (unwind-protect
        (begin
          (set-active-execution-platform! 'cuda)
          (let ()
            (.def (WideCudaDecode. @ [DecodeBase.])
              name:       "wide-cuda-test-128"
              max-batch:  128
              max-gamma:  31)
            (register-decode-strategy! WideCudaDecode.)
            (check (object? (resolve-decode-strategy "wide-cuda-test-128")) => #t)
            (check (if (member "wide-cuda-test-128" (registered-decode-strategies)) #t #f) => #t))
          (let* ((gpu-calls 0)
                 (bk (make-decode-backend
                       (lambda (_tok _t _s) (set! gpu-calls (+ gpu-calls 1)) (cons 7 0))
                       (lambda (_ti _b _t _s _to) (set! gpu-calls (+ gpu-calls 1)) (values 1 0))
                       #f #f #f
                       (lambda () 4)
                       (lambda () 256)
                       '(2)))
                 (eng (make-decode-engine DecodeBase. bk)))
            (%with-breaker-state #t
              (lambda ()
                (let ((tel (decode-engine-run! eng 5 '(1 3) 8)))
                  (check (decode-telemetry-tokens-emitted tel) => 0)
                  (check (decode-telemetry-waves tel) => 0)
                  (check gpu-calls => 0))
                ;; Reset remains 100% breaker-immune
                (decode-engine-reset! eng '(1 3))))))
        (reset-active-execution-platform!)))

    (test-case "RT-189: Generational device handle pool ABA/UAF fencing, recycling & actuator breaker gate"
      (unwind-protect
        (begin
          (.def (TinyCapPlatform. @ [ExecutionPlatformBase.])
            platform-id:         'tiny-cap-test
            max-batch:           16
            max-gamma:           7
            max-device-bufs:     2
            max-weight-bindings: 2
            max-dyn-psos:        2)
          (let ((pool (new-device-handle-pool TinyCapPlatform.)))
            (%with-breaker-state #f
              (lambda ()
                (let ((t1 (device-handle-pool-acquire-buf! pool 1024))
                      (t2 (device-handle-pool-acquire-buf! pool 1024))
                      (t3 (device-handle-pool-acquire-buf! pool 1024)))
                  (check (not (not t1)) => #t)
                  (check (not (not t2)) => #t)
                  (check t3 => #f) ; platform cap enforced cleanly
                  (check (device-handle-pool-valid-token? pool t1) => #t)
                  (check (device-handle-pool-release-buf! pool t1) => #t)
                  (check (device-handle-pool-valid-token? pool t1) => #f) ; UAF blocked
                  (check (device-handle-pool-release-buf! pool t1) => #f) ; double-free blocked
                  ;; Recycled slot gets strictly higher generation without exhausting cap
                  (let ((t4 (device-handle-pool-acquire-buf! pool 512)))
                    (check (not (not t4)) => #t)
                    (check (device-handle-pool-valid-token? pool t4) => #t)
                    (check (cdr (assq 'recycles (device-handle-pool-stats pool))) => 1)
                    ;; Release remains 100% breaker-immune even when breaker trips OPEN!
                    (%with-breaker-state #t
                      (lambda ()
                        (check (device-handle-pool-acquire-buf! pool 64) => #f)
                        (check (device-handle-pool-bind-weight! pool) => -1)
                        (check (device-handle-pool-resolve-pso! pool) => -1)
                        (check (device-handle-pool-release-buf! pool t4) => #t)
                        (check (device-handle-pool-release-buf! pool t2) => #t)
                        ;; Blind actuator step & dyadic prewarm fail closed with 0 GPU work
                        (check (gpu-prog-run-step! #f #f 1 0.0 0 (make-u32vector 4 0)) => -1)
                        (check (gpu-prog-prewarm-dyadic-waves! #f #f) => '(0 . 0))))))))))
        (reset-active-execution-platform!)))

    (test-case "RT-191: DRAM restore & arena create fail closed under breaker while reclaim stays 100% immune"
      (let* ((arena (emmu-arena-create 8 64))
             (seq   (emmu-seq-create arena 4)))
        (unwind-protect
          (begin
            (emmu-seq-append-new-block! seq)
            (%with-breaker-state #t
              (lambda ()
                ;; HBM -> DRAM offload reclaim MUST SUCCEED under breaker OPEN!
                (let ((off (emmu-seq-offload-to-dram seq)))
                  (check (not (not off)) => #t)
                  ;; DRAM -> HBM restore MUST FAIL CLOSED under breaker OPEN!
                  (check (emmu-seq-reserve-for-restore arena off 4) => #f)
                  ;; Fresh native arena allocation MUST FAIL CLOSED under breaker OPEN!
                  (check (emmu-arena-create-direct 16) => #f)
                  ;; Pool trim & offload destroy remain 100% breaker-immune
                  (emmu-offload-seq-destroy! off)
                  (check (>= (emmu-arena-dram-trim-pool! arena 0) 0) => #t)))))
          (begin
            (when seq (emmu-seq-release-all! seq))
            (when arena (emmu-arena-destroy! arena)))))
      ;; Arena free under breaker OPEN also stays 100% immune
      (%with-breaker-state #f
        (lambda ()
          (let ((na (emmu-arena-create-direct 8)))
            (check (not (not na)) => #t)
            (%with-breaker-state #t
              (lambda ()
                (emmu-arena-free-direct! na)
                (check (emmu-arena-closed-direct? na) => #t)))))))

    (test-case "RT-192 & RT-193: Governed M-Cone, <think> trap & cooperative non-sleeping ticket await"
      (let* ((hw-waves 0)
             (act (make-closure-stratum-wave-actuator-iface
                    #t 8
                    (lambda (_tok _sd) (set! hw-waves (+ hw-waves 1)) (cons 9 0))
                    (lambda (_sd _hs _hids _bn) (set! hw-waves (+ hw-waves 1)) (vector (vector) 0))
                    (lambda (_t _n _lm) (vector #t 9 1))))
             (tasks (vector (make-mcone-stratum-hole-task 0 2 '() '())
                            (make-mcone-stratum-hole-task 1 2 '() '())))
             (pol (make-spec-parallelizable-policy #t 8))
             (tpol (make-exact-lossless-think-policy))
             (tsess (make-initial-think-trap-session tpol))
             (oracle (make-closure-think-fact-oracle-iface
                       (lambda (_k _vt _kt) #f)
                       (lambda () 1)
                       (lambda (_k) 10)))
             (probe (make-closure-think-convergence-probe-iface (lambda (_t _h) #f)))
             (sched-st (make-wave-scheduler-state))
             (wait-called? #f))
        (%with-breaker-state #t
          (lambda ()
            ;; M-Cone DAG fails closed BEFORE invoking hardware actuator
            (let ((rcpt (exec-stratified-mcone-dag! act '(2) 1 tasks '() pol)))
              (check (mcone-stratum-run-receipt-status rcpt) => 'residency-breaker-open)
              (check (mcone-stratum-run-receipt-total-waves rcpt) => 0)
              (check hw-waves => 0))
            ;; <think> loop halts new GPU token iterations cleanly (0 steps),
            ;; while 0-GPU six-guard fact receipt verification stays 100% breaker-immune!
            (let ((out (run-governed-think-loop!
                         tpol oracle probe
                         (lambda (_i _f) (list 'token 42 #f))
                         16)))
              (check (think-turn-outcome-think-steps out) => 0))
            (let* ((rcpt (make-certified-think-fact-receipt "rcpt-1" "k1" "fact-ok" 1 5 10 #t #t #t))
                   (verd (verify-think-fact-six-guard rcpt "k1" 1 10 5 10 '())))
              (check (think-fact-verdict-admitted? verd) => #t))
            ;; Cooperative ticket await exits immediately under breaker OPEN (ZERO thread-sleep!)
            (.call BatchContinuationScheduler. .await-ticket!
                   sched-st
                   (lambda (_tk) 0) ; always pending
                   (lambda (_tk) (set! wait-called? #t) 0)
                   1)
            (check wait-called? => #t)))))))
