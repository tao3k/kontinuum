;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Declarative POO Testing, Asymptotic Complexity & Benchmark Macros
;;; (`std/testing/macros.ss`).
;;;
;;; Provides 100% hygienic Gerbil macros (`defsyntax` / `syntax-case`) with
;;; zero anaphoric variable capture:
;;;   - `define-algorithm-spec`: declares a composable `clan/poo` verification
;;;     prototype inheriting parent specs `[SuperSpec. ...]` with automatic
;;;     additive merge & named override of properties, complexity laws, and
;;;     microbenchmarks.
;;;   - `define-algorithm-test-suite`: expands one or more POO verification
;;;     specs into a `:std/test` `test-suite`.
;;;   - `check-property`, `check-complexity`, `check-benchmark`: standalone
;;;     hygienic assertion macros usable directly inside any `:std/test` suite.

(import :std/test
        (only-in :clan/poo/object .def .@)
        "objects.ss"
        "org-syntax.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-displayln))

(export
  (import: "objects.ss")
  (import: "org-syntax.ss")
  define-algorithm-spec
  define-algorithm-test-suite
  define-scenario-testing-suite
  check-property
  check-complexity
  check-benchmark)

;; -------------------------------------------------------------------------
;; 1. Compile-Time Hygienic Clause Parsers (for-syntax)
;; -------------------------------------------------------------------------

(begin-syntax
  (def (parse-property-stx stx)
    (syntax-case stx ()
      ((_ name (spec-id) opts-and-body ...)
       (let lp ((rest (syntax->list #'(opts-and-body ...)))
                (trials #'32)
                (seed   #'1337))
         (if (null? rest)
           (raise-syntax-error 'property "missing generator bindings and body" stx)
           (syntax-case (car rest) ()
             ((trials: k) (lp (cdr rest) #'k seed))
             ((seed: s)   (lp (cdr rest) trials #'s))
             (((v gen) ...)
              (let ((body (cdr rest)))
                (when (null? body)
                  (raise-syntax-error 'property "missing property body" stx))
                (with-syntax ((tr trials)
                              (sd seed)
                              ((b ...) body))
                  #'(make-property-entry
                     name tr sd
                     (quote (v ...))
                     (list gen ...)
                     (lambda (spec-id v ...) b ...)))))
             (_ (raise-syntax-error 'property "invalid property clause" stx (car rest)))))))
      (_ (raise-syntax-error 'property
                             "expected (property name (spec-id) [trials: K] [seed: S] ((var gen) ...) body ...)"
                             stx))))

  (def (parse-complexity-stx stx)
    (syntax-case stx ()
      ((_ name (spec-id) clause ...)
       (let lp ((rest (syntax->list #'(clause ...)))
                (cls #f)
                (sizes #f)
                (min-ms #'1.5)
                (samples #'5)
                (max-slp #'#f)
                (min-slp #'#f)
                (setup-fn #f)
                (op-fn #f))
         (if (null? rest)
           (begin
             (unless cls (raise-syntax-error 'complexity-law "missing (class: ...)" stx))
             (unless sizes (raise-syntax-error 'complexity-law "missing (sizes: (...))" stx))
             (unless setup-fn (raise-syntax-error 'complexity-law "missing (setup: (n) ...)" stx))
             (unless op-fn (raise-syntax-error 'complexity-law "missing (op: (fx n) ...)" stx))
             (with-syntax ((c cls) (sz sizes) (ms min-ms) (sm samples)
                           (mx max-slp) (mn min-slp) (su setup-fn) (op op-fn))
               #'(make-complexity-entry
                  name c sz su op
                  min-sample-ms: ms
                  samples: sm
                  max-slope: mx
                  min-slope: mn)))
           (syntax-case (car rest) ()
             ((class: c)         (lp (cdr rest) #'c sizes min-ms samples max-slp min-slp setup-fn op-fn))
             ((sizes: (n ...))   (lp (cdr rest) cls #'(list n ...) min-ms samples max-slp min-slp setup-fn op-fn))
             ((min-sample-ms: m) (lp (cdr rest) cls sizes #'m samples max-slp min-slp setup-fn op-fn))
             ((samples: s)       (lp (cdr rest) cls sizes min-ms #'s max-slp min-slp setup-fn op-fn))
             ((max-slope: s)     (lp (cdr rest) cls sizes min-ms samples #'s min-slp setup-fn op-fn))
             ((min-slope: s)     (lp (cdr rest) cls sizes min-ms samples max-slp #'s setup-fn op-fn))
             ((setup: (n-id) body ...)
              (lp (cdr rest) cls sizes min-ms samples max-slp min-slp
                  #'(lambda (spec-id n-id) body ...) op-fn))
             ((op: (fx-id n-id) body ...)
              (lp (cdr rest) cls sizes min-ms samples max-slp min-slp
                  setup-fn #'(lambda (spec-id fx-id n-id) body ...)))
             (_ (raise-syntax-error 'complexity-law "invalid complexity-law clause" stx (car rest)))))))
      (_ (raise-syntax-error 'complexity-law
                             "expected (complexity-law name (spec-id) (class: ...) (sizes: (...)) (setup: (n) ...) (op: (fx n) ...))"
                             stx))))

  (def (parse-benchmark-stx stx)
    (syntax-case stx ()
      ((_ name (spec-id) clause ...)
       (let lp ((rest (syntax->list #'(clause ...)))
                (iters #'200)
                (warmup #'20)
                (samples #'5)
                (max-us #'#f)
                (max-b #'#f)
                (setup-fn #'(lambda (spec-id) #f))
                (op-fn #f))
         (if (null? rest)
           (begin
             (unless op-fn (raise-syntax-error 'benchmark "missing (op: (fx) ...)" stx))
             (with-syntax ((it iters) (wu warmup) (sm samples)
                           (mu max-us) (mb max-b) (su setup-fn) (op op-fn))
               #'(make-benchmark-entry
                  name su op
                  iters: it
                  warmup: wu
                  samples: sm
                  max-us-per-op: mu
                  max-bytes-per-op: mb
                  baseline-fn: (lambda (_base-spec _base-fx) #f))))
           (syntax-case (car rest) ()
             ((iters: k)            (lp (cdr rest) #'k warmup samples max-us max-b setup-fn op-fn))
             ((warmup: k)           (lp (cdr rest) iters #'k samples max-us max-b setup-fn op-fn))
             ((samples: k)          (lp (cdr rest) iters warmup #'k max-us max-b setup-fn op-fn))
             ((max-us-per-op: u)    (lp (cdr rest) iters warmup samples #'u max-b setup-fn op-fn))
             ((max-bytes-per-op: b) (lp (cdr rest) iters warmup samples max-us #'b setup-fn op-fn))
             ((setup: () body ...)
              (lp (cdr rest) iters warmup samples max-us max-b
                  #'(lambda (spec-id) body ...) op-fn))
             ((op: (fx-id) body ...)
              (lp (cdr rest) iters warmup samples max-us max-b
                  setup-fn #'(lambda (spec-id fx-id) body ...)))
             (_ (raise-syntax-error 'benchmark "invalid benchmark clause" stx (car rest)))))))
      (_ (raise-syntax-error 'benchmark
                             "expected (benchmark name (spec-id) [iters: K] ... (setup: () ...) (op: (fx) ...))"
                             stx)))))

;; -------------------------------------------------------------------------
;; 2. `define-algorithm-spec`: POO-Extensible Declarative Specification Macro
;; -------------------------------------------------------------------------

(defsyntax (define-algorithm-spec stx)
  (syntax-case stx ()
    ((_ spec-name supers-stx clause ...)
     (let ((sup-list
            (syntax-case #'supers-stx (@list)
              ((@list s ...) #'(s ...))
              ((s ...)       #'(s ...))
              (_ (raise-syntax-error 'define-algorithm-spec
                                     "expected [SuperSpec. ...] or (SuperSpec. ...)"
                                     stx #'supers-stx)))))
       (let lp ((rest (syntax->list #'(clause ...)))
                (extra-slots '())
                (props '())
                (comps '())
                (benches '()))
         (if (null? rest)
           (with-syntax
               ((sname-sym (syntax-e #'spec-name))
                ((sup ...) sup-list)
                ((slot-pair ...) (apply append (reverse extra-slots)))
                ((p-expr ...) (reverse props))
                ((c-expr ...) (reverse comps))
                ((b-expr ...) (reverse benches)))
             #'(.def (spec-name self [sup ...])
                 spec-name: (quote sname-sym)
                 slot-pair ...
                 properties:
                 (merge-named-entries (list (.@ sup properties) ...)
                                      (list p-expr ...))
                 complexity-laws:
                 (merge-named-entries (list (.@ sup complexity-laws) ...)
                                      (list c-expr ...))
                 benchmarks:
                 (merge-named-entries (list (.@ sup benchmarks) ...)
                                      (list b-expr ...))))
           (syntax-case (car rest) (properties complexity benchmarks)
             ((engine: expr)
              (lp (cdr rest) (cons (list #'engine: #'expr) extra-slots) props comps benches))
             ((feature: sym)
              (lp (cdr rest) (cons (list #'expected-feature: #'sym) extra-slots) props comps benches))
             ((zero-ffi?: b)
              (lp (cdr rest) (cons (list #'zero-ffi-required?: #'b) extra-slots) props comps benches))
             ((zero-ulp?: b)
              (lp (cdr rest) (cons (list #'zero-ulp-required?: #'b) extra-slots) props comps benches))
             ((slot: kw val)
              (lp (cdr rest) (cons (list #'kw #'val) extra-slots) props comps benches))
             ((properties p ...)
              (let ((parsed (map parse-property-stx (syntax->list #'(p ...)))))
                (lp (cdr rest) extra-slots (append (reverse parsed) props) comps benches)))
             ((complexity c ...)
              (let ((parsed (map parse-complexity-stx (syntax->list #'(c ...)))))
                (lp (cdr rest) extra-slots props (append (reverse parsed) comps) benches)))
             ((benchmarks b ...)
              (let ((parsed (map parse-benchmark-stx (syntax->list #'(b ...)))))
                (lp (cdr rest) extra-slots props comps (append (reverse parsed) benches))))
             (_ (raise-syntax-error 'define-algorithm-spec "invalid spec clause" stx (car rest))))))))))

;; -------------------------------------------------------------------------
;; 3. `define-algorithm-test-suite`: Hygienic `:std/test` Suite Generator
;; -------------------------------------------------------------------------

(defsyntax (define-algorithm-test-suite stx)
  (syntax-case stx ()
    ((_ suite-name title spec ...)
     #'(def suite-name
         (test-suite title
           (verify-spec-in-test-suite! spec) ...)))
    ((_ suite-name spec ...)
     (with-syntax ((title (symbol->string (syntax-e #'suite-name))))
       #'(def suite-name
           (test-suite title
             (verify-spec-in-test-suite! spec) ...))))))

;; Declarative live-server fixture test-suite wrapper (`REQ-DLTS-1..5`):
;; communicates directly with an already-running OpenAI-compatible server with
;; zero server restarts when modifying fixture JSON or dynamic-config.json.
(defsyntax (define-scenario-testing-suite stx)
  (syntax-case stx ()
    ((_ suite-name title (target: target-expr) (fixture-dir: dir-expr))
     #'(def suite-name
         (test-suite title
           (run-scenario-fixture-suite-in-test-suite! target-expr dir-expr))))
    ((_ suite-name title (target: target-expr) (fixture-dir: dir-expr) (report-json: rpt-expr))
     #'(def suite-name
         (test-suite title
           (run-scenario-fixture-suite-in-test-suite! target-expr dir-expr report-json-path: rpt-expr))))))

;; -------------------------------------------------------------------------
;; 4. Standalone Hygienic Assertion Macros for Direct `:std/test` Usage
;; -------------------------------------------------------------------------

(defsyntax (check-property stx)
  (syntax-case stx ()
    ((_ name clause ...)
     (with-syntax ((entry (parse-property-stx #'(property name (_ignored-spec) clause ...))))
       #'(let ((rep (run-property-entry AlgorithmVerificationSpec. entry)))
           (unless (PropertyReport-passed? rep)
             (host-console-displayln "[STD-PBT] FAIL | " (PropertyReport-name rep)
                        " | " (PropertyReport-message rep)
                        " | counterexample=" (PropertyReport-counterexample rep)))
           (check (PropertyReport-passed? rep) => #t))))))

(defsyntax (check-complexity stx)
  (syntax-case stx ()
    ((_ name clause ...)
     (with-syntax ((entry (parse-complexity-stx #'(complexity-law name (_ignored-spec) clause ...))))
       #'(let ((rep (run-complexity-entry AlgorithmVerificationSpec. entry)))
           (host-console-displayln "[STD-COMPLEXITY] "
                      (if (ComplexityReport-passed? rep) "OK" "FAIL")
                      " | " (ComplexityReport-name rep)
                      " | class=" (ComplexityReport-complexity-class rep)
                      " | slope=" (format-fixed-dec (ComplexityReport-empirical-slope rep))
                      "<=" (format-fixed-dec (ComplexityReport-max-slope rep))
                      " | sizes=" (ComplexityReport-sizes rep)
                      " | ns/op=" (map format-fixed-dec (ComplexityReport-ns-per-op rep)))
           (check (ComplexityReport-passed? rep) => #t))))))

(defsyntax (check-benchmark stx)
  (syntax-case stx ()
    ((_ name clause ...)
     (with-syntax ((entry (parse-benchmark-stx #'(benchmark name (_ignored-spec) clause ...))))
       #'(let ((rep (run-benchmark-entry AlgorithmVerificationSpec. entry)))
           (host-console-displayln "[STD-BENCH] "
                      (if (BenchmarkReport-passed? rep) "OK" "FAIL")
                      " | " (BenchmarkReport-name rep)
                      " | us/op=" (format-fixed-dec (BenchmarkReport-us-per-op rep))
                      " | ops/sec=" (inexact->exact (round (BenchmarkReport-ops-per-sec rep)))
                      " | bytes/op=" (format-fixed-dec (BenchmarkReport-bytes-per-op rep)))
           (check (BenchmarkReport-passed? rep) => #t))))))
