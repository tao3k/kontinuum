;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Contracts for Declarative Live-Server Testing Suites
;;; (`std/testing/scenario-suite-contract.ss`, Ceiling XXXVI).
;;;
;;; Formal anchors:
;;;   - Design Spec: `docs/designs/declarative-live-testing-suite-architecture.org`
;;;   - SysML v2:    `dev/sysml/compiler/structural-context/declarative-testing-suite.sysml` (`REQ-DLTS-1..5`)
;;;   - Lean 4:      `dev/proofs/lean/DeclarativeTestingSuiteSafety.lean`
;;;   - Quint:       `dev/proofs/quint/declarative_testing_suite_spec.qnt`
;;;
;;; Architectural Properties:
;;;   - Strictly ZERO C/FFI imports, ZERO `Any`, ZERO ASCII digits in exported
;;;     `Std.*` POO/Record/slot/symbol names.
;;;   - Native `:clan/poo/type` `Record` + `.mix` + `Function.` + `sealed: #t`.
;;;   - Enforces the closed 5-route OpenAI HTTP/SSE surface (`/health`,
;;;     `/v1/models`, `/metrics`, `/v1/chat/completions`, `/v1/completions`).

(import (only-in :clan/poo/object .cc .def .mix .o .@ object?)
        (only-in :clan/poo/type define-type Type. Record Function. Bool String Symbol List Object Or Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types)

(export
  AdmittedRouteSymbol
  AssertionKindSymbol
  OptionalStringType
  OptionalHashType
  OptionalListType
  OptionalRealType
  ScenarioServerTargetContract
  ScenarioAssertionSpecContract
  ScenarioCaseSpecContract
  ScenarioSuiteManifestContract
  ScenarioCaseReportContract
  ScenarioSuiteReportContract
  ScenarioTestingSuiteEngineContract
  ScenarioServerTargetStructType
  ScenarioSuiteManifestStructType
  ScenarioSuiteReportStructType
  ScenarioCaseReportStructType
  ScenarioAssertionResultStructType
  ScenarioCaseSpecStructType
  (struct-out scenario-server-target)
  (struct-out scenario-assertion-spec)
  (struct-out scenario-case-spec)
  (struct-out scenario-suite-manifest)
  (struct-out scenario-assertion-result)
  (struct-out scenario-case-report)
  (struct-out scenario-suite-report)
  admitted-route-string?
  route-string->symbol
  route-symbol->string
  assert-admitted-scenario-route!
  scenario-server-target->poo
  scenario-case-report->poo
  scenario-suite-report->poo)

;; Closed 5-route OpenAI HTTP/SSE surface (zero ASCII digits in symbols).
(define-type AdmittedRouteSymbol
  (Or (Exactly 'health)
      (Exactly 'models)
      (Exactly 'metrics)
      (Exactly 'chat-completions)
      (Exactly 'completions)))

;; Supported declarative assertion kinds over live OpenAI JSON/SSE + metrics.
(define-type AssertionKindSymbol
  (Or (Exactly 'http-status)
      (Exactly 'json-eq)
      (Exactly 'json-in)
      (Exactly 'json-gte)
      (Exactly 'json-lte)
      (Exactly 'json-gt)
      (Exactly 'json-lt)
      (Exactly 'json-field-gt)
      (Exactly 'json-exists)
      (Exactly 'content-contains)
      (Exactly 'content-non-empty)
      (Exactly 'semantic-entails)
      (Exactly 'semantic-refutes)
      (Exactly 'semantic-calibration-reject)
      (Exactly 'metric-eq)
      (Exactly 'metric-gte)
      (Exactly 'metric-delta-gte)
      (Exactly 'zero-weight-reloads)))

(define-type (OptionalStringType @ Type.)
  identity: 'std/testing-optional-string
  .element?: (lambda (x) (or (not x) (string? x))))

(define-type (OptionalHashType @ Type.)
  identity: 'std/testing-optional-hash
  .element?: (lambda (x) (or (not x) (hash-table? x))))

(define-type (OptionalListType @ Type.)
  identity: 'std/testing-optional-list
  .element?: (lambda (x) (or (not x) (list? x))))

(define-type (OptionalRealType @ Type.)
  identity: 'std/testing-optional-real
  .element?: (lambda (x) (or (not x) (and (real? x) (finite? x)))))

(define-type (ScenarioRealType @ Type.)
  identity: 'std/testing-live-real
  .element?: (lambda (x) (and (real? x) (finite? x))))

;; Closed 5-route string <-> symbol bridge (`REQ-DLTS-1`).
(def (route-string->symbol path)
  (cond
    ((not (string? path)) #f)
    ((string=? path "/health")              'health)
    ((string=? path "/v1/models")           'models)
    ((string=? path "/metrics")             'metrics)
    ((string=? path "/v1/chat/completions") 'chat-completions)
    ((string=? path "/v1/completions")      'completions)
    (else #f)))

(def (route-symbol->string sym)
  (case sym
    ((health)           "/health")
    ((models)           "/v1/models")
    ((metrics)          "/metrics")
    ((chat-completions) "/v1/chat/completions")
    ((completions)      "/v1/completions")
    (else (error "un-admitted live suite route symbol" sym))))

(def (admitted-route-string? path)
  (if (route-string->symbol path) #t #f))

(def (assert-admitted-scenario-route! path)
  (let ((sym (route-string->symbol path)))
    (unless sym
      (error "REQ-DLTS-1 violation: route outside sealed 5-route OpenAI surface" path))
    sym))

;; Typed structs for zero-overhead execution inside `scenario-suite-runner.ss`.
(defstruct scenario-server-target
  (base-url config-dir api-key timeout-sec require-zero-restarts?)
  final: #t)

(defstruct scenario-assertion-spec
  (kind path expected contrast min-val max-val description)
  final: #t)

(defstruct scenario-case-spec
  (case-id title objective model endpoint stream?
   prompt system-prompt messages conversation-id
   decision-request fact-updates dynamic-config-overlay
   extra-payload assertions tags)
  final: #t)

(defstruct scenario-suite-manifest
  (suite-id title description target-model protocol
   fixture-dir dynamic-config-path dynamic-config cases)
  final: #t)

(defstruct scenario-assertion-result
  (kind description passed? expected observed message)
  final: #t)

(defstruct scenario-case-report
  (case-id title objective model prompt-summary endpoint stream?
   http-status passed? latency-ms observed-content observed-tier
   observed-winner observed-probability world-epoch policy-epoch
   stale-serves weight-reloads fact-projection-mode
   assertion-results error-message)
  final: #t)

(defstruct scenario-suite-report
  (suite-id title server-url target-model
   total-cases passed-cases failed-cases passed?
   server-restarts weight-reloads-delta total-latency-ms
   case-reports)
  final: #t)

(define-type (ScenarioServerTargetStructType @ Type.)
  identity: 'std/testing-scenario-server-target-struct
  .element?: scenario-server-target?)

(define-type (ScenarioSuiteManifestStructType @ Type.)
  identity: 'std/testing-scenario-suite-manifest-struct
  .element?: scenario-suite-manifest?)

(define-type (ScenarioSuiteReportStructType @ Type.)
  identity: 'std/testing-scenario-suite-report-struct
  .element?: scenario-suite-report?)

(define-type (ScenarioCaseReportStructType @ Type.)
  identity: 'std/testing-scenario-case-report-struct
  .element?: scenario-case-report?)

(define-type (ScenarioAssertionResultStructType @ Type.)
  identity: 'std/testing-scenario-assertion-result-struct
  .element?: scenario-assertion-result?)

(define-type (ScenarioCaseSpecStructType @ Type.)
  identity: 'std/testing-scenario-case-spec-struct
  .element?: scenario-case-spec?)

(define-type (ScenarioAssertionSpecStructType @ Type.)
  identity: 'std/testing-scenario-assertion-spec-struct
  .element?: scenario-assertion-spec?)

;; Sealed `:clan/poo/type` Record Contracts (`REQ-DLTS-5`, ZERO `Any`).
(define-type ScenarioServerTargetContract
  (.cc (Record base-url: [String]
               config-dir: [OptionalStringType]
               api-key: [OptionalStringType]
               timeout-sec: [PositiveInt]
               require-zero-restarts?: [Bool])
       identity: 'std/testing-scenario-server-target
       sealed: #t))

(define-type ScenarioAssertionSpecContract
  (.cc (Record kind: [AssertionKindSymbol]
               path: [OptionalListType]
               expected: [DomainValueType]
               contrast: [OptionalStringType]
               min-val: [OptionalRealType]
               max-val: [OptionalRealType]
               description: [String])
       identity: 'std/testing-scenario-assertion-spec
       sealed: #t))

(define-type ScenarioCaseSpecContract
  (.cc (Record case-id: [String]
               title: [String]
               objective: [String]
               model: [OptionalStringType]
               endpoint: [AdmittedRouteSymbol]
               stream?: [Bool]
               prompt: [OptionalStringType]
               system-prompt: [OptionalStringType]
               messages: [OptionalListType]
               conversation-id: [OptionalStringType]
               decision-request: [OptionalHashType]
               fact-updates: [OptionalListType]
               dynamic-config-overlay: [OptionalHashType]
               assertions: [(List ScenarioAssertionSpecStructType)]
               tags: [(List String)])
       identity: 'std/testing-scenario-case-spec
       sealed: #t))

(define-type ScenarioSuiteManifestContract
  (.cc (Record suite-id: [String]
               title: [String]
               description: [String]
               target-model: [String]
               protocol: [Symbol]
               fixture-dir: [String]
               dynamic-config-path: [OptionalStringType]
               dynamic-config: [OptionalHashType]
               cases: [(List ScenarioCaseSpecStructType)])
       identity: 'std/testing-scenario-suite-manifest
       sealed: #t))

(define-type ScenarioCaseReportContract
  (.cc (Record case-id: [String]
               title: [String]
               objective: [String]
               model: [String]
               prompt-summary: [String]
               endpoint: [AdmittedRouteSymbol]
               http-status: [NonNegativeInt]
               passed?: [Bool]
               latency-ms: [ScenarioRealType]
               observed-content: [String]
               observed-tier: [String]
               observed-winner: [String]
               observed-probability: [ScenarioRealType]
               world-epoch: [NonNegativeInt]
               policy-epoch: [NonNegativeInt]
               stale-serves: [NonNegativeInt]
               weight-reloads: [NonNegativeInt]
               fact-projection-mode: [String]
               assertion-results: [(List ScenarioAssertionResultStructType)]
               error-message: [OptionalStringType])
       identity: 'std/testing-scenario-case-report
       sealed: #t))

(define-type ScenarioSuiteReportContract
  (.cc (Record suite-id: [String]
               title: [String]
               server-url: [String]
               target-model: [String]
               total-cases: [NonNegativeInt]
               passed-cases: [NonNegativeInt]
               failed-cases: [NonNegativeInt]
               passed?: [Bool]
               server-restarts: [NonNegativeInt]
               weight-reloads-delta: [NonNegativeInt]
               total-latency-ms: [ScenarioRealType]
               case-reports: [(List ScenarioCaseReportStructType)])
       identity: 'std/testing-scenario-suite-report
       sealed: #t))

(define-type ScenarioTestingSuiteEngineContract
  (.cc (.mix (Record feature-name: [(Exactly 'declarative-live-testing-suite)]
                     implementation-name: [Symbol]
                     complexity-class: [(Exactly 'O-linear)]
                     zero-ffi?: [(Exactly #t)]
                     zero-ulp-exact?: [(Exactly #t)]
                     describe: [(.cc Function. inputs: [] outputs: [OptionalListType])]
                     assert-contract!: [(.cc Function. inputs: [] outputs: [Object])]
                     admissible?: [(.cc Function. inputs: [Object] outputs: [Bool])]
                     capabilities: [(.cc Function. inputs: [] outputs: [OptionalListType])]
                     diagnostics: [(.cc Function. inputs: [Object] outputs: [OptionalListType])]
                     execute: [(.cc Function. inputs: [Object] outputs: [LifecycleResultType])]
                     specialize-for: [(.cc Function. inputs: [Object] outputs: [OptionalListType])]
                     admitted-route?: [(.cc Function. inputs: [String] outputs: [Bool])]
                     load-fixture-suite: [(.cc Function. inputs: [String] outputs: [ScenarioSuiteManifestStructType])]
                     run-live-suite!: [(.cc Function. inputs: [ScenarioServerTargetStructType ScenarioSuiteManifestStructType] outputs: [ScenarioSuiteReportStructType])]
                     format-report: [(.cc Function. inputs: [ScenarioSuiteReportStructType] outputs: [String])])
             EngineProtocolContract)
       identity: 'std/testing-live-suite-engine
       sealed: #t))

;; POO Record projections enforcing `sealed: #t` contracts on structs.
(def (scenario-server-target->poo (t : scenario-server-target))
  (let ((obj (.o base-url: (scenario-server-target-base-url t)
                 config-dir: (scenario-server-target-config-dir t)
                 api-key: (scenario-server-target-api-key t)
                 timeout-sec: (scenario-server-target-timeout-sec t)
                 require-zero-restarts?: (scenario-server-target-require-zero-restarts? t))))
    (unless (element? ScenarioServerTargetContract obj)
      (error "ScenarioServerTargetContract violation" obj))
    obj))

(def (scenario-case-report->poo (r : scenario-case-report))
  (let ((obj (.o case-id: (scenario-case-report-case-id r)
                 title: (scenario-case-report-title r)
                 objective: (scenario-case-report-objective r)
                 model: (scenario-case-report-model r)
                 prompt-summary: (scenario-case-report-prompt-summary r)
                 endpoint: (scenario-case-report-endpoint r)
                 http-status: (scenario-case-report-http-status r)
                 passed?: (scenario-case-report-passed? r)
                 latency-ms: (scenario-case-report-latency-ms r)
                 observed-content: (scenario-case-report-observed-content r)
                 observed-tier: (scenario-case-report-observed-tier r)
                 observed-winner: (scenario-case-report-observed-winner r)
                 observed-probability: (scenario-case-report-observed-probability r)
                 world-epoch: (scenario-case-report-world-epoch r)
                 policy-epoch: (scenario-case-report-policy-epoch r)
                 stale-serves: (scenario-case-report-stale-serves r)
                 weight-reloads: (scenario-case-report-weight-reloads r)
                 fact-projection-mode: (scenario-case-report-fact-projection-mode r)
                 assertion-results: (scenario-case-report-assertion-results r)
                 error-message: (scenario-case-report-error-message r))))
    (unless (element? ScenarioCaseReportContract obj)
      (error "ScenarioCaseReportContract violation" obj))
    obj))

(def (scenario-suite-report->poo (r : scenario-suite-report))
  (let ((obj (.o suite-id: (scenario-suite-report-suite-id r)
                 title: (scenario-suite-report-title r)
                 server-url: (scenario-suite-report-server-url r)
                 target-model: (scenario-suite-report-target-model r)
                 total-cases: (scenario-suite-report-total-cases r)
                 passed-cases: (scenario-suite-report-passed-cases r)
                 failed-cases: (scenario-suite-report-failed-cases r)
                 passed?: (scenario-suite-report-passed? r)
                 server-restarts: (scenario-suite-report-server-restarts r)
                 weight-reloads-delta: (scenario-suite-report-weight-reloads-delta r)
                 total-latency-ms: (scenario-suite-report-total-latency-ms r)
                 case-reports: (scenario-suite-report-case-reports r))))
    (unless (element? ScenarioSuiteReportContract obj)
      (error "ScenarioSuiteReportContract violation" obj))
    obj))
