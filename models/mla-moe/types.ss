;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for Orthogonal Frontier Attention & MoE
;;; Capabilities (`Models.mla-moe`, ADR-0018). Strictly ZERO `Any` types and
;;; ZERO hardcoded model-version presets.
(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Or Exactly Object)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/models/spec/types)
(export (struct-out mla-attention-config)
        (struct-out sparse-moe-config)
        moe-routing-kind-sym?
        mla-rope-dim-valid?
        mla-sparse-topk-blocks-valid?
        mla-attention-config-valid?
        validate-mla-attention-config!
        sparse-moe-config-valid?
        validate-sparse-moe-config!
        MoeRoutingKindSymbol
        MlaAttentionConfigType
        SparseMoeConfigType
        MlaMoeScopeType)

(def (moe-routing-kind-sym? x) => :boolean
  (if (or (eq? x 'softmax) (eq? x 'sigmoid-bias)) #t #f))

(def (mla-rope-dim-valid? d) => :boolean
  (if (and (fixnum? d) (fx> d 0) (fx= (fxand d 1) 0)) #t #f))

(def (mla-sparse-topk-blocks-valid? k) => :boolean
  (if (and (fixnum? k) (or (fx= k 0) (fx>= k 2))) #t #f))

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

(def (mla-attention-config-valid? cfg) => :boolean
  (if (mla-attention-config? cfg)
    (let ((kv-r  (mla-attention-config-kv-lora-rank cfg))
          (nope  (mla-attention-config-qk-nope-dim cfg))
          (rope  (mla-attention-config-qk-rope-dim cfg))
          (vh    (mla-attention-config-v-head-dim cfg))
          (topk  (mla-attention-config-sparse-topk-blocks cfg)))
      (if (and (fixnum? kv-r) (fx> kv-r 0)
               (fixnum? nope) (fx> nope 0)
               (mla-rope-dim-valid? rope)
               (fixnum? vh) (fx> vh 0)
               (mla-sparse-topk-blocks-valid? topk))
        #t
        #f))
    #f))

(def (validate-mla-attention-config! cfg)
  (unless (mla-attention-config-valid? cfg)
    (error "invalid mla-attention-config: dims must be positive, rope even, sparse-topk 0 or >=2" cfg))
  cfg)

(def (sparse-moe-config-valid? cfg) => :boolean
  (if (sparse-moe-config? cfg)
    (let ((e      (sparse-moe-config-n-routed-experts cfg))
          (k      (sparse-moe-config-n-experts-per-tok cfg))
          (mffn   (sparse-moe-config-moe-ffn-dim cfg))
          (sffn   (sparse-moe-config-shared-ffn-dim cfg))
          (rkind  (sparse-moe-config-routing-kind cfg))
          (norm?  (sparse-moe-config-norm-topk-prob? cfg)))
      (if (and (fixnum? e) (fx> e 0)
               (fixnum? k) (fx>= k 1) (fx<= k e)
               (fixnum? mffn) (fx> mffn 0)
               (fixnum? sffn) (fx>= sffn 0)
               (moe-routing-kind-sym? rkind)
               (boolean? norm?))
        #t
        #f))
    #f))

(def (validate-sparse-moe-config! cfg)
  (unless (sparse-moe-config-valid? cfg)
    (error "invalid sparse-moe-config: require 1 <= K <= E, moe-ffn > 0, shared-ffn >= 0" cfg))
  cfg)

(define-type MoeRoutingKindSymbol
  (Or (Exactly 'softmax) (Exactly 'sigmoid-bias)))

(define-type (MlaAttentionConfigType @ Type.)
  .element?: mla-attention-config-valid?)

(define-type (SparseMoeConfigType @ Type.)
  .element?: sparse-moe-config-valid?)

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

(for-each force-object
          (list MoeRoutingKindSymbol
                MlaAttentionConfigType
                SparseMoeConfigType
                MlaMoeScopeType))
