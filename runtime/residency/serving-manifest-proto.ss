;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Single-Source-of-Truth L1 `json-proto` Serving Plane & CLI Manifest
;;; Registry (`runtime/residency/serving-manifest-proto.ss`, `ADR-0137`,
;;; `ADR-0149`, `REQ-JPROTO-2..3`, `REQ-JPROTO-36..37`).
;;;
;;; Strictly ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;; All pure index compilers live in `./serving-manifest-index.ss` and prefix
;;; guards, bucket validator, CLI formatters, and cross-island isolation
;;; verifiers live in `./serving-manifest-verify.ss` so every module under
;;; `runtime/residency/` stays comfortably below 660 LOC (`< 800L`), while this
;;; module keeps every compile-time `json-proto` manifest declaration and
;;; exposes the single canonical Plane-1 codec directly.

(import (only-in :clan/poo/object .call .def .o .ref .slot? object?)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/residency/serving-manifest-verify
        :tao3k/kontinuum/runtime/residency/serving-manifest-index)

(export
  ;; L1 json-proto Contracts
  OrderConstraintContract
  ServingRouteEntryContract
  ServingIslandContract
  CliFlagEntryContract
  CliSubcommandContract
  ServingGovernanceBudgetContract
  ;; Base & Composed POO Prototypes (zero-digit hierarchy, inheritable methods)
  ServingIslandBase.
  CliSubcommandBase.
  IslandMicrokernelProfile.
  IslandEmmuCoreProfile.
  IslandEmmuProfile.
  IslandMeshCoreProfile.
  IslandMeshProfile.
  CliMeshFlagsProfile.
  CliServeFlagsProfile.
  CliRouterFlagsProfile.
  ClusterRouterBaseProfile.
  ClusterRouterRolloutProfile.
  ClusterRouterSurfaceProfile.
  DistributedProtocolBridgeBaseProfile.
  DistributedProtocolBridgeQuorumProfile.
  DistributedProtocolBridgeReconcileProfile.
  DistributedProtocolBridgeTopologyProfile.
  DistributedProtocolBridgeProfile.
  ClusterStateHandoffSurfaceProfile.
  GovernanceDefaultsProfile.
  ;; Prototype Composition Helpers (flattening re-exported from serving-manifest-index)
  compose-island-overlay
  validate-bridge-role-buckets!
  island-effective-routes
  island-effective-sub-routes
  island-effective-order-constraints
  island-effective-reserved-namespaces
  ;; Single-Source-of-Truth Derived Route Manifest & Counts
  proto-serving-route-manifest
  proto-island-order-constraints
  proto-island-reserved-namespaces
  proto-all-reserved-namespaces
  proto-island-manifest-count
  proto-total-manifest-count
  ;; Island-2 Derived Lists & O(1) Lookup
  proto-island-two-tenant-post-routes
  proto-island-two-reaper-post-routes
  proto-island-two-post-routes
  proto-island-two-get-routes
  proto-island-two-sse-stream-routes
  proto-island-two-routes-by-adr
  proto-island-two-route-lookup
  ;; Island-3 Derived Lists, Roles & O(1) Lookup (incl. Audit F20 & F22 seals)
  proto-idwr-emmu-exact-routes
  proto-island-three-packstore-admin-post-routes
  proto-island-three-prefix-post-routes
  proto-island-three-prefix-get-routes
  proto-island-three-probe-get-routes
  proto-island-three-packstore-tenant-post-routes
  proto-island-three-operator-post-routes
  proto-island-three-admin-legacy-post-routes
  proto-island-three-admin-legacy-get-routes
  proto-island-three-standard-post-routes
  proto-island-three-standard-get-routes
  proto-island-three-standard-delete-routes
  proto-island-three-optional-u32-post-routes
  proto-island-three-required-u32-post-routes
  proto-island-three-total-post-count
  proto-island-three-total-get-count
  proto-island-three-total-delete-count
  proto-island-three-total-live-count
  proto-island-three-managed-path?
  proto-island-three-route-allowed?
  proto-island-three-route-lookup
  proto-island-three-route-role
  proto-island-three-route-deprecated?
  proto-island-three-route-successor
  proto-strip-query
  proto-prefix-item-match?
  ;; CLI, Cluster Router (REQ-IDWR-95..101), Bridge & Governance Defaults
  proto-cli-mesh-canonical-flags
  proto-cli-mesh-all-flags
  proto-cli-serve-flag-env-alist
  proto-cli-router-canonical-flags
  proto-cli-router-all-flags
  proto-format-cli-mesh-usage
  proto-format-cli-serve-usage
  proto-format-cli-router-usage
  proto-cluster-router-routes
  proto-cluster-router-route-lookup
  proto-cluster-router-surface-summary
  proto-protocol-bridge-routes
  proto-protocol-bridge-routes-for-buckets
  proto-protocol-bridge-role-buckets
  proto-protocol-bridge-classify-path
  proto-protocol-bridge-role-path?
  proto-protocol-bridge-primary-route?
  proto-protocol-bridge-route-lookup
  proto-protocol-bridge-surface-summary
  proto-cluster-state-handoff-routes
  proto-cluster-state-handoff-route-lookup
  proto-cluster-state-handoff-surface-summary
  proto-governance-ref
  ;; Verification, Extension Gate & Discovery Serialization
  verify-reserved-namespace-isolation
  verify-manifest-disjoint-and-ordered
  validate-island-manifest-extension
  serving-manifest-protos-json)

