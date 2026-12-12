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

(import :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export ModelFamilySpecContract
        SpecPolicyContract
        WeightBindingEntryContract
        WeightBindingBundleContract)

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
      (list 'weight-dtype            (ProtoSymbolEnum '(fp8_e4m3 q4_0 mxfp4 f16 ptq1_0 q2t f32 bf16)) 'q4_0)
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
      (list 'qsa-every               ProtoInteger 4))))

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
