;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
;;;
;;; Constitutional Law 9 — Pure Domain Kernel for the Folded-Tree Lateral-Association
;;; Interlock (`Org-Elements Adaptive S-Expr × ISO GQL × Tri-Modal Epistemic MVCC × M-Cone`):
;;;   Lives strictly inside `Reasoning.temporal-causality` (ZERO `runtime/*` imports,
;;;   `GLOBAL_SCC = 0`, ZERO `eval`, ZERO hardcoded domain dictionaries, ZERO C/FFI)
;;;   so EVERY `reasoning/*` module AND `runtime/*` share ONE Single Source of Truth!
;;;
;;; Formal Proofs (verified BEFORE implementation):
;;;   - Lean 4: `OrgSexprLateralMvccMconeInterlockSafety.lean` (Theorems `LM-1a..4`, `[RED-NEG-LM-1..4]`)
;;;   - Two-Layer `LeanPoo.Quint`: `IcsOrgSexprLateralMvccMconeSpec.lean` (6/6 PASS).

(import (only-in :clan/poo/object .def)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :std/list/list filter)
        (only-in :std/string/misc string-trim))

(export
  +EPISTEMIC-MODE-COMMITTED+
  +EPISTEMIC-MODE-EPHEMERAL-WHATIF+
  +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+
  (struct-out epistemic-org-node)
  (struct-out epistemic-lateral-edge)
  (struct-out epistemic-org-graph)
  (struct-out epistemic-mvcc-query-ctx)
  (struct-out epistemic-surgical-bridge-plan)
  OrgElementsSexprSearcher.
  EpistemicMvccOrgInterlock.
  epistemic-sexpr-eval-default-predicate
  sexpr-eval-predicate      sexpr-eval-predicate$clos-generic
  sexpr-adapt-from-feedback sexpr-adapt-from-feedback$clos-generic
  epistemic-rel-requires-verbatim-l3?
  epistemic-mvcc-node-visible?
  epistemic-mvcc-edge-visible?
  epistemic-mvcc-committed-writeback-admitted?
  epistemic-mvcc-authority-admits-override?
  epistemic-mvcc-unified-dred-cone
  epistemic-sexpr-select-node-ids
  epistemic-lateral-reach-ids
  epistemic-plan-surgical-lateral-bridge
  epistemic-stratify-mcone-antichain-waves)

;; ============================================================================
;; 1. Tri-Modal Epistemic MVCC Constants & Typed Org Graph IR
;; ============================================================================

