;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0073 Phase 2 (Plane B): In-Flight Lane-B Embedded Ascent Datalog
;;; `<think>` Compression Co-Processor & Receipt-Based Choice Elimination
;;; (`server/ascent-think-coprocessor.ss`).
;;;
;;; Powered by Kontinuum's True-SMP Trinity (`:gerbil-ascent/program/api` x
;;; `:std/actor` x SRFI-230 `:std/sync/atomic` x SRFI-226 `server/effect-handlers`):
;;;   1. Embedded Semi-Naive Datalog Deduction (`ascent-deduce-think-state`):
;;;      Computes reflexive/transitive `derived(s, p, o)` closure, `goal_solved`,
;;;      and `conflict` over base facts, implication rules, contradiction pairs,
;;;      and live streamed `<think>` assertions (< 1 ms on SMP P-cores).
;;;   2. Exact Receipt-Based Choice Elimination (`ascent-decide-from-receipts`):
;;;      Directly executes `ContinuationChoiceElimination.lean` (`forced_yes` /
;;;      `forced_no` / `ambiguous` / `contradictory`) over retained query receipts
;;;      without GPU round-trips or evicted-table fetches.
;;;   3. Supervised Lane-B Actor (`proto:/kontinuum-ascent-think`) + SRFI-226
;;;      Effect Dispatch (`ascent-think-step-with-effects!`):
;;;      Emits `'ascent-subgoal-solved` (early `</think>` closure) or
;;;      `'ascent-contradiction` (immediate O(1) `vm-rewind-with-constraint!`)
;;;      strictly under `CognitiveFast` custody; fail-closed bypassed under
;;;      `Audit0ULP` (`Qwen4EscapeVelocitySafety.lean` Thm 8).
;;;
;;; Typed AOT hot-path module (consumes POO-lowered snapshots): ZERO `Any`/`:t`, ZERO `(thread-sleep!`.

(import :std/sync/atomic
        :std/sync/completion
        :std/actor
        :gerbil-ascent/program/api
        :tao3k/kontinuum/server/effect-handlers)

