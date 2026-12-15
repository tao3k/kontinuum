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

(import (only-in :clan/poo/object .cc .mix object?)
        (only-in :clan/poo/type define-type Type Type. Record Function. Bool String Object Symbol Unit List Or Exactly)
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
  normalize-complexity-class)

;; Canonical asymptotic upper-bound classes (zero-digit identifiers).
(define-type ComplexityClassSymbol
  (Or (Exactly 'O-const)
      (Exactly 'O-log-n)
      (Exactly 'O-linear)
      (Exactly 'O-n-log-n)
      (Exactly 'O-quad)))

;; Accepts either canonical symbols (`'O-const`, `'O-linear`, ...), short
;; aliases (`'const`, `'log-n`, `'linear`, `'n-log-n`, `'quad`), or vertical-bar
;; Big-O symbols (`'|O(1)|`, `'|O(log n)|`, `'|O(n)|`, `'|O(n log n)|`, `'|O(n^2)|`).
(def (normalize-complexity-class cls)
  (case cls
    ((O-const   const   |O(1)|)       'O-const)
    ((O-log-n   log-n   |O(log n)|)   'O-log-n)
    ((O-linear  linear  |O(n)|)       'O-linear)
    ((O-n-log-n n-log-n |O(n log n)|) 'O-n-log-n)
    ((O-quad    quad    |O(n^2)|)     'O-quad)
    (else
     (error "Unknown complexity class; expected O-const, O-log-n, O-linear, O-n-log-n, or O-quad"
            cls))))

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
