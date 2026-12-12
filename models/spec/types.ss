;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Strictly Typed Gerbil v0.19 MOP + Sealed Gerbil-POO Contracts for the
;;; Pluggable `Models` Yuanxu Mount (ADR-0005 & ADR-0006 Step B).
;;; Strictly ZERO `Any` / `:t` types anywhere in this module.
(import (only-in :clan/poo/object .cc .@ .o)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol String Object List element?)
        (only-in :clan/poo/number Integer Real)
        :clan/poo/types/object-contract)
(export (struct-out model-arch-config)
        (struct-out model-tensor-binding)
        AttentionKindSymbol
        RopeStyleSymbol
        NormKindSymbol
        ActivationKindSymbol
        StateKindSymbol
        WeightDtypeSymbol
        ContainerFormatSymbol
        ModelFamilySymbol
        ModelArchConfigType
        ModelTensorBindingType
        ModelSpecContract
        ModelSpecPrototypeType
        ModelSpecScopeType)

(def (attention-kind? x) => :boolean
  (if (memq x '(mha gqa mla sparse-mla deltanet hybrid-deltanet)) #t #f))
(def (rope-style? x) => :boolean (if (memq x '(neox interleaved yarn none)) #t #f))
(def (norm-kind? x) => :boolean (if (memq x '(rmsnorm rmsnorm-qk layernorm)) #t #f))
(def (activation-kind? x) => :boolean (if (memq x '(swiglu geglu gelu)) #t #f))
(def (state-kind-sym? x) => :boolean (if (memq x '(paged-kv mla-latent ssm-snapshot)) #t #f))
(def (weight-dtype-sym? x) => :boolean
  (if (memq x '(f32 f16 bf16 fp8_e4m3 fp8_e5m2 q8_0 q4_0 q4_k_m q6_k awq_int4 mxfp4 ptq1_0)) #t #f))
(def (container-format-sym? x) => :boolean (if (memq x '(safetensors gguf)) #t #f))
(def (model-family-sym? x) => :boolean
  (if (memq x '(qwen2 qwen3 llama mla-moe gqa-moe hybrid-ssm)) #t #f))

;; Sealed runtime configuration record instantiated from a POO `ModelSpec.` prototype.
(defstruct model-arch-config
  ((family              :~ model-family-sym? :- :symbol)
   (name                :  :string)
   (n-layers            :  :fixnum)
   (hidden-dim          :  :fixnum)
   (n-heads             :  :fixnum)
   (n-kv-heads          :  :fixnum)
   (head-dim            :  :fixnum)
   (ffn-dim             :  :fixnum)
   (vocab-size          :  :fixnum)
   (attention-kind      :~ attention-kind? :- :symbol)
   (rope-style          :~ rope-style? :- :symbol)
   (norm-kind           :~ norm-kind? :- :symbol)
   (activation-kind     :~ activation-kind? :- :symbol)
   (state-kind          :~ state-kind-sym? :- :symbol)
   (has-qkv-bias?       :  :boolean)
   (has-qk-norm?        :  :boolean)
   (tie-word-embeddings? : :boolean)
   (rms-eps             :  :flonum)
   (rope-theta          :  :flonum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#model-arch-config)

;; Canonical HF Safetensors <-> GGUF tensor name mapping for one logical weight slot.
(defstruct model-tensor-binding
  ((role     : :symbol)
   (hf-name  : :string)
   (gguf-name : :string)
   (optional? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#model-tensor-binding)

(define-type AttentionKindSymbol
  (Or (Exactly 'mha) (Exactly 'gqa) (Exactly 'mla) (Exactly 'sparse-mla)
      (Exactly 'deltanet) (Exactly 'hybrid-deltanet)))
(define-type RopeStyleSymbol (Or (Exactly 'neox) (Exactly 'interleaved) (Exactly 'yarn) (Exactly 'none)))
(define-type NormKindSymbol (Or (Exactly 'rmsnorm) (Exactly 'rmsnorm-qk) (Exactly 'layernorm)))
(define-type ActivationKindSymbol (Or (Exactly 'swiglu) (Exactly 'geglu) (Exactly 'gelu)))
(define-type StateKindSymbol (Or (Exactly 'paged-kv) (Exactly 'mla-latent) (Exactly 'ssm-snapshot)))
(define-type WeightDtypeSymbol
  (Or (Exactly 'f32) (Exactly 'f16) (Exactly 'bf16)
      (Exactly 'fp8_e4m3) (Exactly 'fp8_e5m2)
      (Exactly 'q8_0) (Exactly 'q4_0) (Exactly 'q4_k_m) (Exactly 'q6_k)
      (Exactly 'awq_int4) (Exactly 'mxfp4) (Exactly 'ptq1_0)))
(define-type ContainerFormatSymbol (Or (Exactly 'safetensors) (Exactly 'gguf)))
(define-type ModelFamilySymbol
  (Or (Exactly 'qwen2) (Exactly 'qwen3) (Exactly 'llama)
      (Exactly 'mla-moe) (Exactly 'gqa-moe) (Exactly 'hybrid-ssm)))

(define-type (ModelArchConfigType @ Type.)
  .element?: model-arch-config?)

(define-type (ModelTensorBindingType @ Type.)
  .element?: model-tensor-binding?)

(def ModelSpecContract
  (.cc ObjectContract.
       identity: 'kontinuum.model-spec
       responsibilities:
       (.o family: ModelFamilySymbol
           name: String
           n-layers: Integer
           hidden-dim: Integer
           n-heads: Integer
           n-kv-heads: Integer
           ffn-dim: Integer
           vocab-size: Integer
           attention-kind: AttentionKindSymbol
           rope-style: RopeStyleSymbol
           norm-kind: NormKindSymbol
           activation-kind: ActivationKindSymbol
           state-kind: StateKindSymbol
           has-qkv-bias?: Bool
           has-qk-norm?: Bool
           tie-word-embeddings?: Bool
           rms-eps: Real
           rope-theta: Real)))

(define-type (ModelSpecPrototypeType @ Type.)
  .element?: (lambda (x) (element? ModelSpecContract x)))

(define-type ModelSpecScopeType
  (.cc (Record ModelSpec.: [Object]
               TransformerSpec.: [Object]
               model-spec->config:
                 [(.cc Function. inputs: [ModelSpecPrototypeType] outputs: [ModelArchConfigType])]
               model-spec-kv-block-bytes:
                 [(.cc Function. inputs: [ModelArchConfigType Integer WeightDtypeSymbol] outputs: [Integer])]
               model-spec-tensor-bindings:
                 [(.cc Function. inputs: [ModelArchConfigType Integer] outputs: [(List ModelTensorBindingType)])]
               model-spec-resolve-tensor-name:
                 [(.cc Function. inputs: [ModelArchConfigType ContainerFormatSymbol Symbol Integer] outputs: [String])])
       identity: 'models-spec/scope
       sealed: #t))
