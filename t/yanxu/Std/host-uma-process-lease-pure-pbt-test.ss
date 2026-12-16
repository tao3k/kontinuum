;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure & Hermetic branch-complete PBT for the Cross-Process Unified Memory &
;;; WindowServer Anti-Swap Admission Guard (`std/lease/host-uma-process-lease.ss`).

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/contracts/host-thread-port-capability
        :tao3k/kontinuum/std/lease/host-uma-process-lease)

(export host-uma-process-lease-pure-pbt-test)

(def (%mk-tel total avail gpu-cap pres swap page unified?)
  (make-host-memory-telemetry
    total avail avail 4096 0 0 0 0 0 pres 50 gpu-cap swap page 0 0 12 8 4 unified?))

(def host-uma-process-lease-pure-pbt-test
  (test-suite "Host UMA Cross-Process WindowServer Guard Pure PBT"

    (test-case "WindowServer reserve & effective cap across unified, small-RAM, and discrete hosts"
      (check (host-uma-windowserver-reserve-mib HostUmaCrossProcessGuard. 32768 #t) => 11468)
      (check (host-uma-windowserver-reserve-mib HostUmaCrossProcessGuard. 12288 #t) => 4300)
      (check (host-uma-windowserver-reserve-mib HostUmaCrossProcessGuard. 8192 #t) => 2867)
      (check (host-uma-windowserver-reserve-mib HostUmaCrossProcessGuard. 32768 #f) => 4915)
      (check (host-uma-windowserver-reserve-mib HostUmaCrossProcessGuard. -100 #t) => 0)
      (let* ((tel-capped (%mk-tel 32768 28000 18000 0 0 0 #t))
             (tel-uncap  (%mk-tel 32768 28000 0     0 0 0 #t))
             (tel-high   (%mk-tel 32768 28000 25000 0 0 0 #t)))
        (check (host-uma-effective-cap-mib HostUmaCrossProcessGuard. tel-capped) => 18000)
        (check (host-uma-effective-cap-mib HostUmaCrossProcessGuard. tel-uncap) => 21300)
        (check (host-uma-effective-cap-mib HostUmaCrossProcessGuard. tel-high) => 21300)))

    (test-case "Dual-gate classify-admission covers every static, pressure, swap, primary, pool, live, and FIFO branch"
      (let* ((tel-idle (%mk-tel 32768 28000 21845 0 0 0 #t))
             (tel-zero (%mk-tel 0     0     0     0 0 0 #t))
             (tel-busy (%mk-tel 32768 14768 21845 0 0 0 #t))
             (tel-swap (%mk-tel 32768 28000 21845 0 5 0 #t))
             (tel-page (%mk-tel 32768 28000 21845 0 0 3 #t))
             (tel-crit (%mk-tel 32768 28000 21845 2 0 0 #t))
             (tel-warn (%mk-tel 32768 20000 21845 1 0 0 #t))
             (tel-low  (%mk-tel 32768 4000  21845 0 0 0 #t))
             (peer-a   (make-host-uma-process-reservation "uma-a" 81964 'primary 14746 512 15258 "gemma4" 1)))
        ;; Invalid request or zero RAM -> reject-static
        (let ((v0 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle '() 'primary 0 #t 30.0))
              (vz (host-uma-classify-admission HostUmaCrossProcessGuard. tel-zero '() 'primary 1024 #t 30.0)))
          (check (host-uma-admission-verdict-action v0) => 'reject-static)
          (check (host-uma-admission-verdict-reason v0) => 'reject-invalid-request-or-ram)
          (check (host-uma-admission-verdict-action vz) => 'reject-static))
        ;; Static over-cap -> reject-static even with positive wait
        (let ((vs (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle '() 'primary 22000 #t 300.0)))
          (check (host-uma-admission-verdict-action vs) => 'reject-static)
          (check (host-uma-admission-verdict-reason vs) => 'reject-model-exceeds-host-uma-cap))
        ;; Clean primary admit
        (let ((va (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle '() 'primary 15258 #t 0.0)))
          (check (host-uma-admission-verdict-action va) => 'admit-now)
          (check (host-uma-admission-verdict-projected-used-mib va) => 15258)
          (check (host-uma-admission-verdict-effective-cap-mib va) => 21300)
          (check (host-uma-admission-verdict-os-reserve-mib va) => 11468))
        ;; Not at FIFO head -> queue-fifo-wait vs reject-timeout
        (let ((vfq (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle '() 'primary 5000 #f 10.0))
              (vft (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle '() 'primary 5000 #f 0.0)))
          (check (host-uma-admission-verdict-action vfq) => 'queue-fifo-wait)
          (check (host-uma-admission-verdict-reason vfq) => 'awaiting-fifo-queue-turn)
          (check (host-uma-admission-verdict-action vft) => 'reject-timeout))
        ;; Primary slot occupied, pool budget contended, live headroom, swap, pageout, critical pressure
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle (list peer-a) 'primary 15258 #t 10.0))
               => 'cross-process-primary-slot-occupied)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle (list peer-a) 'aux 7000 #t 0.0))
               => 'windowserver-uma-budget-contended)
        (check (host-uma-admission-verdict-action
                 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-idle (list peer-a) 'aux 2560 #t 0.0))
               => 'admit-now)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-busy '() 'primary 15258 #t 0.0))
               => 'live-host-avail-below-anti-swap-margin)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-swap '() 'aux 2560 #t 0.0))
               => 'active-host-swapout-detected)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-page '() 'aux 2560 #t 0.0))
               => 'active-host-swapout-detected)
        (check (host-uma-admission-verdict-reason
                 (host-uma-classify-admission HostUmaCrossProcessGuard. tel-crit '() 'aux 2560 #t 0.0))
               => 'kernel-pressure-critical)
        ;; Background cold-reload pressure guard
        (check (host-uma-bg-reload-pressure-safe? telemetry: tel-idle) => #t)
        (check (host-uma-bg-reload-pressure-safe? telemetry: tel-zero) => #f)
        (check (host-uma-bg-reload-pressure-safe? telemetry: tel-warn) => #f)
        (check (host-uma-bg-reload-pressure-safe? telemetry: tel-swap) => #f)
        (check (host-uma-bg-reload-pressure-safe? telemetry: tel-page) => #f)
        (check (host-uma-bg-reload-pressure-safe? telemetry: tel-low)  => #f)))

    (test-case "Unregistered peer ps parser, hermetic lease acquire/release/reap & slot dependencies"
      (let* ((ps-txt (string-append
                       "  100  0.0   204800 /usr/bin/gxi some-gemma-26b-run.ss\n"
                       "  200 12.5   102400 /usr/bin/gxi openjev-bench.ss\n"
                       "  250  0.0    65536 /usr/bin/gxi openjev-idle.ss\n"
                       "  260  0.2   327680 /usr/bin/gxi qwen-loaded.ss\n"
                       "  300  0.1   600000 /usr/bin/kontinuum worker\n"
                       "  400 20.0   900000 /usr/bin/gxi gxtest foo.ss\n"
                       "  500  0.0   900000 /usr/bin/gxi gemma-26b.ss\n"
                       "  600  1.0  1048576 /usr/bin/gxi gemma-26b.ss\n"))
             (peers  (host-uma-parse-unregistered-peers ps-txt 100 '(500))))
        ;; PID 250 (idle, 64 MiB < 256 MiB, 0% CPU) MUST be ignored; PID 260 (320 MiB >= 256 MiB) MUST be detected!
        (check (length peers) => 4)
        (check (host-uma-process-reservation-pid (list-ref peers 0)) => 200)
        (check (host-uma-process-reservation-role (list-ref peers 0)) => 'aux)
        (check (host-uma-process-reservation-total-mib (list-ref peers 0)) => 2560)
        (check (host-uma-process-reservation-pid (list-ref peers 1)) => 260)
        (check (host-uma-process-reservation-role (list-ref peers 1)) => 'aux)
        (check (host-uma-process-reservation-pid (list-ref peers 2)) => 300)
        (check (host-uma-process-reservation-role (list-ref peers 2)) => 'aux)
        (check (host-uma-process-reservation-pid (list-ref peers 3)) => 600)
        (check (host-uma-process-reservation-role (list-ref peers 3)) => 'primary)
        (check (host-uma-process-reservation-total-mib (list-ref peers 3)) => 14746))
      (reset-host-uma-lease-fault-count!)
      (let* ((tel-idle (%mk-tel 32768 28000 21845 0 0 0 #t))
             (hstore   (make-hermetic-host-storage-capability '()))
             (dir      "hermetic-uma-pure-pbt")
             (t-fn     (lambda () tel-idle))
             (no-peers (lambda (_self _known) '())))
        (with-host-storage-capability hstore
          (lambda ()
            (let-values (((r m k tot) (host-uma-estimate-session-mib "missing.gguf" 2048)))
              (check r => 'aux)
              (check m => 1)
              (check k => 384)
              (check tot => 385))
            (let ((hdl (host-uma-acquire-model-lease!
                         "gemma|4.gguf" 4096
                         lease-dir: dir wait-timeout-s: 0.0
                         role-override: 'primary total-mib-override: 15258
                         telemetry-fn: t-fn peer-scan-fn: no-peers)))
              (check (host-uma-lease-handle? hdl) => #t)
              (let-values (((acts waits) (host-uma-inspect-live-ledger lease-dir: dir)))
                (check (length acts) => 1)
                (check (null? waits) => #t))
              ;; Bounded FIFO wait enqueues waiter into live ledger while primary is held, then wakes on release!
              (let* ((seen-wait (make-atomic-fxbox 0))
                     (th (host-thread-spawn
                           (lambda ()
                             (with-host-storage-capability hstore
                               (lambda ()
                                 (let ((hdl-b (host-uma-acquire-model-lease!
                                                "gemma-b.gguf" 4096
                                                lease-dir: dir wait-timeout-s: 2.0 poll-interval-s: 0.01
                                                role-override: 'primary total-mib-override: 15258
                                                telemetry-fn: t-fn peer-scan-fn: no-peers)))
                                   (host-uma-release-model-lease! hdl-b))))))))
                (let wait-lp ((tries 0))
                  (let-values (((_a ws) (host-uma-inspect-live-ledger lease-dir: dir)))
                    (if (fx> (length ws) 0)
                      (atomic-fxbox-set! seen-wait (length ws) (memory-order release))
                      (when (fx< tries 40)
                        (host-thread-receive 0.01 'wait-for-fifo-enqueue)
                        (wait-lp (fx+ tries 1))))))
                (check (fx>= (atomic-fxbox-ref seen-wait (memory-order acquire)) 1) => #t)
                ;; Idempotent lock-free-once release wakes waiter B cleanly
                (check (host-uma-release-model-lease! hdl) => #t)
                (check (host-uma-release-model-lease! hdl) => #f)
                (check (host-uma-release-model-lease! #f) => #f)
                (host-thread-join! th))
              (let-values (((acts2 waits2) (host-uma-inspect-live-ledger lease-dir: dir)))
                (check (null? acts2) => #t)
                (check (null? waits2) => #t))))))
      (check (host-uma-lease-fault-count) => 0)
      (let ((deps (host-uma-cross-process-slot-dependencies)))
        (check (pair? deps) => #t)
        (check (>= (length deps) 8) => #t)))))