;;; =========================================================================
;;; 1. Contracts & Base POO Prototypes (`REQ-JPROTO-2`)
;;; =========================================================================

(def +allowed-methods+
  '("GET" "POST" "DELETE" "HEAD"))

(def +allowed-match-kinds+
  '("prefix" "exact" "exact+stream" "exact+query" "prefix-item"))

(def +allowed-seal-modes+
  '("none" "required-u32" "optional-u32" "operator-reaper" "admin-bearer"))

(def +allowed-islands+
  '("microkernel" "emmu" "idwr"))

(def OrderConstraintContract
  (ProtoRecord
    (list
      (list 'before ProtoNonEmptyString "/")
      (list 'after  ProtoNonEmptyString "/"))))

(def ServingRouteEntryContract
  (ProtoRecord
    (list
      (list 'path        ProtoNonEmptyString              "/")
      (list 'match       (ProtoEnum +allowed-match-kinds+) "exact")
      (list 'methods     (ProtoList (ProtoEnum +allowed-methods+)) '("GET"))
      (list 'tenant-seal (ProtoEnum +allowed-seal-modes+)  "none")
      (list 'sse         ProtoBool                         #f)
      (list 'role        ProtoString                       "standard")
      (list 'deprecated  ProtoBool                         #f)
      (list 'successor   ProtoString                       "")
      (list 'adr         ProtoNonEmptyString               "ADR-0137"))))

(def ServingIslandContract
  (ProtoRecord
    (list
      (list 'island-id                 ProtoNonEmptyString                  "island-base")
      (list 'extends                   ProtoString                          "")
      (list 'island-name               (ProtoEnum +allowed-islands+)        "idwr")
      (list 'plane                     ProtoString                          "plane-three")
      (list 'description               ProtoString                          "")
      (list 'default-tenant-seal       (ProtoEnum +allowed-seal-modes+)     "none")
      (list 'strict-allowlist          ProtoBool                            #t)
      (list 'reserved-namespaces       (ProtoList ProtoNonEmptyString)      '())
      (list 'extra-reserved-namespaces (ProtoList ProtoNonEmptyString)      '())
      (list 'order-constraints         (ProtoList OrderConstraintContract)  '())
      (list 'extra-order-constraints   (ProtoList OrderConstraintContract)  '())
      (list 'routes                    (ProtoList ServingRouteEntryContract) '())
      (list 'extra-routes              (ProtoList ServingRouteEntryContract) '())
      (list 'sub-routes                (ProtoList ServingRouteEntryContract) '())
      (list 'extra-sub-routes          (ProtoList ServingRouteEntryContract) '()))))

(def CliFlagEntryContract
  (ProtoRecord
    (list
      (list 'flag     ProtoNonEmptyString "--flag")
      (list 'arg-hint ProtoString         "")
      (list 'env-var  ProtoString         "")
      (list 'group    (ProtoEnum '("canonical" "alias" "asset")) "canonical")
      (list 'adr      ProtoNonEmptyString "ADR-0137")
      (list 'summary  ProtoString         ""))))

(def CliSubcommandContract
  (ProtoRecord
    (list
      (list 'subcommand  ProtoNonEmptyString            "kontinuum")
      (list 'description ProtoString                    "")
      (list 'flags       (ProtoList CliFlagEntryContract) '()))))

(def ServingGovernanceBudgetContract
  (ProtoRecord
    (list
      (list 'schema-id                    ProtoNonEmptyString "kontinuum-serving-governance-defaults")
      (list 'server-max-module-loc        ProtoInteger        800)
      (list 'head-bank-core-loc-ceiling   ProtoInteger        600)
      (list 'async-wave-core-loc-ceiling  ProtoInteger        600)
      (list 'sole-exe-slot-count          ProtoInteger        1)
      (list 'min-subpackage-count         ProtoInteger        11)
      (list 'tenant-domain-min            ProtoInteger        1)
      (list 'tenant-domain-max            ProtoInteger        4294967295)
      (list 'http-max-request-target-len  ProtoInteger        2048)
      (list 'default-spawn-overhead-us    ProtoInteger        25)
      (list 'ctx-max-span-tokens          ProtoInteger        262144))))

(.def (ServingIslandBase. self [])
  island-id:                 "serving-island-base"
  extends:                   ""
  island-name:               "idwr"
  plane:                     "plane-three"
  description:               ""
  default-tenant-seal:       "none"
  strict-allowlist:          #t
  reserved-namespaces:       '()
  extra-reserved-namespaces: '()
  order-constraints:         '()
  extra-order-constraints:   '()
  routes:                    '()
  extra-routes:              '()
  sub-routes:                '()
  extra-sub-routes:          '()
  summary-include-delete?:   #t
  summary-include-orders?:   #t
  compiled-surface:          (%compile-surface-index self)
  .effective-routes:         (lambda () (island-effective-routes self))
  .routes:                   (lambda () (%surface-routes self))
  .lookup:                   (lambda (method raw-path)
                               (%surface-index-lookup (.ref self 'compiled-surface) method raw-path))
  .order-constraints-ok?:    (lambda () (%surface-order-ok? self))
  .summary:                  (lambda () (%surface-index-summary self))
  .to-json:                  (lambda () (proto->json-hash ServingIslandContract self))
  .extend:                   (lambda (layer-or-datum)
                               (compose-island-overlay layer-or-datum self)))

(.def (CliSubcommandBase. self [])
  subcommand:       "kontinuum"
  description:      ""
  flags:            '()
  usage-per-line:   3
  usage-tail:       '()
  .canonical-flags: (lambda () (%cli-canonical-flags self))
  .all-flags:       (lambda () (map (lambda (f) (.ref f 'flag)) (.ref self 'flags)))
  .flag-env-alist:  (lambda () (map (lambda (f) (cons (.ref f 'flag) (.ref f 'env-var))) (.ref self 'flags)))
  .format-usage:    (lambda () (%cli-format-usage self))
  .to-json:         (lambda () (proto->json-hash CliSubcommandContract self)))

(.def GovernanceDefaultsBase.
  schema-id:                   "kontinuum-serving-governance-defaults"
  server-max-module-loc:       800
  head-bank-core-loc-ceiling:  600
  async-wave-core-loc-ceiling: 600
  sole-exe-slot-count:         1
  min-subpackage-count:        11
  tenant-domain-min:           1
  tenant-domain-max:           4294967295
  http-max-request-target-len: 2048
  default-spawn-overhead-us:   25
  ctx-max-span-tokens:         262144)

;; Lossless multi-level POO overlay composer (`ADR-0146`, `ADR-0149`):
;; accumulates `extra-{routes,sub-routes,order-constraints,reserved-namespaces}`
;; and optional bridge `extra-bridge-role-buckets` across arbitrary inheritance
;; depth without mutating parent prototypes or dropping intermediate layers.
(def (%merge-extra-slot layer parent base-slot extra-slot)
  (let ((add (if (.slot? layer extra-slot) (.ref layer extra-slot) '())))
    (if (.slot? layer base-slot)
      add
      (append (.ref parent extra-slot) add))))

(def (compose-island-overlay layer-or-datum parent-proto
                             source: (source "<overlay>"))
  (let* ((layer  (if (object? layer-or-datum)
                   layer-or-datum
                   (json-proto-datum ServingIslandContract layer-or-datum source: source)))
         (base   (proto-compose layer parent-proto))
         (er     (%merge-extra-slot layer parent-proto 'routes 'extra-routes))
         (es     (%merge-extra-slot layer parent-proto 'sub-routes 'extra-sub-routes))
         (eo     (%merge-extra-slot layer parent-proto 'order-constraints 'extra-order-constraints))
         (en     (%merge-extra-slot layer parent-proto 'reserved-namespaces 'extra-reserved-namespaces))
         (merged (proto-compose
                   (.o extra-routes: er
                       extra-sub-routes: es
                       extra-order-constraints: eo
                       extra-reserved-namespaces: en)
                   base)))
    (if (and (.slot? layer 'extra-bridge-role-buckets)
             (or (.slot? layer 'bridge-role-buckets)
                 (.slot? parent-proto 'bridge-role-buckets)))
      (let ((root-b (if (.slot? layer 'bridge-role-buckets)
                      (.ref layer 'bridge-role-buckets)
                      (.ref parent-proto 'bridge-role-buckets))))
        (proto-compose
          (.o bridge-role-buckets: (append root-b (.ref layer 'extra-bridge-role-buckets)))
          merged))
      merged)))

;;; =========================================================================
;;; 2. Compile-Time Embedded L1 JSON Prototypes (All 16 Manifest Declarations)
;;; =========================================================================

(def IslandMicrokernelJson
  (json-proto ServingIslandContract "./manifests/island-microkernel.json"))
(.def (IslandMicrokernelProfile. @ [IslandMicrokernelJson ServingIslandBase.]))

(def IslandEmmuCoreJson
  (json-proto ServingIslandContract "./manifests/island-emmu-core.json"))
(.def (IslandEmmuCoreProfile. self [IslandEmmuCoreJson ServingIslandBase.])
  compiled-island-two: (%compile-island-two-index self)
  .routes-by-adr:      (lambda (adr) (%island-routes-by-adr self adr))
  .lookup:             (lambda (method path)
                         (%island-two-lookup (.ref self 'compiled-island-two) method path)))

(def IslandEmmuObservabilityJson
  (json-proto ServingIslandContract "./manifests/island-emmu-observability.json"))
(.def (IslandEmmuProfile. @ [IslandEmmuObservabilityJson IslandEmmuCoreProfile.]))

(def IslandMeshCoreJson
  (json-proto ServingIslandContract "./manifests/island-mesh-core.json"))
(.def (IslandMeshCoreProfile. self [IslandMeshCoreJson ServingIslandBase.])
  compiled-island-three: (%compile-island-three-index self)
  .managed-path?:        (lambda (path) (%island-three-managed-path? (.ref self 'compiled-island-three) path))
  .lookup:               (lambda (method raw-path)
                           (%island-three-lookup (.ref self 'compiled-island-three) method raw-path 13 2 #f))
  .role:                 (lambda (method raw-path)
                           (%island-three-lookup (.ref self 'compiled-island-three) method raw-path 14 3 'rejected))
  .allowed?:             (lambda (method path)
                           (if (.call self .managed-path? path)
                             (and (.call self .lookup method path) #t)
                             #t))
  .deprecated?:          (lambda (raw-path) (%island-three-deprecated? (.ref self 'compiled-island-three) raw-path))
  .successor:            (lambda (raw-path) (%island-three-successor (.ref self 'compiled-island-three) raw-path)))

(def IslandMeshStandardJson
  (json-proto ServingIslandContract "./manifests/island-mesh-standard.json"))
(.def (IslandMeshProfile. @ [IslandMeshStandardJson IslandMeshCoreProfile.]))

(def CliMeshFlagsJson
  (json-proto CliSubcommandContract "./manifests/cli-mesh-flags.json"))
(.def (CliMeshFlagsProfile. @ [CliMeshFlagsJson CliSubcommandBase.])
  usage-tail: '("[gguf/kidx/pack flags]"))

(def CliServeFlagsJson
  (json-proto CliSubcommandContract "./manifests/cli-serve-flags.json"))
(.def (CliServeFlagsProfile. @ [CliServeFlagsJson CliSubcommandBase.])
  usage-per-line: 5)

(def CliRouterFlagsJson
  (json-proto CliSubcommandContract "./manifests/cli-router-flags.json"))
(.def (CliRouterFlagsProfile. @ [CliRouterFlagsJson CliSubcommandBase.]))

;; Standalone cluster router EPP surface: 22-entry parent kept immutable;
;; `REQ-IDWR-100` rolling upgrade (`ADR-0146`) and `REQ-IDWR-101` A/B snapshot
;; recovery (`ADR-0147`) layered via lossless 3-hop child delta overlays.
(def ClusterRouterSurfaceJson
  (json-proto ServingIslandContract "./manifests/cluster-router-surface.json"))
(def ClusterRouterRolloutOverlayJson
  (json-proto ServingIslandContract "./manifests/cluster-router-rollout-overlay.json"))
(def ClusterRouterSnapshotOverlayJson
  (json-proto ServingIslandContract "./manifests/cluster-router-snapshot-overlay.json"))
(.def (ClusterRouterBaseProfile. @ [ClusterRouterSurfaceJson ServingIslandBase.]))
(def ClusterRouterRolloutProfile.
  (compose-island-overlay ClusterRouterRolloutOverlayJson ClusterRouterBaseProfile.))
(def ClusterRouterSurfaceProfile.
  (compose-island-overlay ClusterRouterSnapshotOverlayJson ClusterRouterRolloutProfile.))

;; Distributed protocol bridge: generic `bridge-role-buckets` POO slot (`ADR-0149`);
;; `ADR-0139 + ADR-0141` 10-entry base kept immutable; `ADR-0143` quorum failover
;; (`ADR-0146`), `ADR-0145` federated reconciler (`ADR-0147`), `ADR-0148` topology
;; governor (`ADR-0152`), and `ADR-0150` Bloom inventory gossip (`ADR-0155`, via
;; `extra-bridge-role-buckets`) layered as lossless 5-hop child POO delta overlays.
(def DistributedProtocolBridgeJson
  (json-proto ServingIslandContract "./manifests/distributed-protocol-bridge.json"))
(def ProtocolBridgeQuorumOverlayJson
  (json-proto ServingIslandContract "./manifests/protocol-bridge-quorum-overlay.json"))
(def ProtocolBridgeReconcileOverlayJson
  (json-proto ServingIslandContract "./manifests/protocol-bridge-reconcile-overlay.json"))
(def ProtocolBridgeTopologyOverlayJson
  (json-proto ServingIslandContract "./manifests/protocol-bridge-topology-overlay.json"))
(def ProtocolBridgeInventoryOverlayJson
  (json-proto ServingIslandContract "./manifests/protocol-bridge-inventory-overlay.json"))
(.def (DistributedProtocolBridgeBaseProfile. self [DistributedProtocolBridgeJson ServingIslandBase.])
  bridge-role-buckets: +default-bridge-role-buckets+
  compiled-bridge:     (%compile-bridge-index self)
  .effective-routes:   (lambda () (%bridge-ordered-routes self))
  .routes-for-buckets: (lambda (bs) (%bridge-routes-for-buckets self bs))
  .role-buckets:       (lambda () (.ref self 'bridge-role-buckets))
  .classify-path:      (lambda (raw-path)
                         (%bridge-classify-path (.ref self 'compiled-bridge) raw-path))
  .role-path?:         (lambda (bucket raw-path)
                         (%bridge-role-path? (.ref self 'compiled-bridge) bucket raw-path))
  .primary-route?:     (lambda (method raw-path)
                         (%bridge-primary-route? (.ref self 'compiled-bridge) method raw-path))
  .lookup:             (lambda (method raw-path idwr-present?)
                         (%bridge-index-lookup (.ref self 'compiled-bridge) method raw-path idwr-present?))
  .summary:            (lambda () (%bridge-index-summary self)))
(def DistributedProtocolBridgeQuorumProfile.
  (compose-island-overlay ProtocolBridgeQuorumOverlayJson DistributedProtocolBridgeBaseProfile.))
(def DistributedProtocolBridgeReconcileProfile.
  (compose-island-overlay ProtocolBridgeReconcileOverlayJson DistributedProtocolBridgeQuorumProfile.))
(def DistributedProtocolBridgeTopologyProfile.
  (compose-island-overlay
    (proto-compose (.o extra-bridge-role-buckets: '((topology . "bridge-primary-topology-")))
                   ProtocolBridgeTopologyOverlayJson)
    DistributedProtocolBridgeReconcileProfile.))
(def DistributedProtocolBridgeProfile.
  (compose-island-overlay
    (proto-compose (.o extra-bridge-role-buckets: '((inventory . "bridge-primary-inventory-")))
                   ProtocolBridgeInventoryOverlayJson)
    DistributedProtocolBridgeTopologyProfile.))

;; REQ-IDWR-96..98 stateful handoff surface inherits all behavior from `ServingIslandBase.`.
(def ClusterStateHandoffSurfaceJson
  (json-proto ServingIslandContract "./manifests/cluster-state-handoff-surface.json"))
(.def (ClusterStateHandoffSurfaceProfile. @ [ClusterStateHandoffSurfaceJson ServingIslandBase.])
  summary-include-delete?: #f
  summary-include-orders?: #f)

(def GovernanceDefaultsJson
  (json-proto ServingGovernanceBudgetContract "./manifests/governance-defaults.json"))
(.def (GovernanceDefaultsProfile. @ [GovernanceDefaultsJson GovernanceDefaultsBase.]))

;;; =========================================================================
;;; 3. Active Island Constants & 1-Line Procedural POO Delegations
;;; =========================================================================

(def +active-island-profiles+
  (list IslandMicrokernelProfile. IslandEmmuProfile. IslandMeshProfile.))

(def +compiled-manifest+            (%build-manifest-list +active-island-profiles+))
(def +compiled-order-constraints+   (%build-order-constraints +active-island-profiles+))
(def +compiled-reserved-namespaces+ (%build-reserved-namespace-pairs +active-island-profiles+))

(def +island-one-count+   (length (island-effective-routes IslandMicrokernelProfile.)))
(def +island-two-count+   (length (island-effective-routes IslandEmmuProfile.)))
(def +island-three-count+ (length (island-effective-routes IslandMeshProfile.)))
(def +total-count+        (+ +island-one-count+ +island-two-count+ +island-three-count+))

(def (%i2-slot i) (vector-ref (:- (.ref IslandEmmuProfile. 'compiled-island-two) :vector) i))
(def (%i3-slot i) (vector-ref (:- (.ref IslandMeshProfile. 'compiled-island-three) :vector) i))

(def (proto-serving-route-manifest)  +compiled-manifest+)
(def (proto-island-order-constraints) +compiled-order-constraints+)
(def (proto-all-reserved-namespaces) +compiled-reserved-namespaces+)

(def (proto-island-reserved-namespaces (island : :string))
  (cond
   ((string=? island "microkernel") (island-effective-reserved-namespaces IslandMicrokernelProfile.))
   ((string=? island "emmu")        (island-effective-reserved-namespaces IslandEmmuProfile.))
   ((string=? island "idwr")        (island-effective-reserved-namespaces IslandMeshProfile.))
   (else '())))

(def (proto-island-manifest-count (island : :string))
  (cond
   ((string=? island "microkernel") +island-one-count+)
   ((string=? island "emmu")        +island-two-count+)
   ((string=? island "idwr")        +island-three-count+)
   (else 0)))

(def (proto-total-manifest-count) +total-count+)

(def (proto-island-two-tenant-post-routes) (%i2-slot 0))
(def (proto-island-two-reaper-post-routes) (%i2-slot 1))
(def (proto-island-two-post-routes)        (append (%i2-slot 0) (%i2-slot 1)))
(def (proto-island-two-get-routes)         (%i2-slot 2))
(def (proto-island-two-sse-stream-routes)  (%i2-slot 3))
(def (proto-island-two-routes-by-adr (adr : :string)) (.call IslandEmmuProfile. .routes-by-adr adr))
(def (proto-island-two-route-lookup method path)      (.call IslandEmmuProfile. .lookup method path))

(def (proto-idwr-emmu-exact-routes)                    (%i3-slot 0))
(def (proto-island-three-packstore-admin-post-routes)  (%i3-slot 1))
(def (proto-island-three-prefix-post-routes)           (%i3-slot 18))
(def (proto-island-three-prefix-get-routes)            (%i3-slot 2))
(def (proto-island-three-probe-get-routes)             (%i3-slot 3))
(def (proto-island-three-packstore-tenant-post-routes) (%i3-slot 4))
(def (proto-island-three-operator-post-routes)         (%i3-slot 5))
(def (proto-island-three-admin-legacy-post-routes)     (%i3-slot 6))
(def (proto-island-three-admin-legacy-get-routes)      (%i3-slot 7))
(def (proto-island-three-standard-post-routes)         (%i3-slot 8))
(def (proto-island-three-standard-get-routes)          (%i3-slot 9))
(def (proto-island-three-standard-delete-routes)       (%i3-slot 10))
(def (proto-island-three-optional-u32-post-routes)     (%i3-slot 11))
(def (proto-island-three-required-u32-post-routes)     (%i3-slot 12))
(def (proto-island-three-total-post-count)             (%i3-slot 19))
(def (proto-island-three-total-get-count)              (%i3-slot 20))
(def (proto-island-three-total-delete-count)           (%i3-slot 21))
(def (proto-island-three-total-live-count)             (+ (%i3-slot 19) (%i3-slot 20) (%i3-slot 21)))
(def (proto-island-three-managed-path? path)           (.call IslandMeshProfile. .managed-path? path))
(def (proto-island-three-route-lookup method raw-path) (.call IslandMeshProfile. .lookup method raw-path))
(def (proto-island-three-route-role method raw-path)   (.call IslandMeshProfile. .role method raw-path))
(def (proto-island-three-route-allowed? method path)   (.call IslandMeshProfile. .allowed? method path))
(def (proto-island-three-route-deprecated? raw-path)   (.call IslandMeshProfile. .deprecated? raw-path))
(def (proto-island-three-route-successor raw-path)     (.call IslandMeshProfile. .successor raw-path))

(def (proto-cli-mesh-canonical-flags)            (.call CliMeshFlagsProfile. .canonical-flags))
(def (proto-cli-mesh-all-flags)                  (.call CliMeshFlagsProfile. .all-flags))
(def (proto-cli-serve-flag-env-alist)            (.call CliServeFlagsProfile. .flag-env-alist))
(def (proto-format-cli-serve-usage)              (.call CliServeFlagsProfile. .format-usage))
(def (proto-format-cli-mesh-usage)               (.call CliMeshFlagsProfile. .format-usage))
(def (proto-cli-router-canonical-flags)          (.call CliRouterFlagsProfile. .canonical-flags))
(def (proto-cli-router-all-flags)                (.call CliRouterFlagsProfile. .all-flags))
(def (proto-format-cli-router-usage)             (.call CliRouterFlagsProfile. .format-usage))
(def (proto-cluster-router-routes)               (.call ClusterRouterSurfaceProfile. .routes))
(def (proto-cluster-router-route-lookup m p)     (.call ClusterRouterSurfaceProfile. .lookup m p))
(def (proto-cluster-router-surface-summary)      (.call ClusterRouterSurfaceProfile. .summary))
(def (proto-protocol-bridge-routes)              (.call DistributedProtocolBridgeProfile. .routes))
(def (proto-protocol-bridge-routes-for-buckets bs) (.call DistributedProtocolBridgeProfile. .routes-for-buckets bs))
(def (proto-protocol-bridge-role-buckets)        (.call DistributedProtocolBridgeProfile. .role-buckets))
(def (proto-protocol-bridge-classify-path p)     (.call DistributedProtocolBridgeProfile. .classify-path p))
(def (proto-protocol-bridge-role-path? b p)      (.call DistributedProtocolBridgeProfile. .role-path? b p))
(def (proto-protocol-bridge-primary-route? m p)  (.call DistributedProtocolBridgeProfile. .primary-route? m p))
(def (proto-protocol-bridge-route-lookup m p i)  (.call DistributedProtocolBridgeProfile. .lookup m p i))
(def (proto-protocol-bridge-surface-summary)     (.call DistributedProtocolBridgeProfile. .summary))
(def (proto-cluster-state-handoff-routes)        (.call ClusterStateHandoffSurfaceProfile. .routes))
(def (proto-cluster-state-handoff-route-lookup m p) (.call ClusterStateHandoffSurfaceProfile. .lookup m p))
(def (proto-cluster-state-handoff-surface-summary)  (.call ClusterStateHandoffSurfaceProfile. .summary))
(def (proto-governance-ref slot)                 (.ref GovernanceDefaultsProfile. slot))

;;; =========================================================================
;;; 4. Verification Entrypoints, Extension Gate & Discovery Serialization
;;; =========================================================================

(def (verify-reserved-namespace-isolation
       (manifest (proto-serving-route-manifest))
       (reserved-pairs +compiled-reserved-namespaces+))
  (%verify-reserved-namespace-isolation manifest reserved-pairs))

(def (verify-manifest-disjoint-and-ordered
       (manifest (proto-serving-route-manifest))
       constraints: (constraints (proto-island-order-constraints))
       reserved:    (reserved +compiled-reserved-namespaces+))
  (%verify-manifest-disjoint-and-ordered manifest constraints reserved))

(def (validate-island-manifest-extension parent-proto json-datum
                                         source: (source "<runtime-extension>"))
  (with-catch
    (lambda (e)
      (values #f #f (hash ("ok" #f)
                          ("error" "json-proto-schema-error")
                          ("detail" (error-message e)))))
    (lambda ()
      (let* ((composed  (compose-island-overlay json-datum parent-proto source: source))
             (target-nm (.ref parent-proto 'island-name)))
        (if (not (string=? (.ref composed 'island-name) target-nm))
          (values #f #f (hash ("ok" #f)
                              ("error" "island-name-mismatch")
                              ("expected" target-nm)
                              ("got" (.ref composed 'island-name))))
          (let* ((new-routes (island-effective-routes composed))
                 (new-ord    (island-effective-order-constraints composed))
                 (new-ns     (island-effective-reserved-namespaces composed))
                 (other-isls (filter (lambda (isl)
                                       (not (string=? (.ref isl 'island-name) target-nm)))
                                     +active-island-profiles+))
                 (ext-man    (append
                               (%build-manifest-list other-isls)
                               (map (lambda (e) (%route-entry->manifest-hash target-nm e))
                                    new-routes)))
                 (ext-cs     (append
                               (%build-order-constraints other-isls)
                               (map (lambda (c) (cons (.ref c 'before) (.ref c 'after)))
                                    new-ord)))
                 (ext-ns     (append
                               (%build-reserved-namespace-pairs other-isls)
                               (map (lambda (ns) (cons target-nm ns)) new-ns)))
                 (ver        (%verify-manifest-disjoint-and-ordered ext-man ext-cs ext-ns))
                 (ok?        (and (hash-get ver "disjoint")
                                  (hash-get ver "namespaces_isolated")
                                  (= (hash-get ver "duplicate_count") 0)
                                  (hash-get ver "all_order_constraints_ok"))))
            (if ok?
              (values #t composed (hash ("ok" #t)
                                        ("island_id" (.ref composed 'island-id))
                                        ("extends" (.ref composed 'extends))
                                        ("island_name" target-nm)
                                        ("island_route_count" (length new-routes))
                                        ("island_reserved_namespace_count" (length new-ns))
                                        ("verification" ver)))
              (values #f #f (hash ("ok" #f)
                                  ("error" (cond
                                            ((not (hash-get ver "disjoint")) "cross-island-prefix-collision")
                                            ((not (hash-get ver "namespaces_isolated")) "reserved-namespace-violation")
                                            ((> (hash-get ver "duplicate_count") 0) "duplicate-route-prefix")
                                            (else "order-constraint-violated")))
                                  ("verification" ver))))))))))

;; Serializable runtime HTTP discovery snapshot projected via `proto->json-hash`.
(def (serving-manifest-protos-json)
  (hash ("schema" "kontinuum.json-proto.serving-manifest.v1")
        ("total_manifest_entries" +total-count+)
        ("island_counts"
         (hash ("microkernel" +island-one-count+)
               ("emmu" +island-two-count+)
               ("idwr" +island-three-count+)))
        ("island_two_surface"
         (hash ("tenant_post" (length (%i2-slot 0)))
               ("reaper_post" (length (%i2-slot 1)))
               ("total_post" (+ (length (%i2-slot 0)) (length (%i2-slot 1))))
               ("total_get" (length (%i2-slot 2)))
               ("sse_stream" (length (%i2-slot 3)))))
        ("island_three_surface"
         (hash ("prefix_post" (length (%i3-slot 18)))
               ("prefix_get" (length (%i3-slot 2)))
               ("probe_get" (length (%i3-slot 3)))
               ("standard_post" (length (%i3-slot 8)))
               ("standard_get" (length (%i3-slot 9)))
               ("standard_delete" (length (%i3-slot 10)))
               ("required_u32_post" (length (%i3-slot 12)))
               ("optional_u32_post" (length (%i3-slot 11)))
               ("total_post" (%i3-slot 19))
               ("total_get" (%i3-slot 20))
               ("total_delete" (%i3-slot 21))
               ("total_live_routes" (proto-island-three-total-live-count))))
        ("reserved_namespaces"
         (hash ("microkernel" (proto-island-reserved-namespaces "microkernel"))
               ("emmu"        (proto-island-reserved-namespaces "emmu"))
               ("idwr"        (proto-island-reserved-namespaces "idwr"))
               ("total"       (length +compiled-reserved-namespaces+))))
        ("islands"
         (list (proto->json-hash ServingIslandContract IslandMicrokernelProfile.)
               (proto->json-hash ServingIslandContract IslandEmmuProfile.)
               (proto->json-hash ServingIslandContract IslandMeshProfile.)))
        ("cluster_router"
         (hash ("summary" (proto-cluster-router-surface-summary))
               ("surface" (proto->json-hash ServingIslandContract ClusterRouterSurfaceProfile.))))
        ("protocol_bridge"
         (hash ("summary" (proto-protocol-bridge-surface-summary))
               ("surface" (proto->json-hash ServingIslandContract DistributedProtocolBridgeProfile.))))
        ("cluster_state_handoff"
         (hash ("summary" (proto-cluster-state-handoff-surface-summary))
               ("surface" (proto->json-hash ServingIslandContract ClusterStateHandoffSurfaceProfile.))))
        ("cli"
         (hash ("serve"  (proto->json-hash CliSubcommandContract CliServeFlagsProfile.))
               ("mesh"   (proto->json-hash CliSubcommandContract CliMeshFlagsProfile.))
               ("router" (proto->json-hash CliSubcommandContract CliRouterFlagsProfile.))))
        ("governance"
         (proto->json-hash ServingGovernanceBudgetContract GovernanceDefaultsProfile.))
        ("verification" (verify-manifest-disjoint-and-ordered))))
