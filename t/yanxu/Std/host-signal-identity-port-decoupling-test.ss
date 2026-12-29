;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic contract verification for Kontinuum's complete 8-Slice Physical-World
;;; Port Architecture:
;;;   - Slice #8 `HostSignalCap.` (`host.signal`): symbolic SIGHUP/SIGTERM/SIGINT
;;;     pure-Scheme in-memory dispatch (zero OS kill()), driving real runtime
;;;     controllers (`audit-chain-policy-reload`, `observability-quota-drain`).
;;;   - Slice #6 `HostStorageCap.` advisory flock (`host-storage-try-acquire-lock!`,
;;;     `host-storage-release-lock!`): wait-free CAS-COW mutual exclusion &
;;;     contended rejection (zero OS flock()).
;;;   - Slices #2/#3 `HostProcessCap.` & `HostOsTelemetryCap.`: hermetic PID,
;;;     working directory, processor count, arch name, OS tag, and memory headroom
;;;     driving `runtime-paths`, `platform-catalog`, `transport-single-flight`,
;;;     `idwr-engine`, and `zerocopy-head-and-breath`.

(import :std/test
        :std/sync/atomic
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/ops/runtime-paths
        :tao3k/kontinuum/std/contracts/platform-catalog-port-capability
        :tao3k/kontinuum/runtime/emmu-kv/transport-single-flight
        :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu-kv/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/zerocopy-head-and-breath)

(export host-signal-identity-port-decoupling-test)

