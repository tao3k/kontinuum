;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Loopback TCP & Policy E2E Verification for ADR-0137 (`REQ-JPROTO-1..5`):
;;;   - REQ-JPROTO-1: Plane-2 `json-proto-codec` schema validation (unknown slot,
;;;     wrong type, empty `ProtoNonEmptyString`, invalid `ProtoEnum`, non-object
;;;     root, invalid JSON, nested `ProtoList (ProtoRecord ...)`, absent-slot POO
;;;     inheritance, recursive `proto->json-hash`) & `dev/build-smp-serve.ss`
;;;     `json-proto` dirty-closure scanner.
;;;   - REQ-JPROTO-2: L1 JSON-proto 3-island & CLI manifests (`7 + 28 + 25 = 60`,
;;;     4/4 intra-island order constraints, zero duplicates, zero collisions,
;;;     cross-parity against upstream `server/idwr-mesh/protocols/*.json`, and
;;;     fail-closed `validate-island-manifest-extension`).
;;;   - REQ-JPROTO-3: Single-source-of-truth parity across all 6 Plane-2 policy
;;;     modules (zero hardcoded duplicate route tables).
;;;   - REQ-JPROTO-4: Live loopback TCP E2E routing for `GET /v1/serving/protos`,
;;;     all 5 `ADR-0134` Island-2 routes, `REQ-IDWR-93..94` Island-3 routes
;;;     (incl. `?query` forwarding on `POST /sleep?level=2` & `GET /admin/audit/tail?limit=5`,
;;;     single-segment `prefix-item` rejection on `/v1/responses/` & `/v1/responses/a/b`,
;;;     SSE sanitization on `POST /v1/responses`), live Audit `F22` `optional-u32`
;;;     seal, Audit `F23` exact `/admin/*` anti-smuggling, and CLI flag parity.
;;;   - REQ-JPROTO-5: Permanent zero-digit `.ss` AND manifest `.json` hygiene gate.

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .ref .slot?)
        :tao3k/kontinuum/runtime/residency/json-proto-codec
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/runtime/residency/microkernel-serving-governor
        :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
        :tao3k/kontinuum/runtime/residency/head-bank-budget-policy
        :tao3k/kontinuum/runtime/residency/tail-effect-wave-policy
        :tao3k/kontinuum/runtime/residency/explicit-frame-wave-policy
        :tao3k/kontinuum/runtime/residency/split-limb-seal-and-route-policy
        :tao3k/kontinuum/runtime/residency/multi-island-route-and-fingerprint-policy
        :tao3k/kontinuum/server/delta-strata/dag-sealing
        :tao3k/kontinuum/server/delta-strata/cartridge-plane
        :tao3k/kontinuum/server/delta-strata/lookahead-plane
        :tao3k/kontinuum/server/delta-strata/trap-syscall
        :tao3k/kontinuum/server/delta-strata/epistemic-microkernel
        :tao3k/kontinuum/server/delta-strata/async-microkernel-wave
        :tao3k/kontinuum/server/delta-strata/microkernel-serving
        :tao3k/kontinuum/server/delta-strata/unified-http-listener
        :tao3k/kontinuum/server/http-plane/kontinuum)

(export json-proto-serving-manifest-convergence-test)

(def (%read-all-text port)
  (let ((buf (make-u8vector 4096))
        (out (open-output-u8vector)))
    (let lp ()
      (let ((n (read-subu8vector buf 0 4096 port)))
        (when (fx> n 0)
          (write-subu8vector buf 0 n out)
          (lp))))
    (bytes->string (get-output-u8vector out))))

(def (%find-sub (hay : :string) (needle : :string) (start : :fixnum := 0))
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (let lp ((i start))
      (cond
       ((fx> (fx+ i nn) hn) #f)
       ((string=? (substring hay i (fx+ i nn)) needle) i)
       (else (lp (fx+ i 1)))))))

