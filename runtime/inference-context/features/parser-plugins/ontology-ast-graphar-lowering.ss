;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/parser-plugins/ontology-ast-graphar-lowering
;;;
;;; Thin Downstream Kontinuum Consumer (`<= 140` LOC) Over Upstream `agentic-ai-lab`
;;; `(ai-agentic-context +ontology)` AST-Grammar Library (`Theorems 164a-164e`):
;;;   - ZERO duplicated Ontology or `:gerbil-parser` AST parsing logic inside Kontinuum!
;;;   - Consumes upstream `dynamic-grammar-quarantine-receipt` & `ontology-ast-projection`
;;;     directly from `:tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/objects`,
;;;     mounts admitted plugins into Kontinuum's wait-free CAS-COW `ics-plugin-registry`,
;;;     and lowers `ontology-ast-node` / `ontology-ast-edge` records into Kontinuum's
;;;     Hot Columnar `Micro-GraphAr` (`CSR/CSC` `u32vector`) + Split Cold Verbatim Cells
;;;     (`0` cold bytes touched on pruned vertices, `Theorem 164e`).

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/objects
                 ontology-byte-span
                 ontology-byte-span-span-id
                 ontology-byte-span-kind
                 ontology-byte-span-byte-start
                 ontology-byte-span-byte-end
                 dynamic-grammar-quarantine-receipt
                 dynamic-grammar-quarantine-receipt-admitted?
                 dynamic-grammar-quarantine-receipt-grammar-name
                 dynamic-grammar-quarantine-receipt-grammar-dialect
                 dynamic-grammar-quarantine-receipt-grammar-source
                 dynamic-grammar-quarantine-receipt-split-bytes-fn
                 ontology-ast-node
                 ontology-ast-node-node-id
                 ontology-ast-node-verbatim-slice
                 ontology-ast-edge
                 ontology-ast-edge-source-id
                 ontology-ast-edge-target-id
                 ontology-ast-edge-edge-kind
                 ontology-ast-projection
                 ontology-ast-projection-nodes
                 ontology-ast-projection-edges
                 quarantine-org-dynamic-grammar
                 parse-stream-to-ontology-ast
                 ontology-ast-between-siblings
                 ontology-ast-verify-closed-world-children)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        "./plugin-engine.ss"
        "../../ics-types.ss")

(export
  OntologyAstGraphArLowering.
  (struct-out lowered-ontology-graphar-bundle)
  mount-lab-ontology-grammar-plugin!
  lower-ontology-ast-to-micro-graphar
  quarantine-org-dynamic-grammar
  parse-stream-to-ontology-ast
  ontology-ast-between-siblings
  ontology-ast-verify-closed-world-children)

(declare (block) (standard-bindings) (extended-bindings))

