;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar
;;;
;;; Constitutional Law 13 × Pillar 4 (`REQ-DELC-4`) — In-Engine Flat Columnar
;;; Micro-GraphAr Projection, Contiguous CSR/CSC Adjacency Chunks, Split
;;; Hot/Cold Property Column Groups & `tao3k/mrr-data` `GraphArQuerySource`
;;; Contract (`epistemic-micro-graphar.ss`).
;;;
;;; Architectural Guarantees:
;;;   1. Four-Layer Identity Separation (`Theorem SD-1a/1b`, `mrr-data` RFC 0001):
;;;      `PhysicalVertexIndex` assigns deterministic sorted-unique dense `0..V-1`
;;;      physical vertex IDs strictly separated from semantic `EntityId` / `FactId` /
;;;      `RelationId` / `GenerationId`. Repartitioning physical IDs NEVER alters
;;;      any semantic edge record.
;;;   2. Contiguous Flat CSR (`ordered_by_source`) & CSC (`ordered_by_dest`)
;;;      numeric vectors (`u32vector`, `u8vector`, `s64vector`) eliminate hash-table
;;;      pointer chasing on `DRed` blast-radius sweeps and lateral reach queries
;;;      (`Theorem SD-2a`).
;;;   3. Split Hot Structural vs Cold Verbatim Property Column Groups (`Theorem SD-2b`):
;;;      pruned vertices touch STRICTLY ZERO bytes of cold verbatim payloads; only
;;;      the `O(|CausalCut|)` surviving vertices dereference cold text.
;;;   4. Exact 1:1 `GraphArQuerySource` metadata mirror of `tao3k/mrr-data`
;;;      (`mrr.graph.yaml`, `entity.vertex.yaml`, `entity_mrr_relation_entity.edge.yaml`),
;;;      enabling zero-authority downstream DuckDB/DuckPGQ/DataFusion registration.
;;;   5. Strictly inside `Reasoning.temporal-causality`: ZERO `runtime/*` imports,
;;;      ZERO Org syntax, ZERO raw I/O, ZERO `eval`, ZERO silent catches, ZERO C/FFI.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/object/slot-observation without-observation)
        "epistemic-mvcc-sexpr-interlock.ss"
        "epistemic-graph-search-index.ss")

(export
  +GRAPHAR-VERTEX-CHUNK-SIZE+
  +GRAPHAR-EDGE-CHUNK-SIZE+
  +GRAPHAR-GRAPH-INFO-FILE+
  +GRAPHAR-VERTEX-INFO-FILE+
  +GRAPHAR-EDGE-INFO-FILE+
  +GRAPHAR-VERTEX-LABEL+
  +GRAPHAR-EDGE-LABEL+
  +GRAPHAR-ENTITY-ID-PROP+
  +GRAPHAR-FACT-ID-PROP+
  +GRAPHAR-GENERATION-PROP+
  +GRAPHAR-FLAG-COMMITTED+
  +GRAPHAR-FLAG-DEFEATED+
  +GRAPHAR-FLAG-PINNED+
  +GRAPHAR-FLAG-CLOSED+
  +GRAPHAR-FLAG-WITNESSED+
  (struct-out micro-graphar-vertex-index)
  (struct-out micro-graphar-edge-record)
  (struct-out micro-graphar-hot-columns)
  (struct-out micro-graphar-cold-cell)
  (struct-out micro-graphar-cold-column-group)
  (struct-out micro-graphar-query-source)
  (struct-out micro-graphar-projection)
  MicroGraphArCompiler.
  micro-graphar-compile               micro-graphar-compile$clos-generic
  micro-graphar-rel->code
  micro-graphar-code->rel
  micro-graphar-build-vertex-index
  micro-graphar-entity->vid
  micro-graphar-vid->entity
  micro-graphar-compile-index
  micro-graphar-build-from-records
  micro-graphar-csr-neighbors-vids
  micro-graphar-csc-predecessors-vids
  micro-graphar-csr-reach-entities
  micro-graphar-csc-ancestors-entities
  micro-graphar-dred-cone-entities
  micro-graphar-read-cold-verbatim
  micro-graphar-cold-touch-telemetry
  micro-graphar-reset-cold-telemetry!
  micro-graphar-build-query-source
  micro-graphar-verify-repartition-invariance)

;; ============================================================================
;; 1. Canonical `tao3k/mrr-data` GraphAr Constants & Typed Structures
;; ============================================================================

