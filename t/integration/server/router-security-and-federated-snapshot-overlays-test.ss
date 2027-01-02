;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0147 (`REQ-JPROTO-31..35`) Actor-Fanout Integration & Live TCP Security Test:
;;;   - REQ-JPROTO-31 (Audit F24): hardened single-segment `proto-prefix-item-match?`
;;;                    enforced live on `cluster-router-epp.ss` (`/v1/responses/{id}`,
;;;                    `/v1/protocols/{id}`), blocking empty `{id}`, `.`, `..`, `/`,
;;;                    `\`, `%`, `#`, `?`, control chars (`<= 0x20`), and DEL (`0x7f`)
;;;                    with `404` and zero backend forwarding, while allowing internal
;;;                    version dots (`v1.0`).
;;;   - REQ-JPROTO-32 (Audit F25): fail-closed `%admin-authorized?` in
;;;                    `cluster-router-epp.ss`, returning `403 admin_required` when
;;;                    `admin-token` is `#f` or `""` (including `REQ-IDWR-101` snapshot
;;;                    routes), and `200 OK` on exact non-empty bearer match.
;;;   - REQ-JPROTO-33: Lossless 3-hop child POO delta overlays for `REQ-IDWR-101`
;;;                    (`cluster-router-snapshot-overlay.json`: 22 -> 27 -> 31 entries,
;;;                    32 live) and `ADR-0145` (`protocol-reconcile-overlay.json`:
;;;                    10 -> 15 -> 19 entries, 16 primary / 3 fallback / 15 orders),
;;;                    4-way pairwise disjoint bridge dispatch predicates
;;;                    (`handoff`, `quorum`, `reconcile`, `protocol`), zero hardcoded
;;;                    `/v1/protocols/{reconcile,quorum,handoff,negotiate,load}` across
;;;                    all 3 server files, `cli-router-flags.json` `--state-file` sync,
;;;                    `dev/build-kontinuum.ss` DAG order, and live TCP on Island-2.
;;;   - REQ-JPROTO-34: Historical integration test decoupling contract check.
;;;   - REQ-JPROTO-35: 58 canonical zero-digit JSON prototypes (0 orphans), zero
;;;                    `:clan/poo/mop` imports in core modules, and standing modularity
;;;                    gates (`cluster-router-epp.ss` strictly `< 800L`).

(import :std/test
        :std/encoding/json
        (only-in :clan/poo/object .call .ref)
        :tao3k/kontinuum/runtime/residency/serving-manifest-proto
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-epp
        :tao3k/kontinuum/server/http-plane/emmu-unified-serving-plane
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        :tao3k/kontinuum/runtime/residency/features/cartridge-plane/bank
        :tao3k/kontinuum/runtime/residency/features/lookahead-prefetch/coordinator
        :tao3k/kontinuum/runtime/residency/features/trap-syscall/table
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/epistemic-microkernel
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/async-microkernel-wave
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/microkernel-serving
        :tao3k/kontinuum/server/http-plane/features/microkernel-gateway/unified-http-listener
        "./manifest-contract-test-kit.ss")

(export router-security-and-federated-snapshot-overlays-test)

