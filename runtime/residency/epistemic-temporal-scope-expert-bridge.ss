;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Plane Epistemic Temporal-Scope Expert Bridge
;;; (`Org × ISO GQL × Lineage × Temporal Causality × Ascent Lattice × Dusa
;;; Finite-Choice` -> Percentage-Bounded POO/MOP Expert Residency Scheduler)
;;; (`runtime/residency/epistemic-temporal-scope-expert-bridge.ss`).
;;;
;;; Clean Architecture & Zero Hardcoding:
;;;   - Extracts `temporal-scope-descriptor` records purely from live parsed Org
;;;     AST nodes (`epistemic-org-graph-index`: native `[#A..#D]` authority,
;;;     `SCHEDULED`/`DEADLINE`/`CLOSED` valid-time coordinates, `ORG_TODO_TYPE`,
;;;     inherited `:tags:`),
;;;   - Computes multi-hop ISO GQL shortest distances declaratively via the
;;;     reused Ascent `min`-Lattice (`ascent-lattice-gql-hops`, ~0.2 ms),
;;;   - Extracts live scope-level `:DEPENDS_ON:` and `:CONFLICTS_WITH:` edges
;;;     for Dusa Finite-Choice transitive defeat & conflict arbitration,
;;;   - Auto-derives focal scope IDs from `epistemic-causal-cut-plan` with ZERO
;;;     hardcoded domain or scope strings.

(import (only-in :clan/poo/object .def)
        (only-in :std/string/misc string-split)
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/expert-lazy-loader
        :tao3k/kontinuum/runtime/decode/temporal-scope-choice-engine
        :tao3k/kontinuum/runtime/decode/temporal-scope-expert-scheduler)

(export
  EpistemicTemporalScopeExpertBridge.
  epistemic-causal-cut-plan-focal-scope-ids
  epistemic-extract-scope-causal-edges
  epistemic-extract-temporal-scope-descriptors
  epistemic-reconcile-temporal-expert-scopes!
  epistemic-temporal-scope-begin-turn!
  epistemic-temporal-scope-commit-turn!)

(declare (block) (standard-bindings) (extended-bindings))

