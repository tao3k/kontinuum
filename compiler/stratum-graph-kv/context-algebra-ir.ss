;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/compiler/stratum-graph-kv/context-algebra-ir
;;;
;;; Pure, Zero-Hardcoding, GPU-Agnostic `Context-C4-IR` Algebraic Library
;;; (RFC-0006 Constitutional Laws 5 & 6, REQ-ICS-1):
;;;   - Mediates the strict Agent Context System <-> Inference Context System (ICS)
;;;     boundary with ZERO GPU/FFI imports, ZERO runtime/server imports, and ZERO
;;;     agent-workflow or natural-language heuristics (`agentLeakCount == 0`).
;;;   - Represents inference context as a C4-certified partial-order DAG with three
;;;     lifecycle strata:
;;;       * Stratum 0 (`anchored-immutable`): system contracts, immutable baselines
;;;         protected by C4 ancestor emission (`suffix = true`).
;;;       * Stratum 1 (`causal-mutable-cone`): bi-temporal `(vt, kt)` tool outputs,
;;;         retrieved evidence, and edited files with explicit read/write sets and
;;;         Star-Causal canonical origin pinning (`p_start(R_k) = |Anchor|`).
;;;       * Stratum 2 (`ephemeral-working`): transient reasoning scratchpads.
;;;   - Provides deterministic C4 linearization with canonical content-digest sibling
;;;     ordering (Mode 2 Commutative Sibling Isomorphism), `O(blast_radius)` causal
;;;     diff cone retraction (Mode 3), and sorted wire serialization.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/stratum-graph-kv/core)

(export
  +context-stratum-anchor+
  +context-stratum-mutable+
  +context-stratum-ephemeral+
  (struct-out bitemporal-interval)
  (struct-out context-ir-atom)
  (struct-out context-ir-graph)
  (struct-out context-ir-linearized)
  (struct-out context-ir-diff-report)
  make-open-bitemporal-interval
  bitemporal-interval-valid?
  bitemporal-interval-active-at?
  context-ir-atom-canonical-digest
  create-context-ir-atom
  build-context-ir-graph
  context-ir-linearize
  context-ir-causal-diff
  context-ir-graph->canonical-wire
  ContextC4AlgebraLibrary.)

(def +context-stratum-anchor+    0)
(def +context-stratum-mutable+   1)
(def +context-stratum-ephemeral+ 2)

