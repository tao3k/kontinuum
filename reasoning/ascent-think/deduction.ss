;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain `Reasoning` / Subdomain `ascent-think` (ADR-0073 Plane B):
;;; Pure Embedded `:gerbil-ascent` Semi-Naive Datalog `<think>` Deduction &
;;; `ContinuationChoiceElimination.lean` Exact Receipt Choice Elimination
;;; (`reasoning/ascent-think/deduction.ss`).
;;;
;;; Strictly ZERO dependency on `server/` — algebraic effects are injected via
;;; dependency inversion (`set-ascent-think-effect-dispatcher!`).

(import :std/sync/atomic
        :gerbil-ascent/program/api)

(export (struct-out ascent-think-spec)
        (struct-out ascent-think-verdict)
        set-ascent-think-effect-dispatcher!
        ascent-think-dispatch-effect!
        ascent-deduce-think-state
        ascent-decide-from-receipts
        ascent-use-dred-incremental?
        ascent-think-step-with-effects!
        *at-probes*
        *at-short-circuits*
        *at-early-rewinds*
        *at-audit-blocks*
        *at-frontier-blocks*
        *at-rewind-budget-exhausted*
        *at-receipt-hits*
        *at-receipt-misses*
        *at-receipt-ambig*
        reset-ascent-think-deduction-metrics!)

