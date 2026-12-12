;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Type Contracts & Typed Reports for the Modular Decode Engine
;;; (`runtime/decode/types.ss`).
;;;
;;; Grounded directly in:
;;;   - Lean 4: `dev/proofs/lean/SpeculativeDecodeEngine.lean` (Theorems 1-5)
;;;   - Quint:  `dev/proofs/quint/speculative-decode-engine/speculative_decode_engine.qnt`

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Object String List Bool)
        (only-in :clan/poo/number Integer Real)
        :tao3k/kontinuum/std/algorithms/spec-roofline)

(export
  DecodeStrategyContract
  (struct-out decode-telemetry)
  (struct-out roofline-estimate)
  (struct-out moe-model-hw-spec)
  DecodeTelemetryType
  RooflineEstimateType
  MoeModelHwSpecType
  DecodeEngineScopeType)

;; L1 JSON+POO Contract for declarative decode strategies (`json-proto`).
;; Absent JSON keys inherit cleanly via POO prototype composition over `DecodeBase.`.
(define-type DecodeStrategyContract
  (.cc (Record
        name:              [String default: "lossless-spec"]
        mode:              [String default: "spec-linear"]  ; "b1" | "spec-linear" | "spec-tree" | "turbo-graded-k"
        lossless?:         [Bool default: #t]
        max-batch:         [Integer default: 32]
        max-gamma:         [Integer default: 15]
        init-gamma:        [Integer default: 4]
        enable-suffix?:    [Bool default: #t]
        suffix-min-n:      [Integer default: 2]
        suffix-max-n:      [Integer default: 8]
        enable-mtp?:       [Bool default: #f]
        enable-self-draft?:[Bool default: #f]
        self-draft-topk:   [Integer default: 2]
        enable-tree?:      [Bool default: #f]
        tree-branch:       [Integer default: 2]
        graded-topk:       [Integer default: 0]             ; 0 = full lossless model top-k
        expert-budget:     [Integer default: 0]             ; 0 = lossless uncapped; >0 = EMMU-KV + Ascent budget
        use-ascent-causal?:[Bool default: #t]               ; certify trees & expert budgets via :gerbil-ascent
        use-scheme-amx?:   [Bool default: #t]               ; synthesize AMX PSOs via kernel/tile-pipeline/graph-amx-algebra
        verify-bw-gbps:    [Real default: 165.0]
        persistent-rpc?:   [Bool default: #t]
        description:       [String default: "Model-blind speculative decode strategy"])
       identity: 'decode-engine/strategy-contract
       sealed: #t))

(defstruct decode-telemetry
  ((strategy-name   : :string)
   (lossless?       : :boolean)
   (tokens-emitted  : :fixnum)
   (waves           : :fixnum)
   (draft-proposed  : :fixnum)
   (draft-accepted  : :fixnum)
   (full-accepts    : :fixnum)
   (rollbacks       : :fixnum)
   (final-gamma     : :fixnum)
   (avg-accept-len  : :flonum)
   (elapsed-ms      : :flonum)
   (e2e-tps         : :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#decode-telemetry)

(define-type (DecodeTelemetryType @ Type.)
  .element?: decode-telemetry?)

(define-type (RooflineEstimateType @ Type.)
  .element?: roofline-estimate?)

(define-type (MoeModelHwSpecType @ Type.)
  .element?: moe-model-hw-spec?)

(define-type DecodeEngineScopeType
  (.cc (Record
        registered-decode-strategies: [(.cc Function. inputs: [] outputs: [(List String)])]
        resolve-decode-strategy:      [(.cc Function. inputs: [String] outputs: [DecodeStrategyContract])]
        estimate-decode-roofline:     [(.cc Function. inputs: [MoeModelHwSpecType Integer Real Real] optional: [Real Integer] outputs: [RooflineEstimateType])]
        run-decode-lossless-parity-check: [(.cc Function. inputs: [String] optional: [Integer] outputs: [DecodeTelemetryType])]
        speculative-draft:       [Object optional: #t]
        epistemic-wave-governor: [Object optional: #t]
        unified-wave-compiler:   [Object optional: #t]
        geometric-wave-horizon:  [Object optional: #t]
        structural-grammar:      [Object optional: #t]
        jacobi-lookahead:        [Object optional: #t]
        epistemic-orchestrator:  [Object optional: #t]
        epistemic-bridge:        [Object optional: #t]
        mcone-stratum:           [Object optional: #t]
        serving-regime-mop:      [Object optional: #t]
        structural-cone-spec:    [Object optional: #t]
        mcone-hole-mop:          [Object optional: #t]
        bitplane-fastweight:     [Object optional: #t]
        sampler-config:          [Object optional: #t]
        plan-repair-verifier:      [Object optional: #t]
        compute-dag-installer:     [Object optional: #t]
        kbp-bilinear-decoder:      [Object optional: #t]
        epistemic-slot-slab:       [Object optional: #t]
        epistemic-frame-scheduler: [Object optional: #t]
        dense-router:              [Object optional: #t]
        expert-planner:            [Object optional: #t]
        gguf-tokenizer:            [Object optional: #t]
        wavefront-runtime:         [Object optional: #t]
        spine-lda-wavefront:       [Object optional: #t]
        core-schedulers:           [Object optional: #t]
        elastic-wavefront-moe:     [Object optional: #t]
        spine-migration:           [Object optional: #t]
        spec-verify-lanes:         [Object optional: #t])
       identity: 'decode-engine/scope
       sealed: #t))
