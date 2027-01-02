;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Feature Object for `(http-plane +delimited-gateway +ontology-dred-cone)`
;;; (`server/http-plane/features/delimited-gateway/features/ontology-dred-cone/objects.ss`, `Theorem 168e`).
;;;
;;; Integrates upstream `agentic-ai-lab` metaprogrammed `:gerbil-ascent` Ontology
;;; DReD invalidation (`ics-derive-ontology-dred-defeated-ids` from
;;; `(inference-context +graphar-sediment)`) directly as a first-class
;;; `Server.http-plane` delimited-gateway feature:
;;;   1. Surgical L0 Epistemic Collapse TLB cone revocation (`idwr-ecc-revoke-fact-ids!`),
;;;   2. Stratum-Graph C4 MRO `turns-wire` transitive cone excision
;;;      (`idwr-compile-request-turns-wire-with-defeats!`, `0%` defeated-node bleed).

(import (only-in :clan/poo/object .def .o object?)
        (only-in :std/list/list delete-duplicates/hash)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/graphar-sediment/kontgar-streaming-sediment
                 ics-derive-ontology-dred-defeated-ids)
        "../../epistemic-collapse-gateway.ss"
        "../../stratum-graph-wire.ss")

(export
  FeatureExports
  EnableFeature
  OntologyDredConeFeature.
  (struct-out idwr-ontology-dred-wire-receipt)
  idwr-compile-ontology-dred-turns-wire!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct idwr-ontology-dred-wire-receipt
  ((ok?                  : :boolean)
   (turns-wire           : :string)
   (ontology-defeated    : :list)
   (transitive-defeated  : :list)
   (revoked-l0-entries   : :fixnum)
   (err-code             : :string)
   (err-detail           : :string))
  transparent: #t
  final: #t)

(def (%clone-hash-shallow (ht : :t)) => :t
  (let ((out (make-hash-table)))
    (when (hash-table? ht)
      (hash-for-each (lambda (k v) (hash-put! out k v)) ht))
    out))

(def (idwr-compile-ontology-dred-turns-wire!
       req
       (fallback-body : :string := "")
       ontology-spec:  (spec-opt : :t := #f)
       aliases:        (aliases : :list := '())
       dep-edges:      (deps : :list := '())
       cond-rules:     (crules : :list := '())
       root-mutations: (rmuts : :list := '())
       tombstones:     (tombs : :list := '())) => idwr-ontology-dred-wire-receipt
  (let* ((ont-def (ics-derive-ontology-dred-defeated-ids
                    ontology-spec: spec-opt
                    aliases: aliases
                    dep-edges: deps
                    cond-rules: crules
                    root-mutations: rmuts
                    tombstones: tombs))
         (rev-cnt (if (pair? ont-def)
                    (idwr-ecc-revoke-fact-ids! ont-def)
                    0))
         (eff-req
          (if (and (hash-table? req) (pair? ont-def) (hash-table? (hash-get req "context_graph")))
            (let* ((r2  (%clone-hash-shallow req))
                   (cg0 (hash-get req "context_graph"))
                   (cg2 (%clone-hash-shallow cg0))
                   (cur (let ((v (hash-get cg0 "defeated_ids"))) (if (list? v) v '()))))
              (hash-put! cg2 "defeated_ids" (delete-duplicates/hash (append cur ont-def)))
              (hash-put! r2 "context_graph" cg2)
              r2)
            req)))
    (let-values (((ok? wire trans-def ec ed)
                  (idwr-compile-request-turns-wire-with-defeats! eff-req fallback-body)))
      (make-idwr-ontology-dred-wire-receipt
        ok? wire ont-def trans-def rev-cnt ec ed))))

(.def OntologyDredConeFeature.
  feature-name:                      'ontology-dred-cone
  lean-submodule:                    'TenMillionMixedAstStreamingSedimentAndTenantSafety
  zero-stale-cone-bleed?:            #t
  compile-ontology-dred-turns-wire!: idwr-compile-ontology-dred-turns-wire!)

(def FeatureExports
  (.o (feature := 'ontology-dred-cone)
      (owner-module := 'http-plane)
      (requirement-id := "REQ-IDWR-36")
      (summary := "Ontology DReD L0 TLB cone revocation and Stratum-Graph C4 MRO turns-wire compiler")
      (ontology-dred-cone := OntologyDredConeFeature.)
      (compile-turns-wire! := idwr-compile-ontology-dred-turns-wire!)))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (ontology-dred-cone := FeatureExports)))
