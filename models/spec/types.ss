;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Strictly Typed Gerbil v0.19 MOP + Sealed Gerbil-POO Contracts for the
;;; Pluggable `Models` Yuanxu Mount (ADR-0005 & ADR-0006 Step B).
;;; Strictly ZERO `Any` / `:t` types anywhere in this module.
(import (only-in :clan/poo/object .cc .@ .o force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Bool Or Exactly Symbol String Object List element?)
        (only-in :clan/poo/number Integer Real)
        :clan/poo/types/object-contract)
(export (struct-out model-arch-config)
        (struct-out model-tensor-binding)
        attention-kind?
        rope-style?
        norm-kind?
        activation-kind?
        state-kind-sym?
        weight-dtype-sym?
        container-format-sym?
        model-family-sym?
        model-arch-config-valid?
        model-tensor-binding-valid?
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

(define-type (ModelNonEmptyStringType @ Type.)
  .element?: (lambda (x) (and (string? x) (fx> (string-length x) 0))))

(define-type (ModelPositiveFixnumType @ Type.)
  .element?: (lambda (x) (and (fixnum? x) (fx> x 0))))

(define-type (ModelPositiveFiniteRealType @ Type.)
  .element?: (lambda (x) (and (real? x) (finite? x) (> x 0.0))))

(def (model-arch-config-valid? cfg) => :boolean
  (if (not (model-arch-config? cfg))
    #f
    (using (c cfg :- model-arch-config)
      (and (model-family-sym? c.family)
           (string? c.name) (fx> (string-length c.name) 0)
           (fx> c.n-layers 0)
           (fx> c.hidden-dim 0)
           (fx> c.n-heads 0)
           (fx> c.n-kv-heads 0)
           (fx> c.head-dim 0)
           (fx= (fx* c.n-heads c.head-dim) c.hidden-dim)
           (fx= (fxremainder c.n-heads c.n-kv-heads) 0)
           (fx= (fxremainder c.head-dim 2) 0)
           (fx> c.ffn-dim 0)
           (fx> c.vocab-size 0)
           (attention-kind? c.attention-kind)
           (rope-style? c.rope-style)
           (norm-kind? c.norm-kind)
           (activation-kind? c.activation-kind)
           (state-kind-sym? c.state-kind)
           (finite? c.rms-eps) (> c.rms-eps 0.0)
           (finite? c.rope-theta) (> c.rope-theta 0.0)))))

(def (model-tensor-binding-valid? b) => :boolean
  (if (not (model-tensor-binding? b))
    #f
    (using (tb b :- model-tensor-binding)
      (and (symbol? tb.role)
           (fx> (string-length (symbol->string tb.role)) 0)
           (string? tb.hf-name) (fx> (string-length tb.hf-name) 0)
           (string? tb.gguf-name) (fx> (string-length tb.gguf-name) 0)))))

(define-type (ModelArchConfigType @ Type.)
  .element?: model-arch-config-valid?)

(define-type (ModelTensorBindingType @ Type.)
  .element?: model-tensor-binding-valid?)

(def ModelSpecContract
  (.cc ObjectContract.
       identity: 'kontinuum.model-spec
       responsibilities:
       (.o family: ModelFamilySymbol
           name: ModelNonEmptyStringType
           n-layers: ModelPositiveFixnumType
           hidden-dim: ModelPositiveFixnumType
           n-heads: ModelPositiveFixnumType
           n-kv-heads: ModelPositiveFixnumType
           ffn-dim: ModelPositiveFixnumType
           vocab-size: ModelPositiveFixnumType
           attention-kind: AttentionKindSymbol
           rope-style: RopeStyleSymbol
           norm-kind: NormKindSymbol
           activation-kind: ActivationKindSymbol
           state-kind: StateKindSymbol
           has-qkv-bias?: Bool
           has-qk-norm?: Bool
           tie-word-embeddings?: Bool
           rms-eps: ModelPositiveFiniteRealType
           rope-theta: ModelPositiveFiniteRealType)))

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

;; Eagerly materialize module-level POO types & contracts for race-free concurrent reads.
(for-each force-object
          (list AttentionKindSymbol
                RopeStyleSymbol
                NormKindSymbol
                ActivationKindSymbol
                StateKindSymbol
                WeightDtypeSymbol
                ContainerFormatSymbol
                ModelFamilySymbol
                ModelNonEmptyStringType
                ModelPositiveFixnumType
                ModelPositiveFiniteRealType
                ModelArchConfigType
                ModelTensorBindingType
                ModelSpecContract
                ModelSpecPrototypeType
                ModelSpecScopeType))
