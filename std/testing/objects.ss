;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; POO-Extensible Algorithm Verification Specification Prototype
;;; (`std/testing/objects.ss`).
;;;
;;; Synchronized with `docs/20-29-contributing/22.01-poo-composite-operators-and-strata.org`
;;; and `docs/30-39-architecture/31.05-red-blue-paradigm-audit-and-formal-verification.org`.
;;;
;;; Every `Std.Algorithms` engine (and any downstream POO child engine) defines
;;; a composable `clan/poo` specification inheriting `AlgorithmVerificationSpec.`.
;;; Child specs automatically inherit and dynamically re-bind parent properties,
;;; complexity laws, and benchmarks to the child's `engine:` via POO `self`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/test
        :std/test/base
        (only-in :clan/poo/object .def .@ .call .ref .slot? object? force-object)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/contracts/objects
        "types.ss"
        "property-bench.ss"
        "operator-bench.ss"
        "scenario-suite-contract.ss"
        "scenario-suite-runner.ss"
        "lean-equivalence-oracle.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-displayln))

(export
  (import: "types.ss")
  (import: "property-bench.ss")
  (import: "operator-bench.ss")
  (import: "scenario-suite-contract.ss")
  (import: "scenario-suite-runner.ss")
  (import: "lean-equivalence-oracle.ss")
  AlgorithmVerificationSpec.
  AlgorithmVerificationObjectsContract.
  algorithm-verification-objects-sealed?
  algorithm-verification-spec-admissible?
  summarize-verification-report
  format-fixed-dec
  verify-spec-in-test-suite!)

(def (format-fixed-dec x)
  (cond
   ((not (real? x)) "NaN")
   ((not (finite? x))
    (cond ((nan? x) "NaN")
          ((> x 0) "+Inf")
          (else "-Inf")))
   (else
    (let* ((v (exact->inexact x))
           (scaled (inexact->exact (round (fl* v 100.0))))
           (neg? (< scaled 0))
           (abs-s (abs scaled))
           (whole (if (fixnum? abs-s) (fxquotient abs-s 100) (quotient abs-s 100)))
           (frac  (if (fixnum? abs-s) (fxremainder abs-s 100) (remainder abs-s 100))))
      (string-append (if neg? "-" "")
                     (number->string whole)
                     "."
                     (if (fx< frac 10) "0" "")
                     (number->string frac))))))

