;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative `:gerbil-ascent` Lattice & Dusa Finite-Choice Temporal-Causal
;;; Scope Arbitration Engine (`runtime/wavefront/temporal-scope-choice-engine.ss`).
;;;
;;; Replaces procedural graph/conflict loops with three real declarative engines
;;; wrapped in a sealed POO/CLOS-MOP prototype (`TemporalScopeChoiceEngine.`):
;;;   1. Ascent `min`-Lattice (`ascent-lattice-gql-hops`): reusable persistent
;;;      session table keyed strictly by `max-hops` (~0.2 ms) computing exact
;;;      multi-hop shortest GQL distances from arbitrary focal Org nodes.
;;;   2. Ascent `max`-Lattice (`ascent-lattice-best-supporters`): reusable
;;;      persistent session computing the supremum active support weight for
;;;      every shared `(layer, expert)` key across overlapping scopes.
;;;   3. Dusa Finite-Choice (`dusa-arbitrate-temporal-scopes`): real
;;;      `relational-choice-program` + `relational-choice-solve` + `provenance?: #t`.
;;;   4. `Std.Protocols.DispatchGuard`: revision-guarded CLOS-MOP entry points
;;;      eliminating uncached generic dispatch overhead while immediately
;;;      invalidating on any live `.defmethod` override.
;;;
;;; Pure Gerbil Scheme + POO/MOP: ZERO C/FFI, ZERO raw I/O, ZERO raw mutexes.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .ref .cc .mix object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Record Symbol Bool element?)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-revision-guard clos-dispatch-guard-coherent?)
        :tao3k/kontinuum/std/lease/temporal-scope-expert-quota
        (only-in :gerbil-ascent/program/api
                 gerbil-ascent-relation gerbil-ascent-lattice gerbil-ascent-variable
                 gerbil-ascent-literal gerbil-ascent-atom gerbil-ascent-binding
                 gerbil-ascent-guard gerbil-ascent-rule gerbil-ascent-program
                 gerbil-ascent-open-session gerbil-ascent-session-run
                 gerbil-ascent-session-replace-sources!
                 relational-choice-program relational-choice-solve
                 relational-program-query))

(export
  (struct-out dusa-scope-arbitration-receipt)
  ScopeChoiceEngineContract
  TemporalScopeChoiceEngine.
  derive-temporal-scope-choice-engine
  choice-engine-gql-hops
  choice-engine-gql-hops$clos-generic
  choice-engine-gql-hops-guarded
  choice-engine-best-supporters
  choice-engine-best-supporters$clos-generic
  choice-engine-best-supporters-guarded
  choice-engine-arbitrate-scopes
  choice-engine-arbitrate-scopes$clos-generic
  choice-engine-arbitrate-scopes-guarded
  choice-engine-classify-phase
  choice-engine-classify-phase$clos-generic
  choice-engine-classify-phase-guarded
  ascent-lattice-gql-hops
  ascent-lattice-best-supporters
  ascent-classify-lexicographic-phase-order
  dusa-arbitrate-temporal-scopes)

(declare (block) (standard-bindings) (extended-bindings))

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

;; Dusa action encoding (`0 = unload`, `1 = prewarm`, `2 = active`).
(def +DUSA-ACT-UNLOAD+  0)
(def +DUSA-ACT-PREWARM+ 1)
(def +DUSA-ACT-ACTIVE+  2)

