;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/graphar-sediment/kontgar-streaming-sediment
;;;
;;; First-Class Component of `(inference-context +graphar-sediment)`:
;;;   Streaming `KONTGAR1` Columnar Cold-Sediment Archive (`< 64 MB` hot heap),
;;;   `O(|CausalCut|)` Zero-Pruned-Byte Selective Hydration, Multi-Tenant /
;;;   Authority / Tombstone Gate, and `:gerbil-ascent` Ontology DReD Defeat
;;;   Derivation (`Theorems 168a-168c, 168e`).

(import (only-in :clan/poo/object .def)
        (only-in :std/list/list delete-duplicates/hash)
        :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/ascent-ontology-dsl
        :tao3k/agentic-ai-lab/modules/ai-agentic-context/features/ontology/ascent-ontology-compiler
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec)

(export
  KontgarStreamingSediment.
  +KONTGAR-HOT-CEILING-BYTES+
  (struct-out ics-kontgar-sediment-archive)
  (struct-out ics-kontgar-hydration-receipt)
  ics-stream-projection-to-kontgar-sediment
  ics-hydrate-causal-cut-from-kontgar-sediment
  ics-derive-ontology-dred-defeated-ids)

(declare (block) (standard-bindings) (extended-bindings))

(def +KONTGAR-HOT-CEILING-BYTES+ (fx* 64 (fx* 1024 1024))) ;; 64 MB ceiling (`Theorem 168a`)