(def (%tcp-roundtrip port method target (body ""))
  (let* ((bbytes (string->bytes body))
         (req    (string-append
                   method " " target " HTTP/1.1\r\n"
                   "Host: 127.0.0.1:" (number->string port) "\r\n"
                   "Content-Type: application/json\r\n"
                   "Content-Length: " (number->string (u8vector-length bbytes)) "\r\n"
                   "Connection: close\r\n\r\n"))
         (rbytes (string->bytes req))
         (p      (open-tcp-client (list server-address: "127.0.0.1" port-number: port))))
    (try
      (write-subu8vector rbytes 0 (u8vector-length rbytes) p)
      (when (fx> (u8vector-length bbytes) 0)
        (write-subu8vector bbytes 0 (u8vector-length bbytes) p))
      (force-output p)
      (let* ((raw  (%read-all-text p))
             (sep  (or (%find-sub raw "\r\n\r\n" 0) (string-length raw)))
             (hdrs (substring raw 0 sep))
             (resp (if (fx< (fx+ sep 4) (string-length raw))
                     (substring raw (fx+ sep 4) (string-length raw))
                     ""))
             (sp1  (%find-sub hdrs " " 0))
             (sp2  (and sp1 (%find-sub hdrs " " (fx+ sp1 1))))
             (code (if (and sp1 sp2)
                     (or (string->number (substring hdrs (fx+ sp1 1) sp2)) 0)
                     0)))
        (values code hdrs resp))
      (finally (close-port p)))))

(def (%make-test-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 8))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "policy-adr0137" "gemma-base"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "policy-adr0137" "gemma-base" "qwen-target" cbank coord tbl)))
        env))))

