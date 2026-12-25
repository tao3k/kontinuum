;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Llama 3 / 3.1 Model-Family Prototype (`LlamaSpec.`) inheriting via
;;; Gerbil-POO C4 linearization from `TransformerSpec.`.
(import :clan/poo/object
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/spec/objects)
(export LlamaSpec.
        Llama31-8B-Instruct.
        llama31-8b-config
        llama-supported-kv-dtype?
        llama-kv-elem-bytes
        llama-spec-valid?
        validate-llama-spec!
        llama-head-dim
        llama-gqa-group-size
        llama-kv-bytes-per-token)

(.def (LlamaSpec. @ TransformerSpec.)
  family: 'llama
  name: "Llama-Base"
  rope-style: 'interleaved
  norm-kind: 'rmsnorm
  has-qkv-bias?: #f
  has-qk-norm?: #f
  tie-word-embeddings?: #f
  rms-eps: 1e-5
  rope-theta: 500000.0
  vocab-size: 128256)

(.def (Llama31-8B-Instruct. @ LlamaSpec.)
  name: "meta-llama/Llama-3.1-8B-Instruct"
  n-layers: 32
  hidden-dim: 4096
  n-heads: 32
  n-kv-heads: 8
  ffn-dim: 14336)

;; Zero-allocation O(1) KV dtype elem-size dispatch (fail-closed `#f` on unknown dtypes).
(def (llama-kv-elem-bytes dt)
  (cond
    ((eq? dt 'f32) 4)
    ((or (eq? dt 'f16) (eq? dt 'bf16)) 2)
    ((or (eq? dt 'fp8_e4m3) (eq? dt 'fp8_e5m2)) 1)
    (else #f)))

(def (llama-supported-kv-dtype? dt) => :boolean
  (if (llama-kv-elem-bytes dt) #t #f))

(def (%llama-pos-finite-real? x) => :boolean
  (and (real? x) (finite? x) (> x 0)))

(def (llama-spec-valid? spec) => :boolean
  (if (and (object? spec)
           (element? ModelSpecContract spec))
    (let ((fam  (.@ spec family))
          (name (.@ spec name))
          (nl   (.@ spec n-layers))
          (hd   (.@ spec hidden-dim))
          (nh   (.@ spec n-heads))
          (nk   (.@ spec n-kv-heads))
          (ffn  (.@ spec ffn-dim))
          (vs   (.@ spec vocab-size))
          (att  (.@ spec attention-kind))
          (rope (.@ spec rope-style))
          (norm (.@ spec norm-kind))
          (act  (.@ spec activation-kind))
          (st   (.@ spec state-kind))
          (qkvb (.@ spec has-qkv-bias?))
          (qkn  (.@ spec has-qk-norm?))
          (eps  (.@ spec rms-eps))
          (th   (.@ spec rope-theta)))
      (and (eq? fam 'llama)
           (string? name) (fx> (string-length name) 0)
           (eq? att 'gqa)
           (eq? rope 'interleaved)
           (eq? norm 'rmsnorm)
           (eq? act 'swiglu)
           (eq? st 'paged-kv)
           (not qkvb)
           (not qkn)
           (fixnum? nl) (fx> nl 0)
           (fixnum? hd) (fx> hd 0)
           (fixnum? nh) (fx> nh 0)
           (fixnum? nk) (fx> nk 0)
           (fx= (fxremainder hd nh) 0)
           (fx= (fxremainder nh nk) 0)
           (let ((hdim (fxquotient hd nh)))
             (and (fx> hdim 0) (fx= (fxremainder hdim 2) 0)))
           (fixnum? ffn) (fx> ffn hd)
           (fixnum? vs) (fx> vs 0)
           (%llama-pos-finite-real? eps)
           (%llama-pos-finite-real? th)))
    #f))

(def (validate-llama-spec! spec) => :boolean
  (unless (llama-spec-valid? spec)
    (error "validate-llama-spec!: invalid Llama model prototype" spec))
  #t)

(def (llama-head-dim spec) => :fixnum
  (validate-llama-spec! spec)
  (fxquotient (.@ spec hidden-dim) (.@ spec n-heads)))

(def (llama-gqa-group-size spec) => :fixnum
  (validate-llama-spec! spec)
  (fxquotient (.@ spec n-heads) (.@ spec n-kv-heads)))

;; Exact unpadded KV cache footprint per token across all layers (`2 * L * n_kv * head_dim * elem_bytes`).
(def (llama-kv-bytes-per-token spec (kv-dtype : :symbol)) => :fixnum
  (validate-llama-spec! spec)
  (let ((eb (llama-kv-elem-bytes kv-dtype)))
    (unless eb
      (error "llama-kv-bytes-per-token: unsupported KV dtype" kv-dtype))
    (let ((nl   (.@ spec n-layers))
          (nk   (.@ spec n-kv-heads))
          (hdim (fxquotient (.@ spec hidden-dim) (.@ spec n-heads))))
      (fx* 2 (fx* nl (fx* nk (fx* hdim eb)))))))

(for-each force-object (list LlamaSpec. Llama31-8B-Instruct.))
(validate-llama-spec! Llama31-8B-Instruct.)

;; Pre-lowered immutable canonical config (O(1) zero-allocation hot-path accessor).
(def +llama31-8b-config+
  (model-spec->config Llama31-8B-Instruct.))

(def (llama31-8b-config) => model-arch-config
  +llama31-8b-config+)