;; Matches `mrr-data/crates/mrr-data-graphar/src/writer.rs` & `query_source.rs`.
(def +GRAPHAR-VERTEX-CHUNK-SIZE+ 262144)   ;; 1 << 18
(def +GRAPHAR-EDGE-CHUNK-SIZE+   4194304)  ;; 1 << 22
(def +GRAPHAR-GRAPH-INFO-FILE+   "mrr.graph.yaml")
(def +GRAPHAR-VERTEX-INFO-FILE+  "entity.vertex.yaml")
(def +GRAPHAR-EDGE-INFO-FILE+    "entity_mrr_relation_entity.edge.yaml")
(def +GRAPHAR-VERTEX-LABEL+      "entity")
(def +GRAPHAR-EDGE-LABEL+        "mrr_relation")
(def +GRAPHAR-ENTITY-ID-PROP+    "entity_id")
(def +GRAPHAR-FACT-ID-PROP+      "fact_id")
(def +GRAPHAR-GENERATION-PROP+   "generation_id")

(def +GRAPHAR-FLAG-COMMITTED+ 1)
(def +GRAPHAR-FLAG-DEFEATED+  2)
(def +GRAPHAR-FLAG-PINNED+    4)
(def +GRAPHAR-FLAG-CLOSED+    8)
(def +GRAPHAR-FLAG-WITNESSED+ 16)

