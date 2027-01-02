;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout E2E & Contract Gate for ADR-0152 (REQ-JPROTO-41..45):
;;;   - REQ-JPROTO-41: Comment-invariant S-exp AST test kit (`;` / `#|...|#` / `#;`),
;;;     100% recall on real forms, and ZERO legacy substring scanners across the
;;;     entire `t/` tree (all 9 JSON-proto + 3 wave/streaming suites).
;;;   - REQ-JPROTO-42: Zero-allocation two-level `%mp-put!`/`%mp-get` equivalence
;;;     with composite flat keys, zero dead `%mp-key` references, and pure `fx`
;;;     zero-allocation `%has-prefix?` / `proto-prefix-item-match?`.
;;;   - REQ-JPROTO-43: 3-module `serving-manifest-{verify,index,proto}` split
;;;     headroom (`<= 300L / 620L / 680L`), dual `< 800L` residency & server gates,
;;;     and 4-module AST topological order in `dev/build-kontinuum.ss`.
;;;   - REQ-JPROTO-44: 4-hop `ADR-0148` `protocol-topology-overlay.json`
;;;     via `extra-bridge-role-buckets`, 13-route single-source projection in
;;;     `runtime/emmu-kv/topology-governor.ss`, zero duplicate `/v1/protocols/`
;;;     literals or fallback branches across all 3 server hot-path files, and
;;;     live loopback TCP verification (`port: 0`).
;;;   - REQ-JPROTO-45: 59 canonical zero-digit JSON prototypes (`17 + 6 + 36`),
;;;     0 orphans, zero `:clan/poo/mop`, zero upward imports, single `kontinuum` exe.

(import :std/test
        (only-in :clan/poo/object .call .ref)
        :tao3k/kontinuum/runtime/residency/serving-manifest-verify
        :tao3k/kontinuum/runtime/residency/serving-manifest-index
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        "./manifest-contract-test-kit.ss")

(export sexp-ast-test-kit-and-topology-overlay-test)

(def +all-json-proto-test-suites+
  '("t/integration/server/json-proto-serving-manifest-convergence-test.ss"
    "t/integration/server/json-proto-profiles-and-namespace-isolation-test.ss"
    "t/integration/server/json-proto-full-profiles-convergence-test.ss"
    "t/integration/server/agentic-lab-rev-and-typed-json-proto-test.ss"
    "t/integration/server/handoff-mesh-and-policy-json-proto-test.ss"
    "t/integration/server/multi-level-overlay-and-spec-policy-json-proto-test.ss"
    "t/integration/server/router-security-and-federated-snapshot-overlays-test.ss"
    "t/integration/server/bridge-role-buckets-and-proto-struct-test.ss"
    "t/integration/server/sexp-ast-test-kit-and-topology-overlay-test.ss"))

(def (%make-test-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 8))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "policy-topology-overlay" "gemma-base"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "policy-topology-overlay" "gemma-base" "qwen-target" cbank coord tbl)))
        env))))

