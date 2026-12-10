;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 Modular Live IoC Serving Adapter for ADR-0139:
;;;   EMMU Unified Distributed json-proto Protocol Bridge, Cluster Cache-Affinity
;;;   Probe & Cloud Control-Plane Convergence.
;;;
;;; Reuses the canonical declarative `json-proto` protocol registry
;;; (`server/idwr-mesh/protocol-registry.ss`) and binds it directly to live
;;; EMMU Silicon controllers (`ADR-0132..0136`), exposing ONE unified cloud
;;; distributed protocol interface on `microkernel-serving.ss` / `unified-http-listener.ss`:
;;;   - `GET  /v1/protocols`              (unified json-proto discovery, 6+ profiles)
;;;   - `GET  /v1/protocols/telemetry`    (live distributed protocol bridge telemetry)
;;;   - `GET  /v1/protocols/{id}`         (single composed protocol descriptor)
;;;   - `POST /v1/protocols/load`         (tenant-sealed runtime json-proto extension load)
;;;   - `POST /v1/protocols/negotiate`    (Plane-1 fail-closed cap negotiation & dispatch)
;;;   - `POST /v1/routing/cache-affinity` (K8s GIE EPP / SGLang drain-aware affinity probe)

(import (only-in :std/sync/atomic
                 make-atomic-box atomic-box-ref atomic-box-set! memory-order)
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        :tao3k/kontinuum/runtime/emmu/durable-streaming-checkpoint
        :tao3k/kontinuum/runtime/emmu/graceful-drain-checkpoint
        :tao3k/kontinuum/runtime/emmu/observability-quota-drain
        :tao3k/kontinuum/runtime/emmu/audit-chain-policy-reload
        :tao3k/kontinuum/runtime/emmu/distributed-protocol-bridge
        :tao3k/kontinuum/server/idwr-mesh/protocol-registry
        :tao3k/kontinuum/server/http-plane/emmu-durable-checkpoint-serving
        :tao3k/kontinuum/server/http-plane/emmu-graceful-drain-serving
        :tao3k/kontinuum/server/http-plane/emmu-observability-quota-serving
        :tao3k/kontinuum/server/http-plane/emmu-audit-policy-serving
        (only-in :tao3k/kontinuum/server/http-plane/route-contract
                 +rc-max-u32+ +rc-max-ts-ms+ rc-opt-exact-int rc-any-invalid? rc-single-segment-tail)
        :tao3k/kontinuum/server/delta-strata/dag-sealing)

(export dispatch-emmu-distributed-protocol-route
        reset-emmu-distributed-protocol-serving!
        current-emmu-distributed-protocol-bridge
        current-emmu-protocol-registry)