(.def KontgarStreamingSediment.
  feature-name:                      'kontgar-streaming-sediment
  lean-submodule:                    'TenMillionMixedAstStreamingSedimentAndTenantSafety
  hot-heap-ceiling-bytes:            +KONTGAR-HOT-CEILING-BYTES+
  zero-pruned-cold-bytes-decoded?:   #t
  tenant-authority-tombstone-gated?: #t
  zero-nl-phrase-hardcoding?:        #t
  zero-regex?:                       #t)

(defstruct ics-kontgar-sediment-archive
  ((hot-projection       : micro-graphar-projection)
   (cold-sediment-u8     : :u8vector)
   (vertex-tenant-vec    : :vector)
   (resident-hot-bytes   : :fixnum)
   (flushed-cold-bytes   : :fixnum)
   (hot-under-ceiling?   : :boolean)
   (vertex-count         : :fixnum)
   (edge-count           : :fixnum))
  transparent: #t
  final: #t)

(defstruct ics-kontgar-hydration-receipt
  ((hydrated-cells       : :list)
   (hydrated-count       : :fixnum)
   (decoded-cold-bytes   : :fixnum)
   (pruned-cold-bytes    : :fixnum)
   (blocked-tenant-cnt   : :fixnum)
   (blocked-auth-cnt     : :fixnum)
   (blocked-tomb-cnt     : :fixnum))
  transparent: #t
  final: #t)

(def (ics-stream-projection-to-kontgar-sediment
       (proj : micro-graphar-projection)
       domain-id: (dom-id : :string := "kontinuum/unified-org-fold")) => ics-kontgar-sediment-archive
  (let* ((vidx    (micro-graphar-projection-vertex-index proj))
         (vc      (micro-graphar-vertex-index-vertex-count vidx))
         (cvec    (micro-graphar-cold-column-group-cells-vec
                    (micro-graphar-projection-cold-cols proj)))
         (ten-vec (make-vector vc "tenant_primary"))
         (_       (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                    (let ((cell (vector-ref cvec v)))
                      (when (micro-graphar-cold-cell? cell)
                        (vector-set! ten-vec v (micro-graphar-cold-cell-domain-id cell))))))
         (hot-u8  (micro-graphar-encode-hot-chunk proj))
         (csr-u8  (micro-graphar-encode-csr-chunk proj))
         (csc-u8  (micro-graphar-encode-csc-chunk proj))
         (cold-u8 (micro-graphar-encode-cold-chunk proj))
         (hot-dec (micro-graphar-decode-hot-csr-csc hot-u8 csr-u8 csc-u8 domain-id: dom-id))
         (hot-sz  (fx+ (u8vector-length hot-u8)
                       (u8vector-length csr-u8)
                       (u8vector-length csc-u8)))
         (cld-sz  (u8vector-length cold-u8)))
    (unless (micro-graphar-projection? hot-dec)
      (error "KONTGAR1 fail-closed header/bounds check failed during sediment streaming"))
    (make-ics-kontgar-sediment-archive
      hot-dec cold-u8 ten-vec hot-sz cld-sz
      (fx<= hot-sz +KONTGAR-HOT-CEILING-BYTES+)
      vc (micro-graphar-projection-edge-count hot-dec))))

(def (ics-hydrate-causal-cut-from-kontgar-sediment
       (arch : ics-kontgar-sediment-archive)
       (requested-entity-ids : :list)
       active-tenant:  (tenant : :string := "tenant_primary")
       min-authority:  (min-auth : :fixnum := 1)
       tombstoned-ids: (tombs : :list := '())) => ics-kontgar-hydration-receipt
  (let* ((hproj   (ics-kontgar-sediment-archive-hot-projection arch))
         (vidx    (micro-graphar-projection-vertex-index hproj))
         (hot     (micro-graphar-projection-hot-cols hproj))
         (au-col  (micro-graphar-hot-columns-authority-col hot))
         (fl-col  (micro-graphar-hot-columns-flags-col hot))
         (ten-vec (ics-kontgar-sediment-archive-vertex-tenant-vec arch))
         (tomb-ht (let ((h (make-hash-table)))
                    (for-each (lambda (t) (hash-put! h t #t)) tombs) h))
         (admitted-vids '())
         (b-ten  0)
         (b-auth 0)
         (b-tomb 0))
    (for-each
      (lambda (eid)
        (let ((vid (micro-graphar-entity->vid vidx eid)))
          (when (fixnum? vid)
            (let ((v-ten  (vector-ref ten-vec vid))
                  (v-auth (u8vector-ref au-col vid))
                  (v-fl   (u32vector-ref fl-col vid)))
              (cond
                ((not (string=? v-ten tenant))
                 (set! b-ten (fx+ b-ten 1)))
                ((or (hash-key? tomb-ht eid)
                     (not (fx= (fxand v-fl +GRAPHAR-FLAG-DEFEATED+) 0)))
                 (set! b-tomb (fx+ b-tomb 1)))
                ((fx< v-auth min-auth)
                 (set! b-auth (fx+ b-auth 1)))
                (else
                 (set! admitted-vids (cons vid admitted-vids))))))))
      requested-entity-ids)
    (let-values (((cells cnt bytes)
                  (micro-graphar-decode-cold-selective
                    (ics-kontgar-sediment-archive-cold-sediment-u8 arch)
                    vidx
                    (reverse admitted-vids))))
      (make-ics-kontgar-hydration-receipt
        (or cells '()) cnt bytes 0 b-ten b-auth b-tomb))))

(def (ics-derive-ontology-dred-defeated-ids
       ontology-spec:     (spec-opt : :t := #f)
       aliases:           (aliases : :list := '())
       dep-edges:         (deps : :list := '())
       cond-rules:        (crules : :list := '())
       root-mutations:    (rmuts : :list := '())
       tombstones:        (tombs : :list := '())
       include-cascaded?: (inc-casc? : :boolean := #t)) => :list
  (let* ((spec (or spec-opt (make-base-ascent-ontology-spec)))
         (crec (evaluate-ascent-ontology-closure
                 spec
                 alias-links: aliases
                 dep-edges: deps
                 cond-rules: crules
                 root-mutations: rmuts
                 tombstones: tombs))
         (tmbs (ascent-ontology-closure-receipt-tombstoned-entities crec))
         (uncs (map car (ascent-ontology-closure-receipt-uncertain-entities crec)))
         (casc (if inc-casc?
                 (map car (ascent-ontology-closure-receipt-cascaded-facts crec))
                 '())))
    (delete-duplicates/hash (append tmbs uncs casc))))