(defstruct bitemporal-interval
  ((vt-start : :fixnum)
   (vt-end   : :fixnum)  ;; `-1` means unbounded open interval `[vt-start, +inf)`
   (kt-start : :fixnum)
   (kt-end   : :fixnum)) ;; `-1` means unbounded open interval `[kt-start, +inf)`
  transparent: #t
  final: #t)

(def (make-open-bitemporal-interval (vt-start : :fixnum) (kt-start : :fixnum))
  => bitemporal-interval
  (make-bitemporal-interval vt-start -1 kt-start -1))

(def (bitemporal-interval-valid? (iv : bitemporal-interval)) => :boolean
  (using (b iv :- bitemporal-interval)
    (and (fx>= b.vt-start 0)
         (fx>= b.kt-start 0)
         (or (fx< b.vt-end 0) (fx>= b.vt-end b.vt-start))
         (or (fx< b.kt-end 0) (fx>= b.kt-end b.kt-start)))))

(def (bitemporal-interval-active-at?
       (iv : bitemporal-interval) (vt : :fixnum) (kt : :fixnum)) => :boolean
  (using (b iv :- bitemporal-interval)
    (and (bitemporal-interval-valid? iv)
         (fx>= vt b.vt-start)
         (or (fx< b.vt-end 0) (fx<= vt b.vt-end))
         (fx>= kt b.kt-start)
         (or (fx< b.kt-end 0) (fx<= kt b.kt-end)))))

(defstruct context-ir-atom
  ((id              : :string)
   (stratum         : :fixnum)
   (parents         : :list)     ;; list of parent atom `:string` IDs
   (token-len       : :fixnum)
   (content-digest  : :string)   ;; FNV-64 hex/decimal digest over payload or tokens
   (orthogonal?     : :boolean)  ;; true => C4 Star-Causal orthogonal region
   (bitemporal      : bitemporal-interval)
   (read-set        : :list)     ;; list of `:string` causal read keys
   (write-set       : :list)     ;; list of `:string` causal write keys
   (contract-handle : :symbol))  ;; structural handle `'none | `'ast | `'schema | `'lemma
  transparent: #t
  final: #t)

(defstruct context-ir-graph
  ((atoms       :~ hash-table?) ;; `id :string -> context-ir-atom`
   (ordered-ids : :list)        ;; deterministic C4 topological order
   (epoch       : :fixnum)
   (root-digest : :string))
  transparent: #t
  final: #t)

(defstruct context-ir-linearized
  ((ordered-ids       : :list)
   (anchor-ids        : :list)
   (mutable-ids       : :list)
   (ephemeral-ids     : :list)
   (anchor-len        : :fixnum)
   (anchor-digest     : :string)
   (root-digest       : :string)
   (star-causal-starts :~ hash-table?) ;; `id -> Star-Causal origin` (`|Anchor|` for orthogonal S1)
   (sequential-starts  :~ hash-table?) ;; `id -> cumulative sequential offset`
   (total-tokens      : :fixnum)
   (max-star-pos      : :fixnum))
  transparent: #t
  final: #t)

(defstruct context-ir-diff-report
  ((anchor-intact?   : :boolean)
   (unaffected-ids   : :list)
   (affected-ids     : :list)
   (preserved-tokens : :fixnum)
   (blast-tokens     : :fixnum)
   (total-tokens     : :fixnum))
  transparent: #t
  final: #t)

(def (%string-list-sort (xs : :list)) => :list
  (c4-stable-sort xs string<?))

(def (%string-list-dedup (xs : :list)) => :list
  (let ((sorted (%string-list-sort xs)))
    (let lp ((rest sorted) (prev #f) (acc '()))
      (if (null? rest)
        (reverse acc)
        (let ((cur (car rest)))
          (if (and prev (string=? prev cur))
            (lp (cdr rest) prev acc)
            (lp (cdr rest) cur (cons cur acc))))))))

(def (%string-lists-intersect? (a : :list) (b : :list)) => :boolean
  (let ((ht (make-hash-table)))
    (for-each (lambda (k) (hash-put! ht k #t)) a)
    (let lp ((rest b))
      (cond
       ((null? rest) #f)
       ((hash-get ht (car rest)) #t)
       (else (lp (cdr rest)))))))

(def (context-ir-atom-canonical-digest
       (id : :string) (stratum : :fixnum) (token-len : :fixnum)
       (payload-str : :string)) => :string
  (number->string
    (c4-fnv1a-64-string
      (string-append "ics-atom:" id ":" (number->string stratum)
                     ":" (number->string token-len) ":" payload-str))
    16))

(def (create-context-ir-atom
       (id : :string)
       (stratum : :fixnum)
       (token-len : :fixnum)
       parents: (parents '())
       content-digest: (content-digest #f)
       payload: (payload "")
       orthogonal?: (orthogonal? #t)
       bitemporal: (bitemporal (make-open-bitemporal-interval 0 0))
       read-set: (read-set '())
       write-set: (write-set '())
       contract-handle: (contract-handle 'none))
  => context-ir-atom
  (unless (and (fx>= stratum +context-stratum-anchor+)
               (fx<= stratum +context-stratum-ephemeral+))
    (error "context-ir-atom: stratum must be 0, 1, or 2" stratum))
  (unless (fx>= token-len 0)
    (error "context-ir-atom: token-len must be non-negative" token-len))
  (unless (bitemporal-interval-valid? bitemporal)
    (error "context-ir-atom: invalid bitemporal interval" bitemporal))
  (let ((dig (if (and (string? content-digest) (fx> (string-length content-digest) 0))
               content-digest
               (context-ir-atom-canonical-digest id stratum token-len payload))))
    (make-context-ir-atom
      id
      stratum
      (%string-list-dedup parents)
      token-len
      dig
      (and orthogonal? #t)
      bitemporal
      (%string-list-dedup read-set)
      (%string-list-dedup write-set)
      contract-handle)))

;; Deterministic Kahn topological sort with stratum & canonical-digest priority:
;;   1. Stratum-0 strictly precedes Stratum-1, which strictly precedes Stratum-2.
;;   2. Within the same stratum, orthogonal siblings sort by `(content-digest, id)`
;;      so reordered orthogonal documents normalize identically (Mode 2).
;;   3. Any cycle, unknown parent, or Stratum-0 depending on Stratum-1/2 fails closed.
(def (%atom-priority-less? (a : context-ir-atom) (b : context-ir-atom)) => :boolean
  (using ((aa a :- context-ir-atom)
          (bb b :- context-ir-atom))
    (cond
     ((not (fx= aa.stratum bb.stratum))
      (fx< aa.stratum bb.stratum))
     ((and aa.orthogonal? bb.orthogonal?
           (not (string=? aa.content-digest bb.content-digest)))
      (string<? aa.content-digest bb.content-digest))
     (else
      (string<? aa.id bb.id)))))

(def (%topological-c4-order (atoms :~ hash-table?)) => :list
  (let ((indeg (make-hash-table))
        (children (make-hash-table))
        (n 0))
    (hash-for-each
      (lambda (id atom)
        (set! n (fx+ n 1))
        (hash-put! indeg id 0)
        (hash-put! children id '()))
      atoms)
    (hash-for-each
      (lambda (id atom)
        (using (a atom :- context-ir-atom)
          (for-each
            (lambda (pid)
              (let ((parent (hash-get atoms pid)))
                (unless parent
                  (error "context-ir-graph: missing parent atom" id pid))
                (using (p parent :- context-ir-atom)
                  (when (fx< a.stratum p.stratum)
                    (error "context-ir-graph: lower stratum cannot depend on higher stratum"
                           id a.stratum pid p.stratum)))
                (hash-put! indeg id (fx+ (or (hash-get indeg id) 0) 1))
                (hash-put! children pid (cons id (or (hash-get children pid) '())))))
            a.parents)))
      atoms)
    (let ((ready '()))
      (hash-for-each
        (lambda (id deg)
          (when (fx= deg 0)
            (set! ready (cons (hash-get atoms id) ready))))
        indeg)
      (let lp ((queue (c4-stable-sort ready %atom-priority-less?))
               (out '()))
        (if (null? queue)
          (let ((ordered (reverse out)))
            (unless (fx= (length ordered) n)
              (error "context-ir-graph: cycle detected in C4 dependency DAG"))
            ordered)
          (let* ((head (car queue))
                 (hid (context-ir-atom-id head))
                 (rest (cdr queue))
                 (newly-ready '()))
            (for-each
              (lambda (cid)
                (let ((nd (fx- (hash-get indeg cid) 1)))
                  (hash-put! indeg cid nd)
                  (when (fx= nd 0)
                    (set! newly-ready (cons (hash-get atoms cid) newly-ready)))))
              (or (hash-get children hid) '()))
            (let ((next-q (if (null? newly-ready)
                            rest
                            (c4-stable-sort (append rest newly-ready) %atom-priority-less?))))
              (lp next-q (cons hid out)))))))))

(def (%compute-sequence-digest (atoms :~ hash-table?) (ids : :list)) => :string
  (let ((acc (call-with-output-string
               (lambda (p)
                 (for-each
                   (lambda (id)
                     (let ((a (hash-get atoms id)))
                       (when a
                         (using (aa a :- context-ir-atom)
                           (display aa.stratum p)
                           (display ":" p)
                           (display aa.content-digest p)
                           (display ":" p)
                           (display aa.token-len p)
                           (display ";" p)))))
                   ids)))))
    (number->string (c4-fnv1a-64-string acc) 16)))

(def (build-context-ir-graph (atom-list : :list) epoch: (epoch 1))
  => context-ir-graph
  (let ((ht (make-hash-table)))
    (for-each
      (lambda (a)
        (unless (context-ir-atom? a)
          (error "build-context-ir-graph: expected context-ir-atom" a))
        (let ((id (context-ir-atom-id a)))
          (when (hash-get ht id)
            (error "build-context-ir-graph: duplicate atom ID" id))
          (hash-put! ht id a)))
      atom-list)
    (let* ((ordered (%topological-c4-order ht))
           (root-dig (%compute-sequence-digest ht ordered)))
      (make-context-ir-graph ht ordered epoch root-dig))))

(def (context-ir-linearize (graph : context-ir-graph)) => context-ir-linearized
  (using (g graph :- context-ir-graph)
    (let ((anchors '())
          (mutables '())
          (ephemerals '())
          (anchor-len 0)
          (seq-pos 0)
          (max-star 0)
          (star-starts (make-hash-table))
          (seq-starts (make-hash-table)))
      ;; Pass 1: partition by stratum & compute Stratum-0 cumulative offsets.
      (for-each
        (lambda (id)
          (let ((a (hash-get g.atoms id)))
            (using (aa a :- context-ir-atom)
              (hash-put! seq-starts id seq-pos)
              (set! seq-pos (fx+ seq-pos aa.token-len))
              (cond
               ((fx= aa.stratum +context-stratum-anchor+)
                (hash-put! star-starts id anchor-len)
                (set! anchor-len (fx+ anchor-len aa.token-len))
                (set! max-star (fxmax max-star anchor-len))
                (set! anchors (cons id anchors)))
               ((fx= aa.stratum +context-stratum-mutable+)
                (set! mutables (cons id mutables)))
               (else
                (set! ephemerals (cons id ephemerals)))))))
        g.ordered-ids)
      (let* ((anchor-ids (reverse anchors))
             (mutable-ids (reverse mutables))
             (ephemeral-ids (reverse ephemerals))
             (anchor-dig (%compute-sequence-digest g.atoms anchor-ids))
             (non-orth-cursor anchor-len))
        ;; Pass 2: Theorem ICS-5 Star-Causal canonical origin pinning:
        ;;   - Orthogonal Stratum-1 regions start at `p_start = |Anchor|`.
        ;;   - Non-orthogonal Stratum-1 & Stratum-2 regions advance sequentially.
        (for-each
          (lambda (id)
            (let ((a (hash-get g.atoms id)))
              (using (aa a :- context-ir-atom)
                (if aa.orthogonal?
                  (begin
                    (hash-put! star-starts id anchor-len)
                    (set! max-star (fxmax max-star (fx+ anchor-len aa.token-len))))
                  (begin
                    (hash-put! star-starts id non-orth-cursor)
                    (set! non-orth-cursor (fx+ non-orth-cursor aa.token-len))
                    (set! max-star (fxmax max-star non-orth-cursor)))))))
          mutable-ids)
        (for-each
          (lambda (id)
            (let ((a (hash-get g.atoms id)))
              (using (aa a :- context-ir-atom)
                (hash-put! star-starts id non-orth-cursor)
                (set! non-orth-cursor (fx+ non-orth-cursor aa.token-len))
                (set! max-star (fxmax max-star non-orth-cursor)))))
          ephemeral-ids)
        (make-context-ir-linearized
          g.ordered-ids
          anchor-ids
          mutable-ids
          ephemeral-ids
          anchor-len
          anchor-dig
          g.root-digest
          star-starts
          seq-starts
          seq-pos
          max-star)))))

;; Mode 3: `O(blast_radius)` Causal Diff Cone Evaluation (REQ-ICS-2).
;; Retracts strictly atoms whose content/parents changed, their transitive C4
;; descendants, and any downstream atom whose `read-set` intersects any mutated
;; `write-set`; untouched orthogonal siblings remain 100% preserved!
(def (context-ir-causal-diff
       (old-graph : context-ir-graph)
       (new-graph : context-ir-graph)) => context-ir-diff-report
  (using ((og old-graph :- context-ir-graph)
          (ng new-graph :- context-ir-graph))
    (let ((affected (make-hash-table))
          (dirty-writes '())
          (anchor-intact? #t))
      ;; Step 1: direct mutations & insertions.
      (for-each
        (lambda (id)
          (let ((na (hash-get ng.atoms id))
                (oa (hash-get og.atoms id)))
            (using (nna na :- context-ir-atom)
              (let ((changed?
                     (or (not oa)
                         (not (fx= nna.stratum (context-ir-atom-stratum oa)))
                         (not (fx= nna.token-len (context-ir-atom-token-len oa)))
                         (not (string=? nna.content-digest (context-ir-atom-content-digest oa)))
                         (not (equal? nna.parents (context-ir-atom-parents oa))))))
                (when changed?
                  (hash-put! affected id #t)
                  (when (fx= nna.stratum +context-stratum-anchor+)
                    (set! anchor-intact? #f))
                  (set! dirty-writes (append nna.write-set dirty-writes)))))))
        ng.ordered-ids)
      ;; Also check if any old Stratum-0 anchor was removed.
      (hash-for-each
        (lambda (oid oa)
          (when (and (fx= (context-ir-atom-stratum oa) +context-stratum-anchor+)
                     (not (hash-get ng.atoms oid)))
            (set! anchor-intact? #f)))
        og.atoms)
      ;; Step 2: propagate through topological order (if anchor changed, all
      ;; dependents fail closed; otherwise strictly transitive parents + read/write).
      (let ((dirty-write-set (%string-list-dedup dirty-writes)))
        (for-each
          (lambda (id)
            (let ((na (hash-get ng.atoms id)))
              (using (nna na :- context-ir-atom)
                (let ((parent-dirty?
                       (let lp ((ps nna.parents))
                         (cond
                          ((null? ps) #f)
                          ((hash-get affected (car ps)) #t)
                          (else (lp (cdr ps))))))
                      (rw-dirty?
                       (and (not (null? dirty-write-set))
                            (not (null? nna.read-set))
                            (%string-lists-intersect? nna.read-set dirty-write-set))))
                  (when (or (not anchor-intact?) parent-dirty? rw-dirty?)
                    (hash-put! affected id #t)
                    (unless (null? nna.write-set)
                      (set! dirty-write-set
                            (%string-list-dedup (append nna.write-set dirty-write-set)))))))))
          ng.ordered-ids))
      ;; Step 3: tally preserved vs blast-radius tokens.
      (let ((unaff '()) (aff '()) (pres-tok 0) (blast-tok 0) (tot-tok 0))
        (for-each
          (lambda (id)
            (let ((tl (context-ir-atom-token-len (hash-get ng.atoms id))))
              (set! tot-tok (fx+ tot-tok tl))
              (if (hash-get affected id)
                (begin (set! aff (cons id aff))
                       (set! blast-tok (fx+ blast-tok tl)))
                (begin (set! unaff (cons id unaff))
                       (set! pres-tok (fx+ pres-tok tl))))))
          ng.ordered-ids)
        (make-context-ir-diff-report
          anchor-intact?
          (reverse unaff)
          (reverse aff)
          pres-tok
          blast-tok
          tot-tok)))))

(def (context-ir-graph->canonical-wire (graph : context-ir-graph)) => :string
  (using (g graph :- context-ir-graph)
    (let ((lin (context-ir-linearize graph)))
      (call-with-output-string
        (lambda (p)
          (c4-emit-sorted-json
            (cons 'kv
                  (list
                    (cons "epoch" g.epoch)
                    (cons "root_digest" g.root-digest)
                    (cons "anchor_digest" (context-ir-linearized-anchor-digest lin))
                    (cons "anchor_len" (context-ir-linearized-anchor-len lin))
                    (cons "total_tokens" (context-ir-linearized-total-tokens lin))
                    (cons "max_star_pos" (context-ir-linearized-max-star-pos lin))
                    (cons "ordered_ids" g.ordered-ids)))
            p))))))

(.def ContextC4AlgebraLibrary.
  zero-hardcoding?: #t
  gpu-agnostic?: #t
  stratum-count: 3
  agent-leak-count: 0
  atom: create-context-ir-atom
  build-graph: build-context-ir-graph
  linearize: context-ir-linearize
  causal-diff: context-ir-causal-diff
  wire-project: context-ir-graph->canonical-wire)