(def +EPISTEMIC-MODE-COMMITTED+           'committed)
(def +EPISTEMIC-MODE-EPHEMERAL-WHATIF+    'ephemeral-whatif)
(def +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+ 'retracted-superseded)

(defstruct epistemic-org-node
  ((id                        : :string)
   (parent-id                 : :t)       ;; `#f` or parent `:ID:`
   (subtree-id                : :string)  ;; root level-1 subtree `:ID:`
   (level                     : :fixnum)
   (stratum                   : :fixnum)  ;; 0 = Anchor, 1 = Slab, 2 = Ephemeral
   (title                     : :string)
   (tags                      : :list)
   (props-alist               : :list)
   (meta-alist                : :list)
   (babel-langs               : :list)
   (babel-names               : :list)
   (has-materialized-results? : :boolean)
   (epistemic-mode            : :symbol)  ;; 'committed | 'ephemeral-whatif | 'retracted-superseded
   (branch-id                 : :fixnum)  ;; 0 for committed; > 0 for what-if branch
   (valid-start               : :fixnum)
   (valid-end                 : :fixnum)  ;; half-open `[valid-start, valid-end)`
   (tx-time                   : :fixnum)
   (authority                 : :fixnum)  ;; 0=nl, 1=distilled, 2=signed-policy, 3=telemetry
   (tenant                    : :t)
   (raw-bytes                 : :fixnum)
   (l2-bytes                  : :fixnum)
   (l1-bytes                  : :fixnum)
   (fact-bindings             : :list))   ;; list of `(subj-sym pred-sym val-any)`
  transparent: #t
  final: #t)

(defstruct epistemic-lateral-edge
  ((src-id      : :string)
   (dst-id      : :string)
   (rel         : :symbol)  ;; 'contradicts|'supersedes|'causes|'supports|'depends-on|'after|'babel-var|'babel-noweb|'babel-call
   (mode        : :symbol)
   (branch-id   : :fixnum)
   (valid-start : :fixnum)
   (valid-end   : :fixnum)
   (tx-time     : :fixnum))
  transparent: #t
  final: #t)

(defstruct epistemic-org-graph
  ((nodes       : :list)
   (edges       : :list)
   (nodes-by-id : :t))
  transparent: #t
  final: #t)

(defstruct epistemic-mvcc-query-ctx
  ((query-vt      : :fixnum)
   (query-kt      : :fixnum)
   (active-branch : :fixnum)  ;; 0 = committed; > 0 = ephemeral what-if branch
   (tenant        : :t)
   (max-hops      : :fixnum))
  transparent: #t
  final: #t)

(defstruct epistemic-surgical-bridge-plan
  ((admitted?              : :boolean)
   (reason                 : :symbol)
   (tier-by-id             : :list)
   (focal-ids              : :list)
   (lateral-witness-ids    : :list)
   (critical-lateral-ids   : :list)
   (folded-sibling-ids     : :list)
   (excised-mvcc-ids       : :list)
   (super32-anchor-ids     : :list)
   (mcone-antichain-waves  : :list)
   (whatif-zero-copy-base? : :boolean)
   (committed-writeback-ok? : :boolean)
   (raw-bytes              : :fixnum)
   (projected-bytes        : :fixnum)
   (extra-llm-calls        : :fixnum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. Tri-Modal Epistemic MVCC Predicates & Unified Tree+Lateral DRed
;; ============================================================================

(def (%dedup-strs (xs : :list)) => :list
  (let ((seen (make-hash-table)) (acc '()))
    (for-each
      (lambda (s)
        (when (and (string? s) (fx> (string-length s) 0) (not (hash-key? seen s)))
          (hash-put! seen s #t)
          (set! acc (cons s acc))))
      xs)
    (reverse acc)))

(def (%tenant-matches? (node-tenant : :t) (ctx-tenant : :t)) => :boolean
  (cond
    ((or (not node-tenant) (not ctx-tenant)) #t)
    ((and (string? node-tenant) (string? ctx-tenant)) (string=? node-tenant ctx-tenant))
    (else #f)))

(def (epistemic-rel-requires-verbatim-l3? (rel : :symbol)) => :boolean
  (and (memq rel '(contradicts supersedes resolves rectifies invalidates babel-noweb)) #t))

(def (epistemic-mvcc-node-visible?
       (node : epistemic-org-node)
       (ctx : epistemic-mvcc-query-ctx)) => :boolean
  (using ((n node :- epistemic-org-node) (c ctx :- epistemic-mvcc-query-ctx))
    (and (%tenant-matches? n.tenant c.tenant)
         (not (eq? n.epistemic-mode +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+))
         (fx<= n.valid-start c.query-vt)
         (fx< c.query-vt n.valid-end)
         (fx<= n.tx-time c.query-kt)
         (or (eq? n.epistemic-mode +EPISTEMIC-MODE-COMMITTED+)
             (and (eq? n.epistemic-mode +EPISTEMIC-MODE-EPHEMERAL-WHATIF+)
                  (fx> c.active-branch 0)
                  (fx= n.branch-id c.active-branch))))))

(def (epistemic-mvcc-edge-visible?
       (edge : epistemic-lateral-edge)
       (ctx : epistemic-mvcc-query-ctx)) => :boolean
  (using ((e edge :- epistemic-lateral-edge) (c ctx :- epistemic-mvcc-query-ctx))
    (and (not (eq? e.mode +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+))
         (fx<= e.valid-start c.query-vt)
         (fx< c.query-vt e.valid-end)
         (fx<= e.tx-time c.query-kt)
         (or (eq? e.mode +EPISTEMIC-MODE-COMMITTED+)
             (and (eq? e.mode +EPISTEMIC-MODE-EPHEMERAL-WHATIF+)
                  (fx> c.active-branch 0)
                  (fx= e.branch-id c.active-branch))))))

(def (epistemic-mvcc-committed-writeback-admitted?
       (mode : :symbol)
       (active-branch : :fixnum)) => :boolean
  (and (eq? mode +EPISTEMIC-MODE-COMMITTED+) (fx= active-branch 0)))

(def (epistemic-mvcc-authority-admits-override?
       (existing-auth : :fixnum)
       (incoming-auth : :fixnum)) => :boolean
  (fx<= existing-auth incoming-auth))

;; Unified Tree + Lateral `O(blast_radius)` `DRed` Cone (`Theorem LM-2c`).
(def (epistemic-mvcc-unified-dred-cone
       (graph : epistemic-org-graph)
       (seed-ids : :list)) => :list
  (let ((adj (make-hash-table)))
    (def (add-edge! u v)
      (when (and (string? u) (string? v) (not (string=? u v)))
        (let ((prev (hash-ref adj u '())))
          (unless (member v prev) (hash-put! adj u (cons v prev))))))
    (for-each
      (lambda (n)
        (let ((pid (epistemic-org-node-parent-id n))
              (nid (epistemic-org-node-id n)))
          (when (string? pid) (add-edge! pid nid))))
      (epistemic-org-graph-nodes graph))
    (for-each
      (lambda (e)
        (using (ed e :- epistemic-lateral-edge)
          (when (memq ed.rel '(causes supports mitigates depends-on after babel-var babel-noweb babel-call))
            (add-edge! ed.src-id ed.dst-id))))
      (epistemic-org-graph-edges graph))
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
              (hash-ref adj u '()))
            (lp (append rest (reverse nexts)))))))))

;; ============================================================================
;; 3. Open POO + CLOS-MOP Adaptive `Org-Elements` S-Expression Searcher
;; ============================================================================

(.def OrgElementsSexprSearcher.
  feature-name:        'law9-adaptive-org-elements-sexpr-searcher
  implementation-name: 'poo-mop-zero-eval-org-elements-sexpr-searcher
  zero-eval?:          #t
  zero-hardcoding?:    #t)

(.def EpistemicMvccOrgInterlock.
  feature-name:        'law9-iso-gql-trimodal-mvcc-mcone-interlock
  implementation-name: 'poo-mop-three-layer-interlock-kernel
  searcher:            OrgElementsSexprSearcher.
  zero-llm-calls?:     #t)

(.defgeneric sexpr-eval-predicate (searcher expr node graph ctx))
(.defgeneric sexpr-adapt-from-feedback (searcher prev-expr feedback-alist graph ctx))

(def (%alist-ci-get (al : :list) (key : :string))
  (let lp ((xs al))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key)) (cdar xs))
      (else (lp (cdr xs))))))

(def (%str-ci-contains? (hay : :string) (needle : :string)) => :boolean
  (if (not (and (string? hay) (string? needle)))
    #f
    (let* ((h (string-downcase hay)) (n (string-downcase needle))
           (hl (string-length h)) (nl (string-length n)))
      (cond
        ((fx= nl 0) #t)
        ((fx> nl hl) #f)
        (else
         (let lp ((i 0))
           (cond
             ((fx> (fx+ i nl) hl) #f)
             ((let eq? ((j 0))
                (cond ((fx>= j nl) #t)
                      ((char=? (string-ref h (fx+ i j)) (string-ref n j)) (eq? (fx+ j 1)))
                      (else #f)))
              #t)
             (else (lp (fx+ i 1))))))))))

(def (%member-ci? (xs : :list) (val : :string)) => :boolean
  (let lp ((r xs))
    (and (pair? r) (or (and (string? (car r)) (string-ci=? (car r) val)) (lp (cdr r))))))

(def (%node-has-visible-rel?
       (nid : :string) (rels : :list)
       (graph : epistemic-org-graph) (ctx : epistemic-mvcc-query-ctx)) => :boolean
  (let ((nht (epistemic-org-graph-nodes-by-id graph)))
    (let lp ((es (epistemic-org-graph-edges graph)))
      (if (null? es)
        #f
        (using (ed (car es) :- epistemic-lateral-edge)
          (if (and (memq ed.rel rels)
                   (epistemic-mvcc-edge-visible? ed ctx)
                   (or (string=? ed.src-id nid) (string=? ed.dst-id nid)))
            (let ((other (hash-ref nht (if (string=? ed.src-id nid) ed.dst-id ed.src-id) #f)))
              (if (and other (epistemic-mvcc-node-visible? other ctx)) #t (lp (cdr es))))
            (lp (cdr es))))))))

(def (epistemic-lateral-reach-ids
       (graph : epistemic-org-graph)
       (ctx : epistemic-mvcc-query-ctx)
       (seed-ids : :list)
       (rels : :list)
       (max-hops : :fixnum)
       direction: (direction : :symbol := 'both))
  (let* ((nht      (epistemic-org-graph-nodes-by-id graph))
         (cap-hops (fxmax 0 (fxmin max-hops (epistemic-mvcc-query-ctx-max-hops ctx))))
         (visited  (make-hash-table))
         (crit-ht  (make-hash-table))
         (frontier '()))
    (for-each
      (lambda (sid)
        (let ((nd (hash-ref nht sid #f)))
          (when (and nd (epistemic-mvcc-node-visible? nd ctx) (not (hash-key? visited sid)))
            (hash-put! visited sid 0)
            (set! frontier (cons sid frontier)))))
      seed-ids)
    (let hop-lp ((hop 0) (cur (reverse frontier)))
      (when (and (fx< hop cap-hops) (pair? cur))
        (let ((next-front '()))
          (for-each
            (lambda (u)
              (for-each
                (lambda (e)
                  (using (ed e :- epistemic-lateral-edge)
                    (when (and (or (null? rels) (memq ed.rel rels))
                               (epistemic-mvcc-edge-visible? ed ctx))
                      (let ((cand
                             (cond
                               ((and (or (eq? direction 'both) (eq? direction 'outgoing))
                                     (string=? ed.src-id u)) ed.dst-id)
                               ((and (or (eq? direction 'both) (eq? direction 'incoming))
                                     (string=? ed.dst-id u)) ed.src-id)
                               (else #f))))
                        (when cand
                          (let ((target (hash-ref nht cand #f)))
                            (when (and target (epistemic-mvcc-node-visible? target ctx))
                              (when (or (epistemic-rel-requires-verbatim-l3? ed.rel)
                                        (not (epistemic-org-node-has-materialized-results? target)))
                                (hash-put! crit-ht cand #t))
                              (unless (hash-key? visited cand)
                                (hash-put! visited cand (fx+ hop 1))
                                (set! next-front (cons cand next-front))))))))))
                (epistemic-org-graph-edges graph)))
            cur)
          (hop-lp (fx+ hop 1) (reverse next-front)))))
    (let ((reached '()) (crit '()))
      (for-each
        (lambda (n)
          (let ((id (epistemic-org-node-id n)))
            (when (hash-key? visited id)
              (set! reached (cons id reached))
              (when (hash-key? crit-ht id) (set! crit (cons id crit))))))
        (epistemic-org-graph-nodes graph))
      (values (reverse reached) (reverse crit)))))

(def (epistemic-sexpr-select-node-ids
       (expr : :t)
       (graph : epistemic-org-graph)
       (ctx : epistemic-mvcc-query-ctx)
       searcher: (searcher OrgElementsSexprSearcher.)) => :list
  (let ((acc '()))
    (for-each
      (lambda (n)
        (when (and (epistemic-mvcc-node-visible? n ctx)
                   (sexpr-eval-predicate searcher expr n graph ctx))
          (set! acc (cons (epistemic-org-node-id n) acc))))
      (epistemic-org-graph-nodes graph))
    (reverse acc)))

(def (%eval-level-cmp (op : :symbol) (lv : :fixnum) (target : :fixnum)) => :boolean
  (case op
    ((=) (fx= lv target)) ((<) (fx< lv target)) ((<=) (fx<= lv target))
    ((>) (fx> lv target)) ((>=) (fx>= lv target)) (else #f)))

(def (epistemic-sexpr-eval-default-predicate srch expr (n : epistemic-org-node) graph (c : epistemic-mvcc-query-ctx) (direct? : :boolean := #t)) => :boolean
  (cond
    ((not (epistemic-mvcc-node-visible? n c)) #f)
    ((not (pair? expr)) #f)
    (else
     (let ((head (car expr)) (args (cdr expr)))
       (case head
         ((any) #t) ((none) #f)
         ((id) (and (pair? args) (string? (car args)) (string=? (epistemic-org-node-id n) (car args))))
         ((id-in) (and (pair? args) (list? (car args)) (and (member (epistemic-org-node-id n) (car args)) #t)))
         ((subtree) (and (pair? args) (string? (car args)) (string=? (epistemic-org-node-subtree-id n) (car args))))
         ((stratum) (and (pair? args) (fixnum? (car args)) (fx= (epistemic-org-node-stratum n) (car args))))
         ((level) (and (fx>= (length args) 2) (symbol? (car args)) (fixnum? (cadr args))
                       (%eval-level-cmp (car args) (epistemic-org-node-level n) (cadr args))))
         ((tag) (and (pair? args) (string? (car args)) (%member-ci? (epistemic-org-node-tags n) (car args))))
         ((title-contains) (and (pair? args) (string? (car args)) (%str-ci-contains? (epistemic-org-node-title n) (car args))))
         ((prop)
          (and (fx>= (length args) 2) (string? (car args)) (string? (cadr args))
               (let ((v (%alist-ci-get (epistemic-org-node-props-alist n) (car args))))
                 (and (string? v) (string-ci=? (string-trim v) (string-trim (cadr args)))))))
         ((prop-exists) (and (pair? args) (string? (car args)) (and (%alist-ci-get (epistemic-org-node-props-alist n) (car args)) #t)))
         ((prop-contains)
          (and (fx>= (length args) 2) (string? (car args)) (string? (cadr args))
               (let ((v (%alist-ci-get (epistemic-org-node-props-alist n) (car args))))
                 (and (string? v) (%str-ci-contains? v (cadr args))))))
         ((meta)
          (and (fx>= (length args) 2) (string? (car args)) (string? (cadr args))
               (let ((v (%alist-ci-get (epistemic-org-node-meta-alist n) (car args))))
                 (and (string? v) (string-ci=? (string-trim v) (string-trim (cadr args)))))))
         ((babel-lang) (and (pair? args) (string? (car args)) (%member-ci? (epistemic-org-node-babel-langs n) (car args))))
         ((babel-name) (and (pair? args) (string? (car args)) (%member-ci? (epistemic-org-node-babel-names n) (car args))))
         ((babel-has-results?) (and (pair? args) (boolean? (car args)) (eq? (epistemic-org-node-has-materialized-results? n) (car args))))
         ((epistemic-mode) (and (pair? args) (symbol? (car args)) (eq? (epistemic-org-node-epistemic-mode n) (car args))))
         ((authority>=) (and (pair? args) (fixnum? (car args)) (fx>= (epistemic-org-node-authority n) (car args))))
         ((branch-id) (and (pair? args) (fixnum? (car args)) (fx= (epistemic-org-node-branch-id n) (car args))))
         ((valid-at) (and (pair? args) (fixnum? (car args))
                          (and (fx<= (epistemic-org-node-valid-start n) (car args)) (fx< (car args) (epistemic-org-node-valid-end n)))))
         ((has-contradiction) (%node-has-visible-rel? (epistemic-org-node-id n) '(contradicts) graph c))
         ((has-superseder) (%node-has-visible-rel? (epistemic-org-node-id n) '(supersedes) graph c))
         ((and) (let lp ((xs args))
                  (or (null? xs)
                      (and (if direct?
                             (epistemic-sexpr-eval-default-predicate srch (car xs) n graph c #t)
                             (sexpr-eval-predicate srch (car xs) n graph c))
                           (lp (cdr xs))))))
         ((or)  (let lp ((xs args))
                  (and (pair? xs)
                       (or (if direct?
                             (epistemic-sexpr-eval-default-predicate srch (car xs) n graph c #t)
                             (sexpr-eval-predicate srch (car xs) n graph c))
                           (lp (cdr xs))))))
         ((not) (and (pair? args)
                     (not (if direct?
                            (epistemic-sexpr-eval-default-predicate srch (car args) n graph c #t)
                            (sexpr-eval-predicate srch (car args) n graph c)))))
         ((lateral-reach lateral-outgoing lateral-incoming)
          (if (fx< (length args) 3)
            #f
            (let* ((seeds (epistemic-sexpr-select-node-ids (car args) graph c searcher: srch))
                   (rels  (if (list? (cadr args)) (cadr args) '()))
                   (hops  (if (fixnum? (caddr args)) (caddr args) 1))
                   (dir   (case head ((lateral-outgoing) 'outgoing) ((lateral-incoming) 'incoming) (else 'both))))
              (let-values (((reached _crit) (epistemic-lateral-reach-ids graph c seeds rels hops direction: dir)))
                (and (member (epistemic-org-node-id n) reached) #t)))))
         (else #f))))))

(without-observation
  (lambda ()
    (.defmethod (sexpr-eval-predicate (srch (prototype OrgElementsSexprSearcher.)) expr node graph ctx)
      (epistemic-sexpr-eval-default-predicate
        srch expr (:- node epistemic-org-node) graph (:- ctx epistemic-mvcc-query-ctx)
        (eq? srch OrgElementsSexprSearcher.)))))

(without-observation
  (lambda ()
    (.defmethod (sexpr-adapt-from-feedback (srch (prototype OrgElementsSexprSearcher.))
                                           prev-expr feedback-alist graph ctx)
      (let* ((get-ids (lambda (k) (let ((p (assq k feedback-alist))) (if (and p (list? (cdr p))) (cdr p) '()))))
             (hops    (let ((p (assq 'extra-hops feedback-alist))) (if (and p (fixnum? (cdr p))) (fxmax 1 (fxmin 4 (cdr p))) 2)))
             (all-s   (%dedup-strs (append (get-ids 'contradiction-seed-ids)
                                           (get-ids 'missing-premise-ids)
                                           (get-ids 'high-surprisal-ids)))))
        (if (null? all-s)
          prev-expr
          (let ((delta (list 'lateral-reach (list 'id-in all-s)
                             '(contradicts supersedes causes supports depends-on after babel-var babel-noweb babel-call)
                             hops)))
            (if (and (pair? prev-expr) (eq? (car prev-expr) 'or))
              (append prev-expr (list delta))
              (list 'or prev-expr delta))))))))

;; ============================================================================
;; 4. M-Cone `SCC = 0` Causal Antichain Stratifier & Surgical Bridge Planner
;; ============================================================================

(def (epistemic-stratify-mcone-antichain-waves
       (graph : epistemic-org-graph)
       (ctx : epistemic-mvcc-query-ctx)
       (target-ids : :list))
  (let ((tset (make-hash-table)) (indeg (make-hash-table))
        (children (make-hash-table)) (ordered (%dedup-strs target-ids)))
    (if (null? ordered)
      (values #t 'empty-antichain '())
      (begin
        (for-each (lambda (id) (hash-put! tset id #t) (hash-put! indeg id 0) (hash-put! children id '())) ordered)
        (let ((self-loop? #f))
          (for-each
            (lambda (e)
              (using (ed e :- epistemic-lateral-edge)
                (when (and (epistemic-mvcc-edge-visible? ed ctx)
                           (memq ed.rel '(after depends-on causes supports babel-var babel-noweb babel-call))
                           (hash-key? tset ed.src-id) (hash-key? tset ed.dst-id))
                  (if (string=? ed.src-id ed.dst-id)
                    (set! self-loop? #t)
                    (let ((ch (hash-ref children ed.src-id '())))
                      (unless (member ed.dst-id ch)
                        (hash-put! children ed.src-id (cons ed.dst-id ch))
                        (hash-put! indeg ed.dst-id (fx+ (hash-ref indeg ed.dst-id 0) 1))))))))
            (epistemic-org-graph-edges graph))
          (if self-loop?
            (values #f 'mcone-causal-cycle-detected '())
            (let lp ((remaining ordered) (waves '()) (placed 0))
              (if (null? remaining)
                (if (fx= placed (length ordered))
                  (values #t 'mcone-antichain-certified (reverse waves))
                  (values #f 'mcone-causal-cycle-detected '()))
                (let ((wave (filter (lambda (id) (fx= (hash-ref indeg id 0) 0)) remaining)))
                  (if (null? wave)
                    (values #f 'mcone-causal-cycle-detected '())
                    (begin
                      (for-each (lambda (u)
                                  (for-each (lambda (v) (hash-put! indeg v (fx- (hash-ref indeg v 0) 1)))
                                            (hash-ref children u '())))
                                wave)
                      (let ((wht (make-hash-table)))
                        (for-each (lambda (u) (hash-put! wht u #t)) wave)
                        (lp (filter (lambda (id) (not (hash-key? wht id))) remaining)
                            (cons wave waves) (fx+ placed (length wave)))))))))))))))

(def (epistemic-plan-surgical-lateral-bridge
       (graph : epistemic-org-graph)
       (ctx : epistemic-mvcc-query-ctx)
       (focal-sexpr : :t)
       lateral-rels: (lateral-rels : :list := '(contradicts supersedes causes supports depends-on after babel-var babel-noweb babel-call))
       max-hops: (max-hops : :fixnum := 2)
       searcher: (searcher OrgElementsSexprSearcher.)) => epistemic-surgical-bridge-plan
  (let* ((focal-ids (epistemic-sexpr-select-node-ids focal-sexpr graph ctx searcher: searcher))
         (focal-ht  (let ((ht (make-hash-table)))
                      (for-each (lambda (id) (hash-put! ht id #t)) focal-ids) ht)))
    (let-values (((reached-all crit-ids)
                  (epistemic-lateral-reach-ids graph ctx focal-ids lateral-rels max-hops direction: 'both)))
      (let* ((lat-wits (filter (lambda (id) (not (hash-key? focal-ht id))) reached-all))
             (lat-ht   (let ((ht (make-hash-table))) (for-each (lambda (id) (hash-put! ht id #t)) lat-wits) ht))
             (crit-ht  (let ((ht (make-hash-table))) (for-each (lambda (id) (hash-put! ht id #t)) crit-ids) ht))
             (tiers '()) (folded '()) (excised '()) (anchors '()) (active-targets '())
             (raw-sum 0) (proj-sum 0))
        (for-each
          (lambda (n)
            (using (nd n :- epistemic-org-node)
              (set! raw-sum (fx+ raw-sum nd.raw-bytes))
              (if (not (epistemic-mvcc-node-visible? nd ctx))
                (begin (set! tiers (cons (cons nd.id 'excised) tiers))
                       (set! excised (cons nd.id excised)))
                (let* ((is-anc  (fx= nd.stratum 0))
                       (is-foc  (hash-key? focal-ht nd.id))
                       (is-wit  (hash-key? lat-ht nd.id))
                       (is-crit (or (hash-key? crit-ht nd.id) (not nd.has-materialized-results?)))
                       (tier    (cond ((or is-anc is-foc (and is-wit is-crit)) 'L3) (is-wit 'L2) (else 'L1)))
                       (pbytes  (case tier ((L3) nd.raw-bytes) ((L2) (fxmin nd.l2-bytes nd.raw-bytes))
                                      (else (fxmin nd.l1-bytes nd.raw-bytes)))))
                  (set! tiers (cons (cons nd.id tier) tiers))
                  (set! proj-sum (fx+ proj-sum pbytes))
                  (when (or (eq? tier 'L3) (eq? tier 'L2)) (set! anchors (cons nd.id anchors)))
                  (when (and (not is-anc) (or is-foc is-wit)) (set! active-targets (cons nd.id active-targets)))
                  (when (eq? tier 'L1) (set! folded (cons nd.id folded)))))))
          (epistemic-org-graph-nodes graph))
        (let-values (((wave-ok? wave-reason waves)
                      (epistemic-stratify-mcone-antichain-waves graph ctx (reverse active-targets))))
          (let* ((act-b   (epistemic-mvcc-query-ctx-active-branch ctx))
                 (whatif? (fx> act-b 0))
                 (wb-ok?  (epistemic-mvcc-committed-writeback-admitted?
                            (if whatif? +EPISTEMIC-MODE-EPHEMERAL-WHATIF+ +EPISTEMIC-MODE-COMMITTED+)
                            act-b)))
            (make-epistemic-surgical-bridge-plan
              wave-ok? (if wave-ok? 'law9-surgical-bridge-admitted wave-reason)
              (reverse tiers) focal-ids lat-wits
              (filter (lambda (id) (hash-key? lat-ht id)) crit-ids)
              (reverse folded) (reverse excised) (reverse anchors) waves
              whatif? wb-ok? raw-sum proj-sum 0)))))))
