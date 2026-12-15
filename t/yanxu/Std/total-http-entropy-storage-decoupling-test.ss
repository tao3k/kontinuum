;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hermetic 12-Slice Physical-World Port Decoupling Test Suite:
;;;   - Slice #11: `HostHttpServerCap.` (`host.http-server`) — zero OS TCP bind,
;;;     in-memory static mux, JSON & SSE streaming round-trip through real
;;;     `server/wire/http-json.ss`, exact-once idempotent stop, fail-closed post-stop
;;;   - Slice #12: `HostEntropyCap.` (`host.entropy`) — zero OS CSPRNG calls,
;;;     deterministic seeded SplitMix64 replay, `std/ops/hash-ops` delegation
;;;   - Polymorphic `HostStorageCap.` `host-file-info-{type,size,mtime-s}` on
;;;     both hermetic VFS files & directories with virtual clock
;;;   - Polymorphic `HostTransportCap.` `host-http-client-response-{status,content,headers,text}`
;;;     with `std/testing/scenario-suite-runner` (`scenario-http-request-json`) zero-network test
;;;   - 12-Slice orthogonality & strict LIFO unwind on exception

(import :std/test
        :std/io
        :std/encoding/json
        :tao3k/kontinuum/std/contracts/host-http-port-capability
        :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
        :tao3k/kontinuum/std/contracts/host-os-port-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/std/testing/scenario-suite-runner
        :tao3k/kontinuum/server/wire/http-json)

(export total-http-entropy-storage-decoupling-test)

