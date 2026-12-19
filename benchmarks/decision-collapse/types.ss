;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Strictly Typed `:clan/poo/type` Native Contracts for Yuanxu
;;; `Benchmarks.decision-collapse` (`Record` + `.mix` + `Function.` + `sealed: #t`).
;;; Excluded from top-level production builds via Yuanxu `.make-spec-without`,
;;; selected on demand via `.make-spec-for mounts: '(Benchmarks)`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Function. Object Symbol String Bool Or Exactly List)
        (only-in :tao3k/kontinuum/std/contracts/types PositiveInt NonNegativeInt))

(export
  BenchmarkCategorySymbol
  TelemetryAlistType
  DecisionCollapseScenarioContract
  DecisionCollapseReceiptContract
  DecisionCollapseSuiteContract
  BenchmarkScopeType)

(define-type (TelemetryAlistType @ Type.)
  identity: 'benchmarks/telemetry-alist
  .element?: list?)

(define-type BenchmarkCategorySymbol
  (Or (Exactly 'llm-task)
      (Exactly 'metal-hardware)
      (Exactly 'http-e2e)))

(define-type DecisionCollapseScenarioContract
  (.cc (Record scenario-id: [Symbol]
               category: [BenchmarkCategorySymbol]
               requires-model-weights?: [Bool]
               excluded-from-prod-build?: [(Exactly #t)]
               entrypoint: [String]
               description: [String])
       identity: 'benchmarks/decision-collapse-scenario
       sealed: #t))

(define-type DecisionCollapseReceiptContract
  (.cc (Record scenario-id: [Symbol]
               passed?: [Bool]
               stale-serves: [(Exactly 0)]
               fast-hits: [NonNegativeInt]
               auto-seals: [NonNegativeInt]
               cone-blocks: [NonNegativeInt]
               telemetry: [TelemetryAlistType])
       identity: 'benchmarks/decision-collapse-receipt
       sealed: #t))

(define-type ScenarioFilterFnType
  (.cc Function.
       inputs: [(Or Symbol (Exactly #f)) (Or Bool (Exactly 'any))]
       outputs: [(List DecisionCollapseScenarioContract)]))

(define-type ScenarioListFnType
  (.cc Function.
       inputs: []
       outputs: [(List DecisionCollapseScenarioContract)]))

(define-type ScenarioDeriveFnType
  (.cc Function.
       inputs: [DecisionCollapseScenarioContract Object]
       outputs: [DecisionCollapseScenarioContract]))

(define-type QualificationBenchFnType
  (.cc Function.
       inputs: [PositiveInt]
       outputs: [DecisionCollapseReceiptContract]))

(define-type DecisionCollapseSuiteContract
  (.cc (Record suite-name: [Symbol]
               excluded-from-prod-build?: [(Exactly #t)]
               scenarios: [(List DecisionCollapseScenarioContract)]
               list-scenarios: [ScenarioListFnType]
               filter-scenarios: [ScenarioFilterFnType]
               derive-scenario: [ScenarioDeriveFnType]
               run-qualification-bench: [QualificationBenchFnType])
       identity: 'benchmarks/decision-collapse-suite
       sealed: #t))

(define-type BenchmarkScopeType
  (.cc (Record BenchmarkCategorySymbol: [Object]
               DecisionCollapseScenarioContract: [Object]
               DecisionCollapseReceiptContract: [Object]
               DecisionCollapseSuiteContract: [Object]
               BenchmarkScopeType: [Object]
               DecisionCollapseBenchmarkSuite.: [DecisionCollapseSuiteContract]
               derive-benchmark-scenario: [ScenarioDeriveFnType]
               list-registered-benchmark-scenarios: [ScenarioListFnType]
               filter-benchmark-scenarios: [ScenarioFilterFnType]
               run-synthetic-three-tier-collapse-benchmark: [QualificationBenchFnType])
       identity: 'benchmarks/decision-collapse-scope
       sealed: #t))