;; Declarative task knowledge specification for in-flight `<think>` deduction:
;;   - `known-facts`:    list of `(subj pred obj)` base facts (symbols/strings)
;;   - `implications`:   list of `(p1 p2)` predicate implication edges (`p1 -> p2`)
;;   - `contradictions`: list of `(p1 p2)` mutually exclusive predicate pairs
;;   - `goals`:          list of `(subj pred obj)` target subgoals to close `<think>`
(defstruct ascent-think-spec
  ((known-facts    : :list)
   (implications   : :list)
   (contradictions : :list)
   (goals          : :list))
  final: #t)

;; Structured Lane-B deduction verdict:
;;   `action`: `'continue | 'short-circuit-think | 'early-rewind-contradiction
;;              | 'custody-audit-blocked | 'await-frontier-closed | 'rewind-budget-exhausted`
(defstruct ascent-think-verdict
  ((action          : :symbol)
   (solved-goals    : :list)
   (conflicts       : :list)
   (derived-count   : :fixnum)
   (conclusion-text : :string))
  final: #t)

(def *at-probes*                  (make-atomic-fxbox 0))
(def *at-short-circuits*          (make-atomic-fxbox 0))
(def *at-early-rewinds*           (make-atomic-fxbox 0))
(def *at-audit-blocks*            (make-atomic-fxbox 0))
(def *at-frontier-blocks*         (make-atomic-fxbox 0))
(def *at-rewind-budget-exhausted* (make-atomic-fxbox 0))
(def *at-receipt-hits*            (make-atomic-fxbox 0))
(def *at-receipt-misses*          (make-atomic-fxbox 0))
(def *at-receipt-ambig*           (make-atomic-fxbox 0))

;; Dependency-inverted SRFI-226 effect dispatcher: `(fn tag payload default-thunk)`.
(def *at-effect-mu*         (make-mutex 'kont-ascent-think-effect))
(def *at-effect-dispatcher* #f)

(def (set-ascent-think-effect-dispatcher! fn) => :void
  (mutex-lock! *at-effect-mu*)
  (set! *at-effect-dispatcher* fn)
  (mutex-unlock! *at-effect-mu*)
  (void))

(def (ascent-think-dispatch-effect! (tag : :symbol) payload (default-thunk : :procedure))
  (mutex-lock! *at-effect-mu*)
  (let ((fn *at-effect-dispatcher*))
    (mutex-unlock! *at-effect-mu*)
    (if (procedure? fn)
      (fn tag payload default-thunk)
      (default-thunk))))

(def (reset-ascent-think-deduction-metrics!) => :void
  (atomic-fxbox-set! *at-probes* 0 (memory-order release))
  (atomic-fxbox-set! *at-short-circuits* 0 (memory-order release))
  (atomic-fxbox-set! *at-early-rewinds* 0 (memory-order release))
  (atomic-fxbox-set! *at-audit-blocks* 0 (memory-order release))
  (atomic-fxbox-set! *at-frontier-blocks* 0 (memory-order release))
  (atomic-fxbox-set! *at-rewind-budget-exhausted* 0 (memory-order release))
  (atomic-fxbox-set! *at-receipt-hits* 0 (memory-order release))
  (atomic-fxbox-set! *at-receipt-misses* 0 (memory-order release))
  (atomic-fxbox-set! *at-receipt-ambig* 0 (memory-order release))
  (void))

;;; =========================================================================
;;; 1. Embedded Compiled `:gerbil-ascent` Semi-Naive Datalog Think Kernel
;;; =========================================================================

(def (%make-think-datalog-program)
  (relational-program
   ;; Base EDB relations (integer-interned atoms for fast semi-naive evaluation)
   (relation base_fact (subj pred obj) '())
   (relation implies_pred (p1 p2) '())
   (relation contra_pred (p1 p2) '())
   (relation target_goal (subj pred obj) '())

   ;; Derived IDB relations
   (relation derived_fact (subj pred obj))
   (relation goal_solved (subj pred obj))
   (relation conflict_fact (subj p1 p2))

   ;; Transitive implication closure over live facts
   (rule (derived_fact ?s ?p ?o)
     (base_fact ?s ?p ?o))
   (rule (derived_fact ?s ?p2 ?o)
     (derived_fact ?s ?p1 ?o)
     (implies_pred ?p1 ?p2))

   ;; Subgoal proof witness
   (rule (goal_solved ?s ?p ?o)
     (target_goal ?s ?p ?o)
     (derived_fact ?s ?p ?o))

   ;; Contradiction detection (symmetric via both predicate directions)
   (rule (conflict_fact ?s ?p1 ?p2)
     (contra_pred ?p1 ?p2)
     (derived_fact ?s ?p1 ?o1)
     (derived_fact ?s ?p2 ?o2))
   (rule (conflict_fact ?s ?p1 ?p2)
     (contra_pred ?p2 ?p1)
     (derived_fact ?s ?p1 ?o1)
     (derived_fact ?s ?p2 ?o2))

   (limits 2048 16384 65536)))

;; Lazily compile the semi-naive Datalog program ONCE per process.
(def %think-datalog-mu (make-mutex 'kont-ascent-think-prog))
(def %think-datalog-prog #f)

(def (%get-cached-think-datalog-program)
  (or %think-datalog-prog
      (begin
        (mutex-lock! %think-datalog-mu)
        (dynamic-wind
          (lambda () (void))
          (lambda ()
            (unless %think-datalog-prog
              (set! %think-datalog-prog (%make-think-datalog-program)))
            %think-datalog-prog)
          (lambda () (mutex-unlock! %think-datalog-mu))))))

(def (%val->str x) => :string
  (cond
   ((string? x) x)
   ((symbol? x) (symbol->string x))
   ((number? x) (number->string x))
   (else "?")))

(def (%format-solved-conclusion (solved : :list)) => :string
  (if (null? solved)
    ""
    (let lp ((xs solved) (acc "[Ascent verified:"))
      (if (null? xs)
        (string-append acc "]</think>")
        (let ((t (car xs)))
          (lp (cdr xs)
              (string-append acc " (" (%val->str (car t)) " "
                             (%val->str (cadr t)) " "
                             (%val->str (caddr t)) ")")))))))

;;; Run embedded semi-naive Datalog closure over `spec` + newly emitted
;;; `clause-facts` (`list` of `(subj pred obj)`).
;;; Fail-closed guards:
;;;   1. `audit-0ulp?` `#t` strictly blocks Plane B (`Qwen4EscapeVelocitySafety.lean` Thm 8).
;;;   2. C7/C9 CALM law (`BiTemporalIncrementalLatticeAscent.lean` Thm 6 &
;;;      `EscapeVelocityComposition.lean` Thm 5): when `spec.contradictions` is
;;;      non-empty, verifying `conflicts == '()` is a stratified negation
;;;      (`not(conflict)`), so `'short-circuit-think` requires BOTH
;;;      `frontier-closed?` AND `(not opaque-frame?)` (`!desc.isTop`); otherwise
;;;      returns `'await-frontier-closed`. Purely monotone specs (`contradictions = '()`)
;;;      may short-circuit early even while `frontier-closed?` is `#f`.
;;;   3. C8 ranking function (`bitemporal_rewind_saga.qnt` M3): when
;;;      `rewinds-used >= max-rewinds`, contradiction returns
;;;      `'rewind-budget-exhausted` instead of triggering an unbounded livelock.
(def (ascent-deduce-think-state (spec : ascent-think-spec)
                                (clause-facts : :list)
                                (audit-0ulp? : :boolean := #f)
                                (frontier-closed? : :boolean := #t)
                                (opaque-frame? : :boolean := #f)
                                (rewinds-used : :fixnum := 0)
                                (max-rewinds : :fixnum := 3))
  => ascent-think-verdict
  (atomic-fxbox-fetch-add! *at-probes* 1 (memory-order relaxed))
  (if audit-0ulp?
    (begin
      (atomic-fxbox-fetch-add! *at-audit-blocks* 1 (memory-order relaxed))
      (make-ascent-think-verdict 'custody-audit-blocked '() '() 0 ""))
    (using (sp spec :- ascent-think-spec)
      (let* ((atom->id (make-hash-table))
             (id->atom (make-hash-table))
             (next-id 1)
             (intern!
              (lambda (x)
                (or (hash-get atom->id x)
                    (let ((n next-id))
                      (set! next-id (fx+ n 1))
                      (hash-put! atom->id x n)
                      (hash-put! id->atom n x)
                      n))))
             (all-facts (append sp.known-facts clause-facts))
             (base-rows '())
             (imp-rows '())
             (contra-rows '())
             (goal-rows '()))
        (for-each (lambda (f)
                    (when (and (pair? f) (pair? (cdr f)) (pair? (cddr f)))
                      (set! base-rows
                        (cons (list (intern! (car f)) (intern! (cadr f)) (intern! (caddr f)))
                              base-rows))))
                  all-facts)
        (for-each (lambda (imp)
                    (when (and (pair? imp) (pair? (cdr imp)))
                      (set! imp-rows
                        (cons (list (intern! (car imp)) (intern! (cadr imp)))
                              imp-rows))))
                  sp.implications)
        (for-each (lambda (cp)
                    (when (and (pair? cp) (pair? (cdr cp)))
                      (set! contra-rows
                        (cons (list (intern! (car cp)) (intern! (cadr cp)))
                              contra-rows))))
                  sp.contradictions)
        (for-each (lambda (g)
                    (when (and (pair? g) (pair? (cdr g)) (pair? (cddr g)))
                      (set! goal-rows
                        (cons (list (intern! (car g)) (intern! (cadr g)) (intern! (caddr g)))
                              goal-rows))))
                  sp.goals)
        (let* ((prog (%get-cached-think-datalog-program))
               (sess (relational-open-program-session prog)))
          (relational-program-transaction!
            sess
            `((base_fact . ,base-rows)
              (implies_pred . ,imp-rows)
              (contra_pred . ,contra-rows)
              (target_goal . ,goal-rows)))
          (let* ((res (relational-program-session-run sess))
                 (decode3
                  (lambda (rows)
                    (map (lambda (r)
                           (list (hash-get id->atom (car r))
                                 (hash-get id->atom (cadr r))
                                 (hash-get id->atom (caddr r))))
                         rows)))
                 (derived   (relational-program-query res 'derived_fact))
                 (solved    (decode3 (relational-program-query res 'goal_solved)))
                 (conflicts (decode3 (relational-program-query res 'conflict_fact)))
                 (dcnt      (length derived)))
            (cond
             ((pair? conflicts)
              (if (fx>= rewinds-used max-rewinds)
                (begin
                  (atomic-fxbox-fetch-add! *at-rewind-budget-exhausted* 1 (memory-order relaxed))
                  (make-ascent-think-verdict 'rewind-budget-exhausted solved conflicts dcnt ""))
                (begin
                  (atomic-fxbox-fetch-add! *at-early-rewinds* 1 (memory-order relaxed))
                  (make-ascent-think-verdict 'early-rewind-contradiction solved conflicts dcnt ""))))
             ((and (pair? sp.goals) (fx>= (length solved) (length sp.goals)))
              (if (and (pair? sp.contradictions) (or (not frontier-closed?) opaque-frame?))
                (begin
                  (atomic-fxbox-fetch-add! *at-frontier-blocks* 1 (memory-order relaxed))
                  (make-ascent-think-verdict 'await-frontier-closed solved '() dcnt ""))
                (begin
                  (atomic-fxbox-fetch-add! *at-short-circuits* 1 (memory-order relaxed))
                  (make-ascent-think-verdict 'short-circuit-think solved '() dcnt
                                             (%format-solved-conclusion solved)))))
             (else
              (make-ascent-think-verdict 'continue solved '() dcnt "")))))))))

;;; =========================================================================
;;; 2. Exact Receipt-Based Choice Elimination (`ContinuationChoiceElimination.lean`)
;;; =========================================================================

(def (%set-member? x (xs : :list)) => :boolean
  (let lp ((l xs))
    (cond
     ((null? l) #f)
     ((equal? x (car l)) #t)
     (else (lp (cdr l))))))

(def (%set-diff (a : :list) (b : :list)) => :list
  (let lp ((xs a) (acc '()))
    (if (null? xs)
      (reverse acc)
      (lp (cdr xs) (if (%set-member? (car xs) b) acc (cons (car xs) acc))))))

(def (%set-inter (a : :list) (b : :list)) => :list
  (let lp ((xs a) (acc '()))
    (if (null? xs)
      (reverse acc)
      (lp (cdr xs) (if (%set-member? (car xs) b) (cons (car xs) acc) acc)))))

(def (%set-subset? (a : :list) (b : :list)) => :boolean
  (let lp ((xs a))
    (cond
     ((null? xs) #t)
     ((%set-member? (car xs) b) (lp (cdr xs)))
     (else #f))))

(def (%flatten-union (sets : :list)) => :list
  (let lp ((ss sets) (acc '()))
    (if (null? ss)
      acc
      (let inner ((xs (car ss)) (cur acc))
        (if (null? xs)
          (lp (cdr ss) cur)
          (inner (cdr xs) (if (%set-member? (car xs) cur) cur (cons (car xs) cur))))))))

;;; Exact necessary-and-sufficient decision rule over retained query receipts
;;; (`ContinuationChoiceElimination.lean`: `forced_yes`, `forced_no`,
;;; `ambiguous_witnesses`). Returns `'contradictory | 'forced-no | 'forced-yes | 'ambiguous`.
(def (ascent-decide-from-receipts (universe : :list)
                                  (pos-receipts : :list)
                                  (neg-receipts : :list)
                                  (query-cells : :list))
  => :symbol
  (let* ((neg-u (%flatten-union neg-receipts))
         (u     (%set-diff universe neg-u))
         (pos-u (map (lambda (p) (%set-inter p u)) pos-receipts))
         (bad?  (let lp ((ps pos-u))
                  (cond ((null? ps) #f)
                        ((null? (car ps)) #t)
                        (else (lp (cdr ps)))))))
    (cond
     (bad? 'contradictory)
     ((null? (%set-inter query-cells u))
      (atomic-fxbox-fetch-add! *at-receipt-misses* 1 (memory-order relaxed))
      'forced-no)
     ((let lp ((ps pos-u))
        (cond ((null? ps) #f)
              ((%set-subset? (car ps) query-cells) #t)
              (else (lp (cdr ps)))))
      (atomic-fxbox-fetch-add! *at-receipt-hits* 1 (memory-order relaxed))
      'forced-yes)
     (else
      (atomic-fxbox-fetch-add! *at-receipt-ambig* 1 (memory-order relaxed))
      'ambiguous))))

;;; C9b Adaptive DRed vs Batch `lfp` Crossover (`ArchitecturalGainBounds.lean` Thm 5):
;;; Use incremental DRed over-deletion + re-derivation iff `2 * |A| + c_track < |E|`;
;;; fall back to fresh batch `lfp` on high-churn retractions (`2 * |A| >= |E|`).
(def (ascent-use-dred-incremental? (affected : :fixnum)
                                   (c-track : :fixnum)
                                   (total-edges : :fixnum))
  => :boolean
  (and (fx>= affected 0)
       (fx>= c-track 0)
       (fx> total-edges 0)
       (fx< (fx+ (fx* 2 affected) c-track) total-edges)))

;;; Execute one Lane-B Ascent probe and dispatch algebraic effects
;;; (`'ascent-subgoal-solved` or `'ascent-contradiction`) via the injected handler.
(def (ascent-think-step-with-effects! (spec : ascent-think-spec)
                                      (clause-facts : :list)
                                      (audit-0ulp? : :boolean := #f)
                                      (frontier-closed? : :boolean := #t)
                                      (opaque-frame? : :boolean := #f)
                                      (rewinds-used : :fixnum := 0)
                                      (max-rewinds : :fixnum := 3))
  => ascent-think-verdict
  (let ((v (ascent-deduce-think-state spec clause-facts audit-0ulp?
                                      frontier-closed? opaque-frame?
                                      rewinds-used max-rewinds)))
    (using (vd v :- ascent-think-verdict)
      (cond
       ((eq? vd.action 'short-circuit-think)
        (ascent-think-dispatch-effect! 'ascent-subgoal-solved vd (lambda () v))
        v)
       ((eq? vd.action 'early-rewind-contradiction)
        (ascent-think-dispatch-effect! 'ascent-contradiction vd (lambda () v))
        v)
       (else v)))))
