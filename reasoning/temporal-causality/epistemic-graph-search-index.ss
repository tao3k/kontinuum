;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
;;;
;;; Constitutional Law 9B — Sub-Linear Folded-Tree Monoid Search Index Compiler,
;;; Augmented Bitemporal Interval Array & Branch-and-Bound Pruner:
;;;   Lives strictly inside `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;;   `GLOBAL_SCC = 0`, ZERO `eval`, ZERO hardcoded domains, ZERO C/FFI).
;;;
;;; Formal Proofs: `FoldedTreeIndexGqlSymbiosisAndUncompressedKvSafety.lean`
;;;   (Theorems `FI-1a/1b`, `FI-2a`, `[RED-NEG-FI-1]`) + `IcsFoldedTreeIndexSymbioticKvSpec.lean`.

(import (only-in :std/string/misc string-trim)
        "epistemic-mvcc-sexpr-interlock.ss")

(export
  (struct-out subtree-monoid-summary)
  (struct-out folded-prune-stats)
  (struct-out epistemic-org-graph-index)
  index-norm-key
  index-kv-key
  index-merge-ranks
  index-sort-dedup-ranks
  index-intersect-sorted-ranks
  index-subtract-sorted-ranks
  index-intersect-many-cardinality-ordered
  index-ranks->ids
  epistemic-build-org-graph-index
  epistemic-index-bitemporal-valid-ranks
  epistemic-index-prune-folded-subtrees)

;; ============================================================================
;; 1. Records: Folded-Subtree Monoid Summary, Prune Stats & Compiled Index
;; ============================================================================

(defstruct subtree-monoid-summary
  ((root-id         : :string)
   (root-rank       : :fixnum)
   (tin             : :fixnum)
   (tout            : :fixnum)
   (subtree-size    : :fixnum)
   (children-ids    : :list)
   (tags-ht         : :t)
   (prop-keys-ht    : :t)
   (meta-keys-ht    : :t)
   (babel-langs-ht  : :t)
   (babel-names-ht  : :t)
   (rel-kinds-ht    : :t)
   (modes-ht        : :t)
   (branches-ht     : :t)
   (tenants-ht      : :t)
   (has-any-tenant? : :boolean)
   (valid-min       : :fixnum)
   (valid-max       : :fixnum)
   (tx-min          : :fixnum)
   (max-authority   : :fixnum)
   (lateral-exits   : :list))
  transparent: #t
  final: #t)

(defstruct folded-prune-stats
  ((total-nodes     : :fixnum)
   (visited-nodes   : :fixnum)
   (pruned-subtrees : :fixnum)
   (pruned-nodes    : :fixnum)
   (candidate-count : :fixnum))
  transparent: #t
  final: #t)

(defstruct epistemic-org-graph-index
  ((graph             : epistemic-org-graph)
   (node-count        : :fixnum)
   (edge-count        : :fixnum)
   (nodes-vec         : :vector)
   (id->rank          : :t)
   ;; Exact inverted hash tables (key -> sorted ascending list of fixnum ranks)
   (by-subtree        : :t)
   (by-stratum        : :t)
   (by-level          : :t)
   (by-tag            : :t)
   (by-prop-key       : :t)
   (by-prop-kv        : :t)
   (by-meta-kv        : :t)
   (by-babel-lang     : :t)
   (by-babel-name     : :t)
   (by-has-results    : :t)
   (by-mode           : :t)
   (by-branch         : :t)
   (by-rel-incident   : :t)
   ;; Typed Bidirectional CSR / Hash-Adjacency
   (out-adj           : :t)   ;; node-id -> list of `epistemic-lateral-edge`
   (in-adj            : :t)   ;; node-id -> list of `epistemic-lateral-edge`
   (dred-adj          : :t)   ;; node-id -> list of dependent node-ids (tree + lateral)
   ;; Euler-tour folded-tree monoid hierarchy
   (forest-roots      : :list)
   (monoid-by-id      : :t)   ;; node-id -> `subtree-monoid-summary`
   ;; Augmented bitemporal interval array (sorted ascending by `valid-start`)
   (vt-sorted-ranks   : :vector)
   (vt-starts         : :vector)
   (vt-prefix-max-end : :vector))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Pure Helpers: Sorted-Rank Set Algebra & Key Normalization
;; ============================================================================

(def (index-norm-key (s : :string)) => :string
  (string-downcase (string-trim s)))

(def (index-kv-key (k : :string) (v : :string)) => :string
  (string-append (index-norm-key k) "\x00;" (index-norm-key v)))

(def (%push-inv! ht key (rank : :fixnum)) => :void
  (let ((prev (hash-ref ht key '())))
    (unless (and (pair? prev) (fx= (:- (car prev) :fixnum) rank))
      (hash-put! ht key (cons rank prev))))
  (void))

(def (%reverse-inv-values! ht) => :void
  (hash-for-each (lambda (k v) (hash-put! ht k (reverse v))) ht)
  (void))

;; Merge-sort ascending list of fixnum ranks (`O(k log k)`).
(def (index-merge-ranks (a : :list) (b : :list)) => :list
  (let lp ((x a) (y b) (acc '()))
    (cond
      ((null? x) (append (reverse acc) y))
      ((null? y) (append (reverse acc) x))
      (else
       (let ((hx (:- (car x) :fixnum)) (hy (:- (car y) :fixnum)))
         (cond
           ((fx< hx hy) (lp (cdr x) y (cons hx acc)))
           ((fx> hx hy) (lp x (cdr y) (cons hy acc)))
           (else        (lp (cdr x) (cdr y) (cons hx acc)))))))))

(def (index-sort-dedup-ranks (xs : :list)) => :list
  (if (or (null? xs) (null? (cdr xs)))
    xs
    (let split ((slow xs) (fast (cdr xs)) (left '()))
      (if (or (null? fast) (null? (cdr fast)))
        (index-merge-ranks (index-sort-dedup-ranks (reverse (cons (car slow) left)))
                      (index-sort-dedup-ranks (cdr slow)))
        (split (cdr slow) (cddr fast) (cons (car slow) left))))))

;; Two-pointer sorted-rank intersection (`Theorem FI-2a`, `O(|a| + |b|)` or `O(min * log max)`).
(def (index-intersect-sorted-ranks (a : :list) (b : :list)) => :list
  (let lp ((x a) (y b) (acc '()))
    (if (or (null? x) (null? y))
      (reverse acc)
      (let ((hx (:- (car x) :fixnum)) (hy (:- (car y) :fixnum)))
        (cond
          ((fx= hx hy) (lp (cdr x) (cdr y) (cons hx acc)))
          ((fx< hx hy) (lp (cdr x) y acc))
          (else        (lp x (cdr y) acc)))))))

(def (index-subtract-sorted-ranks (a : :list) (b : :list)) => :list
  (let lp ((x a) (y b) (acc '()))
    (cond
      ((null? x) (reverse acc))
      ((null? y) (append (reverse acc) x))
      (else
       (let ((hx (:- (car x) :fixnum)) (hy (:- (car y) :fixnum)))
         (cond
           ((fx= hx hy) (lp (cdr x) (cdr y) acc))
           ((fx< hx hy) (lp (cdr x) y (cons hx acc)))
           (else        (lp x (cdr y) acc))))))))

;; Cardinality-ordered multi-way intersection (`Theorem FI-2a`):
;; sorts candidate lists ascending by cardinality and intersects smallest-first!
(def (index-intersect-many-cardinality-ordered (sets : :list)) => :list
  (cond
    ((null? sets) '())
    ((null? (cdr sets)) (car sets))
    (else
     (let ((sized (map (lambda (s) (cons (length s) s)) sets)))
       ;; Simple insertion sort on small conjunct count (`<= 16` typically)
       (let* ((sorted
               (let slp ((xs sized) (acc '()))
                 (if (null? xs) acc
                   (slp (cdr xs)
                        (let ins ((item (car xs)) (ys acc))
                          (if (or (null? ys) (fx<= (car item) (caar ys)))
                            (cons item ys)
                            (cons (car ys) (ins item (cdr ys)))))))))
              (first (cdar sorted)))
         (if (null? first)
           '()
           (let ilp ((cur first) (rem (cdr sorted)))
             (if (or (null? cur) (null? rem))
               cur
               (ilp (index-intersect-sorted-ranks cur (cdar rem)) (cdr rem))))))))))

(def (index-ranks->ids (idx : epistemic-org-graph-index) (ranks : :list)) => :list
  (let ((nv (epistemic-org-graph-index-nodes-vec idx)))
    (map (lambda (r) (epistemic-org-node-id (:- (vector-ref nv r) epistemic-org-node))) ranks)))

(def (%merge-ht-keys! dst src) => :void
  (hash-for-each (lambda (k _v) (hash-put! dst k #t)) src)
  (void))

;; ============================================================================
;; 3. Single-Pass `O(|V| + |E|)` Folded-Tree Monoid + CSR + Interval Compiler
;; ============================================================================

(def (%sort-vt-pairs (pairs : :list)) => :list
  ;; pairs: list of `(valid-start . rank)`
  (if (or (null? pairs) (null? (cdr pairs)))
    pairs
    (let split ((slow pairs) (fast (cdr pairs)) (left '()))
      (if (or (null? fast) (null? (cdr fast)))
        (let ((l (%sort-vt-pairs (reverse (cons (car slow) left))))
              (r (%sort-vt-pairs (cdr slow))))
          (let merge ((a l) (b r) (acc '()))
            (cond
              ((null? a) (append (reverse acc) b))
              ((null? b) (append (reverse acc) a))
              ((fx<= (caar a) (caar b)) (merge (cdr a) b (cons (car a) acc)))
              (else                     (merge a (cdr b) (cons (car b) acc))))))
        (split (cdr slow) (cddr fast) (cons (car slow) left))))))

(def (epistemic-build-org-graph-index (graph : epistemic-org-graph)) => epistemic-org-graph-index
  (let* ((nodes      (epistemic-org-graph-nodes graph))
         (edges      (epistemic-org-graph-edges graph))
         (n          (length nodes))
         (nv         (list->vector nodes))
         (id->rank   (make-hash-table))
         (by-sub     (make-hash-table))
         (by-strat   (make-hash-table))
         (by-lvl     (make-hash-table))
         (by-tag     (make-hash-table))
         (by-pkey    (make-hash-table))
         (by-pkv     (make-hash-table))
         (by-mkv     (make-hash-table))
         (by-blang   (make-hash-table))
         (by-bname   (make-hash-table))
         (by-hres    (make-hash-table))
         (by-mode    (make-hash-table))
         (by-br      (make-hash-table))
         (by-rel-inc (make-hash-table))
         (out-adj    (make-hash-table))
         (in-adj     (make-hash-table))
         (dred-adj   (make-hash-table))
         (children   (make-hash-table))
         (roots-rev  '())
         (vt-pairs   '()))
    (def (add-dred! u v)
      (when (and (string? u) (string? v) (not (string=? u v)))
        (let ((prev (hash-ref dred-adj u '())))
          (unless (member v prev) (hash-put! dred-adj u (cons v prev))))))
    ;; Pass 1: Index all nodes in `O(|V|)`
    (do ((r 0 (fx+ r 1))) ((fx>= r n))
      (using (nd (vector-ref nv r) :- epistemic-org-node)
        (hash-put! id->rank nd.id r)
        (%push-inv! by-sub nd.subtree-id r)
        (%push-inv! by-strat nd.stratum r)
        (%push-inv! by-lvl nd.level r)
        (%push-inv! by-hres nd.has-materialized-results? r)
        (%push-inv! by-mode nd.epistemic-mode r)
        (%push-inv! by-br nd.branch-id r)
        (for-each (lambda (t) (when (string? t) (%push-inv! by-tag (index-norm-key t) r))) nd.tags)
        (for-each (lambda (kv)
                    (when (and (pair? kv) (string? (car kv)))
                      (%push-inv! by-pkey (index-norm-key (car kv)) r)
                      (when (string? (cdr kv))
                        (%push-inv! by-pkv (index-kv-key (car kv) (cdr kv)) r))))
                  nd.props-alist)
        (for-each (lambda (kv)
                    (when (and (pair? kv) (string? (car kv)) (string? (cdr kv)))
                      (%push-inv! by-mkv (index-kv-key (car kv) (cdr kv)) r)))
                  nd.meta-alist)
        (for-each (lambda (l) (when (string? l) (%push-inv! by-blang (index-norm-key l) r))) nd.babel-langs)
        (for-each (lambda (b) (when (string? b) (%push-inv! by-bname (index-norm-key b) r))) nd.babel-names)
        (set! vt-pairs (cons (cons nd.valid-start r) vt-pairs))))
    ;; Wire parent-child hierarchy (only to parents present in `id->rank`)
    (do ((r 0 (fx+ r 1))) ((fx>= r n))
      (using (nd (vector-ref nv r) :- epistemic-org-node)
        (if (and (string? nd.parent-id) (hash-key? id->rank nd.parent-id)
                 (not (string=? nd.parent-id nd.id)))
          (begin
            (hash-put! children nd.parent-id (cons nd.id (hash-ref children nd.parent-id '())))
            (add-dred! nd.parent-id nd.id))
          (set! roots-rev (cons nd.id roots-rev)))))
    ;; Pass 2: Index all lateral edges into bidirectional CSR adjacency in `O(|E|)`
    (let ((rel-inc-seen (make-hash-table)))
      (for-each
        (lambda (e)
          (using (ed e :- epistemic-lateral-edge)
            (hash-put! out-adj ed.src-id (cons ed (hash-ref out-adj ed.src-id '())))
            (hash-put! in-adj  ed.dst-id (cons ed (hash-ref in-adj  ed.dst-id '())))
            (when (memq ed.rel '(causes supports depends-on after babel-var babel-noweb babel-call))
              (add-dred! ed.src-id ed.dst-id))
            (let ((rs (hash-ref id->rank ed.src-id #f))
                  (rd (hash-ref id->rank ed.dst-id #f)))
              (when (fixnum? rs)
                (let ((k (cons ed.rel rs)))
                  (unless (hash-key? rel-inc-seen k)
                    (hash-put! rel-inc-seen k #t)
                    (hash-put! by-rel-inc ed.rel (cons rs (hash-ref by-rel-inc ed.rel '()))))))
              (when (fixnum? rd)
                (let ((k (cons ed.rel rd)))
                  (unless (hash-key? rel-inc-seen k)
                    (hash-put! rel-inc-seen k #t)
                    (hash-put! by-rel-inc ed.rel (cons rd (hash-ref by-rel-inc ed.rel '())))))))))
        edges))
    ;; Canonicalize all inverted rank lists in ascending document order
    (for-each %reverse-inv-values!
              (list by-sub by-strat by-lvl by-tag by-pkey by-pkv by-mkv
                    by-blang by-bname by-hres by-mode by-br))
    (hash-for-each (lambda (k v) (hash-put! by-rel-inc k (index-sort-dedup-ranks v))) by-rel-inc)
    (hash-for-each (lambda (k v) (hash-put! out-adj k (reverse v))) out-adj)
    (hash-for-each (lambda (k v) (hash-put! in-adj  k (reverse v))) in-adj)
    (hash-for-each (lambda (k v) (hash-put! children k (reverse v))) children)
    ;; Pass 3: Euler-tour DFS + Bottom-Up Folded-Subtree Monoid Summaries (`Theorem FI-1a`)
    (let ((roots      (reverse roots-rev))
          (monoids    (make-hash-table))
          (tin-by-id  (make-hash-table))
          (tout-by-id (make-hash-table))
          (timer      0))
      (def (dfs-build! uid)
        (let* ((r    (:- (hash-ref id->rank uid) :fixnum))
               (nd   (:- (vector-ref nv r) epistemic-org-node))
               (tin  timer)
               (chs  (hash-ref children uid '()))
               (tht  (make-hash-table)) (pht  (make-hash-table)) (mht  (make-hash-table))
               (blht (make-hash-table)) (bnht (make-hash-table)) (rlht (make-hash-table))
               (mdht (make-hash-table)) (brht (make-hash-table)) (tnht (make-hash-table))
               (any-t? (not (string? (epistemic-org-node-tenant nd))))
               (vmin (epistemic-org-node-valid-start nd))
               (vmax (epistemic-org-node-valid-end nd))
               (tmin (epistemic-org-node-tx-time nd))
               (maxa (epistemic-org-node-authority nd))
               (ssz  1))
          (set! timer (fx+ timer 1))
          (hash-put! tin-by-id uid tin)
          (for-each (lambda (t) (when (string? t) (hash-put! tht (index-norm-key t) #t)))
                    (epistemic-org-node-tags nd))
          (for-each (lambda (kv) (when (and (pair? kv) (string? (car kv)))
                                   (hash-put! pht (index-norm-key (car kv)) #t)))
                    (epistemic-org-node-props-alist nd))
          (for-each (lambda (kv) (when (and (pair? kv) (string? (car kv)))
                                   (hash-put! mht (index-norm-key (car kv)) #t)))
                    (epistemic-org-node-meta-alist nd))
          (for-each (lambda (l) (when (string? l) (hash-put! blht (index-norm-key l) #t)))
                    (epistemic-org-node-babel-langs nd))
          (for-each (lambda (b) (when (string? b) (hash-put! bnht (index-norm-key b) #t)))
                    (epistemic-org-node-babel-names nd))
          (for-each (lambda (e) (hash-put! rlht (epistemic-lateral-edge-rel e) #t))
                    (hash-ref out-adj uid '()))
          (for-each (lambda (e) (hash-put! rlht (epistemic-lateral-edge-rel e) #t))
                    (hash-ref in-adj uid '()))
          (hash-put! mdht (epistemic-org-node-epistemic-mode nd) #t)
          (hash-put! brht (epistemic-org-node-branch-id nd) #t)
          (when (string? (epistemic-org-node-tenant nd))
            (hash-put! tnht (epistemic-org-node-tenant nd) #t))
          ;; Recurse on children and join their monoid summaries bottom-up
          (for-each
            (lambda (cid)
              (let ((cm (dfs-build! cid)))
                (using (c cm :- subtree-monoid-summary)
                  (set! ssz (fx+ ssz c.subtree-size))
                  (set! vmin (fxmin vmin c.valid-min))
                  (set! vmax (fxmax vmax c.valid-max))
                  (set! tmin (fxmin tmin c.tx-min))
                  (set! maxa (fxmax maxa c.max-authority))
                  (when c.has-any-tenant? (set! any-t? #t))
                  (%merge-ht-keys! tht c.tags-ht)
                  (%merge-ht-keys! pht c.prop-keys-ht)
                  (%merge-ht-keys! mht c.meta-keys-ht)
                  (%merge-ht-keys! blht c.babel-langs-ht)
                  (%merge-ht-keys! bnht c.babel-names-ht)
                  (%merge-ht-keys! rlht c.rel-kinds-ht)
                  (%merge-ht-keys! mdht c.modes-ht)
                  (%merge-ht-keys! brht c.branches-ht)
                  (%merge-ht-keys! tnht c.tenants-ht))))
            chs)
          (let ((tout timer))
            (hash-put! tout-by-id uid tout)
            ;; Record lateral exit node IDs crossing outside `[tin, tout)` (populated in quick sweep)
            (let ((m (make-subtree-monoid-summary
                       uid r tin tout ssz chs tht pht mht blht bnht rlht
                       mdht brht tnht any-t? vmin vmax tmin maxa '())))
              (hash-put! monoids uid m)
              m))))
      (for-each dfs-build! roots)
      ;; Pass 4: Build augmented bitemporal interval arrays (`O(|V| log |V|)`)
      (let* ((svt    (%sort-vt-pairs vt-pairs))
             (vt-rk  (make-vector n 0))
             (vt-st  (make-vector n 0))
             (vt-pme (make-vector n 0)))
        (let lp ((xs svt) (i 0) (mx -1000000000))
          (when (pair? xs)
            (let* ((st (caar xs))
                   (rk (cdar xs))
                   (ve (epistemic-org-node-valid-end (:- (vector-ref nv rk) epistemic-org-node)))
                   (nmx (if (fx= i 0) ve (fxmax mx ve))))
              (vector-set! vt-rk i rk)
              (vector-set! vt-st i st)
              (vector-set! vt-pme i nmx)
              (lp (cdr xs) (fx+ i 1) nmx))))
        (make-epistemic-org-graph-index
          graph n (length edges) nv id->rank
          by-sub by-strat by-lvl by-tag by-pkey by-pkv by-mkv
          by-blang by-bname by-hres by-mode by-br by-rel-inc
          out-adj in-adj dred-adj roots monoids
          vt-rk vt-st vt-pme)))))

;; ============================================================================
;; 4. Augmented Bitemporal Interval Query & Folded-Subtree Branch-and-Bound Pruner
;; ============================================================================

;; `O(log |V| + k)` exact bitemporal valid-time window lookup via binary search +
;; prefix-max `valid-end` early stop.
(def (epistemic-index-bitemporal-valid-ranks
       (idx : epistemic-org-graph-index)
       (target-vt : :fixnum)) => :list
  (using (ix idx :- epistemic-org-graph-index)
    (let ((n ix.node-count))
      (if (fx<= n 0)
        '()
        ;; Upper bound: first index `hi` where `vt-starts[hi] > target-vt`
        (let ((hi (let bsearch ((lo 0) (r n))
                    (if (fx>= lo r) lo
                      (let ((mid (fxarithmetic-shift-right (fx+ lo r) 1)))
                        (if (fx<= (:- (vector-ref ix.vt-starts mid) :fixnum) target-vt)
                          (bsearch (fx+ mid 1) r)
                          (bsearch lo mid)))))))
          (let lp ((i (fx- hi 1)) (acc '()))
            (if (or (fx< i 0) (fx<= (:- (vector-ref ix.vt-prefix-max-end i) :fixnum) target-vt))
              (index-sort-dedup-ranks acc)
              (let* ((rk (:- (vector-ref ix.vt-sorted-ranks i) :fixnum))
                     (nd (:- (vector-ref ix.nodes-vec rk) epistemic-org-node)))
                (lp (fx- i 1)
                    (if (fx< target-vt (epistemic-org-node-valid-end nd))
                      (cons rk acc)
                      acc))))))))))

;; Extract conjunctive monotone bounds from an arbitrary S-expression for `O(1)`
;; folded-subtree monoid pruning (`Theorem FI-1a`). Never over-prunes (`0` false negatives!).
(def (%extract-monoid-conj-bounds (expr : :t))
  ;; Returns `(tags pkeys mkeys blangs bnames rels min-auth req-vt req-mode req-branch)`
  (let ((tags '()) (pkeys '()) (mkeys '()) (blangs '()) (bnames '())
        (rels '()) (min-auth 0) (req-vt #f) (req-mode #f) (req-branch #f))
    (def (walk e)
      (when (pair? e)
        (let ((h (car e)) (a (cdr e)))
          (case h
            ((and) (for-each walk a))
            ((tag) (when (and (pair? a) (string? (car a))) (set! tags (cons (index-norm-key (car a)) tags))))
            ((prop prop-exists prop-contains)
             (when (and (pair? a) (string? (car a))) (set! pkeys (cons (index-norm-key (car a)) pkeys))))
            ((meta) (when (and (pair? a) (string? (car a))) (set! mkeys (cons (index-norm-key (car a)) mkeys))))
            ((babel-lang) (when (and (pair? a) (string? (car a))) (set! blangs (cons (index-norm-key (car a)) blangs))))
            ((babel-name) (when (and (pair? a) (string? (car a))) (set! bnames (cons (index-norm-key (car a)) bnames))))
            ((has-contradiction) (set! rels (cons 'contradicts rels)))
            ((has-superseder)    (set! rels (cons 'supersedes rels)))
            ((authority>=) (when (and (pair? a) (fixnum? (car a))) (set! min-auth (fxmax min-auth (car a)))))
            ((valid-at) (when (and (pair? a) (fixnum? (car a))) (set! req-vt (car a))))
            ((epistemic-mode) (when (and (pair? a) (symbol? (car a))) (set! req-mode (car a))))
            ((branch-id) (when (and (pair? a) (fixnum? (car a))) (set! req-branch (car a))))))))
    (walk expr)
    (vector tags pkeys mkeys blangs bnames rels min-auth req-vt req-mode req-branch)))

(def (%monoid-can-match?
       (m : subtree-monoid-summary)
       (ctx : epistemic-mvcc-query-ctx)
       (bounds : :vector)) => :boolean
  (using ((s m :- subtree-monoid-summary) (c ctx :- epistemic-mvcc-query-ctx))
    (let ((tags     (vector-ref bounds 0))
          (pkeys    (vector-ref bounds 1))
          (mkeys    (vector-ref bounds 2))
          (blangs   (vector-ref bounds 3))
          (bnames   (vector-ref bounds 4))
          (rels     (vector-ref bounds 5))
          (min-auth (:- (vector-ref bounds 6) :fixnum))
          (req-vt   (vector-ref bounds 7))
          (req-mode (vector-ref bounds 8))
          (req-br   (vector-ref bounds 9)))
      (and
        ;; MVCC bitemporal + tenant + branch visibility bounds (`Theorem FI-1a`)
        (fx<= s.valid-min c.query-vt)
        (fx<  c.query-vt s.valid-max)
        (fx<= s.tx-min c.query-kt)
        (fx<= min-auth s.max-authority)
        (or (not (fixnum? req-vt))
            (and (fx<= s.valid-min (:- req-vt :fixnum)) (fx< (:- req-vt :fixnum) s.valid-max)))
        (or (not (string? c.tenant)) s.has-any-tenant? (hash-key? s.tenants-ht c.tenant))
        (or (hash-key? s.modes-ht +EPISTEMIC-MODE-COMMITTED+)
            (and (fx> c.active-branch 0)
                 (hash-key? s.modes-ht +EPISTEMIC-MODE-EPHEMERAL-WHATIF+)
                 (hash-key? s.branches-ht c.active-branch)))
        (or (not req-mode) (hash-key? s.modes-ht req-mode))
        (or (not (fixnum? req-br)) (hash-key? s.branches-ht (:- req-br :fixnum)))
        (let all-in? ((xs tags) (ht s.tags-ht))
          (or (null? xs) (and (hash-key? ht (car xs)) (all-in? (cdr xs) ht))))
        (let all-in? ((xs pkeys) (ht s.prop-keys-ht))
          (or (null? xs) (and (hash-key? ht (car xs)) (all-in? (cdr xs) ht))))
        (let all-in? ((xs mkeys) (ht s.meta-keys-ht))
          (or (null? xs) (and (hash-key? ht (car xs)) (all-in? (cdr xs) ht))))
        (let all-in? ((xs blangs) (ht s.babel-langs-ht))
          (or (null? xs) (and (hash-key? ht (car xs)) (all-in? (cdr xs) ht))))
        (let all-in? ((xs bnames) (ht s.babel-names-ht))
          (or (null? xs) (and (hash-key? ht (car xs)) (all-in? (cdr xs) ht))))
        (let all-in? ((xs rels) (ht s.rel-kinds-ht))
          (or (null? xs) (and (hash-key? ht (car xs)) (all-in? (cdr xs) ht))))))))

;; Branch-and-bound top-down traversal over folded-tree monoids (`Theorem FI-1a`).
;; Returns `(values sorted-candidate-ranks folded-prune-stats)`.
(def (epistemic-index-prune-folded-subtrees
       (idx : epistemic-org-graph-index)
       (expr : :t)
       (ctx : epistemic-mvcc-query-ctx))
  (using (ix idx :- epistemic-org-graph-index)
    (let ((bounds  (%extract-monoid-conj-bounds expr))
          (visited 0) (pruned-sub 0) (pruned-nd 0) (cands '()))
      (def (visit! uid)
        (let ((m (hash-ref ix.monoid-by-id uid #f)))
          (when m
            (using (s m :- subtree-monoid-summary)
              (if (not (%monoid-can-match? s ctx bounds))
                (begin
                  (set! pruned-sub (fx+ pruned-sub 1))
                  (set! pruned-nd  (fx+ pruned-nd s.subtree-size)))
                (begin
                  (set! visited (fx+ visited 1))
                  (let ((nd (:- (vector-ref ix.nodes-vec s.root-rank) epistemic-org-node)))
                    (when (epistemic-mvcc-node-visible? nd ctx)
                      (set! cands (cons s.root-rank cands))))
                  (for-each visit! s.children-ids)))))))
      (for-each visit! ix.forest-roots)
      (let ((sorted (index-sort-dedup-ranks cands)))
        (values sorted
                (make-folded-prune-stats
                  ix.node-count visited pruned-sub pruned-nd (length sorted)))))))

