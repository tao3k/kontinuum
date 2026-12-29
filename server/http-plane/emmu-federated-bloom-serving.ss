;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter:
;;;   Scheme-First Federated EMMU Merkle Prefix Bloom Inventory Gossip,
;;;   Zero-False-Negative Hot-Prefix Discovery & Bounded Read-Only Replica Prewarm.
;;;
;;; Synchronized with `docs/40-49-specs/48.01-distributed-federation-epp-and-cartridge-mesh.org`
;;; and `docs/30-39-architecture/31.01-six-layer-pure-scheme-and-poo-mop-foundation.org`.
;;;
;;; Exposes closed 4-route O(1) LUT `json-proto` Bloom inventory endpoints:
;;;   - `GET  /v1/protocols/inventory/telemetry`
;;;   - `POST /v1/protocols/inventory/gossip`
;;;   - `POST /v1/protocols/inventory/discover-peers`
;;;   - `POST /v1/protocols/inventory/prewarm`

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object object?)
        (only-in :tao3k/kontinuum/runtime/residency/serving-manifest-proto
                 proto-protocol-bridge-role-path?)
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory
        :tao3k/kontinuum/runtime/residency/topology-governor
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-codec
        :tao3k/kontinuum/runtime/emmu-kv/serving-lifecycle-governor
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        :tao3k/kontinuum/server/http-plane/emmu-distributed-protocol-serving
        :tao3k/kontinuum/server/http-plane/emmu-topology-governor-serving
        (only-in :tao3k/kontinuum/server/wire/route-contract
                 +rc-max-u32+ +rc-max-u64+ +rc-max-ts-ms+ +rc-max-port+
                 rc-opt-exact-int rc-any-invalid?)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-default-loopback-address))

(export EmmuFederatedBloomNodeBundle
        EmmuFederatedBloomNodeBundle?
        EmmuFederatedBloomNodeBundle-node-id
        EmmuFederatedBloomNodeBundle-topology-bundle
        EmmuFederatedBloomNodeBundle-mesh
        make-emmu-federated-bloom-node-bundle
        release-emmu-federated-bloom-node-bundle!
        make-emmu-federated-bloom-node-dispatcher
        reset-emmu-federated-bloom-serving!
        current-emmu-federated-bloom-mesh
        dispatch-emmu-federated-bloom-route
        fbi-route-admitted?
        EmmuFederatedBloomServingContract.
        emmu-federated-bloom-serving-sealed?)

