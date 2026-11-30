;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Base Gerbil-POO C4 Model-Family Prototype Hierarchy (`ModelSpec.` ->
;;; `TransformerSpec.`) and Deterministic Tensor-Mapping / KV Sizing Helpers
;;; (ADR-0006 Step B). Strictly ZERO `Any` / `:t` types.
(import :clan/poo/object
        (only-in :clan/poo/type element?)
        (only-in :clan/poo/types/object-contract diagnose)
        "types.ss")
(export ModelSpec.
        TransformerSpec.
        model-spec->config
        model-spec-kv-block-bytes
        model-spec-tensor-bindings
        model-spec-resolve-tensor-name)

;; Root POO C4 prototype for every model architecture hosted on Kontinuum.
(.def ModelSpec.
  family: 'llama
  name: "base-model"
  n-layers: 1
  hidden-dim: 256
  n-heads: 4
  n-kv-heads: 4
  ffn-dim: 512
  vocab-size: 32000
  attention-kind: 'gqa
  rope-style: 'neox
  norm-kind: 'rmsnorm
  activation-kind: 'swiglu
  state-kind: 'paged-kv
  has-qkv-bias?: #f
  has-qk-norm?: #f
  tie-word-embeddings?: #f
  rms-eps: 1e-6
  rope-theta: 10000.0)

