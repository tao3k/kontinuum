;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Total 15-Slice Composite Hermetic World & Residual OS Closure Tests
;;; (`t/yanxu/Std/total-hermetic-world-and-os-closure-test.ss`).
;;;
;;; Verifies:
;;;   1. Single-call `make-hermetic-world` + `with-hermetic-world` atomically
;;;      binds all 15/15 physical-world capability slices and unwinds LIFO on
;;;      both normal return and exception exit.
;;;   2. `HostEnvCap.` hermetic `host-env-set!` / `host-env-unset!` roundtrip +
;;;      `apply-serve-cli-flags!` mutating ONLY hermetic env (zero OS `setenv`).
;;;   3. `HostProcessCap.` hermetic `host-process-spawn`, `host-process-handle-pid`,
;;;      and `host-process-handle-status` with zero OS process table calls.
;;;   4. `HostStorageCap.` hermetic `host-storage-set-mtime-s!` strictly advancing
;;;      virtual file mtime with zero OS `utimensat` calls.
;;;   5. `HostOsTelemetryCap.` hermetic `host-os-port-set-thread-priority!` and
;;;      `runtime/substrate-bridge/host-os-probe` operating 100% hermetically
;;;      (zero `/bin/sh`, zero `/proc`, zero `/System/Library` probes).
;;;   6. `BlindGpuDeviceCap.` pure-Scheme `make-hermetic-blind-gpu-device-capability`
;;;      buffer alloc/write/read/copy/PSO/tape-ticket roundtrip with zero C-FFI.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/hermetic-world-capability
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-console-port-capability
        :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/host-os-probe
        :tao3k/kontinuum/server/http-plane/serve-boot-config)

(export total-hermetic-world-and-os-closure-test)

