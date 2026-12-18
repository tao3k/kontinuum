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
        (check (>= (length deps) 8) => #t)))

    (test-case "UM-2a..2c & [RED-NEG-UM-8..10]: Read-only mmap Sparse-MoE active working set, anti-spoofing & zero-swap KV"
      (reset-host-uma-weight-profile-fault-count!)
      ;; Helper to synthesize a valid minimal GGUF v3 header buffer in pure Scheme (no disk I/O!)
      (let* ((put-u32 (lambda (v)
                        (u8vector (bitwise-and v 255)
                                  (bitwise-and (arithmetic-shift v -8) 255)
                                  (bitwise-and (arithmetic-shift v -16) 255)
                                  (bitwise-and (arithmetic-shift v -24) 255))))
             (put-u64 (lambda (v)
                        (u8vector-append (put-u32 (bitwise-and v #xffffffff))
                                         (put-u32 (arithmetic-shift v -32)))))
             (put-str (lambda (s)
                        (let ((bs (string->bytes s)))
                          (u8vector-append (put-u64 (u8vector-length bs)) bs))))
             (put-kv-str (lambda (k s)
                           (u8vector-append (put-str k) (put-u32 8) (put-str s))))
             (put-kv-u32 (lambda (k v)
                           (u8vector-append (put-str k) (put-u32 4) (put-u32 v))))
             (mk-gguf (lambda (kvs)
                        (apply u8vector-append
                               (u8vector 71 71 85 70) ;; "GGUF"
                               (put-u32 3)
                               (put-u64 0)
                               (put-u64 (length kvs))
                               kvs)))
             (moe-hdr   (mk-gguf (list (put-kv-str "general.architecture" "gemma4")
                                       (put-kv-u32 "gemma4.expert_count" 128)
                                       (put-kv-u32 "gemma4.expert_used_count" 8))))
             (dense-hdr (mk-gguf (list (put-kv-str "general.architecture" "qwen35")
                                       (put-kv-u32 "qwen35.block_count" 32))))
             (bad-hdr   (u8vector 1 2 3 4 5 6 7 8))
             (hstore    (make-hermetic-host-storage-capability
                          (list (cons "gemma4-moe.gguf" moe-hdr)
                                (cons "openjev-dense.gguf" dense-hdr)
                                (cons "corrupt.gguf" bad-hdr)))))
        ;; 1) Exact UM-2a math matching Lean 4 `CrossProcessUmaWindowServerGuardSafety.lean`
        (let ((p-g4    (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 128 8 "gemma4"))
              (p-pack  (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #f 128 8 "gemma4"))
              (p-dense (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 0 0 "qwen35"))
              (p-nomap (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #f #t 128 8 "gemma4"))
              (p-sm-e  (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 6 2 "coarse-moe"))
              (p-spoof (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 100000 1 "spoof"))
              (p-badk0 (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 128 0 "bad"))
              (p-badke (host-uma-compute-weight-profile HostUmaWeightResidencyEstimator. 13771 640 #t #t 8 8 "bad")))
          (check (host-uma-weight-profile-verified-sparse-moe? p-g4) => #t)
          (check (host-uma-weight-profile-committed-pool-mib p-g4) => 14411)
          (check (host-uma-weight-profile-active-working-set-mib p-g4) => 4901)
          ;; Packed-3D MTLBuffer (Apple IOGPU whole-buffer wiring) MUST fail closed to 100%!
          (check (host-uma-weight-profile-verified-sparse-moe? p-pack) => #f)
          (check (host-uma-weight-profile-active-working-set-mib p-pack) => 14411)
          (check (host-uma-weight-profile-verified-sparse-moe? p-dense) => #f)
          (check (host-uma-weight-profile-active-working-set-mib p-dense) => 14411)
          (check (host-uma-weight-profile-verified-sparse-moe? p-nomap) => #f)
          (check (host-uma-weight-profile-active-working-set-mib p-nomap) => 14411)
          ;; Coarse Small-E MoE (`E=6, k=2`) saturates 3*k >= E -> 100% full file!
          (check (host-uma-weight-profile-active-working-set-mib p-sm-e) => 14411)
          ;; [RED-NEG-UM-8]: Adversarial E=100000, k=1 hits 25% anti-spoof floor (`3443 + 640 = 4083`)!
          (check (host-uma-weight-profile-active-working-set-mib p-spoof) => 4083)
          (check (host-uma-weight-profile-active-working-set-mib p-badk0) => 14411)
          (check (host-uma-weight-profile-active-working-set-mib p-badke) => 14411)
          ;; 2) UM-2b/2c live 32 GiB Mac witness (tight `7305` vs healthy `16878`)
          (let* ((tel-live (make-host-memory-telemetry
                             32768 5498 7305 3275 3056 4818 19483 14336 12691 0 77 21845 0 0 0 0 12 8 4 #t))
                 (tel-hlth (make-host-memory-telemetry
                             32768 16878 16878 3998 3067 3668 9212 14336 12691 0 79 21845 0 0 0 0 12 8 4 #t))
                 (tel-comp (make-host-memory-telemetry
                             32768 2000 7305 3275 3056 4818 19483 14336 12691 0 77 21845 0 0 0 0 12 8 4 #t))
                 (tel-tight (%mk-tel 32768 5000 21845 0 0 0 #t))
                 (peer-a   (make-host-uma-process-reservation "uma-a" 81964 'primary 13771 640 14411 "gemma4" 1)))
            ;; Packed-3D MTLBuffer Gemma-4 BLOCKED at tight 7,305 MiB (prevents +2.14 GiB swap!), ADMITTED at healthy 16,878 MiB (0 swap!)
            (check (host-uma-admission-verdict-reason
                     (host-uma-classify-admission-with-profile
                       HostUmaCrossProcessGuard. tel-live '() 'primary p-pack #t 0.0))
                   => 'live-host-avail-below-anti-swap-margin)
            (check (host-uma-admission-verdict-action
                     (host-uma-classify-admission-with-profile
                       HostUmaCrossProcessGuard. tel-hlth '() 'primary p-pack #t 0.0))
                   => 'admit-now)
            ;; Per-expert sliced Gemma-4 Sparse MoE ADMITTED cleanly at 7,305 MiB!
            (check (host-uma-admission-verdict-action
                     (host-uma-classify-admission-with-profile
                       HostUmaCrossProcessGuard. tel-live '() 'primary p-g4 #t 0.0))
                   => 'admit-now)
            ;; Dense 14 GiB model on SAME host STILL BLOCKED!
            (check (host-uma-admission-verdict-reason
                     (host-uma-classify-admission-with-profile
                       HostUmaCrossProcessGuard. tel-live '() 'primary p-dense #t 0.0))
                   => 'live-host-avail-below-anti-swap-margin)
            ;; [RED-NEG-UM-10]: 2nd concurrent Gemma-4 STILL BLOCKED (primary mutex AND committed pool)!
            (check (host-uma-admission-verdict-reason
                     (host-uma-classify-admission-with-profile
                       HostUmaCrossProcessGuard. tel-live (list peer-a) 'primary p-g4 #t 30.0))
                   => 'cross-process-primary-slot-occupied)
            (check (host-uma-admission-verdict-reason
                     (host-uma-classify-admission-with-profile
                       HostUmaCrossProcessGuard. tel-live (list peer-a) 'aux p-g4 #t 0.0))
                   => 'windowserver-uma-budget-contended)
            ;; [RED-NEG-UM-9]: Dirty KV zero-swap cushion enforced even with 10,542 MiB compressor headroom!
            (check (host-uma-admission-verdict-reason
                     (host-uma-classify-admission-with-profile
                       HostUmaCrossProcessGuard. tel-comp '() 'primary p-g4 #t 0.0))
                   => 'dirty-kv-exceeds-zero-swap-cushion)
            ;; [RED-NEG-UM-8]: Spoofed MoE rejected on tight 6,500 MiB host!
            (check (host-uma-admission-verdict-action
                     (host-uma-classify-admission-with-profile
                       HostUmaCrossProcessGuard. tel-tight '() 'primary p-spoof #t 0.0))
                   => 'reject-timeout)))
        ;; 3) Hermetic GGUF binary header probe (`<= 64 KiB`, zero mmap, fail-closed on corrupt/missing!)
        (with-host-storage-capability hstore
          (lambda ()
            (let-values (((arch ec eu) (host-uma-probe-gguf-header-moe "gemma4-moe.gguf")))
              (check arch => "gemma4")
              (check ec => 128)
              (check eu => 8))
            (let-values (((arch ec eu) (host-uma-probe-gguf-header-moe "openjev-dense.gguf")))
              (check arch => "qwen35")
              (check ec => 0)
              (check eu => 0))
            (let-values (((arch ec eu) (host-uma-probe-gguf-header-moe "corrupt.gguf")))
              (check arch => "")
              (check ec => 0)
              (check eu => 0))
            (let-values (((arch ec eu) (host-uma-probe-gguf-header-moe "nonexistent.gguf")))
              (check arch => "")
              (check ec => 0)
              (check eu => 0))
            ;; 4) Sparse-MoE lease reservation keeps full committed pool when total-mib <= cap-m
            (let* ((big-moe (make-u8vector (* 4 1024 1024) 0))
                   (_copy   (subu8vector-move! moe-hdr 0 (u8vector-length moe-hdr) big-moe 0))
                   (hs2     (make-hermetic-host-storage-capability
                              (list (cons "gemma4-4m.gguf" big-moe))))
                   (tel-big (%mk-tel 32768 28000 21845 0 0 0 #t)))
              (with-host-storage-capability hs2
                (lambda ()
                  (let ((hdl (host-uma-acquire-model-lease!
                               "gemma4-4m.gguf" 2048
                               lease-dir: "hermetic-uma-sparse-pbt"
                               wait-timeout-s: 0.0
                               per-expert-sliced-gpu?: #t
                               telemetry-fn: (lambda () tel-big)
                               peer-scan-fn: (lambda (_s _k) '()))))
                    (check (host-uma-lease-handle? hdl) => #t)
                    ;; file-mib=4, kv=384 -> committed=388 <= cap=21300 -> must reserve 388 (not active 385)
                    (check (host-uma-lease-handle-total-mib hdl) => 388)
                    (check (host-uma-release-model-lease! hdl) => #t)))))))
        (check (host-uma-weight-profile-fault-count) => 0)
        (check (>= (length (host-uma-weight-profile-slot-dependencies)) 5) => #t)))

    (test-case "Registered FIFO waiter PIDs are excluded from unregistered-peer scan (zero symmetric livelock)"
      (let* ((ps-txt "  701 12.0 300000 /usr/bin/gxi gemma-4-26b-worker.ss\n  702 12.0 300000 /usr/bin/gxi gemma-4-26b-worker.ss\n")
             ;; When PID 702 is already registered as a FIFO waiter (`known-pids = '(702)`),
             ;; PID 701 MUST NOT misclassify PID 702 as an unregistered active primary!
             (peers  (host-uma-parse-unregistered-peers ps-txt 701 '(702))))
        (check (null? peers) => #t)))

    (test-case "host-uma-lease-dir resolves non-empty HOME prefix when KONTINUUM_UMA_LEASE_DIR is unset"
      (let ((d (host-uma-lease-dir)))
        (check (and (string? d) (> (string-length d) 0)) => #t)
        (when (and (not (getenv "KONTINUUM_UMA_LEASE_DIR" #f))
                   (let ((hm (getenv "HOME" #f)))
                     (and (string? hm) (> (string-length hm) 0))))
          (check (char=? (string-ref d 0) #\/) => #t))))))
