;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic 7-Slice Physical-World I/O, Clock, Storage & Transport Port
;;; Decoupling Contract Suite (`t/yanxu/Std/physical-io-clock-port-decoupling-test.ss`).
;;;
;;; Verifies:
;;;   1. `HostClockCap.` deterministic virtual clock monotonicity, `std/ops/clock.ss`
;;;      delegation (`now-s`, `now-ms`, `now-epoch-s`), auto-step & explicit advance,
;;;      and exact LIFO unwind restoration.
;;;   2. `HostStorageCap.` wait-free CAS-COW in-memory VFS read/write/u8vector/
;;;      atomic-rename/delete/directory-files with ZERO physical disk escape.
;;;   3. `HostTransportCap.` hermetic TCP/HTTP interception with ZERO physical
;;;      socket escape and exact LIFO unwind restoration.
;;;   4. Full 7-slice orthogonality across `device.blind-gpu`, `host.env`,
;;;      `host.process`, `host.telemetry`, `host.clock`, `host.storage`,
;;;      and `host.transport`.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/ops/clock)

(export physical-io-clock-port-decoupling-test)

(def physical-io-clock-port-decoupling-test
  (test-suite "7-Slice Physical-World Clock, Storage & Transport Port Decoupling"
    (test-case "HostClockCap. virtual clock drives std/ops/clock deterministically with LIFO unwind"
      (let* ((vclk (make-virtual-host-clock-capability 4200.5 0.0))
             (before-id (.@ (active-host-clock-capability) provider-id)))
        (check (host-clock-capability? vclk) => #t)
        (with-host-clock-capability
          vclk
          (lambda ()
            (check (= (now-s) 4200.5) => #t)
            (check (= (now-ms) 4200500) => #t)
            (check (= (now-epoch-s) 4200) => #t)
            (virtual-host-clock-advance! vclk 1.25)
            (check (= (now-s) 4201.75) => #t)
            (check (= (now-ms) 4201750) => #t)
            ;; Negative advance clamps at 0.0 (strict monotonicity)
            (virtual-host-clock-advance! vclk -50.0)
            (check (= (now-s) 4201.75) => #t)))
        (check (eq? (.@ (active-host-clock-capability) provider-id) before-id) => #t)))

    (test-case "HostStorageCap. hermetic CAS-COW VFS supports atomic rename, delete & dirs with zero disk I/O"
      (let ((vfs (make-hermetic-host-storage-capability '(("/v/init.txt" . "hello\nworld")))))
        (check (host-storage-capability? vfs) => #t)
        (with-host-storage-capability
          vfs
          (lambda ()
            (check (host-storage-file-exists? "/v/init.txt") => #t)
            (check (host-storage-read-file-string "/v/init.txt") => "hello\nworld")
            (check (host-storage-read-file-lines "/v/init.txt") => '("hello" "world"))
            (check (host-storage-file-size "/v/init.txt") => 11)
            (host-storage-create-directory* "/v/sub")
            (check (host-storage-file-type "/v/sub") => 'directory)
            (host-storage-call-with-output-file
              "/v/sub/a.tmp"
              (lambda (p) (display "payload-42" p)))
            (host-storage-rename-file "/v/sub/a.tmp" "/v/sub/a.dat")
            (check (host-storage-file-exists? "/v/sub/a.tmp") => #f)
            (check (host-storage-read-file-string "/v/sub/a.dat") => "payload-42")
            (host-storage-write-file-u8vector "/v/sub/bin.u8" (u8vector 1 2 3 4))
            (check (host-storage-read-file-u8vector "/v/sub/bin.u8") => (u8vector 1 2 3 4))
            (let ((entries (host-storage-directory-files "/v/sub")))
              (check (and (member "a.dat" entries) (member "bin.u8" entries) #t) => #t))
            (host-storage-delete-file "/v/sub/a.dat")
            (check (host-storage-file-exists? "/v/sub/a.dat") => #f)
            (check (host-storage-file-exists? "/v/sub/bin.u8") => #t)))
        ;; Ensure nothing touched real filesystem
        (check (host-storage-file-exists? "/v/sub/bin.u8") => #f)))

    (test-case "HostTransportCap. hermetic transport intercepts HTTP/TCP with zero physical sockets"
      (let* ((seen '())
             (htrans (make-hermetic-host-transport-capability
                       http-get:  (lambda (url headers)
                                    (set! seen (cons (list 'get url headers) seen))
                                    'mock-get-response)
                       http-post: (lambda (url headers body)
                                    (set! seen (cons (list 'post url headers body) seen))
                                    'mock-post-response)
                       open-tcp-client: (lambda (spec)
                                          (set! seen (cons (list 'tcp spec) seen))
                                          'mock-tcp-port))))
        (check (host-transport-capability? htrans) => #t)
        (with-host-transport-capability
          htrans
          (lambda ()
            (check (host-transport-http-get "http://virtual.local/health" headers: '(("X-Test" . "1")))
                   => 'mock-get-response)
            (check (host-transport-http-post "http://virtual.local/v1" headers: '() body: (u8vector 9))
                   => 'mock-post-response)
            (check (host-transport-open-tcp-client '(server-address: "virtual" port-number: 9999))
                   => 'mock-tcp-port)))
        (check (= (length seen) 3) => #t)
        (check (eq? (.@ (active-host-transport-capability) provider-id) 'posix-host-transport) => #t)))

    (test-case "All 7 orthogonal physical-world slices remain strictly independent under nested scopes"
      (let ((vclk   (make-virtual-host-clock-capability 777.0 0.0))
            (vfs    (make-hermetic-host-storage-capability '(("/k/a" . "ok"))))
            (venv   (make-hermetic-host-env-capability 'test-iso-env '(("KONT_TEST_SLICE" . "iso-7"))))
            (htrans (make-hermetic-host-transport-capability http-get: (lambda (_u _h) 'ok-7))))
        (with-host-clock-capability
          vclk
          (lambda ()
            (with-host-storage-capability
              vfs
              (lambda ()
                (with-host-env-capability
                  venv
                  (lambda ()
                    (with-host-transport-capability
                      htrans
                      (lambda ()
                        (check (= (now-s) 777.0) => #t)
                        (check (host-storage-read-file-string "/k/a") => "ok")
                        (check (host-env-get "KONT_TEST_SLICE" #f) => "iso-7")
                        (check (host-transport-http-get "http://x" headers: '()) => 'ok-7)
                        ;; Blind GPU slice untouched (unregistered fail-closed sentinel by default)
                        (check (active-blind-gpu-device-capability) => #f)
                        (check (blind-gpu-dev-create) => #f)
                        (check (host-os-telemetry-capability? (active-host-os-telemetry-capability)) => #t)
                        (check (host-process-capability? (active-host-process-capability)) => #t)))))))))))))
