;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Type Contracts & Typed Reports for the Modular Decode Engine
;;; (`runtime/decode/types.ss`).
;;;
;;; Grounded directly in:
;;;   - Decision 54.02: Shannon Predictive Entropy Law, BPAT & Entropy-Gated Trees
;;;   - Lean 4: `dev/proofs/lean/ShannonEntropyBpatRedBlueSafety.lean` (Theorems 1-18)
;;;   - Quint:  `dev/proofs/quint/shannon_entropy_bpat_red_blue_spec.qnt`

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Object String List Bool)
        (only-in :clan/poo/number Integer Real)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor)

(export
  DecodeStrategyContract
  (struct-out decode-telemetry)
  (struct-out entropy-width-decision)
  (struct-out entropy-tree-governor)
  DecodeTelemetryType
  EntropyWidthDecisionType
  EntropyTreeGovernorType
  DecodeEngineScopeType)

;; L1 JSON+POO Contract for declarative decode strategies (`json-proto`).
;; Absent JSON keys inherit cleanly via POO prototype composition over `DecodeBase.`.
(define-type DecodeStrategyContract
  (.cc (Record
        name:              [String default: "entropy-cascaded"]
        mode:              [String default: "spec-tree"]    ; "b1" | "spec-linear" | "spec-tree"
        lossless?:         [Bool default: #t]
        max-batch:         [Integer default: 32]
        max-gamma:         [Integer default: 15]
        init-gamma:        [Integer default: 4]
        enable-suffix?:    [Bool default: #t]
        suffix-min-n:      [Integer default: 2]
        suffix-max-n:      [Integer default: 8]
        enable-mtp?:       [Bool default: #f]
        enable-tree?:      [Bool default: #f]
        tree-branch:       [Integer default: 2]
        expert-budget:     [Integer default: 0]             ; 0 = lossless uncapped; >0 = EMMU-KV + Ascent budget
        use-ascent-causal?:[Bool default: #t]               ; certify trees & expert budgets via :gerbil-ascent
        use-scheme-amx?:   [Bool default: #t]               ; synthesize AMX PSOs via kernel/tile-pipeline
        persistent-rpc?:   [Bool default: #t]
        description:       [String default: "Model-blind lossless Shannon-entropy-governed decode strategy"])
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

(define-type (EntropyWidthDecisionType @ Type.)
  .element?: entropy-width-decision?)

(define-type (EntropyTreeGovernorType @ Type.)
  .element?: entropy-tree-governor?)

(define-type DecodeEngineScopeType
  (.cc (Record
        registered-decode-strategies: [(.cc Function. inputs: [] outputs: [(List String)])]
        resolve-decode-strategy:      [(.cc Function. inputs: [String] outputs: [DecodeStrategyContract])]
        entropy-governed-wave-width:  [(.cc Function. inputs: [EntropyTreeGovernorType Real Object Integer] optional: [Integer Object] outputs: [Integer])]
        run-decode-lossless-parity-check: [(.cc Function. inputs: [String] optional: [Integer] outputs: [DecodeTelemetryType])]
        speculative-draft:       [Object optional: #t]
        epistemic-wave-governor: [Object optional: #t]
        unified-wave-compiler:   [Object optional: #t]
        geometric-wave-horizon:  [Object optional: #t]
        structural-grammar:      [Object optional: #t]
        jacobi-lookahead:        [Object optional: #t]
        epistemic-orchestrator:  [Object optional: #t]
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
        spec-verify-lanes:         [Object optional: #t]
        execution-residency:       [Object optional: #t]
        device-slab:               [Object optional: #t]
        epistemic-annihilation-plane: [Object optional: #t])
       identity: 'decode-engine/scope
       sealed: #t))
