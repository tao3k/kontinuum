;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu Property-Based Test: Pure Gerbil-Stdlib HTTP Server Framework,
;;; POO Feature Dynamic-Config Pull, Native Status Preservation, Atomic ServerMux
;;; Non-Aliasing, and LIFO Drain-Before-Release Conservation.

(import :std/test
        :std/sync/atomic
        :std/encoding/json
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-http-port-capability
                 host-http-status-code host-http-status-reason
                 host-http-status-from-code host-http-status-from-string
                 make-hermetic-host-http-server-capability
                 with-host-http-server-capability
                 hermetic-http-server-dispatch!
                 hermetic-http-response-status
                 hermetic-http-response-body-string)
        (only-in :tao3k/kontinuum/profiles/config/objects
                 DefaultConfigInterface.
                 HttpServerConfigProfile.
                 http-server-config-proto->desc
                 http-server-config-bounds-valid?
                 http-server-config-desc-max-connections
                 http-server-config-desc-request-timeout-s
                 http-server-config-desc-response-timeout-s
                 http-server-config-desc-max-body-bytes
                 resolve-config-domain-entry)
        (only-in :tao3k/kontinuum/runtime/config/dynamic-config
                 make-dynamic-config-runtime
                 dynamic-config-reload-json!)
        :tao3k/kontinuum/server/wire/http-framework
        :tao3k/kontinuum/server/wire/http-framing
        (only-in :tao3k/kontinuum/server/wire/features/http-framework/objects
                 HttpFrameworkExports))

(export http-server-framework-feature-config-pbt-test)

