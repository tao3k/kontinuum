;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for Native Zero-Python Looped Recurrent
;;; Latent Depth (`Looped-Qwen3.8-27B`), Pass-Indexed Hybrid KV/DeltaNet COW,
;;; and Executable `PTQ1_0` + FWHT Reference Oracles (`Models.looped-depth`).
;;; Strictly ZERO `Any` / `:t` types.
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Or Exactly Bool Symbol String Object)
        (only-in :clan/poo/number Integer Real)
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/hybrid-ssm/types)
(export (struct-out looped-depth-config)
        LoopSegmentSymbol
        LoopedDepthConfigType
        SchemeVectorType
        SchemeListType
        LoopedDepthScopeType)

(def (loop-segment-sym? x) => :boolean
  (if (memq x '(prelude core coda)) #t #f))

(defstruct looped-depth-config
  ((core-start        : :fixnum)
   (core-end          : :fixnum)
   (max-passes        : :fixnum)
   (active-passes     : :fixnum)
   (entry-rank        : :fixnum)
   (mixer-rank        : :fixnum)
   (lora-rank         : :fixnum)
   (lora-alpha        : :flonum)
   (coda-lora-layers  : :fixnum)
   (loop-cd-omega     : :flonum)
   (loop-cd-ref-first? : :boolean)
   (loop-cd-rms-match? : :boolean)
   (hadamard-block    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#looped-depth-config)

(define-type LoopSegmentSymbol
  (Or (Exactly 'prelude) (Exactly 'core) (Exactly 'coda)))

(define-type (LoopedDepthConfigType @ Type.)
  .element?: looped-depth-config?)

(define-type (SchemeVectorType @ Type.)
  .element?: vector?)

(define-type (SchemeListType @ Type.)
  .element?: list?)

(define-type LoopedDepthScopeType
  (.cc (Record LoopedRecurrentDepthSpec.: [Object]
               LoopedQwen38-27B-Spec.: [Object]
               build-looped-depth-config:
                 [(.cc Function.
                       inputs: [Integer Integer Integer Integer Integer Integer Integer Real Integer Real Bool Bool Integer]
                       outputs: [LoopedDepthConfigType])]
               looped-total-cache-slots:
                 [(.cc Function. inputs: [Integer LoopedDepthConfigType] outputs: [Integer])]
               looped-slot-for-layer:
                 [(.cc Function.
                       inputs: [LoopedDepthConfigType LoopSegmentSymbol Integer Integer]
                       outputs: [Integer])]
               looped-hybrid-slab-bytes:
                 [(.cc Function.
                       inputs: [DeltanetSsmConfigType LoopedDepthConfigType Integer Integer WeightDtypeSymbol]
                       outputs: [Integer])]
               looped-pass-escalation-admissible?:
                 [(.cc Function. inputs: [Integer Integer] outputs: [Bool])]
               looped-27b-memory-budget-mb:
                 [(.cc Function. inputs: [WeightDtypeSymbol Integer Integer] outputs: [Integer])]
               qwen35-hybrid-cow-budget-mb:
                 [(.cc Function. inputs: [WeightDtypeSymbol Integer Integer Integer] outputs: [Integer])]
               ptq1-quantize-block-oracle:
                 [(.cc Function. inputs: [SchemeVectorType] outputs: [SchemeVectorType])]
               ptq1-dequant-block-oracle:
                 [(.cc Function. inputs: [SchemeVectorType] outputs: [SchemeVectorType])]
               ptq1-lut-equivalence-oracle:
                 [(.cc Function. inputs: [] outputs: [Bool])]
               fwht-block-oracle:
                 [(.cc Function. inputs: [SchemeVectorType SchemeVectorType Integer Bool] outputs: [SchemeVectorType])]
               qwen35-gdn-v-perm-oracle:
                 [(.cc Function. inputs: [SchemeVectorType Integer Integer Integer Bool] outputs: [SchemeVectorType])]
               qwen35-attn-qg-split-gate-oracle:
                 [(.cc Function. inputs: [SchemeVectorType SchemeVectorType Integer Integer] outputs: [SchemeVectorType])]
               qwen35-partial-rope-oracle:
                 [(.cc Function. inputs: [SchemeVectorType Integer Integer Integer Real] outputs: [SchemeVectorType])]
               workspace-entry-oracle:
                 [(.cc Function.
                       inputs: [SchemeVectorType SchemeVectorType SchemeVectorType SchemeVectorType SchemeVectorType SchemeVectorType SchemeVectorType SchemeVectorType]
                       outputs: [SchemeVectorType])]
               cross-pass-mixer-oracle:
                 [(.cc Function.
                       inputs: [SchemeVectorType SchemeVectorType SchemeVectorType SchemeVectorType SchemeVectorType SchemeVectorType SchemeVectorType]
                       outputs: [SchemeVectorType])]
               loop-cd-hidden-oracle:
                 [(.cc Function. inputs: [SchemeVectorType SchemeVectorType Real Bool] outputs: [SchemeVectorType])]
               emit-ptq1-kernel-descriptor:
                 [(.cc Function. inputs: [Symbol] outputs: [SchemeListType])])
       identity: 'models-looped-depth/scope
       sealed: #t))
