;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for Orthogonal Frontier Attention & MoE
;;; Capabilities (`Models.mla-moe`, ADR-0018). Strictly ZERO `Any` types and
;;; ZERO hardcoded model-version presets.
(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Or Exactly Object)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/models/spec/types)
(export (struct-out mla-attention-config)
        (struct-out sparse-moe-config)
        MoeRoutingKindSymbol
        MlaAttentionConfigType
        SparseMoeConfigType
        MlaMoeScopeType)

(def (moe-routing-kind-sym? x) => :boolean
  (if (memq x '(softmax sigmoid-bias)) #t #f))

;; Orthogonal Attention-Axis capability descriptor (MLA or DSA Sparse-MLA).
(defstruct mla-attention-config
  ((kv-lora-rank       : :fixnum)
   (qk-nope-dim        : :fixnum)
   (qk-rope-dim        : :fixnum)
   (v-head-dim         : :fixnum)
   (sparse-topk-blocks : :fixnum)) ;; 0 = dense MLA; >= 2 = DSA Top-K blocks
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mla-attention-config)

;; Orthogonal FFN-Axis capability descriptor (Sparse MoE with arbitrary E and K).
(defstruct sparse-moe-config
  ((n-routed-experts   : :fixnum)
   (n-experts-per-tok  : :fixnum)
   (moe-ffn-dim        : :fixnum)
   (shared-ffn-dim     : :fixnum)
   (routing-kind       :~ moe-routing-kind-sym? :- :symbol)
   (norm-topk-prob?    : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#sparse-moe-config)

(define-type MoeRoutingKindSymbol
  (Or (Exactly 'softmax) (Exactly 'sigmoid-bias)))

(define-type (MlaAttentionConfigType @ Type.)
  .element?: mla-attention-config?)

(define-type (SparseMoeConfigType @ Type.)
  .element?: sparse-moe-config?)

(define-type MlaMoeScopeType
  (.cc (Record MLASpec.: [Object]
               SparseMLASpec.: [Object]
               SparseMoESpec.: [Object]
               MLAMoESpec.: [Object]
               SparseMLAMoESpec.: [Object]
               GQASparseMoESpec.: [Object]
               build-mla-attention-config:
                 [(.cc Function.
                       inputs: [Integer Integer Integer Integer Integer]
                       outputs: [MlaAttentionConfigType])]
               build-sparse-moe-config:
                 [(.cc Function.
                       inputs: [Integer Integer Integer Integer MoeRoutingKindSymbol]
                       outputs: [SparseMoeConfigType])]
               mla-latent-dim:
                 [(.cc Function. inputs: [MlaAttentionConfigType] outputs: [Integer])]
               mla-latent-slot-bytes:
                 [(.cc Function. inputs: [Integer WeightDtypeSymbol] outputs: [Integer])]
               mla-compression-ratio-x100:
                 [(.cc Function. inputs: [Integer Integer Integer] outputs: [Integer])])
       identity: 'models-mla-moe/scope
       sealed: #t))