(def (algorithm-verification-spec-admissible? spec) => :boolean
  (and (object? spec)
       (element? VerificationSpecContract spec)
       (let ((eng (.@ spec engine)))
         (and (element? AlgorithmContract eng)
              (let ((exp-feat (.@ spec expected-feature)))
                (or (not exp-feat)
                    (eq? (.@ eng feature-name) exp-feat)))
              (or (not (.@ spec zero-ffi-required?))
                  (not (.slot? eng 'zero-ffi?))
                  (and (.ref eng 'zero-ffi?) #t))
              (or (not (.@ spec zero-ulp-required?))
                  (and (.@ eng zero-ulp-exact?) #t))))))

(def (summarize-verification-report report)
  (if (not (list? report))
    (list (cons 'contract-ok? #f)
          (cons 'passed-count 0)
          (cons 'failed-count 1)
          (cons 'all-passed? #f))
    (let* ((c-pair (assq 'contract-ok? report))
           (c-ok?  (and c-pair (cdr c-pair) #t))
           (props  (let ((p (assq 'properties report))) (if (and p (list? (cdr p))) (cdr p) '())))
           (comps  (let ((p (assq 'complexity report))) (if (and p (list? (cdr p))) (cdr p) '())))
           (benchs (let ((p (assq 'benchmarks report))) (if (and p (list? (cdr p))) (cdr p) '())))
           (pass-n 0)
           (fail-n (if c-ok? 0 1)))
      (for-each (lambda (r)
                  (if (and (PropertyReport? r) (PropertyReport-passed? r))
                    (set! pass-n (fx+ pass-n 1))
                    (set! fail-n (fx+ fail-n 1))))
                props)
      (for-each (lambda (r)
                  (if (and (ComplexityReport? r) (ComplexityReport-passed? r))
                    (set! pass-n (fx+ pass-n 1))
                    (set! fail-n (fx+ fail-n 1))))
                comps)
      (for-each (lambda (r)
                  (if (and (BenchmarkReport? r) (BenchmarkReport-passed? r))
                    (set! pass-n (fx+ pass-n 1))
                    (set! fail-n (fx+ fail-n 1))))
                benchs)
      (list (cons 'contract-ok? c-ok?)
            (cons 'passed-count pass-n)
            (cons 'failed-count fail-n)
            (cons 'all-passed? (and c-ok? (fx= fail-n 0)))))))

(.def (AlgorithmVerificationSpec. self [])
  spec-name: 'unspecified-algorithm-spec
  engine: AlgorithmEngineBase.
  expected-feature: #f
  zero-ffi-required?: #t
  zero-ulp-required?: #f
  properties: '()
  complexity-laws: '()
  benchmarks: '()

  verify-contract!:
  (lambda ()
    (unless (element? VerificationSpecContract self)
      (error "VerificationSpecContract violation" self))
    (let ((eng (.@ self engine)))
      (unless (element? AlgorithmContract eng)
        (error "Engine violates AlgorithmContract" (.@ self spec-name) eng))
      (let ((exp-feat (.@ self expected-feature)))
        (when (and exp-feat (not (eq? (.@ eng feature-name) exp-feat)))
          (error "Engine feature-name mismatch" (.@ self spec-name)
                 exp-feat (.@ eng feature-name))))
      (when (and (.@ self zero-ffi-required?)
                 (.slot? eng 'zero-ffi?)
                 (not (.ref eng 'zero-ffi?)))
        (error "Engine violates zero-ffi? requirement" (.@ self spec-name) eng))
      (when (and (.@ self zero-ulp-required?)
                 (not (.@ eng zero-ulp-exact?)))
        (error "Engine violates zero-ulp-exact? requirement" (.@ self spec-name) eng))
      #t))

  run-properties!:
  (lambda ()
    (map (lambda (entry) (run-property-entry self entry))
         (.@ self properties)))

  run-complexity!:
  (lambda ()
    (map (lambda (entry) (run-complexity-entry self entry))
         (.@ self complexity-laws)))

  run-benchmarks!:
  (lambda ()
    (map (lambda (entry) (run-benchmark-entry self entry))
         (.@ self benchmarks)))

  run-all!:
  (lambda ()
    (let ((contract-ok? (.call self verify-contract!))
          (prop-reports (.call self run-properties!))
          (comp-reports (.call self run-complexity!))
          (bench-reports (.call self run-benchmarks!)))
      (list (cons 'spec (.@ self spec-name))
            (cons 'contract-ok? contract-ok?)
            (cons 'properties prop-reports)
            (cons 'complexity comp-reports)
            (cons 'benchmarks bench-reports)))))

;; Executes a POO `AlgorithmVerificationSpec.` inside `:std/test`, emitting
;; structured machine-parseable telemetry and crisp failure diagnostics.
(def (verify-spec-in-test-suite! spec)
  (let ((sname (symbol->string (.@ spec spec-name))))
    ;; 1. POO Contract Gate
    (test-case-add!
      (TestCase (string-append sname " :: POO AlgorithmContract")
        (lambda ()
          (check (.call spec verify-contract!) => #t))))
    ;; 2. Inherited + Local Property-Based Tests
    (for-each
      (lambda (entry)
        (test-case-add!
          (TestCase (string-append sname " :: PBT :: " (PropertyEntry-name entry))
            (lambda ()
              (let ((r (run-property-entry spec entry)))
                (unless (PropertyReport-passed? r)
                  (host-console-displayln "[STD-PBT] FAIL | " sname "." (PropertyReport-name r)
                             " | " (PropertyReport-message r)
                             " | counterexample=" (PropertyReport-counterexample r)))
                (check (PropertyReport-passed? r) => #t))))))
      (.@ spec properties))
    ;; 3. Inherited + Local Asymptotic Complexity Laws
    (for-each
      (lambda (entry)
        (test-case-add!
          (TestCase (string-append sname " :: Complexity :: " (ComplexityEntry-name entry))
            (lambda ()
              (let ((r (run-complexity-entry spec entry)))
                (host-console-displayln "[STD-COMPLEXITY] "
                           (if (ComplexityReport-passed? r) "OK" "FAIL")
                           " | " sname "." (ComplexityReport-name r)
                           " | class=" (ComplexityReport-complexity-class r)
                           " | slope=" (format-fixed-dec (ComplexityReport-empirical-slope r))
                           "<=" (format-fixed-dec (ComplexityReport-max-slope r))
                           " | spread=" (format-fixed-dec (ComplexityReport-normalized-spread r))
                           " | sizes=" (ComplexityReport-sizes r)
                           " | ns/op=" (map format-fixed-dec (ComplexityReport-ns-per-op r)))
                (unless (ComplexityReport-passed? r)
                  (host-console-displayln "  reason: " (ComplexityReport-message r)))
                (check (ComplexityReport-passed? r) => #t))))))
      (.@ spec complexity-laws))
    ;; 4. Inherited + Local Allocation-Aware Microbenchmarks
    (for-each
      (lambda (entry)
        (test-case-add!
          (TestCase (string-append sname " :: Benchmark :: " (BenchmarkEntry-name entry))
            (lambda ()
              (let ((r (run-benchmark-entry spec entry)))
                (host-console-displayln "[STD-BENCH] "
                           (if (BenchmarkReport-passed? r) "OK" "FAIL")
                           " | " sname "." (BenchmarkReport-name r)
                           " | us/op=" (format-fixed-dec (BenchmarkReport-us-per-op r))
                           " | ops/sec=" (inexact->exact (round (BenchmarkReport-ops-per-sec r)))
                           " | bytes/op=" (format-fixed-dec (BenchmarkReport-bytes-per-op r))
                           " | gcs=" (BenchmarkReport-gc-count r))
                (unless (BenchmarkReport-passed? r)
                  (host-console-displayln "  reason: " (BenchmarkReport-message r)))
                (check (BenchmarkReport-passed? r) => #t))))))
      (.@ spec benchmarks))))

(.def (AlgorithmVerificationObjectsContract. @ [])
  contract-name: 'std-testing-algorithm-verification-objects
  org-spec: "docs/30-39-architecture/31.05-red-blue-paradigm-audit-and-formal-verification.org"
  base-spec: AlgorithmVerificationSpec.
  spec-admissible?: algorithm-verification-spec-admissible?
  format-fixed: format-fixed-dec
  summarize-report: summarize-verification-report)

(force-object AlgorithmVerificationSpec.)
(force-object AlgorithmVerificationObjectsContract.)

(def (algorithm-verification-objects-sealed?) => :boolean
  (and (object? AlgorithmVerificationSpec.)
       (object? AlgorithmVerificationObjectsContract.)
       (algorithm-verification-spec-admissible? AlgorithmVerificationSpec.)))
