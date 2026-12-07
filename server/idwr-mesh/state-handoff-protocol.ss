;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: Unified JSON-Proto Cluster Interface & Cross-Node EMMU
;;; Spectral State Handoff Protocol (Mooncake / SGLang Disaggregated / K8s GIE
;;; EPP Aligned; `server/idwr-mesh/state-handoff-protocol.ss`, `REQ-IDWR-96`,
;;; 275-Mutant / 43rd SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).
;;;
;;; Unifies Serving Protocols (`protocol-registry.ss`), EPP Cluster Router
;;; Policy (`cluster-router-policy.ss`), and Cross-Node EMMU Spectral State
;;; Handoff (`protocols/mooncake-state-handoff.json`) under ONE composable
;;; `json-proto` interface (`ClusterInterfaceContract` / `GET /v1/cluster/interface`),
;;; plus SHA-256-sealed, secret-free `POST /v1/cluster/state/export` (works even
;;; while a node is in vLLM `/sleep` mode) and `POST /v1/cluster/state/import`.

(export MeshStateHandoffProtocol.
        StateHandoffContract
        StateHandoffBase.
        MooncakeStateHandoff.
        ClusterInterfaceContract
        ClusterInterfaceBase.
        state-handoff-proto-default
        state-handoff-proto-load-file
        state-handoff-proto-load-datum
        state-handoff-proto->json
        gateway-state-handoff-proto
        state-handoff-envelope-sha256
        state-handoff-unified-interface-json
        state-handoff-router-interface-json
        state-handoff-try-http-route!
        state-handoff-unified-proto-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@ .ref)
        :tao3k/kontinuum/csrc/ffi-idwr-emmu
        :tao3k/kontinuum/server/idwr-mesh/mesh-emmu-cache
        :tao3k/kontinuum/server/idwr-mesh/mesh-http-router
        :tao3k/kontinuum/server/idwr-mesh/protocol-json-proto
        :tao3k/kontinuum/server/idwr-mesh/protocol-registry
        :tao3k/kontinuum/server/idwr-mesh/cluster-router-policy
        :tao3k/kontinuum/server/idwr-mesh/packstore-ratelimit-audit)

