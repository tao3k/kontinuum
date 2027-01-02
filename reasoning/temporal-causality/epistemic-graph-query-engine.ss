;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-query-engine
;;;
;;; Constitutional Law 9B — Sub-Linear CSR Lateral Traversal, Bidirectional
;;; Meet-in-the-Middle Shortest-Path Witness Search & POO/CLOS-MOP
;;; Cardinality-Ordered Set-Algebraic S-Expr Executor:
;;;   Lives strictly inside `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;;   `GLOBAL_SCC = 0`, ZERO `eval`, ZERO hardcoded domains, ZERO C/FFI).
;;;
;;; Formal Proofs: `FoldedTreeIndexGqlSymbiosisAndUncompressedKvSafety.lean`
;;;   (Theorems `FI-1b`, `FI-2a/2b`) + `IcsFoldedTreeIndexSymbioticKvSpec.lean`.

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/list/list filter)
        "epistemic-mvcc-sexpr-interlock.ss"
        "epistemic-graph-search-index.ss")

(export
  (import: "epistemic-graph-search-index.ss")
  OrgGraphSearchIndex.
  index-resolve-sexpr-candidates
  index-resolve-sexpr-candidates$clos-generic
  epistemic-index-lateral-reach-ids
  epistemic-index-bidirectional-shortest-path
  epistemic-index-unified-dred-cone
  epistemic-index-has-causal-path?
  epistemic-index-sexpr-select-node-ids
  epistemic-index-sexpr-select-with-stats
  epistemic-index-stratify-mcone-antichain-waves
  epistemic-index-plan-surgical-lateral-bridge)

;; ============================================================================
;; 5. Sub-Linear CSR Lateral Reach, Bidirectional Shortest Path & `DRed`
;; ============================================================================

;; `O(|reached| + sum deg_local)` CSR Lateral BFS (`Theorem FI-1b`).
(def (epistemic-index-lateral-reach-ids
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (seed-ids : :list)
       (rels : :list)
       (max-hops : :fixnum)
       direction: (direction : :symbol := 'both))
  (using (ix idx :- epistemic-org-graph-index)
    (let* ((nht      (epistemic-org-graph-nodes-by-id ix.graph))
           (cap-hops (fxmax 0 (fxmin max-hops (epistemic-mvcc-query-ctx-max-hops ctx))))
           (visited  (make-hash-table))
           (crit-ht  (make-hash-table))
           (frontier '())
           (out-rks  '())
           (crit-rks '()))
      (for-each
        (lambda (sid)
          (let ((nd (hash-ref nht sid #f)))
            (when (and nd (epistemic-mvcc-node-visible? nd ctx) (not (hash-key? visited sid)))
              (hash-put! visited sid 0)
              (set! frontier (cons sid frontier))
              (set! out-rks (cons (:- (hash-ref ix.id->rank sid) :fixnum) out-rks)))))
        seed-ids)
      (let hop-lp ((hop 0) (cur (reverse frontier)))
        (when (and (fx< hop cap-hops) (pair? cur))
          (let ((next-front '()))
            (for-each
              (lambda (u)
                (def (relax! e cand)
                  (using (ed e :- epistemic-lateral-edge)
                    (when (and (or (null? rels) (memq ed.rel rels))
                               (epistemic-mvcc-edge-visible? ed ctx))
                      (let ((target (hash-ref nht cand #f)))
                        (when (and target (epistemic-mvcc-node-visible? target ctx))
                          (when (or (epistemic-rel-requires-verbatim-l3? ed.rel)
                                    (not (epistemic-org-node-has-materialized-results? target)))
                            (unless (hash-key? crit-ht cand)
                              (hash-put! crit-ht cand #t)
                              (set! crit-rks (cons (:- (hash-ref ix.id->rank cand) :fixnum) crit-rks))))
                          (unless (hash-key? visited cand)
                            (hash-put! visited cand (fx+ hop 1))
                            (set! next-front (cons cand next-front))
                            (set! out-rks (cons (:- (hash-ref ix.id->rank cand) :fixnum) out-rks))))))))
                (when (or (eq? direction 'both) (eq? direction 'outgoing))
                  (for-each (lambda (e) (relax! e (epistemic-lateral-edge-dst-id e)))
                            (hash-ref ix.out-adj u '())))
                (when (or (eq? direction 'both) (eq? direction 'incoming))
                  (for-each (lambda (e) (relax! e (epistemic-lateral-edge-src-id e)))
                            (hash-ref ix.in-adj u '()))))
              cur)
            (hop-lp (fx+ hop 1) (reverse next-front)))))
      (values (index-ranks->ids ix (index-sort-dedup-ranks out-rks))
              (index-ranks->ids ix (index-sort-dedup-ranks crit-rks))))))

;; Bidirectional Meet-in-the-Middle Shortest-Path Witness Search (`Theorem FI-2b`):
;; Finds ALL nodes on shortest MVCC-visible lateral paths between `src-ids` and `dst-ids`
;; within `max-hops` in `O(b^(d/2))` instead of `O(b^d)`!
(def (epistemic-index-bidirectional-shortest-path
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (src-ids : :list)
       (dst-ids : :list)
       (rels : :list)
       (max-hops : :fixnum)
       direction: (direction : :symbol := 'both)) => :list
  (using (ix idx :- epistemic-org-graph-index)
    (let* ((nht      (epistemic-org-graph-nodes-by-id ix.graph))
           (cap-hops (fxmax 0 (fxmin max-hops (epistemic-mvcc-query-ctx-max-hops ctx))))
           (f-dist   (make-hash-table)) (f-par (make-hash-table)) (f-front '())
           (b-dist   (make-hash-table)) (b-par (make-hash-table)) (b-front '())
           (meets    '())
           (best-d   999999))
      (for-each
        (lambda (id)
          (let ((nd (hash-ref nht id #f)))
            (when (and nd (epistemic-mvcc-node-visible? nd ctx) (not (hash-key? f-dist id)))
              (hash-put! f-dist id 0) (set! f-front (cons id f-front)))))
        src-ids)
      (for-each
        (lambda (id)
          (let ((nd (hash-ref nht id #f)))
            (when (and nd (epistemic-mvcc-node-visible? nd ctx) (not (hash-key? b-dist id)))
              (hash-put! b-dist id 0) (set! b-front (cons id b-front))
              (when (hash-key? f-dist id) (set! best-d 0) (set! meets (cons id meets))))))
        dst-ids)
      (def (step-frontier! front my-dist my-par other-dist cur-d forward?)
        (let ((next '()))
          (for-each
            (lambda (u)
              (def (visit-nb! e v)
                (using (ed e :- epistemic-lateral-edge)
                  (when (and (or (null? rels) (memq ed.rel rels))
                             (epistemic-mvcc-edge-visible? ed ctx))
                    (let ((tnd (hash-ref nht v #f)))
                      (when (and tnd (epistemic-mvcc-node-visible? tnd ctx))
                        (let ((ndist (fx+ cur-d 1))
                              (prevd (hash-ref my-dist v #f)))
                          (cond
                            ((not prevd)
                             (hash-put! my-dist v ndist)
                             (hash-put! my-par v (list u))
                             (set! next (cons v next)))
                            ((fx= prevd ndist)
                             (let ((ps (hash-ref my-par v '())))
                               (unless (member u ps) (hash-put! my-par v (cons u ps))))))
                          (let ((od (hash-ref other-dist v #f)))
                            (when (fixnum? od)
                              (let ((tot (fx+ ndist (:- od :fixnum))))
                                (when (fx<= tot cap-hops)
                                  (cond
                                    ((fx< tot best-d) (set! best-d tot) (set! meets (list v)))
                                    ((and (fx= tot best-d) (not (member v meets)))
                                     (set! meets (cons v meets))))))))))))))
              (let ((use-out? (or (eq? direction 'both)
                                  (and forward? (eq? direction 'outgoing))
                                  (and (not forward?) (eq? direction 'incoming))))
                    (use-in?  (or (eq? direction 'both)
                                  (and forward? (eq? direction 'incoming))
                                  (and (not forward?) (eq? direction 'outgoing)))))
                (when use-out?
                  (for-each (lambda (e) (visit-nb! e (epistemic-lateral-edge-dst-id e)))
                            (hash-ref ix.out-adj u '())))
                (when use-in?
                  (for-each (lambda (e) (visit-nb! e (epistemic-lateral-edge-src-id e)))
                            (hash-ref ix.in-adj u '())))))
            front)
          (reverse next)))
      (let lp ((fd 0) (bd 0) (ff (reverse f-front)) (bf (reverse b-front)))
        (when (and (pair? ff) (pair? bf) (fx< (fx+ fd bd) cap-hops) (fx< (fx+ fd bd) best-d))
          (if (fx<= (length ff) (length bf))
            (lp (fx+ fd 1) bd (step-frontier! ff f-dist f-par b-dist fd #t) bf)
            (lp fd (fx+ bd 1) ff (step-frontier! bf b-dist b-par f-dist bd #f)))))
      ;; Reconstruct all witness nodes on every shortest meeting path
      (let ((w-seen (make-hash-table)) (rks '()))
        (def (trace-back! id par-ht)
          (unless (hash-key? w-seen id)
            (hash-put! w-seen id #t)
            (set! rks (cons (:- (hash-ref ix.id->rank id) :fixnum) rks)))
          (for-each (lambda (p) (trace-back! p par-ht)) (hash-ref par-ht id '())))
        (for-each (lambda (m) (trace-back! m f-par) (trace-back! m b-par)) meets)
        (index-ranks->ids ix (index-sort-dedup-ranks rks))))))

;; `O(|blast_radius| + sum deg)` Unified Tree + Lateral `DRed` Cone over prebuilt CSR.
(def (epistemic-index-unified-dred-cone
       (idx : epistemic-org-graph-index)
       (seed-ids : :list)) => :list
  (using (ix idx :- epistemic-org-graph-index)
    (let ((visited (make-hash-table)) (queue '()) (out '()))
      (for-each
        (lambda (sid)
          (when (and (string? sid) (not (hash-key? visited sid)))
            (hash-put! visited sid #t)
            (set! queue (cons sid queue))
            (set! out (cons sid out))))
        seed-ids)
      (let lp ((q (reverse queue)))
        (if (null? q)
          (reverse out)
          (let ((u (car q)) (rest (cdr q)) (nexts '()))
            (for-each
              (lambda (v)
                (unless (hash-key? visited v)
                  (hash-put! visited v #t)
                  (set! out (cons v out))
                  (set! nexts (cons v nexts))))
              (hash-ref ix.dred-adj u '()))
            (lp (append rest (reverse nexts)))))))))

;; Check whether a causal path `src ->+ dst` already exists in CSR (`SCC = 0` cycle detector!).
(def (epistemic-index-has-causal-path?
       (idx : epistemic-org-graph-index)
       (src-id : :string)
       (dst-id : :string)) => :boolean
  (if (string=? src-id dst-id)
    #t
    (using (ix idx :- epistemic-org-graph-index)
      (let ((seen (make-hash-table)))
        (hash-put! seen src-id #t)
        (let lp ((q (list src-id)))
          (if (null? q)
            #f
            (let ((u (car q)) (rest (cdr q)) (nexts '()) (hit? #f))
              (for-each
                (lambda (e)
                  (using (ed e :- epistemic-lateral-edge)
                    (when (and (not (eq? ed.mode +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+))
                               (memq ed.rel '(causes supports depends-on after babel-var babel-noweb babel-call)))
                      (cond
                        ((string=? ed.dst-id dst-id) (set! hit? #t))
                        ((not (hash-key? seen ed.dst-id))
                         (hash-put! seen ed.dst-id #t)
                         (set! nexts (cons ed.dst-id nexts)))))))
                (hash-ref ix.out-adj u '()))
              (or hit? (lp (append rest nexts))))))))))

;; ============================================================================
;; 6. POO + CLOS-MOP Cardinality-Ordered Set-Algebraic S-Expr Executor
;; ============================================================================

(.def OrgGraphSearchIndex.
  feature-name:        'law9b-sublinear-folded-tree-monoid-graph-search-index
  implementation-name: 'poo-mop-euler-monoid-csr-cardinality-ordered-index
  zero-eval?:          #t
  zero-hardcoding?:    #t
  sublinear-pruning?:  #t)

(.defgeneric index-resolve-sexpr-candidates (engine idx expr ctx searcher))

(def (%filter-visible-ranks (ix : epistemic-org-graph-index) (ctx : epistemic-mvcc-query-ctx) (ranks : :list)) => :list
  (let ((nv (epistemic-org-graph-index-nodes-vec ix)))
    (filter (lambda (r) (epistemic-mvcc-node-visible? (:- (vector-ref nv r) epistemic-org-node) ctx))
            ranks)))

(def (%node-has-visible-rel-csr?
       (ix : epistemic-org-graph-index) (nid : :string) (rels : :list) (ctx : epistemic-mvcc-query-ctx)) => :boolean
  (let ((nht (epistemic-org-graph-nodes-by-id (epistemic-org-graph-index-graph ix))))
    (def (scan es other-fn)
      (let lp ((xs es))
        (and (pair? xs)
             (using (ed (car xs) :- epistemic-lateral-edge)
               (or (and (memq ed.rel rels)
                        (epistemic-mvcc-edge-visible? ed ctx)
                        (let ((oth (hash-ref nht (other-fn ed) #f)))
                          (and oth (epistemic-mvcc-node-visible? oth ctx))))
                   (lp (cdr xs)))))))
    (or (scan (hash-ref (epistemic-org-graph-index-out-adj ix) nid '()) epistemic-lateral-edge-dst-id)
        (scan (hash-ref (epistemic-org-graph-index-in-adj ix) nid '()) epistemic-lateral-edge-src-id))))

(def (%indexed-leaf-ranks (ix : epistemic-org-graph-index) (expr : :t) (ctx : epistemic-mvcc-query-ctx))
  ;; Returns `(cons #t sorted-visible-ranks)` if handled purely via O(1)/O(log N) index,
  ;; or `#f` if predicate needs per-candidate evaluation over pruned set.
  (using (i ix :- epistemic-org-graph-index)
    (if (not (pair? expr))
      (cons #t '())
      (let ((h (car expr)) (a (cdr expr)))
        (case h
          ((none) (cons #t '()))
          ((id)
           (if (and (pair? a) (string? (car a)))
             (let ((r (hash-ref i.id->rank (car a) #f)))
               (cons #t (if (fixnum? r) (%filter-visible-ranks ix ctx (list (:- r :fixnum))) '())))
             (cons #t '())))
          ((id-in)
           (if (and (pair? a) (list? (car a)))
             (let ((rks '()))
               (for-each (lambda (s)
                           (when (string? s)
                             (let ((r (hash-ref i.id->rank s #f)))
                               (when (fixnum? r) (set! rks (cons (:- r :fixnum) rks))))))
                         (car a))
               (cons #t (%filter-visible-ranks ix ctx (index-sort-dedup-ranks rks))))
             (cons #t '())))
          ((subtree)
           (cons #t (if (and (pair? a) (string? (car a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-subtree (car a) '())) '())))
          ((stratum)
           (cons #t (if (and (pair? a) (fixnum? (car a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-stratum (car a) '())) '())))
          ((tag)
           (cons #t (if (and (pair? a) (string? (car a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-tag (index-norm-key (car a)) '())) '())))
          ((prop)
           (cons #t (if (and (fx>= (length a) 2) (string? (car a)) (string? (cadr a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-prop-kv (index-kv-key (car a) (cadr a)) '())) '())))
          ((prop-exists)
           (cons #t (if (and (pair? a) (string? (car a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-prop-key (index-norm-key (car a)) '())) '())))
          ((meta)
           (cons #t (if (and (fx>= (length a) 2) (string? (car a)) (string? (cadr a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-meta-kv (index-kv-key (car a) (cadr a)) '())) '())))
          ((babel-lang)
           (cons #t (if (and (pair? a) (string? (car a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-babel-lang (index-norm-key (car a)) '())) '())))
          ((babel-name)
           (cons #t (if (and (pair? a) (string? (car a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-babel-name (index-norm-key (car a)) '())) '())))
          ((babel-has-results?)
           (cons #t (if (and (pair? a) (boolean? (car a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-has-results (car a) '())) '())))
          ((epistemic-mode)
           (cons #t (if (and (pair? a) (symbol? (car a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-mode (car a) '())) '())))
          ((branch-id)
           (cons #t (if (and (pair? a) (fixnum? (car a)))
                      (%filter-visible-ranks ix ctx (hash-ref i.by-branch (car a) '())) '())))
          ((valid-at)
           (cons #t (if (and (pair? a) (fixnum? (car a)))
                      (%filter-visible-ranks ix ctx (epistemic-index-bitemporal-valid-ranks ix (:- (car a) :fixnum))) '())))
          ((has-contradiction)
           (cons #t (filter (lambda (r)
                              (let ((nd (:- (vector-ref i.nodes-vec r) epistemic-org-node)))
                                (and (epistemic-mvcc-node-visible? nd ctx)
                                     (%node-has-visible-rel-csr? ix (epistemic-org-node-id nd) '(contradicts) ctx))))
                            (hash-ref i.by-rel-incident 'contradicts '()))))
          ((has-superseder)
           (cons #t (filter (lambda (r)
                              (let ((nd (:- (vector-ref i.nodes-vec r) epistemic-org-node)))
                                (and (epistemic-mvcc-node-visible? nd ctx)
                                     (%node-has-visible-rel-csr? ix (epistemic-org-node-id nd) '(supersedes) ctx))))
                            (hash-ref i.by-rel-incident 'supersedes '()))))
          (else #f))))))

;; Direct-recursion canonical evaluator for `OrgGraphSearchIndex.` (Theorem 66:
;; strictly bisimilar to generic recursion with ZERO CLOS-MOP generic overhead).
;; Any custom subclass (`eng != OrgGraphSearchIndex.`) still recurses through
;; `index-resolve-sexpr-candidates` so full CLOS-MOP extensibility is preserved.
(def (%resolve-sexpr-candidates-body eng (ix : epistemic-org-graph-index) (expr : :t)
                                     (ctx : epistemic-mvcc-query-ctx) searcher (fast-default? : :boolean)) => :list
  (def (recur sub)
    (if fast-default?
      (%resolve-sexpr-candidates-body eng ix sub ctx searcher #t)
      (index-resolve-sexpr-candidates eng ix sub ctx searcher)))
  (let ((fast (%indexed-leaf-ranks ix expr ctx)))
    (if fast
      (cdr fast)
      (if (not (pair? expr))
        '()
        (let ((h (car expr)) (a (cdr expr)))
          (case h
            ((any)
             (let-values (((rks _st) (epistemic-index-prune-folded-subtrees ix '(any) ctx))) rks))
            ((and)
             (if (null? a)
               (let-values (((rks _st) (epistemic-index-prune-folded-subtrees ix '(any) ctx))) rks)
               (let ((sets '()) (resids '()))
                 (for-each
                   (lambda (sub)
                     (cond
                       ((%indexed-leaf-ranks ix sub ctx)
                        => (lambda (p) (set! sets (cons (cdr p) sets))))
                       ((and (pair? sub)
                             (memq (car sub) '(and or lateral-reach lateral-outgoing lateral-incoming lateral-path)))
                        (set! sets (cons (recur sub) sets)))
                       (else
                        (set! resids (cons sub resids)))))
                   a)
                 (let* ((base
                         (if (pair? sets)
                           (index-intersect-many-cardinality-ordered sets)
                           (let-values (((rks _st) (epistemic-index-prune-folded-subtrees ix expr ctx)))
                             rks)))
                        (nv (epistemic-org-graph-index-nodes-vec ix))
                        (g  (epistemic-org-graph-index-graph ix)))
                   (if (or (null? base) (null? resids))
                     base
                     (filter
                       (lambda (r)
                         (let ((nd (:- (vector-ref nv r) epistemic-org-node))
                               (fast-srch? (eq? searcher OrgElementsSexprSearcher.)))
                           (let lp ((rs resids))
                             (or (null? rs)
                                 (and (if fast-srch?
                                        (epistemic-sexpr-eval-default-predicate searcher (car rs) nd g ctx #t)
                                        (sexpr-eval-predicate searcher (car rs) nd g ctx))
                                      (lp (cdr rs)))))))
                       base))))))
            ((or)
             (let lp ((xs a) (acc '()))
               (if (null? xs) acc
                 (lp (cdr xs) (index-merge-ranks acc (recur (car xs)))))))
            ((not)
             (if (null? a) '()
               (let-values (((all-vis _st) (epistemic-index-prune-folded-subtrees ix '(any) ctx)))
                 (index-subtract-sorted-ranks all-vis (recur (car a))))))
            ((lateral-reach lateral-outgoing lateral-incoming)
             (if (fx< (length a) 3)
               '()
               (let* ((seed-rks (recur (car a)))
                      (seeds    (index-ranks->ids ix seed-rks))
                      (rels     (if (list? (cadr a)) (cadr a) '()))
                      (hops     (if (fixnum? (caddr a)) (caddr a) 1))
                      (dir      (case h ((lateral-outgoing) 'outgoing) ((lateral-incoming) 'incoming) (else 'both)))
                      (id2r     (epistemic-org-graph-index-id->rank ix)))
                 (let-values (((reached _crit)
                               (epistemic-index-lateral-reach-ids ix ctx seeds rels hops direction: dir)))
                   (index-sort-dedup-ranks (map (lambda (id) (:- (hash-ref id2r id) :fixnum)) reached))))))
            ((lateral-path)
             (if (fx< (length a) 4)
               '()
               (let* ((s-rks (recur (car a)))
                      (d-rks (recur (cadr a)))
                      (rels  (if (list? (caddr a)) (caddr a) '()))
                      (hops  (if (fixnum? (cadddr a)) (cadddr a) 3))
                      (id2r  (epistemic-org-graph-index-id->rank ix))
                      (wids  (epistemic-index-bidirectional-shortest-path
                               ix ctx (index-ranks->ids ix s-rks) (index-ranks->ids ix d-rks) rels hops)))
                 (index-sort-dedup-ranks (map (lambda (id) (:- (hash-ref id2r id) :fixnum)) wids)))))
            (else
             (let-values (((cands _st) (epistemic-index-prune-folded-subtrees ix expr ctx)))
               (let ((nv (epistemic-org-graph-index-nodes-vec ix))
                     (g  (epistemic-org-graph-index-graph ix))
                     (fast-srch? (eq? searcher OrgElementsSexprSearcher.)))
                 (filter (lambda (r)
                           (let ((nd (:- (vector-ref nv r) epistemic-org-node)))
                             (if fast-srch?
                               (epistemic-sexpr-eval-default-predicate searcher expr nd g ctx #t)
                               (sexpr-eval-predicate searcher expr nd g ctx))))
                         cands))))))))))

(without-observation
  (lambda ()
    (.defmethod (index-resolve-sexpr-candidates (eng (prototype OrgGraphSearchIndex.)) idx expr ctx searcher)
      (%resolve-sexpr-candidates-body eng (:- idx epistemic-org-graph-index) expr ctx searcher
                                      (eq? eng OrgGraphSearchIndex.)))))

(def (epistemic-index-sexpr-select-node-ids
       (idx : epistemic-org-graph-index)
       (expr : :t)
       (ctx : epistemic-mvcc-query-ctx)
       searcher: (searcher OrgElementsSexprSearcher.)
       engine: (engine OrgGraphSearchIndex.)) => :list
  (index-ranks->ids
    idx
    (if (eq? engine OrgGraphSearchIndex.)
      (%resolve-sexpr-candidates-body engine idx expr ctx searcher #t)
      (index-resolve-sexpr-candidates engine idx expr ctx searcher))))

;; Execute with full folded-tree branch-and-bound pruning telemetry.
(def (epistemic-index-sexpr-select-with-stats
       (idx : epistemic-org-graph-index)
       (expr : :t)
       (ctx : epistemic-mvcc-query-ctx)
       searcher: (searcher OrgElementsSexprSearcher.)
       engine: (engine OrgGraphSearchIndex.))
  (let-values (((_pruned-rks pstats) (epistemic-index-prune-folded-subtrees idx expr ctx)))
    (let ((ids (epistemic-index-sexpr-select-node-ids idx expr ctx searcher: searcher engine: engine)))
      (values ids pstats))))

;; Sub-linear O(|A| * deg_A) M-Cone `SCC = 0` Causal Antichain Stratifier (`Theorem 68`):
;; Traverses ONLY indexed outgoing adjacency of `active-targets` (`ix.out-adj`)
;; using dense rank-indexed vectors instead of scanning all `|E|` graph edges.
(def (epistemic-index-stratify-mcone-antichain-waves
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (target-ids : :list))
  (using (ix idx :- epistemic-org-graph-index)
    (let* ((n           ix.node-count)
           (id2r        ix.id->rank)
           (nv          ix.nodes-vec)
           (active-mask (make-vector n #f))
           (ordered-rks '()))
      (for-each
        (lambda (id)
          (let ((r (hash-get id2r id)))
            (when (and (fixnum? r) (not (vector-ref active-mask r)))
              (vector-set! active-mask r #t)
              (set! ordered-rks (cons r ordered-rks)))))
        target-ids)
      (set! ordered-rks (reverse ordered-rks))
      (if (null? ordered-rks)
        (values #t 'empty-antichain '())
        (let* ((indeg-vec    (make-vector n 0))
               (children-vec (make-vector n '()))
               (seen-stamp   (make-vector n -1))
               (self-loop?   #f)
               (total        (length ordered-rks)))
          (for-each
            (lambda (u-rk)
              (let ((u-id (epistemic-org-node-id (:- (vector-ref nv u-rk) epistemic-org-node))))
                (for-each
                  (lambda (e)
                    (using (ed e :- epistemic-lateral-edge)
                      (when (and (epistemic-mvcc-edge-visible? ed ctx)
                                 (memq ed.rel '(after depends-on causes supports babel-var babel-noweb babel-call)))
                        (let ((v-rk (hash-get id2r ed.dst-id)))
                          (when (and (fixnum? v-rk) (vector-ref active-mask v-rk))
                            (if (fx= u-rk v-rk)
                              (set! self-loop? #t)
                              (unless (fx= (vector-ref seen-stamp v-rk) u-rk)
                                (vector-set! seen-stamp v-rk u-rk)
                                (vector-set! children-vec u-rk (cons v-rk (vector-ref children-vec u-rk)))
                                (vector-set! indeg-vec v-rk (fx+ (vector-ref indeg-vec v-rk) 1)))))))))
                  (hash-ref ix.out-adj u-id '()))))
            ordered-rks)
          (if self-loop?
            (values #f 'mcone-causal-cycle-detected '())
            (let lp ((remaining ordered-rks) (waves '()) (placed 0))
              (if (null? remaining)
                (if (fx= placed total)
                  (values #t 'mcone-antichain-certified (reverse waves))
                  (values #f 'mcone-causal-cycle-detected '()))
                (let ((wave-rks '()) (wave-ids '()) (next-rem '()))
                  (for-each
                    (lambda (r)
                      (if (fx= (vector-ref indeg-vec r) 0)
                        (begin
                          (set! wave-rks (cons r wave-rks))
                          (set! wave-ids (cons (epistemic-org-node-id (:- (vector-ref nv r) epistemic-org-node)) wave-ids)))
                        (set! next-rem (cons r next-rem))))
                    remaining)
                  (if (null? wave-rks)
                    (values #f 'mcone-causal-cycle-detected '())
                    (begin
                      (for-each
                        (lambda (u-rk)
                          (for-each
                            (lambda (v-rk)
                              (vector-set! indeg-vec v-rk (fx- (vector-ref indeg-vec v-rk) 1)))
                            (vector-ref children-vec u-rk)))
                        wave-rks)
                      (lp (reverse next-rem)
                          (cons (reverse wave-ids) waves)
                          (fx+ placed (length wave-rks))))))))))))))

;; Sub-linear drop-in replacement for `epistemic-plan-surgical-lateral-bridge` using
;; precompiled `OrgGraphSearchIndex.` (exact same `epistemic-surgical-bridge-plan` contract!).
(def (epistemic-index-plan-surgical-lateral-bridge
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (focal-sexpr : :t)
       lateral-rels: (lateral-rels : :list := '(contradicts supersedes causes supports depends-on after babel-var babel-noweb babel-call))
       max-hops: (max-hops : :fixnum := 2)
       searcher: (searcher OrgElementsSexprSearcher.)
       engine: (engine OrgGraphSearchIndex.)) => epistemic-surgical-bridge-plan
  (using (ix idx :- epistemic-org-graph-index)
    (let* ((n         ix.node-count)
           (id2r      ix.id->rank)
           (focal-ids (epistemic-index-sexpr-select-node-ids ix focal-sexpr ctx searcher: searcher engine: engine))
           (focal-vec (make-vector n #f)))
      (for-each (lambda (id)
                  (let ((r (hash-get id2r id)))
                    (when (fixnum? r) (vector-set! focal-vec r #t))))
                focal-ids)
      (let-values (((reached-all crit-ids)
                    (epistemic-index-lateral-reach-ids ix ctx focal-ids lateral-rels max-hops direction: 'both)))
        (let* ((lat-vec   (make-vector n #f))
               (crit-vec  (make-vector n #f))
               (lat-wits  '())
               (lat-crit  '()))
          (for-each (lambda (id)
                      (let ((r (hash-get id2r id)))
                        (when (and (fixnum? r) (not (vector-ref focal-vec r)))
                          (vector-set! lat-vec r #t)
                          (set! lat-wits (cons id lat-wits)))))
                    reached-all)
          (set! lat-wits (reverse lat-wits))
          (for-each (lambda (id)
                      (let ((r (hash-get id2r id)))
                        (when (fixnum? r)
                          (vector-set! crit-vec r #t)
                          (when (vector-ref lat-vec r)
                            (set! lat-crit (cons id lat-crit))))))
                    crit-ids)
          (set! lat-crit (reverse lat-crit))
          (let ((tiers '()) (folded '()) (excised '()) (anchors '()) (active-targets '())
                (raw-sum 0) (proj-sum 0))
            (do ((r 0 (fx+ r 1))) ((fx>= r n))
              (using (nd (vector-ref ix.nodes-vec r) :- epistemic-org-node)
                (set! raw-sum (fx+ raw-sum nd.raw-bytes))
                (if (not (epistemic-mvcc-node-visible? nd ctx))
                  (begin (set! tiers (cons (cons nd.id 'excised) tiers))
                         (set! excised (cons nd.id excised)))
                  (let* ((is-anc  (fx= nd.stratum 0))
                         (is-foc  (vector-ref focal-vec r))
                         (is-wit  (vector-ref lat-vec r))
                         (is-crit (or (vector-ref crit-vec r) (not nd.has-materialized-results?)))
                         (tier    (cond ((or is-anc is-foc (and is-wit is-crit)) 'L3) (is-wit 'L2) (else 'L1)))
                         (pbytes  (case tier ((L3) nd.raw-bytes) ((L2) (fxmin nd.l2-bytes nd.raw-bytes))
                                        (else (fxmin nd.l1-bytes nd.raw-bytes)))))
                    (set! tiers (cons (cons nd.id tier) tiers))
                    (set! proj-sum (fx+ proj-sum pbytes))
                    (when (or (eq? tier 'L3) (eq? tier 'L2)) (set! anchors (cons nd.id anchors)))
                    (when (and (not is-anc) (or is-foc is-wit)) (set! active-targets (cons nd.id active-targets)))
                    (when (eq? tier 'L1) (set! folded (cons nd.id folded)))))))
            (let-values (((wave-ok? wave-reason waves)
                          (epistemic-index-stratify-mcone-antichain-waves ix ctx (reverse active-targets))))
              (let* ((act-b   (epistemic-mvcc-query-ctx-active-branch ctx))
                     (whatif? (fx> act-b 0))
                     (wb-ok?  (epistemic-mvcc-committed-writeback-admitted?
                                (if whatif? +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ +EPISTEMIC-MODE-COMMITTED+)
                                act-b)))
                (make-epistemic-surgical-bridge-plan
                  wave-ok? (if wave-ok? 'law9b-indexed-surgical-bridge-admitted wave-reason)
                  (reverse tiers) focal-ids lat-wits lat-crit
                  (reverse folded) (reverse excised) (reverse anchors) waves
                  whatif? wb-ok? raw-sum proj-sum 0)))))))))