(defstruct dusa-scope-arbitration-receipt
  ((actions-ht          : :t)       ;; `scope-id (string) -> 'active | 'scheduled-prewarm | 'retired-dusa`
   (transitive-defeats  : :list)    ;; list of transitively defeated `scope-id`s
   (conflict-excluded   : :list)    ;; list of `scope-id`s excluded by `:CONFLICTS_WITH:` finite-choice
   (feasible-models     : :fixnum)
   (chosen-weight-sum   : :fixnum)
   (provenance          : :list)    ;; detached Dusa `provenance?: #t` proof terms
   (solve-ms            : :flonum))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Sealed `:clan/poo/type` Record Contract & Composable Engine Prototype
;; ============================================================================

(define-type ScopeChoiceEngineContract
  (.cc (Record engine-id:            [Symbol]
               max-gql-hops:         [Integer]
               dusa-state-budget:    [Integer]
               capture-provenance?:  [Bool])
       identity: 'runtime/wavefront/temporal-scope-choice-engine-contract
       sealed: #t))

(.def TemporalScopeChoiceEngine.
  engine-id:           'ascent-lattice-and-dusa-finite-choice-engine
  max-gql-hops:        4
  dusa-state-budget:   64
  capture-provenance?: #t)

(def (derive-temporal-scope-choice-engine overlay (base TemporalScopeChoiceEngine.))
  (let ((derived (if (and overlay (object? overlay) (not (eq? overlay base))) (.mix overlay base) base)))
    (unless (element? ScopeChoiceEngineContract derived)
      (error "derive-temporal-scope-choice-engine: violates ScopeChoiceEngineContract" derived))
    derived))

;; ============================================================================
;; 2. Persistent Reused Ascent `min`-Lattice (Keyed by `max-hops`) & `max`-Lattice
;; ============================================================================

(def %hop-lattice-mu       (make-completion-fifo-gate 'kont-ascent-gql-hop-lattice))
(def %hop-lattice-sess-tbl (make-hash-table-eq))

(def %sup-lattice-mu       (make-completion-fifo-gate 'kont-ascent-sup-weight-lattice))
(def %sup-lattice-sess-box (make-atomic-box #f))

(def %phase-cls-mu         (make-completion-fifo-gate 'kont-ascent-lex-phase-cls))
(def %phase-cls-sess-box   (make-atomic-box #f))

(def (%gv name) (gerbil-ascent-variable name))
(def (%ga name . terms) (gerbil-ascent-atom name terms))
(def (%gr head . body) (gerbil-ascent-rule (list head) body))

;; Parameter-keyed persistent Ascent `min`-lattice session cache (certified in
;; `EpochQuorumMonotonicitySessionCacheAndTieringDispatchLaw.lean`): distinct
;; `max-gql-hops` contracts NEVER alias each other's compiled guard session.
(def (%get-hop-lattice-session-locked (max-hops : :fixnum))
  (let ((mh (fxmax 1 max-hops)))
    (or (hash-get %hop-lattice-sess-tbl mh)
        (let ((s (gerbil-ascent-open-session
                   (gerbil-ascent-program
                     (list (gerbil-ascent-relation 'gql_edge 2 '())
                           (gerbil-ascent-relation 'focal_seed 1 '())
                           (gerbil-ascent-lattice 'scope_hop 2 '() min))
                     (list (%gr (%ga 'scope_hop (%gv 'n) (gerbil-ascent-literal 0))
                                (%ga 'focal_seed (%gv 'n)))
                           (%gr (%ga 'scope_hop (%gv 'dst) (%gv 'nh))
                                (%ga 'scope_hop (%gv 'src) (%gv 'h))
                                (%ga 'gql_edge (%gv 'src) (%gv 'dst))
                                (gerbil-ascent-guard '(h) (lambda (h) (fx< (:- h :fixnum) mh)))
                                (gerbil-ascent-binding 'nh '(h) (lambda (h) (fx+ (:- h :fixnum) 1)))))
                     1024 4096 4096))))
          (when (fx>= (hash-length %hop-lattice-sess-tbl) 32)
            (hash-clear! %hop-lattice-sess-tbl))
          (hash-put! %hop-lattice-sess-tbl mh s)
          s))))

(def (%get-sup-lattice-session-locked)
  (or (atomic-box-ref %sup-lattice-sess-box (memory-order acquire))
      (let ((s (gerbil-ascent-open-session
                 (gerbil-ascent-program
                   (list (gerbil-ascent-relation 'expert_offer 2 '())
                         (gerbil-ascent-lattice 'best_support_w 2 '() max))
                   (list (%gr (%ga 'best_support_w (%gv 'k) (%gv 'w))
                              (%ga 'expert_offer (%gv 'k) (%gv 'w))))
                   4096 8192 8192))))
        (atomic-box-set! %sup-lattice-sess-box s (memory-order release))
        s)))

(def (%get-phase-classifier-session-locked)
  (or (atomic-box-ref %phase-cls-sess-box (memory-order acquire))
      (let* ((p (gerbil-ascent-program
                  (list (gerbil-ascent-relation 'sig_ascent_alert 1 '())
                        (gerbil-ascent-relation 'sig_lineage_cut 1 '())
                        (gerbil-ascent-relation 'sig_temporal_chain 1 '())
                        (gerbil-ascent-relation 'sig_multi_world 1 '())
                        (gerbil-ascent-relation 'derived_phase 1 '()))
                  (list
                    (%gr (%ga 'derived_phase (gerbil-ascent-literal 3))
                         (%ga 'sig_multi_world (%gv 'x)))
                    (%gr (%ga 'derived_phase (gerbil-ascent-literal 2))
                         (%ga 'sig_lineage_cut (%gv 'x)))
                    (%gr (%ga 'derived_phase (gerbil-ascent-literal 1))
                         (%ga 'sig_temporal_chain (%gv 'x)))
                    (%gr (%ga 'derived_phase (gerbil-ascent-literal 4))
                         (%ga 'sig_ascent_alert (%gv 'x))))
                  128 256 256))
             (s (gerbil-ascent-open-session p)))
        (atomic-box-set! %phase-cls-sess-box s (memory-order release))
        s)))

;; ============================================================================
;; 3. Core Implementations Shared by CLOS-MOP & Revision-Guarded Entry Points
;; ============================================================================

(def (%choice-engine-gql-hops-core engine focal-ids directed-edges)
  (let ((out-ht (make-hash-table)))
    (when (pair? focal-ids)
      (let ((id->num (make-hash-table))
            (num->id (make-hash-table-eq))
            (next-n  0)
            (mhops   (fxmax 1 (:- (.@ engine max-gql-hops) :fixnum))))
        (def (intern! s)
          (or (hash-ref id->num s #f)
              (let ((n next-n))
                (set! next-n (fx+ n 1))
                (hash-put! id->num s n)
                (hash-put! num->id n s)
                n)))
        (let* ((f-rows (map (lambda (s) (list (intern! s))) focal-ids))
               (e-rows (let lp ((es directed-edges) (acc '()))
                         (if (null? es)
                           acc
                           (let* ((p (car es))
                                  (a (intern! (car p)))
                                  (b (intern! (cdr p))))
                             (lp (cdr es) (cons (list a b) (cons (list b a) acc)))))))
               (rows   (with-completion-fifo-gate %hop-lattice-mu
                         (let ((sess (%get-hop-lattice-session-locked mhops)))
                           (gerbil-ascent-session-replace-sources!
                             sess `((gql_edge . ,e-rows) (focal_seed . ,f-rows)))
                           (let ((res (gerbil-ascent-session-run sess)))
                             ((.ref res 'rows-of) 'scope_hop))))))
          (for-each
            (lambda (row)
              (let ((sid (hash-ref num->id (:- (car row) :fixnum) #f)))
                (when (string? sid)
                  (hash-put! out-ht sid (:- (cadr row) :fixnum)))))
            rows))))
    out-ht))

(def (%choice-engine-best-supporters-core _engine key-weight-pairs)
  (let ((out-ht (make-hash-table-eq)))
    (when (pair? key-weight-pairs)
      (let* ((offer-rows (map (lambda (p) (list (:- (car p) :fixnum) (:- (cdr p) :fixnum)))
                              key-weight-pairs))
             (rows       (with-completion-fifo-gate %sup-lattice-mu
                           (let ((sess (%get-sup-lattice-session-locked)))
                             (gerbil-ascent-session-replace-sources!
                               sess `((expert_offer . ,offer-rows)))
                             (let ((res (gerbil-ascent-session-run sess)))
                               ((.ref res 'rows-of) 'best_support_w))))))
        (for-each
          (lambda (row)
            (hash-put! out-ht (:- (car row) :fixnum) (:- (cadr row) :fixnum)))
          rows)))
    out-ht))

(def (%choice-engine-arbitrate-scopes-core
       engine descs policy req-tenant req-epoch req-branch query-vt prewarm-lead-vt
       depends-on-edges conflict-edges)
  (let* ((t0       (%now-ms))
         (eff-pol  (if (and policy (object? policy))
                     (derive-percentage-quota-policy policy)
                     PercentageQuotaEnvelopePolicy.))
         (budget   (fxmax 8 (:- (.@ engine dusa-state-budget) :fixnum)))
         (want-pr? (and (.@ engine capture-provenance?) #t))
         (id->num  (make-hash-table))
         (num->id  (make-hash-table-eq))
         (wt-by-n  (make-hash-table-eq))
         (next-n   0)
         (act-rows '()) (sch-rows '()) (exp-rows '()) (cls-rows '())
         (drd-rows '()) (iso-rows '()) (shd-rows '())
         (dep-rows '()) (cfl-rows '()))
    (def (intern! s)
      (or (hash-ref id->num s #f)
          (let ((n next-n))
            (set! next-n (fx+ n 1))
            (hash-put! id->num s n)
            (hash-put! num->id n s)
            n)))
    (for-each
      (lambda (d)
        (using (x d :- temporal-scope-descriptor)
          (let* ((n   (intern! x.scope-id))
                 (wt  (:- (scope-policy-priority-weight-guarded eff-pol x) :fixnum))
                 (lc  (scope-policy-classify-lifecycle-guarded
                        eff-pol x req-tenant req-epoch req-branch query-vt prewarm-lead-vt)))
            (hash-put! wt-by-n n wt)
            (unless (scope-context-matches? x (:- req-tenant :integer) (:- req-epoch :fixnum) (:- req-branch :fixnum))
              (set! iso-rows (cons (list n) iso-rows)))
            (when (and (.@ eff-pol enforce-dred-defeat-unload?) x.defeated?)
              (set! drd-rows (cons (list n) drd-rows)))
            (when (and (.@ eff-pol enforce-closed-unload?) x.closed?)
              (set! cls-rows (cons (list n) cls-rows)))
            (when (and (.@ eff-pol enforce-shadow-unload?) x.shadowed?)
              (set! shd-rows (cons (list n) shd-rows)))
            (when (and (.@ eff-pol enforce-deadline-expiry?) (fx>= (:- query-vt :fixnum) x.valid-end))
              (set! exp-rows (cons (list n) exp-rows)))
            (cond
              ((eq? lc 'active)            (set! act-rows (cons (list n) act-rows)))
              ((eq? lc 'scheduled-prewarm) (set! sch-rows (cons (list n) sch-rows)))
              ((eq? lc 'retired-expired)   (set! exp-rows (cons (list n) exp-rows)))))))
      descs)
    (for-each
      (lambda (e)
        (let ((a (hash-ref id->num (car e) #f))
              (b (hash-ref id->num (cdr e) #f)))
          (when (and a b) (set! dep-rows (cons (list a b) dep-rows)))))
      depends-on-edges)
    (for-each
      (lambda (e)
        (let ((a (hash-ref id->num (car e) #f))
              (b (hash-ref id->num (cdr e) #f)))
          (when (and a b (not (fx= a b)))
            (set! cfl-rows (cons (list a b) (cons (list b a) cfl-rows))))))
      conflict-edges)
    (if (fx= next-n 0)
      (make-dusa-scope-arbitration-receipt (make-hash-table) '() '() 0 0 '() (fl- (%now-ms) t0))
      (let* ((prog
              (relational-choice-program
                (relation depends_on (src dst) dep-rows)
                (relation conflicts_with (a b) cfl-rows)
                (relation valid_active (s) act-rows)
                (relation scheduled_lead (s) sch-rows)
                (relation deadline_expired (s) exp-rows)
                (relation org_closed (s) cls-rows)
                (relation dred_defeated (s) drd-rows)
                (relation tenant_mismatch (s) iso-rows)
                (relation lineage_shadowed (s) shd-rows)
                (relation causal_defeated (s))
                (relation retired (s))
                (choice scope_action (s act))
                (rule (causal_defeated ?s) (dred_defeated ?s))
                (rule (causal_defeated ?dst) (causal_defeated ?src) (depends_on ?src ?dst))
                (rule (retired ?s) (tenant_mismatch ?s))
                (rule (retired ?s) (causal_defeated ?s))
                (rule (retired ?s) (org_closed ?s))
                (rule (retired ?s) (deadline_expired ?s))
                (rule (retired ?s) (lineage_shadowed ?s))
                (rule (closed (scope_action ?s) (0)) (retired ?s))
                (rule (closed (scope_action ?b) (0)) (conflicts_with ?a ?b) (scope_action ?a 2))
                (rule (open (scope_action ?s) 1) (scheduled_lead ?s))
                (rule (open (scope_action ?s) 2) (valid_active ?s))
                (limits 1024 2048 2048)))
             (models (relational-choice-solve prog state-budget: budget))
             (best-m #f)
             (best-w -1))
        (for-each
          (lambda (m)
            (let ((wsum 0))
              (for-each
                (lambda (row)
                  (when (fx= (:- (cadr row) :fixnum) +DUSA-ACT-ACTIVE+)
                    (set! wsum (fx+ wsum (hash-ref wt-by-n (:- (car row) :fixnum) 0)))))
                (relational-program-query m 'scope_action))
              (when (fx> wsum best-w)
                (set! best-w wsum)
                (set! best-m m))))
          models)
        (let ((acts-ht (make-hash-table))
              (tdefs   '())
              (cexcl   '())
              (prov    '())
              (drd-ht  (make-hash-table-eq))
              (act-ht  (make-hash-table-eq)))
          (for-each (lambda (r) (hash-put! drd-ht (:- (car r) :fixnum) #t)) drd-rows)
          (for-each (lambda (r) (hash-put! act-ht (:- (car r) :fixnum) #t)) act-rows)
          (when best-m
            (for-each
              (lambda (row)
                (let* ((n   (:- (car row) :fixnum))
                       (a   (:- (cadr row) :fixnum))
                       (sid (hash-ref num->id n #f)))
                  (when (string? sid)
                    (cond
                      ((fx= a +DUSA-ACT-ACTIVE+)  (hash-put! acts-ht sid 'active))
                      ((fx= a +DUSA-ACT-PREWARM+) (hash-put! acts-ht sid 'scheduled-prewarm))
                      (else
                       (hash-put! acts-ht sid 'retired-dusa)
                       (when (and (hash-ref act-ht n #f) (not (hash-ref drd-ht n #f)))
                         (set! cexcl (cons sid cexcl))))))))
              (relational-program-query best-m 'scope_action))
            (for-each
              (lambda (row)
                (let* ((n   (:- (car row) :fixnum))
                       (sid (hash-ref num->id n #f)))
                  (when (and (string? sid) (not (hash-ref drd-ht n #f)))
                    (set! tdefs (cons sid tdefs)))))
              (relational-program-query best-m 'causal_defeated))
            (when want-pr?
              (set! prov (relational-program-query best-m 'scope_action provenance?: #t))))
          (make-dusa-scope-arbitration-receipt
            acts-ht (reverse tdefs) (reverse cexcl)
            (length models) (fxmax 0 best-w) prov (fl- (%now-ms) t0)))))))

(def (%choice-engine-classify-phase-core
       _eng has-ascent-alert? has-lineage-cut? has-temporal-chain? has-multi-world?)
  (let* ((rows  (with-completion-fifo-gate %phase-cls-mu
                  (let ((sess (%get-phase-classifier-session-locked)))
                    (gerbil-ascent-session-replace-sources!
                      sess
                      (list (cons 'sig_ascent_alert   (if has-ascent-alert?  '((1)) '()))
                            (cons 'sig_lineage_cut    (if has-lineage-cut?   '((1)) '()))
                            (cons 'sig_temporal_chain (if has-temporal-chain? '((1)) '()))
                            (cons 'sig_multi_world    (if has-multi-world?   '((1)) '()))))
                    (let ((res (gerbil-ascent-session-run sess)))
                      ((.ref res 'rows-of) 'derived_phase)))))
         (codes (map (lambda (r) (:- (car r) :fixnum)) rows)))
    (cond
      ((and (memv 2 codes) (not (memv 1 codes))) 'lineage-led)
      ((and (memv 1 codes) (not (memv 2 codes))) 'temporal-led)
      ((and (memv 2 codes) (memv 1 codes))       'balanced-hybrid)
      ((memv 3 codes)                           'abductive-scouting)
      (else                                     'balanced-hybrid))))

;; ============================================================================
;; 4. CLOS-MOP Generics & `Std.Protocols.DispatchGuard` Entry Points
;; ============================================================================

(.defgeneric choice-engine-gql-hops (engine focal-ids directed-edges))
(.defgeneric choice-engine-best-supporters (engine key-weight-pairs))
(.defgeneric choice-engine-arbitrate-scopes
  (engine descs policy req-tenant req-epoch req-branch query-vt prewarm-lead-vt
          depends-on-edges conflict-edges))
(.defgeneric choice-engine-classify-phase
  (engine has-ascent-alert? has-lineage-cut? has-temporal-chain? has-multi-world?))

(without-observation
  (lambda ()
    (.defmethod (choice-engine-gql-hops (engine (prototype TemporalScopeChoiceEngine.))
                                        focal-ids directed-edges)
      (%choice-engine-gql-hops-core engine focal-ids directed-edges))

    (.defmethod (choice-engine-best-supporters (engine (prototype TemporalScopeChoiceEngine.))
                                               key-weight-pairs)
      (%choice-engine-best-supporters-core engine key-weight-pairs))

    (.defmethod (choice-engine-arbitrate-scopes
                  (engine (prototype TemporalScopeChoiceEngine.))
                  descs policy req-tenant req-epoch req-branch query-vt prewarm-lead-vt
                  depends-on-edges conflict-edges)
      (%choice-engine-arbitrate-scopes-core
        engine descs policy req-tenant req-epoch req-branch query-vt prewarm-lead-vt
        depends-on-edges conflict-edges))

    (.defmethod (choice-engine-classify-phase
                  (eng (prototype TemporalScopeChoiceEngine.))
                  has-ascent-alert? has-lineage-cut? has-temporal-chain? has-multi-world?)
      (%choice-engine-classify-phase-core
        eng has-ascent-alert? has-lineage-cut? has-temporal-chain? has-multi-world?))))

(def %choice-gql-hops-guard
  (make-clos-revision-guard choice-engine-gql-hops$clos-generic))
(def %choice-best-supporters-guard
  (make-clos-revision-guard choice-engine-best-supporters$clos-generic))
(def %choice-arbitrate-scopes-guard
  (make-clos-revision-guard choice-engine-arbitrate-scopes$clos-generic))
(def %choice-classify-phase-guard
  (make-clos-revision-guard choice-engine-classify-phase$clos-generic))

(def (choice-engine-gql-hops-guarded engine focal-ids directed-edges)
  (if (and (object? engine) (clos-dispatch-guard-coherent? %choice-gql-hops-guard))
    (%choice-engine-gql-hops-core engine focal-ids directed-edges)
    (choice-engine-gql-hops engine focal-ids directed-edges)))

(def (choice-engine-best-supporters-guarded engine key-weight-pairs)
  (if (and (object? engine) (clos-dispatch-guard-coherent? %choice-best-supporters-guard))
    (%choice-engine-best-supporters-core engine key-weight-pairs)
    (choice-engine-best-supporters engine key-weight-pairs)))

(def (choice-engine-arbitrate-scopes-guarded
       engine descs policy req-tenant req-epoch req-branch query-vt prewarm-lead-vt
       depends-on-edges conflict-edges)
  (if (and (object? engine) (clos-dispatch-guard-coherent? %choice-arbitrate-scopes-guard))
    (%choice-engine-arbitrate-scopes-core
      engine descs policy req-tenant req-epoch req-branch query-vt prewarm-lead-vt
      depends-on-edges conflict-edges)
    (choice-engine-arbitrate-scopes
      engine descs policy req-tenant req-epoch req-branch query-vt prewarm-lead-vt
      depends-on-edges conflict-edges)))

(def (choice-engine-classify-phase-guarded
       engine has-ascent-alert? has-lineage-cut? has-temporal-chain? has-multi-world?)
  (if (and (object? engine) (clos-dispatch-guard-coherent? %choice-classify-phase-guard))
    (%choice-engine-classify-phase-core
      engine has-ascent-alert? has-lineage-cut? has-temporal-chain? has-multi-world?)
    (choice-engine-classify-phase
      engine has-ascent-alert? has-lineage-cut? has-temporal-chain? has-multi-world?)))

(def (ascent-classify-lexicographic-phase-order
       (has-ascent-alert? : :boolean)
       (has-lineage-cut? : :boolean)
       (has-temporal-chain? : :boolean)
       (has-multi-world? : :boolean)
       engine: (engine TemporalScopeChoiceEngine.)) => :symbol
  (:- (choice-engine-classify-phase-guarded
        engine has-ascent-alert? has-lineage-cut? has-temporal-chain? has-multi-world?)
      :symbol))

(def (ascent-lattice-gql-hops (focal-ids : :list) (directed-edges : :list)
                              engine: (engine TemporalScopeChoiceEngine.))
  (choice-engine-gql-hops-guarded engine focal-ids directed-edges))

(def (ascent-lattice-best-supporters (key-weight-pairs : :list)
                                     engine: (engine TemporalScopeChoiceEngine.))
  (choice-engine-best-supporters-guarded engine key-weight-pairs))

(def (dusa-arbitrate-temporal-scopes
       (descs : :list) policy
       (req-tenant : :integer) (req-epoch : :fixnum) (req-branch : :fixnum)
       (query-vt : :fixnum) (prewarm-lead-vt : :fixnum)
       depends-on-edges: (depends-on-edges : :list := '())
       conflict-edges:   (conflict-edges : :list := '())
       engine:           (engine TemporalScopeChoiceEngine.))
  => dusa-scope-arbitration-receipt
  (:- (choice-engine-arbitrate-scopes-guarded
        engine descs policy req-tenant req-epoch req-branch query-vt prewarm-lead-vt
        depends-on-edges conflict-edges)
      dusa-scope-arbitration-receipt))