;; Decoder-only RMSNorm + RoPE + SwiGLU GQA Transformer mixin inheriting via POO C4.
(.def (TransformerSpec. @ ModelSpec.)
  attention-kind: 'gqa
  norm-kind: 'rmsnorm
  activation-kind: 'swiglu
  state-kind: 'paged-kv)

(def (model-spec->config spec)
  => model-arch-config
  (unless (element? ModelSpecContract spec)
    (error "Invalid ModelSpec prototype" (diagnose ModelSpecContract spec)))
  (let* ((nl (.@ spec n-layers))
         (hd (.@ spec hidden-dim))
         (nh (.@ spec n-heads))
         (nk (.@ spec n-kv-heads))
         (hdim (fxquotient hd nh)))
    (unless (and (fx> nl 0) (fx> hd 0) (fx> nh 0) (fx> nk 0)
                 (fx= (fxremainder hd nh) 0)
                 (fx= (fxremainder nh nk) 0)
                 (fx= (fxremainder hdim 2) 0))
      (error "Invalid ModelSpec dimensions" (.@ spec name) hd nh nk))
    (model-arch-config
      (.@ spec family)
      (.@ spec name)
      nl hd nh nk hdim
      (.@ spec ffn-dim)
      (.@ spec vocab-size)
      (.@ spec attention-kind)
      (.@ spec rope-style)
      (.@ spec norm-kind)
      (.@ spec activation-kind)
      (.@ spec state-kind)
      (.@ spec has-qkv-bias?)
      (.@ spec has-qk-norm?)
      (.@ spec tie-word-embeddings?)
      (exact->inexact (.@ spec rms-eps))
      (exact->inexact (.@ spec rope-theta)))))

;; Exact 64-byte-aligned KV cache slab size matching `kont_model_kv_block_bytes`.
(def (model-spec-kv-block-bytes (cfg : model-arch-config)
                                (tokens-per-block : :fixnum)
                                (kv-dtype : :symbol))
  => :fixnum
  (using (c cfg :- model-arch-config)
    (let* ((kv-dim (fx* c.n-kv-heads c.head-dim))
           (elem-sz (case kv-dtype
                      ((f32) 4)
                      ((f16 bf16) 2)
                      ((fp8_e4m3 fp8_e5m2) 1)
                      (else 2)))
           (raw (fx* c.n-layers (fx* tokens-per-block (fx* 2 (fx* kv-dim elem-sz))))))
      (fxand (fx+ raw 63) (fxnot 63)))))

;; Generate exact HuggingFace Safetensors <-> GGUF tensor name bindings for layer `layer-idx`.
(def (model-spec-tensor-bindings (cfg : model-arch-config) (layer-idx : :fixnum))
  => :list
  (using (c cfg :- model-arch-config)
    (let ((ls (number->string layer-idx)))
      (append
        (list
          (model-tensor-binding 'rms-att
            (string-append "model.layers." ls ".input_layernorm.weight")
            (string-append "blk." ls ".attn_norm.weight") #f)
          (model-tensor-binding 'rms-ffn
            (string-append "model.layers." ls ".post_attention_layernorm.weight")
            (string-append "blk." ls ".ffn_norm.weight") #f)
          (model-tensor-binding 'wq
            (string-append "model.layers." ls ".self_attn.q_proj.weight")
            (string-append "blk." ls ".attn_q.weight") #f)
          (model-tensor-binding 'wk
            (string-append "model.layers." ls ".self_attn.k_proj.weight")
            (string-append "blk." ls ".attn_k.weight") #f)
          (model-tensor-binding 'wv
            (string-append "model.layers." ls ".self_attn.v_proj.weight")
            (string-append "blk." ls ".attn_v.weight") #f)
          (model-tensor-binding 'wo
            (string-append "model.layers." ls ".self_attn.o_proj.weight")
            (string-append "blk." ls ".attn_output.weight") #f)
          (model-tensor-binding 'w-gate
            (string-append "model.layers." ls ".mlp.gate_proj.weight")
            (string-append "blk." ls ".ffn_gate.weight") #f)
          (model-tensor-binding 'w-up
            (string-append "model.layers." ls ".mlp.up_proj.weight")
            (string-append "blk." ls ".ffn_up.weight") #f)
          (model-tensor-binding 'w-down
            (string-append "model.layers." ls ".mlp.down_proj.weight")
            (string-append "blk." ls ".ffn_down.weight") #f))
        (if c.has-qkv-bias?
          (list
            (model-tensor-binding 'bq
              (string-append "model.layers." ls ".self_attn.q_proj.bias")
              (string-append "blk." ls ".attn_q.bias") #f)
            (model-tensor-binding 'bk
              (string-append "model.layers." ls ".self_attn.k_proj.bias")
              (string-append "blk." ls ".attn_k.bias") #f)
            (model-tensor-binding 'bv
              (string-append "model.layers." ls ".self_attn.v_proj.bias")
              (string-append "blk." ls ".attn_v.bias") #f))
          '())
        (if c.has-qk-norm?
          (list
            (model-tensor-binding 'q-norm
              (string-append "model.layers." ls ".self_attn.q_norm.weight")
              (string-append "blk." ls ".attn_q_norm.weight") #f)
            (model-tensor-binding 'k-norm
              (string-append "model.layers." ls ".self_attn.k_norm.weight")
              (string-append "blk." ls ".attn_k_norm.weight") #f))
          '())))))

(def (model-spec-resolve-tensor-name (cfg : model-arch-config)
                                     (fmt : :symbol)
                                     (role : :symbol)
                                     (layer-idx : :fixnum))
  => :string
  (cond
   ((eq? role 'tok-embed) (if (eq? fmt 'gguf) "token_embd.weight" "model.embed_tokens.weight"))
   ((eq? role 'rms-final) (if (eq? fmt 'gguf) "output_norm.weight" "model.norm.weight"))
   ((eq? role 'lm-head)   (if (eq? fmt 'gguf) "output.weight" "lm_head.weight"))
   (else
    (let loop ((bs (model-spec-tensor-bindings cfg layer-idx)))
      (cond
       ((null? bs) (error "Unknown tensor role for ModelSpec" role (model-arch-config-family cfg)))
       ((eq? (model-tensor-binding-role (car bs)) role)
        (if (eq? fmt 'gguf)
          (model-tensor-binding-gguf-name (car bs))
          (model-tensor-binding-hf-name (car bs))))
       (else (loop (cdr bs))))))))
