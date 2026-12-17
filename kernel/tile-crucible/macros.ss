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
  define-tile-crucible-test-suite
  tile-crucible-top-clause-known?
  tile-crucible-subclause->slot
  tile-crucible-section-subclause-count
  tile-crucible-clause-spec-valid?
  tile-crucible-macros-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(begin-syntax
  ;; Compile-time O(1) eq? LUTs: (slot-keyword . bracket-list?)
  (def (%make-subclause-lut entries)
    (let ((t (make-hash-table-eq)))
      (for-each (lambda (e) (hash-put! t (car e) (cdr e))) entries)
      t))

  (def %formal-subclause-lut
    (%make-subclause-lut
      `((units  . ,(cons #'formal-units: #t))
        (policy . ,(cons #'formal-policy: #f))
        (cas-l1 . ,(cons #'formal-l1-store: #f))
        (cas-l2 . ,(cons #'formal-cas-dir: #f)))))

  (def %axes-subclause-lut
    (%make-subclause-lut
      `((precision  . ,(cons #'precisions: #t))
        (prologue   . ,(cons #'prologues: #t))
        (quant      . ,(cons #'quants: #t))
        (schedule   . ,(cons #'schedules: #t))
        (epilogue   . ,(cons #'epilogues: #t))
        (skeleton   . ,(cons #'skeletons: #t))
        (transforms . ,(cons #'transforms: #f)))))

  (def %workload-subclause-lut
    (%make-subclause-lut
      `((shapes        . ,(cons #'shapes: #f))
        (batches       . ,(cons #'batches: #f))
        (cache-regime  . ,(cons #'cache-regime: #f))
        (measure-us-fn . ,(cons #'measure-us-fn: #f))
        (calibration   . ,(cons #'calibration: #f)))))

  (def %invariants-subclause-lut
    (%make-subclause-lut
      `((dps-canary-guard?       . ,(cons #'check-canary?: #f))
        (five-backend-bijection? . ,(cons #'check-5-backends?: #f))
        (fp64-batch-invariance?  . ,(cons #'check-oracle?: #f))
        (cow-fusion-safe?        . ,(cons #'check-cow-guard?: #f))
        (cas-l1                  . ,(cons #'invariant-l1-store: #f)))))

  (def (normalize-bracket-list-stx stx)
    (syntax-case stx (@list quote)
      ((@list x ...) #'(list x ...))
      ((quote datum) #'(quote datum))
      ((x ...)       #'(list x ...))
      (expr          #'expr)))

  ;; Single-pass O(1)-LUT subclause parser with strict duplicate rejection and zero `apply append`.
  (def (parse-subclauses-with-lut stx clauses lut section-label acc)
    (let ((seen (make-hash-table-eq)))
      (let lp ((rest clauses) (out acc))
        (if (null? rest)
          out
          (syntax-case (car rest) ()
            ((head val-stx)
             (identifier? #'head)
             (let* ((sym  (syntax-e #'head))
                    (spec (hash-get lut sym)))
               (cond
                ((not spec)
                 (raise-syntax-error 'def-tile-crucible
                                     (string-append "invalid " section-label " subclause")
                                     stx (car rest)))
                ((hash-key? seen sym)
                 (raise-syntax-error 'def-tile-crucible
                                     (string-append "duplicate " section-label " subclause")
                                     stx (car rest)))
                (else
                 (hash-put! seen sym #t)
                 (let ((slot-stx (car spec))
                       (val      (if (cdr spec)
                                   (normalize-bracket-list-stx #'val-stx)
                                   #'val-stx)))
                   (lp (cdr rest) (cons val (cons slot-stx out))))))))
            (_ (raise-syntax-error 'def-tile-crucible
                                   (string-append "invalid " section-label " subclause")
                                   stx (car rest))))))))

  (def (take-until-keyword rest)
    (let lp ((xs rest) (sub '()))
      (if (or (null? xs) (stx-keyword? (car xs)))
        (values (reverse sub) xs)
        (lp (cdr xs) (cons (car xs) sub)))))

  (def (record-top-section! seen stx kw form)
    (when (hash-key? seen kw)
      (raise-syntax-error 'def-tile-crucible "duplicate top-level crucible section" stx form))
    (hash-put! seen kw #t))

  (def (parse-crucible-clauses stx clauses)
    (let ((seen-top (make-hash-table-eq)))
      (let lp ((rest clauses) (acc '()))
        (if (null? rest)
          (reverse acc)
          (let ((hd (car rest)))
            (if (stx-keyword? hd)
              (let ((kw (syntax-e hd)))
                (record-top-section! seen-top stx kw hd)
                (case kw
                  ((hardware:)
                   (if (null? (cdr rest))
                     (raise-syntax-error 'def-tile-crucible "missing hardware: expression" stx hd)
                     (lp (cddr rest) (cons (cadr rest) (cons #'hardware: acc)))))
                  ((json-specs:)
                   (if (null? (cdr rest))
                     (raise-syntax-error 'def-tile-crucible "missing json-specs: expression" stx hd)
                     (lp (cddr rest) (cons (cadr rest) (cons #'json-specs: acc)))))
                  ((formal-funflow:)
                   (let-values (((subs tail) (take-until-keyword (cdr rest))))
                     (lp tail (parse-subclauses-with-lut stx subs %formal-subclause-lut "formal-funflow" acc))))
                  ((axes:)
                   (let-values (((subs tail) (take-until-keyword (cdr rest))))
                     (lp tail (parse-subclauses-with-lut stx subs %axes-subclause-lut "axes" acc))))
                  ((workload:)
                   (let-values (((subs tail) (take-until-keyword (cdr rest))))
                     (lp tail (parse-subclauses-with-lut stx subs %workload-subclause-lut "workload" acc))))
                  ((invariants:)
                   (let-values (((subs tail) (take-until-keyword (cdr rest))))
                     (lp tail (parse-subclauses-with-lut stx subs %invariants-subclause-lut "invariants" acc))))
                  (else
                   (raise-syntax-error 'def-tile-crucible
                                       "invalid top-level crucible keyword clause"
                                       stx hd))))
              (syntax-case hd ()
                ((kw-head sub ...)
                 (stx-keyword? #'kw-head)
                 (let ((kw   (syntax-e #'kw-head))
                       (subs (syntax->list #'(sub ...))))
                   (record-top-section! seen-top stx kw hd)
                   (case kw
                     ((hardware:)
                      (if (fx= (length subs) 1)
                        (lp (cdr rest) (cons (car subs) (cons #'hardware: acc)))
                        (raise-syntax-error 'def-tile-crucible "hardware: requires exactly one expression" stx hd)))
                     ((json-specs:)
                      (if (fx= (length subs) 1)
                        (lp (cdr rest) (cons (car subs) (cons #'json-specs: acc)))
                        (raise-syntax-error 'def-tile-crucible "json-specs: requires exactly one expression" stx hd)))
                     ((formal-funflow:)
                      (lp (cdr rest)
                          (parse-subclauses-with-lut stx subs %formal-subclause-lut "formal-funflow" acc)))
                     ((axes:)
                      (lp (cdr rest)
                          (parse-subclauses-with-lut stx subs %axes-subclause-lut "axes" acc)))
                     ((workload:)
                      (lp (cdr rest)
                          (parse-subclauses-with-lut stx subs %workload-subclause-lut "workload" acc)))
                     ((invariants:)
                      (lp (cdr rest)
                          (parse-subclauses-with-lut stx subs %invariants-subclause-lut "invariants" acc)))
                     (else
                      (raise-syntax-error 'def-tile-crucible
                                          "invalid top-level crucible clause"
                                          stx hd)))))
                (_ (raise-syntax-error 'def-tile-crucible
                                       "invalid top-level crucible clause"
                                       stx hd))))))))))

;; Runtime immutable O(1) grammar LUTs mirroring the compile-time macro grammar.
(def (%build-eq-lut entries)
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (e) (hash-put! t (car e) (cdr e))) entries)
    t))

(def +tile-crucible-formal-slot-lut+
  (%build-eq-lut '((units  . formal-units)
                   (policy . formal-policy)
                   (cas-l1 . formal-l1-store)
                   (cas-l2 . formal-cas-dir))))

(def +tile-crucible-axes-slot-lut+
  (%build-eq-lut '((precision  . precisions)
                   (prologue   . prologues)
                   (quant      . quants)
                   (schedule   . schedules)
                   (epilogue   . epilogues)
                   (skeleton   . skeletons)
                   (transforms . transforms))))

(def +tile-crucible-workload-slot-lut+
  (%build-eq-lut '((shapes        . shapes)
                   (batches       . batches)
                   (cache-regime  . cache-regime)
                   (measure-us-fn . measure-us-fn)
                   (calibration   . calibration))))

(def +tile-crucible-invariants-slot-lut+
  (%build-eq-lut '((dps-canary-guard?       . check-canary?)
                   (five-backend-bijection? . check-5-backends?)
                   (fp64-batch-invariance?  . check-oracle?)
                   (cow-fusion-safe?        . check-cow-guard?)
                   (cas-l1                  . invariant-l1-store))))

(def +tile-crucible-section-lut+
  (%build-eq-lut
    `((hardware       . scalar)
      (json-specs     . scalar)
      (formal-funflow . ,+tile-crucible-formal-slot-lut+)
      (axes           . ,+tile-crucible-axes-slot-lut+)
      (workload       . ,+tile-crucible-workload-slot-lut+)
      (invariants     . ,+tile-crucible-invariants-slot-lut+))))

(def (tile-crucible-top-clause-known? section) => :boolean
  (and (symbol? section) (hash-key? +tile-crucible-section-lut+ section)))

(def (tile-crucible-subclause->slot section subclause)
  (let ((lut (and (symbol? section) (hash-get +tile-crucible-section-lut+ section))))
    (and (hash-table? lut) (symbol? subclause) (hash-get lut subclause))))

(def (tile-crucible-section-subclause-count section) => :fixnum
  (let ((lut (and (symbol? section) (hash-get +tile-crucible-section-lut+ section))))
    (if (hash-table? lut) (hash-length lut) 0)))

(def (%subclause-list-valid? subs lut) => :boolean
  (if (not (list? subs))
    #f
    (let ((seen (make-hash-table-eq)))
      (if (let lp ((xs subs))
            (if (null? xs)
              #t
              (let ((item (car xs)))
                (if (and (pair? item)
                         (pair? (cdr item))
                         (null? (cddr item))
                         (symbol? (car item))
                         (hash-key? lut (car item))
                         (not (hash-key? seen (car item))))
                  (begin
                    (hash-put! seen (car item) #t)
                    (lp (cdr xs)))
                  #f))))
        #t
        #f))))

;; Fail-closed runtime validator for declarative crucible clause S-expressions:
;; rejects non-list specs, unknown sections/subclauses, bad arity, and duplicates.
(def (tile-crucible-clause-spec-valid? clauses) => :boolean
  (if (not (and (pair? clauses) (list? clauses)))
    #f
    (let ((seen-top (make-hash-table-eq)))
      (if (let lp ((xs clauses))
            (if (null? xs)
              #t
              (let ((entry (car xs)))
                (if (not (and (pair? entry) (symbol? (car entry))))
                  #f
                  (let* ((sec  (car entry))
                         (body (cdr entry))
                         (spec (hash-get +tile-crucible-section-lut+ sec)))
                    (if (or (not spec) (hash-key? seen-top sec))
                      #f
                      (begin
                        (hash-put! seen-top sec #t)
                        (cond
                         ((eq? spec 'scalar)
                          (if (and (pair? body) (null? (cdr body)))
                            (lp (cdr xs))
                            #f))
                         ((hash-table? spec)
                          (if (%subclause-list-valid? body spec)
                            (lp (cdr xs))
                            #f))
                         (else #f)))))))))
        #t
        #f))))

(def (tile-crucible-macros-sealed?) => :boolean
  (and (fx= (hash-length +tile-crucible-section-lut+) 6)
       (fx= (hash-length +tile-crucible-formal-slot-lut+) 4)
       (fx= (hash-length +tile-crucible-axes-slot-lut+) 7)
       (fx= (hash-length +tile-crucible-workload-slot-lut+) 5)
       (fx= (hash-length +tile-crucible-invariants-slot-lut+) 5)))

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