(.def (MeshStateHandoffProtocol. self)
  cache-engine: 'emmu-cache
  role:         'unified-json-proto-interface-and-state-handoff)

(def (%aref a k dflt)
  (let ((p (assoc k a))) (if p (cdr p) dflt)))

(def TransportModeType
  (Union (Exactly "packstore-spectral-envelope")
         (Exactly "packstore-rdma-envelope")))

(def ClusterRoleType
  (Union (Exactly "serving-node")
         (Exactly "cluster-router-epp")))

(def StateHandoffContract
  (Record
    schema-version:                [String            default: "1.0"]
    handoff-id:                    [String            default: "mooncake-emmu-state-handoff-v1"]
    extends:                       [String            default: "kontinuum-emmu-v1"]
    transport-mode:                [TransportModeType default: "packstore-spectral-envelope"]
    export-endpoint:               [String            default: "/v1/cluster/state/export"]
    import-endpoint:               [String            default: "/v1/cluster/state/import"]
    interface-endpoint:            [String            default: "/v1/cluster/interface"]
    state-migrated-header:         [String            default: "X-EMMU-State-Migrated"]
    source-node-header:            [String            default: "X-EMMU-Source-Node-ID"]
    envelope-seal-header:          [String            default: "X-EMMU-Envelope-SHA256"]
    require-envelope-seal:         [(Exactly #t)      default: #t]
    allow-export-while-sleeping:   [Bool              default: #t]
    allow-cross-model-rehydrate:   [Bool              default: #t]
    strict-tenant-domain-match:    [(Exactly #t)      default: #t]
    strip-credentials-and-secrets: [(Exactly #t)      default: #t]
    max-envelope-bytes:            [Integer           default: 65536]
    emmu-native-only:              [(Exactly #t)      default: #t]))

(.def (StateHandoffBase. self)
  schema-version:                "1.0"
  handoff-id:                    "mooncake-emmu-state-handoff-base"
  extends:                       "kontinuum-emmu-v1"
  transport-mode:                "packstore-spectral-envelope"
  export-endpoint:               "/v1/cluster/state/export"
  import-endpoint:               "/v1/cluster/state/import"
  interface-endpoint:            "/v1/cluster/interface"
  state-migrated-header:         "X-EMMU-State-Migrated"
  source-node-header:            "X-EMMU-Source-Node-ID"
  envelope-seal-header:          "X-EMMU-Envelope-SHA256"
  require-envelope-seal:         #t
  allow-export-while-sleeping:   #t
  allow-cross-model-rehydrate:   #t
  strict-tenant-domain-match:    #t
  strip-credentials-and-secrets: #t
  max-envelope-bytes:            65536
  emmu-native-only:              #t)

(def MooncakeStateHandoff.
  (proto-compose
    (json-proto StateHandoffContract "./protocols/mooncake-state-handoff.json")
    StateHandoffBase.))

;; Nested-record unified cluster interface contract aligning Serving Protocols,
;; Cluster Router Policy, and Mooncake EMMU State Handoff under ONE `json-proto`.
(def ClusterInterfaceContract
  (Record
    schema-version:   [String                      default: "1.0"]
    interface-id:     [String                      default: "kontinuum-unified-cluster-interface-v1"]
    role:             [ClusterRoleType             default: "serving-node"]
    cache-engine:     [(Exactly "emmu-cache")      default: "emmu-cache"]
    emmu-native-only: [(Exactly #t)                default: #t]
    router-policy:    [ClusterRouterPolicyContract default: ClusterRouterPolicyBase.]
    state-handoff:    [StateHandoffContract        default: StateHandoffBase.]))

(.def (ClusterInterfaceBase. self)
  schema-version:   "1.0"
  interface-id:     "kontinuum-unified-cluster-interface-v1"
  role:             "serving-node"
  cache-engine:     "emmu-cache"
  emmu-native-only: #t
  router-policy:    (cluster-router-policy-default)
  state-handoff:    MooncakeStateHandoff.)

(def (%validate-handoff-invariants proto)
  (unless (.ref proto 'emmu-native-only)
    (error "state-handoff: emmu-native-only must remain true"))
  (unless (.ref proto 'require-envelope-seal)
    (error "state-handoff: require-envelope-seal must remain true"))
  (unless (.ref proto 'strict-tenant-domain-match)
    (error "state-handoff: strict-tenant-domain-match must remain true"))
  (unless (.ref proto 'strip-credentials-and-secrets)
    (error "state-handoff: strip-credentials-and-secrets must remain true"))
  (let ((mb (.ref proto 'max-envelope-bytes)))
    (unless (and (integer? mb) (>= mb 512) (<= mb 1048576))
      (error "state-handoff: max-envelope-bytes out of range [512, 1048576]" mb)))
  proto)

(def (state-handoff-proto-default)
  MooncakeStateHandoff.)

(def (state-handoff-proto-load-file path (base MooncakeStateHandoff.))
  (let* ((dir   (path-directory path))
         (fname (path-strip-directory path))
         (layer (json-proto-at StateHandoffContract fname (if (string=? dir "") "." dir))))
    (%validate-handoff-invariants (proto-compose layer base))))

(def (state-handoff-proto-load-datum datum (base MooncakeStateHandoff.) source: (source "<datum>"))
  (let ((layer (json-proto-datum StateHandoffContract datum source: source)))
    (%validate-handoff-invariants (proto-compose layer base))))

(def (state-handoff-proto->json proto)
  (proto->json-hash StateHandoffContract proto))

(def (gateway-state-handoff-proto gw)
  (let* ((lc  (.@ gw lifecycle))
         (cur (unbox (.@ lc state-handoff-proto-box))))
    (or cur
        (let ((mtx (.@ lc mtx)))
          (dynamic-wind
            (lambda () (mutex-lock! mtx))
            (lambda ()
              (let ((again (unbox (.@ lc state-handoff-proto-box))))
                (or again
                    (let ((p (state-handoff-proto-default)))
                      (set-box! (.@ lc state-handoff-proto-box) p)
                      p))))
            (lambda () (mutex-unlock! mtx)))))))

(def (%sha256-hex64 text)
  (audit-sha256-hex text))

(def (%node-id-of gw)
  (let ((nid (unbox (.@ (.@ gw lifecycle) node-id-box))))
    (if (and (string? nid) (> (string-length nid) 0))
      nid
      (string-append "kontinuum-node-" (number->string (.@ gw port))))))

(def (%cluster-fp gw dom sid)
  (let* ((ps  (emmu-cache-pack-stats-alist (.@ gw emmu-cache)))
         (gen (%aref ps 'generation 0))
         (hex (%sha256-hex64
                (string-append "emmu:d" (number->string dom)
                               ":g" (number->string gen)
                               ":s" sid))))
    (if (>= (string-length hex) 16) (substring hex 0 16) "0000000000000000")))

;; Deterministic canonical SHA-256 integrity seal over all secret-free envelope fields.
(def (state-handoff-envelope-sha256 env-hash)
  (let* ((s (lambda (k) (http-json-extract-str env-hash k "")))
         (n (lambda (k) (number->string (http-json-extract-int env-hash k 0))))
         (canon
           (string-append
             "kontinuum-emmu-handoff-v1"
             "|" (s "source_node_id")
             "|" (s "response_id")
             "|" (n "tenant_domain")
             "|" (s "model")
             "|" (s "session_id")
             "|" (s "prompt_cache_key")
             "|" (s "previous_response_id")
             "|" (s "prompt_text")
             "|" (s "output_text")
             "|" (n "input_tokens")
             "|" (n "output_tokens")
             "|" (n "cached_tokens")
             "|" (n "created_at")
             "|" (n "pack_generation")
             "|" (s "cluster_fingerprint"))))
    (%sha256-hex64 canon)))

(def (%unified-endpoints-hash handoff-proto router-policy)
  (list->hash-table
    `(("responses"           . "/v1/responses")
      ("protocols"           . "/v1/protocols")
      ("cluster_interface"   . ,(.ref handoff-proto 'interface-endpoint))
      ("cluster_policy"      . "/v1/cluster/policy")
      ("cache_affinity"      . ,(.ref router-policy 'probe-endpoint))
      ("state_export"        . ,(.ref handoff-proto 'export-endpoint))
      ("state_import"        . ,(.ref handoff-proto 'import-endpoint))
      ("state_evict"         . "/v1/cluster/state/evict")
      ("state_inventory"     . "/v1/cluster/state/inventory")
      ("state_handoff_load"  . "/admin/cluster/state-handoff/load")
      ("nodes_register"      . "/admin/cluster/nodes/register")
      ("nodes_drain"         . "/admin/cluster/nodes/drain")
      ("nodes_deregister"    . "/admin/cluster/nodes/deregister")
      ("membership_load"     . "/admin/cluster/membership/load")
      ("health_sweep"        . "/admin/cluster/health/sweep")
      ("rebalance"           . "/admin/cluster/rebalance")
      ("health_rebalance_load" . "/admin/cluster/health-rebalance/load")
      ("sleep"               . "/sleep")
      ("wake_up"             . "/wake_up")
      ("is_sleeping"         . "/is_sleeping")
      ("flush_cache"         . "/flush_cache")
      ("metrics"             . "/metrics"))))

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
    (hash-put! out "node_id" (%node-id-of gw))
    (hash-put! out "serving_protocols" (protocol-registry-discovery-json reg))
    (hash-put! out "endpoints" (%unified-endpoints-hash hproto rpolicy))
    out))

(def (state-handoff-router-interface-json rpolicy hproto policy-ver backend-protocols-hash
                                          membership-json: (m-json #f)
                                          pool-version: (p-ver 1))
  (let* ((iface (proto-compose
                  (.o role:          "cluster-router-epp"
                      router-policy: rpolicy
                      state-handoff: hproto)
                  ClusterInterfaceBase.))
         (out   (proto->json-hash ClusterInterfaceContract iface)))
    (hash-put! out "ok" #t)
    (hash-put! out "policy_version" policy-ver)
    (hash-put! out "pool_version" p-ver)
    (when (hash-table? m-json)
      (hash-put! out "cluster_membership" m-json))
    (when (hash-table? backend-protocols-hash)
      (hash-put! out "serving_protocols" backend-protocols-hash))
    (hash-put! out "endpoints" (%unified-endpoints-hash hproto rpolicy))
    out))

(def (%handle-state-inventory gw rl)
  (let* ((lc       (.@ gw lifecycle))
         (mtx      (.@ lc mtx))
         (nid      (%node-id-of gw))
         (sleeping (unbox (.@ lc sleeping-box)))
         (ps       (emmu-cache-pack-stats-alist (.@ gw emmu-cache)))
         (gen      (%aref ps 'generation 0))
         ;; Secret-free resident response descriptor inventory: zero prompt/output text, zero tokens.
         (items    (dynamic-wind
                     (lambda () (mutex-lock! mtx))
                     (lambda ()
                       (let ((out '()))
                         (hash-for-each
                           (lambda (rid rec)
                             (set! out
                               (cons (list->hash-table
                                       `(("response_id"          . ,rid)
                                         ("tenant_domain"        . ,(%aref rec 'tenant-domain 1001))
                                         ("model"                . ,(%aref rec 'model "qwen4-35b-a3b"))
                                         ("previous_response_id" . ,(%aref rec 'previous-response-id ""))
                                         ("pack_generation"      . ,gen)))
                                     out)))
                           (unbox (.@ lc responses-store-box)))
                         (reverse out)))
                     (lambda () (mutex-unlock! mtx)))))
    (audit-trail-record-event! gw "state_handoff_inventory" 200 rl "cluster-handoff" 0
                               (number->string (length items)))
    (list "200 OK"
          (list->hash-table
            `(("ok"           . #t)
              ("cache_engine" . "emmu-cache")
              ("node_id"      . ,nid)
              ("is_sleeping"  . ,sleeping)
              ("count"        . ,(length items))
              ("items"        . ,items)))
          '())))

(def (%handle-state-export! gw rl body)
  (let* ((lc       (.@ gw lifecycle))
         (mtx      (.@ lc mtx))
         (hproto   (gateway-state-handoff-proto gw))
         (obj      (http-json-parse body))
         (rid      (http-json-extract-str obj "response_id" ""))
         (exp-dom  (http-json-extract-int obj "expected_tenant_domain" 0))
         (sleeping (unbox (.@ lc sleeping-box))))
    (cond
     ((= (string-length rid) 0)
      (list "400 Bad Request"
            (list->hash-table '(("ok" . #f) ("error" . "missing_response_id")))
            '()))
     ((and sleeping (not (.ref hproto 'allow-export-while-sleeping)))
      (list "503 Service Unavailable"
            (list->hash-table '(("ok" . #f) ("error" . "export_disabled_while_sleeping")))
            '()))
     (else
      (let ((rec (dynamic-wind
                   (lambda () (mutex-lock! mtx))
                   (lambda () (hash-get (unbox (.@ lc responses-store-box)) rid))
                   (lambda () (mutex-unlock! mtx)))))
        (if (or (not rec)
                (and (> exp-dom 0)
                     (.ref hproto 'strict-tenant-domain-match)
                     (not (= (%aref rec 'tenant-domain -1) exp-dom))))
          (list "404 Not Found"
                (list->hash-table '(("ok" . #f) ("error" . "response_not_found_for_handoff")))
                '())
          (let* ((dom  (%aref rec 'tenant-domain 1001))
                 (sid  (%aref rec 'session-id rid))
                 (nid  (%node-id-of gw))
                 (ps   (emmu-cache-pack-stats-alist (.@ gw emmu-cache)))
                 (gen  (%aref ps 'generation 0))
                 (fp   (%cluster-fp gw dom sid))
                 ;; Strictly secret-free envelope: zero bearer/admin tokens, zero raw credentials.
                 (env  (list->hash-table
                         `(("schema_version"       . ,(.ref hproto 'schema-version))
                           ("handoff_id"           . ,(.ref hproto 'handoff-id))
                           ("transport_mode"       . ,(.ref hproto 'transport-mode))
                           ("cache_engine"         . "emmu-cache")
                           ("source_node_id"       . ,nid)
                           ("source_sleeping"      . ,sleeping)
                           ("response_id"          . ,rid)
                           ("tenant_domain"        . ,dom)
                           ("model"                . ,(%aref rec 'model "qwen4-35b-a3b"))
                           ("session_id"           . ,sid)
                           ("prompt_cache_key"     . ,(%aref rec 'prompt-cache-key ""))
                           ("previous_response_id" . ,(%aref rec 'previous-response-id ""))
                           ("prompt_text"          . ,(%aref rec 'prompt-text ""))
                           ("output_text"          . ,(%aref rec 'output-text ""))
                           ("input_tokens"         . ,(%aref rec 'input-tokens 1))
                           ("output_tokens"        . ,(%aref rec 'output-tokens 1))
                           ("cached_tokens"        . ,(%aref rec 'cached-tokens 0))
                           ("created_at"           . ,(%aref rec 'created-at 0))
                           ("pack_generation"      . ,gen)
                           ("cluster_fingerprint"  . ,fp))))
                 (seal (state-handoff-envelope-sha256 env)))
            (hash-put! env "envelope_sha256" seal)
            (dynamic-wind
              (lambda () (mutex-lock! mtx))
              (lambda ()
                (set-box! (.@ lc state-exports-box) (+ (unbox (.@ lc state-exports-box)) 1)))
              (lambda () (mutex-unlock! mtx)))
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
                    (,(.ref hproto 'envelope-seal-header) . ,seal))))))))))

(def (%handle-state-import! gw rl body)
  (let* ((lc     (.@ gw lifecycle))
         (mtx    (.@ lc mtx))
         (hproto (gateway-state-handoff-proto gw))
         (max-b  (.ref hproto 'max-envelope-bytes)))
    (if (> (u8vector-length (string->utf8 body)) max-b)
      (list "400 Bad Request"
            (list->hash-table '(("ok" . #f) ("error" . "envelope_exceeds_max_bytes")))
            '())
      (let* ((obj  (http-json-parse body))
             (env  (let ((sub (hash-get obj "envelope")))
                     (if (hash-table? sub) sub obj)))
             (rid  (http-json-extract-str env "response_id" ""))
             (dom  (http-json-extract-int env "tenant_domain" 0))
             (eng  (http-json-extract-str env "cache_engine" ""))
             (src  (http-json-extract-str env "source_node_id" ""))
             (seal (http-json-extract-str env "envelope_sha256" "")))
        (cond
         ((or (= (string-length rid) 0) (<= dom 0) (not (string=? eng "emmu-cache")))
          (list "400 Bad Request"
                (list->hash-table '(("ok" . #f) ("error" . "invalid_handoff_envelope")))
                '()))
         ((or (= (string-length seal) 0)
              (not (string=? seal (state-handoff-envelope-sha256 env))))
          (dynamic-wind
            (lambda () (mutex-lock! mtx))
            (lambda ()
              (set-box! (.@ lc state-tamper-409-box) (+ (unbox (.@ lc state-tamper-409-box)) 1)))
            (lambda () (mutex-unlock! mtx)))
          (audit-trail-record-event! gw "state_handoff_tamper_409" 409 rl "cluster-handoff" dom rid)
          (list "409 Conflict"
                (list->hash-table
                  `(("ok"          . #f)
                    ("error"       . "envelope_sha256_mismatch")
                    ("response_id" . ,rid)))
                '()))
         (else
          (let ((rec `((id                   . ,rid)
                       (model                . ,(http-json-extract-str env "model" "qwen4-35b-a3b"))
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
                       (children-box         . ,(box 0)))))
            (dynamic-wind
              (lambda () (mutex-lock! mtx))
              (lambda ()
                (hash-put! (unbox (.@ lc responses-store-box)) rid rec)
                (set-box! (.@ lc state-imports-box) (+ (unbox (.@ lc state-imports-box)) 1)))
              (lambda () (mutex-unlock! mtx)))
            (audit-trail-record-event! gw "state_handoff_import" 200 rl "cluster-handoff" dom rid)
            (list "200 OK"
                  (list->hash-table
                    `(("ok"              . #t)
                      ("migrated"        . #t)
                      ("cache_engine"    . "emmu-cache")
                      ("response_id"     . ,rid)
                      ("tenant_domain"   . ,dom)
                      ("source_node_id"  . ,src)
                      ("target_node_id"  . ,(%node-id-of gw))
                      ("envelope_sha256" . ,seal)))
                  `((,(.ref hproto 'state-migrated-header) . "true")
                    (,(.ref hproto 'source-node-header)    . ,src)
                    (,(.ref hproto 'envelope-seal-header)  . ,seal))))))))))

(def (%handle-state-evict! gw rl body)
  (let* ((lc      (.@ gw lifecycle))
         (mtx     (.@ lc mtx))
         (obj     (http-json-parse body))
         (rid     (http-json-extract-str obj "response_id" ""))
         (exp-dom (http-json-extract-int obj "expected_tenant_domain" 0)))
    (if (= (string-length rid) 0)
      (list "400 Bad Request"
            (list->hash-table '(("ok" . #f) ("error" . "missing_response_id")))
            '())
      (let ((status
              (dynamic-wind
                (lambda () (mutex-lock! mtx))
                (lambda ()
                  (let* ((store (unbox (.@ lc responses-store-box)))
                         (rec   (hash-get store rid)))
                    (cond
                     ((not rec) 'not-found)
                     ((and (> exp-dom 0) (not (= (%aref rec 'tenant-domain 1001) exp-dom)))
                      'tenant-mismatch)
                     (else
                      (hash-remove! store rid)
                      'evicted))))
                (lambda () (mutex-unlock! mtx)))))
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
                    ("node_id"      . ,(%node-id-of gw))
                    ("response_id"  . ,rid)))
                '())))))))

(def (%handle-admin-handoff-load! gw rl body)
  (let* ((lc   (.@ gw lifecycle))
         (mtx  (.@ lc mtx))
         (base (gateway-state-handoff-proto gw))
         (obj  (http-json-parse body))
         (path (http-json-extract-str obj "path" ""))
         (spec (hash-get obj "spec"))
         (res  (with-exception-catcher
                 (lambda (e)
                   `((ok . #f) (error . ,(with-output-to-string (lambda () (display e))))))
                 (lambda ()
                   (let ((nxt (cond
                               ((> (string-length path) 0)
                                (state-handoff-proto-load-file path base))
                               ((hash-table? spec)
                                (state-handoff-proto-load-datum spec base source: "admin-http"))
                               (else (error "missing_path_or_spec")))))
                     (dynamic-wind
                       (lambda () (mutex-lock! mtx))
                       (lambda () (set-box! (.@ lc state-handoff-proto-box) nxt))
                       (lambda () (mutex-unlock! mtx)))
                     `((ok . #t) (proto . ,nxt)))))))
    (if (%aref res 'ok #f)
      (let ((nxt (%aref res 'proto base)))
        (audit-trail-record-event! gw "state_handoff_load" 200 rl "admin-http" 0
                                   (.ref nxt 'handoff-id))
        (list "200 OK"
              (list->hash-table
                `(("ok"            . #t)
                  ("cache_engine"  . "emmu-cache")
                  ("handoff_id"    . ,(.ref nxt 'handoff-id))
                  ("state_handoff" . ,(state-handoff-proto->json nxt))))
              '()))
      (begin
        (audit-trail-record-event! gw "state_handoff_load_400" 400 rl "admin-http" 0
                                   (%aref res 'error "invalid_handoff_proto"))
        (list "400 Bad Request"
              (list->hash-table
                `(("ok"    . #f)
                  ("error" . ,(%aref res 'error "invalid_handoff_proto"))))
              '())))))

(def (state-handoff-try-http-route! gw reg rl path body)
  (let ((get?  (and (>= (string-length rl) 4) (string=? (substring rl 0 4) "GET ")))
        (post? (and (>= (string-length rl) 5) (string=? (substring rl 0 5) "POST "))))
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

(def (state-handoff-unified-proto-contract-admitted?
      native-only planes-disjoint handoff-loaded handoff-inherit iface-node-200 iface-router-200
      handoff-ov-200 handoff-bad-400 handoff-nonadm-403 crashes deadlocks
      exp-sleep-200 sha-ok secret-free tamper-409 mig-sync-200 mig-sse-200
      mig-xm-bridge mig-sse-deltas mig-sse-done xt-slp-404 xt-zero-mig
      metrics-mig-ok rec-sys distinct-models reloads peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint handoff-loaded handoff-inherit iface-node-200 iface-router-200
                      handoff-ov-200 handoff-bad-400 handoff-nonadm-403 crashes deadlocks
                      exp-sleep-200 sha-ok secret-free tamper-409 mig-sync-200 mig-sse-200
                      mig-xm-bridge mig-sse-deltas mig-sse-done xt-slp-404 xt-zero-mig
                      metrics-mig-ok rec-sys distinct-models reloads peak-phys peak-mtl headroom nan-inf)))
    (= (c-kont-idwr-state-handoff-unified-proto-admitted v) 1)))