(.def EpistemicTemporalScopeExpertBridge.
  feature-name:        'epistemic-temporal-scope-expert-bridge
  implementation-name: 'org-gql-lineage-dred-ascent-lattice-dusa-choice-bridge
  zero-hardcoding?:    #t)

(def (%prop-ci (props : :list) (key : :string))
  (let lp ((xs props))
    (cond
      ((null? xs) #f)
      ((and (pair? (car xs)) (string? (caar xs)) (string-ci=? (caar xs) key)) (cdar xs))
      (else (lp (cdr xs))))))

(def (%split-id-tokens (s : :string)) => :list
  (let lp ((ps (string-split s #\space)) (acc '()))
    (if (null? ps)
      (reverse acc)
      (let ((t (car ps)))
        (if (fx> (string-length t) 0) (lp (cdr ps) (cons t acc)) (lp (cdr ps) acc))))))

(def (%node-org-closed? (nd : epistemic-org-node)) => :boolean
  (let* ((mode  (epistemic-org-node-epistemic-mode nd))
         (ttype (%prop-ci (epistemic-org-node-props-alist nd) "ORG_TODO_TYPE")))
    (or (eq? mode +EPISTEMIC-MODE-RETRACTED-SUPERSEDED+)
        (and (string? ttype) (string-ci=? ttype "done")))))

(def (%tenant-hash-or-default tenant (fallback-hash : :integer)) => :integer
  (cond
    ((string? tenant) (expert-fnv64-string (:- tenant :string)))
    ((integer? tenant) (:- tenant :integer))
    (else fallback-hash)))

(def (%collect-all-gql-edges (idx : epistemic-org-graph-index)) => :list
  (let ((edges '()))
    (using (ix idx :- epistemic-org-graph-index)
      (hash-for-each
        (lambda (_src eds)
          (for-each
            (lambda (ed)
              (let ((s (epistemic-lateral-edge-src-id (:- ed epistemic-lateral-edge)))
                    (d (epistemic-lateral-edge-dst-id (:- ed epistemic-lateral-edge))))
                (when (and (string? s) (string? d))
                  (set! edges (cons (cons s d) edges)))))
            eds))
        ix.out-adj))
    edges))

;; Extract scope-level `(depends-on-edges, conflict-edges)` directly from Org AST
;; properties (`:DEPENDS_ON:` / `:CONFLICTS_WITH:`) & lateral edges for Dusa Finite-Choice!
;; Note: If scope B has `:DEPENDS_ON: A`, then a defeat of A propagates `A -> B`.
(def (epistemic-extract-scope-causal-edges (idx : epistemic-org-graph-index))
  (using (ix idx :- epistemic-org-graph-index)
    (let ((root-ht   (make-hash-table))
          (dep-edges '())
          (cfl-edges '()))
      (for-each (lambda (rid) (hash-put! root-ht rid #t)) ix.forest-roots)
      (for-each
        (lambda (root-id)
          (let* ((rk (hash-ref ix.id->rank root-id #f))
                 (nd (and rk (:- (vector-ref ix.nodes-vec (:- rk :fixnum)) epistemic-org-node))))
            (when nd
              (let ((props (epistemic-org-node-props-alist nd)))
                (let ((dep-s (%prop-ci props "DEPENDS_ON")))
                  (when (string? dep-s)
                    (for-each
                      (lambda (target)
                        (when (and (hash-ref root-ht target #f) (not (string=? target root-id)))
                          (set! dep-edges (cons (cons target root-id) dep-edges))))
                      (%split-id-tokens (:- dep-s :string)))))
                (let ((cfl-s (%prop-ci props "CONFLICTS_WITH")))
                  (when (string? cfl-s)
                    (for-each
                      (lambda (target)
                        (when (and (hash-ref root-ht target #f) (not (string=? target root-id)))
                          (set! cfl-edges (cons (cons root-id target) cfl-edges))))
                      (%split-id-tokens (:- cfl-s :string)))))))))
        ix.forest-roots)
      (values (reverse dep-edges) (reverse cfl-edges)))))

;; Auto-derive focal top-level Org scope IDs from `idx` + `cplan-opt` (zero hand-coded scope strings!).
(def (epistemic-causal-cut-plan-focal-scope-ids
       (idx : epistemic-org-graph-index) cplan-opt) => :list
  (if (not (epistemic-causal-cut-plan? cplan-opt))
    '()
    (using (ix idx :- epistemic-org-graph-index)
      (let ((focal-ht (make-hash-table)) (out '()))
        (for-each (lambda (id) (hash-put! focal-ht id #t))
                  (epistemic-causal-cut-plan-focal-ids (:- cplan-opt epistemic-causal-cut-plan)))
        (for-each
          (lambda (root-id)
            (let* ((rk        (hash-ref ix.id->rank root-id #f))
                   (sub-ranks (if rk (hash-ref ix.by-subtree root-id (list (:- rk :fixnum))) '()))
                   (sub-ids   (index-ranks->ids idx sub-ranks)))
              (when (let chk ((xs sub-ids))
                      (and (pair? xs) (or (hash-ref focal-ht (car xs) #f) (chk (cdr xs)))))
                (set! out (cons root-id out)))))
          ix.forest-roots)
        (reverse out)))))

;; Extract pure `temporal-scope-descriptor`s from EVERY top-level Org scope root in `idx`,
;; using Ascent `min`-Lattice (`ascent-lattice-gql-hops`) for exact multi-hop GQL distances!
(def (epistemic-extract-temporal-scope-descriptors
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (corpus-epoch : :fixnum)
       (default-demand-slots : :fixnum)
       cplan-opt:        (cplan-opt #f)
       external-defeats: (external-defeats : :list := '())
       turn-ages-ht:     (turn-ages-ht #f))
  (using (ix idx :- epistemic-org-graph-index)
    (let* ((rev       (if (pair? external-defeats)
                        (memory-compute-dred-revision-with-external
                          EpistemicMemoryBeliefReviser. idx ctx external-defeats)
                        (epistemic-memory-compute-dred-revision idx ctx)))
           (req-ten-h (%tenant-hash-or-default (epistemic-mvcc-query-ctx-tenant ctx) 0))
           (focal-ids (if (epistemic-causal-cut-plan? cplan-opt)
                        (epistemic-causal-cut-plan-focal-ids (:- cplan-opt epistemic-causal-cut-plan))
                        '()))
           (prec-list (if (epistemic-causal-cut-plan? cplan-opt)
                        (epistemic-causal-cut-plan-precedence-list (:- cplan-opt epistemic-causal-cut-plan))
                        '()))
           (shad-list (if (epistemic-causal-cut-plan? cplan-opt)
                        (epistemic-causal-cut-plan-shadowed-ids (:- cplan-opt epistemic-causal-cut-plan))
                        '()))
           ;; Declarative Ascent `min`-Lattice shortest-hop computation (~0.2 ms)!
           (hop-ht    (ascent-lattice-gql-hops focal-ids (%collect-all-gql-edges idx)))
           (shad-ht   (make-hash-table))
           (dred-ht   (make-hash-table))
           (rank-ht   (make-hash-table))
           (descs     '()))
      (for-each (lambda (id) (hash-put! shad-ht id #t)) shad-list)
      (for-each (lambda (id) (hash-put! dred-ht id #t)) (memory-revision-receipt-all-retired-ids rev))
      (let lp ((xs prec-list) (rk 0))
        (when (pair? xs)
          (unless (hash-key? rank-ht (car xs)) (hash-put! rank-ht (car xs) rk))
          (lp (cdr xs) (fx+ rk 1))))
      (for-each
        (lambda (root-id)
          (let* ((rk (hash-ref ix.id->rank root-id #f))
                 (nd (and rk (:- (vector-ref ix.nodes-vec (:- rk :fixnum)) epistemic-org-node))))
            (when nd
              (let* ((sub-ranks (hash-ref ix.by-subtree root-id (list (:- rk :fixnum))))
                     (sub-ids   (index-ranks->ids idx sub-ranks))
                     ;; Best shortest GQL hop across all nodes in this scope via Ascent `min`-lattice!
                     (hop       (let lp ((xs sub-ids) (best 2))
                                  (if (null? xs)
                                    best
                                    (lp (cdr xs) (fxmin best (hash-ref hop-ht (car xs) 2))))))
                     (is-focal? (fx= hop 0))
                     (c4-rk     (let lp ((xs sub-ids) (best 4))
                                  (if (null? xs) best
                                    (lp (cdr xs) (fxmin best (hash-ref rank-ht (car xs) 4))))))
                     (defeated? (and (hash-ref dred-ht root-id #f) #t))
                     (shadowed? (and (hash-ref shad-ht root-id #f) #t))
                     (closed?   (%node-org-closed? nd))
                     (ten-h     (%tenant-hash-or-default (epistemic-org-node-tenant nd) req-ten-h))
                     (t-age     (cond
                                  (is-focal? 0)
                                  ((and (hash-table? turn-ages-ht) (hash-ref turn-ages-ht root-id #f))
                                   => (lambda (a) (fxmax 0 (:- a :fixnum))))
                                  ((fx= hop 1) 1)
                                  (else 2)))
                     (kind      (cond (is-focal? 'lineage-cut)
                                      ((fx= hop 1) 'gql-neighborhood)
                                      (else 'org-section)))
                     (desc      (make-temporal-scope-descriptor
                                  root-id kind ten-h corpus-epoch
                                  (epistemic-org-node-branch-id nd)
                                  (epistemic-org-node-authority nd)
                                  hop c4-rk t-age
                                  (epistemic-org-node-valid-start nd)
                                  (epistemic-org-node-valid-end nd)
                                  closed? defeated? shadowed?
                                  (fxmax 1 default-demand-slots)
                                  (epistemic-org-node-tags nd)
                                  sub-ids)))
                (set! descs (cons desc descs))))))
        ix.forest-roots)
      (values (reverse descs) rev))))

(def (epistemic-reconcile-temporal-expert-scopes!
       prog
       (idx : epistemic-org-graph-index)
       (ctx : epistemic-mvcc-query-ctx)
       (corpus-epoch : :fixnum)
       cplan-opt:        (cplan-opt #f)
       external-defeats: (external-defeats : :list := '())
       prewarm-lead-vt:  (prewarm-lead-vt #f)
       turn-ages-ht:     (turn-ages-ht #f))
  (let ((sch (temporal-scope-scheduler-for-prog prog)))
    (if (not (temporal-scope-scheduler? sch))
      (values #f #f '())
      (let* ((s       (:- sch temporal-scope-scheduler))
             (stats   (temporal-scope-scheduler-stats s))
             (dyn-cap (fxmax 1 (:- (cdr (assq 'dynamic-envelope stats)) :fixnum))))
        (let-values (((descs rev)
                      (epistemic-extract-temporal-scope-descriptors
                        idx ctx corpus-epoch dyn-cap
                        cplan-opt: cplan-opt
                        external-defeats: external-defeats
                        turn-ages-ht: turn-ages-ht))
                     ((dep-edges cfl-edges)
                      (epistemic-extract-scope-causal-edges idx)))
          (for-each (lambda (d) (temporal-scope-upsert! s d)) descs)
          (let* ((req-ten-h (%tenant-hash-or-default (epistemic-mvcc-query-ctx-tenant ctx) 0))
                 (rep (temporal-scope-reconcile!
                        s req-ten-h corpus-epoch
                        (epistemic-mvcc-query-ctx-active-branch ctx)
                        (epistemic-mvcc-query-ctx-query-vt ctx)
                        prewarm-lead-vt: prewarm-lead-vt
                        depends-on-edges: dep-edges
                        conflict-edges: cfl-edges)))
            (values rep rev descs)))))))

(def (epistemic-temporal-scope-begin-turn! prog focal-scope-id: (focal-scope-id #f)) => :void
  (let ((sch (temporal-scope-scheduler-for-prog prog)))
    (when (temporal-scope-scheduler? sch)
      (temporal-scope-begin-turn-capture!
        (:- sch temporal-scope-scheduler)
        focal-scope-id: focal-scope-id)))
  (void))

(def (epistemic-temporal-scope-commit-turn! prog (focal-scope-ids : :list)) => :fixnum
  (let ((sch (temporal-scope-scheduler-for-prog prog)))
    (if (temporal-scope-scheduler? sch)
      (temporal-scope-commit-turn-footprint! (:- sch temporal-scope-scheduler) focal-scope-ids)
      0)))
