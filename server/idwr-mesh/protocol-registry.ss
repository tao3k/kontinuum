;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Feature Namespace: JSON-Prototype-Driven Distributed Serving Protocol
;;; Registry (`server/idwr-mesh/protocol-registry.ss`, `REQ-IDWR-94`,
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
        protocol-registry-load-json-file!)

(import (only-in :clan/poo/object .def .o .@ .ref .slot?)
        :tao3k/kontinuum/server/idwr-mesh/protocol-json-proto)

(def ServingProtocolContract
  (ProtoRecord
    (list
      (list 'protocol-id                 ProtoString             "")
      (list 'extends                     ProtoString             "")
      (list 'standard-family             ProtoString             "custom")
      (list 'spec-version                ProtoString             "1.0")
      (list 'vendor                      ProtoString             "kontinuum")
      (list 'base-path                   ProtoString             "/")
      (list 'routes                      (ProtoList ProtoString) '())
      (list 'sse-streaming               ProtoBool               #f)
      (list 'sse-events                  (ProtoList ProtoString) '())
      (list 'sse-done-sentinel           ProtoString             "[DONE]")
      (list 'stateful-continuation       ProtoBool               #f)
      (list 'branching-fork              ProtoBool               #f)
      (list 'cross-model-spectral-bridge ProtoBool               #f)
      (list 'cache-affinity-routing      ProtoBool               #f)
      (list 'cache-affinity-header       ProtoString             "X-Cache-Affinity-Key")
      (list 'cache-node-header           ProtoString             "X-Cache-Node-ID")
      (list 'cache-cluster-header        ProtoString             "X-EMMU-Cluster-Fingerprint")
      (list 'tenant-isolation            ProtoString             "strict-404")
      (list 'admin-gated                 ProtoBool               #f)
      (list 'sleep-mode-levels           (ProtoList ProtoInteger) '())
      (list 'backpressure-status         ProtoInteger            503)
      (list 'metrics-namespace           ProtoString             "")
      (list 'prometheus-metrics          (ProtoList ProtoString) '())
      (list 'extension-capabilities      (ProtoList ProtoString) '()))))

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
                   "kontinuum-emmu-responses-v1")))
    (hash-put! tbl "openai-responses-v1"         OpenAIResponsesProfile.)
    (hash-put! tbl "vllm-control-v1"             VllmControlProfile.)
    (hash-put! tbl "sglang-router-v1"            SglangRouterProfile.)
    (hash-put! tbl "kubernetes-gie-epp-v1"       KubernetesGieEppProfile.)
    (hash-put! tbl "kontinuum-emmu-responses-v1" KontinuumResponsesProfile.)
    (.o (:: @ MeshProtocolRegistry.)
        mtx:              (make-mutex 'idwr-protocol-registry)
        protos-box:       (box tbl)
        order-box:        (box ord)
        version-box:      (box 1)
        runtime-loads-box: (box 0)
        load-errors-box:  (box 0))))

(def (protocol-registry-ids reg)
  (let ((mtx (.@ reg mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda () (append (unbox (.@ reg order-box)) '()))
      (lambda () (mutex-unlock! mtx)))))

(def (protocol-registry-get reg id)
  (let ((mtx (.@ reg mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda () (hash-get (unbox (.@ reg protos-box)) id))
      (lambda () (mutex-unlock! mtx)))))

(def (protocol-registry-version reg)
  (unbox (.@ reg version-box)))

(def (protocol-registry-active-responses-proto reg)
  (or (protocol-registry-get reg "kontinuum-emmu-responses-v1")
      KontinuumResponsesProfile.))

(def (protocol-registry-active-router-proto reg)
  (or (protocol-registry-get reg "sglang-router-v1")
      SglangRouterProfile.))

(def (protocol-registry-item-json reg id)
  (let ((p (protocol-registry-get reg id)))
    (and p (proto->json-hash ServingProtocolContract p))))

(def (protocol-registry-discovery-json reg)
  (let* ((mtx (.@ reg mtx))
         (snap (dynamic-wind
                 (lambda () (mutex-lock! mtx))
                 (lambda ()
                   (let* ((tbl (unbox (.@ reg protos-box)))
                          (ord (unbox (.@ reg order-box)))
                          (ver (unbox (.@ reg version-box)))
                          (rld (unbox (.@ reg runtime-loads-box)))
                          (items (map (lambda (id)
                                        (proto->json-hash ServingProtocolContract (hash-ref tbl id)))
                                      ord)))
                     (list ord ver rld items)))
                 (lambda () (mutex-unlock! mtx)))))
    (list->hash-table
      `(("ok"               . #t)
        ("cache_engine"     . "emmu-cache")
        ("contract_version" . ,(.@ reg contract-version))
        ("registry_version" . ,(cadr snap))
        ("runtime_loaded"   . ,(caddr snap))
        ("protocol_ids"     . ,(car snap))
        ("count"            . ,(length (car snap)))
        ("protocols"        . ,(cadddr snap))))))

(def (%record-load-error! reg)
  (let ((mtx (.@ reg mtx)))
    (dynamic-wind
      (lambda () (mutex-lock! mtx))
      (lambda ()
        (set-box! (.@ reg load-errors-box) (+ (unbox (.@ reg load-errors-box)) 1)))
      (lambda () (mutex-unlock! mtx)))))

;; Validate, compose via POO inheritance over `extends` (or `ServingProtocolBase.`),
;; and atomically register a runtime JSON protocol extension.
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
          (cond
           ((or (not (string? pid)) (= (string-length pid) 0))
            (%record-load-error! reg)
            `((ok . #f) (status . 400) (error . "missing_protocol_id")))
           (else
            (let* ((mtx (.@ reg mtx))
                   (res (dynamic-wind
                          (lambda () (mutex-lock! mtx))
                          (lambda ()
                            (let* ((tbl (unbox (.@ reg protos-box)))
                                   (parent (if (= (string-length ext-id) 0)
                                             ServingProtocolBase.
                                             (hash-get tbl ext-id))))
                              (if (not parent)
                                `((ok . #f) (status . 400) (error . "unknown_parent_protocol"))
                                (let* ((composed (proto-compose layer parent))
                                       (ord      (unbox (.@ reg order-box)))
                                       (new-ord  (if (member pid ord) ord (append ord (list pid))))
                                       (new-ver  (+ (unbox (.@ reg version-box)) 1)))
                                  (hash-put! tbl pid composed)
                                  (set-box! (.@ reg order-box) new-ord)
                                  (set-box! (.@ reg version-box) new-ver)
                                  (set-box! (.@ reg runtime-loads-box)
                                            (+ (unbox (.@ reg runtime-loads-box)) 1))
                                  `((ok . #t)
                                    (status . 200)
                                    (protocol-id . ,pid)
                                    (extends . ,ext-id)
                                    (registry-version . ,new-ver)
                                    (proto-json . ,(proto->json-hash ServingProtocolContract composed)))))))
                          (lambda () (mutex-unlock! mtx)))))
              (unless (cdr (assoc 'ok res))
                (%record-load-error! reg))
              res))))))))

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
          (let* ((mtx (.@ reg mtx))
                 (res (dynamic-wind
                        (lambda () (mutex-lock! mtx))
                        (lambda ()
                          (let* ((tbl (unbox (.@ reg protos-box)))
                                 (parent (if (= (string-length ext) 0)
                                           ServingProtocolBase.
                                           (hash-get tbl ext))))
                            (if (not parent)
                              `((ok . #f) (status . 400) (error . "unknown_parent_protocol"))
                              (let* ((composed (proto-compose layer parent))
                                     (ord      (unbox (.@ reg order-box)))
                                     (new-ord  (if (member pid ord) ord (append ord (list pid))))
                                     (new-ver  (+ (unbox (.@ reg version-box)) 1)))
                                (hash-put! tbl pid composed)
                                (set-box! (.@ reg order-box) new-ord)
                                (set-box! (.@ reg version-box) new-ver)
                                (set-box! (.@ reg runtime-loads-box)
                                          (+ (unbox (.@ reg runtime-loads-box)) 1))
                                `((ok . #t)
                                  (status . 200)
                                  (protocol-id . ,pid)
                                  (extends . ,ext)
                                  (registry-version . ,new-ver)
                                  (proto-json . ,(proto->json-hash ServingProtocolContract composed)))))))
                        (lambda () (mutex-unlock! mtx)))))
            (unless (cdr (assoc 'ok res))
              (%record-load-error! reg))
            res))))))
