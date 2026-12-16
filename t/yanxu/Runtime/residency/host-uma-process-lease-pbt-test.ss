;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic & Multi-Thread Cross-Process FIFO Queue PBT for the Machine-Wide
;;; Unified Memory & WindowServer Anti-Swap Admission Guard
;;; (`std/lease/host-uma-process-lease.ss`, `UM-1a..1e`, `[RED-NEG-UM-1..7]`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/contracts/host-thread-port-capability
        :tao3k/kontinuum/std/lease/host-uma-process-lease)

(export host-uma-process-lease-pbt-test)

(def (%mk-tel total avail gpu-cap pres swap page unified?)
  (make-host-memory-telemetry
    total avail avail 4096 0 0 0 0 0 pres 50 gpu-cap swap page 0 0 12 8 4 unified?))

(def host-uma-process-lease-pbt-test
  (test-suite "Cross-Process Unified Memory & WindowServer Anti-Swap FIFO Admission Guard PBT"

    (test-case "UM-1a/1b/1e: 32 GiB M2 Pro WindowServer floor, lazy-mmap race rejection, static fail-closed vs FIFO queue"
      (let* ((tel-idle (%mk-tel 32768 28000 21845 0 0 0 #t))
             (tel-busy (%mk-tel 32768 14768 21845 0 0 0 #t))
             (tel-swap (%mk-tel 32768 28000 21845 0 12 0 #t))
             (tel-crit (%mk-tel 32768 28000 21845 2 0 0 #t))
             (tel-warn (%mk-tel 32768 20000 21845 1 0 0 #t))
             (tel-low  (%mk-tel 32768  4000 21845 0 0 0 #t))
             (peer-a   (make-host-uma-process-reservation "uma-a" 81964 'primary 14746 512 15258 "gemma4" 1))
             (res-mib  (host-uma-windowserver-reserve-mib HostUmaCrossProcessGuard. 32768 #t))
             (cap-mib  (host-uma-effective-cap-mib HostUmaCrossProcessGuard. tel-idle)))
        (check res-mib => 11468)
        (check cap-mib => 21300)
        ;; 1) Single 15,258 MiB primary admitted cleanly!
        (let ((v1 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle '() 'primary 15258 #t 300.0)))
          (check (host-uma-admission-verdict-action v1) => 'admit-now))
        ;; 2) Static impossibility (30,000 MiB > 21,300 MiB) fails closed IMMEDIATELY even with 300s wait!
        (let ((v-stat (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle '() 'primary 30000 #t 300.0)))
          (check (host-uma-admission-verdict-action v-stat) => 'reject-static)
          (check (host-uma-admission-verdict-reason v-stat) => 'reject-model-exceeds-host-uma-cap))
        ;; 3) [RED-NEG-UM-1]: Lazy-mmap 2nd primary queues when wait > 0, fails closed when wait = 0!
        (let ((v-q   (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle (list peer-a) 'primary 15258 #t 300.0))
              (v-nb  (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle (list peer-a) 'primary 15258 #t 0.0))
              (v-aux (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle (list peer-a) 'aux 15258 #t 0.0))
              (v-sm  (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle (list peer-a) 'aux 2560 #t 0.0)))
          (check (host-uma-admission-verdict-action v-q) => 'queue-fifo-wait)
          (check (host-uma-admission-verdict-reason v-q) => 'cross-process-primary-slot-occupied)
          (check (host-uma-admission-verdict-action v-nb) => 'reject-timeout)
          (check (host-uma-admission-verdict-action v-aux) => 'reject-timeout)
          (check (host-uma-admission-verdict-reason v-aux) => 'windowserver-uma-budget-contended)
          ;; Small 2,560 MiB aux (e.g. OpenJEV-4B) fits cleanly alongside 15,258 MiB primary (17,818 <= 21,300)!
          (check (host-uma-admission-verdict-action v-sm) => 'admit-now))
        ;; 4) [RED-NEG-UM-2..3]: External RAM pressure / active swapout / kernel critical block admission!
        (check (host-uma-admission-verdict-action
                 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-busy '() 'primary 15258 #t 0.0))
               => 'reject-timeout)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-swap '() 'aux 2560 #t 0.0))
               => 'active-host-swapout-detected)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-crit '() 'aux 2560 #t 0.0))
               => 'kernel-pressure-critical)
        ;; 5) [RED-NEG-UM-7]: Background cold-reload pressure guard blocks on warn / swap / low floor!
        (check (host-uma-bg-reload-pressure-safe? telemetry: tel-idle) => #t)
        (check (host-uma-bg-reload-pressure-safe? telemetry: tel-warn) => #f)
        (check (host-uma-bg-reload-pressure-safe? telemetry: tel-swap) => #f)
        (check (host-uma-bg-reload-pressure-safe? telemetry: tel-low)  => #f)))

    (test-case "Hermetic flock ledger: Bounded FIFO queueing wake-up, dead-PID reaping & zero-leak release"
      (reset-host-uma-lease-fault-count!)
      (let* ((tel-idle (%mk-tel 32768 28000 21845 0 0 0 #t))
             (hstore   (make-hermetic-host-storage-capability '()))
             (dir      "hermetic-uma-leases-test")
             (t-fn     (lambda () tel-idle))
             (no-peers (lambda (_self _known) '())))
        (with-host-storage-capability hstore
          (lambda ()
            ;; 1) Acquire primary lease A (15,258 MiB).
            (let ((hdl-a (host-uma-acquire-model-lease!
                           "gemma-4-26b.gguf" 4096
                           lease-dir: dir wait-timeout-s: 0.0
                           role-override: 'primary total-mib-override: 15258
                           telemetry-fn: t-fn peer-scan-fn: no-peers)))
              (check (host-uma-lease-handle? hdl-a) => #t)
              ;; 2) Non-blocking (`wait-timeout-s: 0.0`) 2nd primary fails closed immediately!
              (let ((rejected? (with-catch (lambda (_e) #t)
                                 (lambda ()
                                   (host-uma-acquire-model-lease!
                                     "gemma-4-26b-second.gguf" 4096
                                     lease-dir: dir wait-timeout-s: 0.0
                                     role-override: 'primary total-mib-override: 15258
                                     telemetry-fn: t-fn peer-scan-fn: no-peers)
                                   #f))))
                (check rejected? => #t))
              ;; 3) Bounded FIFO Queue Wake-Up: thread B queues with 0 MB allocated,
              ;;    thread A releases after 80ms -> thread B automatically wakes up and succeeds!
              (let* ((b-box (make-atomic-box #f))
                     (th-b  (host-thread-spawn/name
                              'uma-fifo-waiter-b
                              (lambda ()
                                (with-host-storage-capability hstore
                                  (lambda ()
                                    (let ((hdl-b (host-uma-acquire-model-lease!
                                                   "gemma-4-26b-queued.gguf" 4096
                                                   lease-dir: dir wait-timeout-s: 5.0 poll-interval-s: 0.02
                                                   role-override: 'primary total-mib-override: 15258
                                                   telemetry-fn: t-fn peer-scan-fn: no-peers)))
                                      (atomic-box-swap! b-box hdl-b (memory-order acquire-release)))))))))
                (host-thread-receive 0.08 'let-b-enqueue)
                ;; Confirm B is still parked while A holds primary (`b-box = #f`)!
                (check (atomic-box-ref b-box (memory-order acquire)) => #f)
                ;; Release A -> B MUST wake up automatically!
                (check (host-uma-release-model-lease! hdl-a) => #t)
                (host-thread-join! th-b)
                (let ((hdl-b (atomic-box-ref b-box (memory-order acquire))))
                  (check (host-uma-lease-handle? hdl-b) => #t)
                  (check (> (host-uma-lease-handle-waited-ms hdl-b) 10.0) => #t)
                  ;; Release B (idempotent check!) -> live ledger MUST be 100% empty!
                  (check (host-uma-release-model-lease! hdl-b) => #t)
                  (check (host-uma-release-model-lease! hdl-b) => #f)
                  (let-values (((acts waits) (host-uma-inspect-live-ledger lease-dir: dir)))
                    (check (length acts) => 0)
                    (check (length waits) => 0))))
              ;; 4) Dead-PID Self-Healing (`[RED-NEG-UM-4]`): plant a stale dead PID 999999 in ledger
              ;;    and verify `acquire` reaps it automatically!
              (host-storage-call-with-output-file
                (string-append dir "/uma-ledger.dat")
                (lambda (p) (display "ACTIVE|uma-dead-1|999999|primary|14746|512|15258|dead.gguf|1\n" p)))
              (let ((hdl-c (host-uma-acquire-model-lease!
                             "gemma-4-26b-after-crash.gguf" 4096
                             lease-dir: dir wait-timeout-s: 0.0
                             role-override: 'primary total-mib-override: 15258
                             telemetry-fn: t-fn peer-scan-fn: no-peers
                             pid-alive-fn: (lambda (p) (not (= p 999999))))))
                (check (host-uma-lease-handle? hdl-c) => #t)
                (check (host-uma-release-model-lease! hdl-c) => #t))
              ;; 5) Unregistered Cross-Worktree Peer PID Detection:
              ;;    - Active legacy worktree `gxi ... mcone_zero_regression_gate.ss gemma` (PID 81964) IS detected as primary!
              ;;    - Idle 12 MiB `idwr-moe-worker-proc.ss` daemon (PID 21566, 0.2% CPU) is NOT a false positive!
              (let* ((ps-sample (string-append
                                  "21566   0.2  12352 gxi -:p12 t/yanxu/Server/idwr-moe-worker-proc.ss 52460\n"
                                  "81964  18.5 320000 gxi /worktrees/kontinuum-four-dim/mcone_zero_regression_gate.ss gemma\n"))
                     (peers     (host-uma-parse-unregistered-peers ps-sample 1000 '()))
                     (v-blocked (host-uma-classify-admission
                                  HostUmaCrossProcessGuard. tel-idle peers 'primary 15258 #t 300.0)))
                (check (length peers) => 1)
                (check (host-uma-process-reservation-pid (car peers)) => 81964)
                (check (host-uma-process-reservation-role (car peers)) => 'primary)
                (check (host-uma-admission-verdict-action v-blocked) => 'queue-fifo-wait))
              ;; 6) CLOS-MOP slot dependency audit & zero faults!
              (check (pair? (host-uma-cross-process-slot-dependencies)) => #t)
              (check (host-uma-lease-fault-count) => 0))))))

    (test-case "UM-2a..2c: Packed-3D IOGPU fail-closed vs Per-Expert Sliced Sparse-MoE active working set"
      (let* ((tel-live (make-host-memory-telemetry
                         32768 5498 7305 3275 3056 4818 19483 14336 12691 0 77 21845 0 0 0 0 12 8 4 #t))
             (tel-hlth (make-host-memory-telemetry
                         32768 16878 16878 3998 3067 3668 9212 14336 12691 0 79 21845 0 0 0 0 12 8 4 #t))
             (tel-comp (make-host-memory-telemetry
                         32768 2000 7305 3275 3056 4818 19483 14336 12691 0 77 21845 0 0 0 0 12 8 4 #t))
             (g4-pack  (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #f 128 8 "gemma4"))
             (g4-prof  (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 128 8 "gemma4"))
             (d-prof   (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 0 0 "qwen35"))
             (peer-a   (make-host-uma-process-reservation "uma-a" 81964 'primary 13771 640 14411 "gemma4" 1)))
        (check (host-uma-weight-profile-active-working-set-mib g4-pack) => 14411)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission-with-profile
                   HostUmaCrossProcessGuard. tel-live '() 'primary g4-pack #t 0.0))
               => 'live-host-avail-below-anti-swap-margin)
        (check (host-uma-admission-verdict-action
                 (host-uma-classify-admission-with-profile
                   HostUmaCrossProcessGuard. tel-hlth '() 'primary g4-pack #t 0.0))
               => 'admit-now)
        (check (host-uma-weight-profile-active-working-set-mib g4-prof) => 4901)
        (check (host-uma-weight-profile-committed-pool-mib g4-prof) => 14411)
        (check (host-uma-admission-verdict-action
                 (host-uma-classify-admission-with-profile
                   HostUmaCrossProcessGuard. tel-live '() 'primary g4-prof #t 0.0))
               => 'admit-now)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission-with-profile
                   HostUmaCrossProcessGuard. tel-live '() 'primary d-prof #t 0.0))
               => 'live-host-avail-below-anti-swap-margin)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission-with-profile
                   HostUmaCrossProcessGuard. tel-live (list peer-a) 'primary g4-prof #t 60.0))
               => 'cross-process-primary-slot-occupied)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission-with-profile
                   HostUmaCrossProcessGuard. tel-comp '() 'primary g4-prof #t 0.0))
               => 'dirty-kv-exceeds-zero-swap-cushion)))))
