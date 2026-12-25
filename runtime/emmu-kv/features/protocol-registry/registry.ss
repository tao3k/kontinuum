;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: JSON-Prototype-Driven Distributed Serving Protocol
;;; Registry (`runtime/emmu-kv/features/protocol-registry/registry.ss`, `formal contract`,
;;; 269-Mutant / 41st SysML v2 Milestone, Pure Native EMMU Cache,
;;; Dimension-Agnostic POO, 100% `:std/encoding/json`, explicit CLI args only).
;;;
;;; Every standard serving protocol (`openai-responses-v1`, `vllm-control-v1`,
;;; `sglang-router-v1`, `kubernetes-gie-epp-v1`) and Kontinuum frontier
;;; extension (`kontinuum-emmu-responses-v1`) is defined declaratively as an
;;; L1 JSON file decoded through `ServingProtocolContract` via `json-proto`
;;; and composed via standard POO prototype inheritance (`@ [JsonLayer Parent.]`).
;;; External cloud platforms and gateways can extend any registered prototype
;;; at startup (`--protocol-spec-file PATH`) or online (`POST /admin/protocols/load`).

(export ServingProtocolContract
        ServingProtocolBase.
        OpenAIResponsesProfile.
        VllmControlProfile.
        SglangRouterProfile.
        KubernetesGieEppProfile.
        KontinuumResponsesProfile.
        KontinuumSiliconControlProfile.
        KontinuumHandoffMeshProfile.
        KontinuumQuorumFailoverProfile.
        KontinuumFederatedReconcilerProfile.
        KontinuumTopologyGovernorProfile.
        KontinuumFederatedBloomProfile.
        MeshProtocolRegistry.
        make-protocol-registry
        protocol-registry-ids
        protocol-registry-get
        protocol-registry-version
        protocol-registry-active-responses-proto
        protocol-registry-active-router-proto
        protocol-registry-discovery-json
        protocol-registry-item-json
        protocol-registry-load-json-datum!
        protocol-registry-load-json-file!
        (struct-out runtime-protocol-registry-adapter)
        make-protocol-registry-iface)

(import :std/sync/atomic :std/interface
        (only-in :clan/poo/object .def .o .@ .ref .slot?)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/runtime/emmu-kv/mesh-serving-sync-governor
        "./types.ss")

