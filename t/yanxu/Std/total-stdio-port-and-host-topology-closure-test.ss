;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; End-to-End Verification for Kontinuum's 27-Slice Total Hermetic World:
;;;   1. `HostEndpointsAndPathsCap.` (Physical Slice #17 / World Slice #27):
;;;      loopback topology, `.cache/` / `.gerbil/` / models root paths,
;;;      host toolchain executables, query counting, and nested LIFO unwind.
;;;   2. All 10 polymorphic `:std/io` stream & buffered-I/O operations on
;;;      pure-Scheme hermetic stream/buffered readers & writers (including
;;;      live `server/wire/http-json.ss` SSE chunk emission!).
;;;   3. All 5 polymorphic Gambit binary-port lifecycle & subu8vector operations
;;;      (`host-port-close!`, `host-port-close-input!`, `host-port-close-output!`,
;;;       `host-port-read-subu8vector!`, `host-port-write-subu8vector!`) on
;;;      pure-Scheme hermetic byte ports.
;;;   4. Full 17/17 physical and 27/27 total hermetic world audit & snapshot.

(import :std/test
        :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        :tao3k/kontinuum/std/contracts/hermetic-world-capability
        (only-in :tao3k/kontinuum/server/wire/http-json
                 write-sse-done!
                 write-sse-event!))

(export total-stdio-port-and-host-topology-closure-test)

(def total-stdio-port-and-host-topology-closure-test
  (test-suite "Total :std/io, Binary Port Lifecycle & Host Topology 27-Slice Closure"

    (test-case "1. HostEndpointsAndPathsCap. native & hermetic virtual topology + nested LIFO unwind"
      (check (host-endpoints-and-paths-capability? DefaultHostEndpointsAndPathsCap.) => #t)
      (check (host-default-loopback-address) => "127.0.0.1")
      (check (host-loopback-address? "127.0.0.1") => #t)
      (check (host-loopback-address? "localhost") => #t)
      (check (host-loopback-address? "10.0.0.1") => #f)
      (check (host-cache-root) => ".cache")
      (check (host-cache-subpath "formal-cas") => ".cache/formal-cas")
      (check (host-build-runtime-root) => ".gerbil")
      (check (host-build-runtime-subpath "runtime/worker") => ".gerbil/runtime/worker")
      (let* ((h1 (make-hermetic-host-endpoints-and-paths-capability
                   'hermetic-ep-outer
                   loopback: "10.99.0.1"
                   cache-root: "/virtual/cache"
                   build-runtime-root: "/virtual/runtime"
                   models-root: "/virtual/models"
                   c-compiler: "virtual-cc"
                   shell-executable: "virtual-sh"
                   ps-executable: "virtual-ps"))
             (h2 (make-hermetic-host-endpoints-and-paths-capability
                   'hermetic-ep-inner
                   loopback: "10.99.0.2"
                   cache-root: "/inner/cache")))
        (with-host-endpoints-and-paths-capability h1
          (lambda ()
            (check (host-default-loopback-address) => "10.99.0.1")
            (check (host-loopback-address? "10.99.0.1") => #t)
            (check (host-cache-subpath "msl-staging") => "/virtual/cache/msl-staging")
            (check (host-build-runtime-subpath "e2e-store") => "/virtual/runtime/e2e-store")
            (check (host-models-root) => "/virtual/models")
            (check (host-model-dir-for-id "Qwen4-35B-A3B") => "/virtual/models/Qwen4-35B-A3B")
            (check (host-default-c-compiler) => "virtual-cc")
            (check (host-default-shell-executable) => "virtual-sh")
            (check (host-default-ps-executable) => "virtual-ps")
            (with-host-endpoints-and-paths-capability h2
              (lambda ()
                (check (host-default-loopback-address) => "10.99.0.2")
                (check (host-cache-root) => "/inner/cache")))
            ;; LIFO unwind restored h1
            (check (host-default-loopback-address) => "10.99.0.1")
            (check (> (hermetic-host-endpoints-and-paths-query-count h1) 0) => #t)))
        ;; LIFO unwind restored native baseline
        (check (host-default-loopback-address) => "127.0.0.1")
        (check (host-cache-root) => ".cache")))

    (test-case "2. Polymorphic :std/io stream/buffered ops + hermetic SSE emission"
      (let* ((wtr (make-hermetic-stream-writer))
             (bw  (host-transport-open-buffered-writer wtr)))
        (check (hermetic-stream-writer? wtr) => #t)
        (check (hermetic-buffered-writer? bw) => #t)
        (check (host-transport-writer-write wtr (string->utf8 "HTTP/1.1 200 OK\r\n")) => 17)
        (check (host-transport-buffered-writer-write-string-utf8 bw "X-Test: 1\r\n\r\n") => 13)
        (host-transport-buffered-writer-flush! bw)
        (check (hermetic-buffered-writer-flushes bw) => 1)
        (write-sse-event! bw "ping" (hash ("ok" #t)))
        (write-sse-done! bw)
        (check (>= (hermetic-buffered-writer-flushes bw) 3) => #t)
        (let* ((bytes (hermetic-buffered-writer-bytes bw))
               (rdr   (make-hermetic-stream-reader bytes))
               (br    (host-transport-open-buffered-reader rdr)))
          (check (hermetic-stream-reader? rdr) => #t)
          (check (hermetic-buffered-reader? br) => #t)
          (check (host-transport-buffered-reader-peek-u8 br) => (char->integer #\H))
          (check (host-transport-buffered-reader-read-line-utf8 br) => "HTTP/1.1 200 OK")
          (check (host-transport-buffered-reader-read-line-utf8 br) => "X-Test: 1")
          (check (host-transport-buffered-reader-read-line-utf8 br) => "")
          (let* ((probe (make-u8vector 6 0))
                 (got   (host-transport-reader-read rdr probe 0 6 0)))
            (check got => 6)
            (check (utf8->string probe) => "event:")))
        (host-transport-writer-close! wtr)
        (check (hermetic-stream-writer-closed? wtr) => #t)))

    (test-case "3. Polymorphic binary port lifecycle & subu8vector ops on hermetic byte port"
      (let* ((p   (make-hermetic-byte-port))
             (src (string->utf8 "KONTINUUM-BYTE-PORT"))
             (n   (u8vector-length src))
             (dst (make-u8vector n 0)))
        (check (hermetic-byte-port? p) => #t)
        (check (hermetic-byte-port-closed? p) => #f)
        (check (host-port-write-subu8vector! src 0 n p) => n)
        (check (host-port-read-subu8vector! dst 0 n p) => n)
        (check (utf8->string dst) => "KONTINUUM-BYTE-PORT")
        (check (u8vector-length (hermetic-byte-port-bytes p)) => n)
        (host-port-close-input! p)
        (check (hermetic-byte-port-closed? p) => #t)
        (host-port-close-output! p)
        (host-port-close! p)
        (check (host-port-read-subu8vector! dst 0 n p) => 0)))

    (test-case "4. Unified 17-slice physical & 27-slice total hermetic world audit"
      (check (length +physical-world-slice-names+) => 17)
      (check (length +total-hermetic-world-slice-names+) => 27)
      (check (not (not (memq 'host.endpoints-paths +physical-world-slice-names+))) => #t)
      (let ((tw (make-total-hermetic-world)))
        (with-total-hermetic-world tw
          (lambda ()
            (check (total-hermetic-world-all-slices-hermetic? tw) => #t)
            (check (length (total-hermetic-world-audit-active-slices)) => 27)
            (check (host-cache-root) => "/hermetic/cache")
            (check (host-build-runtime-root) => "/hermetic/runtime")
            (check (host-models-root) => "/hermetic/models")
            (check (host-default-c-compiler) => "hermetic-cc")
            (let ((snap (total-hermetic-world-snapshot tw)))
              (check (cdr (assq 'all-hermetic? snap)) => #t)
              (check (cdr (assq 'slice-count snap)) => 27))))
        (check (host-cache-root) => ".cache")
        (check (host-build-runtime-root) => ".gerbil")))))
