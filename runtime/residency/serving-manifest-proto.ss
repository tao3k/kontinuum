;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Single-Source-of-Truth L1 `json-proto` Serving Plane & CLI Manifest
;;; Registry (`runtime/residency/serving-manifest-proto.ss`, `ADR-0137`,
;;; `REQ-JPROTO-2..3`).
;;;
;;; Strictly ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;; All 3 serving islands (`microkernel`, `emmu`, `idwr`), all `sub-routes`
;;; under `/v1/8d/*` and `/v1/mesh/*`, all `ADR-0134` & `REQ-IDWR-93..94`
;;; standard serving / protocol-registry / zero-8D admin routes, all
;;; `kontinuum` CLI flag tables, and governance ceiling defaults are decoded
;;; at compile time from L1 JSON files under `./manifests/*.json` via
;;; `json-proto` and composed using ordinary Yuanxu POO prototype inheritance
;;; `(@ [ChildJson Parent.])`.
;;;
;;; Runtime extensions can be validated fail-closed via
;;; `validate-island-manifest-extension` (schema + duplicate `(method, path)`
;;; + cross-island prefix disjointness + intra-island strict order constraints).

(import (only-in :clan/poo/object .call .def .o .ref .slot? object?)
        :tao3k/kontinuum/runtime/residency/json-proto-codec)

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
  DistributedProtocolBridgeProfile.
  ClusterStateHandoffSurfaceProfile.
  GovernanceDefaultsProfile.
  ;; Prototype Composition Helpers
  compose-island-overlay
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
  ;; CLI, Cluster Router (REQ-IDWR-95) & Governance Defaults Derived Accessors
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
  proto-protocol-bridge-primary-route?
  proto-protocol-bridge-handoff-path?
  proto-protocol-bridge-quorum-path?
  proto-protocol-bridge-reconcile-path?
  proto-protocol-bridge-protocol-path?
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
      (list 'island-id               ProtoNonEmptyString                  "island-base")
      (list 'extends                 ProtoString                          "")
      (list 'island-name             (ProtoEnum +allowed-islands+)        "idwr")
      (list 'plane                   ProtoString                          "plane-three")
      (list 'description             ProtoString                          "")
      (list 'default-tenant-seal     (ProtoEnum +allowed-seal-modes+)     "none")
      (list 'strict-allowlist          ProtoBool                            #t)
      (list 'reserved-namespaces       (ProtoList ProtoNonEmptyString)      '())
      (list 'extra-reserved-namespaces (ProtoList ProtoNonEmptyString)      '())
      (list 'order-constraints         (ProtoList OrderConstraintContract)  '())
      (list 'extra-order-constraints (ProtoList OrderConstraintContract)  '())
      (list 'routes                  (ProtoList ServingRouteEntryContract) '())
      (list 'extra-routes            (ProtoList ServingRouteEntryContract) '())
      (list 'sub-routes              (ProtoList ServingRouteEntryContract) '())
      (list 'extra-sub-routes        (ProtoList ServingRouteEntryContract) '()))))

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
      (list 'schema-id                  ProtoNonEmptyString "kontinuum-serving-governance-defaults")
      (list 'server-max-module-loc      ProtoInteger        800)
      (list 'head-bank-core-loc-ceiling ProtoInteger        600)
      (list 'async-wave-core-loc-ceiling ProtoInteger       600)
      (list 'sole-exe-slot-count        ProtoInteger        1)
      (list 'min-subpackage-count       ProtoInteger        11)
      (list 'tenant-domain-min          ProtoInteger        1)
      (list 'tenant-domain-max          ProtoInteger        4294967295)
      (list 'http-max-request-target-len ProtoInteger       2048)
      (list 'default-spawn-overhead-us  ProtoInteger        25)
      (list 'ctx-max-span-tokens        ProtoInteger        262144))))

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

;; Lossless multi-level POO overlay composer (`ADR-0146`, `REQ-JPROTO-26`):
;; accumulates `extra-{routes,sub-routes,order-constraints,reserved-namespaces}`
;; across arbitrary inheritance depth so extending an already-extended island
;; prototype never drops intermediate delta layers (unless the child replaces
;; the corresponding base slot explicitly).
(def (%merge-extra-slot layer parent base-slot extra-slot)
  (let ((add (if (.slot? layer extra-slot) (.ref layer extra-slot) '())))
    (if (.slot? layer base-slot)
      add
      (append (.ref parent extra-slot) add))))

(def (compose-island-overlay layer-or-datum parent-proto
                             source: (source "<overlay>"))
  (let* ((layer (if (object? layer-or-datum)
                  layer-or-datum
                  (json-proto-datum ServingIslandContract layer-or-datum source: source)))
         (base  (proto-compose layer parent-proto))
         (er    (%merge-extra-slot layer parent-proto 'routes 'extra-routes))
         (es    (%merge-extra-slot layer parent-proto 'sub-routes 'extra-sub-routes))
         (eo    (%merge-extra-slot layer parent-proto 'order-constraints 'extra-order-constraints))
         (en    (%merge-extra-slot layer parent-proto 'reserved-namespaces 'extra-reserved-namespaces)))
    (proto-compose
      (.o extra-routes: er
          extra-sub-routes: es
          extra-order-constraints: eo
          extra-reserved-namespaces: en)
      base)))

;; Compile-time embedded L1 JSON prototypes composed via POO inheritance.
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

;; Standalone cluster router EPP surface: `REQ-IDWR-95..99` 22-entry parent kept
;; immutable; `REQ-IDWR-100` rolling upgrade (`ADR-0146`) and `REQ-IDWR-101` A/B
;; snapshot recovery (`ADR-0147`) layered via lossless 3-hop child delta overlays.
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

;; Distributed protocol bridge: `ADR-0139 + ADR-0141` 10-entry base kept immutable;
;; `ADR-0143` quorum failover (`ADR-0146`) and `ADR-0145` federated reconciler
;; (`ADR-0147`) layered via lossless 3-hop child delta overlays.
(def DistributedProtocolBridgeJson
  (json-proto ServingIslandContract "./manifests/distributed-protocol-bridge.json"))
(def ProtocolBridgeQuorumOverlayJson
  (json-proto ServingIslandContract "./manifests/protocol-bridge-quorum-overlay.json"))
(def ProtocolBridgeReconcileOverlayJson
  (json-proto ServingIslandContract "./manifests/protocol-bridge-reconcile-overlay.json"))
(.def (DistributedProtocolBridgeBaseProfile. self [DistributedProtocolBridgeJson ServingIslandBase.])
  compiled-bridge:   (%compile-bridge-index self)
  .effective-routes: (lambda () (%bridge-ordered-routes self))
  .primary-route?:   (lambda (method raw-path)
                       (%bridge-primary-route? (.ref self 'compiled-bridge) method raw-path))
  .handoff-path?:    (lambda (raw-path)
                       (%bridge-path-in-tbl? (.ref self 'compiled-bridge) 3 raw-path))
  .quorum-path?:     (lambda (raw-path)
                       (%bridge-path-in-tbl? (.ref self 'compiled-bridge) 4 raw-path))
  .reconcile-path?:  (lambda (raw-path)
                       (%bridge-path-in-tbl? (.ref self 'compiled-bridge) 5 raw-path))
  .protocol-path?:   (lambda (raw-path)
                       (%bridge-protocol-path? (.ref self 'compiled-bridge) raw-path))
  .lookup:           (lambda (method raw-path idwr-present?)
                       (%bridge-index-lookup (.ref self 'compiled-bridge) method raw-path idwr-present?))
  .summary:          (lambda () (%bridge-index-summary self)))
(def DistributedProtocolBridgeQuorumProfile.
  (compose-island-overlay ProtocolBridgeQuorumOverlayJson DistributedProtocolBridgeBaseProfile.))
(def DistributedProtocolBridgeProfile.
  (compose-island-overlay ProtocolBridgeReconcileOverlayJson DistributedProtocolBridgeQuorumProfile.))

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
;;; 2. String & Path Helpers
;;; =========================================================================

(def (%has-prefix? (pfx : :string) (s : :string))
  (let ((pn (string-length pfx)))
    (and (fx>= (string-length s) pn)
         (string=? (substring s 0 pn) pfx))))

(def (%prefixes-overlap? (a : :string) (b : :string))
  (or (%has-prefix? a b)
      (%has-prefix? b a)))

(def (proto-strip-query (raw : :string))
  (let ((n (string-length raw)))
    (let lp ((i 0))
      (cond
       ((fx>= i n) raw)
       ((char=? (string-ref raw i) #\?) (substring raw 0 i))
       (else (lp (fx+ i 1)))))))

;; Strict single-segment item match for `prefix-item` routes (`ADR-0147`, Audit `F24`):
;; rejects empty `{id}`, exact dot-segments `.` and `..`, embedded `/`, `\`, `%`,
;; `#`, `?`, whitespace/control (`<= 0x20`), and DEL (`0x7f`) across all islands
;; and `cluster-router-epp` while allowing versioned dots like `v1.0`.
(def (proto-prefix-item-match? (pfx : :string) (path : :string))
  (let ((pn (string-length pfx))
        (sn (string-length path)))
    (and (fx> sn pn)
         (string=? (substring path 0 pn) pfx)
         (let ((seg-len (fx- sn pn)))
           (and (not (and (fx= seg-len 1) (char=? (string-ref path pn) #\.)))
                (not (and (fx= seg-len 2)
                          (char=? (string-ref path pn) #\.)
                          (char=? (string-ref path (fx+ pn 1)) #\.)))
                (let lp ((i pn))
                  (if (fx>= i sn)
                    #t
                    (let* ((c  (string-ref path i))
                           (ci (char->integer c)))
                      (if (or (fx<= ci 32) (fx= ci 127)
                              (char=? c #\/) (char=? c #\\)
                              (char=? c #\%) (char=? c #\#) (char=? c #\?))
                        #f
                        (lp (fx+ i 1)))))))))))

(def (%seal->sym (s : :string))
  (cond
   ((string=? s "required-u32")    'required-u32)
   ((string=? s "optional-u32")    'optional-u32)
   ((string=? s "operator-reaper") 'operator-reaper)
   ((string=? s "admin-bearer")    'admin-bearer)
   (else                           'none)))

(def (%role->sym (s : :string))
  (string->symbol s))

(def (%mp-key (method : :string) (path : :string))
  (string-append method " " path))

;;; =========================================================================
;;; 3. Prototype Inheritance Flattening
;;; =========================================================================

(def (island-effective-routes proto)
  (append (.ref proto 'routes) (.ref proto 'extra-routes)))

(def (island-effective-sub-routes proto)
  (append (.ref proto 'sub-routes) (.ref proto 'extra-sub-routes)))

(def (island-effective-order-constraints proto)
  (append (.ref proto 'order-constraints) (.ref proto 'extra-order-constraints)))

(def (island-effective-reserved-namespaces proto)
  (append (.ref proto 'reserved-namespaces) (.ref proto 'extra-reserved-namespaces)))

(def (%build-reserved-namespace-pairs islands)
  (let lp ((xs islands) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((isl  (car xs))
             (name (.ref isl 'island-name)))
        (lp (cdr xs)
            (let nlp ((ns (island-effective-reserved-namespaces isl)) (a acc))
              (if (null? ns)
                a
                (nlp (cdr ns) (cons (cons name (car ns)) a)))))))))

(def (%route-entry->manifest-hash (island-name : :string) entry)
  (hash ("island" island-name)
        ("prefix" (.ref entry 'path))
        ("match"  (.ref entry 'match))
        ("adr"    (.ref entry 'adr))))

(def (%build-manifest-list islands)
  (let lp ((xs islands) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((isl  (car xs))
             (name (.ref isl 'island-name)))
        (lp (cdr xs)
            (let rlp ((rs (island-effective-routes isl)) (a acc))
              (if (null? rs)
                a
                (rlp (cdr rs) (cons (%route-entry->manifest-hash name (car rs)) a)))))))))

(def (%build-order-constraints islands)
  (let lp ((xs islands) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((isl (car xs))
             (cs  (island-effective-order-constraints isl)))
        (lp (cdr xs)
            (let clp ((ys cs) (a acc))
              (if (null? ys)
                a
                (clp (cdr ys)
                     (cons (cons (.ref (car ys) 'before) (.ref (car ys) 'after)) a)))))))))

;;; =========================================================================
;;; 4. Pre-Compiled O(1) Lookup Tables & Derived Lists
;;; =========================================================================

(def +active-island-profiles+
  (list IslandMicrokernelProfile. IslandEmmuProfile. IslandMeshProfile.))

(def +compiled-manifest+
  (%build-manifest-list +active-island-profiles+))

(def +compiled-order-constraints+
  (%build-order-constraints +active-island-profiles+))

(def +compiled-reserved-namespaces+
  (%build-reserved-namespace-pairs +active-island-profiles+))

(def +island-one-count+ (length (island-effective-routes IslandMicrokernelProfile.)))
(def +island-two-count+ (length (island-effective-routes IslandEmmuProfile.)))
(def +island-three-count+ (length (island-effective-routes IslandMeshProfile.)))
(def +total-count+ (+ +island-one-count+ +island-two-count+ +island-three-count+))

;; Lazy Island-2 index compiler inherited by `IslandEmmuCoreProfile.` & overlays (`ADR-0146`).
(def (%compile-island-two-index proto)
  (let ((tenant-posts '()) (reaper-posts '()) (gets '())
        (sse-posts '()) (query-gets '()) (exact-tbl (make-hash-table)))
    (for-each
      (lambda (e)
        (let ((p (.ref e 'path)) (m (.ref e 'match)) (meths (.ref e 'methods))
              (seal (.ref e 'tenant-seal)) (sse? (.ref e 'sse)))
          (when (member "POST" meths)
            (let* ((tag  (if (string=? seal "operator-reaper") 'reaper-post 'tenant-post))
                   (add! (lambda (rp)
                           (hash-put! exact-tbl (%mp-key "POST" rp) tag)
                           (if (eq? tag 'reaper-post)
                             (set! reaper-posts (cons rp reaper-posts))
                             (set! tenant-posts (cons rp tenant-posts))))))
              (add! p)
              (cond
               ((string=? m "exact+stream")
                (let ((sp (string-append p "/stream")))
                  (add! sp)
                  (when sse? (set! sse-posts (cons sp sse-posts)))))
               (sse? (set! sse-posts (cons p sse-posts))))))
          (when (member "GET" meths)
            (set! gets (cons p gets))
            (if (string=? m "exact+query")
              (begin
                (hash-put! exact-tbl (%mp-key "GET" p) 'get-query)
                (set! query-gets (cons (string-append p "?") query-gets)))
              (hash-put! exact-tbl (%mp-key "GET" p) 'get-exact)))))
      (island-effective-routes proto))
    (vector (reverse tenant-posts) (reverse reaper-posts) (reverse gets)
            (reverse sse-posts) (reverse query-gets) exact-tbl)))

(def (%island-routes-by-adr proto (adr : :string))
  (let lp ((xs (island-effective-routes proto)) (acc '()))
    (if (null? xs)
      (reverse acc)
      (lp (cdr xs)
          (if (string=? (.ref (car xs) 'adr) adr)
            (cons (.ref (car xs) 'path) acc)
            acc)))))

(def (%island-two-lookup idx method path)
  (and (string? method) (string? path)
       (or (hash-get (vector-ref idx 5) (%mp-key method path))
           (and (string=? method "GET")
                (let lp ((ps (vector-ref idx 4)))
                  (cond ((null? ps) #f)
                        ((%has-prefix? (car ps) path) 'get-query)
                        (else (lp (cdr ps)))))))))

;; Lazy Island-3 index compiler inherited by `IslandMeshCoreProfile.` & overlays (`ADR-0146`).
(def (%compile-island-three-index proto)
  (let ((emmu-exact '()) (pack-adm-post '()) (prefix-get '()) (probe-get '())
        (pack-tenant-post '()) (operator-post '()) (admin-leg-post '()) (admin-leg-get '())
        (std-post '()) (std-get '()) (std-delete '()) (opt-u32-post '()) (req-u32-post '())
        (exact-seal-tbl (make-hash-table)) (exact-role-tbl (make-hash-table))
        (item-entries '()) (managed-exact (make-hash-table)) (dep-tbl (make-hash-table)))
    (def (record-meta! e)
      (when (.ref e 'deprecated)
        (hash-put! dep-tbl (.ref e 'path) (.ref e 'successor))))
    (def (record-dispatch! e)
      (let ((p (.ref e 'path)) (m (.ref e 'match)) (meths (.ref e 'methods))
            (seal (%seal->sym (.ref e 'tenant-seal))) (role (%role->sym (.ref e 'role))))
        (record-meta! e)
        (cond
         ((string=? m "exact")
          (hash-put! managed-exact p #t)
          (for-each
            (lambda (meth)
              (let ((k (%mp-key meth p)))
                (hash-put! exact-seal-tbl k seal)
                (hash-put! exact-role-tbl k role)))
            meths)
          (when (member "POST" meths)
            (cond ((eq? seal 'required-u32) (set! req-u32-post (cons p req-u32-post)))
                  ((eq? seal 'optional-u32) (set! opt-u32-post (cons p opt-u32-post))))))
         ((string=? m "prefix-item")
          (set! item-entries (cons (vector p meths seal role) item-entries))))))
    (for-each
      (lambda (e)
        (record-meta! e)
        (unless (string=? (.ref e 'match) "prefix")
          (record-dispatch! e)
          (when (string=? (.ref e 'role) "probe-get")
            (set! probe-get (cons (.ref e 'path) probe-get)))))
      (.ref proto 'routes))
    (for-each
      (lambda (e)
        (record-dispatch! e)
        (let ((p (.ref e 'path)) (r (.ref e 'role)) (ms (.ref e 'methods)))
          (when (member "POST" ms)
            (cond
             ((string=? r "tenant-emmu-post")      (set! emmu-exact (cons p emmu-exact)))
             ((string=? r "tenant-packstore-post") (set! pack-adm-post (cons p pack-adm-post)) (set! pack-tenant-post (cons p pack-tenant-post)))
             ((string=? r "operator-post")         (set! pack-adm-post (cons p pack-adm-post)) (set! operator-post (cons p operator-post)))
             ((string=? r "admin-bearer-post")     (set! pack-adm-post (cons p pack-adm-post)) (set! admin-leg-post (cons p admin-leg-post)))))
          (when (member "GET" ms)
            (set! prefix-get (cons p prefix-get))
            (when (string=? r "admin-bearer-get") (set! admin-leg-get (cons p admin-leg-get))))))
      (island-effective-sub-routes proto))
    (for-each
      (lambda (e)
        (record-dispatch! e)
        (let ((p (.ref e 'path)) (ms (.ref e 'methods)))
          (when (member "POST" ms)   (set! std-post   (cons p std-post)))
          (when (member "GET" ms)    (set! std-get    (cons p std-get)))
          (when (member "DELETE" ms) (set! std-delete (cons p std-delete)))))
      (.ref proto 'extra-routes))
    (let* ((em (reverse emmu-exact)) (pa (reverse pack-adm-post))
           (pg (reverse prefix-get)) (pr (reverse probe-get))
           (sp (reverse std-post))   (sg (reverse std-get)) (sd (reverse std-delete))
           (pp (append em pa)))
      (vector em pa pg pr (reverse pack-tenant-post) (reverse operator-post)
              (reverse admin-leg-post) (reverse admin-leg-get) sp sg sd
              (reverse opt-u32-post) (reverse req-u32-post)
              exact-seal-tbl exact-role-tbl (reverse item-entries) managed-exact dep-tbl
              pp (+ (length pp) 1 (length sp)) (+ (length pg) (length pr) (length sg)) (length sd)))))

(def +i3-managed-prefixes+
  '("/v1/8d/" "/v1/mesh/" "/admin/" "/v1/responses/" "/v1/protocols/" "/v1/routing/"))

(def (%island-three-managed-path? idx path)
  (and (string? path)
       (let ((clean (proto-strip-query path)))
         (or (and (hash-get (vector-ref idx 16) clean) #t)
             (let lp ((ps +i3-managed-prefixes+))
               (and (pair? ps) (or (%has-prefix? (car ps) clean) (lp (cdr ps)))))))))

(def (%island-three-lookup idx method raw-path tbl-slot val-slot default)
  (if (and (string? method) (string? raw-path))
    (let ((clean (proto-strip-query raw-path)))
      (or (hash-get (vector-ref idx tbl-slot) (%mp-key method clean))
          (%match-prefix-items (vector-ref idx 15) method clean val-slot)
          default))
    default))

(def (%island-three-deprecated? idx raw-path)
  (and (string? raw-path)
       (let ((clean (proto-strip-query raw-path)))
         (or (and (hash-get (vector-ref idx 17) clean) #t)
             (%has-prefix? "/v1/8d/" clean)))))

(def (%island-three-successor idx raw-path)
  (if (not (string? raw-path))
    ""
    (let ((clean (proto-strip-query raw-path)))
      (or (hash-get (vector-ref idx 17) clean)
          (if (%has-prefix? "/v1/8d/" clean) "/v1/responses" "")))))

(def (%i2-slot i) (vector-ref (:- (.ref IslandEmmuProfile. 'compiled-island-two) :vector) i))
(def (%i3-slot i) (vector-ref (:- (.ref IslandMeshProfile. 'compiled-island-three) :vector) i))

;;; =========================================================================
;;; 5. Public Accessors & 1-Line O(1) POO Dispatch Delegations
;;; =========================================================================

(def (proto-serving-route-manifest) +compiled-manifest+)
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

;;; =========================================================================
;;; 6. Inheritable POO Method Implementations & 1-Line Procedural Delegations
;;; =========================================================================

(def (%cli-canonical-entries cli-proto)
  (let lp ((xs (.ref cli-proto 'flags)) (acc '()))
    (if (null? xs)
      (reverse acc)
      (lp (cdr xs)
          (if (string=? (.ref (car xs) 'group) "canonical")
            (cons (car xs) acc)
            acc)))))

(def (%cli-canonical-flags cli-proto)
  (map (lambda (f) (.ref f 'flag)) (%cli-canonical-entries cli-proto)))

(def (%format-flag-token entry)
  (let ((fl (.ref entry 'flag))
        (ah (.ref entry 'arg-hint)))
    (if (fx= (string-length ah) 0)
      (string-append "[" fl "]")
      (string-append "[" fl " " ah "]"))))

(def (%wrap-flag-tokens prefix indent tokens per-line)
  (let ((out (open-output-string)))
    (display prefix out)
    (let lp ((xs tokens) (col 0))
      (when (pair? xs)
        (if (and (fx> col 0) (fx= (fxmodulo col per-line) 0))
          (begin (display "\n" out) (display indent out))
          (when (fx> col 0) (display " " out)))
        (display (car xs) out)
        (lp (cdr xs) (fx+ col 1))))
    (get-output-string out)))

(def (%cli-format-usage cli-proto)
  (let* ((sub  (.ref cli-proto 'subcommand))
         (pfx  (if (%has-prefix? "kontinuum " sub)
                 (string-append "  " sub " ")
                 (string-append "  kontinuum " sub " ")))
         (ind  (make-string (string-length pfx) #\space))
         (toks (append (map %format-flag-token (%cli-canonical-entries cli-proto))
                       (.ref cli-proto 'usage-tail))))
    (%wrap-flag-tokens pfx ind toks (.ref cli-proto 'usage-per-line))))

;; Shared strict single-segment `prefix-item` matcher for all surfaces.
(def (%match-prefix-items items method clean (val-slot 2))
  (let lp ((xs items))
    (cond
     ((null? xs) #f)
     ((and (proto-prefix-item-match? (vector-ref (car xs) 0) clean)
           (or (not method) (member method (vector-ref (car xs) 1))))
      (vector-ref (car xs) val-slot))
     (else (lp (cdr xs))))))

(def (%surface-routes proto)
  (let ((nm (.ref proto 'island-name)))
    (map (lambda (e) (%route-entry->manifest-hash nm e))
         (.call proto .effective-routes))))

(def (%surface-order-pairs proto)
  (map (lambda (c) (cons (.ref c 'before) (.ref c 'after)))
       (island-effective-order-constraints proto)))

(def (%surface-order-ok? proto)
  (let ((rts (%surface-routes proto)))
    (let lp ((xs (%surface-order-pairs proto)))
      (cond
       ((null? xs) #t)
       ((%order-pair-ok? rts (car xs)) (lp (cdr xs)))
       (else #f)))))

;; Generic O(1) route-index compiler inherited lazily by every `ServingIslandBase.` subtype.
(def (%compile-surface-index proto)
  (let ((tbl (make-hash-table)) (items '()) (pc 0) (gc 0) (dc 0))
    (for-each
      (lambda (e)
        (let ((p (.ref e 'path)) (m (.ref e 'match))
              (meths (.ref e 'methods)) (seal (%seal->sym (.ref e 'tenant-seal))))
          (for-each
            (lambda (meth)
              (cond
               ((string=? meth "POST")   (set! pc (fx+ pc 1)))
               ((string=? meth "GET")    (set! gc (fx+ gc 1)))
               ((string=? meth "DELETE") (set! dc (fx+ dc 1)))))
            meths)
          (if (string=? m "prefix-item")
            (set! items (cons (vector p meths seal) items))
            (for-each (lambda (meth) (hash-put! tbl (%mp-key meth p) seal)) meths))))
      (island-effective-routes proto))
    (vector tbl (reverse items) pc gc dc)))

(def (%surface-index-lookup idx method raw-path)
  (and (string? method) (string? raw-path)
       (let* ((clean (proto-strip-query raw-path))
              (hit   (hash-get (vector-ref idx 0) (%mp-key method clean))))
         (or hit (%match-prefix-items (vector-ref idx 1) method clean)))))

(def (%surface-index-summary proto)
  (let* ((idx (:- (.ref proto 'compiled-surface) :vector))
         (pc  (vector-ref idx 2))
         (gc  (vector-ref idx 3))
         (dc  (vector-ref idx 4))
         (rts (%surface-routes proto))
         (out (hash ("manifest_entries" (length rts))
                    ("post_count" pc)
                    ("get_count" gc)
                    ("total_live_routes" (+ pc gc dc)))))
    (when (.ref proto 'summary-include-delete?)
      (hash-put! out "delete_count" dc))
    (when (.ref proto 'summary-include-orders?)
      (let ((cs (%surface-order-pairs proto)))
        (hash-put! out "order_constraint_count" (length cs))
        (hash-put! out "order_constraints_ok" (%surface-order-ok? proto))))
    out))

;; Partition protocol-bridge routes so primary overlays always precede fallback entries.
(def (%bridge-ordered-routes proto)
  (let lp ((xs (island-effective-routes proto)) (prim '()) (fall '()))
    (if (null? xs)
      (append (reverse prim) (reverse fall))
      (let ((e (car xs)))
        (if (%has-prefix? "bridge-primary-" (.ref e 'role))
          (lp (cdr xs) (cons e prim) fall)
          (lp (cdr xs) prim (cons e fall)))))))

;; Specialized 4-way disjoint primary/handoff/quorum/reconcile/fallback index compiler.
(def (%compile-bridge-index proto)
  (let ((ptbl (make-hash-table)) (ftbl (make-hash-table))
        (htbl (make-hash-table)) (qtbl (make-hash-table))
        (rtbl (make-hash-table)) (prtbl (make-hash-table))
        (items '()) (pric 0) (hofc 0) (quoc 0) (recc 0) (falc 0) (pc 0) (gc 0))
    (for-each
      (lambda (e)
        (let* ((p (.ref e 'path)) (m (.ref e 'match)) (meths (.ref e 'methods))
               (role (.ref e 'role))
               (prim? (%has-prefix? "bridge-primary-" role))
               (hoff? (%has-prefix? "bridge-primary-handoff-" role))
               (quor? (%has-prefix? "bridge-primary-quorum-" role))
               (reco? (%has-prefix? "bridge-primary-reconcile-" role))
               (seal (%seal->sym (.ref e 'tenant-seal))))
          (when hoff? (hash-put! htbl p #t))
          (when quor? (hash-put! qtbl p #t))
          (when reco? (hash-put! rtbl p #t))
          (when (and (not hoff?) (not quor?) (not reco?) (not (string=? m "prefix-item")))
            (hash-put! prtbl p #t))
          (for-each
            (lambda (meth)
              (if prim? (set! pric (fx+ pric 1)) (set! falc (fx+ falc 1)))
              (when hoff? (set! hofc (fx+ hofc 1)))
              (when quor? (set! quoc (fx+ quoc 1)))
              (when reco? (set! recc (fx+ recc 1)))
              (cond ((string=? meth "POST") (set! pc (fx+ pc 1)))
                    ((string=? meth "GET")  (set! gc (fx+ gc 1)))))
            meths)
          (cond
           (prim? (for-each (lambda (meth) (hash-put! ptbl (%mp-key meth p) seal)) meths))
           ((string=? m "prefix-item") (set! items (cons (vector p meths seal) items)))
           (else  (for-each (lambda (meth) (hash-put! ftbl (%mp-key meth p) seal)) meths)))))
      (%bridge-ordered-routes proto))
    (vector ptbl ftbl (reverse items) htbl qtbl rtbl prtbl pric hofc quoc recc falc pc gc)))

(def (%bridge-primary-route? idx method raw-path)
  (and (string? method) (string? raw-path)
       (and (hash-get (vector-ref idx 0) (%mp-key method (proto-strip-query raw-path))) #t)))

(def (%bridge-path-in-tbl? idx tbl-slot raw-path)
  (and (string? raw-path) (hash-get (vector-ref idx tbl-slot) (proto-strip-query raw-path)) #t))

(def (%bridge-protocol-path? idx raw-path)
  (and (string? raw-path)
       (let ((clean (proto-strip-query raw-path)))
         (or (and (hash-get (vector-ref idx 6) clean) #t)
             (and (%match-prefix-items (vector-ref idx 2) #f clean) #t)))))

(def (%bridge-index-lookup idx method raw-path idwr-present?)
  (and (string? method) (string? raw-path)
       (let* ((clean (proto-strip-query raw-path))
              (k     (%mp-key method clean))
              (phit  (hash-get (vector-ref idx 0) k)))
         (cond
          (phit phit)
          (idwr-present? #f)
          ((hash-get (vector-ref idx 1) k) => values)
          (else (%match-prefix-items (vector-ref idx 2) method clean))))))

(def (%bridge-index-summary proto)
  (let* ((idx (:- (.ref proto 'compiled-bridge) :vector))
         (pc  (vector-ref idx 12))
         (gc  (vector-ref idx 13))
         (cs  (%surface-order-pairs proto)))
    (hash ("manifest_entries" (length (%surface-routes proto)))
          ("primary_count" (vector-ref idx 7))
          ("handoff_count" (vector-ref idx 8))
          ("quorum_count" (vector-ref idx 9))
          ("reconcile_count" (vector-ref idx 10))
          ("fallback_count" (vector-ref idx 11))
          ("post_count" pc)
          ("get_count" gc)
          ("total_live_routes" (+ pc gc))
          ("order_constraint_count" (length cs))
          ("order_constraints_ok" (%surface-order-ok? proto)))))

;; Thin 1-line procedural delegations onto the POO prototypes above.
(def (proto-cli-mesh-canonical-flags)          (.call CliMeshFlagsProfile. .canonical-flags))
(def (proto-cli-mesh-all-flags)                (.call CliMeshFlagsProfile. .all-flags))
(def (proto-cli-serve-flag-env-alist)          (.call CliServeFlagsProfile. .flag-env-alist))
(def (proto-format-cli-serve-usage)            (.call CliServeFlagsProfile. .format-usage))
(def (proto-format-cli-mesh-usage)             (.call CliMeshFlagsProfile. .format-usage))
(def (proto-cli-router-canonical-flags)        (.call CliRouterFlagsProfile. .canonical-flags))
(def (proto-cli-router-all-flags)              (.call CliRouterFlagsProfile. .all-flags))
(def (proto-format-cli-router-usage)           (.call CliRouterFlagsProfile. .format-usage))
(def (proto-cluster-router-routes)             (.call ClusterRouterSurfaceProfile. .routes))
(def (proto-cluster-router-route-lookup m p)   (.call ClusterRouterSurfaceProfile. .lookup m p))
(def (proto-cluster-router-surface-summary)    (.call ClusterRouterSurfaceProfile. .summary))
(def (proto-protocol-bridge-routes)            (.call DistributedProtocolBridgeProfile. .routes))
(def (proto-protocol-bridge-primary-route? m p) (.call DistributedProtocolBridgeProfile. .primary-route? m p))
(def (proto-protocol-bridge-handoff-path? p)   (.call DistributedProtocolBridgeProfile. .handoff-path? p))
(def (proto-protocol-bridge-quorum-path? p)    (.call DistributedProtocolBridgeProfile. .quorum-path? p))
(def (proto-protocol-bridge-reconcile-path? p) (.call DistributedProtocolBridgeProfile. .reconcile-path? p))
(def (proto-protocol-bridge-protocol-path? p)  (.call DistributedProtocolBridgeProfile. .protocol-path? p))
(def (proto-protocol-bridge-route-lookup m p i) (.call DistributedProtocolBridgeProfile. .lookup m p i))
(def (proto-protocol-bridge-surface-summary)   (.call DistributedProtocolBridgeProfile. .summary))
(def (proto-cluster-state-handoff-routes)      (.call ClusterStateHandoffSurfaceProfile. .routes))
(def (proto-cluster-state-handoff-route-lookup m p) (.call ClusterStateHandoffSurfaceProfile. .lookup m p))
(def (proto-cluster-state-handoff-surface-summary)  (.call ClusterStateHandoffSurfaceProfile. .summary))
(def (proto-governance-ref slot)               (.ref GovernanceDefaultsProfile. slot))

;;; =========================================================================
;;; 7. Disjointness, Ordering, Extension Gate & Discovery Serialization
;;; =========================================================================

(def (%manifest-index-of manifest prefix)
  (let lp ((xs manifest) (i 0))
    (cond
     ((null? xs) #f)
     ((string=? (hash-get (car xs) "prefix") prefix) i)
     (else (lp (cdr xs) (fx+ i 1))))))

(def (%order-pair-ok? manifest pair)
  (let ((bi (%manifest-index-of manifest (car pair)))
        (ai (%manifest-index-of manifest (cdr pair))))
    (and bi ai (fx< bi ai))))

;; Verify cross-island reserved-namespace isolation (`ADR-0138`, `REQ-JPROTO-7`):
;;   1. No two distinct islands may declare overlapping `reserved-namespaces`.
;;   2. No concrete route in island A may overlap any reserved namespace owned
;;      by a distinct island B (closes unused-subpath hijacking such as an
;;      Island-3 extension injecting `/v1/emmu/unused`).
(def (verify-reserved-namespace-isolation
       (manifest (proto-serving-route-manifest))
       (reserved-pairs +compiled-reserved-namespaces+))
  (let ((viols '()))
    ;; 1. Pairwise cross-island namespace disjointness
    (let lp-i ((xs reserved-pairs))
      (when (pair? xs)
        (let ((is1 (caar xs))
              (ns1 (cdar xs)))
          (let lp-j ((ys (cdr xs)))
            (when (pair? ys)
              (let ((is2 (caar ys))
                    (ns2 (cdar ys)))
                (when (and (not (string=? is1 is2))
                           (%prefixes-overlap? ns1 ns2))
                  (set! viols
                    (cons (hash ("kind" "namespace-namespace-overlap")
                                ("a_island" is1) ("a_namespace" ns1)
                                ("b_island" is2) ("b_namespace" ns2))
                          viols))))
              (lp-j (cdr ys)))))
        (lp-i (cdr xs))))
    ;; 2. Concrete route vs foreign island reserved namespace
    (for-each
      (lambda (entry)
        (let ((ri (hash-get entry "island"))
              (rp (hash-get entry "prefix")))
          (for-each
            (lambda (np)
              (let ((ni (car np))
                    (ns (cdr np)))
                (when (and (not (string=? ri ni))
                           (%prefixes-overlap? rp ns))
                  (set! viols
                    (cons (hash ("kind" "route-foreign-namespace-overlap")
                                ("route_island" ri) ("route_prefix" rp)
                                ("owner_island" ni) ("reserved_namespace" ns))
                          viols)))))
            reserved-pairs)))
      manifest)
    (hash ("isolated" (null? viols))
          ("violation_count" (length viols))
          ("violations" (reverse viols))
          ("namespace_count" (length reserved-pairs)))))

(def (verify-manifest-disjoint-and-ordered
       (manifest (proto-serving-route-manifest))
       constraints: (constraints (proto-island-order-constraints))
       reserved:    (reserved +compiled-reserved-namespaces+))
  (let ((collisions '())
        (seen       (make-hash-table))
        (dups       0))
    (let lp-i ((xs manifest))
      (when (pair? xs)
        (let* ((e1  (car xs))
               (p1  (hash-get e1 "prefix"))
               (is1 (hash-get e1 "island")))
          (if (hash-get seen p1)
            (set! dups (fx+ dups 1))
            (hash-put! seen p1 is1))
          (let lp-j ((ys (cdr xs)))
            (when (pair? ys)
              (let* ((e2  (car ys))
                     (p2  (hash-get e2 "prefix"))
                     (is2 (hash-get e2 "island")))
                (when (and (not (string=? is1 is2))
                           (%prefixes-overlap? p1 p2))
                  (set! collisions
                    (cons (hash ("a_island" is1) ("a_prefix" p1)
                                ("b_island" is2) ("b_prefix" p2))
                          collisions))))
              (lp-j (cdr ys)))))
        (lp-i (cdr xs))))
    (let* ((ns-rep    (verify-reserved-namespace-isolation manifest reserved))
           (async-ok? (%order-pair-ok? manifest '("/v1/microkernel/async/" . "/v1/microkernel/")))
           (hz-ok?    (%order-pair-ok? manifest '("/healthz" . "/health")))
           (resp-ok?  (%order-pair-ok? manifest '("/v1/responses/" . "/v1/responses")))
           (prot-ok?  (%order-pair-ok? manifest '("/v1/protocols/" . "/v1/protocols")))
           (all-ord?  (let lp ((cs constraints))
                        (cond
                         ((null? cs) #t)
                         ((%order-pair-ok? manifest (car cs)) (lp (cdr cs)))
                         (else #f)))))
      (hash ("disjoint" (null? collisions))
            ("collision_count" (length collisions))
            ("collisions" (reverse collisions))
            ("namespaces_isolated" (hash-get ns-rep "isolated"))
            ("namespace_violation_count" (hash-get ns-rep "violation_count"))
            ("namespace_violations" (hash-get ns-rep "violations"))
            ("reserved_namespace_count" (hash-get ns-rep "namespace_count"))
            ("duplicate_count" dups)
            ("async_before_micro" async-ok?)
            ("healthz_before_health" hz-ok?)
            ("responses_item_before_root" resp-ok?)
            ("protocols_item_before_root" prot-ok?)
            ("order_constraint_count" (length constraints))
            ("all_order_constraints_ok" all-ord?)
            ("island_count" 3)
            ("entry_count" (length manifest))))))

;; Fail-closed runtime extension validator for L1 JSON-proto island overlays.
;; Composes `json-datum` over `parent-proto` using `proto-compose` (accumulating
;; intermediate `extra-routes` / `extra-order-constraints` so multi-level POO
;; inheritance chains never drop routes), then validates duplicate-free routes,
;; cross-island prefix disjointness, and all strict order constraints.
;; Returns `(values ok? composed-or-#f report-hash)`.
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
                 (ext-man     (append
                                (%build-manifest-list other-isls)
                                (map (lambda (e) (%route-entry->manifest-hash target-nm e))
                                     new-routes)))
                 (ext-cs      (append
                                (%build-order-constraints other-isls)
                                (map (lambda (c) (cons (.ref c 'before) (.ref c 'after)))
                                     new-ord)))
                 (ext-ns      (append
                                (%build-reserved-namespace-pairs other-isls)
                                (map (lambda (ns) (cons target-nm ns)) new-ns)))
                 (ver         (verify-manifest-disjoint-and-ordered
                                ext-man constraints: ext-cs reserved: ext-ns))
                 (ok?         (and (hash-get ver "disjoint")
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