(def ServingProtocolContract
  (Record
    protocol-id:                 [String         default: ""]
    extends:                     [String         default: ""]
    standard-family:             [String         default: "custom"]
    spec-version:                [String         default: "1.0"]
    vendor:                      [String         default: "kontinuum"]
    base-path:                   [String         default: "/"]
    routes:                      [(List String)  default: '()]
    sse-streaming:               [Bool           default: #f]
    sse-events:                  [(List String)  default: '()]
    sse-done-sentinel:           [String         default: "[DONE]"]
    stateful-continuation:       [Bool           default: #f]
    branching-fork:              [Bool           default: #f]
    cross-model-spectral-bridge: [Bool           default: #f]
    cache-affinity-routing:      [Bool           default: #f]
    cache-affinity-header:       [String         default: "X-Cache-Affinity-Key"]
    cache-node-header:           [String         default: "X-Cache-Node-ID"]
    cache-cluster-header:        [String         default: "X-EMMU-Cluster-Fingerprint"]
    tenant-isolation:            [(Union (Exactly "strict-404") (Exactly "strict-403")) default: "strict-404"]
    admin-gated:                 [Bool           default: #f]
    sleep-mode-levels:           [(List Integer) default: '()]
    backpressure-status:         [Integer        default: 503]
    metrics-namespace:           [String         default: ""]
    prometheus-metrics:          [(List String)  default: '()]
    extension-capabilities:      [(List String)  default: '()]))

(.def ServingProtocolBase.
  protocol-id:                "serving-protocol-base"
  extends:                    ""
  standard-family:            "standard"
  spec-version:               "1.0"
  vendor:                     "kontinuum"
  base-path:                  "/"
  routes:                     '()
  sse-streaming:              #f
  sse-events:                 '()
  sse-done-sentinel:          "[DONE]"
  stateful-continuation:      #f
  branching-fork:             #f
  cross-model-spectral-bridge: #f
  cache-affinity-routing:     #f
  cache-affinity-header:      "X-Cache-Affinity-Key"
  cache-node-header:          "X-Cache-Node-ID"
  cache-cluster-header:       "X-EMMU-Cluster-Fingerprint"
  tenant-isolation:           "strict-404"
  admin-gated:                #f
  sleep-mode-levels:          '()
  backpressure-status:        503
  metrics-namespace:          ""
  prometheus-metrics:         '()
  extension-capabilities:     '())

;; Compile-time embedded L1 JSON protocol prototypes composed via POO inheritance.
(def OpenAIResponsesJson  (json-proto ServingProtocolContract "./protocols/openai-responses.json"))
(.def (OpenAIResponsesProfile. @ [OpenAIResponsesJson ServingProtocolBase.]))

(def VllmControlJson      (json-proto ServingProtocolContract "./protocols/vllm-control.json"))
(.def (VllmControlProfile. @ [VllmControlJson ServingProtocolBase.]))

(def SglangRouterJson     (json-proto ServingProtocolContract "./protocols/sglang-router.json"))
(.def (SglangRouterProfile. @ [SglangRouterJson ServingProtocolBase.]))

(def KubernetesGieEppJson (json-proto ServingProtocolContract "./protocols/kubernetes-gie-epp.json"))
(.def (KubernetesGieEppProfile. @ [KubernetesGieEppJson ServingProtocolBase.]))

;; Frontier Kontinuum extension inherits OpenAI Responses v1 via POO composition!
(def KontinuumExtensionJson (json-proto ServingProtocolContract "./protocols/kontinuum-emmu-extension.json"))
(.def (KontinuumResponsesProfile. @ [KontinuumExtensionJson OpenAIResponsesProfile.]))

;; Unified EMMU Silicon Control-Plane protocol inherits KontinuumResponsesProfile. (3-level POO)!
(def KontinuumSiliconControlJson (json-proto ServingProtocolContract "./protocols/kontinuum-emmu-silicon-control.json"))
(.def (KontinuumSiliconControlProfile. @ [KontinuumSiliconControlJson KontinuumResponsesProfile.]))

;; Distributed Multi-Node Handoff Mesh inherits KontinuumSiliconControlProfile. (4-level POO)!
(def KontinuumHandoffMeshJson (json-proto ServingProtocolContract "./protocols/kontinuum-emmu-handoff-mesh.json"))
(.def (KontinuumHandoffMeshProfile. @ [KontinuumHandoffMeshJson KontinuumSiliconControlProfile.]))

;; Cluster Quorum Failover inherits KontinuumHandoffMeshProfile. (5-level POO)!
(def KontinuumQuorumFailoverJson (json-proto ServingProtocolContract "./protocols/kontinuum-emmu-quorum-failover.json"))
(.def (KontinuumQuorumFailoverProfile. @ [KontinuumQuorumFailoverJson KontinuumHandoffMeshProfile.]))

;; Federated Quorum Reconciler inherits KontinuumQuorumFailoverProfile. (6-level POO)!
(def KontinuumFederatedReconcilerJson (json-proto ServingProtocolContract "./protocols/kontinuum-emmu-federated-reconciler.json"))
(.def (KontinuumFederatedReconcilerProfile. @ [KontinuumFederatedReconcilerJson KontinuumQuorumFailoverProfile.]))

;; Manifest-Converged Topology Governor inherits KontinuumFederatedReconcilerProfile. (7-level POO)!
(def KontinuumTopologyGovernorJson (json-proto ServingProtocolContract "./protocols/kontinuum-emmu-topology-governor.json"))
(.def (KontinuumTopologyGovernorProfile. @ [KontinuumTopologyGovernorJson KontinuumFederatedReconcilerProfile.]))

;; Federated Bloom Inventory Gossip & Replica Prewarm inherits KontinuumTopologyGovernorProfile. (8-level POO)!
(def KontinuumFederatedBloomJson (json-proto ServingProtocolContract "./protocols/kontinuum-emmu-federated-bloom.json"))
(.def (KontinuumFederatedBloomProfile. @ [KontinuumFederatedBloomJson KontinuumTopologyGovernorProfile.]))

(.def (MeshProtocolRegistry. self)
  cache-engine:     'emmu-cache
  contract-version: "serving-protocol-contract-v1"
  role:             'json-proto-distributed-serving-protocol-registry)

(def (make-protocol-registry)
  (let ((tbl (make-hash-table))
        (ord (list "openai-responses-v1"
                   "vllm-control-v1"
                   "sglang-router-v1"
                   "kubernetes-gie-epp-v1"
                   "kontinuum-emmu-responses-v1"
                   "kontinuum-emmu-silicon-control-v1"
                   "kontinuum-emmu-handoff-mesh-v1"
                   "kontinuum-emmu-quorum-failover-v1"
                   "kontinuum-emmu-federated-reconciler-v1"
                   "kontinuum-emmu-topology-governor-v1"
                   "kontinuum-emmu-federated-bloom-v1")))
    (hash-put! tbl "openai-responses-v1"                   OpenAIResponsesProfile.)
    (hash-put! tbl "vllm-control-v1"                       VllmControlProfile.)
    (hash-put! tbl "sglang-router-v1"                      SglangRouterProfile.)
    (hash-put! tbl "kubernetes-gie-epp-v1"                 KubernetesGieEppProfile.)
    (hash-put! tbl "kontinuum-emmu-responses-v1"           KontinuumResponsesProfile.)
    (hash-put! tbl "kontinuum-emmu-silicon-control-v1"     KontinuumSiliconControlProfile.)
    (hash-put! tbl "kontinuum-emmu-handoff-mesh-v1"        KontinuumHandoffMeshProfile.)
    (hash-put! tbl "kontinuum-emmu-quorum-failover-v1"     KontinuumQuorumFailoverProfile.)
    (hash-put! tbl "kontinuum-emmu-federated-reconciler-v1" KontinuumFederatedReconcilerProfile.)
    (hash-put! tbl "kontinuum-emmu-topology-governor-v1"    KontinuumTopologyGovernorProfile.)
    (hash-put! tbl "kontinuum-emmu-federated-bloom-v1"      KontinuumFederatedBloomProfile.)
    (let* ((json-tbl  (make-hash-table))
           (_         (for-each
                        (lambda (id)
                          (hash-put! json-tbl id
                            (proto->json-hash ServingProtocolContract (hash-ref tbl id))))
                        ord))
           (init-snap (list tbl ord 1 0 json-tbl))
           (cow-cell  (create-mesh-cow-snapshot-cell 'idwr-protocol-registry init-snap 1))
           (reg       (.o (:: @ MeshProtocolRegistry.)
                          mtx:               (make-completion-fifo-gate 'idwr-protocol-registry)
                          snap-cell:         cow-cell
                          protos-box:        (make-atomic-box tbl)
                          order-box:         (make-atomic-box ord)
                          version-box:       (make-atomic-box 1)
                          runtime-loads-box: (make-atomic-box 0)
                          load-errors-seq:   (create-mesh-atomic-seq 'idwr-protocol-registry-errors 0)
                          load-errors-box:   (make-atomic-box 0))))
      (for-each
        (lambda (slot) (.ref reg slot))
        '(mtx snap-cell contract-version protos-box order-box version-box
          runtime-loads-box load-errors-seq load-errors-box))
      reg)))

(def (protocol-registry-ids reg)
  (let ((snap (mesh-cow-snapshot-read (.@ reg snap-cell))))
    (append (cadr snap) '())))

(def (protocol-registry-get reg id)
  (let ((snap (mesh-cow-snapshot-read (.@ reg snap-cell))))
    (hash-get (car snap) id)))

(def (protocol-registry-version reg)
  (mesh-cow-snapshot-version (.@ reg snap-cell)))

(def (protocol-registry-active-responses-proto reg)
  (or (protocol-registry-get reg "kontinuum-emmu-responses-v1")
      KontinuumResponsesProfile.))

(def (protocol-registry-active-router-proto reg)
  (or (protocol-registry-get reg "sglang-router-v1")
      SglangRouterProfile.))

(def (protocol-registry-item-json reg id)
  (let* ((snap (mesh-cow-snapshot-read (.@ reg snap-cell)))
         (jtbl (list-ref snap 4)))
    (hash-get jtbl id)))

(def (protocol-registry-discovery-json reg)
  (let* ((snap  (mesh-cow-snapshot-read (.@ reg snap-cell)))
         (ord   (cadr snap))
         (ver   (caddr snap))
         (rld   (cadddr snap))
         (jtbl  (list-ref snap 4))
         (items (map (lambda (id) (hash-ref jtbl id)) ord)))
    (list->hash-table
      `(("ok"               . #t)
        ("cache_engine"     . "emmu-cache")
        ("contract_version" . ,(.@ reg contract-version))
        ("registry_version" . ,ver)
        ("runtime_loaded"   . ,rld)
        ("protocol_ids"     . ,ord)
        ("count"            . ,(length ord))
        ("protocols"        . ,items)))))

(def (%record-load-error! reg)
  (let ((n (mesh-atomic-seq-next! (.@ reg load-errors-seq))))
    (atomic-box-set! (.@ reg load-errors-box) n)
    n))

(def (%protocol-registry-commit-layer! reg layer pid ext-id)
  (let ((res
         (mesh-cow-snapshot-update!
           (.@ reg snap-cell)
           (lambda (cur-snap cur-ver)
             (let* ((tbl    (car cur-snap))
                    (ord    (cadr cur-snap))
                    (rld    (cadddr cur-snap))
                    (jtbl   (list-ref cur-snap 4))
                    (parent (if (= (string-length ext-id) 0)
                              ServingProtocolBase.
                              (hash-get tbl ext-id))))
               (if (not parent)
                 (values #f cur-snap
                         `((ok . #f) (status . 400) (error . "unknown_parent_protocol")))
                 (let* ((composed  (proto-compose layer parent))
                        (pjson     (proto->json-hash ServingProtocolContract composed))
                        (next-tbl  (hash-copy tbl))
                        (next-jtbl (hash-copy jtbl))
                        (new-ord   (if (member pid ord) ord (append ord (list pid))))
                        (new-ver   (+ cur-ver 1))
                        (new-rld   (+ rld 1)))
                   (hash-put! next-tbl pid composed)
                   (hash-put! next-jtbl pid pjson)
                   (atomic-box-set! (.@ reg protos-box) next-tbl)
                   (atomic-box-set! (.@ reg order-box) new-ord)
                   (atomic-box-set! (.@ reg version-box) new-ver)
                   (atomic-box-set! (.@ reg runtime-loads-box) new-rld)
                   (values #t
                           (list next-tbl new-ord new-ver new-rld next-jtbl)
                           `((ok . #t)
                             (status . 200)
                             (protocol-id . ,pid)
                             (extends . ,ext-id)
                             (registry-version . ,new-ver)
                             (proto-json . ,pjson))))))))))
    (unless (cdr (assoc 'ok res))
      (%record-load-error! reg))
    res))

;; Validate, compose via POO inheritance over `extends` (or `ServingProtocolBase.`),
;; and atomically register a runtime JSON protocol extension via COW snapshot publish.
(def (protocol-registry-load-json-datum! reg datum source: (source "<runtime-json>"))
  (if (not (hash-table? datum))
    (begin
      (%record-load-error! reg)
      `((ok . #f) (status . 400) (error . "invalid_protocol_json_object")))
    (with-exception-catcher
      (lambda (e)
        (%record-load-error! reg)
        `((ok . #f) (status . 400) (error . "protocol_schema_validation_failed")))
      (lambda ()
        (let* ((layer   (json-proto-datum ServingProtocolContract datum source: source))
               (pid     (and (.slot? layer 'protocol-id) (.ref layer 'protocol-id)))
               (ext-id  (if (.slot? layer 'extends) (.ref layer 'extends) "")))
          (if (or (not (string? pid)) (= (string-length pid) 0))
            (begin
              (%record-load-error! reg)
              `((ok . #f) (status . 400) (error . "missing_protocol_id")))
            (%protocol-registry-commit-layer! reg layer pid ext-id)))))))

(def (protocol-registry-load-json-file! reg path)
  (with-exception-catcher
    (lambda (_e)
      (%record-load-error! reg)
      `((ok . #f) (status . 400) (error . "protocol_file_read_or_schema_failed")))
    (lambda ()
      (let* ((dir   (path-directory path))
             (base  (path-strip-directory path))
             (layer (json-proto-at ServingProtocolContract base dir))
             (pid   (and (.slot? layer 'protocol-id) (.ref layer 'protocol-id)))
             (ext   (if (.slot? layer 'extends) (.ref layer 'extends) "")))
        (if (or (not (string? pid)) (= (string-length pid) 0))
          (begin
            (%record-load-error! reg)
            `((ok . #f) (status . 400) (error . "missing_protocol_id")))
          (%protocol-registry-commit-layer! reg layer pid ext))))))

(defstruct runtime-protocol-registry-adapter () final: #t)

(defmethod {create-registry runtime-protocol-registry-adapter}
  (lambda (_self) (make-protocol-registry)))
(defmethod {ids runtime-protocol-registry-adapter}
  (lambda (_self reg) (protocol-registry-ids reg)))
(defmethod {get-entry runtime-protocol-registry-adapter}
  (lambda (_self reg id) (protocol-registry-get reg id)))
(defmethod {version runtime-protocol-registry-adapter}
  (lambda (_self reg) (protocol-registry-version reg)))
(defmethod {active-responses-proto runtime-protocol-registry-adapter}
  (lambda (_self reg) (protocol-registry-active-responses-proto reg)))
(defmethod {active-router-proto runtime-protocol-registry-adapter}
  (lambda (_self reg) (protocol-registry-active-router-proto reg)))
(defmethod {item-json runtime-protocol-registry-adapter}
  (lambda (_self reg id) (protocol-registry-item-json reg id)))
(defmethod {discovery-json runtime-protocol-registry-adapter}
  (lambda (_self reg) (protocol-registry-discovery-json reg)))
(defmethod {load-json-datum! runtime-protocol-registry-adapter}
  (lambda (_self reg datum) (protocol-registry-load-json-datum! reg datum)))

(def (make-protocol-registry-iface)
  (ProtocolRegistryIface (make-runtime-protocol-registry-adapter)))