(def *dpb-serving-mu* (make-mutex 'dpb-serving-state))
;; Immutable paired snapshot `(bridge . registry)` published atomically to
;; eliminate torn reads across concurrent reset and steady-state lookup.
(def *dpb-serving-pair-box* (make-atomic-box #f))

(def (%dpb-json (ok? : :boolean) (code : :fixnum) ht)
  (let ((cp (hash-copy ht)))
    (hash-put! cp "ok" ok?)
    (values code "application/json" (tl-to-json cp))))

(def (%json-str j k default)
  (let ((v (hash-get j k)))
    (if (string? v) v default)))

(def (%json-bool j k default)
  (if (hash-key? j k)
    (if (hash-get j k) #t #f)
    default))

(def (%json-op-sym j)
  (let ((v (%json-str j "operation" "")))
    (cond
     ((string=? v "checkpoint-telemetry") 'checkpoint-telemetry)
     ((string=? v "drain-handoff")        'drain-handoff)
     ((string=? v "quota-admit")          'quota-admit)
     ((string=? v "audit-verify")         'audit-verify)
     ((string=? v "policy-telemetry")     'policy-telemetry)
     ((string=? v "policy-reload")        'policy-reload)
     ((string=? v "session-register")     'session-register)
     (else                                'unknown))))

(def (%dpb-ensure-serving-pair!)
  (let ((cur (atomic-box-ref *dpb-serving-pair-box* (memory-order acquire))))
    (if (and (pair? cur) (DistributedProtocolBridge? (car cur)) (cdr cur))
      cur
      (with-owned-mutex-wait *dpb-serving-mu*
        (let ((cur2 (atomic-box-ref *dpb-serving-pair-box* (memory-order acquire))))
          (if (and (pair? cur2) (DistributedProtocolBridge? (car cur2)) (cdr cur2))
            cur2
            (let ((next (cons (make-distributed-protocol-bridge)
                              (make-protocol-registry))))
              (atomic-box-set! *dpb-serving-pair-box* next (memory-order release))
              next)))))))

(def (current-emmu-distributed-protocol-bridge)
  (car (%dpb-ensure-serving-pair!)))

(def (current-emmu-protocol-registry)
  (cdr (%dpb-ensure-serving-pair!)))

(def (reset-emmu-distributed-protocol-serving!
       node-id: (node-id "kontinuum-emmu-node")
       max-protocols: (max-protocols 64))
  (let ((next (cons (make-distributed-protocol-bridge node-id max-protocols: max-protocols)
                    (make-protocol-registry))))
    (with-owned-mutex-wait *dpb-serving-mu*
      (atomic-box-set! *dpb-serving-pair-box* next (memory-order release))
      (void))))

(def (%alist->json-hash al)
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (kv)
        (let ((k (if (symbol? (car kv)) (symbol->string (car kv)) (car kv)))
              (v (cdr kv)))
          (hash-put! ht k (if (symbol? v) (symbol->string v) v))))
      al)
    ht))

(def (%execute-unified-operation op tenant j br drain-coord quota-ctrl audit-ctrl)
  (cond
   ((eq? op 'checkpoint-telemetry)
    (let ((store (current-emmu-durable-checkpoint-store)))
      (if (DurableCheckpointStore? store)
        (%alist->json-hash (durable-checkpoint-store-telemetry store))
        (hash ("live_sessions" 0) ("store_active" #f)))))
   ((eq? op 'drain-handoff)
    (if (GracefulDrainCoordinator? drain-coord)
      (%alist->json-hash (graceful-drain-telemetry drain-coord))
      (hash ("drain_state" "inactive") ("lock_held" #f))))
   ((eq? op 'quota-admit)
    (let ((req-sess   (rc-opt-exact-int j "req_sessions" 1 0 +rc-max-ts-ms+))
          (req-bytes  (rc-opt-exact-int j "req_bytes" 1024 0 +rc-max-ts-ms+))
          (req-tokens (rc-opt-exact-int j "req_tokens" 32 0 +rc-max-ts-ms+)))
      (if (rc-any-invalid? (list req-sess req-bytes req-tokens))
        (hash ("admitted" #f) ("http_status" 400) ("error" "invalid-quota-params"))
        (let-values (((ok? code qinfo)
                      (admit-tenant-silicon-quota!
                        quota-ctrl drain-coord tenant req-sess req-bytes req-tokens)))
          (hash ("admitted" ok?)
                ("http_status" code)
                ("reason" (symbol->string (let ((p (assq 'reason qinfo))) (if p (cdr p) 'ok))))
                ("active_sessions" (let ((p (assq 'active-sessions qinfo))) (if p (cdr p) 0)))
                ("used_bytes" (let ((p (assq 'used-bytes qinfo))) (if p (cdr p) 0)))
                ("used_tokens" (let ((p (assq 'used-tokens qinfo))) (if p (cdr p) 0))))))))
   ((eq? op 'audit-verify)
    (let ((v (verify-emmu-audit-chain audit-ctrl)))
      (hash ("valid" (cdr (assq 'valid? v)))
            ("status" (symbol->string (cdr (assq 'status v))))
            ("http_status" (cdr (assq 'http-status v)))
            ("entries_verified" (cdr (assq 'entries-verified v)))
            ("tail_hash" (cdr (assq 'tail-hash v))))))
   ((eq? op 'policy-telemetry)
    (%alist->json-hash (audit-chain-policy-telemetry audit-ctrl)))
   ((eq? op 'policy-reload)
    (let ((new-ep  (rc-opt-exact-int j "policy_epoch" (+ (AuditChainPolicyController-policy-epoch audit-ctrl) 1) 0 +rc-max-ts-ms+))
          (msess   (rc-opt-exact-int j "max_sessions" (AuditChainPolicyController-max-sessions audit-ctrl) 0 +rc-max-ts-ms+))
          (mbytes  (rc-opt-exact-int j "max_bytes" (AuditChainPolicyController-max-bytes audit-ctrl) 0 +rc-max-ts-ms+))
          (mtoks   (rc-opt-exact-int j "max_tokens" (AuditChainPolicyController-max-tokens audit-ctrl) 0 +rc-max-ts-ms+))
          (maudit  (rc-opt-exact-int j "max_audit_bytes" (AuditChainPolicyController-max-audit-bytes audit-ctrl) 0 +rc-max-ts-ms+)))
      (if (rc-any-invalid? (list new-ep msess mbytes mtoks maudit))
        (hash ("applied" #f) ("http_status" 400) ("error" "invalid-policy-reload-params"))
        (let ((res (apply-emmu-policy-reload!
                     audit-ctrl tenant new-ep msess mbytes mtoks maudit
                     quota-ctrl: quota-ctrl)))
          (hash ("applied" (cdr (assq 'applied? res)))
                ("status" (symbol->string (cdr (assq 'status res))))
                ("http_status" (cdr (assq 'http-status res)))
                ("policy_epoch" (cdr (assq 'policy-epoch res)))
                ("max_sessions" (cdr (assq 'max-sessions res))))))))
   ((eq? op 'session-register)
    (let ((sid   (%json-str j "session_id" "sess-default"))
          (model (%json-str j "model" "generic-model"))
          (ck    (%json-str j "prompt_cache_key" ""))
          (ep    (rc-opt-exact-int j "checkpoint_epoch" 1 0 +rc-max-ts-ms+)))
      (if (eq? ep 'invalid)
        (hash ("registered" #f) ("http_status" 400) ("error" "invalid-session-register-params"))
        (let ((rec (distributed-protocol-bridge-register-session!
                     br sid tenant model prompt-cache-key: ck checkpoint-epoch: ep)))
          (if (not rec)
            (hash ("registered" #f) ("http_status" 409) ("error" "session-register-conflict"))
            (let ((fp (distributed-protocol-bridge-compute-fingerprint
                        tenant ep (AuditChainPolicyController-policy-epoch audit-ctrl) sid)))
              (hash ("registered" #t)
                    ("session_id" (DistributedSessionAffinity-session-id rec))
                    ("model_family" (DistributedSessionAffinity-model-family rec))
                    ("prompt_cache_key" (DistributedSessionAffinity-prompt-cache-key rec))
                    ("checkpoint_epoch" (DistributedSessionAffinity-checkpoint-epoch rec))
                    ("cluster_fingerprint" fp))))))))
   (else (hash ("error" "unsupported_operation")))))

(def (dispatch-emmu-distributed-protocol-route
       (method : :string)
       (path : :string)
       (body : :string)
       firewall-quarantined?-fn: (fw-quarantined? #f))
  (let ((br         (current-emmu-distributed-protocol-bridge))
        (reg        (current-emmu-protocol-registry))
        (drain-c    (current-emmu-graceful-drain-coordinator))
        (quota-c    (current-emmu-observability-quota-controller))
        (audit-c    (current-emmu-audit-policy-controller)))
    (cond
     ;; 1. Unified declarative json-proto protocol discovery
     ((and (string=? method "GET") (string=? path "/v1/protocols"))
      (let ((disc (protocol-registry-discovery-json reg)))
        (hash-put! disc "node_id" (DistributedProtocolBridge-node-id br))
        (hash-put! disc "hardware_dpb_caps" (distributed-protocol-bridge-caps))
        (%dpb-json #t 200 disc)))

     ;; 2. Distributed protocol bridge telemetry (strictly BEFORE /v1/protocols/{id})
     ((and (string=? method "GET") (string=? path "/v1/protocols/telemetry"))
      (let ((tel (%alist->json-hash (distributed-protocol-bridge-telemetry br))))
        (hash-put! tel "registry_version" (protocol-registry-version reg))
        (hash-put! tel "protocol_count" (length (protocol-registry-ids reg)))
        (%dpb-json #t 200 tel)))

     ;; 3. Single composed json-proto protocol item (strict single-segment tail, ADR-0169)
     ((and (string=? method "GET") (rc-single-segment-tail "/v1/protocols/" path))
      => (lambda (pid)
           (let ((item (protocol-registry-item-json reg pid)))
             (if item
               (%dpb-json #t 200 (hash ("protocol_id" pid)
                                       ("node_id" (DistributedProtocolBridge-node-id br))
                                       ("protocol" item)))
               (%dpb-json #f 404 (hash ("error" "protocol_not_found")
                                       ("protocol_id" pid)))))))

     ;; 4. Tenant-sealed runtime json-proto extension load with Plane-1 capacity/schema gate
     ((and (string=? method "POST") (string=? path "/v1/protocols/load"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
          (%dpb-json #f 400 (hash ("error" "invalid-json-body")))
          (let ((tenant (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+)))
            (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%dpb-json #f 403 (hash ("error" "invalid-tenant-domain"))))
             ((and (procedure? fw-quarantined?) (fw-quarantined? tenant))
              (%dpb-json #f 403 (hash ("error" "tenant-firewall-quarantined"))))
             (else
              (let* ((spec       (hash-get j "spec"))
                     (path-arg   (%json-str j "path" ""))
                     (cur-cnt    (length (protocol-registry-ids reg)))
                     (pid        (if (hash-table? spec) (%json-str spec "protocol-id" "") ""))
                     (ext        (if (hash-table? spec) (%json-str spec "extends" "") ""))
                     (id-ok?     (or (> (string-length path-arg) 0) (> (string-length pid) 0)))
                     (parent-ok? (or (> (string-length path-arg) 0)
                                     (= (string-length ext) 0)
                                     (and (protocol-registry-get reg ext) #t)))
                     (overwrite? (and (> (string-length pid) 0)
                                      (and (protocol-registry-get reg pid) #t)))
                     (schema-ok? (or (> (string-length path-arg) 0) (hash-table? spec)))
                     (gate       (distributed-protocol-bridge-validate-extension!
                                   br tenant schema-ok? id-ok? parent-ok? overwrite? cur-cnt
                                   protocol-id: pid audit-ctrl: audit-c)))
                (if (not (cdr (assq 'admitted? gate)))
                  (%dpb-json #f (cdr (assq 'http-status gate))
                    (hash ("error" (symbol->string (cdr (assq 'verdict gate))))
                          ("max_protocols" (cdr (assq 'max-protocols gate)))
                          ("audit_seq" (cdr (assq 'audit-seq gate)))
                          ("audit_hash" (cdr (assq 'audit-hash gate)))))
                  (let ((lres (if (> (string-length path-arg) 0)
                                (protocol-registry-load-json-file! reg path-arg)
                                (protocol-registry-load-json-datum! reg spec source: "unified-http"))))
                    (if (cdr (assq 'ok lres))
                      (%dpb-json #t 200
                        (hash ("protocol_id" (cdr (assq 'protocol-id lres)))
                              ("extends" (cdr (assq 'extends lres)))
                              ("registry_version" (cdr (assq 'registry-version lres)))
                              ("protocol" (cdr (assq 'proto-json lres)))
                              ("audit_seq" (cdr (assq 'audit-seq gate)))
                              ("audit_hash" (cdr (assq 'audit-hash gate)))))
                      (%dpb-json #f (cdr (assq 'status lres))
                        (hash ("error" (cdr (assq 'error lres)))
                              ("audit_seq" (cdr (assq 'audit-seq gate)))))))))))))))

     ;; 5. Tenant-sealed Plane-1 capability negotiation & unified cloud operation dispatch
     ((and (string=? method "POST") (string=? path "/v1/protocols/negotiate"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
          (%dpb-json #f 400 (hash ("error" "invalid-json-body")))
          (let ((tenant   (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+))
                (req-caps (rc-opt-exact-int j "required_caps" 0 0 +rc-max-ts-ms+)))
            (cond
             ((or (eq? tenant 'invalid) (<= tenant 0))
              (%dpb-json #f 403 (hash ("error" "invalid-tenant-domain"))))
             ((eq? req-caps 'invalid)
              (%dpb-json #f 400 (hash ("error" "invalid-negotiate-params"))))
             ((and (procedure? fw-quarantined?) (fw-quarantined? tenant))
              (%dpb-json #f 403 (hash ("error" "tenant-firewall-quarantined"))))
             (else
              (let* ((pid        (%json-str j "protocol_id" "kontinuum-emmu-silicon-control-v1"))
                     (proto-obj  (protocol-registry-get reg pid))
                     (op         (%json-op-sym j))
                     (neg        (distributed-protocol-bridge-negotiate!
                                   br tenant (and proto-obj #t) op
                                   required-caps: req-caps
                                   drain-coord: drain-c
                                   quota-ctrl: quota-c
                                   audit-ctrl: audit-c))
                     (admitted?  (cdr (assq 'admitted? neg)))
                     (http-st    (cdr (assq 'http-status neg))))
                (if (not admitted?)
                  (%dpb-json #f http-st
                    (hash ("protocol_id" pid)
                          ("verdict" (symbol->string (cdr (assq 'verdict neg))))
                          ("granted_caps" (cdr (assq 'granted-caps neg)))
                          ("missing_caps" (cdr (assq 'missing-caps neg)))
                          ("node_caps" (cdr (assq 'node-caps neg)))
                          ("node_id" (cdr (assq 'node-id neg)))
                          ("audit_seq" (cdr (assq 'audit-seq neg)))
                          ("audit_hash" (cdr (assq 'audit-hash neg)))))
                  (let* ((op-res (%execute-unified-operation op tenant j br drain-c quota-c audit-c))
                         (eff-st (if (and (hash-table? op-res) (hash-key? op-res "http_status"))
                                   (hash-get op-res "http_status")
                                   200)))
                    (%dpb-json (= eff-st 200) eff-st
                      (hash ("protocol_id" pid)
                            ("operation" (symbol->string op))
                            ("verdict" "admitted")
                            ("granted_caps" (cdr (assq 'granted-caps neg)))
                            ("node_caps" (cdr (assq 'node-caps neg)))
                            ("node_id" (cdr (assq 'node-id neg)))
                            ("audit_seq" (cdr (assq 'audit-seq neg)))
                            ("audit_hash" (cdr (assq 'audit-hash neg)))
                            ("result" op-res))))))))))))

     ;; 6. K8s GIE EPP / SGLang / cluster-router-epp.ss compatible EMMU cache-affinity probe
     ((and (string=? method "POST") (string=? path "/v1/routing/cache-affinity"))
      (let ((j (tl-parse-json body)))
        (if (not (hash-table? j))
          (%dpb-json #f 400 (hash ("error" "invalid-json-body")))
          (let ((tenant (rc-opt-exact-int j "tenant_domain" 0 0 +rc-max-u32+)))
            (if (or (eq? tenant 'invalid) (<= tenant 0))
              (%dpb-json #f 403 (hash ("error" "invalid-tenant-domain")))
              (let* ((model     (%json-str j "model" "generic-model"))
                     (sid       (let ((s1 (%json-str j "session_id" "")))
                                  (if (> (string-length s1) 0) s1 (%json-str j "previous_response_id" ""))))
                     (ck        (%json-str j "prompt_cache_key" ""))
                     (xm-ok?    (%json-bool j "cross_model_bridge" #t))
                     (pr        (distributed-protocol-bridge-probe-affinity!
                                  br tenant model
                                  session-id: sid
                                  prompt-cache-key: ck
                                  cross-model-bridge-enabled?: xm-ok?
                                  drain-coord: drain-c
                                  quota-ctrl: quota-c
                                  audit-ctrl: audit-c)))
                (%dpb-json #t (cdr (assq 'http-status pr))
                  (hash ("protocol_id" "kontinuum-emmu-silicon-control-v1")
                        ("cache_engine" "emmu-cache")
                        ("hardware_dpb_caps" (distributed-protocol-bridge-caps))
                        ("node_id" (cdr (assq 'node-id pr)))
                        ("model" model)
                        ("model_family" (cdr (assq 'model-family pr)))
                        ("resident" (cdr (assq 'resident? pr)))
                        ("is_sleeping" (cdr (assq 'is-sleeping? pr)))
                        ("locality" (cdr (assq 'locality-wire pr)))
                        ("affinity_score" (cdr (assq 'affinity-score pr)))
                        ("score_milli" (cdr (assq 'score-milli pr)))
                        ("recommended_action" (cdr (assq 'action-wire pr)))
                        ("cache_affinity_key" (cdr (assq 'cache-affinity-key pr)))
                        ("cluster_fingerprint" (cdr (assq 'cluster-fingerprint pr)))
                        ("active_inflight" (cdr (assq 'active-inflight pr)))
                        ("checkpoint_epoch" (cdr (assq 'checkpoint-epoch pr)))
                        ("policy_epoch" (cdr (assq 'policy-epoch pr)))
                        ("audit_chain_seq" (cdr (assq 'audit-chain-seq pr)))))))))))

     (else #f))))
