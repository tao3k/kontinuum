;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Declarative `def-tile-crucible` & `Std.Testing` Integration Macros
;;; (`kernel/tile-crucible/macros.ss`).
;;;
;;; Provides 100% hygienic `defsyntax` / `syntax-case` declarative macros:
;;;   - `def-tile-crucible`: compiles a clean multi-axis operator & formal-CAS
;;;     specification into a composable POO prototype inheriting
;;;     `TileCrucibleSpecBase.` (child crucibles may inherit & refine parent
;;;     crucibles natively!).
;;;   - `check-tile-crucible!`: inline `:std/test` assertion helper verifying
;;;     formal gate admission, `0-ULP` invariants, and Pareto frontier coverage.
;;;   - `define-tile-crucible-test-suite`: expands one or more crucible specs
;;;     directly into a `:std/test` `test-suite` via `Std.Testing`'s
;;;     `verify-spec-in-test-suite!`.

(import :std/test
        (only-in :clan/poo/object .def .@ .call)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/testing/objects
                 verify-spec-in-test-suite!)
        "./formal-cas.ss"
        "./crucible.ss")

(export
  def-tile-crucible
  check-tile-crucible!
  define-tile-crucible-test-suite)

(begin-syntax
  (def (normalize-bracket-list-stx stx)
    (syntax-case stx (@list quote)
      ((@list x ...) #'(list x ...))
      ((quote datum) #'(quote datum))
      ((x ...)       #'(list x ...))
      (expr          #'expr)))

  (def (parse-formal-subclauses stx clauses)
    (let lp ((rest clauses) (acc '()))
      (if (null? rest)
        (apply append (reverse acc))
        (syntax-case (car rest) ()
          ((head val-stx)
           (identifier? #'head)
           (case (syntax-e #'head)
             ((units)
              (with-syntax ((ul (normalize-bracket-list-stx #'val-stx)))
                (lp (cdr rest) (cons (list #'formal-units: #'ul) acc))))
             ((policy)
              (lp (cdr rest) (cons (list #'formal-policy: #'val-stx) acc)))
             ((cas-l1)
              (lp (cdr rest) (cons (list #'formal-l1-store: #'val-stx) acc)))
             ((cas-l2)
              (lp (cdr rest) (cons (list #'formal-cas-dir: #'val-stx) acc)))
             (else
              (raise-syntax-error 'def-tile-crucible
                                  "invalid formal-funflow subclause"
                                  stx (car rest)))))
          (_ (raise-syntax-error 'def-tile-crucible
                                 "invalid formal-funflow subclause"
                                 stx (car rest)))))))

  (def (parse-axes-subclauses stx clauses)
    (let lp ((rest clauses) (acc '()))
      (if (null? rest)
        (apply append (reverse acc))
        (syntax-case (car rest) ()
          ((head val-stx)
           (identifier? #'head)
           (case (syntax-e #'head)
             ((precision)
              (with-syntax ((pl (normalize-bracket-list-stx #'val-stx)))
                (lp (cdr rest) (cons (list #'precisions: #'pl) acc))))
             ((prologue)
              (with-syntax ((prl (normalize-bracket-list-stx #'val-stx)))
                (lp (cdr rest) (cons (list #'prologues: #'prl) acc))))
             ((quant)
              (with-syntax ((ql (normalize-bracket-list-stx #'val-stx)))
                (lp (cdr rest) (cons (list #'quants: #'ql) acc))))
             ((schedule)
              (with-syntax ((scl (normalize-bracket-list-stx #'val-stx)))
                (lp (cdr rest) (cons (list #'schedules: #'scl) acc))))
             ((epilogue)
              (with-syntax ((epl (normalize-bracket-list-stx #'val-stx)))
                (lp (cdr rest) (cons (list #'epilogues: #'epl) acc))))
             ((skeleton)
              (with-syntax ((skl (normalize-bracket-list-stx #'val-stx)))
                (lp (cdr rest) (cons (list #'skeletons: #'skl) acc))))
             ((transforms)
              (lp (cdr rest) (cons (list #'transforms: #'val-stx) acc)))
             (else
              (raise-syntax-error 'def-tile-crucible
                                  "invalid axes subclause"
                                  stx (car rest)))))
          (_ (raise-syntax-error 'def-tile-crucible
                                 "invalid axes subclause"
                                 stx (car rest)))))))

  (def (parse-workload-subclauses stx clauses)
    (let lp ((rest clauses) (acc '()))
      (if (null? rest)
        (apply append (reverse acc))
        (syntax-case (car rest) ()
          ((head val-stx)
           (identifier? #'head)
           (case (syntax-e #'head)
             ((shapes)
              (lp (cdr rest) (cons (list #'shapes: #'val-stx) acc)))
             ((batches)
              (lp (cdr rest) (cons (list #'batches: #'val-stx) acc)))
             ((cache-regime)
              (lp (cdr rest) (cons (list #'cache-regime: #'val-stx) acc)))
             ((measure-us-fn)
              (lp (cdr rest) (cons (list #'measure-us-fn: #'val-stx) acc)))
             ((calibration)
              (lp (cdr rest) (cons (list #'calibration: #'val-stx) acc)))
             (else
              (raise-syntax-error 'def-tile-crucible
                                  "invalid workload subclause"
                                  stx (car rest)))))
          (_ (raise-syntax-error 'def-tile-crucible
                                 "invalid workload subclause"
                                 stx (car rest)))))))

  (def (parse-invariants-subclauses stx clauses)
    (let lp ((rest clauses) (acc '()))
      (if (null? rest)
        (apply append (reverse acc))
        (syntax-case (car rest) ()
          ((head val-stx)
           (identifier? #'head)
           (case (syntax-e #'head)
             ((dps-canary-guard?)
              (lp (cdr rest) (cons (list #'check-canary?: #'val-stx) acc)))
             ((five-backend-bijection?)
              (lp (cdr rest) (cons (list #'check-5-backends?: #'val-stx) acc)))
             ((fp64-batch-invariance?)
              (lp (cdr rest) (cons (list #'check-oracle?: #'val-stx) acc)))
             ((cow-fusion-safe?)
              (lp (cdr rest) (cons (list #'check-cow-guard?: #'val-stx) acc)))
             ((cas-l1)
              (lp (cdr rest) (cons (list #'invariant-l1-store: #'val-stx) acc)))
             (else
              (raise-syntax-error 'def-tile-crucible
                                  "invalid invariants subclause"
                                  stx (car rest)))))
          (_ (raise-syntax-error 'def-tile-crucible
                                 "invalid invariants subclause"
                                 stx (car rest)))))))

  (def (take-until-keyword rest)
    (let lp ((xs rest) (sub '()))
      (if (or (null? xs) (stx-keyword? (car xs)))
        (values (reverse sub) xs)
        (lp (cdr xs) (cons (car xs) sub)))))

  (def (parse-crucible-clauses stx clauses)
    (let lp ((rest clauses) (acc '()))
      (if (null? rest)
        (apply append (reverse acc))
        (let ((hd (car rest)))
          (if (stx-keyword? hd)
            (let ((kw (syntax-e hd)))
              (case kw
                ((hardware:)
                 (if (null? (cdr rest))
                   (raise-syntax-error 'def-tile-crucible "missing hardware: expression" stx hd)
                   (lp (cddr rest) (cons (list #'hardware: (cadr rest)) acc))))
                ((json-specs:)
                 (if (null? (cdr rest))
                   (raise-syntax-error 'def-tile-crucible "missing json-specs: expression" stx hd)
                   (lp (cddr rest) (cons (list #'json-specs: (cadr rest)) acc))))
                ((formal-funflow:)
                 (let-values (((subs tail) (take-until-keyword (cdr rest))))
                   (lp tail (cons (parse-formal-subclauses stx subs) acc))))
                ((axes:)
                 (let-values (((subs tail) (take-until-keyword (cdr rest))))
                   (lp tail (cons (parse-axes-subclauses stx subs) acc))))
                ((workload:)
                 (let-values (((subs tail) (take-until-keyword (cdr rest))))
                   (lp tail (cons (parse-workload-subclauses stx subs) acc))))
                ((invariants:)
                 (let-values (((subs tail) (take-until-keyword (cdr rest))))
                   (lp tail (cons (parse-invariants-subclauses stx subs) acc))))
                (else
                 (raise-syntax-error 'def-tile-crucible
                                     "invalid top-level crucible keyword clause"
                                     stx hd))))
            (syntax-case hd ()
              ((kw-head sub ...)
               (stx-keyword? #'kw-head)
               (case (syntax-e #'kw-head)
                 ((hardware:)
                  (lp (cdr rest) (cons (cons #'hardware: (syntax->list #'(sub ...))) acc)))
                 ((json-specs:)
                  (lp (cdr rest) (cons (cons #'json-specs: (syntax->list #'(sub ...))) acc)))
                 ((formal-funflow:)
                  (lp (cdr rest)
                      (cons (parse-formal-subclauses stx (syntax->list #'(sub ...))) acc)))
                 ((axes:)
                  (lp (cdr rest)
                      (cons (parse-axes-subclauses stx (syntax->list #'(sub ...))) acc)))
                 ((workload:)
                  (lp (cdr rest)
                      (cons (parse-workload-subclauses stx (syntax->list #'(sub ...))) acc)))
                 ((invariants:)
                  (lp (cdr rest)
                      (cons (parse-invariants-subclauses stx (syntax->list #'(sub ...))) acc)))
                 (else
                  (raise-syntax-error 'def-tile-crucible
                                      "invalid top-level crucible clause"
                                      stx hd))))
              (_ (raise-syntax-error 'def-tile-crucible
                                     "invalid top-level crucible clause"
                                     stx hd)))))))))

(defsyntax (def-tile-crucible stx)
  (syntax-case stx (@list)
    ;; Form 1: Explicit parent crucible prototypes `(def-tile-crucible Name. [Parent. ...] clause ...)`
    ((_ name (@list sup ...) clause ...)
     (identifier? #'name)
     (with-syntax ((cid (syntax-e #'name))
                   ((slot-kv ...) (parse-crucible-clauses stx (syntax->list #'(clause ...)))))
       #'(.def (name self [sup ... TileCrucibleSpecBase.])
           crucible-id: (quote cid)
           slot-kv ...)))
    ;; Form 2: Default base `(def-tile-crucible Name. clause ...)`
    ((_ name clause ...)
     (identifier? #'name)
     (with-syntax ((cid (syntax-e #'name))
                   ((slot-kv ...) (parse-crucible-clauses stx (syntax->list #'(clause ...)))))
       #'(.def (name self [TileCrucibleSpecBase.])
           crucible-id: (quote cid)
           slot-kv ...)))))

(defsyntax (check-tile-crucible! stx)
  (syntax-case stx ()
    ((_ cspec-expr)
     #'(let ((rep (.call cspec-expr .run!)))
         (check (element? TileCrucibleReportContract rep) => #t)
         (check (.@ rep admitted?) => #t)
         (check (.@ (.@ rep formal-gate) admitted?) => #t)
         (check (.@ rep all-invariants-ok?) => #t)
         (check (> (.@ rep trials-executed) 0) => #t)
         (check (pair? (.@ rep pareto-winners)) => #t)
         rep))))

(defsyntax (define-tile-crucible-test-suite stx)
  (syntax-case stx ()
    ((_ suite-name title cspec ...)
     (identifier? #'suite-name)
     #'(def suite-name
         (test-suite title
           (verify-spec-in-test-suite! (crucible->algorithm-verification-spec cspec)) ...)))))