(def (%start-mock-backend! port seen-box)
  (let* ((run-box (box #t))
         (mtx     (make-mutex))
         (srv     (open-tcp-server (list port-number: port
                                         server-address: "127.0.0.1"
                                         reuse-address: #t
                                         char-encoding: 'UTF-8)))
         (th      (make-thread
                    (lambda ()
                      (let lp ()
                        (when (unbox run-box)
                          (let ((c (with-exception-catcher (lambda (_e) #f) (lambda () (read srv)))))
                            (when c
                              (thread-start!
                                (make-thread
                                  (lambda ()
                                    (try
                                      (let ((req (http-read-request c)))
                                        (when req
                                          (let* ((rl  (car req))
                                                 (sp1 (str-index-of rl " " 0))
                                                 (r1  (if sp1 (substring rl (fx+ sp1 1) (string-length rl)) "/"))
                                                 (sp2 (str-index-of r1 " " 0))
                                                 (pth (if sp2 (substring r1 0 sp2) r1)))
                                            (dynamic-wind
                                              (lambda () (mutex-lock! mtx))
                                              (lambda () (set-box! seen-box (cons pth (unbox seen-box))))
                                              (lambda () (mutex-unlock! mtx)))
                                            (http-write-json-response c "200 OK"
                                              (list->hash-table `(("ok" . #t) ("echo_path" . ,pth)))))))
                                      (finally
                                        (with-exception-catcher (lambda (_e) #f) (lambda () (close-port c))))))))
                              (lp)))))))))
    (thread-start! th)
    (lambda ()
      (set-box! run-box #f)
      (with-exception-catcher (lambda (_e) #f) (lambda () (close-port srv)))
      (with-exception-catcher (lambda (_e) #f) (lambda () (thread-join! th 1.0))))))

(def (%make-test-env)
  (let ((cbank (make-gdn-cartridge-bank max-composed: 8))
        (tbl   (make-empty-trap-syscall-table)))
    (let-values (((_oc _cc coord)
                  (new-lookahead-prefetch-coordinator
                    12 8 42 "policy-adr0147" "gemma-base"
                    slack-budget-us: 50000)))
      (let-values (((_oe _ce env)
                    (new-epistemic-microkernel-env
                      42 "policy-adr0147" "gemma-base" "qwen-target" cbank coord tbl)))
        env))))

(def (%wait-port-ready port)
  (let lp ((tries 0))
    (when (fx< tries 40)
      (let ((ok? (with-catch (lambda (_) #f)
                   (lambda ()
                     (let-values (((c _h _b) (http-loopback-roundtrip port "GET" "/healthz")))
                       (fx= c 200))))))
        (unless ok?
          (thread-sleep! 0.025)
          (lp (fx+ tries 1)))))))

(def router-security-and-federated-snapshot-overlays-test
  (test-suite "ADR-0147 Cluster Router F24/F25 Hardening & 3-Hop Snapshot/Reconcile POO Overlays"

    (test-case "REQ-JPROTO-31: Hardened single-segment proto-prefix-item-match? & live TCP F24 closure"
      ;; Pure unit checks on single-source validator (shared by Island-2, Island-3, cluster-router-epp)
      (for-each
        (lambda (good)
          (check (proto-prefix-item-match? "/v1/responses/" good) => #t))
        '("/v1/responses/resp-1"
          "/v1/responses/resp_v1.0"
          "/v1/responses/a..b"
          "/v1/responses/tenant:item-42"))
      (for-each
        (lambda (bad)
          (check (proto-prefix-item-match? "/v1/responses/" bad) => #f))
        (list "/v1/responses/"
              "/v1/responses/."
              "/v1/responses/.."
              "/v1/responses/a/b"
              "/v1/responses/../../admin/cluster/nodes"
              "/v1/responses/a\\b"
              "/v1/responses/a%2fb"
              "/v1/responses/a%2Fb"
              "/v1/responses/a#frag"
              "/v1/responses/a?x=1"
              "/v1/responses/a b"
              (string-append "/v1/responses/a" (string (integer->char 10)) "b")
              (string-append "/v1/responses/a" (string (integer->char 127)) "b")))
      ;; Direct Island-2 dispatch rejects dot segments & encoded slashes too
      (check (dispatch-emmu-unified-wave-route "GET" "/v1/protocols/.." "") => #f)
      (check (dispatch-emmu-unified-wave-route "GET" "/v1/protocols/a%2fb" "") => #f)
      (check (dispatch-emmu-unified-wave-route "GET" "/v1/protocols/a\\b" "") => #f)
      ;; Live TCP against real `cluster-router-epp` backed by echo server
      (let* ((seen-box   (box '()))
             (stop-mock! (%start-mock-backend! 19870 seen-box))
             (r-sec      (make-cluster-router-epp
                           host: "127.0.0.1"
                           port: 19873
                           backends: '("http://127.0.0.1:19870")
                           admin-token: "adr-secret-token")))
        (try
          (cluster-router-start! r-sec)
          (%wait-port-ready 19873)
          ;; All traversal / delimiter-smuggling variants MUST return 404 route_not_found
          (let ((bad-reqs '(("GET"    "/v1/responses/")
                            ("GET"    "/v1/responses/.")
                            ("GET"    "/v1/responses/..")
                            ("GET"    "/v1/responses/a/b")
                            ("DELETE" "/v1/responses/a/b")
                            ("GET"    "/v1/responses/../../admin/cluster/nodes")
                            ("GET"    "/v1/responses/a%2fb")
                            ("GET"    "/v1/responses/a%2Fb")
                            ("GET"    "/v1/responses/a\\b")
                            ("GET"    "/v1/responses/a#frag")
                            ("GET"    "/v1/protocols/")
                            ("GET"    "/v1/protocols/.")
                            ("GET"    "/v1/protocols/..")
                            ("GET"    "/v1/protocols/a/b")
                            ("GET"    "/v1/protocols/../../admin/cluster/nodes")
                            ("GET"    "/v1/protocols/a%2fb")
                            ("GET"    "/v1/protocols/a\\b"))))
            (for-each
              (lambda (pair)
                (let-values (((code _h body) (http-loopback-roundtrip 19873 (car pair) (cadr pair))))
                  (check code => 404)
                  (check (hash-get (parse-json-object body) "error") => "route_not_found")))
              bad-reqs))
          ;; Zero bad paths ever reached the backend (ignore any background health probes)
          (let ((smuggled (let lp ((xs (unbox seen-box)) (cnt 0))
                            (if (null? xs) cnt
                              (let ((p (car xs)))
                                (lp (cdr xs)
                                    (if (or (str-contains? p "/v1/responses/")
                                            (str-contains? p "/v1/protocols/"))
                                      (fx+ cnt 1) cnt)))))))
            (check smuggled => 0))
          ;; Legitimate single-segment item routes (including versioned dots `v1.0`) pass through -> 200
          (let-values (((c1 _h1 b1) (http-loopback-roundtrip 19873 "GET" "/v1/responses/resp-ok-v1.0")))
            (check c1 => 200)
            (check (hash-get (parse-json-object b1) "echo_path") => "/v1/responses/resp-ok-v1.0"))
          (let-values (((c2 _h2 b2) (http-loopback-roundtrip 19873 "DELETE" "/v1/responses/resp-del-ok")))
            (check c2 => 200)
            (check (hash-get (parse-json-object b2) "echo_path") => "/v1/responses/resp-del-ok"))
          (let-values (((c3 _h3 b3) (http-loopback-roundtrip 19873 "GET" "/v1/protocols/kontinuum-emmu-v1.0")))
            (check c3 => 200)
            (check (hash-get (parse-json-object b3) "echo_path") => "/v1/protocols/kontinuum-emmu-v1.0"))
          (let-values (((c4 _h4 _b4) (http-loopback-roundtrip 19873 "GET" "/v1/protocols")))
            (check c4 => 200))
          ;; Positive & negative admin bearer checks on configured secret
          (let-values (((c-no _h _b) (http-loopback-roundtrip 19873 "GET" "/admin/cluster/nodes")))
            (check c-no => 403))
          (let-values (((c-bad _h _b) (http-loopback-roundtrip 19873 "GET" "/admin/cluster/nodes" "" "wrong-secret")))
            (check c-bad => 403))
          (let-values (((c-ok _h _b) (http-loopback-roundtrip 19873 "GET" "/admin/cluster/nodes" "" "adr-secret-token")))
            (check c-ok => 200))
          (finally
            (cluster-router-stop! r-sec)
            (stop-mock!)))))

    (test-case "REQ-JPROTO-32: Live TCP Audit F25 fail-closed admin auth when admin-token is #f or empty"
      (let* ((r-absent (make-cluster-router-epp
                         host: "127.0.0.1"
                         port: 19871
                         backends: '()
                         admin-token: #f))
             (r-empty  (make-cluster-router-epp
                         host: "127.0.0.1"
                         port: 19872
                         backends: '()
                         admin-token: "")))
        (try
          (cluster-router-start! r-absent)
          (cluster-router-start! r-empty)
          (%wait-port-ready 19871)
          (%wait-port-ready 19872)
          ;; Router with `admin-token: #f` rejects EVERY admin route even with arbitrary Bearer token
          (for-each
            (lambda (spec)
              (let-values (((code _h body)
                            (http-loopback-roundtrip 19871 (car spec) (cadr spec) (caddr spec) (cadddr spec))))
                (check code => 403)
                (check (hash-get (parse-json-object body) "error") => "admin_required")))
            '(("GET"  "/admin/cluster/nodes"            ""   #f)
              ("GET"  "/admin/cluster/nodes"            ""   "any-token")
              ("POST" "/admin/cluster/reload-policy"    "{}" #f)
              ("POST" "/admin/cluster/reload-policy"    "{}" "any-token")
              ("POST" "/admin/cluster/state/checkpoint" "{}" #f)
              ("GET"  "/admin/cluster/state/verify"     ""   "any-token")
              ("POST" "/admin/cluster/state/restore"    "{}" #f)
              ("POST" "/admin/cluster/rollout/start"    "{}" #f)))
          ;; Note: /admin/cluster/rollout/status is GET
          (let-values (((c-ro _h b-ro) (http-loopback-roundtrip 19871 "GET" "/admin/cluster/rollout/status")))
            (check c-ro => 403)
            (check (hash-get (parse-json-object b-ro) "error") => "admin_required"))
          ;; Router with `admin-token: ""` ALSO fails closed (403) even when Bearer is empty string
          (for-each
            (lambda (spec)
              (let-values (((code _h body)
                            (http-loopback-roundtrip 19872 (car spec) (cadr spec) (caddr spec) (cadddr spec))))
                (check code => 403)
                (check (hash-get (parse-json-object body) "error") => "admin_required")))
            '(("GET"  "/admin/cluster/nodes"            ""   #f)
              ("GET"  "/admin/cluster/nodes"            ""   "")
              ("GET"  "/admin/cluster/nodes"            ""   "any-token")
              ("POST" "/admin/cluster/state/checkpoint" "{}" "")
              ("POST" "/admin/cluster/state/restore"    "{}" "any-token")
              ("POST" "/admin/cluster/state/snapshot-load" "{}" #f)))
          (finally
            (cluster-router-stop! r-absent)
            (cluster-router-stop! r-empty)))))

    (test-case "REQ-JPROTO-33: 3-hop lossless POO overlays (REQ-IDWR-101 & ADR-0145), 4-way disjoint & live TCP"
      ;; Parent & intermediate JSON overlays remain pure delta manifests without mutating bases
      (let ((r-base (read-json-file "runtime/residency/manifests/cluster-router-surface.json"))
            (r-ov2  (read-json-file "runtime/residency/manifests/cluster-router-snapshot-overlay.json"))
            (b-base (read-json-file "runtime/residency/manifests/distributed-protocol.json"))
            (b-ov2  (read-json-file "runtime/residency/manifests/protocol-reconcile-overlay.json")))
        (check (length (hash-get r-base "routes")) => 22)
        (check (hash-key? r-ov2 "routes") => #f)
        (check (hash-get r-ov2 "extends") => "cluster-router-epp-surface-rollout")
        (check (length (hash-get r-ov2 "extra-routes")) => 4)
        (check (length (hash-get b-base "routes")) => 10)
        (check (hash-key? b-ov2 "routes") => #f)
        (check (hash-get b-ov2 "extends") => "distributed-protocol-bridge-quorum")
        (check (length (hash-get b-ov2 "extra-routes")) => 4)
        (check (length (hash-get b-ov2 "extra-order-constraints")) => 4))
      ;; All 3 immutable milestone hops exact for both hierarchies
      (let ((rb (.call ClusterRouterBaseProfile. .summary))
            (rr (.call ClusterRouterRolloutProfile. .summary))
            (rc (proto-cluster-router-surface-summary))
            (bb (.call DistributedProtocolBridgeBaseProfile. .summary))
            (bq (.call DistributedProtocolBridgeQuorumProfile. .summary))
            (bc (proto-protocol-bridge-surface-summary)))
        (check (hash-get rb "manifest_entries") => 22)
        (check (hash-get rb "total_live_routes") => 23)
        (check (hash-get rr "manifest_entries") => 27)
        (check (hash-get rr "total_live_routes") => 28)
        (check (hash-get rc "manifest_entries") => 31)
        (check (hash-get rc "post_count") => 19)
        (check (hash-get rc "get_count") => 12)
        (check (hash-get rc "delete_count") => 1)
        (check (hash-get rc "total_live_routes") => 32)
        (check (hash-get rc "order_constraint_count") => 2)
        (check (hash-get rc "order_constraints_ok") => #t)
        (check (hash-get bb "manifest_entries") => 10)
        (check (hash-get bb "primary_count") => 7)
        (check (hash-get bb "reconcile_count") => 0)
        (check (hash-get bq "manifest_entries") => 15)
        (check (hash-get bq "primary_count") => 12)
        (check (hash-get bq "quorum_count") => 5)
        (check (hash-get bq "reconcile_count") => 0)
        ;; Immutable 3-hop reconcile milestone stays strictly exact (`16p + 3f = 19`)
        (let ((br (.call DistributedProtocolBridgeReconcileProfile. .summary)))
          (check (hash-get br "manifest_entries") => 19)
          (check (hash-get br "primary_count") => 16)
          (check (hash-get br "handoff_count") => 4)
          (check (hash-get br "quorum_count") => 5)
          (check (hash-get br "reconcile_count") => 4)
          (check (hash-get br "fallback_count") => 3)
          (check (hash-get br "post_count") => 13)
          (check (hash-get br "get_count") => 6)
          (check (hash-get br "total_live_routes") => 19)
          (check (hash-get br "order_constraint_count") => 15)
          (check (hash-get br "order_constraints_ok") => #t))
        ;; Active composed bridge profile is monotonic across subsequent child overlays
        (check (>= (hash-get bc "manifest_entries") 19) => #t)
        (check (>= (hash-get bc "primary_count") 16) => #t)
        (check (hash-get bc "handoff_count") => 4)
        (check (hash-get bc "quorum_count") => 5)
        (check (hash-get bc "reconcile_count") => 4)
        (check (hash-get bc "fallback_count") => 3)
        (check (>= (hash-get bc "post_count") 13) => #t)
        (check (>= (hash-get bc "get_count") 6) => #t)
        (check (hash-get bc "total_live_routes")
               => (+ (hash-get bc "primary_count") (hash-get bc "fallback_count")))
        (check (>= (hash-get bc "order_constraint_count") 15) => #t)
        (check (hash-get bc "order_constraints_ok") => #t))
      ;; 1:1 cross-parity against upstream `cluster-state-snapshot.json` (REQ-IDWR-101)
      (let ((ss (read-json-file "server/http-plane/features/cluster-gateway/protocols/cluster-state-snapshot.json")))
        (check (proto-cluster-router-route-lookup "GET" (hash-get ss "verify-endpoint")) => 'admin-bearer)
        (check (proto-cluster-router-route-lookup "POST" (hash-get ss "verify-endpoint")) => #f)
        (for-each
          (lambda (k)
            (let ((ep (hash-get ss k)))
              (check (proto-cluster-router-route-lookup "POST" ep) => 'admin-bearer)
              (check (proto-cluster-router-route-lookup "GET" ep) => #f)))
          '("checkpoint-endpoint" "restore-endpoint" "load-endpoint")))
      ;; CLI `--state-file` parity (`REQ-IDWR-101`)
      (check (proto-cli-router-canonical-flags)
             => '("--host" "--port" "--backends" "--router-policy-file" "--admin-token" "--state-file"))
      (check (+ (length (proto-cli-serve-flag-env-alist))
                (length (proto-cli-mesh-all-flags))
                (length (proto-cli-router-all-flags)))
             => 32)
      (check (str-contains? (proto-format-cli-router-usage) "--state-file") => #t)
      ;; 1:1 cross-parity against upstream `kontinuum-emmu-federated-reconciler.json` (ADR-0145)
      (let* ((fr  (read-json-file "server/http-plane/features/cluster-gateway/protocols/kontinuum-emmu-federated-reconciler.json"))
             (rts (hash-get fr "routes"))
             (ord (proto-protocol-bridge-routes))
             (prim-n (hash-get (proto-protocol-bridge-surface-summary) "primary_count"))
             (pfx-idx (route-index-of ord "/v1/protocols/")))
        (check (length rts) => 4)
        (check pfx-idx => prim-n)
        (for-each
          (lambda (spec)
            (let-values (((meth path) (split-method-path spec)))
              (let ((want-seal (if (string=? meth "POST") 'required-u32 'none))
                    (ridx (route-index-of ord path)))
                (check (and ridx (fx< ridx pfx-idx)) => #t)
                (check (proto-protocol-bridge-primary-route? meth path) => #t)
                (check (proto-protocol-bridge-route-lookup meth path #t) => want-seal)
                (check (proto-protocol-bridge-route-lookup meth path #f) => want-seal)
                ;; Pairwise disjoint path classification
                (check (proto-protocol-bridge-role-path? 'reconcile path) => #t)
                (check (proto-protocol-bridge-role-path? 'reconcile (string-append path "?t=1")) => #t)
                (check (proto-protocol-bridge-role-path? 'handoff path) => #f)
                (check (proto-protocol-bridge-role-path? 'quorum path) => #f)
                (check (proto-protocol-bridge-role-path? 'protocol path) => #f))))
          rts))
      ;; Verify EVERY exact route in the immutable 19-entry reconcile bridge belongs to 1 of 4 classes
      (for-each
        (lambda (e)
          (let ((p (.ref e 'path))
                (m (.ref e 'match)))
            (unless (string=? m "prefix-item")
              (let ((hits (+ (if (.call DistributedProtocolBridgeReconcileProfile. .role-path? 'handoff p) 1 0)
                             (if (.call DistributedProtocolBridgeReconcileProfile. .role-path? 'quorum p) 1 0)
                             (if (.call DistributedProtocolBridgeReconcileProfile. .role-path? 'reconcile p) 1 0)
                             (if (.call DistributedProtocolBridgeReconcileProfile. .role-path? 'protocol p) 1 0))))
                (check hits => 1)))))
        (.call DistributedProtocolBridgeReconcileProfile. .effective-routes))
      ;; Zero hardcoded reconcile/quorum/handoff/negotiate/load AST string literals across all 3 server files
      (for-each
        (lambda (sf)
          (check (sexp-file-has-string-prefix-literal? sf "/v1/protocols/reconcile/") => #f)
          (check (sexp-file-has-string-prefix-literal? sf "/v1/protocols/quorum/") => #f)
          (check (sexp-file-has-string-prefix-literal? sf "/v1/protocols/handoff/") => #f)
          (check (sexp-file-has-string-literal? sf "/v1/protocols/negotiate") => #f)
          (check (sexp-file-has-string-literal? sf "/v1/protocols/load") => #f))
        '("server/http-plane/features/microkernel-gateway/microkernel-serving.ss"
          "server/http-plane/features/microkernel-gateway/unified-http-listener.ss"
          "server/http-plane/emmu-unified-serving-plane.ss"))
      ;; Live Yuanxu Server topological closure includes `serving-manifest-proto`
      (let* ((libs (sexp-resolve-server-lib-order))
             (i-rc (and libs (list-index-of (lambda (s) (equal? s "profiles/inference/json-proto-codec")) libs)))
             (i-sm (and libs (list-index-of (lambda (s) (equal? s "runtime/residency/serving-manifest-proto")) libs))))
        (check (and i-rc i-sm (fx< i-rc i-sm)) => #t))
      ;; Live loopback TCP on unified serving listener for all 4 ADR-0145 reconcile routes + /v1/serving/protos
      (let* ((env  (%make-test-env))
             (wt   (new-async-microkernel-wave-table env))
             (mock-emmu (lambda (_m p _b)
                          (values 200 "application/json"
                                  (string-append "{\"ok\":true,\"path\":\"" p "\"}"))))
             (gw   (new-unified-serving-gateway wt emmu-dispatcher: mock-emmu))
             (lst  (start-unified-serving-http-listener! gw port: 0))
             (port (unified-serving-http-listener-port lst)))
        (try
          (let-values (((c _h b) (http-loopback-roundtrip port "GET" "/v1/protocols/reconcile/telemetry")))
            (check c => 200)
            (check (hash-get (parse-json-object b) "path") => "/v1/protocols/reconcile/telemetry"))
          (for-each
            (lambda (ep)
              (let-values (((c-ok _h1 _b1) (http-loopback-roundtrip port "POST" ep "{\"tenant_domain\":23}")))
                (check c-ok => 200))
              (let-values (((c-no _h2 _b2) (http-loopback-roundtrip port "POST" ep "{}")))
                (check c-no => 403)))
            '("/v1/protocols/reconcile/evacuate-batch"
              "/v1/protocols/reconcile/split-brain"
              "/v1/protocols/reconcile/stream-reattach"))
          (let-values (((c-bad _h _b) (http-loopback-roundtrip port "GET" "/v1/protocols/reconcile/a/b")))
            (check c-bad => 404))
          (let-values (((code _h body) (http-loopback-roundtrip port "GET" "/v1/serving/protos")))
            (check code => 200)
            (let* ((j  (parse-json-object body))
                   (pb (hash-get (hash-get j "protocol_bridge") "summary"))
                   (cr (hash-get (hash-get j "cluster_router") "summary")))
              (check (hash-get j "total_manifest_entries") => 64)
              (check (hash-get cr "manifest_entries") => 31)
              (check (hash-get cr "total_live_routes") => 32)
              (let ((epb (proto-protocol-bridge-surface-summary)))
                (check (hash-get pb "manifest_entries") => (hash-get epb "manifest_entries"))
                (check (hash-get pb "primary_count") => (hash-get epb "primary_count"))
                (check (hash-get pb "reconcile_count") => 4)
                (check (hash-get pb "order_constraint_count") => (hash-get epb "order_constraint_count")))
              (check (length (hash-get (hash-get (hash-get j "cli") "router") "flags")) => 6)))
          (finally
            (stop-unified-serving-http-listener! lst)))))

    (test-case "REQ-JPROTO-34..35: 58 canonical zero-digit JSON prototypes (0 orphans) & modularity gate"
      ;; S-exp import check: zero `:clan/poo/mop` across canonical lean codec & manifest modules
      (check (file-exists? "server/http-plane/features/cluster-gateway/protocol-json-proto.ss") => #f)
      (for-each
        (lambda (f) (check (sexp-file-imports-mop? f) => #f))
        '("profiles/inference/json-proto-codec.ss"
          "profiles/inference/spec-profile.ss"
          "profiles/inference/concurrency-core.ss"
          "runtime/residency/serving-manifest-proto.ss"
          "server/http-plane/features/cluster-gateway/cluster-router-epp.ss"))
      ;; Comment-invariant AST scan across all canonical owners (0 orphans)
      (let-values (((m-js p-js i-js all) (sexp-scan-canonical-json-protos)))
        (let* ((hyg         (audit-repo-modularity-hygiene))
               (on-disk     (hash-get hyg "on_disk_jsons"))
               (prof-rt     (hash-get hyg "prof_imp_rt"))
               (rt-srv      (hash-get hyg "rt_srv"))
               (exec-digits (hash-get hyg "exec_digits"))
               (json-digits (hash-get hyg "json_digits"))
               (top-srv-ss  (hash-get hyg "top_srv_ss"))
               (top-bin     (hash-get hyg "top_bin"))
               (exe-slots   (hash-get hyg "exe_slots"))
               (rtr-loc     (count-file-lines "server/http-plane/features/cluster-gateway/cluster-router-epp.ss"))
               (max-loc     (hash-get hyg "max_server_loc")))
          (check (>= (length m-js) 16) => #t)
          (check (length m-js) => (hash-get hyg "manifest_disk_jsons"))
          (check (length p-js) => 6)
          (check (length i-js) => 36)
          (check (length all) => on-disk)
          (for-each (lambda (f) (check (file-exists? f) => #t)) all)
          (displayln "ADR-0147-MODULARITY-GATE | canonical_jsons=" (length all) " | prof_imp_rt=" prof-rt
                     " | rt_srv=" rt-srv
                     " | exec_digits=" exec-digits
                     " | json_digits=" json-digits
                     " | top_srv_ss=" top-srv-ss
                     " | top_bin=" top-bin
                     " | exe_slots=" exe-slots
                     " | router_loc=" rtr-loc
                     " | max_server_loc=" max-loc)
          (check prof-rt => 0)
          (check rt-srv => 0)
          (check exec-digits => 0)
          (check json-digits => 0)
          (check top-srv-ss => 0)
          (check top-bin => 0)
          (check exe-slots => 1)
          (check (fx< rtr-loc 800) => #t)
          (check (fx< max-loc 800) => #t))))))
