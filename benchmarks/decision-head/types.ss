;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXV Yuanxu `Benchmarks.decision-head` Types:
;;; Hardware-agnostic native `:clan/poo/type` `Record` + `Function.` + `sealed: #t`
;;; contracts for DecisionHead benchmarks. Hardware backends (Apple Silicon Metal,
;;; NVIDIA CUDA SM89/SM90, portable CPU, or any future machine) are injected
;;; exclusively as `Profiles.platforms` hardware profiles via `.mix` composition.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly)
        (only-in :clan/poo/number Integer Number))

(export
  DecisionHeadBenchCategorySymbol
  DecisionHeadBenchAlistType
  PlatformHardwareProfileContract
  DecisionHeadScenarioContract
  DecisionHeadReceiptContract
  DecisionHeadSuiteContract
  DecisionHeadBenchmarksScopeType)

(define-type (DecisionHeadBenchCategorySymbol @ Type.)
  .element?: (lambda (x)
               (and (symbol? x)
                    (or (eq? x 'decision-head-throughput)
                        (eq? x 'l1-l2-escalation-e2e)
                        (eq? x 'cold-start-packstore-hydration)))))

(define-type (DecisionHeadBenchAlistType @ Type.)
  .element?: list?)

;; Matches every `Profiles.platforms` L1 JSON-proto hardware record
;; (`(.@ AppleSiliconProProfile. hardware)`, `(.@ CudaAdaProfile. hardware)`, etc.).
(define-type PlatformHardwareProfileContract
  (.cc (Record id: [Symbol]
               backend: [Symbol]
               silicon-target: [Symbol]
               max-sram-bytes: [Integer]
               ram-mib: [Integer]
               ssm-pool-mib: [Integer]
               ssm-ring-max-mib: [Integer]
               tier-disk-mib: [Integer]
               host-workers: [Integer])
       identity: 'benchmarks/decision-head/platform-hardware-profile-contract))

(define-type DecisionHeadScenarioContract
  (.cc (Record scenario-id: [Symbol]
               category: [DecisionHeadBenchCategorySymbol]
               hardware-profile: [PlatformHardwareProfileContract]
               excluded-from-prod-build?: [(Exactly #t)]
               auto-escalate?: [Bool]
               escalation-max-tokens: [Integer]
               cold-start-packstore?: [Bool]
               option-count: [Integer]
               fact-labels: [(List String)]
               description: [String])
       identity: 'benchmarks/decision-head/scenario-contract
       sealed: #t))

(define-type DecisionHeadReceiptContract
  (.cc (Record scenario-id: [Symbol]
               hardware-profile-id: [Symbol]
               backend: [Symbol]
               silicon-target: [Symbol]
               cold-start-hydrated-entries: [Integer]
               cold-start-req-one-l0-hit?: [Bool]
               cold-start-req-one-gpu-invoked?: [Bool]
               l1-to-l2-auto-escalated?: [Bool]
               l2-sealed-to-l0?: [(Exactly #f)]
               cross-plane-retract-blocked?: [Bool]
               disjoint-cone-preserved?: [Bool]
               stale-serves: [(Exactly 0)]
               cold-start-l0-us: [Number]
               packstore-commit-gen: [Integer]
               telemetry: [DecisionHeadBenchAlistType])
       identity: 'benchmarks/decision-head/receipt-contract
       sealed: #t))

(define-type DecisionHeadSuiteContract
  (.cc (Record suite-id: [Symbol]
               mount-owner: [(Exactly 'Benchmarks.decision-head)]
               excluded-from-prod-build?: [(Exactly #t)]
               zero-ffi?: [(Exactly #t)]
               scenarios: [(List DecisionHeadScenarioContract)]
               list-scenarios: [(.cc Function. inputs: [] outputs: [(List DecisionHeadScenarioContract)])]
               filter-by-category: [(.cc Function. inputs: [DecisionHeadBenchCategorySymbol] outputs: [(List DecisionHeadScenarioContract)])]
               filter-by-backend: [(.cc Function. inputs: [Symbol] outputs: [(List DecisionHeadScenarioContract)])]
               bind-hardware-profile: [(.cc Function. inputs: [DecisionHeadScenarioContract PlatformHardwareProfileContract] outputs: [DecisionHeadScenarioContract])]
               derive-scenario: [(.cc Function. inputs: [DecisionHeadScenarioContract Object] outputs: [DecisionHeadScenarioContract])]
               run-cold-start-hydration-bench: [(.cc Function. inputs: [DecisionHeadScenarioContract String Integer] outputs: [DecisionHeadReceiptContract])])
       identity: 'benchmarks/decision-head/suite-contract
       sealed: #t))

(define-type DecisionHeadBenchmarksScopeType
  (.cc (Record suite: [DecisionHeadSuiteContract]
               scenarios: [(List DecisionHeadScenarioContract)])
       identity: 'benchmarks/decision-head/scope
       sealed: #t))