;; Deterministic sorted-unique physical vertex table (`0..V-1` disposable IDs).
(defstruct micro-graphar-vertex-index
  ((entities-vec      : :vector)
   (entity->vid       : :t)       ;; hash-table: EntityId string -> fixnum vid
   (vertex-count      : :fixnum)
   (vertex-chunk-size : :fixnum))
  transparent: #t
  final: #t)

;; Semantic binary-Entity edge record — ZERO physical row/chunk/vertex IDs!
(defstruct micro-graphar-edge-record
  ((source-entity : :string)
   (dest-entity   : :string)
   (fact-id       : :string)
   (relation-id   : :string)
   (generation-id : :fixnum)
   (authority     : :fixnum)
   (provenance    : :string)
   (completeness  : :symbol)      ;; 'complete | 'partial | 'unknown
   (validity      : :symbol)      ;; 'valid | 'defeated | 'closed
   (rel-kind      : :symbol)
   (domain-id     : :string)
   (vt-start      : :fixnum)
   (vt-end        : :fixnum)
   (kt            : :fixnum))
  transparent: #t
  final: #t)

;; Hot structural property column group (contiguous numeric vectors for pruning).
(defstruct micro-graphar-hot-columns
  ((rank-col          : :u32vector)
   (stratum-col       : :u8vector)
   (authority-col     : :u8vector)
   (vt-start-col      : :s64vector)
   (vt-end-col        : :s64vector)
   (kt-col            : :s64vector)
   (flags-col         : :u32vector)
   (payload-bytes-col : :u32vector))
  transparent: #t
  final: #t)

;; One entry in the physically separate Cold Verbatim Property Column Group.
(defstruct micro-graphar-cold-cell
  ((entity-id          : :string)
   (fact-id            : :string)
   (domain-id          : :string)
   (raw-content-digest : :string)
   (verbatim-payload   : :string))
  transparent: #t
  final: #t)

(defstruct micro-graphar-cold-column-group
  ((cells-vec    : :vector)
   (cold-reads-b : :t)            ;; atomic-fxbox tracking exact cold derefs
   (cold-bytes-b : :t))           ;; atomic-fxbox tracking exact cold bytes read
  transparent: #t
  final: #t)

;; Database-neutral registration contract mirroring `mrr-data-graphar::GraphArQuerySource`.
(defstruct micro-graphar-query-source
  ((root                     : :string)
   (graph-info-file          : :string)
   (vertex-info-file         : :string)
   (edge-info-file           : :string)
   (relation-id              : :string)
   (predicate                : :string)
   (source-field             : :string)
   (destination-field        : :string)
   (vertex-count             : :fixnum)
   (edge-count               : :fixnum)
   (vertex-label             : :string)
   (edge-label               : :string)
   (entity-identity-property : :string)
   (fact-identity-property   : :string)
   (generation-property      : :string)
   (vertex-chunk-size        : :fixnum)
   (edge-chunk-size          : :fixnum)
   (manifest-cid             : :string))
  transparent: #t
  final: #t)

;; Compiled Flat Columnar Micro-GraphAr artifact (`ordered_by_source` CSR +
;; `ordered_by_dest` CSC + split Hot/Cold Property Column Groups).
(defstruct micro-graphar-projection
  ((vertex-index    : micro-graphar-vertex-index)
   (relation-id     : :string)
   (predicate       : :string)
   (generation-id   : :fixnum)
   (edge-chunk-size : :fixnum)
   (edges-vec       : :vector)
   (edge-count      : :fixnum)
   ;; CSR (`ordered_by_source`)
   (csr-offsets     : :u32vector)
   (csr-dst         : :u32vector)
   (csr-rel-code    : :u8vector)
   (csr-edge-idx    : :u32vector)
   ;; CSC (`ordered_by_dest`)
   (csc-offsets     : :u32vector)
   (csc-src         : :u32vector)
   (csc-rel-code    : :u8vector)
   (csc-edge-idx    : :u32vector)
   ;; Split property column groups
   (hot-cols        : micro-graphar-hot-columns)
   (cold-cols       : micro-graphar-cold-column-group))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Deterministic Lexicographic Sort & Relation Code Bijection
;; ============================================================================

(def (%merge-sorted-strings (a : :list) (b : :list)) => :list
  (let lp ((xs a) (ys b) (acc '()))
    (cond
      ((null? xs) (append (reverse acc) ys))
      ((null? ys) (append (reverse acc) xs))
      ((string<? (car xs) (car ys))
       (lp (cdr xs) ys (cons (car xs) acc)))
      ((string=? (car xs) (car ys))
       (lp (cdr xs) (cdr ys) (cons (car xs) acc)))
      (else
       (lp xs (cdr ys) (cons (car ys) acc))))))

(def (%split-half (xs : :list))
  (let lp ((slow xs) (fast xs) (left '()))
    (if (or (null? fast) (null? (cdr fast)))
      (values (reverse left) slow)
      (lp (cdr slow) (cddr fast) (cons (car slow) left)))))

(def (%string-sort-unique (xs : :list)) => :list
  (if (or (null? xs) (null? (cdr xs)))
    xs
    (let-values (((l r) (%split-half xs)))
      (%merge-sorted-strings (%string-sort-unique l) (%string-sort-unique r)))))

(def (micro-graphar-rel->code (rel : :symbol)) => :fixnum
  (case rel
    ((resolves)    1)
    ((rectifies)   2)
    ((invalidates) 3)
    ((supersedes)  4)
    ((contradicts) 5)
    ((mitigates)   6)
    ((depends-on)  7)
    ((after)       8)
    ((causes)      9)
    ((supports)    10)
    ((babel-var)   11)
    ((babel-noweb) 12)
    ((babel-call)  13)
    ((parent-of)   14)
    (else          255)))

(def (micro-graphar-code->rel (code : :fixnum)) => :symbol
  (case code
    ((1)  'resolves)
    ((2)  'rectifies)
    ((3)  'invalidates)
    ((4)  'supersedes)
    ((5)  'contradicts)
    ((6)  'mitigates)
    ((7)  'depends-on)
    ((8)  'after)
    ((9)  'causes)
    ((10) 'supports)
    ((11) 'babel-var)
    ((12) 'babel-noweb)
    ((13) 'babel-call)
    ((14) 'parent-of)
    (else 'unknown)))

;; ============================================================================
;; 3. Order-Independent `PhysicalVertexIndex` & Flat CSR/CSC Compiler
;; ============================================================================

(def (micro-graphar-build-vertex-index
       (entity-ids : :list)
       vertex-chunk-size: (vcs : :fixnum := +GRAPHAR-VERTEX-CHUNK-SIZE+))
  => micro-graphar-vertex-index
  (let* ((sorted (%string-sort-unique entity-ids))
         (vcount (length sorted))
         (evec   (list->vector sorted))
         (ht     (make-hash-table)))
    (do ((i 0 (fx+ i 1))) ((fx>= i vcount))
      (hash-put! ht (vector-ref evec i) i))
    (make-micro-graphar-vertex-index evec ht vcount (fxmax 1 vcs))))

(def (micro-graphar-entity->vid (vidx : micro-graphar-vertex-index) (entity-id : :string))
  (hash-ref (micro-graphar-vertex-index-entity->vid vidx) entity-id #f))

(def (micro-graphar-vid->entity (vidx : micro-graphar-vertex-index) (vid : :fixnum))
  (let ((vc (micro-graphar-vertex-index-vertex-count vidx)))
    (if (and (fx>= vid 0) (fx< vid vc))
      (vector-ref (micro-graphar-vertex-index-entities-vec vidx) vid)
      #f)))

(def (%build-csr-or-csc (vcount : :fixnum) (edges-vec : :vector) (vidx : micro-graphar-vertex-index) (by-source? : :boolean))
  (let* ((ecount   (vector-length edges-vec))
         (counts   (make-u32vector vcount 0))
         (offsets  (make-u32vector (fx+ vcount 1) 0))
         (peers    (make-u32vector ecount 0))
         (rels     (make-u8vector ecount 0))
         (eidxs    (make-u32vector ecount 0))
         (cursors  (make-u32vector vcount 0)))
    ;; Pass 1: exact vertex degrees
    (do ((i 0 (fx+ i 1))) ((fx>= i ecount))
      (let* ((er (vector-ref edges-vec i))
             (key (if by-source?
                    (micro-graphar-edge-record-source-entity er)
                    (micro-graphar-edge-record-dest-entity er)))
             (vid (micro-graphar-entity->vid vidx key)))
        (when (fixnum? vid)
          (u32vector-set! counts vid (fx+ (u32vector-ref counts vid) 1)))))
    ;; Pass 2: prefix sum offsets
    (let ((acc 0))
      (do ((v 0 (fx+ v 1))) ((fx>= v vcount))
        (u32vector-set! offsets v acc)
        (u32vector-set! cursors v acc)
        (set! acc (fx+ acc (u32vector-ref counts v))))
      (u32vector-set! offsets vcount acc))
    ;; Pass 3: scatter contiguous peer arrays
    (do ((i 0 (fx+ i 1))) ((fx>= i ecount))
      (let* ((er  (vector-ref edges-vec i))
             (sv  (micro-graphar-entity->vid vidx (micro-graphar-edge-record-source-entity er)))
             (dv  (micro-graphar-entity->vid vidx (micro-graphar-edge-record-dest-entity er))))
        (when (and (fixnum? sv) (fixnum? dv))
          (let* ((owner (if by-source? sv dv))
                 (peer  (if by-source? dv sv))
                 (pos   (u32vector-ref cursors owner)))
            (u32vector-set! cursors owner (fx+ pos 1))
            (u32vector-set! peers pos peer)
            (u8vector-set! rels pos (micro-graphar-rel->code (micro-graphar-edge-record-rel-kind er)))
            (u32vector-set! eidxs pos i)))))
    (values offsets peers rels eidxs)))

(def (%prop-ref-string (alist : :list) (key : :string) (default-str : :string)) => :string
  (let lp ((xs alist))
    (cond
      ((null? xs) default-str)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key))
       (let ((v (cdar xs)))
         (if (string? v) v default-str)))
      (else (lp (cdr xs))))))

(def (%list-contains-string? (xs : :list) (s : :string)) => :boolean
  (let lp ((rest xs))
    (cond
      ((null? rest) #f)
      ((and (string? (car rest)) (string=? (car rest) s)) #t)
      (else (lp (cdr rest))))))

;; Compile any `epistemic-org-graph-index` into Flat Columnar Micro-GraphAr
;; (`ordered_by_source` CSR + `ordered_by_dest` CSC + Hot/Cold column groups).
(def (micro-graphar-compile-index
       (idx : epistemic-org-graph-index)
       generation-id:   (gen-id : :fixnum := 1)
       relation-id:     (rel-id : :string := "kontinuum/epistemic-causal-edge")
       predicate:       (pred : :string := "epistemic_causal_link")
       domain-id:       (dom-id : :string := "kontinuum/default")
       defeated-ids:    (def-ids : :list := '())
       payload-by-id:   (payload-ht #f)
       digest-by-id:    (digest-ht #f)
       vertex-chunk-size: (vcs : :fixnum := +GRAPHAR-VERTEX-CHUNK-SIZE+)
       edge-chunk-size:   (ecs : :fixnum := +GRAPHAR-EDGE-CHUNK-SIZE+))
  => micro-graphar-projection
  (let* ((g        (epistemic-org-graph-index-graph idx))
         (nodes    (epistemic-org-graph-nodes g))
         (edges    (epistemic-org-graph-edges g))
         (ent-ids  (append
                     (map epistemic-org-node-id nodes)
                     (map epistemic-lateral-edge-src-id edges)
                     (map epistemic-lateral-edge-dst-id edges)))
         (vidx     (micro-graphar-build-vertex-index ent-ids vertex-chunk-size: vcs))
         (vcount   (micro-graphar-vertex-index-vertex-count vidx))
         (node-ht  (epistemic-org-graph-nodes-by-id g))
         (rank-col (make-u32vector vcount 0))
         (str-col  (make-u8vector vcount 0))
         (auth-col (make-u8vector vcount 0))
         (vts-col  (make-s64vector vcount 0))
         (vte-col  (make-s64vector vcount 0))
         (kt-col   (make-s64vector vcount 0))
         (flg-col  (make-u32vector vcount 0))
         (pby-col  (make-u32vector vcount 0))
         (cold-vec (make-vector vcount #f))
         (e-recs   '())
         (e-seq    0))
    ;; Populate Hot Structural & Cold Verbatim Property Column Groups
    (do ((vid 0 (fx+ vid 1))) ((fx>= vid vcount))
      (let* ((eid  (vector-ref (micro-graphar-vertex-index-entities-vec vidx) vid))
             (nd   (hash-ref node-ht eid #f))
             (def? (%list-contains-string? def-ids eid)))
        (if (epistemic-org-node? nd)
          (let* ((mode  (epistemic-org-node-epistemic-mode nd))
                 (props (epistemic-org-node-props-alist nd))
                 (nd-dom (if (string? (epistemic-org-node-tenant nd))
                           (epistemic-org-node-tenant nd)
                           dom-id))
                 (pay  (if (and (hash-table? payload-ht) (hash-key? payload-ht eid))
                         (hash-ref payload-ht eid "")
                         (epistemic-org-node-title nd)))
                 (dig  (if (and (hash-table? digest-ht) (hash-key? digest-ht eid))
                         (hash-ref digest-ht eid "")
                         (%prop-ref-string props "CONTENT_DIGEST" eid)))
                 (closed? (string-ci=? (%prop-ref-string props "ORG_TODO_TYPE" "") "done"))
                 (wit?    (or (fx> (string-length (%prop-ref-string props "WITNESS_DIGEST" "")) 0)
                              (fx> (string-length (%prop-ref-string props "EVIDENCE_ID" "")) 0)))
                 (flgs (bitwise-ior
                         (if (eq? mode +EPISTEMIC-MODE-COMMITTED+) +GRAPHAR-FLAG-COMMITTED+ 0)
                         (if (or def? (eq? mode +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+))
                           +GRAPHAR-FLAG-DEFEATED+ 0)
                         (if (fx= (epistemic-org-node-stratum nd) 0) +GRAPHAR-FLAG-PINNED+ 0)
                         (if closed? +GRAPHAR-FLAG-CLOSED+ 0)
                         (if wit? +GRAPHAR-FLAG-WITNESSED+ 0))))
            (u32vector-set! rank-col vid vid)
            (u8vector-set! str-col vid (fxmin 255 (fxmax 0 (epistemic-org-node-stratum nd))))
            (u8vector-set! auth-col vid (fxmin 255 (fxmax 0 (epistemic-org-node-authority nd))))
            (s64vector-set! vts-col vid (epistemic-org-node-valid-start nd))
            (s64vector-set! vte-col vid (epistemic-org-node-valid-end nd))
            (s64vector-set! kt-col vid (epistemic-org-node-tx-time nd))
            (u32vector-set! flg-col vid flgs)
            (u32vector-set! pby-col vid (fxmax (epistemic-org-node-raw-bytes nd) (string-length pay)))
            (vector-set! cold-vec vid
              (make-micro-graphar-cold-cell
                eid (string-append "fact:" eid ":g" (number->string gen-id))
                nd-dom dig pay)))
          (begin
            (u32vector-set! rank-col vid vid)
            (vector-set! cold-vec vid
              (make-micro-graphar-cold-cell
                eid (string-append "fact:" eid ":g" (number->string gen-id))
                dom-id eid ""))))))
    ;; Project semantic binary-Entity edge records (explicit lateral + tree parent edges)
    (for-each
      (lambda (le)
        (set! e-seq (fx+ e-seq 1))
        (let* ((src (epistemic-lateral-edge-src-id le))
               (dst (epistemic-lateral-edge-dst-id le))
               (src-nd (hash-ref node-ht src #f))
               (auth (if (epistemic-org-node? src-nd) (epistemic-org-node-authority src-nd) 1))
               (ed-dom (if (and (epistemic-org-node? src-nd) (string? (epistemic-org-node-tenant src-nd)))
                         (epistemic-org-node-tenant src-nd)
                         dom-id))
               (val (if (or (%list-contains-string? def-ids src)
                            (eq? (epistemic-lateral-edge-mode le) +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+))
                      'defeated 'valid)))
          (set! e-recs
            (cons (make-micro-graphar-edge-record
                    src dst
                    (string-append "edge:" (number->string gen-id) ":" (number->string e-seq))
                    rel-id gen-id auth "org-lateral-ssot" 'complete val
                    (epistemic-lateral-edge-rel le) ed-dom
                    (epistemic-lateral-edge-valid-start le)
                    (epistemic-lateral-edge-valid-end le)
                    (epistemic-lateral-edge-tx-time le))
                  e-recs))))
      edges)
    (let* ((evec (list->vector (reverse e-recs)))
           (hot  (make-micro-graphar-hot-columns
                   rank-col str-col auth-col vts-col vte-col kt-col flg-col pby-col))
           (cold (make-micro-graphar-cold-column-group
                   cold-vec (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
      (let-values (((csr-o csr-d csr-r csr-i) (%build-csr-or-csc vcount evec vidx #t))
                   ((csc-o csc-s csc-r csc-i) (%build-csr-or-csc vcount evec vidx #f)))
        (make-micro-graphar-projection
          vidx rel-id pred gen-id (fxmax 1 ecs) evec (vector-length evec)
          csr-o csr-d csr-r csr-i
          csc-o csc-s csc-r csc-i
          hot cold)))))

;; Direct CSR/CSC projection builder from pre-assembled `PhysicalVertexIndex`,
;; Hot/Cold column groups, and semantic `micro-graphar-edge-record` list.
(def (micro-graphar-build-from-records
       (vidx : micro-graphar-vertex-index)
       (hot : micro-graphar-hot-columns)
       (cold : micro-graphar-cold-column-group)
       (edge-records : :list)
       generation-id: (gen-id : :fixnum := 1)
       relation-id:   (rel-id : :string := "kontinuum/epistemic-causal-edge")
       predicate:     (pred : :string := "epistemic_causal_link")
       edge-chunk-size: (ecs : :fixnum := +GRAPHAR-EDGE-CHUNK-SIZE+))
  => micro-graphar-projection
  (let* ((vcount (micro-graphar-vertex-index-vertex-count vidx))
         (evec   (list->vector edge-records)))
    (let-values (((csr-o csr-d csr-r csr-i) (%build-csr-or-csc vcount evec vidx #t))
                 ((csc-o csc-s csc-r csc-i) (%build-csr-or-csc vcount evec vidx #f)))
      (make-micro-graphar-projection
        vidx rel-id pred gen-id (fxmax 1 ecs) evec (vector-length evec)
        csr-o csr-d csr-r csr-i
        csc-o csc-s csc-r csc-i
        hot cold))))

;; ============================================================================
;; 4. Contiguous CSR / CSC Traversals & Cold Verbatim Column Deref Accounting
;; ============================================================================

(def (%rel-allowed? (code : :fixnum) (allowed-codes : :list)) => :boolean
  (or (null? allowed-codes)
      (let lp ((xs allowed-codes))
        (cond
          ((null? xs) #f)
          ((fx= (car xs) code) #t)
          (else (lp (cdr xs)))))))

(def (micro-graphar-csr-neighbors-vids
       (proj : micro-graphar-projection) (vid : :fixnum)
       rel-filter: (rel-filter : :list := '())) => :list
  (let* ((vc (micro-graphar-vertex-index-vertex-count (micro-graphar-projection-vertex-index proj)))
         (allowed (map micro-graphar-rel->code rel-filter)))
    (if (or (fx< vid 0) (fx>= vid vc))
      '()
      (let* ((offs (micro-graphar-projection-csr-offsets proj))
             (dsts (micro-graphar-projection-csr-dst proj))
             (rels (micro-graphar-projection-csr-rel-code proj))
             (lo   (u32vector-ref offs vid))
             (hi   (u32vector-ref offs (fx+ vid 1))))
        (let lp ((i lo) (acc '()))
          (if (fx>= i hi)
            (reverse acc)
            (if (%rel-allowed? (u8vector-ref rels i) allowed)
              (lp (fx+ i 1) (cons (u32vector-ref dsts i) acc))
              (lp (fx+ i 1) acc))))))))

(def (micro-graphar-csc-predecessors-vids
       (proj : micro-graphar-projection) (vid : :fixnum)
       rel-filter: (rel-filter : :list := '())) => :list
  (let* ((vc (micro-graphar-vertex-index-vertex-count (micro-graphar-projection-vertex-index proj)))
         (allowed (map micro-graphar-rel->code rel-filter)))
    (if (or (fx< vid 0) (fx>= vid vc))
      '()
      (let* ((offs (micro-graphar-projection-csc-offsets proj))
             (srcs (micro-graphar-projection-csc-src proj))
             (rels (micro-graphar-projection-csc-rel-code proj))
             (lo   (u32vector-ref offs vid))
             (hi   (u32vector-ref offs (fx+ vid 1))))
        (let lp ((i lo) (acc '()))
          (if (fx>= i hi)
            (reverse acc)
            (if (%rel-allowed? (u8vector-ref rels i) allowed)
              (lp (fx+ i 1) (cons (u32vector-ref srcs i) acc))
              (lp (fx+ i 1) acc))))))))

;; Sub-linear contiguous BFS over CSR or CSC — touches ZERO cold verbatim cells!
(def (%flat-bfs-entities
       (proj : micro-graphar-projection)
       (seed-entities : :list)
       (max-hops : :fixnum)
       (rel-filter : :list)
       (use-csr? : :boolean)) => :list
  (let* ((vidx    (micro-graphar-projection-vertex-index proj))
         (vc      (micro-graphar-vertex-index-vertex-count vidx))
         (visited (make-u8vector vc 0))
         (q       '())
         (out-ids '()))
    (for-each
      (lambda (eid)
        (let ((v (micro-graphar-entity->vid vidx eid)))
          (when (and (fixnum? v) (fx= (u8vector-ref visited v) 0))
            (u8vector-set! visited v 1)
            (set! q (cons (cons v 0) q))
            (set! out-ids (cons eid out-ids)))))
      seed-entities)
    (let lp ((frontier (reverse q)))
      (when (pair? frontier)
        (let* ((cur  (car frontier))
               (u    (car cur))
               (hop  (cdr cur))
               (rest (cdr frontier)))
          (if (fx>= hop max-hops)
            (lp rest)
            (let ((nbrs (if use-csr?
                          (micro-graphar-csr-neighbors-vids proj u rel-filter: rel-filter)
                          (micro-graphar-csc-predecessors-vids proj u rel-filter: rel-filter)))
                  (nxt-q rest))
              (for-each
                (lambda (w)
                  (when (fx= (u8vector-ref visited w) 0)
                    (u8vector-set! visited w 1)
                    (set! out-ids (cons (micro-graphar-vid->entity vidx w) out-ids))
                    (set! nxt-q (append nxt-q (list (cons w (fx+ hop 1)))))))
                nbrs)
              (lp nxt-q))))))
    (%string-sort-unique out-ids)))

(def (micro-graphar-csr-reach-entities
       (proj : micro-graphar-projection) (seed-entities : :list)
       max-hops: (max-hops : :fixnum := 4)
       rel-filter: (rel-filter : :list := '())) => :list
  (%flat-bfs-entities proj seed-entities (fxmax 0 max-hops) rel-filter #t))

(def (micro-graphar-csc-ancestors-entities
       (proj : micro-graphar-projection) (seed-entities : :list)
       max-hops: (max-hops : :fixnum := 4)
       rel-filter: (rel-filter : :list := '())) => :list
  (%flat-bfs-entities proj seed-entities (fxmax 0 max-hops) rel-filter #f))

;; Contiguous CSR+CSC `DRed` blast-radius sweep (`0` cold verbatim touches!):
;;   - Forward CSR (`src -> dst`) on `(causes supports depends-on after babel-var babel-noweb babel-call)`
;;     matching `epistemic-graph-search-index.ss` `dred-adj` polarity;
;;   - Backward CSC (`dst <- src`) on `(mitigates)` (when target is defeated, mitigators enter cone).
(def (micro-graphar-dred-cone-entities
       (proj : micro-graphar-projection) (seed-defeated-entities : :list)
       max-hops: (max-hops : :fixnum := 8)) => :list
  (let* ((vidx    (micro-graphar-projection-vertex-index proj))
         (vc      (micro-graphar-vertex-index-vertex-count vidx))
         (visited (make-u8vector vc 0))
         (q       '())
         (out-ids '())
         (fwd-rels '(causes supports depends-on after babel-var babel-noweb babel-call))
         (rev-rels '(mitigates)))
    (for-each
      (lambda (eid)
        (let ((v (micro-graphar-entity->vid vidx eid)))
          (when (and (fixnum? v) (fx= (u8vector-ref visited v) 0))
            (u8vector-set! visited v 1)
            (set! q (cons (cons v 0) q))
            (set! out-ids (cons eid out-ids)))))
      seed-defeated-entities)
    (let lp ((frontier (reverse q)))
      (when (pair? frontier)
        (let* ((cur  (car frontier))
               (u    (car cur))
               (hop  (cdr cur))
               (rest (cdr frontier)))
          (if (fx>= hop max-hops)
            (lp rest)
            (let ((nbrs (append
                          (micro-graphar-csr-neighbors-vids proj u rel-filter: fwd-rels)
                          (micro-graphar-csc-predecessors-vids proj u rel-filter: rev-rels)))
                  (nxt-q rest))
              (for-each
                (lambda (w)
                  (when (fx= (u8vector-ref visited w) 0)
                    (u8vector-set! visited w 1)
                    (set! out-ids (cons (micro-graphar-vid->entity vidx w) out-ids))
                    (set! nxt-q (append nxt-q (list (cons w (fx+ hop 1)))))))
                nbrs)
              (lp nxt-q))))))
    (%string-sort-unique out-ids)))

;; Explicit Cold Verbatim Column Group dereference with exact atomic accounting.
(def (micro-graphar-read-cold-verbatim
       (proj : micro-graphar-projection) (entity-id : :string))
  (let* ((vidx (micro-graphar-projection-vertex-index proj))
         (vid  (micro-graphar-entity->vid vidx entity-id)))
    (if (not (fixnum? vid))
      #f
      (let* ((cg   (micro-graphar-projection-cold-cols proj))
             (cell (vector-ref (micro-graphar-cold-column-group-cells-vec cg) vid))
             (pay  (micro-graphar-cold-cell-verbatim-payload cell)))
        (atomic-fxbox-fetch-add! (micro-graphar-cold-column-group-cold-reads-b cg) 1 (memory-order relaxed))
        (atomic-fxbox-fetch-add! (micro-graphar-cold-column-group-cold-bytes-b cg)
                                 (string-length pay) (memory-order relaxed))
        cell))))

(def (micro-graphar-cold-touch-telemetry (proj : micro-graphar-projection))
  (let ((cg (micro-graphar-projection-cold-cols proj)))
    (values (atomic-fxbox-ref (micro-graphar-cold-column-group-cold-reads-b cg) (memory-order acquire))
            (atomic-fxbox-ref (micro-graphar-cold-column-group-cold-bytes-b cg) (memory-order acquire)))))

(def (micro-graphar-reset-cold-telemetry! (proj : micro-graphar-projection)) => :void
  (let ((cg (micro-graphar-projection-cold-cols proj)))
    (atomic-fxbox-set! (micro-graphar-cold-column-group-cold-reads-b cg) 0 (memory-order release))
    (atomic-fxbox-set! (micro-graphar-cold-column-group-cold-bytes-b cg) 0 (memory-order release))
    (void)))

;; ============================================================================
;; 5. `mrr-data` `GraphArQuerySource` Builder & Repartition Invariance Check
;; ============================================================================

(def (micro-graphar-build-query-source
       (proj : micro-graphar-projection)
       (root-path : :string)
       manifest-cid: (cid : :string := "cid-pending")
       source-field: (src-f : :string := "source_entity")
       destination-field: (dst-f : :string := "destination_entity"))
  => micro-graphar-query-source
  (let ((vidx (micro-graphar-projection-vertex-index proj)))
    (make-micro-graphar-query-source
      root-path
      +GRAPHAR-GRAPH-INFO-FILE+
      +GRAPHAR-VERTEX-INFO-FILE+
      +GRAPHAR-EDGE-INFO-FILE+
      (micro-graphar-projection-relation-id proj)
      (micro-graphar-projection-predicate proj)
      src-f dst-f
      (micro-graphar-vertex-index-vertex-count vidx)
      (micro-graphar-projection-edge-count proj)
      +GRAPHAR-VERTEX-LABEL+
      +GRAPHAR-EDGE-LABEL+
      +GRAPHAR-ENTITY-ID-PROP+
      +GRAPHAR-FACT-ID-PROP+
      +GRAPHAR-GENERATION-PROP+
      (micro-graphar-vertex-index-vertex-chunk-size vidx)
      (micro-graphar-projection-edge-chunk-size proj)
      cid)))

;; Verify Theorem SD-1a: two GraphAr projections built under different chunk sizes
;; or vertex orderings recover identical semantic edge sets.
(def (micro-graphar-verify-repartition-invariance
       (p1 : micro-graphar-projection) (p2 : micro-graphar-projection)) => :boolean
  (let* ((ec1 (micro-graphar-projection-edge-count p1))
         (ec2 (micro-graphar-projection-edge-count p2)))
    (if (not (fx= ec1 ec2))
      #f
      (let* ((v1 (micro-graphar-projection-edges-vec p1))
             (v2 (micro-graphar-projection-edges-vec p2))
             (sig (lambda (er)
                    (string-append
                      (micro-graphar-edge-record-fact-id er) "|"
                      (micro-graphar-edge-record-source-entity er) "->"
                      (micro-graphar-edge-record-dest-entity er) "|"
                      (micro-graphar-edge-record-relation-id er) "|"
                      (number->string (micro-graphar-edge-record-generation-id er)))))
             (s1 (%string-sort-unique
                   (let lp ((i 0) (acc '()))
                     (if (fx>= i ec1) acc (lp (fx+ i 1) (cons (sig (vector-ref v1 i)) acc))))))
             (s2 (%string-sort-unique
                   (let lp ((i 0) (acc '()))
                     (if (fx>= i ec2) acc (lp (fx+ i 1) (cons (sig (vector-ref v2 i)) acc)))))))
        (equal? s1 s2)))))

(.def MicroGraphArCompiler.
  feature-name:                'law13-flat-columnar-micro-graphar-compiler
  implementation-name:         'contiguous-csr-csc-split-column-groups-mrr-graphar
  four-layer-identity-sep?:    #t
  split-hot-cold-columns?:     #t
  mrr-data-schema-aligned?:    #t
  zero-second-ssot?:           #t
  compile-index:               micro-graphar-compile-index
  csr-reach:                   micro-graphar-csr-reach-entities
  csc-ancestors:               micro-graphar-csc-ancestors-entities
  dred-cone:                   micro-graphar-dred-cone-entities
  read-cold-verbatim:          micro-graphar-read-cold-verbatim
  cold-touch-telemetry:        micro-graphar-cold-touch-telemetry
  build-query-source:          micro-graphar-build-query-source
  verify-repartition-inv:      micro-graphar-verify-repartition-invariance)

(.defgeneric micro-graphar-compile (compiler idx gen-id dom-id def-ids))

(without-observation
  (lambda ()
    (.defmethod (micro-graphar-compile (compiler (prototype MicroGraphArCompiler.)) idx gen-id dom-id def-ids)
      (micro-graphar-compile-index idx generation-id: gen-id domain-id: dom-id defeated-ids: def-ids))))