(def *fbi-serving-cell* (create-serving-singleton-cell 'fbi-serving-state 3))

(def +fbi-routes-lut+
  (let ((ht (make-hash-table test: equal?)))
    (hash-put! ht (cons "GET"  "/v1/protocols/inventory/telemetry") 'telemetry)
    (hash-put! ht (cons "POST" "/v1/protocols/inventory/gossip") 'gossip)
    (hash-put! ht (cons "POST" "/v1/protocols/inventory/discover-peers") 'discover)
    (hash-put! ht (cons "POST" "/v1/protocols/inventory/prewarm") 'prewarm)
    ht))

(def (fbi-route-admitted? method path) => :boolean
  (and (string? method)
       (string? path)
       (and (hash-get +fbi-routes-lut+ (cons method path)) #t)))

(defstruct EmmuFederatedBloomNodeBundle
  (node-id
   topology-bundle
   mesh)
  transparent: #t)

(def (%fbi-json (ok? : :boolean) (code : :fixnum) ht)
  (hash-put! ht "ok" ok?)
  (values code "application/json" (tl-to-json ht)))

(def (%fbi-ensure-global-mesh!)
  (let ((cur (serving-cell-peek *fbi-serving-cell*)))
    (if (federated-bloom-inventory-mesh? cur)
      cur
      (let* ((br (current-emmu-distributed-protocol-bridge))
             (ac (current-emmu-audit-policy-controller))
             (nid (if (DistributedProtocolBridge? br)
                    (DistributedProtocolBridge-node-id br)
                    "kontinuum-emmu-node")))
        (serving-cell-get-or-init!
          *fbi-serving-cell*
          (lambda ()
            (make-federated-bloom-inventory-mesh
              nid
              cluster-id: "kontinuum-emmu-cluster"
              audit-controller: ac))
          valid?: federated-bloom-inventory-mesh?)))))

(def (current-emmu-federated-bloom-mesh)
  (%fbi-ensure-global-mesh!))

(def (reset-emmu-federated-bloom-serving!)
  (serving-cell-clear! *fbi-serving-cell* valid?: federated-bloom-inventory-mesh?))

(def (make-emmu-federated-bloom-node-bundle
       node-id
       checkpoint-dir
       cluster-id: (cluster-id "kontinuum-cluster")
       audit-ctrl: (audit-ctrl #f))
  (let* ((tb (make-emmu-topology-governor-node-bundle
               node-id checkpoint-dir
               cluster-id: cluster-id
               audit-ctrl: audit-ctrl))
         (mesh (make-federated-bloom-inventory-mesh
                 node-id
                 cluster-id: cluster-id
                 audit-controller: audit-ctrl)))
    (make-EmmuFederatedBloomNodeBundle node-id tb mesh)))

(def (release-emmu-federated-bloom-node-bundle! (bundle : EmmuFederatedBloomNodeBundle))
  (release-emmu-topology-governor-node-bundle!
    (EmmuFederatedBloomNodeBundle-topology-bundle bundle)))

(def (%fbi-str h key default)
  (let ((v (hash-get h key)))
    (if (string? v) v default)))

(def (%fbi-bool h key default)
  (let ((v (hash-get h key)))
    (if (boolean? v) v default)))

(def (%fbi-telemetry-hash mesh)
  (let* ((t (federated-bloom-mesh-telemetry mesh))
         (routes (emmu-distributed-control-routes-manifest)))
    (hash
      ("protocol_id" "kontinuum-emmu-federated-bloom-v1")
      ("node_id" (cdr (assq 'node-id t)))
      ("cluster_id" (cdr (assq 'cluster-id t)))
      ("capabilities_mask" (cdr (assq 'capabilities-mask t)))
      ("execution_engine" (cdr (assq 'execution-engine t)))
      ("new_c_files" (cdr (assq 'new-c-files t)))
      ("local_epoch" (cdr (assq 'local-epoch t)))
      ("local_prefix_count" (cdr (assq 'local-prefix-count t)))
      ("local_bloom_bits" (cdr (assq 'local-bloom-bits t)))
      ("local_bloom_hex" (cdr (assq 'local-bloom-hex t)))
      ("known_peers" (cdr (assq 'known-peers t)))
      ("gossip_accepted_count" (cdr (assq 'gossip-accepted-count t)))
      ("gossip_rejected_count" (cdr (assq 'gossip-rejected-count t)))
      ("discover_count" (cdr (assq 'discover-count t)))
      ("prewarm_admitted_count" (cdr (assq 'prewarm-admitted-count t)))
      ("prewarm_skipped_count" (cdr (assq 'prewarm-skipped-count t)))
      ("prewarm_rejected_count" (cdr (assq 'prewarm-rejected-count t)))
      ("prewarm_blocks_total" (cdr (assq 'prewarm-blocks-total t)))
      ("converged_control_route_count" (length routes))
      ("policy_bits" 0))))

(def (%fbi-broadcast-gossip mesh td ttl-ms sent-ms now-ms peers-list local-host local-port free-kv)
  (let* ((dig (federated-bloom-mesh-local-digest mesh td ttl-ms: ttl-ms sent-ms: sent-ms))
         (payload (tl-to-json
                    (hash
                      ("tenant_domain" td)
                      ("source_node_id" (cdr (assq 'node-id dig)))
                      ("source_host" local-host)
                      ("source_port" local-port)
                      ("inventory_epoch" (cdr (assq 'inventory-epoch dig)))
                      ("prefix_count" (cdr (assq 'prefix-count dig)))
                      ("ttl_ms" ttl-ms)
                      ("sent_ms" sent-ms)
                      ("now_ms" now-ms)
                      ("free_kv_blocks" free-kv)
                      ("bloom_hex" (cdr (assq 'bloom-hex dig)))
                      ("seal_hex" (cdr (assq 'seal-hex dig)))))))
    (map (lambda (p)
           (let* ((ph (if (hash-table? p) (%fbi-str p "host" (host-default-loopback-address)) (host-default-loopback-address)))
                  (pp (if (hash-table? p) (rc-opt-exact-int p "port" 0 0 +rc-max-port+) 'invalid))
                  (pid (if (hash-table? p) (%fbi-str p "node_id" "") "")))
             (if (or (eq? pp 'invalid) (<= pp 0))
               (hash ("node_id" pid) ("delivered" #f) ("http_status" 400))
               (let* ((resp (router-backend-http-request
                              `((host . ,ph) (port . ,pp))
                              "POST"
                              "/v1/protocols/inventory/gossip"
                              payload
                              ""))
                      (ok? (and (pair? resp) (let ((x (assoc 'ok resp))) (and x (cdr x)))))
                      (st  (if (pair? resp) (let ((x (assoc 'status resp))) (if x (cdr x) 500)) 500)))
                 (hash ("node_id" pid)
                       ("host" ph)
                       ("port" pp)
                       ("delivered" (and ok? (= st 200)))
                       ("http_status" st))))))
         peers-list)))

(def (%fbi-handle-gossip mesh body fw-fn)
  (let ((j (and (string? body) (tl-parse-json body))))
    (if (not (hash-table? j))
      (%fbi-json #f 400 (hash ("error" "invalid-json-body")))
      (let ((td (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+)))
        (cond
         ((eq? td 'invalid)
          (%fbi-json #f 403 (hash ("error" "zero-tenant-forbidden"))))
         ((and (procedure? fw-fn) (> td 0) (fw-fn td))
          (%fbi-json #f 403 (hash ("error" "tenant-quarantined") ("tenant_domain" td))))
         ((and (list? (hash-get j "broadcast_peers"))
               (pair? (hash-get j "broadcast_peers")))
          (if (<= td 0)
            (%fbi-json #f 403 (hash ("error" "zero-tenant-forbidden")))
            (let* ((ttl (rc-opt-exact-int j "ttl_ms" 30000 0 +rc-max-ts-ms+))
                   (sms (rc-opt-exact-int j "sent_ms" 1000 0 +rc-max-ts-ms+))
                   (nms (if (eq? sms 'invalid) 'invalid (rc-opt-exact-int j "now_ms" sms 0 +rc-max-ts-ms+)))
                   (lhost (%fbi-str j "source_host" (host-default-loopback-address)))
                   (lport (rc-opt-exact-int j "source_port" 0 0 +rc-max-port+))
                   (fkv (rc-opt-exact-int j "free_kv_blocks" 128 0 +rc-max-u32+)))
              (if (rc-any-invalid? (list ttl sms nms lport fkv))
                (%fbi-json #f 400 (hash ("error" "invalid-gossip-params")))
                (let* ((results (%fbi-broadcast-gossip
                                  mesh td ttl sms nms (hash-get j "broadcast_peers")
                                  lhost lport fkv)))
                  (let lp ((xs results) (ok-c 0) (tot 0))
                    (if (null? xs)
                      (%fbi-json #t 200
                        (hash ("mode" "broadcast")
                              ("tenant_domain" td)
                              ("source_node_id" (federated-bloom-mesh-node-id mesh))
                              ("delivered_count" ok-c)
                              ("total_targets" tot)
                              ("deliveries" results)))
                      (lp (cdr xs)
                          (if (hash-get (car xs) "delivered") (fx+ ok-c 1) ok-c)
                          (fx+ tot 1)))))))))
         (else
          (let* ((src (%fbi-str j "source_node_id" "peer-unknown"))
                 (shost (%fbi-str j "source_host" (host-default-loopback-address)))
                 (sport (rc-opt-exact-int j "source_port" 0 0 +rc-max-port+))
                 (ep (rc-opt-exact-int j "inventory_epoch" 0 0 +rc-max-ts-ms+))
                 (pc (rc-opt-exact-int j "prefix_count" 0 0 +rc-max-u32+))
                 (ttl (rc-opt-exact-int j "ttl_ms" 0 0 +rc-max-ts-ms+))
                 (sms (rc-opt-exact-int j "sent_ms" 0 0 +rc-max-ts-ms+))
                 (nms (if (eq? sms 'invalid) 'invalid (rc-opt-exact-int j "now_ms" sms 0 +rc-max-ts-ms+)))
                 (fkv (rc-opt-exact-int j "free_kv_blocks" 128 0 +rc-max-u32+)))
            (if (rc-any-invalid? (list sport ep pc ttl sms nms fkv))
              (%fbi-json #f 400 (hash ("error" "invalid-gossip-params")))
              (let* ((drn (%fbi-bool j "draining" #f))
                     (cir (%fbi-bool j "circuit_open" #f))
                     (bhex (%fbi-str j "bloom_hex" ""))
                     (shex (%fbi-str j "seal_hex" ""))
                     (res (federated-bloom-mesh-ingest-gossip!
                            mesh src td ep pc ttl sms nms bhex shex
                            host: shost port: sport free-kv-blocks: fkv
                            draining?: drn circuit-open?: cir))
                     (st (cdr (assq 'http-status res)))
                     (adm? (cdr (assq 'admitted res))))
                (%fbi-json adm? st
                  (hash ("mode" "ingest")
                        ("source_node_id" src)
                        ("tenant_domain" td)
                        ("status" (symbol->string (cdr (assq 'status res))))
                        ("admitted" adm?)
                        ("seal_verified" (cdr (assq 'seal-verified res)))
                        ("inventory_epoch" ep)
                        ("last_accepted_epoch" (cdr (assq 'last-accepted-epoch res)))
                        ("overlap_bits" (cdr (assq 'overlap-bits res)))
                        ("union_bits" (cdr (assq 'union-bits res)))
                        ("new_bits" (cdr (assq 'new-bits res)))
                        ("peer_count" (cdr (assq 'peer-count res)))
                        ("policy_bits" 0))))))))))))

(def (%fbi-handle-discover mesh body fw-fn)
  (let ((j (and (string? body) (tl-parse-json body))))
    (if (not (hash-table? j))
      (%fbi-json #f 400 (hash ("error" "invalid-json-body")))
      (let ((td (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+)))
        (cond
         ((or (eq? td 'invalid) (<= td 0))
          (%fbi-json #f 403 (hash ("error" "zero-tenant-forbidden"))))
         ((and (procedure? fw-fn) (fw-fn td))
          (%fbi-json #f 403 (hash ("error" "tenant-quarantined") ("tenant_domain" td))))
         (else
          (let ((hi (rc-opt-exact-int j "hash_hi" 0 0 +rc-max-u64+))
                (lo (rc-opt-exact-int j "hash_lo" 0 0 +rc-max-u64+)))
            (if (rc-any-invalid? (list hi lo))
              (%fbi-json #f 400 (hash ("error" "invalid-discover-params")))
              (let* ((qhex (let ((s (hash-get j "query_bloom_hex")))
                             (if (string? s) s #f)))
                     (res (federated-bloom-mesh-discover-peers
                            mesh td hi lo query-bloom-hex: qhex))
                     (peers-json
                       (map (lambda (p)
                              (hash ("node_id" (cdr (assq 'node-id p)))
                                    ("host" (cdr (assq 'host p)))
                                    ("port" (cdr (assq 'port p)))
                                    ("inventory_epoch" (cdr (assq 'inventory-epoch p)))
                                    ("bloom_hit" (cdr (assq 'bloom-hit p)))
                                    ("match_kind" (symbol->string (cdr (assq 'match-kind p))))
                                    ("overlap_bits" (cdr (assq 'overlap-bits p)))
                                    ("free_kv_blocks" (cdr (assq 'free-kv-blocks p)))
                                    ("draining" (cdr (assq 'draining p)))
                                    ("circuit_open" (cdr (assq 'circuit-open p)))))
                            (cdr (assq 'peers res)))))
                (%fbi-json #t 200
                  (hash ("tenant_domain" td)
                        ("hash_hi" hi)
                        ("hash_lo" lo)
                        ("matched_peer_count" (cdr (assq 'matched-peer-count res)))
                        ("total_tenant_peers" (cdr (assq 'total-tenant-peers res)))
                        ("peers" peers-json)
                        ("policy_bits" 0))))))))))))

(def (%fbi-handle-prewarm mesh body fw-fn)
  (let ((j (and (string? body) (tl-parse-json body))))
    (if (not (hash-table? j))
      (%fbi-json #f 400 (hash ("error" "invalid-json-body")))
      (let ((td (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+)))
        (cond
         ((eq? td 'invalid)
          (%fbi-json #f 403 (hash ("error" "zero-tenant-forbidden"))))
         ((and (procedure? fw-fn) (> td 0) (fw-fn td))
          (%fbi-json #f 403 (hash ("error" "tenant-quarantined") ("tenant_domain" td))))
         (else
          (let* ((tgt (%fbi-str j "target_node_id" (federated-bloom-mesh-node-id mesh)))
                 (hi (rc-opt-exact-int j "hash_hi" 0 0 +rc-max-u64+))
                 (lo (rc-opt-exact-int j "hash_lo" 0 0 +rc-max-u64+))
                 (hc (rc-opt-exact-int j "hit_count" 0 0 +rc-max-u32+))
                 (ht (rc-opt-exact-int j "hot_hit_threshold" 1 0 +rc-max-u32+))
                 (req (rc-opt-exact-int j "requested_blocks" 0 0 +rc-max-u32+))
                 (mxb (rc-opt-exact-int j "max_prewarm_blocks" 16 0 +rc-max-u32+))
                 (free (rc-opt-exact-int j "target_free_kv_blocks" 0 0 +rc-max-u32+))
                 (resv (rc-opt-exact-int j "min_reserve_kv_blocks" 0 0 +rc-max-u32+))
                 (tp (rc-opt-exact-int j "target_port" 0 0 +rc-max-port+)))
            (if (rc-any-invalid? (list hi lo hc ht req mxb free resv tp))
              (%fbi-json #f 400 (hash ("error" "invalid-prewarm-params")))
              (let* ((drn (%fbi-bool j "target_draining" #f))
                     (cir (%fbi-bool j "target_circuit_open" #f))
                     (ov-res (let ((v (hash-get j "bloom_already_resident")))
                               (if (boolean? v) v 'auto)))
                     (commit-local? (%fbi-bool j "commit_local" #f))
                     (exec-live? (%fbi-bool j "execute_live" #f))
                     (plan (federated-bloom-mesh-plan-prewarm!
                             mesh td tgt hi lo hc ht req mxb free resv
                             target-draining?: drn
                             target-circuit-open?: cir
                             override-already-resident?: ov-res))
                     (st (cdr (assq 'http-status plan)))
                     (adm? (cdr (assq 'admitted plan)))
                     (act (cdr (assq 'action plan)))
                     (blks (cdr (assq 'planned-blocks plan)))
                     (rem (cdr (assq 'remaining-free-blocks plan)))
                     (local-commit
                       (if (and commit-local? (eq? act 'prewarm) (> blks 0))
                         (federated-bloom-mesh-commit-replica-prefix! mesh td hi lo blks)
                         #f))
                     (live-res
                       (if (and exec-live? (eq? act 'prewarm) (> blks 0))
                         (let ((th (%fbi-str j "target_host" (host-default-loopback-address))))
                           (if (<= tp 0)
                             (hash ("live_executed" #f) ("error" "missing-target-port"))
                             (let* ((remote-payload
                                      (tl-to-json
                                        (hash ("tenant_domain" td)
                                              ("target_node_id" tgt)
                                              ("hash_hi" hi)
                                              ("hash_lo" lo)
                                              ("hit_count" hc)
                                              ("hot_hit_threshold" ht)
                                              ("requested_blocks" blks)
                                              ("max_prewarm_blocks" mxb)
                                              ("target_free_kv_blocks" free)
                                              ("min_reserve_kv_blocks" resv)
                                              ("bloom_already_resident" #f)
                                              ("commit_local" #t))))
                                    (resp (router-backend-http-request
                                            `((host . ,th) (port . ,tp))
                                            "POST"
                                            "/v1/protocols/inventory/prewarm"
                                            remote-payload
                                            ""))
                                    (rok? (and (pair? resp) (let ((x (assoc 'ok resp))) (and x (cdr x)))))
                                    (rst  (if (pair? resp) (let ((x (assoc 'status resp))) (if x (cdr x) 500)) 500))
                                    (rb   (if (pair? resp) (let ((x (assoc 'body resp))) (if x (cdr x) "")) ""))
                                    (rj   (and (string? rb) (tl-parse-json rb))))
                               (hash ("live_executed" (and rok? (= rst 200)))
                                     ("http_status" rst)
                                     ("target_host" th)
                                     ("target_port" tp)
                                     ("target_bloom_hex"
                                      (if (hash-table? rj) (or (hash-get rj "local_bloom_hex") "") ""))))))
                         #f)))
                (%fbi-json adm? st
                  (let ((h (hash ("target_node_id" tgt)
                                 ("tenant_domain" td)
                                 ("hash_hi" hi)
                                 ("hash_lo" lo)
                                 ("action" (symbol->string act))
                                 ("admitted" adm?)
                                 ("planned_blocks" blks)
                                 ("remaining_free_blocks" rem)
                                 ("bloom_already_resident" (cdr (assq 'bloom-already-resident plan)))
                                 ("policy_bits" 0))))
                    (when local-commit
                      (hash-put! h "committed_locally" #t)
                      (hash-put! h "local_epoch" (cdr (assq 'inventory-epoch local-commit)))
                      (hash-put! h "local_bloom_hex" (cdr (assq 'bloom-hex local-commit))))
                    (when live-res
                      (hash-put! h "live_prewarm" live-res))
                    h)))))))))))

(def (dispatch-emmu-federated-bloom-route
       method path body
       mesh: (mesh #f)
       firewall-quarantined?-fn: (fw-fn #f))
  (let ((route (and (string? method)
                    (string? path)
                    (hash-get +fbi-routes-lut+ (cons method path)))))
    (if (not route)
      (%fbi-json #f 404 (hash ("error" "inventory-route-not-found")
                              ("path" (if (string? path) path ""))))
      (let ((m (if (federated-bloom-inventory-mesh? mesh)
                 mesh
                 (%fbi-ensure-global-mesh!))))
        (case route
          ((telemetry) (%fbi-json #t 200 (%fbi-telemetry-hash m)))
          ((gossip)    (%fbi-handle-gossip m body fw-fn))
          ((discover)  (%fbi-handle-discover m body fw-fn))
          ((prewarm)   (%fbi-handle-prewarm m body fw-fn))
          (else (%fbi-json #f 404 (hash ("error" "inventory-route-not-found")
                                        ("path" path)))))))))

(def (make-emmu-federated-bloom-node-dispatcher
       (bundle : EmmuFederatedBloomNodeBundle)
       firewall-quarantined?-fn: (fw-fn #f))
  (let ((topo-disp (make-emmu-topology-governor-node-dispatcher
                     (EmmuFederatedBloomNodeBundle-topology-bundle bundle)
                     firewall-quarantined?-fn: fw-fn))
        (mesh (EmmuFederatedBloomNodeBundle-mesh bundle)))
    (lambda (method path body)
      (if (proto-protocol-bridge-role-path? 'inventory path)
        (dispatch-emmu-federated-bloom-route
          method path body mesh: mesh firewall-quarantined?-fn: fw-fn)
        (topo-disp method path body)))))

(.def (EmmuFederatedBloomServingContract. @ [])
  contract-name: 'emmu-federated-bloom-serving
  org-spec: "docs/40-49-specs/48.01-distributed-federation-epp-and-cartridge-mesh.org"
  route-count: 4
  route-admitted?: fbi-route-admitted?
  dispatch: dispatch-emmu-federated-bloom-route)

(force-object EmmuFederatedBloomServingContract.)

(def (emmu-federated-bloom-serving-sealed?) => :boolean
  (and (object? EmmuFederatedBloomServingContract.)
       (federated-bloom-inventory-sealed?)))
