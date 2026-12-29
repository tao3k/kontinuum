;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   StateHandoffRoutes
;;;
;;; HTTP route handlers for the Unified Cluster Interface and Cross-Node EMMU
;;; State Handoff surface:
;;;   - `GET  /v1/cluster/interface`
;;;   - `GET  /v1/cluster/state/inventory`
;;;   - `POST /v1/cluster/state/export`
;;;   - `POST /v1/cluster/state/import`
;;;   - `POST /v1/cluster/state/evict`
;;;   - `POST /admin/cluster/state-handoff/load`
;;; All concurrency is delegated to native `:std/sync/*` in `state-handoff-state`.
;;; ZERO raw `mutex-lock!`, ZERO C/FFI, ZERO `Any`.

(export state-handoff-unified-interface-json
        state-handoff-try-http-route!)

(import (only-in :clan/poo/object .o .@ .ref)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/state-handoff-state
        :std/sync/atomic)

(declare (block) (standard-bindings) (extended-bindings))

(def (state-handoff-unified-interface-json gw reg)
  (let* ((hproto  (gateway-state-handoff-proto gw))
         (rpolicy (cluster-router-policy-default))
         (iface   (proto-compose
                    (.o role:          "serving-node"
                        router-policy: rpolicy
                        state-handoff: hproto)
                    ClusterInterfaceBase.))
         (out     (proto->json-hash ClusterInterfaceContract iface)))
    (hash-put! out "ok" #t)
    (hash-put! out "node_id" (state-handoff-node-id gw))
    (hash-put! out "serving_protocols" ((.@ (.@ IdwrMeshGatewayFeatures. protocol-registry) protocol-registry-discovery-json) reg))
    (hash-put! out "endpoints" (state-handoff-unified-endpoints-hash hproto rpolicy))
    out))

(def (%handle-state-inventory gw rl)
  (let* ((nid (state-handoff-node-id gw))
         (ec  (.@ gw emmu-cache))
         (ps  (if ec ((.@ (.@ IdwrMeshGatewayFeatures. mesh-emmu-cache) pack-stats-alist) ec) '()))
         (gen (state-handoff-alist-ref ps 'generation 0)))
    (let-values (((items sleeping total-stored truncated?)
                  (state-handoff-store-inventory-snapshot gw gen)))
      (audit-trail-record-event! gw "state_handoff_inventory" 200 rl "cluster-handoff" 0
                                 (number->string (length items)))
      (list "200 OK"
            (list->hash-table
              `(("ok"           . #t)
                ("cache_engine" . "emmu-cache")
                ("node_id"      . ,nid)
                ("is_sleeping"  . ,sleeping)
                ("count"        . ,(length items))
                ("total_stored" . ,total-stored)
                ("truncated"    . ,truncated?)
                ("items"        . ,items)))
            '()))))

(def (%handle-state-export! gw rl body)
  (let* ((hproto (gateway-state-handoff-proto gw))
         (max-b  (min (.ref hproto 'max-envelope-bytes) +state-handoff-default-max-control-bytes+)))
    (if (not (state-handoff-body-within-limit? body max-b))
      (begin
        (state-handoff-record-firewall-reject! gw)
        (list "400 Bad Request"
              (list->hash-table '(("ok" . #f) ("error" . "export_request_exceeds_max_bytes")))
              '()))
      (let* ((obj     (http-json-parse body))
             (rid     (http-json-extract-str obj "response_id" ""))
             (exp-dom (http-json-extract-int obj "expected_tenant_domain" 0)))
        (cond
         ((= (string-length rid) 0)
          (state-handoff-record-firewall-reject! gw)
          (list "400 Bad Request"
                (list->hash-table '(("ok" . #f) ("error" . "missing_response_id")))
                '()))
         ((not (state-handoff-response-id-safe? rid))
          (state-handoff-record-firewall-reject! gw)
          (list "400 Bad Request"
                (list->hash-table '(("ok" . #f) ("error" . "unsafe_response_id")))
                '()))
         (else
          (let-values (((sleeping rec) (state-handoff-store-export-lookup gw rid)))
            (cond
             ((and sleeping (not (.ref hproto 'allow-export-while-sleeping)))
              (list "503 Service Unavailable"
                    (list->hash-table '(("ok" . #f) ("error" . "export_disabled_while_sleeping")))
                    '()))
             ((or (not rec)
                  (not (fixnum? exp-dom))
                  (fx< exp-dom 0)
                  (and (fx> exp-dom 0)
                       (.ref hproto 'strict-tenant-domain-match)
                       (not (= (state-handoff-alist-ref rec 'tenant-domain -1) exp-dom))))
              (list "404 Not Found"
                    (list->hash-table '(("ok" . #f) ("error" . "response_not_found_for_handoff")))
                    '()))
             (else
              (let* ((dom (state-handoff-alist-ref rec 'tenant-domain 1001))
                     (sid (state-handoff-alist-ref rec 'session-id rid))
                     (nid (state-handoff-node-id gw)))
                (let-values (((gen fp) (state-handoff-cluster-fingerprint gw dom sid)))
                  (let* ((env  (list->hash-table
                                 `(("schema_version"       . ,(.ref hproto 'schema-version))
                                   ("handoff_id"           . ,(.ref hproto 'handoff-id))
                                   ("transport_mode"       . ,(.ref hproto 'transport-mode))
                                   ("cache_engine"         . "emmu-cache")
                                   ("source_node_id"       . ,nid)
                                   ("source_sleeping"      . ,sleeping)
                                   ("response_id"          . ,rid)
                                   ("tenant_domain"        . ,dom)
                                   ("model"                . ,(state-handoff-alist-ref rec 'model ((.@ (.@ IdwrMeshGatewayFeatures. governed-reload) default-model-id) "")))
                                   ("session_id"           . ,sid)
                                   ("prompt_cache_key"     . ,(state-handoff-alist-ref rec 'prompt-cache-key ""))
                                   ("previous_response_id" . ,(state-handoff-alist-ref rec 'previous-response-id ""))
                                   ("prompt_text"          . ,(state-handoff-alist-ref rec 'prompt-text ""))
                                   ("output_text"          . ,(state-handoff-alist-ref rec 'output-text ""))
                                   ("input_tokens"         . ,(state-handoff-alist-ref rec 'input-tokens 1))
                                   ("output_tokens"        . ,(state-handoff-alist-ref rec 'output-tokens 1))
                                   ("cached_tokens"        . ,(state-handoff-alist-ref rec 'cached-tokens 0))
                                   ("created_at"           . ,(state-handoff-alist-ref rec 'created-at 0))
                                   ("pack_generation"      . ,gen)
                                   ("cluster_fingerprint"  . ,fp))))
                         (seal (state-handoff-envelope-sha256 env)))
                    (hash-put! env "envelope_sha256" seal)
                    (state-handoff-record-export! gw)
                    (audit-trail-record-event! gw "state_handoff_export" 200 rl "cluster-handoff" dom rid)
                    (list "200 OK"
                          (list->hash-table
                            `(("ok"              . #t)
                              ("cache_engine"    . "emmu-cache")
                              ("source_node_id"  . ,nid)
                              ("source_sleeping" . ,sleeping)
                              ("envelope_sha256" . ,seal)
                              ("envelope"        . ,env)))
                          `((,(.ref hproto 'source-node-header)   . ,nid)
                            (,(.ref hproto 'envelope-seal-header) . ,seal)))))))))))))))

(def (%handle-state-import! gw rl body)
  (let* ((hproto (gateway-state-handoff-proto gw))
         (max-b  (.ref hproto 'max-envelope-bytes)))
    (if (not (state-handoff-body-within-limit? body max-b))
      (begin
        (state-handoff-record-firewall-reject! gw)
        (list "400 Bad Request"
              (list->hash-table '(("ok" . #f) ("error" . "envelope_exceeds_max_bytes")))
              '()))
      (let* ((obj  (http-json-parse body))
             (env  (let ((sub (and (hash-table? obj) (hash-get obj "envelope"))))
                     (if (hash-table? sub) sub obj)))
             (rid  (http-json-extract-str env "response_id" ""))
             (dom  (http-json-extract-int env "tenant_domain" 0))
             (eng  (http-json-extract-str env "cache_engine" ""))
             (src  (http-json-extract-str env "source_node_id" ""))
             (seal (http-json-extract-str env "envelope_sha256" "")))
        (cond
         ((or (not (state-handoff-response-id-safe? rid))
              (<= dom 0)
              (not (string=? eng "emmu-cache"))
              (not (state-handoff-header-value-safe? src)))
          (state-handoff-record-firewall-reject! gw)
          (list "400 Bad Request"
                (list->hash-table '(("ok" . #f) ("error" . "invalid_handoff_envelope")))
                '()))
         ((not (state-handoff-seal-valid? env seal))
          (state-handoff-record-tamper-reject! gw)
          (audit-trail-record-event! gw "state_handoff_tamper_409" 409 rl "cluster-handoff" dom rid)
          (list "409 Conflict"
                (list->hash-table
                  `(("ok"          . #f)
                    ("error"       . "envelope_sha256_mismatch")
                    ("response_id" . ,rid)))
                '()))
         (else
          (let* ((rec `((id                   . ,rid)
                        (model                . ,(http-json-extract-str env "model" ((.@ (.@ IdwrMeshGatewayFeatures. governed-reload) default-model-id) "")))
                        (session-id           . ,(http-json-extract-str env "session_id" rid))
                        (tenant-domain        . ,dom)
                        (prompt-text          . ,(http-json-extract-str env "prompt_text" ""))
                        (prompt-cache-key     . ,(http-json-extract-str env "prompt_cache_key" ""))
                        (previous-response-id . ,(http-json-extract-str env "previous_response_id" ""))
                        (output-text          . ,(http-json-extract-str env "output_text" ""))
                        (input-tokens         . ,(max 1 (http-json-extract-int env "input_tokens" 1)))
                        (output-tokens        . ,(max 1 (http-json-extract-int env "output_tokens" 1)))
                        (cached-tokens        . ,(max 0 (http-json-extract-int env "cached_tokens" 0)))
                        (created-at           . ,(http-json-extract-int env "created_at" 0))
                        (migrated-from        . ,src)
                        (children-box         . ,(make-atomic-box 0))))
                 (status (state-handoff-store-import! gw rid dom rec)))
            (cond
             ((eq? status 'invalid-tenant-domain)
              (list "400 Bad Request"
                    (list->hash-table '(("ok" . #f) ("error" . "invalid_handoff_envelope")))
                    '()))
             ((eq? status 'tenant-conflict)
              (audit-trail-record-event! gw "state_handoff_tenant_conflict_409" 409 rl "cluster-handoff" dom rid)
              (list "409 Conflict"
                    (list->hash-table
                      `(("ok"          . #f)
                        ("error"       . "tenant_domain_conflict")
                        ("response_id" . ,rid)))
                    '()))
             (else
              (audit-trail-record-event! gw "state_handoff_import" 200 rl "cluster-handoff" dom rid)
              (list "200 OK"
                    (list->hash-table
                      `(("ok"              . #t)
                        ("migrated"        . #t)
                        ("reimported"      . ,(eq? status 'reimported))
                        ("cache_engine"    . "emmu-cache")
                        ("response_id"     . ,rid)
                        ("tenant_domain"   . ,dom)
                        ("source_node_id"  . ,src)
                        ("target_node_id"  . ,(state-handoff-node-id gw))
                        ("envelope_sha256" . ,seal)))
                    `((,(.ref hproto 'state-migrated-header) . "true")
                      (,(.ref hproto 'source-node-header)    . ,src)
                      (,(.ref hproto 'envelope-seal-header)  . ,seal))))))))))))

(def (%handle-state-evict! gw rl body)
  (if (not (state-handoff-body-within-limit? body +state-handoff-default-max-control-bytes+))
    (begin
      (state-handoff-record-firewall-reject! gw)
      (list "400 Bad Request"
            (list->hash-table '(("ok" . #f) ("error" . "evict_request_exceeds_max_bytes")))
            '()))
    (let* ((obj     (http-json-parse body))
           (rid     (http-json-extract-str obj "response_id" ""))
           (exp-dom (http-json-extract-int obj "expected_tenant_domain" 0)))
      (cond
       ((= (string-length rid) 0)
        (state-handoff-record-firewall-reject! gw)
        (list "400 Bad Request"
              (list->hash-table '(("ok" . #f) ("error" . "missing_response_id")))
              '()))
       ((not (state-handoff-response-id-safe? rid))
        (state-handoff-record-firewall-reject! gw)
        (list "400 Bad Request"
              (list->hash-table '(("ok" . #f) ("error" . "unsafe_response_id")))
              '()))
       (else
        (let ((status (state-handoff-store-evict! gw rid exp-dom)))
          (cond
           ((eq? status 'not-found)
            (list "404 Not Found"
                  (list->hash-table '(("ok" . #f) ("error" . "response_not_found")))
                  '()))
           ((eq? status 'tenant-mismatch)
            (audit-trail-record-event! gw "state_handoff_evict_404" 404 rl "cluster-handoff" exp-dom rid)
            (list "404 Not Found"
                  (list->hash-table '(("ok" . #f) ("error" . "response_not_found")))
                  '()))
           (else
            (audit-trail-record-event! gw "state_handoff_evict" 200 rl "cluster-handoff" exp-dom rid)
            (list "200 OK"
                  (list->hash-table
                    `(("ok"           . #t)
                      ("evicted"      . #t)
                      ("cache_engine" . "emmu-cache")
                      ("node_id"      . ,(state-handoff-node-id gw))
                      ("response_id"  . ,rid)))
                  '())))))))))

(def (%handle-admin-handoff-load! gw rl body)
  (if (not (state-handoff-body-within-limit? body +state-handoff-default-max-control-bytes+))
    (begin
      (state-handoff-record-firewall-reject! gw)
      (list "400 Bad Request"
            (list->hash-table '(("ok" . #f) ("error" . "handoff_load_exceeds_max_bytes")))
            '()))
    (let* ((base (gateway-state-handoff-proto gw))
           (obj  (http-json-parse body))
           (path (http-json-extract-str obj "path" ""))
           (spec (and (hash-table? obj) (hash-get obj "spec"))))
      (if (and (> (string-length path) 0)
               (not (state-handoff-admin-path-safe? path)))
        (begin
          (state-handoff-record-firewall-reject! gw)
          (audit-trail-record-event! gw "state_handoff_load_400" 400 rl "admin-http" 0
                                     "unsafe_handoff_policy_path")
          (list "400 Bad Request"
                (list->hash-table '(("ok" . #f) ("error" . "unsafe_handoff_policy_path")))
                '()))
        (let ((res (with-exception-catcher
                     (lambda (e)
                       `((ok . #f) (error . ,(with-output-to-string (lambda () (display e))))))
                     (lambda ()
                       (let* ((nxt (cond
                                    ((> (string-length path) 0)
                                     (state-handoff-proto-load-file path base))
                                    ((hash-table? spec)
                                     (state-handoff-proto-load-datum spec base source: "admin-http"))
                                    (else (error "missing_path_or_spec"))))
                              (epoch (state-handoff-install-proto! gw nxt)))
                         `((ok . #t) (proto . ,nxt) (epoch . ,epoch)))))))
          (if (state-handoff-alist-ref res 'ok #f)
            (let ((nxt   (state-handoff-alist-ref res 'proto base))
                  (epoch (state-handoff-alist-ref res 'epoch 1)))
              (audit-trail-record-event! gw "state_handoff_load" 200 rl "admin-http" 0
                                         (.ref nxt 'handoff-id))
              (list "200 OK"
                    (list->hash-table
                      `(("ok"            . #t)
                        ("cache_engine"  . "emmu-cache")
                        ("handoff_id"    . ,(.ref nxt 'handoff-id))
                        ("proto_epoch"   . ,epoch)
                        ("state_handoff" . ,(state-handoff-proto->json nxt))))
                    '()))
            (begin
              (audit-trail-record-event! gw "state_handoff_load_400" 400 rl "admin-http" 0
                                         (state-handoff-alist-ref res 'error "invalid_handoff_proto"))
              (list "400 Bad Request"
                    (list->hash-table
                      `(("ok"    . #f)
                        ("error" . ,(state-handoff-alist-ref res 'error "invalid_handoff_proto"))))
                    '()))))))))

(def (state-handoff-try-http-route! gw reg rl path body)
  (let ((get?  (string-prefix? "GET " rl))
        (post? (string-prefix? "POST " rl)))
    (cond
     ((and get? (string=? path "/v1/cluster/interface"))
      (list "200 OK" (state-handoff-unified-interface-json gw reg) '()))
     ((and get? (string=? path "/v1/cluster/state/inventory"))
      (%handle-state-inventory gw rl))
     ((and post? (string=? path "/v1/cluster/state/export"))
      (%handle-state-export! gw rl body))
     ((and post? (string=? path "/v1/cluster/state/import"))
      (%handle-state-import! gw rl body))
     ((and post? (string=? path "/v1/cluster/state/evict"))
      (%handle-state-evict! gw rl body))
     ((and post? (string=? path "/admin/cluster/state-handoff/load"))
      (%handle-admin-handoff-load! gw rl body))
     (else #f))))
