;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   StateHandoffCodec
;;;
;;; Pure POO protocol contracts, injective length-prefixed canonical SHA-256
;;; envelope sealing, constant-time digest verification, fail-closed request /
;;; header / admin-path firewall, unified cluster discovery builders, and
;;; pure-Scheme contract admission predicate.
;;; ZERO mutexes, ZERO global mutable state, ZERO C/FFI, ZERO `Any`.

(export +state-handoff-default-max-control-bytes+
        +state-handoff-max-id-bytes+
        +state-handoff-max-path-bytes+
        state-handoff-alist-ref
        TransportModeType
        ClusterRoleType
        StateHandoffContract
        StateHandoffBase.
        MooncakeStateHandoff.
        ClusterInterfaceContract
        ClusterInterfaceBase.
        MeshStateHandoffProtocol.
        state-handoff-proto-default
        state-handoff-proto-load-file
        state-handoff-proto-load-datum
        state-handoff-proto->json
        state-handoff-constant-time-equal?
        state-handoff-header-value-safe?
        state-handoff-response-id-safe?
        state-handoff-admin-path-safe?
        state-handoff-body-within-limit?
        state-handoff-envelope-canonical
        state-handoff-envelope-sha256
        state-handoff-seal-valid?
        state-handoff-unified-endpoints-hash
        state-handoff-router-interface-json
        state-handoff-unified-proto-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@ .ref .+ .call)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/mesh-http-router
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/controlplane-protocol-base
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-router-policy
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/packstore-ratelimit-audit)

(declare (block) (standard-bindings) (extended-bindings))

(def +state-handoff-default-max-control-bytes+ 65536)
(def +state-handoff-max-id-bytes+ 256)
(def +state-handoff-max-path-bytes+ 512)

(def (state-handoff-alist-ref a k dflt)
  (let ((p (and (list? a) (assoc k a))))
    (if p (cdr p) dflt)))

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

(def StateHandoffBase.
  (.+ (record-defaults StateHandoffContract)
      (.o handoff-id: "mooncake-emmu-state-handoff-base")))

(def MooncakeStateHandoff.
  (proto-compose
    (json-proto StateHandoffContract "./protocols/mooncake-state-handoff.json")
    StateHandoffBase.))

