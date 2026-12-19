;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Sealed Gerbil-POO Scope Contract for `Models.llama` (ZERO `Any` / bare `Object` slots).
(import (only-in :clan/poo/object .cc .@ .slot? object? force-object)
        (only-in :clan/poo/type define-type Type. Function. Record)
        :tao3k/kontinuum/models/spec/types)
(export llama-kv-dtype-elem-bytes
        llama-kv-dtype-valid?
        llama-spec-proto-valid?
        llama-concrete-spec-valid?
        llama-canonical-variant-geometry
        llama-geometry-kv-bytes-per-token
        LlamaKvDtypeType
        LlamaSpecProtoType
        LlamaConcreteSpecProtoType
        LlamaScopeType)

(declare (block) (standard-bindings) (extended-bindings))

;; O(1) eq? KV dtype -> element byte-width lookup table (zero-alloc hot-path dispatch).
(def +llama-kv-dtype-bytes-lut+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'f32 4)
    (hash-put! ht 'f16 2)
    (hash-put! ht 'bf16 2)
    (hash-put! ht 'fp8_e4m3 1)
    (hash-put! ht 'fp8_e5m2 1)
    ht))

;; Pre-allocated immutable canonical Llama geometry LUT:
;; `variant -> #(n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size)`
(def +llama-canonical-variant-lut+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'llama32-1b  '#(16 2048 32 8 8192  128256))
    (hash-put! ht 'llama32-3b  '#(28 3072 24 8 8192  128256))
    (hash-put! ht 'llama31-8b  '#(32 4096 32 8 14336 128256))
    (hash-put! ht 'llama31-70b '#(80 8192 64 8 28672 128256))
    ht))

(def (llama-kv-dtype-elem-bytes dt)
  (if (symbol? dt)
    (hash-get +llama-kv-dtype-bytes-lut+ dt)
    #f))

(def (llama-kv-dtype-valid? dt) => :boolean
  (if (and (symbol? dt) (hash-key? +llama-kv-dtype-bytes-lut+ dt)) #t #f))

;; O(1) canonical Llama geometry lookup; returns immutable 6-element vector or `#f`.
(def (llama-canonical-variant-geometry variant-id)
  (if (symbol? variant-id)
    (hash-get +llama-canonical-variant-lut+ variant-id)
    #f))

(def (%llama-pos-finite? x) => :boolean
  (if (and (real? x) (finite? x) (> x 0)) #t #f))

(def (%llama-has-all-slots? obj slots) => :boolean
  (if (let lp ((xs slots))
        (cond
          ((null? xs) #t)
          ((.slot? obj (car xs)) (lp (cdr xs)))
          (else #f)))
    #t
    #f))

(def +llama-spec-required-slots+
  '(family name n-layers hidden-dim n-heads n-kv-heads ffn-dim vocab-size
    attention-kind rope-style norm-kind activation-kind state-kind
    has-qkv-bias? has-qk-norm? tie-word-embeddings? rms-eps rope-theta))

;; Fail-closed architectural contract for Llama base or concrete prototypes:
;; GQA + interleaved RoPE + RMSNorm + SwiGLU + paged-kv + NO QKV bias + NO QK norm,
;; with exact head-dim even divisibility and GQA group divisibility.
(def (llama-spec-proto-valid? x) => :boolean
  (if (and (object? x)
           (%llama-has-all-slots? x +llama-spec-required-slots+)
           (let ((fam  (.@ x family))
                 (name (.@ x name))
                 (nl   (.@ x n-layers))
                 (hd   (.@ x hidden-dim))
                 (nh   (.@ x n-heads))
                 (nk   (.@ x n-kv-heads))
                 (ffn  (.@ x ffn-dim))
                 (vs   (.@ x vocab-size))
                 (att  (.@ x attention-kind))
                 (rope (.@ x rope-style))
                 (norm (.@ x norm-kind))
                 (act  (.@ x activation-kind))
                 (st   (.@ x state-kind))
                 (qkvb (.@ x has-qkv-bias?))
                 (qkn  (.@ x has-qk-norm?))
                 (tie  (.@ x tie-word-embeddings?))
                 (eps  (.@ x rms-eps))
                 (th   (.@ x rope-theta)))
             (and (eq? fam 'llama)
                  (string? name) (fx> (string-length name) 0)
                  (eq? att 'gqa)
                  (eq? rope 'interleaved)
                  (eq? norm 'rmsnorm)
                  (eq? act 'swiglu)
                  (eq? st 'paged-kv)
                  (boolean? qkvb) (not qkvb)
                  (boolean? qkn) (not qkn)
                  (boolean? tie)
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
                  (%llama-pos-finite? eps)
                  (%llama-pos-finite? th))))
    #t
    #f))

;; Concrete Llama prototype contract: requires a real multi-layer deployment (`n-layers >= 8`,
;; `vocab-size >= 32000`) in addition to full `llama-spec-proto-valid?`.
(def (llama-concrete-spec-valid? x) => :boolean
  (if (and (llama-spec-proto-valid? x)
           (fx>= (.@ x n-layers) 8)
           (fx>= (.@ x vocab-size) 32000))
    #t
    #f))

;; Exact O(1) unpadded KV cache footprint per token (`2 * L * n_kv * (hidden_dim / n_heads) * elem_bytes`).
(def (llama-geometry-kv-bytes-per-token spec (kv-dtype : :symbol)) => :fixnum
  (unless (llama-spec-proto-valid? spec)
    (error "llama-geometry-kv-bytes-per-token: invalid Llama prototype" spec))
  (let ((eb (llama-kv-dtype-elem-bytes kv-dtype)))
    (unless (fixnum? eb)
      (error "llama-geometry-kv-bytes-per-token: unsupported KV dtype" kv-dtype))
    (let* ((nl   (:- (.@ spec n-layers) :fixnum))
           (hd   (:- (.@ spec hidden-dim) :fixnum))
           (nh   (:- (.@ spec n-heads) :fixnum))
           (nk   (:- (.@ spec n-kv-heads) :fixnum))
           (hdim (fxquotient hd nh)))
      (fx* 2 (fx* nl (fx* nk (fx* hdim (:- eb :fixnum))))))))

(define-type (LlamaKvDtypeType @ Type.)
  .element?: llama-kv-dtype-valid?)

(define-type (LlamaSpecProtoType @ Type.)
  .element?: llama-spec-proto-valid?)

(define-type (LlamaConcreteSpecProtoType @ Type.)
  .element?: llama-concrete-spec-valid?)

(define-type LlamaScopeType
  (.cc (Record LlamaSpec.: [LlamaSpecProtoType]
               Llama31-8B-Instruct.: [LlamaConcreteSpecProtoType]
               llama31-8b-config: [(.cc Function. inputs: [] outputs: [ModelArchConfigType])])
       identity: 'models-llama/scope
       sealed: #t))

(for-each force-object
  (list LlamaKvDtypeType
        LlamaSpecProtoType
        LlamaConcreteSpecProtoType
        LlamaScopeType))