(def %test-json-opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
(def (%parse-json-ht s) (string->json s %test-json-opts))

(def http-server-framework-feature-config-pbt-test
  (test-suite "Pure Gerbil-Stdlib HTTP Server Framework & Feature Config Dispatch PBT"

    (test-case "HFW-1: http-server Dynamic Config domain admissibility, aliases & hot-reload"
      (let-values (((k1 c1 _e1 _n1) (resolve-config-domain-entry DefaultConfigInterface. 'http-server))
                   ((k2 c2 _e2 _n2) (resolve-config-domain-entry DefaultConfigInterface. 'http-transport)))
        (check k1 => 'active)
        (check c1 => 'http-server)
        (check k2 => 'active)
        (check c2 => 'http-server))
      (let ((d (http-server-config-proto->desc HttpServerConfigProfile.)))
        (check (http-server-config-desc-max-connections d) => 512)
        (check (http-server-config-desc-request-timeout-s d) => 60)
        (check (http-server-config-desc-response-timeout-s d) => 600)
        (check (http-server-config-desc-max-body-bytes d) => 33554432))
      (check (http-server-config-bounds-valid? 19440 512 60 600 33554432 16384 4096 15) => #t)
      (check (http-server-config-bounds-valid? 19440 0 60 600 33554432 16384 4096 15) => #f)
      (check (http-server-config-bounds-valid? 19440 512 700 600 33554432 16384 4096 15) => #f)
      (check (http-server-config-bounds-valid? 70000 512 60 600 33554432 16384 4096 15) => #f))

    (test-case "HFW-2: Native Gerbil HTTP status code & reason preservation (including 202 Accepted)"
      (for-each
        (lambda (pair)
          (let* ((code   (car pair))
                 (str    (cdr pair))
                 (st-c   (host-http-status-from-code code))
                 (st-s   (host-http-status-from-string str)))
            (check (host-http-status-code st-c) => code)
            (check (host-http-status-code st-s) => code)
            (check (string=? (http-status-reason code) (host-http-status-reason code)) => #t)))
        '((200 . "200 OK")
          (201 . "201 Created")
          (202 . "202 Accepted")
          (204 . "204 No Content")
          (400 . "400 Bad Request")
          (403 . "403 Forbidden")
          (404 . "404 Not Found")
          (408 . "408 Request Timeout")
          (409 . "409 Conflict")
          (410 . "410 Gone")
          (413 . "413 Payload Too Large")
          (422 . "422 Unprocessable Entity")
          (429 . "429 Too Many Requests")
          (500 . "500 Internal Server Error")
          (502 . "502 Bad Gateway")
          (503 . "503 Service Unavailable")
          (504 . "504 Gateway Timeout")))
      ;; Out-of-range fails closed to 500
      (check (host-http-status-code (host-http-status-from-code 99)) => 500)
      (check (host-http-status-code (host-http-status-from-code 600)) => 500)
      (check (host-http-status-code (host-http-status-from-string "invalid")) => 500))

    (test-case "HFW-3..5: Domain-blind POO feature mount, Dynamic Config sync, non-aliasing, longest-prefix, auth, body cap, orthogonal unmount & LIFO release"
      (let* ((cap        (make-hermetic-host-http-server-capability))
             (dc-rt      (make-dynamic-config-runtime DefaultConfigInterface.))
             (reloads    '())
             (releases   '()))
        (with-host-http-server-capability cap
          (lambda ()
            (let ((fw (make-http-framework-server
                        dynamic-config: dc-rt
                        admin-token: "secret-admin-tok"
                        listen-port: 19991)))
              ;; Mount 1: mod-a (exact + short prefix)
              (check
                (http-framework-mount! fw
                  (make-http-feature-mount 'mod-a
                    config-domain: 'http-server
                    pull-config: (lambda (rt) (let-values (((d g _r) (http-framework-pull-transport-config rt))) (cons g d)))
                    on-config-reload: (lambda (old new) (set! reloads (cons (list 'mod-a (car old) (car new)) reloads)))
                    on-release: (lambda (_cfg) (set! releases (append releases '(mod-a))))
                    build-routes:
                      (lambda (cfg)
                        (list
                          (make-http-route "GET" "/v1/alpha"
                            (lambda (ctx) (http-ctx-send-json! ctx 200 (hash ("mod" "a") ("gen" (car cfg))))))
                          (make-http-route "GET" "/v1/admin/"
                            (lambda (ctx) (http-ctx-send-json! ctx 200 (hash ("prefix" "short"))))
                            match-kind: 'prefix
                            auth-policy: 'admin-bearer)))))
                => #t)

              ;; Mount 2: mod-b (longer prefix + 202 Accepted route)
              (check
                (http-framework-mount! fw
                  (make-http-feature-mount 'mod-b
                    on-release: (lambda (_cfg) (set! releases (append releases '(mod-b))))
                    build-routes:
                      (lambda (_cfg)
                        (list
                          (make-http-route "GET" "/v1/admin/policy-envelope/"
                            (lambda (ctx) (http-ctx-send-json! ctx 200 (hash ("prefix" "long-policy"))))
                            match-kind: 'prefix
                            auth-policy: 'admin-bearer)
                          (make-http-route "POST" "/v1/async-job"
                            (lambda (ctx) (http-ctx-send-json! ctx 202 (hash ("status" "accepted")))))))))
                => #t)

              ;; Mount 3: mod-c (exact route beating mod-a's prefix + body cap)
              (check
                (http-framework-mount! fw
                  (make-http-feature-mount 'mod-c
                    on-release: (lambda (_cfg) (set! releases (append releases '(mod-c))))
                    build-routes:
                      (lambda (_cfg)
                        (list
                          (make-http-route "GET" "/v1/admin/exact-ping"
                            (lambda (ctx) (http-ctx-send-json! ctx 200 (hash ("exact" #t)))))
                          (make-http-route "POST" "/v1/tiny"
                            (lambda (ctx) (http-ctx-send-json! ctx 200 (hash ("len" (string-length (http-ctx-body-utf8 ctx))))))
                            max-body-bytes: 16)))))
                => #t)

              ;; Conflicting route from another module MUST fail closed (`#f`) without mutating mounts
              (check
                (http-framework-mount! fw
                  (make-http-feature-mount 'mod-conflict
                    build-routes:
                      (lambda (_cfg)
                        (list
                          (make-http-route "GET" "/v1/alpha"
                            (lambda (ctx) (http-ctx-send-json! ctx 200 (hash ("hijack" #t)))))))))
                => #f)
              (check (memq 'mod-conflict (http-framework-mounted-ids fw)) => #f)

              ;; Start server on Hermetic HostHttpServerCap (native Gerbil ServerMux path)
              (http-framework-start! fw)
              (check (http-framework-phase fw) => 'running)
              (let ((srv (atomic-box-ref (.@ fw httpd-box))))
                ;; 1. Exact beats prefix
                (let ((r (hermetic-http-server-dispatch! srv "GET" "/v1/admin/exact-ping")))
                  (check (host-http-status-code (hermetic-http-response-status r)) => 200)
                  (check (hash-get (%parse-json-ht (hermetic-http-response-body-string r)) "exact") => #t))

                ;; 2. Admin Bearer auth fail-closed (403 without token, 200 with Bearer token)
                (let ((r403 (hermetic-http-server-dispatch! srv "GET" "/v1/admin/policy-envelope/cell1")))
                  (check (host-http-status-code (hermetic-http-response-status r403)) => 403))

                ;; 3. Longer prefix strictly beats shorter prefix
                (let ((r200 (hermetic-http-server-dispatch! srv "GET" "/v1/admin/policy-envelope/cell1"
                                                            '#u8() '(("Authorization" . "Bearer secret-admin-tok")))))
                  (check (host-http-status-code (hermetic-http-response-status r200)) => 200)
                  (check (hash-get (%parse-json-ht (hermetic-http-response-body-string r200)) "prefix") => "long-policy"))

                ;; 4. Native 202 Accepted preserved end-to-end
                (let ((r202 (hermetic-http-server-dispatch! srv "POST" "/v1/async-job" "{}")))
                  (check (host-http-status-code (hermetic-http-response-status r202)) => 202))

                ;; 5. Path smuggling rejected fail-closed with 404
                (let ((rsmug (hermetic-http-server-dispatch! srv "GET" "/v1/../alpha")))
                  (check (host-http-status-code (hermetic-http-response-status rsmug)) => 404))

                ;; 6. Body byte ceiling enforced with 413
                (let ((r413 (hermetic-http-server-dispatch! srv "POST" "/v1/tiny" "0123456789abcdef_overflow")))
                  (check (host-http-status-code (hermetic-http-response-status r413)) => 413))

                ;; 7. Live Dynamic Config hot-reload propagates to framework + mounted modules!
                (dynamic-config-reload-json!
                  dc-rt 'http-server
                  "{\"max-connections\": 256, \"request-timeout-s\": 30, \"response-timeout-s\": 300, \"max-body-bytes\": 65536}")
                (let ((new-gen (http-framework-sync-config! fw)))
                  (check (fx> new-gen 1) => #t)
                  (check (http-server-config-desc-max-connections (http-framework-config-desc fw)) => 256)
                  (check (http-server-config-desc-request-timeout-s (http-framework-config-desc fw)) => 30)
                  (check (pair? reloads) => #t)
                  (let ((ra (hermetic-http-server-dispatch! srv "GET" "/v1/alpha")))
                    (check (hash-get (%parse-json-ht (hermetic-http-response-body-string ra)) "gen") => new-gen))
                  ;; Invalid reload (`request-timeout-s > response-timeout-s`) MUST fail closed without advancing gen
                  (with-catch void
                    (lambda ()
                      (dynamic-config-reload-json!
                        dc-rt 'http-server
                        "{\"request-timeout-s\": 900, \"response-timeout-s\": 300}")))
                  (check (http-framework-sync-config! fw) => new-gen)
                  (check (http-server-config-desc-request-timeout-s (http-framework-config-desc fw)) => 30))

                ;; 8. Orthogonal unmount of mod-b removes ONLY mod-b routes & runs its release once
                (check (http-framework-unmount! fw 'mod-b) => #t)
                (check releases => '(mod-b))
                (let ((rgone (hermetic-http-server-dispatch! srv "POST" "/v1/async-job" "{}")))
                  (check (host-http-status-code (hermetic-http-response-status rgone)) => 404))
                (let ((rstill (hermetic-http-server-dispatch! srv "GET" "/v1/alpha")))
                  (check (host-http-status-code (hermetic-http-response-status rstill)) => 200))

                ;; 9. Drain-before-release LIFO shutdown: mod-c (newer) released before mod-a (older)
                (http-framework-stop! fw)
                (check (http-framework-phase fw) => 'stopped)
                (check releases => '(mod-b mod-c mod-a))
                (let ((r503 (hermetic-http-server-dispatch! srv "GET" "/v1/alpha")))
                  (check (host-http-status-code (hermetic-http-response-status r503)) => 503))

                ;; 10. Strict idempotency of stop! (zero double-release!)
                (http-framework-stop! fw)
                (check releases => '(mod-b mod-c mod-a)))

              ;; Feature export integrity
              (check (.@ HttpFrameworkExports feature) => 'http-framework))))))
    ))

(def (main . _args)
  (displayln "Run via gxtest"))
