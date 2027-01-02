;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure PBT & Adversarial Conformance Suite for `std/lease/execution-residency-governor.ss`.

(import :std/test
        :tao3k/kontinuum/std/lease/execution-residency-governor)

(export execution-residency-governor-pure-pbt-test)

(def execution-residency-governor-pure-pbt-test
  (test-suite "execution-residency-governor pure PBT & generational handle pool"
    (test-case "5-mode C4 hierarchy, pressure contraction, and breaker-immune reclaim"
      (let ((pol DefaultExecutionResidencyPolicy.))
        (execution-residency-telemetry-reset!)
        (check (exec-residency-mode pol #f #f 3 #t) => 'zero-gpu-reclaim-bypass)
        (check (exec-residency-mode pol #f #t 0 #f) => 'fail-closed-breaker-deny)
        (check (exec-residency-mode pol #t #f 0 #f) => 'fail-closed-breaker-deny)
        (check (exec-residency-mode pol #t #t 2 #f) => 'pressure-contracted-execution)
        (check (exec-residency-mode pol #t #t 3 #f) => 'pressure-contracted-execution)
        (check (exec-residency-mode pol #t #t 1 #f) => 'platform-bounded-execution)
        (check (exec-residency-mode pol #t #t 0 #f) => 'full-platform-execution)
        (check (exec-residency-mode pol #t #t -5 #f) => 'full-platform-execution)

        ;; Decode wave, prewarm, engine batch, DRAM restore, and immune reclaim
        (check (exec-residency-decode-wave-admit? pol #t #t 2) => #t)
        (check (exec-residency-decode-wave-admit? pol #t #t 3) => #f)
        (check (exec-residency-decode-wave-admit? pol #f #t 0) => #f)
        (check (exec-residency-prewarm-admit? pol #t #t 1) => #t)
        (check (exec-residency-prewarm-admit? pol #t #t 2) => #f)
        (check (exec-residency-engine-batch-admit? pol #t #t 2) => #t)
        (check (exec-residency-engine-batch-admit? pol #t #t 3) => #f)
        (check (exec-residency-dram-restore-admit? pol #t #t 2) => #t)
        (check (exec-residency-dram-restore-admit? pol #t #t 3) => #f)
        (check (exec-residency-dram-reclaim-admit? pol #f #f 3) => #t)

        ;; Gamma, mcone stratum width, think step budget, cooperative ticket wait
        (check (exec-residency-decode-gamma pol 16 #t #t 3) => 0)
        (check (exec-residency-decode-gamma pol 16 #t #t 2) => 2)
        (check (exec-residency-decode-gamma pol 16 #t #t 1) => 8)
        (check (fx>= (exec-residency-decode-gamma pol 4 #t #t 0) 4) => #t)
        (check (exec-residency-decode-gamma pol -3 #t #t 0) => 0)
        (check (exec-residency-mcone-stratum-width pol 8 #f #t 0) => 0)
        (check (exec-residency-mcone-stratum-width pol 8 #t #t 3) => 1)
        (check (exec-residency-mcone-stratum-width pol 8 #t #t 2) => 2)
        (check (exec-residency-mcone-stratum-width pol 8 #t #t 1) => 4)
        (check (exec-residency-mcone-stratum-width pol 8 #t #t 0) => 8)
        (check (exec-residency-think-step-budget pol 100 #f #t 0) => 0)
        (check (exec-residency-think-step-budget pol 100 #t #t 3) => 16)
        (check (exec-residency-think-step-budget pol 100 #t #t 2) => 50)
        (check (exec-residency-think-step-budget pol 40 #t #t 2) => 32)
        (check (exec-residency-think-step-budget pol 100 #t #t 0) => 100)
        (check (exec-residency-ticket-wait-continue? pol #t #t 1 5 10) => #t)
        (check (exec-residency-ticket-wait-continue? pol #t #t 1 10 10) => #f)
        (check (exec-residency-ticket-wait-continue? pol #t #t 3 0 10) => #f)
        (check (exec-residency-ticket-wait-continue? pol #t #t 0 0 0) => #t)
        (check (fx>= (cdr (assq 'reclaim-bypasses (execution-residency-telemetry-snapshot))) 1) => #t)))

    (test-case "generational device handle pool recycling and ABA/UAF rejection"
      (let* ((pool (new-device-handle-pool))
             (bad0 (device-handle-pool-acquire-buf! pool 0))
             (t1   (device-handle-pool-acquire-buf! pool 4096))
             (t2   (device-handle-pool-acquire-buf! pool 8192)))
        (check bad0 => #f)
        (check (device-handle-token? t1) => #t)
        (check (device-handle-token? t2) => #t)
        (check (device-handle-pool-valid-token? pool t1) => #t)
        (check (device-handle-pool-valid-token? pool t2) => #t)
        ;; Release t1 and verify stale double-release is rejected (ABA/UAF fence)
        (check (device-handle-pool-release-buf! pool t1) => #t)
        (check (device-handle-pool-valid-token? pool t1) => #f)
        (check (device-handle-pool-release-buf! pool t1) => #f)
        ;; Re-acquire <= 4096 recycles t1's slot with strictly greater generation
        (let ((t3 (device-handle-pool-acquire-buf! pool 2048)))
          (check (device-handle-token? t3) => #t)
          (check (device-handle-token-slot-id t3) => (device-handle-token-slot-id t1))
          (check (fx> (device-handle-token-generation t3) (device-handle-token-generation t1)) => #t)
          (check (device-handle-pool-valid-token? pool t1) => #f)
          (check (device-handle-pool-valid-token? pool t3) => #t)
          ;; Weight binding and PSO resolution track live counters
          (check (fx>= (device-handle-pool-bind-weight! pool) 0) => #t)
          (check (fx>= (device-handle-pool-resolve-pso! pool) 0) => #t)
          (let ((st (device-handle-pool-stats pool)))
            (check (cdr (assq 'allocated-bufs st)) => 2)
            (check (cdr (assq 'live-bufs st)) => 2)
            (check (cdr (assq 'recycles st)) => 1)
            (check (cdr (assq 'denials st)) => 1)
            (check (cdr (assq 'live-weights st)) => 1)
            (check (cdr (assq 'live-psos st)) => 1))
          (check (device-handle-pool-release-buf! pool t3) => #t)
          (check (device-handle-pool-release-buf! pool t2) => #t))))))
