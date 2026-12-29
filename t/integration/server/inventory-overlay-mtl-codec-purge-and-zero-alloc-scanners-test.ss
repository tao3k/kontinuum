;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Actor-Fanout E2E & Contract Gate for ADR-0155 (REQ-JPROTO-46..50):
;;;   - REQ-JPROTO-46: 5-hop zero-digit `protocol-inventory-overlay.json`
;;;     stacking 4 ADR-0150 Bloom `inventory` routes onto immutable 4-hop
;;;     `DistributedProtocolBridgeTopologyProfile.` (`20p + 3f = 23` -> `24p + 3f = 27`,
;;;     23 order constraints, 6 pairwise-disjoint role buckets).
;;;   - REQ-JPROTO-47: Zero-legacy control-plane fallback purge (`17` routes
;;;     projected directly from L1 `json-proto`, zero `/v1/protocols/` literals in
;;;     `topology-governor.ss`, zero `emmu-distributed-control-*` fallbacks in all
;;;     3 server hot-path files, direct static `200` dispatch across all 6 buckets).
;;;   - REQ-JPROTO-48: Purge of legacy forwarding shim `models/mtl-graph/json-proto.ss`,
;;;     15-module `dev/build-kontinuum.ss` DAG, zero stale imports repo-wide.
;;;   - REQ-JPROTO-49: Zero-allocation `%str-find-substr` / `%str-contains?` /
;;;     `%has-prefix?` / `%seg-is-dotdot?` parity & AST gate proving ZERO
;;;     `(string=? (substring ...) ...)` forms across 4 audited hot directories.
;;;   - REQ-JPROTO-50: 60 canonical zero-digit JSON prototypes (`18 + 6 + 36`),
;;;     0 orphans, split headroom (`<300 / <620 / <680`), dual `<800L` gates.

(import :std/test
        (only-in :clan/poo/object .call .ref)
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-verify
                 %has-prefix? %prefixes-overlap? %str-find-substr %str-contains?
                 validate-bridge-role-buckets!)
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        (only-in :tao3k/kontinuum/runtime/residency/subspace-head-bank-policy
                 validate-http-request-target strict-idwr-emmu-route-allowed?)
        (only-in :tao3k/kontinuum/runtime/residency/topology-governor
                 emmu-distributed-control-routes-manifest
                 emmu-distributed-control-primary-route?
                 emmu-distributed-control-path-group)
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        (only-in :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
                 dispatch-emmu-unified-wave-route)
        "./manifest-contract-test-kit.ss")

(export inventory-overlay-mtl-codec-purge-and-zero-alloc-scanners-test)

(def (%make-test-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 8))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "policy-inventory-overlay" "gemma-base"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "policy-inventory-overlay" "gemma-base" "qwen-target" cbank coord tbl)))
        env))))