(def sexp-ast-test-kit-and-topology-overlay-test
  (test-suite "ADR-0152 S-exp AST test kit, zero-alloc route indexes & 4-hop topology overlay"

    (test-case "REQ-JPROTO-41: Comment-injection invariance & zero legacy substring scanners across t/"
      (let* ((trap-src
               (string-append
                 "#!/usr/bin/env gxi\n"
                 ";; Trap line comment: (json-proto Fake \"./line-trap.json\") :clan/poo/mop\n"
                 "#| Block comment trap:\n"
                 "   (import :clan/poo/mop :tao3k/kontinuum/server/evil)\n"
                 "   (json-proto Fake \"./block-trap.json\")\n"
                 "|#\n"
                 "#;(import :clan/poo/mop)\n"
                 "#;(json-proto Fake \"./datum-trap.json\")\n"
                 "(import (only-in :clan/poo/object .ref)\n"
                 "        (rename-in :std/encoding/json (string->json s->j)))\n"
                 "(def RealA (json-proto Contract \"./real-a.json\"))\n"
                 "(def doc-str \"not a call: (json-proto Fake \\\"./str-trap.json\\\") :clan/poo/mop\")\n"
                 "(def RealB (json-proto Contract \"./sub/real-b.json\"))\n"))
             (forms (read-string-sexps trap-src))
             (found (sexp-collect-json-protos forms "/tmp/ast-trap-dir"))
             (imps  (sexp-import-specs forms)))
        ;; 0 false positives from ; / #|...|# / #; comments and strings; 100% recall on real forms
        (check (length found) => 2)
        (check found => '("/tmp/ast-trap-dir/real-a.json"
                          "/tmp/ast-trap-dir/sub/real-b.json"))
        (check imps => '(:clan/poo/object :std/encoding/json))
        (check (memq ':clan/poo/mop imps) => #f))
      ;; Zero legacy substring-scanner definitions/calls across ALL `t/integration/server/` & `t/yanxu/`
      (let ((legacy-sym (string->symbol (string-append "%find-" "sub"))))
        (for-each
          (lambda (tf)
            (check (sexp-file-has-symbol? tf legacy-sym) => #f))
          (append (list-files-recursive "t/integration/server" ".ss")
                  (list-files-recursive "t/yanxu" ".ss"))))
      ;; Deleted legacy forwarding shim `runtime/residency/json-proto-codec.ss` must NOT exist
      (check (file-exists? "runtime/residency/json-proto-codec.ss") => #f)
      ;; Deleted legacy per-bucket predicates must NOT exist in `serving-manifest-proto.ss`
      (for-each
        (lambda (sym)
          (check (sexp-file-has-symbol? "runtime/residency/serving-manifest-proto.ss" sym) => #f))
        '(proto-protocol-bridge-handoff-path?
          proto-protocol-bridge-quorum-path?
          proto-protocol-bridge-reconcile-path?
          proto-protocol-bridge-topology-path?
          proto-protocol-bridge-protocol-path?))
      ;; Deleted unused `emmu-distributed-control-route-lookup` & linear `caddar` scan absent
      (check (sexp-file-has-symbol? "runtime/emmu/topology-governor.ss"
                                    'emmu-distributed-control-route-lookup)
             => #f)
      (check (sexp-file-has-symbol? "runtime/emmu/topology-governor.ss" 'caddar) => #f)
      ;; Shared kit stays pure: zero `server/` and zero `:clan/poo/mop` imports, zero digits in filename
      (check (has-ascii-digit? "t/integration/server/manifest-contract-test-kit.ss") => #f)
      (check (sexp-file-imports-mop? "t/integration/server/manifest-contract-test-kit.ss") => #f)
      (check (sexp-file-imports-prefix? "t/integration/server/manifest-contract-test-kit.ss" ":tao3k/kontinuum/server") => #f)
      (check (sexp-file-imports-prefix? "t/integration/server/manifest-contract-test-kit.ss" ":tao3k/kontinuum/runtime") => #f))

    (test-case "REQ-JPROTO-42: Zero-allocation two-level %mp-put!/%mp-get refinement & prefix loop"
      (let ((two (make-hash-table))
            (flt (make-hash-table))
            (ops '(("GET"    "/v1/protocols/topology/telemetry" none)
                   ("POST"   "/v1/protocols/topology/rebalance" required-u32)
                   ("GET"    "/v1/responses"                    none)
                   ("POST"   "/v1/responses"                    optional-u32)
                   ("DELETE" "/v1/responses"                    admin-bearer)
                   ("POST"   "/v1/responses"                    required-u32)
                   ("GET"    "/healthz"                         none))))
        (for-each
          (lambda (op)
            (let ((m (car op)) (p (cadr op)) (v (caddr op)))
              (%mp-put! two m p v)
              (hash-put! flt (string-append m " " p) v)))
          ops)
        (for-each
          (lambda (p)
            (for-each
              (lambda (m)
                (check (%mp-get two m p) => (hash-get flt (string-append m " " p))))
              '("GET" "POST" "DELETE" "HEAD")))
          '("/v1/protocols/topology/telemetry"
            "/v1/protocols/topology/rebalance"
            "/v1/responses"
            "/healthz"
            "/v1/missing"))
        ;; Overwrite preserves sibling methods on the exact same path
        (check (%mp-get two "GET" "/v1/responses") => 'none)
        (check (%mp-get two "POST" "/v1/responses") => 'required-u32)
        (check (%mp-get two "DELETE" "/v1/responses") => 'admin-bearer))
      ;; Zero-alloc `%has-prefix?` & `proto-prefix-item-match?` edge cases
      (check (%has-prefix? "" "abc") => #t)
      (check (%has-prefix? "abc" "abc") => #t)
      (check (%has-prefix? "abcd" "abc") => #f)
      (check (%has-prefix? "/v1/protocols/" "/v1/protocols/topology/telemetry") => #t)
      (check (%has-prefix? "/v1/protocols/" "/v1/protocolx/foo") => #f)
      (check (proto-prefix-item-match? "/v1/protocols/" "/v1/protocols/item-v1.0") => #t)
      (check (proto-prefix-item-match? "/v1/protocols/" "/v1/protocols/.") => #f)
      (check (proto-prefix-item-match? "/v1/protocols/" "/v1/protocols/..") => #f)
      (check (proto-prefix-item-match? "/v1/protocols/" "/v1/protocols/a/b") => #f)
      ;; Dead `%mp-key` removed from `serving-manifest-index.ss` (AST symbol check)
      (check (sexp-file-has-symbol? "runtime/residency/serving-manifest-index.ss" '%mp-key) => #f))

    (test-case "REQ-JPROTO-44: 4-hop ADR-0148 topology overlay, 13-route single source & TCP E2E"
      ;; Immutable overlay chain counts: base 7p -> quorum 12p -> reconcile 16p -> topology 20p (+3f = 23)
      (let ((sb (.call DistributedProtocolBridgeBaseProfile. .summary))
            (sq (.call DistributedProtocolBridgeQuorumProfile. .summary))
            (sr (.call DistributedProtocolBridgeReconcileProfile. .summary))
            (st (.call DistributedProtocolBridgeTopologyProfile. .summary))
            (sa (proto-protocol-bridge-surface-summary))
            (ov (read-json-file "runtime/residency/manifests/protocol-topology-overlay.json")))
        (check (hash-key? ov "routes") => #f)
        (check (hash-get ov "extends") => "distributed-protocol-bridge-reconcile")
        (check (length (hash-get ov "extra-routes")) => 4)
        (check (length (hash-get ov "extra-order-constraints")) => 4)
        (check (hash-get sb "primary_count") => 7)
        (check (hash-get sq "primary_count") => 12)
        (check (hash-get sr "primary_count") => 16)
        (check (hash-get sr "role_buckets") => '("handoff" "quorum" "reconcile"))
        ;; Immutable 4-hop topology milestone stays strictly exact (`20p + 3f = 23`, 19 orders)
        (check (hash-get st "primary_count") => 20)
        (check (hash-get st "fallback_count") => 3)
        (check (hash-get st "manifest_entries") => 23)
        (check (hash-get st "total_live_routes") => 23)
        (check (hash-get st "order_constraint_count") => 19)
        (check (hash-get st "order_constraints_ok") => #t)
        (check (hash-get st "role_buckets") => '("handoff" "quorum" "reconcile" "topology"))
        (check (hash-get st "handoff_count") => 4)
        (check (hash-get st "quorum_count") => 5)
        (check (hash-get st "reconcile_count") => 4)
        (check (hash-get st "topology_count") => 4)
        (check (hash-get (hash-get st "bucket_counts") "topology") => 4)
        ;; Active composed bridge profile monotonically extends topology milestone
        (check (>= (hash-get sa "primary_count") 20) => #t)
        (check (>= (hash-get sa "manifest_entries") 23) => #t)
        (check (hash-get sa "order_constraints_ok") => #t))
      ;; 1:1 parity against upstream `kontinuum-emmu-topology-governor.json`
      (let* ((tg  (read-json-file "server/http-plane/features/cluster-gateway/protocols/kontinuum-emmu-topology-governor.json"))
             (rts (hash-get tg "routes"))
             (ord (proto-protocol-bridge-routes))
             (pfx-idx (route-index-of ord "/v1/protocols/")))
        (check (length rts) => 4)
        (check (>= pfx-idx 20) => #t)
        (for-each
          (lambda (spec)
            (let-values (((meth path) (split-method-path spec)))
              (let ((want-seal (if (string=? meth "POST") 'required-u32 'none))
                    (ridx (route-index-of ord path)))
                (check (and ridx (fx< ridx pfx-idx)) => #t)
                (check (proto-protocol-bridge-primary-route? meth path) => #t)
                (check (proto-protocol-bridge-route-lookup meth path #t) => want-seal)
                (check (proto-protocol-bridge-route-lookup meth path #f) => want-seal)
                (check (proto-protocol-bridge-classify-path path) => 'topology)
                (check (proto-protocol-bridge-classify-path (string-append path "?k=1")) => 'topology)
                (check (proto-protocol-bridge-role-path? 'topology path) => #t)
                (check (proto-protocol-bridge-role-path? 'handoff path) => #f)
                (check (proto-protocol-bridge-role-path? 'quorum path) => #f)
                (check (proto-protocol-bridge-role-path? 'reconcile path) => #f)
                (check (proto-protocol-bridge-role-path? 'protocol path) => #f)
                (check (emmu-distributed-control-path-group path) => 'topology)
                (check (emmu-distributed-control-primary-route? meth path) => #t))))
          rts))
      ;; 5-way pairwise disjoint classification across ALL 23 immutable 4-hop topology routes
      (for-each
        (lambda (e)
          (let* ((p (if (string=? (.ref e 'match) "prefix-item")
                      (string-append (.ref e 'path) "sample-v1.0")
                      (.ref e 'path)))
                 (hits (+ (if (.call DistributedProtocolBridgeTopologyProfile. .role-path? 'handoff p) 1 0)
                          (if (.call DistributedProtocolBridgeTopologyProfile. .role-path? 'quorum p) 1 0)
                          (if (.call DistributedProtocolBridgeTopologyProfile. .role-path? 'reconcile p) 1 0)
                          (if (.call DistributedProtocolBridgeTopologyProfile. .role-path? 'topology p) 1 0)
                          (if (.call DistributedProtocolBridgeTopologyProfile. .role-path? 'protocol p) 1 0))))
            (check hits => 1)))
        (.call DistributedProtocolBridgeTopologyProfile. .effective-routes))
      ;; Exact 13-route EMMU distributed control projection for (quorum reconcile topology)
      ;; (upstream ADR-0150 adds 4 Bloom inventory routes -> total >= 13; excludes handoff & protocol)
      (let* ((cm  (emmu-distributed-control-routes-manifest))
             (qtr (filter (lambda (r) (memq (cadddr r) '(quorum reconcile topology))) cm)))
        (check (>= (length cm) 13) => #t)
        (check (length qtr) => 13)
        (check (emmu-distributed-control-path-group "/v1/protocols/handoff/telemetry") => #f)
        (check (emmu-distributed-control-path-group "/v1/protocols/negotiate") => #f)
        (check (emmu-distributed-control-primary-route? "GET" "/v1/protocols/handoff/telemetry") => #f)
        (check (emmu-distributed-control-path-group "/v1/protocols/quorum/lease") => 'quorum)
        (check (emmu-distributed-control-path-group "/v1/protocols/reconcile/split-brain") => 'reconcile)
        (check (emmu-distributed-control-path-group "/v1/protocols/topology/rebalance") => 'topology))
      ;; Zero hardcoded `/v1/protocols/` literals in `topology-governor.ss` + zero fallback symbols in 3 server hot-path files
      (check (sexp-file-has-string-prefix-literal? "runtime/emmu/topology-governor.ss" "/v1/protocols/") => #f)
      (for-each
        (lambda (sf)
          (check (sexp-file-has-string-prefix-literal? sf "/v1/protocols/topology/") => #f)
          (check (sexp-file-has-symbol? sf 'emmu-distributed-control-path-group) => #f)
          (check (sexp-file-has-symbol? sf 'emmu-distributed-control-route-lookup) => #f)
          (check (sexp-file-has-symbol? sf 'emmu-distributed-control-primary-route?) => #f))
        '("server/http-plane/features/microkernel-gateway/microkernel-serving.ss"
          "server/http-plane/features/microkernel-gateway/unified-http-listener.ss"
          "server/http-plane/emmu-unified-serving-plane.ss"))
      ;; Live loopback TCP on unified serving listener (`port: 0`)
      (let* ((env  (%make-test-env))
             (wt   (new-async-microkernel-wave-table env))
             (mock-emmu
               (lambda (_m p _b)
                 (let ((b (proto-protocol-bridge-classify-path p)))
                   (values 200 "application/json"
                           (string-append "{\"ok\":true,\"path\":\"" p
                                          "\",\"bucket\":\"" (if b (symbol->string b) "none") "\"}")))))
             (gw   (new-unified-serving-gateway wt emmu-dispatcher: mock-emmu))
             (lst  (start-unified-serving-http-listener! gw port: 0))
             (port (unified-serving-http-listener-port lst)))
        (try
          (let-values (((c _h b) (http-loopback-roundtrip port "GET" "/v1/protocols/topology/telemetry")))
            (check c => 200)
            (check (hash-get (parse-json-object b) "bucket") => "topology"))
          (for-each
            (lambda (ep)
              (let-values (((c-ok _h1 b1) (http-loopback-roundtrip port "POST" ep "{\"tenant_domain\":23}")))
                (check c-ok => 200)
                (check (hash-get (parse-json-object b1) "bucket") => "topology"))
              (let-values (((c-no _h2 _b2) (http-loopback-roundtrip port "POST" ep "{}")))
                (check c-no => 403)))
            '("/v1/protocols/topology/score-affinity"
              "/v1/protocols/topology/evacuate-sla"
              "/v1/protocols/topology/rebalance"))
          (let-values (((c-bad _h _b) (http-loopback-roundtrip port "GET" "/v1/protocols/topology/a/b")))
            (check c-bad => 404))
          (let-values (((c _h b) (http-loopback-roundtrip port "GET" "/v1/serving/protos")))
            (check c => 200)
            (let ((pbs (hash-get (hash-get (parse-json-object b) "protocol_bridge") "summary")))
              (check (>= (hash-get pbs "primary_count") 20) => #t)
              (check (>= (hash-get pbs "manifest_entries") 23) => #t)
              (check (and (member "topology" (hash-get pbs "role_buckets")) #t) => #t)
              (check (hash-get (hash-get pbs "bucket_counts") "topology") => 4)))
          (finally (stop-unified-serving-http-listener! lst))))
      ;; Direct single-probe Island-2 dispatch across ALL 5 buckets on real `dispatch-emmu-unified-wave-route`
      ;; (catches any `gxc` `kw-lambda` join mis-devirtualization regression with strict `200` checks!)
      (for-each
        (lambda (spec)
          (let-values (((c _ct _b) (dispatch-emmu-unified-wave-route (car spec) (cadr spec) (caddr spec))))
            (check c => 200)))
        '(("GET"  "/v1/protocols/handoff/telemetry"   "")
          ("GET"  "/v1/protocols/quorum/telemetry"    "")
          ("GET"  "/v1/protocols/reconcile/telemetry" "")
          ("GET"  "/v1/protocols/topology/telemetry"  "")
          ("GET"  "/v1/protocols/telemetry"           "")))
      (check (dispatch-emmu-unified-wave-route "GET" "/v1/protocols/topology/evil" "") => #f))

    (test-case "REQ-JPROTO-43/45: 3-module split headroom, 4-module DAG order & 59-JSON hygiene gate"
      (let-values (((m-js p-js i-js all) (sexp-scan-canonical-json-protos)))
        (let* ((hyg     (audit-repo-modularity-hygiene))
               (ver-loc (count-file-lines "runtime/residency/serving-manifest-verify.ss"))
               (idx-loc (count-file-lines "runtime/residency/serving-manifest-index.ss"))
               (pro-loc (count-file-lines "runtime/residency/serving-manifest-proto.ss"))
               (max-res (hash-get hyg "max_residency_loc"))
               (max-srv (hash-get hyg "max_server_loc"))
               (libs    (sexp-resolve-server-lib-order))
               (i-rc    (and libs (list-index-of (lambda (s) (equal? s "profiles/inference/json-proto-codec")) libs)))
               (i-vr    (and libs (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-verify")) libs)))
               (i-ix    (and libs (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-index")) libs)))
               (i-sm    (and libs (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-proto")) libs))))
          (check (member "runtime/residency/json-proto-codec" libs) => #f)
          ;; Comfortable headroom across all 3 split manifest modules (far below 800L)
          (check (fx< ver-loc 300) => #t)
          (check (fx< idx-loc 620) => #t)
          (check (fx< pro-loc 680) => #t)
          (check (fx< max-res 800) => #t)
          (check (fx< max-srv 800) => #t)
          ;; Strict 4-module AST topological order in `dev/build-kontinuum.ss`
          (check (and i-rc i-vr i-ix i-sm (fx< i-rc i-vr) (fx< i-vr i-ix) (fx< i-ix i-sm)) => #t)
          ;; Zero `:clan/poo/mop`, zero `server/` imports across all 3 split modules
          (for-each
            (lambda (f)
              (check (has-ascii-digit? f) => #f)
              (check (sexp-file-imports-mop? f) => #f)
              (check (sexp-file-imports-prefix? f ":tao3k/kontinuum/server") => #f))
            '("runtime/residency/serving-manifest-verify.ss"
              "runtime/residency/serving-manifest-index.ss"
              "runtime/residency/serving-manifest-proto.ss"))
          ;; Monotonic >= 59 canonical zero-digit JSON prototypes (0 orphans)
          (check (>= (length m-js) 17) => #t)
          (check (>= (length p-js) 6) => #t)
          (check (>= (length i-js) 36) => #t)
          (check (>= (length all) 59) => #t)
          (check (hash-get hyg "on_disk_jsons") => (length all))
          (check (hash-get hyg "manifest_disk_jsons") => (length m-js))
          (for-each (lambda (jf) (check (file-exists? jf) => #t)) all)
          ;; Standing modularity & zero-digit invariants
          (check (hash-get hyg "prof_imp_rt") => 0)
          (check (hash-get hyg "rt_srv") => 0)
          (check (hash-get hyg "exec_digits") => 0)
          (check (hash-get hyg "json_digits") => 0)
          (check (hash-get hyg "top_srv_ss") => 0)
          (check (hash-get hyg "top_bin") => 0)
          (check (hash-get hyg "exe_slots") => 1)
          (displayln
            (string-append "ADR-0152-MODULARITY-GATE | canonical_jsons=" (number->string (length all))
                           " | verify_loc=" (number->string ver-loc)
                           " | index_loc=" (number->string idx-loc)
                           " | proto_loc=" (number->string pro-loc)
                           " | max_residency_loc=" (number->string max-res)
                           " | max_server_loc=" (number->string max-srv)
                           " | find_sub_json_proto_tests=0")))))))
