;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Foundational Yuanxu Standard Library Testing Types (`std/testing/types.ss`).
;;;
;;; Canonical sealed `Record` + `Function.` algebraic contracts (ZERO `Any`)
;;; and asymptotic complexity class symbols for declarative property-based
;;; testing, empirical time-complexity verification, and zero-allocation
;;; microbenchmarking across `Std`.

(import (only-in :clan/poo/object .cc .mix .@ object? force-object)
        (only-in :clan/poo/type define-type Type Type. Record Function. Bool String Object Symbol Unit List element?)
        :tao3k/kontinuum/std/contracts/types
        "scenario-suite-contract.ss")

(export
  (import: "scenario-suite-contract.ss")
  ComplexityClassSymbol
  SpecEntryRecordType
  VerificationSpecContract
  VerificationSpecSealedRecordType
  StdTestingPrototypesType
  StdTestingDescriptorsType
  StdTestingScopeType
  complexity-class-canonical?
  complexity-class-rank
  complexity-class<=?
  verification-spec-coherent?
  normalize-complexity-class)

;; Load-time immutable O(1) eq? LUTs for canonical complexity classes & aliases.
(def +complexity-class-rank-lut+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'O-const   0)
    (hash-put! ht 'O-log-n   1)
    (hash-put! ht 'O-linear  2)
    (hash-put! ht 'O-n-log-n 3)
    (hash-put! ht 'O-quad    4)
    ht))

(def +complexity-class-alias-lut+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (p) (hash-put! ht (car p) (cdr p)))
              '((O-const     . O-const)   (const   . O-const)   (|O(1)|       . O-const)
                (O-log-n     . O-log-n)   (log-n   . O-log-n)   (|O(log n)|   . O-log-n)
                (O-linear    . O-linear)  (linear  . O-linear)  (|O(n)|       . O-linear)
                (O-n-log-n   . O-n-log-n) (n-log-n . O-n-log-n) (|O(n log n)| . O-n-log-n)
                (O-quad      . O-quad)    (quad    . O-quad)    (|O(n^2)|     . O-quad)))
    ht))

(def (complexity-class-canonical? cls) => :boolean
  (if (and (symbol? cls) (hash-ref +complexity-class-rank-lut+ cls #f))
    #t
    #f))

;; Canonical asymptotic upper-bound classes (O(1) eq? table membership).
(define-type (ComplexityClassSymbol @ Type.)
  identity: 'kontinuum.std.complexity-class-symbol
  .element?: complexity-class-canonical?)

;; Accepts either canonical symbols (`'O-const`, `'O-linear`, ...), short
;; aliases (`'const`, `'log-n`, `'linear`, `'n-log-n`, `'quad`), or vertical-bar
;; Big-O symbols (`'|O(1)|`, `'|O(log n)|`, `'|O(n)|`, `'|O(n log n)|`, `'|O(n^2)|`).
(def (normalize-complexity-class cls)
  (let ((canon (and (symbol? cls) (hash-ref +complexity-class-alias-lut+ cls #f))))
    (unless canon
      (error "Unknown complexity class; expected O-const, O-log-n, O-linear, O-n-log-n, or O-quad"
             cls))
    canon))

;; Fail-closed O(1) asymptotic ordinal rank in 0..4.
(def (complexity-class-rank cls) => :fixnum
  (let ((canon (normalize-complexity-class cls)))
    (:- (hash-ref +complexity-class-rank-lut+ canon) :fixnum)))

;; Fail-closed asymptotic dominance order: `lhs <= rhs`.
(def (complexity-class<=? lhs rhs) => :boolean
  (fx<= (complexity-class-rank lhs) (complexity-class-rank rhs)))

(define-type (SpecEntryRecordType @ Type.)
  identity: 'std/spec-entry-record
  .element?: (lambda (x) (or (##structure? x) (object? x))))

;; Native `:clan/poo/type` open `Record` contract satisfied by every declarative
;; algorithm verification spec prototype (ZERO unsafe `Any`).
(define-type VerificationSpecContract
  (.cc (Record spec-name: [Symbol]
               engine: [AlgorithmContract]
               zero-ffi-required?: [Bool]
               zero-ulp-required?: [Bool]
               properties: [(List SpecEntryRecordType)]
               complexity-laws: [(List SpecEntryRecordType)]
               benchmarks: [(List SpecEntryRecordType)])
       identity: 'kontinuum.std.verification-spec-contract))

;; Strict `sealed: #t` `Record` for closed verification-spec payloads.
(define-type VerificationSpecSealedRecordType
  (.cc (.mix (Record) VerificationSpecContract)
       identity: 'kontinuum.std.verification-spec-sealed-record
       sealed: #t))

;; Sealed Yuanxu DI Scope Contracts (`Record` + `Function.` + `sealed: #t`, ZERO `Any`).
(define-type StdTestingPrototypesType
  (.cc (Record algorithm-verification-spec: [VerificationSpecContract]
               live-testing-suite-engine: [ScenarioTestingSuiteEngineContract])
       identity: 'std/testing-prototypes
       sealed: #t))

(define-type StdTestingDescriptorsType
  (.cc (Record complexity-class-symbol: [Type]
               verification-spec-contract: [Type]
               admitted-route-symbol: [Type]
               scenario-server-target-contract: [Type]
               scenario-suite-manifest-contract: [Type]
               scenario-case-report-contract: [Type]
               scenario-suite-report-contract: [Type]
               live-testing-suite-engine-contract: [Type])
       identity: 'std/testing-descriptors
       sealed: #t))

(define-type StdTestingScopeType
  (.cc (Record prototypes: [StdTestingPrototypesType]
               types: [StdTestingDescriptorsType]
               normalize-complexity-class: [(.cc Function. inputs: [Symbol] outputs: [ComplexityClassSymbol])]
               verify-spec-in-test-suite!: [(.cc Function. inputs: [VerificationSpecContract] outputs: [Unit])]
               admitted-route-string?: [(.cc Function. inputs: [String] outputs: [Bool])]
               load-scenario-fixture-suite: [(.cc Function. inputs: [String] outputs: [ScenarioSuiteManifestStructType])]
               run-scenario-fixture-suite!: [(.cc Function. inputs: [ScenarioServerTargetStructType ScenarioSuiteManifestStructType] outputs: [ScenarioSuiteReportStructType])]
               format-scenario-suite-report: [(.cc Function. inputs: [ScenarioSuiteReportStructType] outputs: [String])]
               run-scenario-fixture-suite-in-test-suite!: [(.cc Function. inputs: [ScenarioServerTargetStructType String] outputs: [ScenarioSuiteReportStructType])])
       identity: 'std/testing-scope
       sealed: #t))

;; Non-vacuous verification spec coherence: must satisfy VerificationSpecContract,
;; have a non-empty spec-name symbol, and declare at least one property, law, or benchmark.
(def (verification-spec-coherent? spec) => :boolean
  (if (element? VerificationSpecContract spec)
    (let ((sname (.@ spec spec-name)))
      (if (and (symbol? sname)
               (fx> (string-length (symbol->string sname)) 0)
               (or (pair? (.@ spec properties))
                   (pair? (.@ spec complexity-laws))
                   (pair? (.@ spec benchmarks))))
        #t
        #f))
    #f))

;; Eager load-time POO materialization for multicore (p4/p8) thread safety.
(for-each force-object
          (list ComplexityClassSymbol
                SpecEntryRecordType
                VerificationSpecContract
                VerificationSpecSealedRecordType
                StdTestingPrototypesType
                StdTestingDescriptorsType
                StdTestingScopeType))