(def (%sexp-has-string-eq-substring? form)
  (let walk ((x form))
    (cond
     ((not (pair? x)) #f)
     ((and (eq? (car x) 'string=?)
           (pair? (cdr x))
           (pair? (cddr x))
           (or (and (pair? (cadr x)) (eq? (caadr x) 'substring))
               (and (pair? (caddr x)) (eq? (car (caddr x)) 'substring))))
      #t)
     (else (or (walk (car x)) (walk (cdr x)))))))

(def (%dir-ss-files root)
  (let walk ((dir root) (acc '()))
    (if (not (file-exists? dir))
      acc
      (let lp ((entries (directory-files dir)) (out acc))
        (if (null? entries)
          out
          (let* ((name (car entries))
                 (full (string-append dir "/" name)))
            (cond
             ((and (> (string-length name) 0) (char=? (string-ref name 0) #\.))
              (lp (cdr entries) out))
             ((eq? (file-info-type (file-info full #t)) 'directory)
              (lp (cdr entries) (walk full out)))
             ((str-has-suffix? ".ss" name)
              (lp (cdr entries) (cons full out)))
             (else (lp (cdr entries) out)))))))))

(def (%file-has-string-eq-substring? path)
  (let lp ((forms (read-file-sexps path)))
    (and (pair? forms)
         (or (%sexp-has-string-eq-substring? (car forms))
             (lp (cdr forms))))))

(def (%ref-find-substr hay needle from)
  (let ((hn (string-length hay))
        (nn (string-length needle)))
    (cond
     ((fx< from 0) #f)
     ((fx= nn 0) (and (fx<= from hn) from))
     ((fx> (fx+ from nn) hn) #f)
     (else
      (let lp ((i from))
        (cond
         ((fx> (fx+ i nn) hn) #f)
         ((string=? (substring hay i (fx+ i nn)) needle) i)
         (else (lp (fx+ i 1)))))))))

(def inventory-overlay-mtl-codec-purge-and-zero-alloc-scanners-test
  (test-suite "ADR-0155 5-hop inventory overlay, MTL codec shim purge & zero-alloc hot scanners"

    (test-case "REQ-JPROTO-46: 5-hop ADR-0150 Bloom inventory child overlay & 6-bucket disjointness"
      (let ((sb (.call DistributedProtocolBridgeBaseProfile. .summary))
            (sq (.call DistributedProtocolBridgeQuorumProfile. .summary))
            (sr (.call DistributedProtocolBridgeReconcileProfile. .summary))
            (st (.call DistributedProtocolBridgeTopologyProfile. .summary))
            (si (proto-protocol-bridge-surface-summary))
            (ov (read-json-file "runtime/residency/manifests/protocol-inventory-overlay.json")))
        ;; Pure delta overlay (zero full `routes` override)
        (check (hash-key? ov "routes") => #f)
        (check (hash-get ov "island-id") => "distributed-protocol-bridge-inventory")
        (check (hash-get ov "extends") => "distributed-protocol-bridge-topology")
        (check (length (hash-get ov "extra-routes")) => 4)
        (check (length (hash-get ov "extra-order-constraints")) => 4)
        ;; Immutable parent milestones strictly preserved
        (check (hash-get sb "primary_count") => 7)
        (check (hash-get sq "primary_count") => 12)
        (check (hash-get sr "primary_count") => 16)
        (check (hash-get st "primary_count") => 20)
        (check (hash-get st "fallback_count") => 3)
        (check (hash-get st "manifest_entries") => 23)
        (check (hash-get st "order_constraint_count") => 19)
        (check (hash-get st "role_buckets") => '("handoff" "quorum" "reconcile" "topology"))
        ;; Active 5-hop inventory profile exact totals (`24p + 3f = 27`, 23 orders, 5 non-default + protocol = 6 buckets)
        (check (hash-get si "primary_count") => 24)
        (check (hash-get si "fallback_count") => 3)
        (check (hash-get si "manifest_entries") => 27)
        (check (hash-get si "total_live_routes") => 27)
        (check (hash-get si "order_constraint_count") => 23)
        (check (hash-get si "order_constraints_ok") => #t)
        (check (hash-get si "role_buckets")
               => '("handoff" "quorum" "reconcile" "topology" "inventory"))
        (check (hash-get si "handoff_count") => 4)
        (check (hash-get si "quorum_count") => 5)
        (check (hash-get si "reconcile_count") => 4)
        (check (hash-get si "topology_count") => 4)
        (check (hash-get si "inventory_count") => 4)
        (check (hash-get (hash-get si "bucket_counts") "inventory") => 4))
      ;; 1:1 parity against upstream `kontinuum-emmu-federated-bloom.json`
      (let* ((fb  (read-json-file "server/http-plane/features/cluster-gateway/protocols/kontinuum-emmu-federated-bloom.json"))
             (rts (hash-get fb "routes"))
             (ord (proto-protocol-bridge-routes))
             (pfx-idx (route-index-of ord "/v1/protocols/")))
        (check (length rts) => 4)
        (check pfx-idx => 24)
        (for-each
          (lambda (spec)
            (let-values (((meth path) (split-method-path spec)))
              (let ((want-seal (if (string=? meth "POST") 'required-u32 'none))
                    (ridx (route-index-of ord path)))
                (check (and ridx (fx< ridx pfx-idx)) => #t)
                (check (proto-protocol-bridge-primary-route? meth path) => #t)
                (check (proto-protocol-bridge-route-lookup meth path #t) => want-seal)
                (check (proto-protocol-bridge-route-lookup meth path #f) => want-seal)
                (check (proto-protocol-bridge-classify-path path) => 'inventory)
                (check (proto-protocol-bridge-classify-path (string-append path "?peer=a")) => 'inventory)
                (check (proto-protocol-bridge-role-path? 'inventory path) => #t)
                (check (proto-protocol-bridge-role-path? 'topology path) => #f)
                (check (proto-protocol-bridge-role-path? 'reconcile path) => #f)
                (check (proto-protocol-bridge-role-path? 'quorum path) => #f)
                (check (proto-protocol-bridge-role-path? 'handoff path) => #f)
                (check (proto-protocol-bridge-role-path? 'protocol path) => #f)
                (check (emmu-distributed-control-path-group path) => 'inventory)
                (check (emmu-distributed-control-primary-route? meth path) => #t))))
          rts))
      ;; 6-way pairwise disjoint classification across ALL 27 effective bridge routes
      (for-each
        (lambda (e)
          (let* ((p (if (string=? (.ref e 'match) "prefix-item")
                      (string-append (.ref e 'path) "sample-v1.0")
                      (.ref e 'path)))
                 (hits (+ (if (proto-protocol-bridge-role-path? 'handoff p) 1 0)
                          (if (proto-protocol-bridge-role-path? 'quorum p) 1 0)
                          (if (proto-protocol-bridge-role-path? 'reconcile p) 1 0)
                          (if (proto-protocol-bridge-role-path? 'topology p) 1 0)
                          (if (proto-protocol-bridge-role-path? 'inventory p) 1 0)
                          (if (proto-protocol-bridge-role-path? 'protocol p) 1 0))))
            (check hits => 1)))
        (.call DistributedProtocolBridgeProfile. .effective-routes))
      ;; Fail-closed role-bucket prefix overlap guard rejects colliding prefix
      (check (thunk-raises?
               (lambda ()
                 (validate-bridge-role-buckets!
                   '((inventory . "bridge-primary-inventory-")
                     (inv-sub   . "bridge-primary-inventory-fast-")))))
             => #t))

    (test-case "REQ-JPROTO-47: Zero-legacy 17-route control projection, loopback TCP & 6-bucket static 200"
      (let ((cm (emmu-distributed-control-routes-manifest)))
        (check (length cm) => 17)
        (check (emmu-distributed-control-path-group "/v1/protocols/handoff/telemetry") => #f)
        (check (emmu-distributed-control-path-group "/v1/protocols/negotiate") => #f)
        (check (emmu-distributed-control-path-group "/v1/protocols/quorum/lease") => 'quorum)
        (check (emmu-distributed-control-path-group "/v1/protocols/reconcile/split-brain") => 'reconcile)
        (check (emmu-distributed-control-path-group "/v1/protocols/topology/rebalance") => 'topology)
        (check (emmu-distributed-control-path-group "/v1/protocols/inventory/prewarm") => 'inventory))
      ;; Zero hardcoded `/v1/protocols/` literals & zero temporary inventory table/lookup in `topology-governor.ss`
      (check (sexp-file-has-string-prefix-literal? "runtime/emmu/topology-governor.ss" "/v1/protocols/") => #f)
      (for-each
        (lambda (sym)
          (check (sexp-file-has-symbol? "runtime/emmu/topology-governor.ss" sym) => #f))
        '(+emmu-inventory-control-routes+
          +emmu-inventory-route-tbl+
          %inventory-route-seal
          emmu-distributed-control-route-lookup))
      ;; Bloom serving adapter uses canonical `proto-protocol-bridge-role-path?`
      (check (sexp-file-has-symbol? "server/http-plane/emmu-federated-bloom-serving.ss"
                                    'proto-protocol-bridge-role-path?)
             => #t)
      (check (sexp-file-has-symbol? "server/http-plane/emmu-federated-bloom-serving.ss"
                                    'emmu-distributed-control-path-group)
             => #f)
      ;; Zero duplicate `emmu-distributed-control-*` fallbacks across all 3 server hot-path entry modules
      (for-each
        (lambda (sf)
          (check (sexp-file-has-string-prefix-literal? sf "/v1/protocols/inventory/") => #f)
          (check (sexp-file-has-symbol? sf 'emmu-distributed-control-path-group) => #f)
          (check (sexp-file-has-symbol? sf 'emmu-distributed-control-route-lookup) => #f)
          (check (sexp-file-has-symbol? sf 'emmu-distributed-control-primary-route?) => #f))
        '("server/http-plane/features/microkernel-gateway/microkernel-serving.ss"
          "server/http-plane/features/microkernel-gateway/unified-http-listener.ss"
          "server/http-plane/emmu-unified-serving-plane.ss"))
      ;; Live TCP loopback on `port: 0` with Audit F12 u32 tenant sealing + smuggle 404
      (let* ((env  (%make-test-env))
             (wt   (new-async-microkernel-wave-table env))
             (mock (lambda (_m p _b)
                     (let ((b (proto-protocol-bridge-classify-path p)))
                       (values 200 "application/json"
                               (string-append "{\"ok\":true,\"bucket\":\""
                                              (if b (symbol->string b) "none") "\"}")))))
             (gw   (new-unified-serving-gateway wt emmu-dispatcher: mock))
             (lst  (start-unified-serving-http-listener! gw port: 0))
             (port (unified-serving-http-listener-port lst)))
        (try
          (let-values (((c _h b) (http-loopback-roundtrip port "GET" "/v1/protocols/inventory/telemetry")))
            (check c => 200)
            (check (hash-get (parse-json-object b) "bucket") => "inventory"))
          (for-each
            (lambda (ep)
              (let-values (((c0 _h0 _b0) (http-loopback-roundtrip port "POST" ep "{\"tenant_domain\":0}")))
                (check c0 => 403))
              (let-values (((cm _hm _bm) (http-loopback-roundtrip port "POST" ep "{}")))
                (check cm => 403))
              (let-values (((cok _hk bk) (http-loopback-roundtrip port "POST" ep "{\"tenant_domain\":42}")))
                (check cok => 200)
                (check (hash-get (parse-json-object bk) "bucket") => "inventory")))
            '("/v1/protocols/inventory/gossip"
              "/v1/protocols/inventory/discover-peers"
              "/v1/protocols/inventory/prewarm"))
          (let-values (((c-bad _h _b) (http-loopback-roundtrip port "GET" "/v1/protocols/inventory/telemetry/smuggle")))
            (check c-bad => 404))
          (let-values (((c-dot _h _b) (http-loopback-roundtrip port "GET" "/v1/protocols/../inventory/telemetry")))
            (check c-dot => 400))
          (let-values (((c _h b) (http-loopback-roundtrip port "GET" "/v1/serving/protos")))
            (check c => 200)
            (let ((pbs (hash-get (hash-get (parse-json-object b) "protocol_bridge") "summary")))
              (check (hash-get pbs "primary_count") => 24)
              (check (hash-get pbs "manifest_entries") => 27)
              (check (hash-get pbs "role_buckets")
                     => '("handoff" "quorum" "reconcile" "topology" "inventory"))
              (check (hash-get (hash-get pbs "bucket_counts") "inventory") => 4)))
          (finally (stop-unified-serving-http-listener! lst))))
      ;; Real `dispatch-emmu-unified-wave-route` direct static `200` across ALL 6 buckets
      (for-each
        (lambda (spec)
          (let-values (((c _ct _b) (dispatch-emmu-unified-wave-route (car spec) (cadr spec) (caddr spec))))
            (check c => 200)))
        '(("GET"  "/v1/protocols/handoff/telemetry"   "")
          ("GET"  "/v1/protocols/quorum/telemetry"    "")
          ("GET"  "/v1/protocols/reconcile/telemetry" "")
          ("GET"  "/v1/protocols/topology/telemetry"  "")
          ("GET"  "/v1/protocols/inventory/telemetry" "")
          ("GET"  "/v1/protocols/telemetry"           "")))
      (check (dispatch-emmu-unified-wave-route "GET" "/v1/protocols/inventory/unknown" "") => #f))

    (test-case "REQ-JPROTO-48: Purged codec forwarding shims & live Yuanxu Server topological DAG"
      (check (file-exists? "runtime/residency/json-proto-codec.ss") => #f)
      (check (file-exists? "models/mtl-graph/json-proto.ss") => #f)
      (check (file-exists? "server/http-plane/features/cluster-gateway/protocol-json-proto.ss") => #f)
      (let* ((libs (sexp-resolve-server-lib-order))
             (i-rc (and libs (list-index-of (lambda (s) (equal? s "profiles/inference/json-proto-codec")) libs)))
             (i-vr (and libs (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-verify")) libs)))
             (i-ix (and libs (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-index")) libs)))
             (i-sm (and libs (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-proto")) libs))))
        (check (fx> (length libs) 100) => #t)
        (check (member "runtime/residency/json-proto-codec" libs) => #f)
        (check (member "models/mtl-graph/json-proto" libs) => #f)
        (check (member "server/http-plane/features/cluster-gateway/protocol-json-proto" libs) => #f)
        (check (and i-rc i-vr i-ix i-sm (fx< i-rc i-vr) (fx< i-vr i-ix) (fx< i-ix i-sm)) => #t))
      ;; Zero stale imports of deleted `models/mtl-graph/json-proto` across all source roots
      (let ((stale-sym (string->symbol (string-append ":tao3k/kontinuum/models/mtl-graph/" "json-proto"))))
        (for-each
          (lambda (root)
            (for-each
              (lambda (f)
                (check (sexp-file-imports-symbol? f stale-sym) => #f))
              (%dir-ss-files root)))
          '("kernel" "models" "profiles" "runtime" "server" "t/integration/server" "t/yanxu"))))

    (test-case "REQ-JPROTO-49: Zero-allocation scanner parity, dotdot guard & 4-dir AST gate"
      ;; Differential parity against reference substring scan across edge cases
      (for-each
        (lambda (case-row)
          (let ((hay (car case-row)) (ndl (cadr case-row)) (from (caddr case-row)))
            (check (%str-find-substr hay ndl from) => (%ref-find-substr hay ndl from))
            (when (fx= from 0)
              (check (%str-contains? hay ndl) => (and (%ref-find-substr hay ndl 0) #t)))))
        '(("" "" 0)
          ("" "" 1)
          ("" "a" 0)
          ("abc" "" 0)
          ("abc" "" 2)
          ("abc" "" 3)
          ("abc" "" 4)
          ("abc" "a" -1)
          ("ababa" "aba" 0)
          ("ababa" "aba" 1)
          ("ababa" "aba" 2)
          ("ababa" "aba" 3)
          ("/v1/emmu/sessions/telemetry?foo=1&tenant_domain=42&bar=2" "tenant_domain=" 0)
          ("/v1/emmu/sessions/telemetry?foo=1&tenant_domai=42" "tenant_domain=" 0)
          ("aaaaaab" "aaab" 0)))
      ;; Prefix & overlap sanity
      (check (%prefixes-overlap? "bridge-primary-inventory-" "bridge-primary-topology-") => #f)
      (check (%prefixes-overlap? "bridge-primary-inventory-" "bridge-primary-inventory-x") => #t)
      ;; Zero-alloc dotdot segment guard on HTTP request targets
      (for-each
        (lambda (bad-path)
          (let-values (((ok? code _p _q) (validate-http-request-target "GET" bad-path)))
            (check ok? => #f)
            (check (or (fx= code 400) (fx= code 404)) => #t)))
        '("/v1/../secret" "/v1/.." "/.." "/a/b/../c" "/a/.."))
      (for-each
        (lambda (good-path)
          (let-values (((ok? _c _p _q) (validate-http-request-target "GET" good-path)))
            (check ok? => #t)))
        '("/v1/protocols/inventory/telemetry" "/v1/protocols/v1.0" "/v1/..named" "/v1/named.."))
      (check (strict-idwr-emmu-route-allowed? "/v1/8d/emmu/evil-smuggle") => #f)
      (check (strict-idwr-emmu-route-allowed? "/v1/mesh/emmu/paged-bank") => #t)
      ;; S-exp AST scan: ZERO `(string=? (substring ...) ...)` across all 4 hot directories!
      (let ((offenders '()))
        (for-each
          (lambda (dir)
            (for-each
              (lambda (f)
                (when (%file-has-string-eq-substring? f)
                  (set! offenders (cons f offenders))))
              (%dir-ss-files dir)))
          '("runtime/residency" "server/http-plane" "server/http-plane/features/microkernel-gateway" "runtime/emmu-kv"))
        (check offenders => '()))
      ;; Dead/1-line prefix wrappers purged
      (check (sexp-file-has-symbol? "runtime/residency/explicit-frame-wave-policy.ss" '%str-has-prefix?) => #f)
      (check (sexp-file-has-symbol? "runtime/residency/microkernel-serving-governor.ss" '%str-has-prefix?) => #f)
      (check (sexp-file-has-symbol? "runtime/residency/multi-island-route-and-fingerprint-policy.ss" '%str-prefix?) => #f)
      (check (sexp-file-has-symbol? "server/http-plane/emmu-distributed-protocol-serving.ss" '%path-prefix?) => #f)
      (check (sexp-file-has-symbol? "server/http-plane/features/microkernel-gateway/microkernel-serving.ss" '%srv-prefix?) => #f))

    (test-case "REQ-JPROTO-50: Exact 60 canonical zero-digit JSON prototypes, headroom & hygiene"
      (let-values (((m-js p-js i-js all) (sexp-scan-canonical-json-protos)))
        (let* ((hyg     (audit-repo-modularity-hygiene))
               (ver-loc (count-file-lines "runtime/residency/serving-manifest-verify.ss"))
               (idx-loc (count-file-lines "runtime/residency/serving-manifest-index.ss"))
               (pro-loc (count-file-lines "runtime/residency/serving-manifest-proto.ss"))
               (max-res (hash-get hyg "max_residency_loc"))
               (max-srv (hash-get hyg "max_server_loc"))
               (bad-sym (string->symbol (string-append "%find-" "sub"))))
          (check (length m-js) => 18)
          (check (length p-js) => 6)
          (check (length i-js) => 36)
          (check (length all) => 60)
          (check (hash-get hyg "on_disk_jsons") => 60)
          (check (hash-get hyg "manifest_disk_jsons") => 18)
          (for-each (lambda (jf) (check (file-exists? jf) => #t)) all)
          (check (fx< ver-loc 300) => #t)
          (check (fx< idx-loc 620) => #t)
          (check (fx< pro-loc 680) => #t)
          (check (fx< max-res 800) => #t)
          (check (fx< max-srv 800) => #t)
          (check (hash-get hyg "prof_imp_rt") => 0)
          (check (hash-get hyg "rt_srv") => 0)
          (check (hash-get hyg "exec_digits") => 0)
          (check (hash-get hyg "json_digits") => 0)
          (check (hash-get hyg "top_srv_ss") => 0)
          (check (hash-get hyg "top_bin") => 0)
          (check (hash-get hyg "exe_slots") => 1)
          (for-each
            (lambda (root)
              (for-each
                (lambda (tf) (check (sexp-file-has-symbol? tf bad-sym) => #f))
                (%dir-ss-files root)))
            '("t/integration/server" "t/yanxu"))
          (displayln
            (string-append "ADR-0155-MODULARITY-GATE | canonical_jsons=" (number->string (length all))
                           " | verify_loc=" (number->string ver-loc)
                           " | index_loc=" (number->string idx-loc)
                           " | proto_loc=" (number->string pro-loc)
                           " | max_residency_loc=" (number->string max-res)
                           " | max_server_loc=" (number->string max-srv)
                           " | hot_substr_eq_4dirs=0")))))))
