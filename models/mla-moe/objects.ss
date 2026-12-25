;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Model-Version-Agnostic Orthogonal Frontier Capability Mixins (ADR-0018):
;;;   Attention Axis: GQA(+QK-Norm) | MLA | DSA Sparse-MLA
;;;   FFN Axis:       Dense SwiGLU  | Sparse MoE (Softmax & Sigmoid+Aux-Free Bias)
;;; Composed via Gerbil-POO C4 inheritance with ZERO hardcoded model-version
;;; presets or fixed expert/rank limits.
(import :clan/poo/object
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/spec/objects
        "types.ss")
(export MLASpec.
        SparseMLASpec.
        SparseMoESpec.
        MLAMoESpec.
        SparseMLAMoESpec.
        GQASparseMoESpec.
        build-mla-attention-config
        build-sparse-moe-config
        mla-latent-dim
        mla-latent-slot-bytes
        mla-compression-ratio-x100)

;; Orthogonal Attention-Axis POO mixin: Compressed Multi-Head Latent Attention.
(.def (MLASpec. @ TransformerSpec.)
  family: 'mla-moe
  name: "MLA-Base"
  attention-kind: 'mla
  rope-style: 'interleaved
  norm-kind: 'rmsnorm
  state-kind: 'mla-latent
  has-qkv-bias?: #f
  has-qk-norm?: #f
  sparse-topk-blocks: 0)

;; Orthogonal Attention-Axis POO mixin: DSA Top-K Sparse Latent Block Attention.
(.def (SparseMLASpec. @ MLASpec.)
  name: "Sparse-MLA-DSA-Base"
  attention-kind: 'sparse-mla)

;; Orthogonal FFN-Axis POO mixin: 0-ULP Deterministic Sparse Mixture-of-Experts.
(.def SparseMoESpec.
  moe-routing-kind: 'sigmoid-bias
  moe-norm-topk-prob?: #t)

;; Composed Orthogonal Capability Prototypes (zero hardcoded layer/head/expert counts).
(.def (MLAMoESpec. @ [MLASpec. SparseMoESpec.])
  family: 'mla-moe
  name: "Orthogonal-MLA-MoE")

(.def (SparseMLAMoESpec. @ [SparseMLASpec. SparseMoESpec.])
  family: 'mla-moe
  name: "Orthogonal-Sparse-MLA-MoE")

(.def (GQASparseMoESpec. @ [TransformerSpec. SparseMoESpec.])
  family: 'gqa-moe
  name: "Orthogonal-GQA-QKNorm-MoE"
  attention-kind: 'gqa
  norm-kind: 'rmsnorm-qk
  state-kind: 'paged-kv
  has-qkv-bias?: #f
  has-qk-norm?: #t)

(def (build-mla-attention-config (kv-lora-rank : :fixnum)
                                 (qk-nope-dim : :fixnum)
                                 (qk-rope-dim : :fixnum)
                                 (v-head-dim : :fixnum)
                                 (sparse-topk-blocks : :fixnum)) => mla-attention-config
  (when (or (<= kv-lora-rank 0) (<= qk-nope-dim 0) (<= qk-rope-dim 0) (<= v-head-dim 0)
            (not (= (modulo qk-rope-dim 2) 0)))
    (error "invalid MLA geometry dimensions" kv-lora-rank qk-nope-dim qk-rope-dim v-head-dim))
  (when (or (< sparse-topk-blocks 0) (= sparse-topk-blocks 1))
    (error "invalid DSA sparse-topk-blocks: must be 0 (dense) or >= 2 (sink + tail)" sparse-topk-blocks))
  (make-mla-attention-config kv-lora-rank qk-nope-dim qk-rope-dim v-head-dim sparse-topk-blocks))

(def (build-sparse-moe-config (n-routed-experts : :fixnum)
                              (n-experts-per-tok : :fixnum)
                              (moe-ffn-dim : :fixnum)
                              (shared-ffn-dim : :fixnum)
                              (routing-kind : :symbol)) => sparse-moe-config
  (when (or (<= n-routed-experts 0) (<= n-experts-per-tok 0)
            (> n-experts-per-tok n-routed-experts)
            (<= moe-ffn-dim 0) (< shared-ffn-dim 0))
    (error "invalid Sparse MoE geometry" n-routed-experts n-experts-per-tok moe-ffn-dim shared-ffn-dim))
  (unless (memq routing-kind '(softmax sigmoid-bias))
    (error "unsupported MoE routing kind" routing-kind))
  (make-sparse-moe-config n-routed-experts n-experts-per-tok moe-ffn-dim shared-ffn-dim routing-kind #t))

(def (mla-latent-dim (cfg : mla-attention-config)) => :fixnum
  (let ((r (mla-attention-config-kv-lora-rank cfg))
        (d (mla-attention-config-qk-rope-dim cfg)))
    (if (or (<= r 0) (<= d 0))
      0
      (+ r d))))

(def (mla-latent-slot-bytes (latent-dim : :fixnum) (kv-dtype : :symbol)) => :fixnum
  (cond
   ((<= latent-dim 0) 0)
   ((eq? kv-dtype 'q8_0)
    (if (= (modulo latent-dim 32) 0)
      (+ latent-dim (* 2 (quotient latent-dim 32)))
      0))
   ((eq? kv-dtype 'f32) (* latent-dim 4))
   ((or (eq? kv-dtype 'f16) (eq? kv-dtype 'bf16)) (* latent-dim 2))
   (else 0)))

;; Exact integer compression ratio (x100) of MLA latent KV vs equivalent MHA KV.
(def (mla-compression-ratio-x100 (n-heads : :fixnum)
                                 (head-dim : :fixnum)
                                 (latent-dim : :fixnum)) => :fixnum
  (if (or (<= n-heads 0) (<= head-dim 0) (<= latent-dim 0))
    0
    (quotient (* 2 n-heads head-dim 100) latent-dim)))