(def ClusterInterfaceContract
  (Record
    schema-version:   [String                      default: "1.0"]
    interface-id:     [String                      default: "kontinuum-unified-cluster-interface-v1"]
    role:             [ClusterRoleType             default: "serving-node"]
    cache-engine:     [(Exactly "emmu-cache")      default: "emmu-cache"]
    emmu-native-only: [(Exactly #t)                default: #t]
    router-policy:    [ClusterRouterPolicyContract default: ClusterRouterPolicyBase.]
    state-handoff:    [StateHandoffContract        default: StateHandoffBase.]))

(def ClusterInterfaceBase.
  (.+ (record-defaults ClusterInterfaceContract)
      (.o router-policy: (cluster-router-policy-default)
          state-handoff: MooncakeStateHandoff.)))

(def (%validate-handoff-invariants proto)
  (let ((mb (.ref proto 'max-envelope-bytes)))
    (unless (and (integer? mb) (>= mb 512) (<= mb 1048576))
      (error "state-handoff: max-envelope-bytes out of range [512, 1048576]" mb)))
  proto)

(.def (MeshStateHandoffProtocol. self [ControlPlaneProtocolBase.])
  role:          'unified-json-proto-interface-and-state-handoff
  contract:      StateHandoffContract
  base-proto:    StateHandoffBase.
  default-layer: (json-proto StateHandoffContract "./protocols/mooncake-state-handoff.json")
  id-slot:       'handoff-id
  validate!:     %validate-handoff-invariants)

;; Eagerly materialize POO protocol slots for Actor-Fanout read safety.
(def (%materialize-handoff-protocol-slots!)
  (.ref MeshStateHandoffProtocol. 'role)
  (.ref MeshStateHandoffProtocol. 'contract)
  (.ref MeshStateHandoffProtocol. 'base-proto)
  (.ref MeshStateHandoffProtocol. 'default-layer)
  (.ref MeshStateHandoffProtocol. 'id-slot)
  (.ref MeshStateHandoffProtocol. 'validate!)
  (.ref MooncakeStateHandoff. 'handoff-id)
  (.ref ClusterInterfaceBase. 'interface-id)
  #t)

(%materialize-handoff-protocol-slots!)

(def (state-handoff-proto-default)
  (.call MeshStateHandoffProtocol. default-proto))

(def (state-handoff-proto-load-file path (base #f))
  (.call MeshStateHandoffProtocol. load-file path base))

(def (state-handoff-proto-load-datum datum (base #f) source: (source "<datum>"))
  (.call MeshStateHandoffProtocol. load-datum datum base source))

(def (state-handoff-proto->json proto)
  (.call MeshStateHandoffProtocol. ->json proto))

;; Constant-time UTF-8 byte equality to avoid timing side-channels on digest checks.
(def (state-handoff-constant-time-equal? a b)
  (if (and (string? a) (string? b))
    (let* ((ba (string->utf8 a))
           (bb (string->utf8 b))
           (na (u8vector-length ba))
           (nb (u8vector-length bb)))
      (if (not (fx= na nb))
        #f
        (let lp ((i 0) (acc 0))
          (if (fx>= i na)
            (fx= acc 0)
            (lp (fx+ i 1)
                (fxior acc (fxxor (u8vector-ref ba i) (u8vector-ref bb i))))))))
    #f))

;; Reject ASCII control characters (0x00..0x1F, 0x7F) in header-reflected values.
(def (state-handoff-header-value-safe? s (max-bytes +state-handoff-max-id-bytes+))
  (and (string? s)
       (let* ((bv (string->utf8 s))
              (n  (u8vector-length bv)))
         (and (fx<= n max-bytes)
              (let lp ((i 0))
                (if (fx>= i n)
                  #t
                  (let ((b (u8vector-ref bv i)))
                    (if (or (fx< b 32) (fx= b 127))
                      #f
                      (lp (fx+ i 1))))))))))

(def (state-handoff-response-id-safe? rid)
  (and (string? rid)
       (fx> (string-length rid) 0)
       (state-handoff-header-value-safe? rid +state-handoff-max-id-bytes+)))

(def (%path-has-dotdot-segment? path)
  (let ((n (string-length path)))
    (let lp ((start 0))
      (if (fx>= start n)
        #f
        (let scan ((end start))
          (if (or (fx>= end n) (char=? (string-ref path end) #\/))
            (if (string=? (substring path start end) "..")
              #t
              (lp (fx+ end 1)))
            (scan (fx+ end 1))))))))

;; Fail-closed admin policy file path firewall:
;; rejects empty paths, control bytes, backslashes, `..` parent-traversal
;; segments, oversized paths, and non-`.json` suffixes.
(def (state-handoff-admin-path-safe? path)
  (and (string? path)
       (let ((len (string-length path)))
         (and (fx> len 5)
              (fx<= (u8vector-length (string->utf8 path)) +state-handoff-max-path-bytes+)
              (state-handoff-header-value-safe? path +state-handoff-max-path-bytes+)
              (not (let lp ((i 0))
                     (and (fx< i len)
                          (or (char=? (string-ref path i) #\\)
                              (lp (fx+ i 1))))))
              (not (%path-has-dotdot-segment? path))
              (string=? (substring path (fx- len 5) len) ".json")))))

(def (state-handoff-body-within-limit? body max-bytes)
  (and (string? body)
       (fixnum? max-bytes)
       (fx>= max-bytes 1)
       (fx<= (u8vector-length (string->utf8 body)) max-bytes)))

(def (%len-frame text)
  (let ((s (if (string? text) text "")))
    (string-append (number->string (u8vector-length (string->utf8 s))) ":" s ";")))

;; Injective length-prefixed canonical envelope framing:
;; `<utf8-len>:<value>;` per field makes delimiter-injection boundary shifts
;; mathematically impossible.
(def (state-handoff-envelope-canonical env-hash)
  (let* ((s (lambda (k) (http-json-extract-str env-hash k "")))
         (n (lambda (k) (number->string (http-json-extract-int env-hash k 0)))))
    (string-append
      "kontinuum-emmu-handoff-canonical-len-prefixed;"
      (%len-frame (s "source_node_id"))
      (%len-frame (s "response_id"))
      (%len-frame (n "tenant_domain"))
      (%len-frame (s "model"))
      (%len-frame (s "session_id"))
      (%len-frame (s "prompt_cache_key"))
      (%len-frame (s "previous_response_id"))
      (%len-frame (s "prompt_text"))
      (%len-frame (s "output_text"))
      (%len-frame (n "input_tokens"))
      (%len-frame (n "output_tokens"))
      (%len-frame (n "cached_tokens"))
      (%len-frame (n "created_at"))
      (%len-frame (n "pack_generation"))
      (%len-frame (s "cluster_fingerprint")))))

(def (state-handoff-envelope-sha256 env-hash)
  (audit-sha256-hex (state-handoff-envelope-canonical env-hash)))

(def (state-handoff-seal-valid? env-hash seal)
  (and (hash-table? env-hash)
       (string? seal)
       (fx= (string-length seal) 64)
       (state-handoff-constant-time-equal?
         seal
         (state-handoff-envelope-sha256 env-hash))))

(def (state-handoff-unified-endpoints-hash handoff-proto router-policy)
  (list->hash-table
    `(("responses"             . "/v1/responses")
      ("protocols"             . "/v1/protocols")
      ("cluster_interface"     . ,(.ref handoff-proto 'interface-endpoint))
      ("cluster_policy"        . "/v1/cluster/policy")
      ("cache_affinity"        . ,(.ref router-policy 'probe-endpoint))
      ("state_export"          . ,(.ref handoff-proto 'export-endpoint))
      ("state_import"          . ,(.ref handoff-proto 'import-endpoint))
      ("state_evict"           . "/v1/cluster/state/evict")
      ("state_inventory"       . "/v1/cluster/state/inventory")
      ("state_handoff_load"    . "/admin/cluster/state-handoff/load")
      ("nodes_register"        . "/admin/cluster/nodes/register")
      ("nodes_drain"           . "/admin/cluster/nodes/drain")
      ("nodes_deregister"      . "/admin/cluster/nodes/deregister")
      ("membership_load"       . "/admin/cluster/membership/load")
      ("health_sweep"          . "/admin/cluster/health/sweep")
      ("rebalance"             . "/admin/cluster/rebalance")
      ("health_rebalance_load" . "/admin/cluster/health-rebalance/load")
      ("sleep"                 . "/sleep")
      ("wake_up"               . "/wake_up")
      ("is_sleeping"           . "/is_sleeping")
      ("flush_cache"           . "/flush_cache")
      ("metrics"               . "/metrics"))))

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
    (hash-put! out "endpoints" (state-handoff-unified-endpoints-hash hproto rpolicy))
    out))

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
    ((.@ (.@ IdwrMeshGatewayFeatures. protocol-registry) state-handoff-proto-admitted?) v)))
