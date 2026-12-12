;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout E2E & Adversarial Security Gate for ADR-0164 (REQ-JPROTO-56..60):
;;;   1. REQ-JPROTO-56: Native Actor-Fanout `compile --cas` enabled by default across
;;;      `dev/just/build.just` (`build-fanout-ffi`) and `dev/just/serve.just`
;;;      (`build-serve-libs`, `build-serve`, `build-serve-debug`), plus live
;;;      `attach-json-proto-extra-inputs` hashing all embedded `.json` files.
;;;   2. REQ-JPROTO-57: Zero unanchored `http-str-find-sub` route matchers across
;;;      ALL `server/idwr-mesh/*.ss` (all 10 sibling dispatchers migrated to
;;;      `http-rl-match?`) + live anti-smuggling verification on sibling routers
;;;      and `standard-deprecation-headers`.
;;;   3. REQ-JPROTO-58: Authenticated fail-closed `http-resolve-tenant-domain`
;;;      eliminating cross-tenant `8801 -> 1001` omitted-field bypass and
;;;      zero remaining `(http-json-extract-int ... "tenant_domain" 1001)` sites
;;;      across `server/idwr-mesh/*.ss`.
;;;   4. REQ-JPROTO-59: Complete `F19` exact-integer validation on live
;;;      `POST /v1/emmu/sessions/resumable-wave/stream` and `/resume/stream`
;;;      (deterministic HTTP 400 on string/float/bool/negative/oversized params).
;;;   5. REQ-JPROTO-60: Full modularity, zero-alloc, zero-digit, and dual `<800L` gates.

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .o)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/emmu-streaming-silicon-serving
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/standard-serving-protocol
        :tao3k/kontinuum/server/idwr-mesh/paged-multiturn-bank
        :tao3k/kontinuum/server/idwr-mesh/packstore-restart-recovery
        :tao3k/kontinuum/server/idwr-mesh/packstore-observability-quota
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-escape
        :tao3k/kontinuum/server/idwr-mesh/mesh-predictive-stress
        :tao3k/kontinuum/server/idwr-mesh/mesh-wormhole-attractor
        :tao3k/kontinuum/server/idwr-mesh/cross-model-emmu-transfer
        :tao3k/kontinuum/server/idwr-mesh/spectral-cluster-router
        :tao3k/kontinuum/server/idwr-mesh/universal-spectral-basis
        :tao3k/kontinuum/server/idwr-mesh/packstore-daemon-lifecycle
        "./manifest-contract-test-kit.ss")

(export cas-default-build-unanchored-route-purge-and-tenant-stream-hardening-test)

