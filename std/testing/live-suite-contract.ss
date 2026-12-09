;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Contracts for Declarative Live-Server Testing Suites
;;; (`std/testing/live-suite-contract.ss`, Ceiling XXXVI).
;;;
;;; Formal anchors:
;;;   - Design Spec: `docs/designs/declarative-live-testing-suite-architecture.org`
;;;   - SysML v2:    `dev/sysml/compiler/structural-context/declarative-live-testing-suite.sysml` (`REQ-DLTS-1..5`)
;;;   - Lean 4:      `dev/proofs/lean/DeclarativeLiveTestingSuiteSafety.lean`
;;;   - Quint:       `dev/proofs/quint/declarative_live_testing_suite_spec.qnt`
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
        "../contracts/types.ss")

(export
  AdmittedRouteSymbol
  AssertionKindSymbol
  OptionalStringType
  OptionalHashType
  OptionalListType
  OptionalRealType
  LiveServerTargetContract
  LiveAssertionSpecContract
  LiveCaseSpecContract
  LiveSuiteManifestContract
  LiveCaseReportContract
  LiveSuiteReportContract
  LiveTestingSuiteEngineContract
  LiveServerTargetStructType
  LiveSuiteManifestStructType
  LiveSuiteReportStructType
  LiveCaseReportStructType
  LiveAssertionResultStructType
  LiveCaseSpecStructType
  (struct-out live-server-target)
  (struct-out live-assertion-spec)
  (struct-out live-case-spec)
  (struct-out live-suite-manifest)
  (struct-out live-assertion-result)
  (struct-out live-case-report)
  (struct-out live-suite-report)
  admitted-route-string?
  route-string->symbol
  route-symbol->string
  assert-admitted-live-route!
  live-server-target->poo
  live-case-report->poo
  live-suite-report->poo)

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

