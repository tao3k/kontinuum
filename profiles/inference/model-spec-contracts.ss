;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared Plane-1 Model-Family `json-proto` Contracts
;;; (`profiles/inference/model-spec-contracts.ss`, `ADR-0140`, `REQ-JPROTO-12`):
;;;   Canonical typed L1 JSON contracts shared across DeepSeek-MLA, Llama-MoE,
;;;   Qwen-MoE, and Gemma-Family profiles. Because `json-proto` defines NO slot
;;;   for absent JSON keys, optional architecture slots preserve exact `.has?`
;;;   semantics under `(.def (Child. @ [ChildJson Parent.]))`.

(import (only-in :clan/poo/object .@ .has? object? force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export ModelFamilySpecContract
        SpecPolicyContract
        WeightBindingEntryContract
        WeightBindingBundleContract
        model-spec-state-kind-valid?
        model-spec-weight-dtype-valid?
        model-family-spec-coherent?
        spec-policy-coherent?
        weight-binding-entry-coherent?
        index-weight-binding-entries)

;; Load-time immutable O(1) `eq?` domain sets (zero runtime mutation, lock-free multicore safe).
(def (%make-eq-symbol-set syms)
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) syms)
    ht))

(def +model-spec-state-kind-set+
  (%make-eq-symbol-set '(paged-kv mla-latent ssm-snapshot)))

(def +model-spec-weight-dtype-set+
  (%make-eq-symbol-set '(fp8_e4m3 q4_0 q4_k q5_0 q5_k q6_k q8_0 iq4_xs mxfp4 f16 ptq1_0 q2t f32 bf16)))

(def +model-spec-attention-kind-set+
  (%make-eq-symbol-set '(gqa mla sparse-mla hybrid-deltanet)))

(def +model-spec-ffn-kind-set+
  (%make-eq-symbol-set '(sparse-moe dense-swiglu dense-geglu)))

(def +weight-binding-layer-filter-set+
  (%make-eq-symbol-set '(global all-layers gqa-only moe-only ssm-only qsa-only)))

(def +weight-binding-transform-set+
  (%make-eq-symbol-set '(identity expert-3d-or-per-exp)))

(def +weight-binding-flag-set+
  (%make-eq-symbol-set '(required optional tie-embed force-f32 vector alias)))

(def (%non-empty-sym? x) => :boolean
  (if (and (symbol? x) (fx> (string-length (symbol->string x)) 0)) #t #f))

(def (model-spec-state-kind-valid? s) => :boolean
  (if (and (symbol? s) (hash-get +model-spec-state-kind-set+ s)) #t #f))

(def (model-spec-weight-dtype-valid? d) => :boolean
  (if (and (symbol? d) (hash-get +model-spec-weight-dtype-set+ d)) #t #f))

(def ModelFamilySpecContract
  (ProtoRecord
    (list
      ;; Core ModelProfile axes
      (list 'profile-id              ProtoSymbol  'model-profile)
      (list 'family                  ProtoSymbol  'model-family)
      (list 'state-kind              (ProtoSymbolEnum '(paged-kv mla-latent ssm-snapshot)) 'paged-kv)
      (list 'decoupled-ssm?          ProtoBool    #f)
      (list 'ssm-slot-bytes          ProtoInteger 0)
      (list 'kv-block-bytes          ProtoInteger 131072)
      (list 'n-layers                ProtoInteger 1)
      (list 'weight-dtype            (ProtoSymbolEnum '(fp8_e4m3 q4_0 q4_k q5_0 q5_k q6_k q8_0 iq4_xs mxfp4 f16 ptq1_0 q2t f32 bf16)) 'q4_0)
      (list 'attention-kind          (ProtoSymbolEnum '(gqa mla sparse-mla hybrid-deltanet)) 'gqa)
      (list 'ffn-kind                (ProtoSymbolEnum '(sparse-moe dense-swiglu dense-geglu)) 'dense-swiglu)
      (list 'hidden-dim              ProtoInteger 1024)
      (list 'n-heads                 ProtoInteger 8)
      (list 'n-kv-heads              ProtoInteger 2)
      (list 'head-dim                ProtoInteger 128)
      (list 'vocab-size              ProtoInteger 32000)
      (list 'has-mtp-head?           ProtoBool    #f)
      (list 'mtp-layers              ProtoInteger 0)
      (list 'default-spec-window     ProtoInteger 4)
      (list 'default-prefill-chunk   ProtoInteger 512)
      (list 'prefix-publish-policy   (ProtoSymbolEnum '(exact-boundary always never)) 'exact-boundary)
      (list 'tier3-cartridge-mode    (ProtoSymbolEnum '(none kslab-only kslab-plus-kssm)) 'kslab-only)
      ;; MLA extensions
      (list 'kv-lora-rank            ProtoInteger 512)
      (list 'qk-nope-dim             ProtoInteger 128)
      (list 'qk-rope-dim             ProtoInteger 64)
      (list 'moe-routing-kind        (ProtoSymbolEnum '(softmax-topk sigmoid-bias)) 'softmax-topk)
      ;; Sparse-MoE extensions
      (list 'n-routed-experts        ProtoInteger 0)
      (list 'n-experts-per-tok       ProtoInteger 1)
      (list 'moe-ffn-dim             ProtoInteger 0)
      (list 'shared-ffn-dim          ProtoInteger 0)
      ;; GQA / Dense / Sliding-Global extensions
      (list 'has-qk-norm?            ProtoBool    #f)
      (list 'global-head-dim         ProtoInteger 256)
      (list 'sliding-window          ProtoInteger 1024)
      (list 'global-every            ProtoInteger 1)
      (list 'attention-k-eq-v?       ProtoBool    #f)
      (list 'ffn-dim                 ProtoInteger 0)
      (list 'rolling-cold-layers     ProtoInteger 0)
      ;; Hybrid-DeltaNet / HC / PLE / QSA extensions
      (list 'hc-count                ProtoInteger 1)
      (list 'hc-lowrank              ProtoInteger 0)
      (list 'zero-centered-rmsnorm?  ProtoBool    #f)
      (list 'ple-layer-ids           (ProtoList ProtoInteger) '())
      (list 'ple-head-dim            ProtoInteger 128)
      (list 'ple-seed                ProtoInteger 0)
      (list 'ple-hot-cap-mb          ProtoInteger 256)
      (list 'qsa-compress-ratio      ProtoInteger 4)
      (list 'qsa-indexer-heads       ProtoInteger 4)
      (list 'qsa-indexer-dim         ProtoInteger 128)
      (list 'qsa-block-budget        ProtoInteger 512)
      (list 'qsa-sink-blocks         ProtoInteger 4)
      (list 'qsa-local-blocks        ProtoInteger 32)
      (list 'qsa-every               ProtoInteger 4)
      ;; Declarative checkpoint metadata (resolved via ModelCatalog & dynamic config)
      (list 'hf-repo-id              ProtoString  "")
      (list 'checkpoint-dir          ProtoString  "")
      (list 'checkpoint-file         ProtoString  "")
      (list 'dflash-dir              ProtoString  "")
      ;; Declarative model-regime tag: `#t` on abliterated/uncensored checkpoints
      ;; enables `Runtime.DynamicalStability` (including `cjk-stability`) automatically
      ;; across ALL model families via POO inheritance under `auto-enable-abliterated: #t`.
      (list 'abliterated                   ProtoBool    #f)
      (list 'dynamical-stability-policy-id ProtoSymbol  'dynamical-stability-default)
      (list 'dynamical-stability-features  (ProtoList ProtoSymbol) '())
      (list 'cjk-stability-enabled?        ProtoBool    #t))))

(def SpecPolicyContract
  (ProtoRecord
    (list
      (list 'profile-id            ProtoSymbol  'spec-policy)
      (list 'max-w                 ProtoInteger 4)
      (list 'default-window        ProtoInteger 4)
      (list 'max-window            ProtoInteger 4)
      (list 'ssm-ring-max-mib      ProtoInteger 256)
      (list 'w-candidates          (ProtoList ProtoInteger) '())
      (list 'max-verify-rows       ProtoInteger 64)
      (list 'ple-prefetch-q-cap    ProtoInteger 16)
      (list 'moe-unique-expert-cap ProtoInteger 32))))

(def WeightBindingEntryContract
  (ProtoRecord
    (list
      (list 'role                ProtoSymbol 'tok-embed)
      (list 'layer-filter        (ProtoSymbolEnum '(global all-layers gqa-only moe-only ssm-only qsa-only)) 'global)
      (list 'transform           (ProtoSymbolEnum '(identity expert-3d-or-per-exp)) 'identity)
      (list 'flags               (ProtoList (ProtoSymbolEnum '(required optional tie-embed force-f32 vector alias))) '())
      (list 'gguf-pattern        ProtoString "")
      (list 'safetensors-pattern ProtoString ""))))

(def WeightBindingBundleContract
  (ProtoRecord
    (list
      (list 'common-bindings  (ProtoList WeightBindingEntryContract) '())
      (list 'moe-ffn-bindings (ProtoList WeightBindingEntryContract) '()))))

;; Zero-alloc O(1) cross-field coherence validator for `ModelFamilySpecContract` prototypes.
(def (model-family-spec-coherent? spec) => :boolean
  (if (and (object? spec)
           (.has? spec profile-id) (.has? spec state-kind) (.has? spec weight-dtype)
           (.has? spec attention-kind) (.has? spec ffn-kind)
           (.has? spec n-layers) (.has? spec hidden-dim)
           (.has? spec n-heads) (.has? spec n-kv-heads) (.has? spec head-dim)
           (.has? spec vocab-size) (.has? spec kv-block-bytes)
           (let* ((pid   (.@ spec profile-id))
                  (sk    (.@ spec state-kind))
                  (wd    (.@ spec weight-dtype))
                  (ak    (.@ spec attention-kind))
                  (fk    (.@ spec ffn-kind))
                  (nl    (.@ spec n-layers))
                  (hd    (.@ spec hidden-dim))
                  (nh    (.@ spec n-heads))
                  (nkv   (.@ spec n-kv-heads))
                  (hdim  (.@ spec head-dim))
                  (vs    (.@ spec vocab-size))
                  (kvb   (.@ spec kv-block-bytes))
                  (ssm-b (if (.has? spec ssm-slot-bytes) (.@ spec ssm-slot-bytes) 0))
                  (nre   (if (.has? spec n-routed-experts) (.@ spec n-routed-experts) 0))
                  (nept  (if (.has? spec n-experts-per-tok) (.@ spec n-experts-per-tok) 1))
                  (qbud  (if (.has? spec qsa-block-budget) (.@ spec qsa-block-budget) 512))
                  (qsink (if (.has? spec qsa-sink-blocks) (.@ spec qsa-sink-blocks) 4))
                  (qloc  (if (.has? spec qsa-local-blocks) (.@ spec qsa-local-blocks) 32)))
             (and (%non-empty-sym? pid)
                  (model-spec-state-kind-valid? sk)
                  (model-spec-weight-dtype-valid? wd)
                  (symbol? ak) (hash-get +model-spec-attention-kind-set+ ak)
                  (symbol? fk) (hash-get +model-spec-ffn-kind-set+ fk)
                  (fixnum? nl) (fx> nl 0)
                  (fixnum? hd) (fx> hd 0)
                  (fixnum? nh) (fx> nh 0)
                  (fixnum? nkv) (fx> nkv 0)
                  (fx<= nkv nh)
                  (fx= (fxmodulo nh nkv) 0)
                  (fixnum? hdim) (fx> hdim 0) (fx= (fxmodulo hdim 2) 0)
                  (fixnum? vs) (fx> vs 0)
                  (fixnum? kvb) (fx> kvb 0)
                  (fixnum? ssm-b) (fx>= ssm-b 0)
                  (or (not (eq? sk 'ssm-snapshot)) (fx> ssm-b 0))
                  (fixnum? nre) (fx>= nre 0)
                  (fixnum? nept) (fx> nept 0)
                  (if (eq? fk 'sparse-moe)
                    (and (fx> nre 0) (fx<= nept nre))
                    (fx= nre 0))
                  (fixnum? qbud) (fixnum? qsink) (fixnum? qloc)
                  (fx>= qsink 0) (fx>= qloc 0)
                  (fx<= (fx+ qsink qloc) qbud))))
    #t #f))

;; Zero-alloc O(1) cross-field coherence validator for `SpecPolicyContract` prototypes.
(def (spec-policy-coherent? pol) => :boolean
  (if (and (object? pol)
           (.has? pol profile-id) (.has? pol max-w)
           (.has? pol default-window) (.has? pol max-window)
           (.has? pol max-verify-rows) (.has? pol moe-unique-expert-cap)
           (let* ((pid  (.@ pol profile-id))
                  (mw   (.@ pol max-w))
                  (dw   (.@ pol default-window))
                  (xw   (.@ pol max-window))
                  (mvr  (.@ pol max-verify-rows))
                  (mec  (.@ pol moe-unique-expert-cap))
                  (srm  (if (.has? pol ssm-ring-max-mib) (.@ pol ssm-ring-max-mib) 0))
                  (wcds (if (.has? pol w-candidates) (.@ pol w-candidates) '())))
             (and (%non-empty-sym? pid)
                  (fixnum? mw) (fx> mw 0)
                  (fixnum? dw) (fx> dw 0) (fx<= dw xw)
                  (fixnum? xw) (fx<= xw mw)
                  (fixnum? mvr) (fx> mvr 0)
                  (fixnum? mec) (fx> mec 0)
                  (fixnum? srm) (fx>= srm 0)
                  (list? wcds)
                  (let lp ((xs wcds) (prev 0))
                    (cond
                      ((null? xs) #t)
                      ((and (fixnum? (car xs)) (fx> (car xs) prev) (fx<= (car xs) mw))
                       (lp (cdr xs) (car xs)))
                      (else #f))))))
    #t #f))

;; Zero-alloc O(1)-lookup validator for a single `WeightBindingEntryContract` prototype.
(def (weight-binding-entry-coherent? e) => :boolean
  (if (and (object? e)
           (.has? e role) (.has? e layer-filter) (.has? e transform)
           (.has? e flags) (.has? e gguf-pattern) (.has? e safetensors-pattern)
           (let ((role (.@ e role))
                 (lf   (.@ e layer-filter))
                 (tf   (.@ e transform))
                 (flgs (.@ e flags))
                 (gp   (.@ e gguf-pattern))
                 (sp   (.@ e safetensors-pattern)))
             (and (%non-empty-sym? role)
                  (symbol? lf) (hash-get +weight-binding-layer-filter-set+ lf)
                  (symbol? tf) (hash-get +weight-binding-transform-set+ tf)
                  (string? gp) (string? sp)
                  (or (fx> (string-length gp) 0) (fx> (string-length sp) 0))
                  (list? flgs)
                  (let lp ((xs flgs))
                    (cond
                      ((null? xs) #t)
                      ((and (symbol? (car xs)) (hash-get +weight-binding-flag-set+ (car xs)))
                       (lp (cdr xs)))
                      (else #f))))))
    #t #f))

;; Single-pass O(N) hash indexer over weight-binding entries (eliminates O(N^2) duplicate scans).
;; Rejects incoherent entries and duplicate `(role . layer-filter)` bindings fail-closed.
(def (index-weight-binding-entries (entries : :list))
  (let ((ht (make-hash-table)))
    (let lp ((xs entries))
      (if (null? xs)
        ht
        (let ((e (car xs)))
          (unless (weight-binding-entry-coherent? e)
            (error "profiles/inference/model-spec-contracts: incoherent weight binding entry" e))
          (let ((key (cons (.@ e role) (.@ e layer-filter))))
            (when (hash-get ht key)
              (error "profiles/inference/model-spec-contracts: duplicate weight binding (role . layer-filter)"
                     key))
            (hash-put! ht key e)
            (lp (cdr xs))))))))

(for-each force-object
          (list ModelFamilySpecContract SpecPolicyContract
                WeightBindingEntryContract WeightBindingBundleContract))
