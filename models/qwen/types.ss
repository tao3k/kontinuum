;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Gerbil-POO Scope Contract for the unified `Models.qwen` family
;;; (`models/qwen/types.ss`). Consolidates Qwen2, Qwen2.5, Qwen3, Qwen3.5, and
;;; Qwen4 POO prototypes and JSON-decoded Metal graph profiles under ONE family
;;; module with ZERO `Any` types.

(import (only-in :clan/poo/object .cc .has? .@ object? force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Object Or Exactly)
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/profile/types)

(export QwenFamilySymbol
        QwenNormKindSymbol
        QwenRopeStyleSymbol
        QwenSpecProtoType
        QwenConcreteModelProtoType
        QwenGraphProfileProtoType
        QwenScopeType
        qwen-family-symbol?
        qwen-norm-kind-symbol?
        qwen-rope-style-symbol?
        qwen-family-norm-consistent?
        qwen-spec-proto-valid?
        qwen-concrete-proto-valid?
        qwen-graph-profile-proto-valid?
        qwen-head-dim
        qwen-gqa-group-size
        qwen-kv-elem-bytes
        qwen-kv-bytes-per-token
        qwen-canonical-variant-spec)

;; ── O(1) Eq-Hash Closed Domain Sets (Zero Linear Scans) ────────────────────
(def (%make-eq-set syms)
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) syms)
    ht))

