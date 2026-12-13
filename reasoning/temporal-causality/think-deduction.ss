;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain `Reasoning` / Subdomain `temporal-causality` (ADR-0073 Plane B):
;;; Pure Embedded `:gerbil-ascent` Semi-Naive Datalog `<think>` Deduction &
;;; `ContinuationChoiceElimination.lean` Exact Receipt Choice Elimination
;;; (`reasoning/temporal-causality/think-deduction.ss`).
;;;
;;; Strictly ZERO dependency on `server/` — algebraic effects are injected via
;;; dependency inversion (`set-ascent-think-effect-dispatcher!`).

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/completion-gate
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/contracts/ascent-effect-capability
                 make-ascent-effect-dispatcher-capability
                 register-ascent-effect-dispatcher-capability!
                 unregister-ascent-effect-dispatcher-capability!
                 ascent-effect-cap-dispatch!)
        :gerbil-ascent/program/api
        "./think-risk-semiring.ss")

(export (import: "./think-risk-semiring.ss")
        (struct-out ascent-think-spec)
        (struct-out ascent-think-verdict)
        set-ascent-think-effect-dispatcher!
        ascent-think-dispatch-effect!
        ascent-deduce-think-state
        ascent-certified-projection-mode?
        ascent-short-circuit-net-gain?
        ascent-format-clean-think-close
        ascent-format-role-boundary-update
        ascent-think-post-close-echo-token?
        ascent-think-sanitize-post-close-answer
        ascent-deduce-certified-think-state
        ascent-deduce-conformal-think-state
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
        *at-uncertified-blocks*
        *at-net-negative-blocks*
        *at-echo-tags-suppressed*
        *at-conformal-risk-blocks*
        *at-culprit-rewinds*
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
  final: #t
  id: tao3k/kontinuum#ascent-think-spec)

;; Structured Lane-B deduction verdict:
;;   `action`: `'continue | 'short-circuit-think | 'early-rewind-contradiction
;;              | 'custody-audit-blocked | 'await-frontier-closed | 'rewind-budget-exhausted`
(defstruct ascent-think-verdict
  ((action          : :symbol)
   (solved-goals    : :list)
   (conflicts       : :list)
   (derived-count   : :fixnum)
   (conclusion-text : :string))
  final: #t
  id: tao3k/kontinuum#ascent-think-verdict)

(def *at-probes*                  (make-fx-counter 0))
(def *at-short-circuits*          (make-fx-counter 0))
(def *at-early-rewinds*           (make-fx-counter 0))
(def *at-audit-blocks*            (make-fx-counter 0))
(def *at-frontier-blocks*         (make-fx-counter 0))
(def *at-rewind-budget-exhausted* (make-fx-counter 0))
(def *at-receipt-hits*            (make-fx-counter 0))
(def *at-receipt-misses*          (make-fx-counter 0))
(def *at-receipt-ambig*           (make-fx-counter 0))
(def *at-uncertified-blocks*      (make-fx-counter 0))
(def *at-net-negative-blocks*     (make-fx-counter 0))
(def *at-echo-tags-suppressed*    (make-fx-counter 0))
(def *at-conformal-risk-blocks*   (make-fx-counter 0))
(def *at-culprit-rewinds*         (make-fx-counter 0))

;; Authentic `:clan/poo/mop` wait-free effect dispatcher (`AscentEffectDispatcherCap.`):
;; `(fn tag payload default-thunk)` or `#f` to revert to `DefaultPassthroughAscentEffectDispatcher.`.
(def (set-ascent-think-effect-dispatcher! fn) => :void
  (cond
    ((not fn)
     (unregister-ascent-effect-dispatcher-capability!)
     (void))
    ((procedure? fn)
     (register-ascent-effect-dispatcher-capability!
       (make-ascent-effect-dispatcher-capability 'ascent-think-runtime-effect-dispatcher fn))
     (void))
    (else
     (error "set-ascent-think-effect-dispatcher!: expected #f or procedure" fn))))

(def (ascent-think-dispatch-effect! (tag : :symbol) payload (default-thunk : :procedure))
  (ascent-effect-cap-dispatch! tag payload default-thunk))

(def (reset-ascent-think-deduction-metrics!) => :void
  (fx-counter-set! *at-probes* 0)
  (fx-counter-set! *at-short-circuits* 0)
  (fx-counter-set! *at-early-rewinds* 0)
  (fx-counter-set! *at-audit-blocks* 0)
  (fx-counter-set! *at-frontier-blocks* 0)
  (fx-counter-set! *at-rewind-budget-exhausted* 0)
  (fx-counter-set! *at-receipt-hits* 0)
  (fx-counter-set! *at-receipt-misses* 0)
  (fx-counter-set! *at-receipt-ambig* 0)
  (fx-counter-set! *at-uncertified-blocks* 0)
  (fx-counter-set! *at-net-negative-blocks* 0)
  (fx-counter-set! *at-echo-tags-suppressed* 0)
  (fx-counter-set! *at-conformal-risk-blocks* 0)
  (fx-counter-set! *at-culprit-rewinds* 0)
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

;; Lazily compile the semi-naive Datalog program ONCE per process (acquire/release).
(def %think-datalog-mu (make-completion-fifo-gate 'kont-ascent-think-prog))
(def %think-datalog-prog-box (make-atomic-box #f))

(def (%get-cached-think-datalog-program)
  (or (atomic-box-ref %think-datalog-prog-box (memory-order acquire))
      (with-completion-fifo-gate %think-datalog-mu
        (or (atomic-box-ref %think-datalog-prog-box (memory-order acquire))
            (let ((p (%make-think-datalog-program)))
              (atomic-box-set! %think-datalog-prog-box p (memory-order release))
              p)))))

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
  (fx-counter-add! *at-probes* 1)
  (if audit-0ulp?
    (begin
      (fx-counter-add! *at-audit-blocks* 1)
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
                  (fx-counter-add! *at-rewind-budget-exhausted* 1)
                  (make-ascent-think-verdict 'rewind-budget-exhausted solved conflicts dcnt ""))
                (begin
                  (fx-counter-add! *at-early-rewinds* 1)
                  (make-ascent-think-verdict 'early-rewind-contradiction solved conflicts dcnt ""))))
             ((and (pair? sp.goals) (fx>= (length solved) (length sp.goals)))
              (if (and (pair? sp.contradictions) (or (not frontier-closed?) opaque-frame?))
                (begin
                  (fx-counter-add! *at-frontier-blocks* 1)
                  (make-ascent-think-verdict 'await-frontier-closed solved '() dcnt ""))
                (begin
                  (fx-counter-add! *at-short-circuits* 1)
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
      (fx-counter-add! *at-receipt-misses* 1)
      'forced-no)
     ((let lp ((ps pos-u))
        (cond ((null? ps) #f)
              ((%set-subset? (car ps) query-cells) #t)
              (else (lp (cdr ps)))))
      (fx-counter-add! *at-receipt-hits* 1)
      'forced-yes)
     (else
      (fx-counter-add! *at-receipt-ambig* 1)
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

(def (ascent-certified-projection-mode? m) => :boolean
  (and (symbol? m)
       (or (eq? m 'dfa-constrained)
           (eq? m 'decision-head)
           (eq? m 'tool-boundary))))

(def (ascent-short-circuit-net-gain? (est-remaining : :fixnum)
                                     (inject-cost : :fixnum)
                                     (answer-overhead : :fixnum)) => :boolean
  (fx> est-remaining (fx+ inject-cost answer-overhead)))

;; M14: Clean `</think>\n\n` closure eliminating prose echo after forced short-circuit.
(def (ascent-format-clean-think-close) => :string
  "</think>\n\n")

;; M14: ChatML Role-Boundary formatter for bi-temporal external world updates.
;; Strictly rejects `'raw-in-think` framing fail-closed (returns `#f`).
(def (ascent-format-role-boundary-update (frame : :symbol)
                                         (update-text : :string)
                                         (open-think-after? : :boolean := #f))
  (if (not (eq? frame 'chatml-role-boundary))
    #f
    (string-append
      "</think><|im_end|>\n<|im_start|>user\n"
      update-text
      "<|im_end|>\n<|im_start|>assistant\n"
      (if open-think-after? "<think>\n" "<think>\n\n</think>\n\n"))))

;; M19: Post-Close `</think>` De-Echo Hygiene — detects an echoed `</think>`
;; token after the thinking phase has already closed (naturally, via certified
;; decision_head collapse, or via thinking-max-tokens forced budget closure).
(def (%strip-outer-ws (s : :string)) => :string
  (let* ((n (string-length s))
         (ws? (lambda (c) (or (char=? c #\space) (char=? c #\newline)
                              (char=? c #\return) (char=? c #\tab))))
         (i (let lp ((k 0)) (if (and (fx< k n) (ws? (string-ref s k))) (lp (fx+ k 1)) k)))
         (j (let lp ((k n)) (if (and (fx> k i) (ws? (string-ref s (fx- k 1)))) (lp (fx- k 1)) k))))
    (substring s i j)))

(def (ascent-think-post-close-echo-token? (think-closed? : :boolean)
                                          (tok-id : :fixnum)
                                          (think-end-id : :fixnum)
                                          (piece-str : :string := ""))
  => :boolean
  (if (and think-closed?
           (or (and (fx>= think-end-id 0) (fx= tok-id think-end-id))
               (string=? (%strip-outer-ws piece-str) "</think>")))
    (begin
      (fx-counter-add! *at-echo-tags-suppressed* 1)
      #t)
    #f))

;; M19: Strip any stray `</think>` echo tags cleanly from post-close answer text
;; before SSE streaming or M16 durable milestone sealing.
(def (ascent-think-sanitize-post-close-answer (text : :string)) => :string
  (let* ((tag "</think>")
         (tlen (string-length tag))
         (n (string-length text)))
    (let lp ((i 0) (chunks '()))
      (let ((pos (let find ((k i))
                   (cond
                     ((fx> (fx+ k tlen) n) #f)
                     ((string=? (substring text k (fx+ k tlen)) tag) k)
                     (else (find (fx+ k 1)))))))
        (if pos
          (begin
            (fx-counter-add! *at-echo-tags-suppressed* 1)
            (lp (fx+ pos tlen) (cons (substring text i pos) chunks)))
          (%strip-outer-ws
            (apply string-append (reverse (cons (substring text i n) chunks)))))))))

;; M13 + M14: Certified `<think>` deduction wrapper enforcing:
;;   1. Certified fact-projection mode (`dfa-constrained | decision-head | tool-boundary`),
;;   2. Strict net-gain short-circuit gating (`est-remaining > inject-cost + answer-overhead`),
;;   3. Clean `</think>\n\n` closure token without verbose `[Ascent verified: ...]` echo.
(def (ascent-deduce-certified-think-state (spec : ascent-think-spec)
                                          (clause-facts : :list)
                                          (projection-mode : :symbol)
                                          (est-remaining : :fixnum)
                                          (inject-cost : :fixnum)
                                          (answer-overhead : :fixnum)
                                          (audit-0ulp? : :boolean := #f)
                                          (frontier-closed? : :boolean := #t)
                                          (opaque-frame? : :boolean := #f)
                                          (rewinds-used : :fixnum := 0)
                                          (max-rewinds : :fixnum := 3))
  => ascent-think-verdict
  (if (not (ascent-certified-projection-mode? projection-mode))
    (begin
      (fx-counter-add! *at-uncertified-blocks* 1)
      (make-ascent-think-verdict 'uncertified-projection-blocked '() '() 0 ""))
    (let ((vd (ascent-deduce-think-state spec clause-facts audit-0ulp?
                                         frontier-closed? opaque-frame?
                                         rewinds-used max-rewinds)))
      (using (v vd :- ascent-think-verdict)
        (if (eq? v.action 'short-circuit-think)
          (if (ascent-short-circuit-net-gain? est-remaining inject-cost answer-overhead)
            (make-ascent-think-verdict
              'short-circuit-think v.solved-goals v.conflicts v.derived-count
              (ascent-format-clean-think-close))
            (begin
              (fx-counter-add! *at-net-negative-blocks* 1)
              (make-ascent-think-verdict
                'net-negative-short-circuit-blocked v.solved-goals v.conflicts v.derived-count "")))
          vd)))))

;; RFC-0004 Axiom III+: Conformal Risk Semiring + Open-World `CompletenessWitness` + Culprit Rewind Gate.
;; Returns `(values ascent-think-verdict ascent-conformal-report)`.
(def (ascent-deduce-conformal-think-state
       (spec : ascent-think-spec)
       (clause-facts : :list)
       (projection-mode : :symbol)
       (est-remaining : :fixnum)
       (inject-cost : :fixnum)
       (answer-overhead : :fixnum)
       lineage-epoch:        (lineage-epoch : :fixnum := 1)
       tau-cert-milli:       (tau-cert-milli : :integer := +ascent-tau-cert-default-milli+)
       completeness-witness?: (completeness-witness? : :boolean := #t)
       omit-risk-milli:      (omit-risk-milli : :integer := 280)
       audit-0ulp?:          (audit-0ulp? : :boolean := #f)
       frontier-closed?:     (frontier-closed? : :boolean := #t)
       opaque-frame?:        (opaque-frame? : :boolean := #f)
       rewinds-used:         (rewinds-used : :fixnum := 0)
       max-rewinds:          (max-rewinds : :fixnum := 3))
  (fx-counter-add! *at-probes* 1)
  (cond
   (audit-0ulp?
    (fx-counter-add! *at-audit-blocks* 1)
    (values (make-ascent-think-verdict 'custody-audit-blocked '() '() 0 "")
            (make-ascent-conformal-report #f #f +ascent-risk-top32+ 0 0 0 '() '())))
   ((not (ascent-certified-projection-mode? projection-mode))
    (fx-counter-add! *at-uncertified-blocks* 1)
    (values (make-ascent-think-verdict 'uncertified-projection-blocked '() '() 0 "")
            (make-ascent-conformal-report #f #f +ascent-risk-top32+ 0 0 0 '() '())))
   (else
    (using (sp spec :- ascent-think-spec)
      (let ((rep (ascent-evaluate-conformal-semiring
                   sp.known-facts clause-facts sp.implications sp.contradictions sp.goals
                   lineage-epoch: lineage-epoch
                   tau-cert-milli: tau-cert-milli
                   frontier-closed?: frontier-closed?
                   opaque-frame?: opaque-frame?
                   completeness-witness?: completeness-witness?
                   omit-risk-milli: omit-risk-milli)))
        (using (r rep :- ascent-conformal-report)
          (let ((dcnt (length r.solved-goals)))
            (cond
             (r.unsat?
              (if (fx>= rewinds-used max-rewinds)
                (begin
                  (fx-counter-add! *at-rewind-budget-exhausted* 1)
                  (values (make-ascent-think-verdict 'rewind-budget-exhausted r.solved-goals r.conflicts dcnt "")
                          rep))
                (begin
                  (fx-counter-add! *at-early-rewinds* 1)
                  (fx-counter-add! *at-culprit-rewinds* 1)
                  (values (make-ascent-think-verdict 'early-rewind-contradiction r.solved-goals r.conflicts dcnt "")
                          rep))))
             ((and (pair? sp.goals) (fx>= (length r.solved-goals) (length sp.goals)))
              (cond
               ((and (pair? sp.contradictions) (or (not frontier-closed?) opaque-frame?))
                (fx-counter-add! *at-frontier-blocks* 1)
                (values (make-ascent-think-verdict 'await-frontier-closed r.solved-goals '() dcnt "") rep))
               ((> r.total-risk-milli tau-cert-milli)
                (fx-counter-add! *at-conformal-risk-blocks* 1)
                (values (make-ascent-think-verdict 'conformal-risk-exceeded r.solved-goals '() dcnt "") rep))
               ((not (ascent-short-circuit-net-gain? est-remaining inject-cost answer-overhead))
                (fx-counter-add! *at-net-negative-blocks* 1)
                (values (make-ascent-think-verdict 'net-negative-short-circuit-blocked r.solved-goals '() dcnt "") rep))
               (else
                (fx-counter-add! *at-short-circuits* 1)
                (values (make-ascent-think-verdict 'short-circuit-think r.solved-goals '() dcnt
                                                   (ascent-format-clean-think-close))
                        rep))))
             (else
              (values (make-ascent-think-verdict 'continue r.solved-goals '() dcnt "") rep))))))))))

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