(define-type (LiveRealType @ Type.)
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

(def (assert-admitted-live-route! path)
  (let ((sym (route-string->symbol path)))
    (unless sym
      (error "REQ-DLTS-1 violation: route outside sealed 5-route OpenAI surface" path))
    sym))

;; Typed structs for zero-overhead execution inside `live-suite-runner.ss`.
(defstruct live-server-target
  (base-url config-dir api-key timeout-sec require-zero-restarts?)
  final: #t)

(defstruct live-assertion-spec
  (kind path expected contrast min-val max-val description)
  final: #t)

(defstruct live-case-spec
  (case-id title objective model endpoint stream?
   prompt system-prompt messages conversation-id
   decision-request fact-updates dynamic-config-overlay
   extra-payload assertions tags)
  final: #t)

(defstruct live-suite-manifest
  (suite-id title description target-model protocol
   fixture-dir dynamic-config-path dynamic-config cases)
  final: #t)

(defstruct live-assertion-result
  (kind description passed? expected observed message)
  final: #t)

(defstruct live-case-report
  (case-id title objective model prompt-summary endpoint stream?
   http-status passed? latency-ms observed-content observed-tier
   observed-winner observed-probability world-epoch policy-epoch
   stale-serves weight-reloads fact-projection-mode
   assertion-results error-message)
  final: #t)

(defstruct live-suite-report
  (suite-id title server-url target-model
   total-cases passed-cases failed-cases passed?
   server-restarts weight-reloads-delta total-latency-ms
   case-reports)
  final: #t)

(define-type (LiveServerTargetStructType @ Type.)
  identity: 'std/testing-live-server-target-struct
  .element?: live-server-target?)

(define-type (LiveSuiteManifestStructType @ Type.)
  identity: 'std/testing-live-suite-manifest-struct
  .element?: live-suite-manifest?)

(define-type (LiveSuiteReportStructType @ Type.)
  identity: 'std/testing-live-suite-report-struct
  .element?: live-suite-report?)

(define-type (LiveCaseReportStructType @ Type.)
  identity: 'std/testing-live-case-report-struct
  .element?: live-case-report?)

(define-type (LiveAssertionResultStructType @ Type.)
  identity: 'std/testing-live-assertion-result-struct
  .element?: live-assertion-result?)

(define-type (LiveCaseSpecStructType @ Type.)
  identity: 'std/testing-live-case-spec-struct
  .element?: live-case-spec?)

(define-type (LiveAssertionSpecStructType @ Type.)
  identity: 'std/testing-live-assertion-spec-struct
  .element?: live-assertion-spec?)

;; Sealed `:clan/poo/type` Record Contracts (`REQ-DLTS-5`, ZERO `Any`).
(define-type LiveServerTargetContract
  (.cc (Record base-url: [String]
               config-dir: [OptionalStringType]
               api-key: [OptionalStringType]
               timeout-sec: [PositiveInt]
               require-zero-restarts?: [Bool])
       identity: 'std/testing-live-server-target
       sealed: #t))

(define-type LiveAssertionSpecContract
  (.cc (Record kind: [AssertionKindSymbol]
               path: [OptionalListType]
               expected: [DomainValueType]
               contrast: [OptionalStringType]
               min-val: [OptionalRealType]
               max-val: [OptionalRealType]
               description: [String])
       identity: 'std/testing-live-assertion-spec
       sealed: #t))

(define-type LiveCaseSpecContract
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
               assertions: [(List LiveAssertionSpecStructType)]
               tags: [(List String)])
       identity: 'std/testing-live-case-spec
       sealed: #t))

(define-type LiveSuiteManifestContract
  (.cc (Record suite-id: [String]
               title: [String]
               description: [String]
               target-model: [String]
               protocol: [Symbol]
               fixture-dir: [String]
               dynamic-config-path: [OptionalStringType]
               dynamic-config: [OptionalHashType]
               cases: [(List LiveCaseSpecStructType)])
       identity: 'std/testing-live-suite-manifest
       sealed: #t))

(define-type LiveCaseReportContract
  (.cc (Record case-id: [String]
               title: [String]
               objective: [String]
               model: [String]
               prompt-summary: [String]
               endpoint: [AdmittedRouteSymbol]
               http-status: [NonNegativeInt]
               passed?: [Bool]
               latency-ms: [LiveRealType]
               observed-content: [String]
               observed-tier: [String]
               observed-winner: [String]
               observed-probability: [LiveRealType]
               world-epoch: [NonNegativeInt]
               policy-epoch: [NonNegativeInt]
               stale-serves: [NonNegativeInt]
               weight-reloads: [NonNegativeInt]
               fact-projection-mode: [String]
               assertion-results: [(List LiveAssertionResultStructType)]
               error-message: [OptionalStringType])
       identity: 'std/testing-live-case-report
       sealed: #t))

(define-type LiveSuiteReportContract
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
               total-latency-ms: [LiveRealType]
               case-reports: [(List LiveCaseReportStructType)])
       identity: 'std/testing-live-suite-report
       sealed: #t))

(define-type LiveTestingSuiteEngineContract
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
                     load-fixture-suite: [(.cc Function. inputs: [String] outputs: [LiveSuiteManifestStructType])]
                     run-live-suite!: [(.cc Function. inputs: [LiveServerTargetStructType LiveSuiteManifestStructType] outputs: [LiveSuiteReportStructType])]
                     format-report: [(.cc Function. inputs: [LiveSuiteReportStructType] outputs: [String])])
             EngineProtocolContract)
       identity: 'std/testing-live-suite-engine
       sealed: #t))

;; POO Record projections enforcing `sealed: #t` contracts on structs.
(def (live-server-target->poo (t : live-server-target))
  (let ((obj (.o base-url: (live-server-target-base-url t)
                 config-dir: (live-server-target-config-dir t)
                 api-key: (live-server-target-api-key t)
                 timeout-sec: (live-server-target-timeout-sec t)
                 require-zero-restarts?: (live-server-target-require-zero-restarts? t))))
    (unless (element? LiveServerTargetContract obj)
      (error "LiveServerTargetContract violation" obj))
    obj))

(def (live-case-report->poo (r : live-case-report))
  (let ((obj (.o case-id: (live-case-report-case-id r)
                 title: (live-case-report-title r)
                 objective: (live-case-report-objective r)
                 model: (live-case-report-model r)
                 prompt-summary: (live-case-report-prompt-summary r)
                 endpoint: (live-case-report-endpoint r)
                 http-status: (live-case-report-http-status r)
                 passed?: (live-case-report-passed? r)
                 latency-ms: (live-case-report-latency-ms r)
                 observed-content: (live-case-report-observed-content r)
                 observed-tier: (live-case-report-observed-tier r)
                 observed-winner: (live-case-report-observed-winner r)
                 observed-probability: (live-case-report-observed-probability r)
                 world-epoch: (live-case-report-world-epoch r)
                 policy-epoch: (live-case-report-policy-epoch r)
                 stale-serves: (live-case-report-stale-serves r)
                 weight-reloads: (live-case-report-weight-reloads r)
                 fact-projection-mode: (live-case-report-fact-projection-mode r)
                 assertion-results: (live-case-report-assertion-results r)
                 error-message: (live-case-report-error-message r))))
    (unless (element? LiveCaseReportContract obj)
      (error "LiveCaseReportContract violation" obj))
    obj))

(def (live-suite-report->poo (r : live-suite-report))
  (let ((obj (.o suite-id: (live-suite-report-suite-id r)
                 title: (live-suite-report-title r)
                 server-url: (live-suite-report-server-url r)
                 target-model: (live-suite-report-target-model r)
                 total-cases: (live-suite-report-total-cases r)
                 passed-cases: (live-suite-report-passed-cases r)
                 failed-cases: (live-suite-report-failed-cases r)
                 passed?: (live-suite-report-passed? r)
                 server-restarts: (live-suite-report-server-restarts r)
                 weight-reloads-delta: (live-suite-report-weight-reloads-delta r)
                 total-latency-ms: (live-suite-report-total-latency-ms r)
                 case-reports: (live-suite-report-case-reports r))))
    (unless (element? LiveSuiteReportContract obj)
      (error "LiveSuiteReportContract violation" obj))
    obj))