(def (%run-shell-trimmed cmd)
  (let* ((env-cmd (string-append "export PATH=\"/opt/homebrew/bin:/usr/local/bin:$PATH\"; " cmd))
         (p   (open-process (list path: "/bin/sh"
                                  arguments: (list "-c" env-cmd)
                                  stdin-redirection: #f
                                  stdout-redirection: #t
                                  stderr-redirection: #f)))
         (raw (read-line p #f)))
    (process-status p)
    (close-port p)
    (if (string? raw)
      (let* ((s raw)
             (n (string-length s)))
        (let lp ((i 0))
          (if (and (fx< i n) (char-whitespace? (string-ref s i)))
            (lp (fx+ i 1))
            (let rp ((j n))
              (if (and (fx> j i) (char-whitespace? (string-ref s (fx- j 1))))
                (rp (fx- j 1))
                (substring s i j))))))
      "")))

(def (%split-method-path (spec : :string))
  (let ((sp (%find-sub spec " " 0)))
    (values (substring spec 0 sp)
            (substring spec (fx+ sp 1) (string-length spec)))))

(def (%materialize-template-path (p : :string))
  (let ((pos (%find-sub p "{id}" 0)))
    (if pos
      (string-append (substring p 0 pos) "sample-item-id"
                     (substring p (fx+ pos 4) (string-length p)))
      p)))

(def json-proto-serving-manifest-convergence-test
  (test-suite "ADR-0137 Plane-2 json-proto Serving Plane Migration & Audit F22"

    (test-case "REQ-JPROTO-1: Codec validation, absent-slot POO inheritance & recursive projection"
      ;; Fail-closed error paths
      (check-exception (json-proto-text ServingIslandContract "{not-json") true)
      (check-exception (json-proto-text ServingIslandContract "[1,2,3]") true)
      (check-exception (json-proto-text ServingIslandContract "{\"unknown-slot\":1}") true)
      (check-exception (json-proto-text ServingIslandContract "{\"island-id\":\"\"}") true)
      (check-exception (json-proto-text ServingIslandContract "{\"island-name\":\"bogus\"}") true)
      (check-exception (json-proto-text ServingIslandContract "{\"strict-allowlist\":\"yes\"}") true)
      (check-exception
        (json-proto-text ServingIslandContract
          "{\"routes\":[{\"path\":\"/ok\",\"methods\":[\"TRACE\"]}]}")
        true)
      (check-exception
        (json-proto-text ServingIslandContract
          "{\"routes\":[{\"path\":\"/ok\",\"tenant-seal\":\"magic\"}]}")
        true)
      (check-exception
        (json-proto-text ServingIslandContract
          "{\"routes\":[{\"path\":\"/ok\",\"match\":\"regex\"}]}")
        true)
      ;; Absent keys define NO slot, so parent POO slots inherit intact
      (let* ((partial (json-proto-text ServingIslandContract
                        "{\"island-id\":\"custom-emmu\",\"extends\":\"island-emmu-core\"}"))
             (child   (proto-compose partial IslandEmmuCoreProfile.)))
        (check (.slot? partial 'island-name) => #f)
        (check (.slot? partial 'routes) => #f)
        (check (.ref child 'island-id) => "custom-emmu")
        (check (.ref child 'island-name) => "emmu")
        (check (length (.ref child 'routes)) => 23)
        ;; Recursive proto->json-hash preserves nested record arrays
        (let ((h (proto->json-hash ServingIslandContract child)))
          (check (hash-get h "island-id") => "custom-emmu")
          (check (hash-get h "island-name") => "emmu")
          (check (length (hash-get h "routes")) => 23)
          (check (string? (hash-get (car (hash-get h "routes")) "path")) => #t)))
      ;; Verify build-smp-serve.ss tracks `(json-proto ...)` in incremental dirty scanner
      (let ((bld (call-with-input-file "dev/build-smp-serve.ss" (lambda (p) (read-line p #f)))))
        (check (and (%find-sub bld "scan-json-proto!" 0) #t) => #t)
        (check (and (%find-sub bld "(eq? (car expr) 'json-proto)" 0) #t) => #t)))

    (test-case "REQ-JPROTO-2 & 3: Exact 64-entry manifest, 4/4 order constraints & upstream protocol parity"
      ;; Real POO inheritance across core -> extended profiles
      (check (.ref IslandEmmuProfile. 'extends) => "island-emmu-core")
      (check (length (.ref IslandEmmuCoreProfile. 'routes)) => 23)
      (check (length (.ref IslandEmmuProfile. 'extra-routes)) => 9)
      (check (length (island-effective-routes IslandEmmuProfile.)) => 32)
      (check (.ref IslandMeshProfile. 'extends) => "island-mesh-core")
      (check (length (.ref IslandMeshCoreProfile. 'routes)) => 8)
      (check (length (.ref IslandMeshProfile. 'extra-routes)) => 17)
      (check (length (island-effective-routes IslandMeshProfile.)) => 25)
      (check (length (island-effective-sub-routes IslandMeshProfile.)) => 25)
      ;; Single-source-of-truth cross-policy parity
      (let ((rep (verify-converged-manifest-invariants)))
        (check (hash-get rep "ok") => #t)
        (check (hash-get rep "disjoint") => #t)
        (check (hash-get rep "duplicate_count") => 0)
        (check (hash-get rep "async_before_micro") => #t)
        (check (hash-get rep "healthz_before_health") => #t)
        (check (hash-get rep "responses_item_before_root") => #t)
        (check (hash-get rep "protocols_item_before_root") => #t)
        (check (hash-get rep "all_order_constraints_ok") => #t)
        (check (hash-get rep "island_one") => 7)
        (check (hash-get rep "island_two") => 32)
        (check (hash-get rep "island_three") => 25)
        (check (hash-get rep "total_manifest") => 64)
        (check (hash-get rep "island_two_tenant_post") => 20)
        (check (hash-get rep "island_two_reaper_post") => 2)
        (check (hash-get rep "island_two_get") => 11)
        (check (hash-get rep "island_two_sse") => 5)
        (check (hash-get rep "island_three_emmu_post") => 17)
        (check (hash-get rep "island_three_prefix_post") => 20)
        (check (hash-get rep "island_three_prefix_get") => 5)
        (check (hash-get rep "island_three_standard_post") => 8)
        (check (hash-get rep "island_three_standard_get") => 9)
        (check (hash-get rep "island_three_standard_delete") => 1)
        (check (hash-get rep "island_three_optional_u32_post") => 2)
        (check (hash-get rep "island_three_live_total") => 49))
      (check +total-manifest-count+ => 64)
      (check +frame-total-manifest-count+ => 64)
      (check +seal-total-manifest-count+ => 64)
      (check +conv-total-manifest-count+ => 64)
      (check (length (island-two-observability-quota-routes)) => 5)
      (check (length (proto-island-two-routes-by-adr "ADR-0136")) => 4)
      (check (proto-island-three-route-deprecated? "/v1/8d/telemetry") => #t)
      (check (proto-island-three-route-successor "/v1/8d/telemetry") => "/get_server_info")
      (check (proto-island-three-route-successor "/v1/8d/admin/reload-policy") => "/admin/reload-policy")
      (check (proto-island-three-route-deprecated? "/v1/responses") => #f)
      ;; Cross-parity against EVERY route in upstream `server/idwr-mesh/protocols/*.json`!
      (let ((opts (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))
            (checked 0))
        (for-each
          (lambda (fp)
            (let* ((txt (call-with-input-file fp (lambda (p) (read-line p #f))))
                   (obj (string->json txt opts))
                   (rts (or (hash-get obj "routes") '())))
              (for-each
                (lambda (rt)
                  (let-values (((m p) (%split-method-path rt)))
                    (let ((mp (%materialize-template-path p)))
                      (check (strict-island-three-route-allowed? m mp) => #t)
                      (check (and (proto-island-three-route-lookup m mp) #t) => #t)
                      (set! checked (fx+ checked 1)))))
                rts)))
          '("server/idwr-mesh/protocols/openai-responses.json"
            "server/idwr-mesh/protocols/vllm-control.json"
            "server/idwr-mesh/protocols/sglang-router.json"
            "server/idwr-mesh/protocols/kubernetes-gie-epp.json"
            "server/idwr-mesh/protocols/kontinuum-emmu-extension.json"))
        (check (>= checked 18) => #t))
      ;; Fail-closed runtime extension validator
      (let-values (((ok1 _c1 r1)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "custom-cloud-mesh")
                            ("extends" "island-mesh-standard")
                            ("extra-routes"
                             (list (hash ("path" "/v1/cloud/custom-health")
                                         ("match" "exact")
                                         ("methods" '("GET"))
                                         ("adr" "ADR-0137")))))))
                   ((ok2 _c2 r2)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "bad-collision")
                            ("extra-routes"
                             (list (hash ("path" "/v1/emmu/unified-wave/hijack")
                                         ("match" "exact")
                                         ("methods" '("GET"))
                                         ("adr" "ADR-0137")))))))
                   ((ok2b _c2b r2b)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "bad-micro-collision")
                            ("extra-routes"
                             (list (hash ("path" "/v1/microkernel/hijack")
                                         ("match" "exact")
                                         ("methods" '("GET"))
                                         ("adr" "ADR-0137")))))))
                   ((ok3 _c3 r3)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "bad-dup")
                            ("extra-routes"
                             (list (hash ("path" "/v1/responses")
                                         ("match" "exact")
                                         ("methods" '("POST"))
                                         ("adr" "ADR-0137")))))))
                   ((ok4 _c4 r4)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "bad-order")
                            ("extra-order-constraints"
                             (list (hash ("before" "/health") ("after" "/healthz")))))))
                   ((ok5 _c5 r5)
                    (validate-island-manifest-extension
                      IslandMeshProfile.
                      (hash ("island-id" "bad-schema") ("bogus_key" 123)))))
        (check ok1 => #t)
        (check (hash-get r1 "island_route_count") => 26)
        (check ok2 => #f)
        (check (hash-get r2 "error") => "cross-island-prefix-collision")
        (check ok2b => #f)
        (check (hash-get r2b "error") => "cross-island-prefix-collision")
        (check ok3 => #f)
        (check (hash-get r3 "error") => "duplicate-route-prefix")
        (check ok4 => #f)
        (check (hash-get r4 "error") => "order-constraint-violated")
        (check ok5 => #f)
        (check (hash-get r5 "error") => "json-proto-schema-error")))

    (test-case "REQ-JPROTO-4: Live TCP E2E across /v1/serving/protos, ADR-0134, REQ-IDWR-93..94 & Audit F22/F23"
      (let* ((env       (%make-test-env))
             (wt        (new-async-microkernel-wave-table env))
             (emmu-log  (box '()))
             (idwr-log  (box '()))
             (emmu-disp (lambda (m p b)
                          (set-box! emmu-log (cons (list m p) (unbox emmu-log)))
                          (values 200 "application/json"
                                  (tl-to-json (hash ("ok" #t) ("island" "emmu") ("path" p))))))
             (idwr-disp (lambda (m p b)
                          (set-box! idwr-log (cons (list m p) (unbox idwr-log)))
                          (if (and (string=? m "POST")
                                   (string=? p "/v1/responses?stream=1"))
                            (values 200 "text/event-stream"
                                    "data: {\"delta\":+nan.0,\"lit\":\"+nan.0\"}\n\n")
                            (values 200 "application/json"
                                    (tl-to-json (hash ("ok" #t) ("island" "idwr")
                                                      ("method" m) ("path" p)))))))
             (gw        (new-unified-serving-gateway wt
                          emmu-dispatcher: emmu-disp
                          idwr-dispatcher: idwr-disp))
             (lst       (start-unified-serving-http-listener! gw port: 0))
             (port      (unified-serving-http-listener-port lst)))
        (try
          ;; 1. Live GET /v1/serving/protos returns proto->json-hash discovery
          (let-values (((c _h b) (%tcp-roundtrip port "GET" "/v1/serving/protos")))
            (check c => 200)
            (let ((j (tl-parse-json b)))
              (check (hash-get j "ok") => #t)
              (check (hash-get j "total_manifest_entries") => 64)
              (check (length (hash-get j "islands")) => 3)
              (check (hash-get (hash-get j "island_three_surface") "total_live_routes") => 49)))

          ;; 2. All 5 ADR-0134 + 4 ADR-0136 Island-2 routes (5 GET probes/audit + 4 F12 tenant-sealed POSTs)
          (for-each
            (lambda (p)
              (let-values (((c _h _b) (%tcp-roundtrip port "GET" p))
                           ((cw _hw _bw) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":42}")))
                (check c => 200)
                (check cw => 404)))
            '("/v1/emmu/healthz" "/v1/emmu/readyz" "/v1/emmu/metrics"
              "/v1/emmu/audit/verify" "/v1/emmu/policy/telemetry"))
          (for-each
            (lambda (p)
              (let-values (((c-ok _h1 _b1) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":42}"))
                           ((c-z _h2 _b2)  (%tcp-roundtrip port "POST" p "{\"tenant_domain\":0}"))
                           ((c-m _h3 _b3)  (%tcp-roundtrip port "POST" p "{}"))
                           ((c-g _h4 _b4)  (%tcp-roundtrip port "GET" p)))
                (check c-ok => 200)
                (check c-z => 403)
                (check c-m => 403)
                (check c-g => 404)))
            '("/v1/emmu/sessions/quota/admit" "/v1/emmu/sessions/signal/trigger"
              "/v1/emmu/audit/append" "/v1/emmu/policy/reload"))

          ;; 3. Audit F22 live closure on POST /v1/responses & POST /v1/routing/cache-affinity
          (for-each
            (lambda (p)
              (let-values (((c-omit _h1 _b1) (%tcp-roundtrip port "POST" p "{\"model\":\"qwen\"}"))
                           ((c-val  _h2 _b2) (%tcp-roundtrip port "POST" p "{\"model\":\"qwen\",\"tenant_domain\":42}"))
                           ((c-zero _h3 b3)  (%tcp-roundtrip port "POST" p "{\"tenant_domain\":0}"))
                           ((c-neg  _h4 _b4) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":-5}"))
                           ((c-str  _h5 _b5) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":\"bad\"}"))
                           ((c-null _h6 _b6) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":null}"))
                           ((c-flt  _h7 _b7) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":1.5}"))
                           ((c-ovf  _h8 _b8) (%tcp-roundtrip port "POST" p "{\"tenant_domain\":4294967296}"))
                           ((c-badj _h9 _b9) (%tcp-roundtrip port "POST" p "{broken")))
                (check c-omit => 200)
                (check c-val => 200)
                (check c-zero => 403)
                (check (hash-get (tl-parse-json b3) "guard") => "adr-0137-f22-optional-u32-seal")
                (check c-neg => 403)
                (check c-str => 403)
                (check c-null => 403)
                (check c-flt => 403)
                (check c-ovf => 403)
                (check c-badj => 400)))
            '("/v1/responses" "/v1/routing/cache-affinity"))

          ;; 4. Query-string F22 guard + SSE sanitization on POST /v1/responses?stream=1
          (let-values (((c-qz _hz _bz) (%tcp-roundtrip port "POST" "/v1/responses?stream=1" "{\"tenant_domain\":0}"))
                       ((c-ss _hs bss) (%tcp-roundtrip port "POST" "/v1/responses?stream=1" "{\"input\":\"hi\"}")))
            (check c-qz => 403)
            (check c-ss => 200)
            (check (and (%find-sub bss "\"delta\":null" 0) #t) => #t)
            (check (and (%find-sub bss "\"lit\":\"+nan.0\"" 0) #t) => #t))

          ;; 5. Strict single-segment prefix-item routing on /v1/responses/{id} & /v1/protocols/{id}
          (let-values (((c1 _h1 _b1) (%tcp-roundtrip port "GET" "/v1/responses/resp_abc"))
                       ((c2 _h2 _b2) (%tcp-roundtrip port "DELETE" "/v1/responses/resp_abc"))
                       ((c3 _h3 _b3) (%tcp-roundtrip port "POST" "/v1/responses/resp_abc" "{}"))
                       ((c4 _h4 _b4) (%tcp-roundtrip port "GET" "/v1/responses/"))
                       ((c5 _h5 _b5) (%tcp-roundtrip port "GET" "/v1/responses/a/b"))
                       ((c6 _h6 _b6) (%tcp-roundtrip port "GET" "/v1/protocols"))
                       ((c7 _h7 _b7) (%tcp-roundtrip port "GET" "/v1/protocols/openai-responses-v1"))
                       ((c8 _h8 _b8) (%tcp-roundtrip port "GET" "/v1/protocols/"))
                       ((c9 _h9 _b9) (%tcp-roundtrip port "GET" "/v1/protocols/a/b"))
                       ((c10 _h10 _b10) (%tcp-roundtrip port "DELETE" "/v1/protocols/foo")))
            (check c1 => 200)
            (check c2 => 200)
            (check c3 => 404)
            (check c4 => 404)
            (check c5 => 404)
            (check c6 => 200)
            (check c7 => 200)
            (check c8 => 404)
            (check c9 => 404)
            (check c10 => 404))

          ;; 6. vLLM / SGLang control plane + ?query forwarding + wrong method/suffix 404
          (let-values (((cs _hs bs) (%tcp-roundtrip port "POST" "/sleep?level=2" "{}"))
                       ((cw _hw _bw) (%tcp-roundtrip port "POST" "/wake_up" "{}"))
                       ((ci _hi _bi) (%tcp-roundtrip port "GET" "/is_sleeping"))
                       ((cr _hr _br) (%tcp-roundtrip port "POST" "/reset_prefix_cache" "{}"))
                       ((cf _hf _bf) (%tcp-roundtrip port "POST" "/flush_cache" "{}"))
                       ((cm _hm _bm) (%tcp-roundtrip port "GET" "/get_model_info"))
                       ((cv _hv _bv) (%tcp-roundtrip port "GET" "/get_server_info"))
                       ((cb1 _hb1 _bb1) (%tcp-roundtrip port "GET" "/sleep"))
                       ((cb2 _hb2 _bb2) (%tcp-roundtrip port "POST" "/sleep-evil" "{}"))
                       ((cb3 _hb3 _bb3) (%tcp-roundtrip port "POST" "/is_sleeping" "{}")))
            (check cs => 200)
            (check (hash-get (tl-parse-json bs) "path") => "/sleep?level=2")
            (check cw => 200)
            (check ci => 200)
            (check cr => 200)
            (check cf => 200)
            (check cm => 200)
            (check cv => 200)
            (check cb1 => 404)
            (check cb2 => 404)
            (check cb3 => 404))

          ;; 7. Zero-8D /admin/* routes & Audit F23 substring anti-smuggling
          (let-values (((a1 _ha1 _ba1) (%tcp-roundtrip port "GET" "/admin/tenants"))
                       ((a2 _ha2 _ba2) (%tcp-roundtrip port "POST" "/admin/protocols/load" "{}"))
                       ((a3 _ha3 _ba3) (%tcp-roundtrip port "POST" "/admin/reload-policy" "{}"))
                       ((a4 _ha4 ba4)  (%tcp-roundtrip port "GET" "/admin/audit/tail?limit=5"))
                       ((a5 _ha5 _ba5) (%tcp-roundtrip port "GET" "/admin/audit/verify"))
                       ((ax1 _hx1 _bx1) (%tcp-roundtrip port "GET" "/admin/audit/tail-evil"))
                       ((ax2 _hx2 _bx2) (%tcp-roundtrip port "GET" "/admin/evil"))
                       ((ax3 _hx3 _bx3) (%tcp-roundtrip port "POST" "/admin/tenants" "{}")))
            (check a1 => 200)
            (check a2 => 200)
            (check a3 => 200)
            (check a4 => 200)
            (check (hash-get (tl-parse-json ba4) "path") => "/admin/audit/tail?limit=5")
            (check a5 => 200)
            (check ax1 => 404)
            (check ax2 => 404)
            (check ax3 => 404))

          (finally (stop-unified-serving-http-listener! lst)))))

    (test-case "REQ-JPROTO-5: CLI json-proto parity & permanent zero-digit .ss/.json hygiene gate"
      (check (length (proto-cli-mesh-canonical-flags)) => 13)
      (check (length (proto-cli-mesh-all-flags)) => 17)
      (check (length (proto-cli-serve-flag-env-alist)) => 9)
      (let ((usage (kontinuum-usage-string)))
        (check (mesh-usage-flags-complete? usage) => #t)
        (check (and (%find-sub usage "--protocol-spec-file PATH" 0) #t) => #t)
        (check (and (%find-sub usage "--node-id ID" 0) #t) => #t))
      (let* ((exec-digits (string->number
                            (%run-shell-trimmed
                              "{ fd -e ss . compiler kernel models profiles reasoning runtime scenarios server; fd -e ss -d 1 . csrc; } | { grep -E '[0-9]' || true; } | wc -l")))
             (json-digits (string->number
                            (%run-shell-trimmed
                              "fd -e json . runtime/residency/manifests | { grep -E '[0-9]' || true; } | wc -l")))
             (top-srv-ss  (string->number
                            (%run-shell-trimmed "{ fd -e ss -d 1 . server || true; } | wc -l")))
             (top-bin     (string->number
                            (%run-shell-trimmed "test -d bin && echo 1 || echo 0")))
             (exe-slots   (string->number
                            (%run-shell-trimmed "{ rg -n '\\(exe:' server/*/build.ss || true; } | wc -l")))
             (rt-srv      (string->number
                            (%run-shell-trimmed "{ rg -n 'tao3k/kontinuum/server' runtime/ || true; } | wc -l")))
             (max-loc     (string->number
                            (%run-shell-trimmed
                              "fd -e ss . server -X wc -l | awk '$2 != \"total\" {print $1}' | sort -rn | head -n 1"))))
        (displayln "ADR-0137-MODULARITY-GATE | exec_digits=" exec-digits
                   " | manifest_json_digits=" json-digits
                   " | top_srv_ss=" top-srv-ss " | top_bin=" top-bin
                   " | exe_slots=" exe-slots " | rt_srv=" rt-srv
                   " | max_server_loc=" max-loc)
        (check json-digits => 0)
        (check (structural-zero-digit-hygiene-ok?
                 exec-digits top-srv-ss top-bin exe-slots rt-srv max-loc 0)
               => #t)))))