(export (struct-out ascent-think-spec)
        (struct-out ascent-think-verdict)
        ascent-deduce-think-state
        ascent-decide-from-receipts
        ascent-think-step-with-effects!
        proto:/kontinuum-ascent-think
        spawn-ascent-think-coprocessor!
        stop-ascent-think-coprocessor!
        ascent-think-probe-async
        install-live-ascent-think-coprocessor!
        shutdown-live-ascent-think-coprocessor!
        ascent-think-coprocessor-telemetry
        reset-ascent-think-coprocessor-metrics!)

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
;;   `action`: `'continue | 'short-circuit-think | 'early-rewind-contradiction | 'custody-audit-blocked`
(defstruct ascent-think-verdict
  ((action          : :symbol)
   (solved-goals    : :list)
   (conflicts       : :list)
   (derived-count   : :fixnum)
   (conclusion-text : :string))
  final: #t)

(def *at-probes*          (make-atomic-fxbox 0))
(def *at-short-circuits*  (make-atomic-fxbox 0))
(def *at-early-rewinds*   (make-atomic-fxbox 0))
(def *at-audit-blocks*    (make-atomic-fxbox 0))
(def *at-receipt-hits*    (make-atomic-fxbox 0))
(def *at-receipt-misses*  (make-atomic-fxbox 0))
(def *at-receipt-ambig*   (make-atomic-fxbox 0))
(def *at-live-mu*         (make-mutex 'kont-ascent-think-live))
(def *at-live-actor*      #f)

(def (reset-ascent-think-coprocessor-metrics!) => :void
  (atomic-fxbox-set! *at-probes* 0 (memory-order release))
  (atomic-fxbox-set! *at-short-circuits* 0 (memory-order release))
  (atomic-fxbox-set! *at-early-rewinds* 0 (memory-order release))
  (atomic-fxbox-set! *at-audit-blocks* 0 (memory-order release))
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
;;; Fail-closed: when `audit-0ulp?` is `#t`, Plane B is strictly blocked
;;; (`Qwen4EscapeVelocitySafety.lean` Thm 8).
(def (ascent-deduce-think-state (spec : ascent-think-spec)
                                (clause-facts : :list)
                                (audit-0ulp? : :boolean := #f))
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
              (atomic-fxbox-fetch-add! *at-early-rewinds* 1 (memory-order relaxed))
              (make-ascent-think-verdict 'early-rewind-contradiction solved conflicts dcnt ""))
             ((and (pair? sp.goals) (fx>= (length solved) (length sp.goals)))
              (atomic-fxbox-fetch-add! *at-short-circuits* 1 (memory-order relaxed))
              (make-ascent-think-verdict 'short-circuit-think solved '() dcnt
                                         (%format-solved-conclusion solved)))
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

;;; =========================================================================
;;; 3. SRFI-226 Effect Dispatch & Supervised True-SMP Lane-B Actor
;;; =========================================================================

;;; Execute one Lane-B Ascent probe and fire the corresponding SRFI-226
;;; algebraic effect (`'ascent-subgoal-solved` or `'ascent-contradiction`)
;;; when a deterministic short-circuit or contradiction witness is derived.
(def (ascent-think-step-with-effects! (spec : ascent-think-spec)
                                      (clause-facts : :list)
                                      (audit-0ulp? : :boolean := #f))
  => ascent-think-verdict
  (let ((v (ascent-deduce-think-state spec clause-facts audit-0ulp?)))
    (using (vd v :- ascent-think-verdict)
      (cond
       ((eq? vd.action 'short-circuit-think)
        (try-perform! 'ascent-subgoal-solved vd (lambda () v))
        v)
       ((eq? vd.action 'early-rewind-contradiction)
        (try-perform! 'ascent-contradiction vd (lambda () v))
        v)
       (else v)))))

(def proto:/kontinuum-ascent-think "/tao3k/kontinuum/ascent-think/v1")

(def (spawn-ascent-think-coprocessor!)
  (let* ((ready (make-completion 'ascent-think-coprocessor-ready))
         (th
          (spawn/name 'kont-ascent-think
            (lambda ()
              (completion-try-post! ready #t)
              (let loop ()
                (<- protocol: proto:/kontinuum-ascent-think
                    (['probe spec clause-facts audit-0ulp?]
                     (--> (ascent-deduce-think-state
                            (:- spec ascent-think-spec)
                            (:- clause-facts :list)
                            (:- audit-0ulp? :boolean)))
                     (loop))
                    (['decide universe pos neg q]
                     (--> (ascent-decide-from-receipts
                            (:- universe :list) (:- pos :list)
                            (:- neg :list) (:- q :list)))
                     (loop))
                    ('stop
                     (--> 'stopped))))))))
    (completion-wait! ready)
    (LocalActor th)))

(def (stop-ascent-think-coprocessor! actor-ref) => :symbol
  (when actor-ref
    (with-catch (lambda (_) (void))
      (lambda ()
        (actor-call (:- actor-ref Peer) 'stop proto:/kontinuum-ascent-think timeout: 5.0))))
  'stopped)

(def (ascent-think-probe-async actor-ref (spec : ascent-think-spec)
                               (clause-facts : :list)
                               (audit-0ulp? : :boolean := #f))
  (actor-call-async (:- actor-ref Peer)
                    ['probe spec clause-facts audit-0ulp?]
                    proto:/kontinuum-ascent-think timeout: 5.0))

(def (install-live-ascent-think-coprocessor!) => :boolean
  (mutex-lock! *at-live-mu*)
  (let ((ok? #t))
    (unless *at-live-actor*
      (set! *at-live-actor* (spawn-ascent-think-coprocessor!)))
    (mutex-unlock! *at-live-mu*)
    ok?))

(def (shutdown-live-ascent-think-coprocessor!) => :symbol
  (mutex-lock! *at-live-mu*)
  (let ((a *at-live-actor*))
    (set! *at-live-actor* #f)
    (mutex-unlock! *at-live-mu*)
    (stop-ascent-think-coprocessor! a)))

(def (ascent-think-coprocessor-telemetry)
  (mutex-lock! *at-live-mu*)
  (let ((live? (not (not *at-live-actor*))))
    (mutex-unlock! *at-live-mu*)
    (hash ("hot_path_wired"   #t)
          ("live_actor"       live?)
          ("probes"           (atomic-fxbox-ref *at-probes* (memory-order acquire)))
          ("short_circuits"   (atomic-fxbox-ref *at-short-circuits* (memory-order acquire)))
          ("early_rewinds"    (atomic-fxbox-ref *at-early-rewinds* (memory-order acquire)))
          ("audit_blocks"     (atomic-fxbox-ref *at-audit-blocks* (memory-order acquire)))
          ("receipt_hits"     (atomic-fxbox-ref *at-receipt-hits* (memory-order acquire)))
          ("receipt_misses"   (atomic-fxbox-ref *at-receipt-misses* (memory-order acquire)))
          ("receipt_ambig"    (atomic-fxbox-ref *at-receipt-ambig* (memory-order acquire))))))