(def +qwen-family-set+
  (%make-eq-set '(qwen2 qwen2.5 qwen3 qwen3.5 qwen4)))

(def +qwen-norm-kind-set+
  (%make-eq-set '(rmsnorm rmsnorm-qk)))

(def +qwen-rope-style-set+
  (%make-eq-set '(neox)))

;; O(1) Canonical Qwen Variant Geometry Table (immutable pre-allocated alists)
(def +qwen-canonical-variants+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'qwen25-3b-instruct
      '((family . qwen2) (n-layers . 36) (hidden-dim . 2048)
        (n-heads . 16) (n-kv-heads . 2) (head-dim . 128) (ffn-dim . 11008)
        (vocab-size . 151936) (has-qkv-bias? . #t) (has-qk-norm? . #f)))
    (hash-put! ht 'qwen3-4b
      '((family . qwen3) (n-layers . 36) (hidden-dim . 2560)
        (n-heads . 32) (n-kv-heads . 8) (head-dim . 80) (ffn-dim . 9728)
        (vocab-size . 151936) (has-qkv-bias? . #f) (has-qk-norm? . #t)))
    (hash-put! ht 'qwen3-8b
      '((family . qwen3) (n-layers . 36) (hidden-dim . 4096)
        (n-heads . 32) (n-kv-heads . 8) (head-dim . 128) (ffn-dim . 12288)
        (vocab-size . 151936) (has-qkv-bias? . #f) (has-qk-norm? . #t)))
    (hash-put! ht 'qwen35-27b-ptq1
      '((family . qwen3.5) (n-layers . 64) (hidden-dim . 5120)
        (n-heads . 24) (n-kv-heads . 4) (head-dim . 256) (ffn-dim . 17408)
        (vocab-size . 248320) (has-qkv-bias? . #f) (has-qk-norm? . #t)))
    ht))

(def (qwen-family-symbol? x) => :boolean
  (if (and (symbol? x) (hash-get +qwen-family-set+ x)) #t #f))

(def (qwen-norm-kind-symbol? x) => :boolean
  (if (and (symbol? x) (hash-get +qwen-norm-kind-set+ x)) #t #f))

(def (qwen-rope-style-symbol? x) => :boolean
  (if (and (symbol? x) (hash-get +qwen-rope-style-set+ x)) #t #f))

(def (qwen-family-norm-consistent? fam qkv-bias? qk-norm? norm-kind) => :boolean
  (cond
    ((or (eq? fam 'qwen2) (eq? fam 'qwen2.5))
     (if (and (eq? qkv-bias? #t) (eq? qk-norm? #f) (eq? norm-kind 'rmsnorm)) #t #f))
    ((or (eq? fam 'qwen3) (eq? fam 'qwen3.5) (eq? fam 'qwen4))
     (if (and (eq? qkv-bias? #f) (eq? qk-norm? #t) (eq? norm-kind 'rmsnorm-qk)) #t #f))
    (else #f)))

(def (qwen-spec-proto-valid? obj) => :boolean
  (if (and (object? obj)
           (.has? obj family)
           (.has? obj name)
           (.has? obj rope-style)
           (.has? obj norm-kind)
           (.has? obj has-qkv-bias?)
           (.has? obj has-qk-norm?)
           (.has? obj rms-eps)
           (.has? obj rope-theta)
           (.has? obj vocab-size)
           (let ((fam  (.@ obj family))
                 (nm   (.@ obj name))
                 (rs   (.@ obj rope-style))
                 (nk   (.@ obj norm-kind))
                 (qkvb (.@ obj has-qkv-bias?))
                 (qkn  (.@ obj has-qk-norm?))
                 (eps  (.@ obj rms-eps))
                 (rth  (.@ obj rope-theta))
                 (voc  (.@ obj vocab-size)))
             (and (qwen-family-symbol? fam)
                  (string? nm) (fx> (string-length nm) 0)
                  (qwen-rope-style-symbol? rs)
                  (qwen-norm-kind-symbol? nk)
                  (qwen-family-norm-consistent? fam qkvb qkn nk)
                  (real? eps) (finite? eps) (> eps 0.0)
                  (real? rth) (finite? rth) (> rth 0.0)
                  (fixnum? voc) (fx> voc 0))))
    #t
    #f))

(def (qwen-concrete-proto-valid? obj) => :boolean
  (if (and (qwen-spec-proto-valid? obj)
           (.has? obj n-layers)
           (.has? obj hidden-dim)
           (.has? obj n-heads)
           (.has? obj n-kv-heads)
           (.has? obj ffn-dim)
           (let ((nl   (.@ obj n-layers))
                 (hdim (.@ obj hidden-dim))
                 (nh   (.@ obj n-heads))
                 (nkv  (.@ obj n-kv-heads))
                 (ffn  (.@ obj ffn-dim)))
             (and (fixnum? nl) (fx> nl 0)
                  (fixnum? hdim) (fx> hdim 0)
                  (fixnum? nh) (fx> nh 0)
                  (fixnum? nkv) (fx> nkv 0)
                  (fx<= nkv nh)
                  (fx= (fxmodulo nh nkv) 0)
                  (fx= (fxmodulo hdim nh) 0)
                  (fixnum? ffn) (fx> ffn 0))))
    #t
    #f))

(def (qwen-graph-profile-proto-valid? obj) => :boolean
  (if (and (object? obj)
           (.has? obj family)
           (let ((fam (.@ obj family)))
             (and (symbol? fam)
                  (fx> (string-length (symbol->string fam)) 0))))
    #t
    #f))

(def (qwen-head-dim (hidden-dim : :fixnum) (n-heads : :fixnum)) => :fixnum
  (unless (and (fx> hidden-dim 0) (fx> n-heads 0) (fx= (fxmodulo hidden-dim n-heads) 0))
    (error "models/qwen: invalid Qwen hidden-dim/n-heads" hidden-dim n-heads))
  (fxquotient hidden-dim n-heads))

(def (qwen-gqa-group-size (n-heads : :fixnum) (n-kv-heads : :fixnum)) => :fixnum
  (unless (and (fx> n-heads 0) (fx> n-kv-heads 0) (fx= (fxmodulo n-heads n-kv-heads) 0))
    (error "models/qwen: invalid Qwen GQA head geometry" n-heads n-kv-heads))
  (fxquotient n-heads n-kv-heads))

(def (qwen-kv-elem-bytes (kv-dtype : :symbol)) => :fixnum
  (case kv-dtype
    ((fp32 f32) 4)
    ((fp16 f16 bf16) 2)
    ((fp8 fp8-e4m3 int8 q8_0) 1)
    (else (error "models/qwen: unsupported KV cache dtype" kv-dtype))))

(def (qwen-kv-bytes-per-token (n-layers : :fixnum)
                              (n-kv-heads : :fixnum)
                              (head-dim : :fixnum)
                              (kv-dtype : :symbol := 'fp16)) => :fixnum
  (unless (and (fx> n-layers 0) (fx> n-kv-heads 0) (fx> head-dim 0))
    (error "models/qwen: invalid KV cache geometry" n-layers n-kv-heads head-dim))
  (fx* 2 (fx* n-layers (fx* n-kv-heads (fx* head-dim (qwen-kv-elem-bytes kv-dtype))))))

(def (qwen-canonical-variant-spec (variant-id : :symbol))
  (hash-get +qwen-canonical-variants+ variant-id))

(define-type (QwenFamilySymbol @ Type.)
  identity: 'models-qwen/family-symbol
  .element?: qwen-family-symbol?)

(define-type (QwenNormKindSymbol @ Type.)
  identity: 'models-qwen/norm-kind-symbol
  .element?: qwen-norm-kind-symbol?)

(define-type (QwenRopeStyleSymbol @ Type.)
  identity: 'models-qwen/rope-style-symbol
  .element?: qwen-rope-style-symbol?)

(define-type (QwenSpecProtoType @ Type.)
  identity: 'models-qwen/spec-proto
  .element?: qwen-spec-proto-valid?)

(define-type (QwenConcreteModelProtoType @ Type.)
  identity: 'models-qwen/concrete-model-proto
  .element?: qwen-concrete-proto-valid?)

(define-type (QwenGraphProfileProtoType @ Type.)
  identity: 'models-qwen/graph-profile-proto
  .element?: qwen-graph-profile-proto-valid?)

(define-type QwenScopeType
  (.cc (Record QwenBase.:                   [QwenGraphProfileProtoType]
               Qwen2Spec.:                  [QwenSpecProtoType]
               Qwen25-3B-Instruct.:         [QwenConcreteModelProtoType]
               Qwen3Spec.:                  [QwenSpecProtoType]
               Qwen3-4B.:                   [QwenConcreteModelProtoType]
               Qwen3-8B.:                   [QwenConcreteModelProtoType]
               Qwen35Profile.:              [ModelProfileConfigType]
               Qwen2Profile.:               [QwenGraphProfileProtoType]
               Qwen3Profile.:               [QwenGraphProfileProtoType]
               Qwen4Profile.:               [QwenGraphProfileProtoType]
               qwen25-3b-config:
                 [(.cc Function. inputs: [] outputs: [ModelArchConfigType])]
               qwen3-4b-config:
                 [(.cc Function. inputs: [] outputs: [ModelArchConfigType])]
               qwen3-8b-config:
                 [(.cc Function. inputs: [] outputs: [ModelArchConfigType])]
               qwen35-weight-binding-table:
                 [(.cc Function. inputs: [] outputs: [CompiledWeightBindingTableType])])
       identity: 'models-qwen/scope
       sealed: #t))

(for-each force-object
          (list QwenFamilySymbol
                QwenNormKindSymbol
                QwenRopeStyleSymbol
                QwenSpecProtoType
                QwenConcreteModelProtoType
                QwenGraphProfileProtoType
                QwenScopeType))
