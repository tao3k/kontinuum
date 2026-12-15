;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed `:clan/poo/type` Contracts for Yuanxu `Benchmarks.temporal-causality`
;;; (`benchmarks/temporal-causality/types.ss`, Ceiling XXXVI).
;;; Strictly ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Function. Symbol String Bool List Exactly)
        :tao3k/kontinuum/std/testing/scenario-suite-contract)

(export
  TemporalCausalitySuiteContract
  TemporalCausalityBenchmarksScopeType)

(define-type TemporalCausalitySuiteContract
  (.cc (Record suite-id: [(Exactly 'temporal-causality-live-suite)]
               zero-ffi?: [(Exactly #t)]
               zero-restart-required?: [(Exactly #t)]
               fixture-dir: [String]
               target-model: [String]
               protocol: [(Exactly 'openai)]
               load-manifest: [(.cc Function. inputs: [] outputs: [ScenarioSuiteManifestStructType])]
               run-against!: [(.cc Function. inputs: [ScenarioServerTargetStructType] outputs: [ScenarioSuiteReportStructType])])
       identity: 'benchmarks/temporal-causality-suite
       sealed: #t))

(define-type TemporalCausalityBenchmarksScopeType
  (.cc (Record suite: [TemporalCausalitySuiteContract]
               fixture-dir: [String]
               case-ids: [(List String)])
       identity: 'benchmarks/temporal-causality-scope
       sealed: #t))