(.def OntologyAstGraphArLowering.
  feature-name:                    'ontology-ast-graphar-lowering
  upstream-owner:                  'agentic-ai-lab/ai-agentic-context+ontology
  downstream-substrate:            'kontinuum/micro-graphar-csr-csc
  zero-duplicated-ast-parser?:     #t
  micro-graphar-zero-cold-skip?:   #t)

(defstruct lowered-ontology-graphar-bundle
  ((ast-projection     : ontology-ast-projection)
   (graphar-projection : micro-graphar-projection))
  transparent: #t
  final: #t)

;;; Adapts upstream `ontology-byte-span` stream into Kontinuum `ics-byte-span`
;;; and registers the admitted `:gerbil-parser` grammar plugin in `ics-plugin-registry`.
(def (mount-lab-ontology-grammar-plugin!
       (reg : ics-plugin-registry)
       (receipt : dynamic-grammar-quarantine-receipt)) => :boolean
  (if (not (dynamic-grammar-quarantine-receipt-admitted? receipt))
    #f
    (let* ((gnm  (dynamic-grammar-quarantine-receipt-grammar-name receipt))
           (dial (dynamic-grammar-quarantine-receipt-grammar-dialect receipt))
           (gsrc (dynamic-grammar-quarantine-receipt-grammar-source receipt))
           (ufn  (dynamic-grammar-quarantine-receipt-split-bytes-fn receipt))
           (sfn  (lambda ((txt : :string)) => :list
                   (map (lambda (s)
                          (make-ics-byte-span
                            (ontology-byte-span-span-id s)
                            (ontology-byte-span-kind s)
                            (ontology-byte-span-byte-start s)
                            (ontology-byte-span-byte-end s)
                            -1 -1))
                        (ufn txt))))
           (plug (case dial
                   ((iso-bnf) (ics-make-iso-bnf-grammar-plugin gnm gsrc sfn))
                   ((antlr4)  (ics-make-antlr4-grammar-plugin gnm gsrc sfn)))))
      (ics-register-parser-plugin! reg plug)
      #t)))

;;; Lowers an upstream `ontology-ast-projection` (`agentic-ai-lab`) directly into
;;; Kontinuum's Hot Columnar `Micro-GraphAr` (`CSR/CSC` `u32vector`) + Split Cold
;;; Verbatim Column Group (`Theorem 164e`: `0` cold bytes read during CSR pruning!).
(def (lower-ontology-ast-to-micro-graphar
       (ast-proj : ontology-ast-projection)
       domain-id:     (dom-id : :string := "tenant_primary")
       generation-id: (gen-id : :fixnum := 1)) => lowered-ontology-graphar-bundle
  (let* ((nodes   (ontology-ast-projection-nodes ast-proj))
         (edges   (ontology-ast-projection-edges ast-proj))
         (all-ids (map ontology-ast-node-node-id nodes))
         (vidx    (micro-graphar-build-vertex-index all-ids))
         (vc      (micro-graphar-vertex-index-vertex-count vidx))
         (r-col   (make-u32vector vc 0)) (st-col (make-u8vector vc 1))
         (au-col  (make-u8vector vc 1))  (vs-col (make-s64vector vc 0))
         (ve-col  (make-s64vector vc 1000000)) (kt-col (make-s64vector vc gen-id))
         (fl-col  (make-u32vector vc +GRAPHAR-FLAG-COMMITTED+))
         (pb-col  (make-u32vector vc 0))
         (c-vec   (make-vector vc #f))
         (e-seq   0)
         (e-recs  '()))
    (for-each
      (lambda (nd)
        (let* ((nid (ontology-ast-node-node-id nd))
               (pay (ontology-ast-node-verbatim-slice nd))
               (vid (micro-graphar-entity->vid vidx nid)))
          (when (fixnum? vid)
            (u32vector-set! r-col vid vid)
            (u32vector-set! pb-col vid (string-length pay))
            (vector-set! c-vec vid
              (make-micro-graphar-cold-cell
                nid (string-append "ast:" nid) dom-id
                (number->string (c4-fnv1a-64-string pay) 16) pay)))))
      nodes)
    (for-each
      (lambda (ed)
        (set! e-seq (fx+ e-seq 1))
        (let* ((ek   (ontology-ast-edge-edge-kind ed))
               (rrel (case ek
                       ((ast-child)    'parent-of)
                       ((next-sibling) 'after)
                       (else           'supports))))
          (set! e-recs
            (cons (make-micro-graphar-edge-record
                    (ontology-ast-edge-source-id ed)
                    (ontology-ast-edge-target-id ed)
                    (string-append "ast-edge:" (number->string e-seq))
                    (string-append "ontology/" (symbol->string ek))
                    gen-id 1 "agentic-ai-lab-ontology-ast"
                    'complete 'valid rrel dom-id 0 1000000 gen-id)
                  e-recs))))
      edges)
    (let* ((hot  (make-micro-graphar-hot-columns
                   r-col st-col au-col vs-col ve-col kt-col fl-col pb-col))
           (cold (make-micro-graphar-cold-column-group
                   c-vec (make-atomic-fxbox 0) (make-atomic-fxbox 0)))
           (gproj (micro-graphar-build-from-records
                    vidx hot cold (reverse e-recs) generation-id: gen-id)))
      (make-lowered-ontology-graphar-bundle ast-proj gproj))))