(def (%has-unanchored-idwr-route? path)
  (sexp-file-has-form?
    path
    (lambda (x)
      (and (pair? x)
           (eq? (car x) 'http-str-find-sub)
           (pair? (cdr x))
           (pair? (cddr x))
           (string? (caddr x))
           (or (string-prefix? "GET /" (caddr x))
               (string-prefix? "POST /" (caddr x))
               (string-prefix? "PUT /" (caddr x))
               (string-prefix? "DELETE /" (caddr x))
               (string-prefix? "/v1/8d/" (caddr x)))))))

(def (%has-implicit-1001-tenant-extract? path)
  (sexp-file-has-form?
    path
    (lambda (x)
      (and (pair? x)
           (eq? (car x) 'http-json-extract-int)
           (pair? (cdr x))
           (pair? (cddr x))
           (equal? (caddr x) "tenant_domain")
           (pair? (cdddr x))
           (equal? (cadddr x) 1001)))))

(def (%has-alloc-substr-eq? path)
  (sexp-file-has-form?
    path
    (lambda (x)
      (and (pair? x)
           (eq? (car x) 'string=?)
           (pair? (cdr x))
           (pair? (cadr x))
           (eq? (caadr x) 'substring)))))

(def (%make-mock-gw)
  (let ((lc (make-gateway-lifecycle-state "/tmp/kont-p97-mock.kpack" -1)))
    (.o lifecycle: lc
        gpu-mutex: (make-mutex 'mock-gpu))))

(def cas-default-build-unanchored-route-purge-and-tenant-stream-hardening-test
  (test-suite "ADR-0164 CAS default build, unanchored route purge, tenant isolation & stream F19"

    (test-case "REQ-JPROTO-56: Default Actor-Fanout compile --cas in Justfile & content-addressed json-proto extra-inputs"
      (check (fx<= (count-file-lines "build.ss") 60) => #t)
      (check (sexp-file-has-symbol? "build.ss" 'attach-json-proto-extra-inputs) => #t)
      (check (sexp-file-has-symbol? "profiles/inference/json-proto-codec.ss" 'attach-json-proto-extra-inputs) => #t)
      (let ((bs (read-file-text "build.ss"))
            (bj (read-file-text "dev/just/build.just"))
            (sj (read-file-text "dev/just/serve.just")))
        ;; CAS is enabled by default in `build.ss` (`cas: #t`) and native `gerbil build` / `gerbil test`;
        ;; Justfile recipes must NOT pass redundant `--cas` flags or wipe compiled libs with `rm -rf`.
        (check (not (not (string-contains bs "cas: #t"))) => #t)
        (check (not (not (string-contains bj "gerbil build"))) => #t)
        (check (not (not (string-contains bj "build.ss --ffi compile"))) => #t)
        (check (not (not (string-contains sj "build.ss --server-libs compile"))) => #t)
        (check (not (not (string-contains sj "build.ss --server compile"))) => #t)
        (check (not (not (string-contains sj "build.ss --server compile --debug"))) => #t)
        (check (string-contains sj "rm -rf") => #f))
      ;; Live `attach-json-proto-extra-inputs`: embeds canonical JSONs for json-proto modules, leaves others unchanged
      (let* ((raw  '((gxc: "runtime/residency/serving-manifest-proto" "-cc-options" "-D___SINGLE_HOST_LIMIT=512")
                     (gxc: "csrc/ffi-syntax" "-cc-options" "-D___SINGLE_HOST_LIMIT=512")
                     (exe: "kontinuum" bin: "kontinuum")))
             (out  (attach-json-proto-extra-inputs raw "."))
             (row0 (car out))
             (row1 (cadr out))
             (row2 (caddr out)))
        (check (car row0) => 'gxc:)
        (check (cadr row0) => "runtime/residency/serving-manifest-proto")
        (check (and (pair? (caddr row0)) (eq? (caaddr row0) extra-inputs:)) => #t)
        (check (fx> (length (cadr (caddr row0))) 0) => #t)
        (check (equal? row1 (cadr raw)) => #t)
        (check (equal? row2 (caddr raw)) => #t)))

    (test-case "REQ-JPROTO-57: Zero unanchored http-str-find-sub route matchers across all server/idwr-mesh/*.ss"
      (let ((bad '()))
        (for-each
          (lambda (f)
            (when (%has-unanchored-idwr-route? f)
              (set! bad (cons f bad))))
          (list-files-recursive "server/idwr-mesh" ".ss"))
        (check bad => '()))
      ;; Live anti-smuggling checks across migrated sibling dispatchers
      (let ((gw (%make-mock-gw)))
        (check (cross-model-transfer-try-http-route! gw "GET /x?POST /v1/mesh/emmu/cross-model-transfer HTTP/1.1" "{}" "s" 8801) => #f)
        (check (cross-model-transfer-try-http-route! gw "POST /v1/mesh/emmu/cross-model-transfer/evil HTTP/1.1" "{}" "s" 8801) => #f)
        (check (emmu-escape-try-http-route! "GET /x?POST /v1/8d/emmu/escape HTTP/1.1" "s" 8801 #f #f #f #f) => #f)
        (check (emmu-escape-try-http-route! "POST /v1/8d/emmu/firewall-drill-evil HTTP/1.1" "s" 8801 #f #f #f #f) => #f)
        (check (emmu-escape-try-http-route! "GET /v1/8d/emmu/bitplane-upgrade HTTP/1.1" "s" 8801 #f #f #f #f) => #f)
        (check (predictive-try-http-route! gw "GET /x?POST /v1/8d/emmu/predictive-prefetch HTTP/1.1" "m" "p") => #f)
        (check (wormhole-try-http-route! gw "GET /x?POST /v1/8d/emmu/wormhole-route HTTP/1.1" "m" "p" "s" 8801) => #f)
        (check (observability-try-http-route! gw "POST /v1/8d/diagnostics HTTP/1.1" (lambda () '())) => #f)
        (check (observability-try-http-route! gw "GET /x?GET /v1/8d/diagnostics HTTP/1.1" (lambda () '())) => #f)
        (check (packstore-restart-try-http-route! gw "GET /x?POST /v1/mesh/emmu/paged-bank/checkpoint HTTP/1.1" "{}") => #f)
        (check (packstore-restart-try-http-route! gw "POST /v1/mesh/emmu/paged-bank/rehydrate/evil HTTP/1.1" "{}") => #f)
        (check (paged-multiturn-try-http-route! gw "GET /v1/mesh/emmu/paged-bank/evil HTTP/1.1" "{}") => #f)
        (check (paged-multiturn-try-http-route! gw "GET /x?POST /v1/mesh/emmu/paged-bank/compact HTTP/1.1" "{}") => #f)
        (check (spectral-cluster-try-http-route! gw "GET /x?POST /v1/mesh/emmu/cluster-transfer HTTP/1.1" "{}" "s" 8801) => #f)
        (check (universal-basis-try-http-route! gw "POST /v1/8d/emmu/universal-transfer/x HTTP/1.1" "{}" "s" 8801) => #f)
        ;; Exact deprecation headers: smuggled query does NOT trigger Deprecation header
        (check (standard-deprecation-headers "GET /v1/models?x=/v1/8d/telemetry HTTP/1.1") => '())
        (check (pair? (standard-deprecation-headers "GET /v1/8d/telemetry HTTP/1.1")) => #t)))

    (test-case "REQ-JPROTO-58: Authenticated fail-closed http-resolve-tenant-domain & 0 implicit 1001 fallbacks"
      (let ((bad '()))
        (for-each
          (lambda (f)
            (when (%has-implicit-1001-tenant-extract? f)
              (set! bad (cons f bad))))
          (list-files-recursive "server/idwr-mesh" ".ss"))
        (check bad => '()))
      ;; Scoped tenant 8801 omitting tenant_domain inherits 8801 (NEVER falls back to 1001!)
      (let ((auth-8801 '((ok . #t) (is-admin . #f) (tenant-domain . 8801))))
        (check (http-resolve-tenant-domain (make-hash-table) auth-8801) => 8801)
        (check (http-resolve-tenant-domain "{}" auth-8801) => 8801)
        (check (http-resolve-tenant-domain "{\"tenant_domain\":8801}" auth-8801) => 8801)
        ;; Explicit malformed tenant_domain fails closed (#f) regardless of auth!
        (for-each
          (lambda (body)
            (check (http-resolve-tenant-domain body auth-8801) => #f)
            (check (http-resolve-tenant-domain body #f) => #f))
          '("{\"tenant_domain\":\"evil\"}"
            "{\"tenant_domain\":0}"
            "{\"tenant_domain\":-1}"
            "{\"tenant_domain\":1.5}"
            "{\"tenant_domain\":true}"
            "{\"tenant_domain\":null}"
            "{\"tenant_domain\":4294967296}")))
      ;; Unauthenticated omitted falls back cleanly to 1001
      (check (http-resolve-tenant-domain "{}" #f) => 1001)
      ;; Live `paged-multiturn-try-http-route!` rejects malformed tenant_domain with 403 Forbidden
      (let* ((gw  (%make-mock-gw))
             (res (paged-multiturn-try-http-route!
                    gw "POST /v1/mesh/emmu/paged-bank/compact HTTP/1.1"
                    "{\"session_id\":\"s1\",\"tenant_domain\":\"evil\"}")))
        (check (car res) => "403 Forbidden")
        (check (hash-get (parse-json-object (cdr res)) "error") => "invalid_tenant_domain")))

    (test-case "REQ-JPROTO-59 (F19 completion): Fail-closed exact-int validation on /stream & /resume/stream"
      (reset-emmu-streaming-silicon-serving!)
      ;; Malformed / out-of-range fields on `/stream` -> deterministic 400 (zero uncaught exceptions)
      (for-each
        (lambda (body)
          (let-values (((code _ct resp)
                        (dispatch-emmu-streaming-silicon-route
                          "POST" "/v1/emmu/sessions/resumable-wave/stream" body)))
            (check code => 400)
            (check (hash-get (parse-json-object resp) "error") => "invalid-streaming-parameter")))
        '("{\"tenant_domain\":1,\"total_tokens\":\"evil\"}"
          "{\"tenant_domain\":1,\"total_tokens\":0}"
          "{\"tenant_domain\":1,\"total_tokens\":-8}"
          "{\"tenant_domain\":1,\"chunk_tokens\":1.5}"
          "{\"tenant_domain\":1,\"override_avail_mib\":-1}"
          "{\"tenant_domain\":1,\"override_pressure_level\":17}"
          "{\"tenant_domain\":1,\"n_layers\":true}"
          "{\"tenant_domain\":1,\"ttl_ms\":0}"
          "{\"tenant_domain\":1,\"now_ms\":\"now\"}"))
      ;; Malformed / out-of-range fields on `/resume/stream` -> deterministic 400
      (for-each
        (lambda (body)
          (let-values (((code _ct resp)
                        (dispatch-emmu-streaming-silicon-route
                          "POST" "/v1/emmu/sessions/resumable-wave/resume/stream" body)))
            (check code => 400)
            (check (hash-get (parse-json-object resp) "error") => "invalid-streaming-parameter")))
        '("{\"tenant_domain\":1,\"checkpoint_id\":\"ck1\",\"resume_cursor\":0,\"chunk_tokens\":\"bad\"}"
          "{\"tenant_domain\":1,\"checkpoint_id\":\"ck1\",\"resume_cursor\":0,\"chunk_tokens\":0}"
          "{\"tenant_domain\":1,\"checkpoint_id\":\"ck1\",\"resume_cursor\":0,\"override_pressure_level\":99}"
          "{\"tenant_domain\":1,\"checkpoint_id\":\"ck1\",\"resume_cursor\":0,\"override_avail_mib\":-5}"
          "{\"tenant_domain\":1,\"checkpoint_id\":\"ck1\",\"resume_cursor\":0,\"now_ms\":1.25}"))
      ;; Valid minimal `/stream` request still succeeds (200 OK)
      (let-values (((code _ct _resp)
                    (dispatch-emmu-streaming-silicon-route
                      "POST" "/v1/emmu/sessions/resumable-wave/stream"
                      "{\"tenant_domain\":1,\"total_tokens\":16,\"chunk_tokens\":16,\"override_uma\":true,\"override_avail_mib\":16384,\"override_pressure_level\":0}")))
        (check code => 200)))

    (test-case "REQ-JPROTO-60: Zero-alloc scanners, 60 canonical JSONs, zero digits & dual <800L gates"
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
      (let ((hyg (audit-repo-modularity-hygiene)))
        (check (>= (hash-get hyg "on_disk_jsons") 60) => #t)
        (check (hash-get hyg "prof_imp_rt") => 0)
        (check (hash-get hyg "rt_srv") => 0)
        (check (hash-get hyg "exec_digits") => 0)
        (check (hash-get hyg "json_digits") => 0)
        (check (hash-get hyg "top_srv_ss") => 0)
        (check (hash-get hyg "top_bin") => 0)
        (check (hash-get hyg "exe_slots") => 1)
        (check (fx< (hash-get hyg "max_residency_loc") 800) => #t)
        (check (fx< (hash-get hyg "max_server_loc") 800) => #t)
        (displayln "ADR-0164-GATE | build_ss_loc=" (count-file-lines "build.ss")
                   " | unanchored_idwr=0 | implicit_1001=0 | alloc_substr_eq=0"
                   " | max_res=" (hash-get hyg "max_residency_loc")
                   " | max_srv=" (hash-get hyg "max_server_loc"))))))
