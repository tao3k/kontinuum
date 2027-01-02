;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.IdwrMesh
;;; Feature:   ClusterTrafficGovernanceCodec
;;;
;;; Declarative POO contracts, eager slot materialization, fail-closed bounds,
;;; header/endpoint/admin-path/body firewalls, Ascent bounds cross-validation,
;;; and five-way unified discovery serialization for Cluster Traffic Governance.
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO C/FFI, strictly typed.

(export
  +traffic-governance-max-control-bytes+
  +traffic-governance-max-header-bytes+
  +traffic-governance-max-path-bytes+
  +traffic-governance-token-unit-milli+
  +traffic-governance-default-max-buckets+
  +traffic-governance-canary-weight-max+
  TrafficSplitModeType
  ClusterTrafficGovernanceContract
  ClusterTrafficGovernanceBase.
  TrafficGovernanceProto.
  ClusterGovernanceInterfaceContract
  ClusterGovernanceInterfaceBase.
  CanarySplitRequestContract
  FairnessPolicyRequestContract
  traffic-governance-alist-ref
  traffic-governance-header-safe?
  traffic-governance-endpoint-safe?
  traffic-governance-admin-path-safe?
  traffic-governance-body-within-limit?
  traffic-governance-validate-proto!
  traffic-governance-materialize-proto!
  cluster-traffic-governance-proto-default
  cluster-traffic-governance-proto-load-file
  cluster-traffic-governance-proto-load-datum
  cluster-traffic-governance-proto->json
  cluster-traffic-governance-unified-interface-json
  cluster-traffic-governance-contract-admitted?)

(import (only-in :clan/poo/object .def .o .@ .ref .+ .call)
        (only-in :tao3k/kontinuum/server/http-plane/features/cluster-gateway/gateway-feature-assembly
                 IdwrMeshGatewayFeatures.)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/server/http-plane/features/cluster-gateway/cluster-health-rebalance)

(declare (block) (standard-bindings) (extended-bindings))

(def +traffic-governance-max-control-bytes+ 65536)
(def +traffic-governance-max-header-bytes+ 128)
(def +traffic-governance-max-path-bytes+ 1024)
(def +traffic-governance-token-unit-milli+ 1000)
(def +traffic-governance-default-max-buckets+ 4096)
(def +traffic-governance-canary-weight-max+ 100)

(def (traffic-governance-alist-ref xs k dflt)
  (let ((p (and (list? xs) (assoc k xs))))
    (if p (cdr p) dflt)))

(def TrafficSplitModeType
  (Union (Exactly "weighted-canary-affinity")
         (Exactly "strict-priority-fair")))