(def host-signal-identity-port-decoupling-test
  (test-suite "8-Slice Physical-World Port: HostSignalCap, Advisory Flock & Identity/Topology Isolation"

    (test-case "8-slice orthogonality and LIFO exception unwind across all slices"
      (let* ((orig-sig  (active-host-signal-capability))
             (orig-proc (active-host-process-capability))
             (orig-tel  (active-host-os-telemetry-capability))
             (orig-stor (active-host-storage-capability))
             (hsig  (make-hermetic-host-signal-capability 'test-sig))
             (hproc (make-hermetic-host-process-capability 'test-proc pid: 9001 cwd: "/virtual/work"))
             (htel  (make-hermetic-host-os-telemetry-capability 'test-tel
                      os-kind: 'hermetic page-size: 4096 footprint-kb: 20480
                      processor-count: 12 arch-name: 'riscv64 system-os-tag: 'plan9
                      total-mb: 65536 avail-mb: 48000)))
        (check (host-signal-capability? hsig) => #t)
        (check (host-process-capability? hproc) => #t)
        (check (host-os-telemetry-capability? htel) => #t)
        (with-catch
          (lambda (_e) 'caught)
          (lambda ()
            (with-host-signal-capability hsig
              (lambda ()
                (check (eq? (active-host-signal-capability) hsig) => #t)
                (check (eq? (active-host-process-capability) orig-proc) => #t)
                (check (eq? (active-host-os-telemetry-capability) orig-tel) => #t)
                (check (eq? (active-host-storage-capability) orig-stor) => #t)
                (error "forced-unwind")))))
        (check (eq? (active-host-signal-capability) orig-sig) => #t)
        (check (eq? (active-host-process-capability) orig-proc) => #t)
        (check (eq? (active-host-os-telemetry-capability) orig-tel) => #t)))

    (test-case "Hermetic HostSignalCap dispatches SIGHUP/SIGTERM/SIGINT in-memory with zero OS kill()"
      (let* ((hsig (make-hermetic-host-signal-capability 'hermetic-sig-bus))
             (hits (make-atomic-fxbox 0)))
        (with-host-signal-capability hsig
          (lambda ()
            ;; Raw signal bus install / raise / remove
            (check (host-signal-install-handler! 'sighup
                     (lambda () (atomic-fxbox-fetch-add! hits 1))) => #t)
            (check (host-signal-raise-self! 'sighup) => #t)
            (check (atomic-fxbox-ref hits) => 1)
            (check (host-signal-remove-handler! 'sighup) => #t)
            (check (host-signal-raise-self! 'sighup) => #t)
            (check (atomic-fxbox-ref hits) => 1)

            ;; Real runtime controllers run 100% hermetically via HostSignalCap.
            (reset-emmu-sighup-count!)
            (install-emmu-sighup-handler!)
            (check (raise-emmu-sighup-self!) => #t)
            (check (poll-emmu-sighup-count) => 1)
            (restore-emmu-sighup-handler!)

            (reset-emmu-signal-latch!)
            (install-emmu-signal-handlers!)
            (check (raise-emmu-self-signal! 'sigterm) => #t)
            (check (poll-emmu-signal-state) => 'sigterm)
            (check (emmu-signal-count) => 1)
            (restore-emmu-signal-handlers!)
            (reset-emmu-signal-latch!)))))

    (test-case "Hermetic HostStorageCap advisory flock enforces mutual exclusion with zero OS flock()"
      (let ((vfs (make-hermetic-host-storage-capability '())))
        (with-host-storage-capability vfs
          (lambda ()
            (let-values (((st1 h1) (host-storage-try-acquire-lock! "/vfs/emmu.lock")))
              (check st1 => 'ok)
              (check (pair? h1) => #t)
              ;; Contended second acquire on same path MUST fail cleanly
              (let-values (((st2 h2) (host-storage-try-acquire-lock! "/vfs/emmu.lock")))
                (check st2 => 'contended)
                (check h2 => #f))
              ;; Independent path succeeds concurrently
              (let-values (((st3 h3) (host-storage-try-acquire-lock! "/vfs/other.lock")))
                (check st3 => 'ok)
                (host-storage-release-lock! h3))
              ;; Release unlocks original path for re-acquisition
              (host-storage-release-lock! h1)
              (let-values (((st4 h4) (host-storage-try-acquire-lock! "/vfs/emmu.lock")))
                (check st4 => 'ok)
                (host-storage-release-lock! h4)))
            ;; Empty path fails cleanly as io-error
            (let-values (((st0 h0) (host-storage-try-acquire-lock! "")))
              (check st0 => 'io-error)
              (check h0 => #f))))))

    (test-case "Hermetic HostProcessCap & HostOsTelemetryCap isolate PID, cwd, CPU count, arch, OS tag & memory audit"
      (let* ((vfs   (make-hermetic-host-storage-capability '()))
             (henv  (make-hermetic-host-env-capability 'empty-env '()))
             (hproc (make-hermetic-host-process-capability 'virt-proc pid: 7777 cwd: "/sandbox/root"))
             (htel  (make-hermetic-host-os-telemetry-capability 'virt-tel
                      os-kind: 'hermetic page-size: 8192 footprint-kb: 40960
                      processor-count: 16 arch-name: 'riscv64 system-os-tag: 'hermetic-os
                      total-mb: 65536 avail-mb: 24576)))
        (with-host-storage-capability vfs
          (lambda ()
            (with-host-env-capability henv
              (lambda ()
                (with-host-process-capability hproc
                  (lambda ()
                    (with-host-os-telemetry-capability htel
                      (lambda ()
                        (check (host-process-current-pid) => 7777)
                        (check (host-process-current-directory) => "/sandbox/root")
                        (check (runtime-scratch-dir) => "/sandbox/root/.cache/kontinuum-runtime")
                        (check (host-os-port-processor-count) => 16)
                        (check (host-os-port-arch-name) => 'riscv64)
                        (check (host-os-port-system-os-tag) => 'hermetic-os)
                        (check (host-arch-name) => "riscv64")
                        (check (host-platform-name) => "riscv64-hermetic-os")
                        (let-values (((tot avail) (host-os-port-memory-headroom-mb)))
                          (check tot => 65536)
                          (check avail => 24576))
                        ;; Direct typed memory audit (zero obsolete sidecar opcode dispatch)
                        (let ((audit (memory-audit-4metric #f)))
                          (check (cdr (assq 'phys-footprint-mb audit)) => 40)
                          (check (cdr (assq 'darwin-headroom-mb audit)) => 24576)
                          (check (cdr (assq 'mtl-alloc-mb audit)) => 0))
                        ;; Typed idwr-engine contracts route directly onto HostOsTelemetryCap.
                        (check (c-kont-idwr-phys-footprint-kb) => 40960)
                        (let ((u32 (make-u32vector 5 0)))
                          (check (c-kont-idwr-darwin-vm-pressure-probe 30000 u32) => 1)
                          (check (u32vector-ref u32 0) => 65536)
                          (check (u32vector-ref u32 1) => 24576)
                          (check (u32vector-ref u32 4) => 1))))))))))))))