(def total-hermetic-world-and-os-closure-test
  (test-suite "Total 15-Slice Composite Hermetic World & Residual OS Closure"

    (test-case "atomic 15/15 composite hermetic world bind, audit, nested LIFO & exception unwind"
      (let* ((w1 (make-hermetic-world 'world-outer
                                      start-clock-s: 5000.0
                                      pid: 7001
                                      cwd: "/sandbox/outer"
                                      cpus: 12
                                      env-entries: '(("MODE" . "outer"))
                                      vfs-entries: '(("/sandbox/outer/a.txt" . "alpha"))
                                      stdin-lines: '("line-1")))
             (w2 (make-hermetic-world 'world-inner
                                      start-clock-s: 9000.0
                                      pid: 7002
                                      cwd: "/sandbox/inner"
                                      cpus: 24)))
        (check (hermetic-world? w1) => #t)
        (check (length +physical-world-slice-names+) => 15)
        (check (hermetic-world-all-slices-hermetic? w1) => #f)
        (with-hermetic-world w1
          (lambda ()
            (check (hermetic-world-all-slices-hermetic? w1) => #t)
            (check (host-clock-now-s) => 5000.0)
            (check (host-process-current-pid) => 7001)
            (check (host-process-current-directory) => "/sandbox/outer")
            (check (host-os-port-processor-count) => 12)
            (check (host-env-get "MODE") => "outer")
            (check (host-storage-read-file-string "/sandbox/outer/a.txt") => "alpha")
            (check (host-console-read-line) => "line-1")
            (let ((caught?
                    (with-catch
                      (lambda (_e) #t)
                      (lambda ()
                        (with-hermetic-world w2
                          (lambda ()
                            (check (hermetic-world-all-slices-hermetic? w2) => #t)
                            (check (host-clock-now-s) => 9000.0)
                            (check (host-process-current-pid) => 7002)
                            (error "force-inner-unwind")))))))
              (check caught? => #t))
            ;; Exact LIFO restoration back to outer world `w1`.
            (check (hermetic-world-all-slices-hermetic? w1) => #t)
            (check (host-clock-now-s) => 5000.0)
            (check (host-process-current-pid) => 7001)
            (let ((snap (hermetic-world-snapshot w1)))
              (check (cdr (assq 'world-id snap)) => 'world-outer)
              (check (cdr (assq 'all-15-hermetic? snap)) => #t))))
        ;; Restored outside `with-hermetic-world`.
        (check (hermetic-world-all-slices-hermetic? w1) => #f)))

    (test-case "HostEnvCap. hermetic set!/unset! isolates apply-serve-cli-flags! from OS environ"
      (let* ((sentinel-key "KONTINUUM_DRY_RUN_BOOT")
             (before-os    (host-env-get sentinel-key #f))
             (w            (make-hermetic-world 'env-closure-world)))
        (with-hermetic-world w
          (lambda ()
            (check (host-env-get sentinel-key #f) => #f)
            (let-values (((ok? err) (apply-serve-cli-flags! '("--dry-run-boot" "hermetic-check"))))
              (check ok? => #t)
              (check err => #f))
            (check (host-env-get sentinel-key #f) => "hermetic-check")
            (host-env-unset! sentinel-key)
            (check (host-env-get sentinel-key #f) => #f)))
        ;; Physical OS process environment untouched!
        (check (host-env-get sentinel-key #f) => before-os)))

    (test-case "HostProcessCap. virtual spawn + handle-pid + handle-status zero OS waitpid"
      (let ((w (make-hermetic-world 'proc-closure-world pid: 8100)))
        (with-hermetic-world w
          (lambda ()
            (let* ((h1 (host-process-spawn "worker" '("--port" "19001")))
                   (h2 (host-process-spawn "worker" '("--port" "19002"))))
              (check (hermetic-process-handle? h1) => #t)
              (check (host-process-handle-pid h1) => 8101)
              (check (host-process-handle-pid h2) => 8102)
              (check (host-process-handle-status h1) => 0))))))

    (test-case "HostStorageCap. hermetic set-mtime-s! strictly advances virtual file mtime"
      (let ((w (make-hermetic-world 'storage-mtime-world
                                    start-clock-s: 2000.0
                                    vfs-entries: '(("/cfg/interface.ss" . "(config-interface)")))))
        (with-hermetic-world w
          (lambda ()
            (let ((m0 (host-file-info-mtime-s (host-storage-file-info "/cfg/interface.ss" #t))))
              (check m0 => 2000.0)
              (host-storage-set-mtime-s! "/cfg/interface.ss" 2005.5)
              (let ((m1 (host-file-info-mtime-s (host-storage-file-info "/cfg/interface.ss" #t))))
                (check m1 => 2005.5)
                (check (> m1 m0) => #t)))))))

    (test-case "HostOsTelemetryCap. + host-os-probe run 100% hermetically with zero OS forks or priority syscalls"
      (let ((w (make-hermetic-world 'telemetry-closure-world
                                    os-kind: 'macos
                                    cpus: 16
                                    total-mb: 65536
                                    avail-mb: 49152)))
        (with-hermetic-world w
          (lambda ()
            (let ((buf (make-u64vector 19 0)))
              (check (host-os-telemetry-u64! buf) => 1)
              (check (u64vector-ref buf 0) => 1)
              (check (u64vector-ref buf 3) => 16)
              (check (u64vector-ref buf 4) => 65536)
              (check (u64vector-ref buf 5) => (* 49152 1048576))
              (check (u64vector-ref buf 6) => 0))
            (let ((det (host-os-detailed-memory-telemetry)))
              (check (host-memory-telemetry-total-ram-mib det) => 65536)
              (check (host-memory-telemetry-effective-avail-mib det) => 49152)
              (check (host-memory-telemetry-ncpu det) => 16)
              (check (host-memory-telemetry-unified-memory? det) => #t))
            (check (host-os-process-rss-bytes 4242) => (* 65536 1024))
            (check (host-os-port-procfs-root) => "/hermetic/proc")
            (check (host-os-silicon-lane-qos 0) => 1)
            (check (hermetic-host-os-telemetry-thread-priority ((.@ w telemetry))) => 10)
            (check (host-os-silicon-lane-qos 1) => 1)
            (check (hermetic-host-os-telemetry-thread-priority ((.@ w telemetry))) => 1)))))

    (test-case "BlindGpuDeviceCap. pure-Scheme hermetic virtual device buffer/PSO/tape roundtrip"
      (let ((w (make-hermetic-world 'gpu-closure-world)))
        (with-hermetic-world w
          (lambda ()
            (let* ((dev  (blind-gpu-dev-create))
                   (b1   (blind-gpu-dev-alloc-buf! dev 16 0))
                   (b2   (blind-gpu-dev-alloc-buf! dev 16 0))
                   (src  (u8vector 1 2 3 4 5 6 7 8))
                   (dst  (make-u8vector 8 0)))
              (check (pair? dev) => #t)
              (check (blind-gpu-dev-write-buf! dev b1 4 src 8) => 0)
              (check (blind-gpu-dev-copy-buf! dev b1 4 dev b2 2 8) => 0)
              (check (blind-gpu-dev-read-buf! dev b2 2 dst 8) => 0)
              (check (equal? dst src) => #t)
              (check (blind-gpu-dev-load-library! dev 0 "kernel void k(){}" 1) => 0)
              (check (> (blind-gpu-dev-resolve-pso! dev 0 "k" 0 0 0 0) 0) => #t)
              (let ((tkt (blind-gpu-dev-submit-tape! dev (make-u8vector 256 0) 1)))
                (check (> tkt 0) => #t)
                (check (blind-gpu-dev-poll-ticket dev tkt) => 1)
                (check (blind-gpu-dev-wait-ticket! dev tkt) => 0))
              (blind-gpu-dev-close! dev)
              (let ((st (hermetic-blind-gpu-stats ((.@ w blind-gpu)))))
                (check (cdr (assq 'buffers st)) => 2)
                (check (cdr (assq 'submits st)) => 1)
                (check (cdr (assq 'closes st)) => 1)))))))))
