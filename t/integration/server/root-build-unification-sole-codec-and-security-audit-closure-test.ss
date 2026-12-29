;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout E2E & Adversarial Security Gate for ADR-0161 (REQ-JPROTO-51..55):
;;;   1. REQ-JPROTO-51: Single slim root `build.ss` (`:std/cli/getopt` + `defbuild-script`),
;;;      `dev/build-fanout-serve.ss` & `dev/build-kontinuum.ss` deleted, `exe:` flags owned
;;;      by `server/http-plane/build.ss`, C-sidecar flags derived from `(gerbil-path)` /
;;;      `GERBIL_LOADPATH` in `csrc/build.ss` (zero hardcoded `.gerbil/runtime`), pure
;;;      `dev/check-actuator-boundary.ss`, clean `dev/just/{build,serve}.just`.
;;;   2. REQ-JPROTO-52: Final forwarding shim `server/http-plane/features/cluster-gateway/protocol-json-proto.ss`
;;;      deleted (all 3 shims gone -> sole canonical `profiles/inference/json-proto-codec.ss`),
;;;      4 promoted POO combinators (`record-defaults`, `record-extend`, `json-proto-file`,
;;;      `json-proto-decode`) + `scan-json-proto!` verified live, zero stale imports repo-wide.
;;;   3. REQ-JPROTO-53 (Audit F19): Live fail-closed `400 Bad Request` on non-exact-int /
;;;      negative / float / string / bool / oversized `force_evict_count` and reap params.
;;;   4. REQ-JPROTO-54 (Audits F21 & F23): Exact zero-alloc HTTP/1.1 request-line parser,
;;;      zero unanchored `http-str-find-sub` probes/admin routes, live anti-smuggling,
;;;      no implicit `1001` on `retract-lazy` or malformed `tenant_domain`, and `409 Conflict`
;;;      on HTTP `policy_path` traversal (`..`, `\`, control byte).
;;;   5. REQ-JPROTO-55: Repo-wide `0` allocating `(string=? (substring ...))` across all
;;;      executable Scheme roots, `60` canonical zero-digit JSON protos, dual `<800L` gates.

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .o .ref .slot?)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/emmu-streaming-silicon-serving
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-cloud-daemon
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-daemon-lifecycle
        "./manifest-contract-test-kit.ss")

(export root-build-unification-sole-codec-and-security-audit-closure-test)

(def (%has-alloc-substr-eq? path)
  (sexp-file-has-form?
    path
    (lambda (x)
      (and (pair? x)
           (eq? (car x) 'string=?)
           (pair? (cdr x))
           (pair? (cadr x))
           (eq? (caadr x) 'substring)))))

(def (%has-unanchored-rl-find? path)
  (sexp-file-has-form?
    path
    (lambda (x)
      (and (pair? x)
           (eq? (car x) 'http-str-find-sub)
           (pair? (cdr x))
           (pair? (cddr x))
           (string? (caddr x))
           (or (string-prefix? "GET /" (caddr x))
               (string-prefix? "POST /" (caddr x)))))))

(def (%make-mock-gw auth-pol audit-path)
  (let* ((lc (make-gateway-lifecycle-state "/tmp/kont-p96-mock.kpack" -1)))
    (set-box! (.ref lc 'max-clusters-per-tenant-box) 8)
    (when auth-pol
      (set-box! (.ref lc 'auth-policy-box) auth-pol)
      (set-box! (.ref lc 'auth-policy-version-box) 1))
    (when audit-path
      (set-box! (.ref lc 'audit-log-path-box) audit-path))
    (.o lifecycle: lc
        gpu-mutex: (make-mutex 'mock-gpu))))

(def root-build-unification-sole-codec-and-security-audit-closure-test
  (test-suite "ADR-0161 root build unification, sole codec, F19/F21/F23 closure & zero-alloc sweep"

    (test-case "REQ-JPROTO-51: Single slim root build.ss, zero dev/build conflicts, Scheme/C sidecar split"
      (check (file-exists? "build.ss") => #t)
      (check (file-exists? "csrc/build.ss") => #t)
      (check (file-exists? "server/http-plane/build.ss") => #t)
      (check (file-exists? "dev/build-fanout-serve.ss") => #f)
      (check (file-exists? "dev/build-kontinuum.ss") => #f)
      (check (fx<= (count-file-lines "build.ss") 60) => #t)
      ;; Official `:std/cli/getopt` + `defbuild-script` + `(.get Server __std-make-spec)`
      (check (sexp-file-imports-symbol? "build.ss" ':std/cli/getopt) => #t)
      (check (sexp-file-has-symbol? "build.ss" 'defbuild-script) => #t)
      (check (sexp-file-has-symbol? "build.ss" '__std-make-spec) => #t)
      (check (sexp-file-has-symbol? "build.ss" '%harmonize-darwin-deployment-target!) => #f)
      (check (sexp-file-has-symbol? "build.ss" '%module-json-proto-files) => #f)
      (check (sexp-file-has-symbol? "build.ss" 'assert-no-server-umbrella-ffi-imports!) => #t)
      (check (sexp-file-has-symbol? "build.ss" 'assert-pure-scheme-control-plane-boundary!) => #t)
      ;; `server/http-plane/build.ss` declares the sole `exe:` slot and its own link flags
      (check (sexp-file-build-exe-count "server/http-plane/build.ss") => 1)
      (check (sexp-file-has-string-literal? "server/http-plane/build.ss" "-ld-options") => #t)
      (check (sexp-file-has-string-literal? "server/http-plane/build.ss" ".gerbil/runtime") => #f)
      (check (sexp-file-has-string-literal? "csrc/build.ss" ".gerbil/runtime") => #f)
      (check (sexp-file-has-symbol? "csrc/build.ss" 'gerbil-path) => #t)
      (check (sexp-file-has-symbol? "server/http-plane/build.ss" 'gerbil-path) => #t)
      ;; `dev/check-actuator-boundary.ss` stays strictly a pure boundary guard (no build runner)
      (check (sexp-file-has-symbol? "dev/check-actuator-boundary.ss" 'run-server-build) => #f)
      ;; Just recipes use root `build.ss` with zero legacy `build-fanout-serve` / `KONTINUUM_TOOLCHAIN_LIBDIR`
      (let ((bj (read-file-text "dev/just/build.just"))
            (sj (read-file-text "dev/just/serve.just")))
        (check (string-contains bj "build-fanout-serve") => #f)
        (check (string-contains sj "build-fanout-serve") => #f)
        (check (string-contains bj "build-kontinuum") => #f)
        (check (string-contains sj "build-kontinuum") => #f)
        (check (not (not (string-contains bj "build.ss --ffi"))) => #t)
        (check (not (not (string-contains sj "build.ss --server-libs"))) => #t)
        (check (not (not (string-contains sj "build.ss --server"))) => #t)
        (check (string-contains sj "KONTINUUM_TOOLCHAIN_LIBDIR") => #f)
        (check (string-contains sj "KONTINUUM_NATIVE_RUNTIME_DIR") => #f)))

    (test-case "REQ-JPROTO-52: All 3 codec shims purged; sole canonical Plane-1 codec & combinators"
      (check (file-exists? "runtime/residency/json-proto-codec.ss") => #f)
      (check (file-exists? "models/mtl-graph/json-proto.ss") => #f)
      (check (file-exists? "server/http-plane/features/cluster-gateway/protocol-json-proto.ss") => #f)
      (check (file-exists? "profiles/inference/json-proto-codec.ss") => #t)
      (check (sexp-file-imports-mop? "profiles/inference/json-proto-codec.ss") => #f)
      (check (sexp-file-imports-prefix? "profiles/inference/json-proto-codec.ss" ":tao3k/kontinuum/runtime") => #f)
      (check (sexp-file-imports-prefix? "profiles/inference/json-proto-codec.ss" ":tao3k/kontinuum/server") => #f)
      (check (sexp-file-has-symbol? "profiles/inference/json-proto-codec.ss" 'scan-json-proto!) => #f)
      ;; Live check of promoted POO combinators (`record-defaults`, `record-extend`, `json-proto-decode`)
      (let* ((BaseC (Record host: [String default: "127.0.0.1"]
                            port: [Integer default: 8080]))
             (ExtC  (record-extend BaseC (Record tls: [Bool default: #f])))
             (defs  (record-defaults ExtC))
             (dec   (json-proto-decode ExtC "{\"port\":9090,\"tls\":true}")))
        (check (.ref defs 'host) => "127.0.0.1")
        (check (.ref defs 'port) => 8080)
        (check (.ref defs 'tls)  => #f)
        (check (.ref dec 'host)  => "127.0.0.1")
        (check (.ref dec 'port)  => 9090)
        (check (.ref dec 'tls)   => #t))
      ;; Zero stale imports of ANY of the 3 deleted shims across all code & tests
      (let ((stale-syms (list (string->symbol (string-append ":tao3k/kontinuum/runtime/residency/" "json-proto-codec"))
                              (string->symbol (string-append ":tao3k/kontinuum/models/mtl-graph/" "json-proto"))
                              (string->symbol (string-append ":tao3k/kontinuum/server/http-plane/features/cluster-gateway/" "protocol-json-proto")))))
        (for-each
          (lambda (root)
            (for-each
              (lambda (f)
                (for-each (lambda (sym) (check (sexp-file-imports-symbol? f sym) => #f)) stale-syms))
              (list-files-recursive root ".ss")))
          '("compiler" "kernel" "models" "profiles" "runtime" "server" "t/integration/server" "t/yanxu")))
      ;; Live topological closure checks order and excludes all 3 shims
      (let* ((libs (sexp-resolve-server-lib-order))
             (ic   (list-index-of (lambda (s) (equal? s "profiles/inference/json-proto-codec")) libs))
             (io   (list-index-of (lambda (s) (equal? s "profiles/inference/openjev-compact")) libs))
             (iv   (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-verify")) libs))
             (ii   (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-index")) libs))
             (ip   (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-proto")) libs)))
        (check (and ic io iv ii ip (fx< ic io) (fx< ic iv) (fx< iv ii) (fx< ii ip)) => #t)
        (check (member "server/http-plane/features/cluster-gateway/protocol-json-proto" libs) => #f)))

    (test-case "REQ-JPROTO-53 (Audit F19): Fail-closed exact integer validation on streaming-fabric/reap"
      (reset-emmu-streaming-silicon-serving!)
      ;; Valid cases: empty body, 0, 1, 1024
      (for-each
        (lambda (body)
          (let-values (((code _ct resp)
                        (dispatch-emmu-streaming-silicon-route "POST" "/v1/emmu/sessions/streaming-fabric/reap" body)))
            (check code => 200)
            (check (hash-get (parse-json-object resp) "ok") => #t)))
        '("" "{}" "{\"force_evict_count\":0}" "{\"force_evict_count\":1}" "{\"force_evict_count\":1024}"))
      ;; Adversarial F19 cases: string, float, bool, null, array, negative, >1024, bad override params -> HTTP 400 (zero throw!)
      (for-each
        (lambda (bad-body)
          (let-values (((code _ct resp)
                        (dispatch-emmu-streaming-silicon-route "POST" "/v1/emmu/sessions/streaming-fabric/reap" bad-body)))
            (check code => 400)
            (check (hash-get (parse-json-object resp) "ok") => #f)))
        '("{\"force_evict_count\":\"evil\"}"
          "{\"force_evict_count\":1.5}"
          "{\"force_evict_count\":true}"
          "{\"force_evict_count\":null}"
          "{\"force_evict_count\":[1]}"
          "{\"force_evict_count\":-1}"
          "{\"force_evict_count\":1025}"
          "{\"force_evict_count\":1e99}"
          "{\"override_avail_mib\":\"bad\"}"
          "{\"override_avail_mib\":-10}"
          "{\"override_pressure_level\":99}"
          "{\"now_ms\":\"not-a-timestamp\"}")))

    (test-case "REQ-JPROTO-54 (Audits F21 & F23): Exact request-line parser, anti-smuggling, no default 1001, policy_path guard"
      ;; AST check: zero unanchored `http-str-find-sub` route checks in all 4 hardened modules
      (for-each
        (lambda (f) (check (%has-unanchored-rl-find? f) => #f))
        '("server/http-plane/features/cluster-gateway/mesh-gateway.ss"
          "server/http-plane/features/cluster-gateway/packstore-cloud-daemon.ss"
          "server/http-plane/features/cluster-gateway/packstore-tenant-auth-policy.ss"
          "server/http-plane/features/cluster-gateway/packstore-ratelimit-audit.ss"))
      ;; Exact matcher accepts canonical origin-form requests (+ query string)
      (check (http-rl-match? "GET /healthz HTTP/1.1" "GET" "/healthz") => #t)
      (check (http-rl-match? "GET /healthz?verbose=1 HTTP/1.1" "GET" "/healthz") => #t)
      (check (http-rl-match? "GET /admin/audit/tail?limit=15 HTTP/1.1" "GET" "/admin/audit/tail") => #t)
      (check (http-rl-query-param-int "GET /admin/audit/tail?limit=15 HTTP/1.1" "limit" 20 1 100) => 15)
      (check (http-rl-query-param-int "GET /admin/audit/tail?foo=1&limit=999 HTTP/1.1" "limit" 20 1 100) => 100)
      (check (http-rl-query-param-int "GET /admin/limit=7 HTTP/1.1" "limit" 20 1 100) => 20)
      ;; F21/F23 smuggling & traversal vectors rejected fail-closed
      (for-each
        (lambda (smug)
          (check (http-rl-match? smug "GET" "/healthz") => #f)
          (check (http-rl-match? smug "POST" "/admin/reload-policy") => #f)
          (check (http-rl-match? smug "GET" "/admin/audit/tail") => #f))
        '("POST /v1/chat/completions?x=GET%20/healthz HTTP/1.1"
          "POST /evil GET /healthz HTTP/1.1"
          "GET /healthz-evil HTTP/1.1"
          "GET /healthz/extra HTTP/1.1"
          "GET /healthz/../../admin/audit/tail HTTP/1.1"
          "GET /healthz/%2e%2e/admin HTTP/1.1"
          "GET /admin/%2f/audit/tail HTTP/1.1"
          "GET /admin/audit/tail%5c.. HTTP/1.1"
          "GET /admin/audit/tail-evil HTTP/1.1"
          "GET /foo?POST /admin/reload-policy HTTP/1.1"
          "POST /admin/reload-policy-evil HTTP/1.1"
          "GET http://evil.example/healthz HTTP/1.1"
          "GET /healthz#frag HTTP/1.1"
          "GET /healthz\\x HTTP/1.1"))
      ;; Invalid target detector rejects traversal/encoded-dot/backslash/fragment/non-origin
      (check (http-rl-valid-target? "GET /v1/models HTTP/1.1") => #t)
      (check (http-rl-valid-target? "GET /v1/../admin HTTP/1.1") => #f)
      (check (http-rl-valid-target? "GET /v1/%2E%2e/admin HTTP/1.1") => #f)
      (check (http-rl-valid-target? "GET /v1/%00 HTTP/1.1") => #f)
      (check (http-rl-valid-target? "get /healthz HTTP/1.1") => #f)
      ;; Strict u32 tenant extractor (zero implicit `1001`)
      (check (http-json-extract-valid-tenant (hash ("tenant_domain" 8801))) => 8801)
      (check (http-json-extract-valid-tenant (hash)) => #f)
      (check (http-json-extract-valid-tenant (hash ("tenant_domain" 0))) => #f)
      (check (http-json-extract-valid-tenant (hash ("tenant_domain" -1))) => #f)
      (check (http-json-extract-valid-tenant (hash ("tenant_domain" "1001"))) => #f)
      (check (http-json-extract-valid-tenant (hash ("tenant_domain" 1.5))) => #f)
      (check (http-json-extract-valid-tenant (hash ("tenant_domain" #x100000000))) => #f)
      ;; Live `cloud-daemon-try-http-route!`: missing/bad tenant -> 403; smuggled route -> #f
      (let* ((toks (list->hash-table
                     '(("tok-a" . ((allowed-domains . (1001 8801))
                                   (max-clusters-per-tenant . 4)
                                   (max-requests-per-min . 0)
                                   (burst . 0)
                                   (max-inflight . 0))))))
             (pol  `((version . 1) (admin-token . "tok-adm") (default-max-clusters . 4)
                     (tokens . ,toks) (token-count . 1)))
             (gw   (%make-mock-gw pol #f)))
        (let ((r-miss (cloud-daemon-try-http-route! gw "POST /v1/8d/packstore/retract-lazy HTTP/1.1"
                                                    "{\"retract_session_id\":\"s1\"}"))
              (r-bad  (cloud-daemon-try-http-route! gw "POST /v1/8d/packstore/retract-lazy HTTP/1.1"
                                                    "{\"retract_session_id\":\"s1\",\"tenant_domain\":\"1001\"}"))
              (r-hi   (cloud-daemon-try-http-route! gw "POST /v1/8d/packstore/retract-lazy HTTP/1.1"
                                                    "{\"retract_session_id\":\"s1\",\"tenant_domain\":4294967297}"))
              (r-smug (cloud-daemon-try-http-route! gw "POST /v1/8d/packstore/retract-lazy-evil HTTP/1.1"
                                                    "{\"retract_session_id\":\"s1\",\"tenant_domain\":8801}")))
          (check (car r-miss) => "403 Forbidden")
          (check (car r-bad)  => "403 Forbidden")
          (check (car r-hi)   => "403 Forbidden")
          (check r-smug       => #f))
        ;; Live `tenant-auth-authorize-request!`: malformed `tenant_domain` MUST NOT fall back to allowed `1001`!
        (let ((a-mal  (tenant-auth-authorize-request! gw "POST /v1/chat/completions HTTP/1.1"
                                                      (hash ("tenant_domain" "9999")) "tok-a"))
              (a-trav (tenant-auth-authorize-request! gw "GET /v1/../admin/audit/tail HTTP/1.1"
                                                      (hash) "tok-adm"))
              (a-adm  (tenant-auth-authorize-request! gw "POST /admin/reload-policy HTTP/1.1"
                                                      (hash) "tok-a"))
              (a-ok   (tenant-auth-authorize-request! gw "POST /v1/chat/completions HTTP/1.1"
                                                      (hash ("tenant_domain" 8801)) "tok-a")))
          (check (cdr (assoc 'status a-mal))  => 403)
          (check (cdr (assoc 'status a-trav)) => 400)
          (check (cdr (assoc 'status a-adm))  => 403)
          (check (cdr (assoc 'ok a-ok))       => #t))
        ;; Live `tenant-auth-try-http-route!`: HTTP `policy_path` traversal -> 409; smuggled URL -> #f
        (let ((p-dot  (tenant-auth-try-http-route! gw "POST /admin/reload-policy HTTP/1.1"
                                                   "{\"policy_path\":\"/tmp/../etc/passwd\"}"))
              (p-bsl  (tenant-auth-try-http-route! gw "POST /v1/8d/admin/reload-policy HTTP/1.1"
                                                   "{\"policy_path\":\"foo\\\\bar.json\"}"))
              (p-smug (tenant-auth-try-http-route! gw "GET /foo?POST /admin/reload-policy HTTP/1.1" "{}")))
          (check (car p-dot) => "409 Conflict")
          (check (hash-get (cdr p-dot) "error") => "policy_path_traversal_rejected")
          (check (car p-bsl) => "409 Conflict")
          (check p-smug      => #f))
        ;; Live `ratelimit-audit-try-http-route!`: smuggled suffix/prefix -> #f
        (check (ratelimit-audit-try-http-route! gw "GET /admin/audit/tail-evil HTTP/1.1") => #f)
        (check (ratelimit-audit-try-http-route! gw "POST /admin/audit/verify HTTP/1.1") => #f)
        (check (ratelimit-audit-try-http-route! gw "GET /x?GET /admin/audit/tail HTTP/1.1") => #f)))

    (test-case "REQ-JPROTO-55: Repo-wide 0 allocating (string=? (substring ...)), 60 JSONs & dual <800L gates"
      (let ((bad '()))
        (for-each
          (lambda (f)
            (when (%has-alloc-substr-eq? f)
              (set! bad (cons f bad))))
          (append (list "build.ss" "dev/check-actuator-boundary.ss")
                  (list-dir-files "csrc" ".ss")
                  (list-files-recursive "compiler" ".ss")
                  (list-files-recursive "kernel" ".ss")
                  (list-files-recursive "models" ".ss")
                  (list-files-recursive "profiles" ".ss")
                  (list-files-recursive "runtime" ".ss")
                  (list-files-recursive "server" ".ss")))
        (check bad => '()))
      (let-values (((m-js p-js i-js all) (sexp-scan-canonical-json-protos)))
        (let ((hyg (audit-repo-modularity-hygiene)))
          (check (length m-js) => 18)
          (check (length p-js) => 6)
          (check (>= (length i-js) 36) => #t)
          (check (>= (length all) 60) => #t)
          (check (hash-get hyg "on_disk_jsons") => (length all))
          (check (hash-get hyg "prof_imp_rt") => 0)
          (check (hash-get hyg "rt_srv") => 0)
          (check (hash-get hyg "exec_digits") => 0)
          (check (hash-get hyg "json_digits") => 0)
          (check (hash-get hyg "top_srv_ss") => 0)
          (check (hash-get hyg "top_bin") => 0)
          (check (hash-get hyg "exe_slots") => 1)
          (check (fx< (hash-get hyg "max_residency_loc") 800) => #t)
          (check (fx< (hash-get hyg "max_server_loc") 800) => #t)
          (displayln "ADR-0161-GATE | build_ss_loc=" (count-file-lines "build.ss")
                     " | canonical_jsons=" (length all)
                     " | alloc_substr_eq=0"
                     " | max_res=" (hash-get hyg "max_residency_loc")
                     " | max_srv=" (hash-get hyg "max_server_loc")))))))
