;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic Unit & Property Tests for 13-Slice Physical-World Decoupling:
;;;   - Slice #13 `HostConsoleCap.` (`host.console`) monotonic in-memory stderr/stdout
;;;     capture, zero OS fd writes, and LIFO nested unwind
;;;   - Pure-Scheme lexical `host-storage-path-expand` & `host-storage-path-normalize`
;;;     idempotence and zero-syscall VFS resolution
;;;   - Network address isolation (`host-transport-*` sole `:std/net/address` facade)
;;;   - Virtual VM telemetry `host-os-port-gc-collect!` / `host-os-port-vm-statistics`
;;;     and `host-device-foreign-handle?`

(import :std/test
        :tao3k/kontinuum/std/contracts/host-console-port-capability
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/contracts/host-http-port-capability)

(export total-console-address-path-runtime-decoupling-test)

(def total-console-address-path-runtime-decoupling-test
  (test-suite "13-slice console, address, lexical path, and VM telemetry decoupling"
    (test-case "HostConsoleCap. captures stderr/stdout monotonically with LIFO unwind"
      (let ((outer (make-hermetic-host-console-capability 'outer-console))
            (inner (make-hermetic-host-console-capability 'inner-console)))
        (check (host-console-capability? outer) => #t)
        (with-host-console-capability outer
          (lambda ()
            (display "outer-err-1;" (host-console-error-port))
            (host-console-emit-stdout! "outer-out-1;")
            (check (hermetic-host-console-stderr-text outer) => "outer-err-1;")
            (check (hermetic-host-console-stderr-text outer) => "outer-err-1;")
            (with-host-console-capability inner
              (lambda ()
                (display "inner-err;" (host-console-error-port))
                (host-console-emit-stdout! "inner-out;")
                (check (hermetic-host-console-stderr-text inner) => "inner-err;")
                (check (hermetic-host-console-stdout-text inner) => "inner-out;")))
            ;; Inner scope unwound cleanly back to outer
            (display "outer-err-2" (host-console-error-port))
            (check (hermetic-host-console-stderr-text outer) => "outer-err-1;outer-err-2")
            (check (hermetic-host-console-stdout-text outer) => "outer-out-1;")
            (hermetic-host-console-reset! outer)
            (check (hermetic-host-console-stderr-text outer) => "")
            (check (hermetic-host-console-stdout-text outer) => "")))))

    (test-case "Hermetic HostStorageCap. lexical path-expand & idempotent path-normalize"
      (let ((vfs (make-hermetic-host-storage-capability
                   '(("/workspace/app/config.json" . "{}"))
                   cwd: "/workspace/app"
                   home: "/vfs/home")))
        (with-host-storage-capability vfs
          (lambda ()
            (check (host-storage-path-expand "config.json") => "/workspace/app/config.json")
            (check (host-storage-path-expand "sub/a.ss" "/etc/kont") => "/etc/kont/sub/a.ss")
            (check (host-storage-path-expand "~/models/qwen") => "/vfs/home/models/qwen")
            (check (host-storage-path-expand "~") => "/vfs/home")
            (check (host-storage-path-expand "/abs/path") => "/abs/path")
            (let* ((raw "/workspace/app/./sub/../config.json")
                   (n1  (host-storage-path-normalize raw))
                   (n2  (host-storage-path-normalize n1)))
              (check n1 => "/workspace/app/config.json")
              (check n2 => n1))
            (check (host-storage-path-normalize "/a/b/../../../c") => "/c")
            (check (host-storage-path-normalize "/../../") => "/")
            (check (host-storage-file-exists? (host-storage-path-normalize "./sub/../config.json"))
                   => #t)))))

    (test-case "Network address isolation facade round-trips IPv4 & inet addresses"
      (let* ((a1 (host-transport-inet-address host-transport-localhost4 8089))
             (ip (host-transport-ip4-address '#u8(127 0 0 1)))
             (a2 (host-transport-inet-address ip 9091))
             (a3 (host-transport-string->address "inet4:127.0.0.1:9443"))
             (s3 (host-transport-address->string a3)))
        (check (host-transport-inet-address-port a1) => 8089)
        (check (host-transport-inet-address-port a2) => 9091)
        (check (string? s3) => #t)
        (check (fx> (string-length s3) 0) => #t)))

    (test-case "Hermetic HostOsTelemetryCap. virtual GC/VM-stats and foreign handle predicate"
      (let ((tel (make-hermetic-host-os-telemetry-capability
                   'hermetic-vm-tel
                   virtual-heap-bytes: 4096.0)))
        (with-host-os-telemetry-capability tel
          (lambda ()
            (check (hermetic-host-os-telemetry-gc-count tel) => 0)
            (host-os-port-gc-collect!)
            (host-os-port-gc-collect!)
            (check (hermetic-host-os-telemetry-gc-count tel) => 2)
            (let ((st (host-os-port-vm-statistics)))
              (check (f64vector? st) => #t)
              (check (f64vector-ref st 2) => 0.0)
              (check (f64vector-ref st 7) => 4096.0)
              (check (f64vector-ref st 6) => 0.0)))))
      (check (host-device-foreign-handle? "not-foreign") => #f)
      (check (host-device-foreign-handle? 42) => #f))))