(def total-http-entropy-storage-decoupling-test
  (test-suite "12-slice HTTP server, entropy, file-info, and HTTP client hermetic decoupling"

    (test-case "Hermetic HostHttpServerCap: zero OS TCP bind, JSON + SSE wire dispatch, exact-once stop"
      (let ((hcap (make-hermetic-host-http-server-capability)))
        (check (host-http-server-capability? hcap) => #t)
        (with-host-http-server-capability hcap
          (lambda ()
            (let* ((mux (host-http-server-make-static-mux
                          (list
                            (cons "/health"
                                  (lambda (_req resp)
                                    (write-json-response! resp OK (hash ("status" "ok") ("hermetic" #t)))))
                            (cons "/v1/echo"
                                  (lambda (req resp)
                                    (let ((obj (read-request-json req)))
                                      (write-json-response! resp OK
                                        (hash ("echo" (json-get obj "msg")))))))
                            (cons "/v1/sse"
                                  (lambda (_req resp)
                                    (let ((w (begin-sse-stream! resp)))
                                      (BufferedWriter-write-string-utf8 w "data: {\"ok\":true}\n\n")
                                      (write-sse-done! w)))))))
                   (log-sink (make-quiet-http-log-sink))
                   (srv (host-http-server-start!
                          mux: mux
                          listen: '("inet4:127.0.0.1:0")
                          log: log-sink
                          max-connections: 64
                          request-timeout-s: 10
                          response-timeout-s: 30)))
              (check (hermetic-http-server? srv) => #t)
              (check (hermetic-http-server-stopped? srv) => #f)
              (check (hermetic-http-server-active-count hcap) => 1)

              ;; 1. GET /health through real `write-json-response!`
              (let* ((jopts (JSONReadOptions key-as-symbol: #f object-as-hash: #t))
                     (r1 (hermetic-http-server-dispatch! srv "GET" "/health"))
                     (j1 (string->json (hermetic-http-response-body-string r1) jopts)))
                (check (host-http-status-code (hermetic-http-response-status r1)) => 200)
                (check (hash-ref j1 "status") => "ok")
                (check (hash-ref j1 "hermetic") => #t))

              ;; 2. POST /v1/echo through real `read-request-json` + `write-json-response!`
              (let* ((jopts (JSONReadOptions key-as-symbol: #f object-as-hash: #t))
                     (r2 (hermetic-http-server-dispatch! srv "POST" "/v1/echo"
                                                         "{\"msg\":\"zero-socket\"}"))
                     (j2 (string->json (hermetic-http-response-body-string r2) jopts)))
                (check (host-http-status-code (hermetic-http-response-status r2)) => 200)
                (check (hash-ref j2 "echo") => "zero-socket"))

              ;; 3. SSE streaming through real `begin-sse-stream!` + `write-sse-done!`
              (let* ((r3 (hermetic-http-server-dispatch! srv "POST" "/v1/sse"))
                     (s3 (hermetic-http-response-body-string r3)))
                (check (host-http-status-code (hermetic-http-response-status r3)) => 200)
                (check (string-contains? s3 "data: {\"ok\":true}") => #t)
                (check (string-contains? s3 "[DONE]") => #t))

              ;; 4. Missing route returns 404
              (let ((r4 (hermetic-http-server-dispatch! srv "GET" "/missing")))
                (check (host-http-status-code (hermetic-http-response-status r4)) => 404))

              ;; 5. Exact-once idempotent stop & fail-closed post-stop dispatch
              (host-http-server-stop! srv)
              (check (hermetic-http-server-stopped? srv) => #t)
              (check (hermetic-http-server-active-count hcap) => 0)
              (host-http-server-stop! srv)
              (check (hermetic-http-server-active-count hcap) => 0)
              (let ((r5 (hermetic-http-server-dispatch! srv "GET" "/health")))
                (check (host-http-status-code (hermetic-http-response-status r5)) => 503)))))))

    (test-case "Hermetic HostEntropyCap: deterministic SplitMix64 replay & hash-ops delegation"
      (let ((e1 (make-hermetic-host-entropy-capability #x123456789abcdef0))
            (e2 (make-hermetic-host-entropy-capability #x123456789abcdef0))
            (e3 (make-hermetic-host-entropy-capability #xdeadbeefcafebabe)))
        (check (host-entropy-capability? e1) => #t)
        (let ((b1 (with-host-entropy-capability e1
                    (lambda ()
                      (let ((a (host-entropy-bytes 16))
                            (b (random-bytes 16)))
                        (list a b)))))
              (b2 (with-host-entropy-capability e2
                    (lambda ()
                      (let ((a (host-entropy-bytes 16))
                            (b (random-bytes 16)))
                        (list a b)))))
              (b3 (with-host-entropy-capability e3
                    (lambda () (host-entropy-bytes 16)))))
          (check (equal? (car b1) (car b2)) => #t)
          (check (equal? (cadr b1) (cadr b2)) => #t)
          (check (equal? (car b1) (cadr b1)) => #f)
          (check (equal? (car b1) b3) => #f)
          (check (u8vector-length (car b1)) => 16)
          (check (u8vector-length (with-host-entropy-capability e1 (lambda () (host-entropy-bytes 0)))) => 0))))

    (test-case "Polymorphic HostStorageCap file-info accessors across hermetic VFS files & dirs"
      (let ((vclk (make-virtual-host-clock-capability 4242.5 0.0))
            (vfs  (make-hermetic-host-storage-capability '())))
        (with-host-clock-capability vclk
          (lambda ()
            (with-host-storage-capability vfs
              (lambda ()
                (host-storage-create-directory* "/vfs/models")
                (host-storage-write-file-u8vector "/vfs/models/weights.bin" (string->utf8 "abcdef0123"))
                (let ((fi-file (host-storage-file-info "/vfs/models/weights.bin"))
                      (fi-dir  (host-storage-file-info "/vfs/models")))
                  (check (host-file-info-type fi-file) => 'regular)
                  (check (host-file-info-size fi-file) => 10)
                  (check (host-file-info-mtime-s fi-file) => 4242.5)
                  (check (host-file-info-type fi-dir) => 'directory)
                  (check (host-file-info-size fi-dir) => 0)
                  (check (host-file-info-mtime-s fi-dir) => 4242.5))))))))

    (test-case "Polymorphic HostTransportCap HTTP client response with live-suite-runner zero-network"
      (let ((ht (make-hermetic-host-transport-capability
                  http-get:
                    (lambda (_url _hdrs)
                      (make-hermetic-http-client-response 200 "{\"status\":\"ok\",\"model\":\"hermetic\"}"))
                  http-post:
                    (lambda (_url _hdrs _body)
                      (make-hermetic-http-client-response 200 "{\"choices\":[{\"message\":{\"content\":\"42\"}}]}")))))
        (with-host-transport-capability ht
          (lambda ()
            (let ((tgt (make-default-scenario-server-target base-url: "http://127.0.0.1:9999")))
              (let-values (((st obj _dt) (scenario-http-request-json tgt "GET" "/health")))
                (check st => 200)
                (check (hash-ref obj "status") => "ok")
                (check (hash-ref obj "model") => "hermetic"))
              (let-values (((st2 obj2 _dt2)
                            (scenario-http-request-json tgt "POST" "/v1/chat/completions"
                                                    (hash ("model" "hermetic")))))
                (check st2 => 200)
                (check (pair? (hash-ref obj2 "choices")) => #t)))))))

    (test-case "12-slice orthogonality & strict LIFO unwind on exception"
      (let ((orig-http (active-host-http-server-capability))
            (orig-ent  (active-host-entropy-capability))
            (orig-env  (active-host-env-capability))
            (orig-blk  (active-host-block-device-capability))
            (hcap      (make-hermetic-host-http-server-capability))
            (ecap      (make-hermetic-host-entropy-capability 99)))
        (with-catch
          (lambda (_e) (void))
          (lambda ()
            (with-host-http-server-capability hcap
              (lambda ()
                (with-host-entropy-capability ecap
                  (lambda ()
                    (check (eq? (active-host-http-server-capability) hcap) => #t)
                    (check (eq? (active-host-entropy-capability) ecap) => #t)
                    ;; Orthogonal slices remain completely untouched
                    (check (eq? (active-host-env-capability) orig-env) => #t)
                    (check (eq? (active-host-block-device-capability) orig-blk) => #t)
                    (error "forced-lifo-unwind")))))))
        (check (eq? (active-host-http-server-capability) orig-http) => #t)
        (check (eq? (active-host-entropy-capability) orig-ent) => #t)))))