(def ClusterTrafficGovernanceContract
  (Record
    schema-version:                       [String               default: "1.0"]
    governance-id:                        [String               default: "k8s-gie-traffic-fairness-canary-v1"]
    extends:                              [String               default: "kontinuum-emmu-v1"]
    traffic-split-mode:                   [TrafficSplitModeType default: "weighted-canary-affinity"]
    canary-endpoint:                      [String               default: "/admin/cluster/traffic/canary"]
    fairness-endpoint:                    [String               default: "/admin/cluster/traffic/fairness"]
    governance-load-endpoint:             [String               default: "/admin/cluster/traffic/load"]
    canary-header:                        [String               default: "X-Router-Traffic-Lane"]
    priority-header:                      [String               default: "X-Inference-Priority"]
    load-shed-header:                     [String               default: "X-Router-Load-Shed"]
    sheddable-max-cluster-inflight:       [Integer              default: 8]
    tenant-cluster-max-rpm:               [Integer              default: 6000]
    tenant-cluster-burst:                 [Integer              default: 100]
    canary-weight-percent:                [Integer              default: 0]
    preserve-sticky-affinity-over-canary: [(Exactly #t)         default: #t]
    forbid-shed-critical:                 [(Exactly #t)         default: #t]
    emmu-native-only:                     [(Exactly #t)         default: #t]))

(def ClusterTrafficGovernanceBase.
  (.+ (record-defaults ClusterTrafficGovernanceContract)
      (.o governance-id: "k8s-gie-traffic-fairness-canary-base")))

(def %traffic-governance-default-layer
  (json-proto ClusterTrafficGovernanceContract "./protocols/cluster-traffic-governance.json"))

(def TrafficGovernanceProto.
  (proto-compose %traffic-governance-default-layer ClusterTrafficGovernanceBase.))

(def ClusterGovernanceInterfaceContract
  (record-extend ClusterUnifiedControlInterfaceContract
    (Record traffic-governance: [ClusterTrafficGovernanceContract default: ClusterTrafficGovernanceBase.])))

(.def (ClusterGovernanceInterfaceBase. self [ClusterUnifiedControlInterfaceBase.])
  traffic-governance: ClusterTrafficGovernanceBase.)

(def CanarySplitRequestContract
  (Record canary_node_id: [String default: ""] canary-node-id: [String default: ""]
          canary_url:     [String default: ""] canary-url:     [String default: ""]
          weight_percent: [Integer default: -1] weight-percent: [Integer default: -1]))

(def FairnessPolicyRequestContract
  (Record sheddable_max_cluster_inflight: [Integer default: -1] sheddable-max-cluster-inflight: [Integer default: -1]
          tenant_cluster_max_rpm:         [Integer default: -1] tenant-cluster-max-rpm:         [Integer default: -1]
          tenant_cluster_burst:           [Integer default: -1] tenant-cluster-burst:           [Integer default: -1]
          reset_buckets:                  [Bool    default: #f] reset-buckets:                  [Bool    default: #f]))

(def %traffic-governance-proto-slots
  '(schema-version
    governance-id
    extends
    traffic-split-mode
    canary-endpoint
    fairness-endpoint
    governance-load-endpoint
    canary-header
    priority-header
    load-shed-header
    sheddable-max-cluster-inflight
    tenant-cluster-max-rpm
    tenant-cluster-burst
    canary-weight-percent
    preserve-sticky-affinity-over-canary
    forbid-shed-critical
    emmu-native-only))

(def (traffic-governance-materialize-proto! p)
  (for-each (lambda (slot) (.ref p slot)) %traffic-governance-proto-slots)
  p)

;; Rejects empty, oversized, CR/LF/NUL/control, whitespace, or colon characters in HTTP header names.
(def (traffic-governance-header-safe? s)
  (if (and (string? s)
           (fx> (string-length s) 0)
           (fx<= (string-length s) +traffic-governance-max-header-bytes+))
    (let ((n (string-length s)))
      (let lp ((i 0))
        (if (fx>= i n)
          #t
          (let ((c (char->integer (string-ref s i))))
            (if (and (fx>= c 33) (fx<= c 126) (not (fx= c 58)))
              (lp (fx+ i 1))
              #f)))))
    #f))

(def (%has-parent-traversal? s)
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (fx>= (fx+ i 1) n)
        #f
        (if (and (char=? (string-ref s i) #\.)
                 (char=? (string-ref s (fx+ i 1)) #\.))
          (let ((prev-sep? (or (fx= i 0)
                               (char=? (string-ref s (fx- i 1)) #\/)
                               (char=? (string-ref s (fx- i 1)) #\\)))
                (next-sep? (or (fx= (fx+ i 2) n)
                               (char=? (string-ref s (fx+ i 2)) #\/)
                               (char=? (string-ref s (fx+ i 2)) #\\))))
            (if (and prev-sep? next-sep?) #t (lp (fx+ i 1))))
          (lp (fx+ i 1)))))))

(def (%has-uri-scheme? s)
  (let ((n (string-length s)))
    (let lp ((i 0))
      (if (fx>= (fx+ i 2) n)
        #f
        (if (and (char=? (string-ref s i) #\:)
                 (char=? (string-ref s (fx+ i 1)) #\/)
                 (char=? (string-ref s (fx+ i 2)) #\/))
          #t
          (lp (fx+ i 1)))))))

(def (%string-ends-with-json? s)
  (let ((n (string-length s)))
    (and (fx>= n 5)
         (char=? (string-ref s (fx- n 5)) #\.)
         (let ((c1 (char-downcase (string-ref s (fx- n 4))))
               (c2 (char-downcase (string-ref s (fx- n 3))))
               (c3 (char-downcase (string-ref s (fx- n 2))))
               (c4 (char-downcase (string-ref s (fx- n 1)))))
           (and (char=? c1 #\j) (char=? c2 #\s) (char=? c3 #\o) (char=? c4 #\n))))))

;; Rejects non-slash, oversized, control/whitespace, or parent-traversal endpoints.
(def (traffic-governance-endpoint-safe? s)
  (if (and (string? s)
           (fx>= (string-length s) 2)
           (fx<= (string-length s) 256)
           (char=? (string-ref s 0) #\/)
           (not (%has-parent-traversal? s)))
    (let ((n (string-length s)))
      (let lp ((i 0))
        (if (fx>= i n)
          #t
          (let ((c (char->integer (string-ref s i))))
            (if (and (fx>= c 33) (fx<= c 126))
              (lp (fx+ i 1))
              #f)))))
    #f))

;; Fail-closed admin reload path firewall: requires non-empty bounded `.json` path
;; with no NUL/control bytes, no URI scheme, and no parent traversal segments.
(def (traffic-governance-admin-path-safe? p)
  (if (and (string? p)
           (fx> (string-length p) 0)
           (fx<= (string-length p) +traffic-governance-max-path-bytes+)
           (not (%has-parent-traversal? p))
           (not (%has-uri-scheme? p))
           (%string-ends-with-json? p))
    (let ((n (string-length p)))
      (let lp ((i 0))
        (if (fx>= i n)
          #t
          (let ((c (char->integer (string-ref p i))))
            (if (and (fx>= c 32) (not (fx= c 127)))
              (lp (fx+ i 1))
              #f)))))
    #f))

(def (traffic-governance-body-within-limit? body (limit +traffic-governance-max-control-bytes+))
  (if (and (string? body)
           (fixnum? limit)
           (fx> limit 0)
           (fx<= (u8vector-length (string->utf8 body)) limit))
    #t
    #f))

(def (traffic-governance-validate-proto! p)
  (traffic-governance-materialize-proto! p)
  (let ((w    (.ref p 'canary-weight-percent))
        (smi  (.ref p 'sheddable-max-cluster-inflight))
        (rpm  (.ref p 'tenant-cluster-max-rpm))
        (bst  (.ref p 'tenant-cluster-burst))
        (chdr (.ref p 'canary-header))
        (phdr (.ref p 'priority-header))
        (shdr (.ref p 'load-shed-header))
        (cep  (.ref p 'canary-endpoint))
        (fep  (.ref p 'fairness-endpoint))
        (lep  (.ref p 'governance-load-endpoint)))
    (unless (and (integer? w) (exact? w) (>= w 0) (<= w +traffic-governance-canary-weight-max+))
      (error "cluster-traffic-governance: canary-weight-percent must be in [0, 100]" w))
    (unless (and (integer? smi) (exact? smi) (>= smi 0) (<= smi 1024))
      (error "cluster-traffic-governance: sheddable-max-cluster-inflight must be in [0, 1024]" smi))
    (unless (and (integer? rpm) (exact? rpm) (>= rpm 1) (<= rpm 1000000))
      (error "cluster-traffic-governance: tenant-cluster-max-rpm must be in [1, 1000000]" rpm))
    (unless (and (integer? bst) (exact? bst) (>= bst 1) (<= bst 10000))
      (error "cluster-traffic-governance: tenant-cluster-burst must be in [1, 10000]" bst))
    (unless (and (traffic-governance-header-safe? chdr)
                 (traffic-governance-header-safe? phdr)
                 (traffic-governance-header-safe? shdr))
      (error "cluster-traffic-governance: unsafe HTTP header name in governance proto"))
    (unless (and (traffic-governance-endpoint-safe? cep)
                 (traffic-governance-endpoint-safe? fep)
                 (traffic-governance-endpoint-safe? lep))
      (error "cluster-traffic-governance: unsafe admin endpoint path in governance proto"))
    (let ((ev ((.@ (.@ IdwrMeshGatewayFeatures. ascent-governance) verify-traffic-admission) "standard" #t 0 smi rpm bst w #t)))
      (unless (traffic-governance-alist-ref ev 'admitted #f)
        (error "cluster-traffic-governance: Ascent governance bounds rejected" ev)))
    p))

(def %traffic-governance-default-proto
  (traffic-governance-validate-proto!
    (proto-compose %traffic-governance-default-layer ClusterTrafficGovernanceBase.)))

;; Eagerly materialize base prototypes at load time to avoid lazy POO slot races across fan-out actors.
(traffic-governance-materialize-proto! ClusterTrafficGovernanceBase.)
(traffic-governance-materialize-proto! TrafficGovernanceProto.)
(.ref ClusterGovernanceInterfaceBase. 'traffic-governance)

(def (cluster-traffic-governance-proto-default)
  %traffic-governance-default-proto)

(def (cluster-traffic-governance-proto-load-file path (base #f))
  (unless (traffic-governance-admin-path-safe? path)
    (error "cluster-traffic-governance: rejected unsafe governance proto path" path))
  (traffic-governance-validate-proto!
    (json-proto-decode ClusterTrafficGovernanceContract path
                       base: (or base %traffic-governance-default-proto)
                       file?: #t)))

(def (cluster-traffic-governance-proto-load-datum datum (base #f) source: (src "inline"))
  (traffic-governance-validate-proto!
    (json-proto-decode ClusterTrafficGovernanceContract datum
                       base: (or base %traffic-governance-default-proto)
                       source: src)))

(def (cluster-traffic-governance-proto->json p)
  (proto->json-hash ClusterTrafficGovernanceContract p))

;; Incremental five-way interface projection extending four-way cluster-health-rebalance interface.
(def (cluster-traffic-governance-unified-interface-json
       policy hproto mproto hrproto tgproto policy-ver pool-ver backend-proto)
  (let* ((out (cluster-health-rebalance-unified-interface-json
                policy hproto mproto hrproto policy-ver pool-ver backend-proto))
         (eps (hash-get out "endpoints")))
    (hash-put! out "traffic-governance" (cluster-traffic-governance-proto->json tgproto))
    (when (hash-table? eps)
      (hash-put! eps "traffic_canary"          (.ref tgproto 'canary-endpoint))
      (hash-put! eps "traffic_fairness"        (.ref tgproto 'fairness-endpoint))
      (hash-put! eps "traffic_governance_load" (.ref tgproto 'governance-load-endpoint)))
    out))

(def (cluster-traffic-governance-contract-admitted?
      native-only planes-disjoint tg-loaded tg-inherit iface-tg
      ov-200 bad-400 nonadm-403 crashes deadlocks
      canary-200 canary-hits stable-hits aff-pinned xm-sse-200 xm-bridge
      sse-deltas sse-done canary-fb canary-res fairness-200 ta-429 tb-200
      shed-503 crit-200 xt-404 metrics-ok rec-sys
      distinct-models reloads peak-phys peak-mtl headroom nan-inf)
  (let ((v (u32vector native-only planes-disjoint tg-loaded tg-inherit iface-tg
                      ov-200 bad-400 nonadm-403 crashes deadlocks
                      canary-200 canary-hits stable-hits aff-pinned xm-sse-200 xm-bridge
                      sse-deltas sse-done canary-fb canary-res fairness-200 ta-429 tb-200
                      shed-503 crit-200 xt-404 metrics-ok rec-sys
                      distinct-models reloads peak-phys peak-mtl headroom nan-inf)))
    ((.@ (.@ IdwrMeshGatewayFeatures. protocol-registry) cluster-traffic-governance-admitted?) v)))
