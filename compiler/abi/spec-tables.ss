;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Source S-Expression ABI & Spec Tables (`compiler/abi/spec-tables.ss`).
;;;
;;; Pure homoiconic Scheme data shared across TWO consumers with ZERO drift:
;;;   1. Gerbil compile-time `defsyntax` macros (`for-syntax`): expand directly
;;;      into `c-lambda` FFI bindings (`csrc/ffi-model-props.ss`) and Scheme
;;;      constants (`compiler/graph-ir/dag-flags.ss`) with ZERO generated `.ss`
;;;      files on disk.
;;;   2. Structured S-expr -> C11 AST emitter (`compiler/abi/c-ast.ss` via
;;;      `dev/codegen/spec-gen.ss`): emits standalone `.h` headers + C11
;;;      `_Static_assert`s required by non-Gambit C11/Obj-C/CUDA/CBMC compilers.

(export +dag-flag-specs+
        +model-prop-ffi-specs+
        +program-custody-ffi-specs+
        +spec-limit-specs+
        +dtype-capability-specs+)

;; Format: `(c-macro scheme-const bit-pos category comment)`
;; category ∈ '(default fast-only custody ownership)
(def +dag-flag-specs+
  '(("KONT_DAG_CPU_GQA_PARALLEL"       "+dag-cpu-gqa-parallel+"       0  default   "Parallel CPU GQA attention")
    ("KONT_DAG_CPU_MLA_PARALLEL"       "+dag-cpu-mla-parallel+"       1  default   "Parallel CPU MLA/MoE")
    ("KONT_DAG_CPU_SSM_PARALLEL"       "+dag-cpu-ssm-parallel+"       2  default   "Parallel CPU Hybrid SSM")
    ("KONT_DAG_METAL_MLA_AMX"          "+dag-metal-mla-amx+"          3  default   "Metal batched AMX MLA projections")
    ("KONT_DAG_METAL_MOE_FUSED_GU"     "+dag-metal-moe-fused-gu+"     4  default   "Metal fused MoE Gate+Up+SwiGLU")
    ("KONT_DAG_METAL_MOE_4SG"          "+dag-metal-moe-4sg+"          5  default   "Metal 4-simdgroup 8x64 AMX MoE")
    ("KONT_DAG_METAL_MOE_FUSED_RMS"    "+dag-metal-moe-fused-rms+"    6  default   "Metal fused MoE Reduce+RMSNorm")
    ("KONT_DAG_METAL_HYBRID_LINEAGE"   "+dag-metal-hybrid-lineage+"   7  default   "Metal Lineage-Clustered Flash-GQA")
    ("KONT_DAG_CUDA_GRAPH_CAPTURE"     "+dag-cuda-graph-capture+"     8  default   "CUDA piecewise graph capture")
    ("KONT_DAG_CUDA_CROSS_LAYER_RMS"   "+dag-cuda-cross-layer-rms+"   9  default   "CUDA cross-layer Reduce+RMSNorm")
    ("KONT_DAG_REQUIRE_0ULP"           "+dag-require-0ulp+"           10 custody   "Strict Audit0ULP custody latch")
    ("KONT_DAG_METAL_FAST_B1_DECODE"   "+dag-metal-fast-b1-decode+"   11 fast-only "FastCommodity only; fail-closed rejected under Audit0ULP")
    ("KONT_DAG_METAL_FUSED_QKV"        "+dag-metal-fused-qkv+"        12 default   "Fused single-pass QKV projection (0-ULP safe)")
    ("KONT_DAG_CUDA_SPLITK_GQA"        "+dag-cuda-splitk-gqa+"        13 default   "2-pass Split-8 Flash-Decoding GQA on CUDA")
    ("KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE" "+dag-cuda-ptq1-alg-collapse+" 14 default   "Pure float-pipe algebraic-collapse PTQ1_0 on CUDA")
    ("KONT_DAG_METAL_PTQ1_Q2T"         "+dag-metal-ptq1-q2t+"         15 default   "Lossless bijective Split-SoA 2-bit Q2T view (0-ULP safe)")
    ("KONT_DAG_METAL_GDN_STATE_F16"    "+dag-metal-gdn-state-f16+"    16 fast-only "FastCommodity only: FP16 GDN 128x128 state DRAM (2x BW)")
    ("KONT_DAG_METAL_PTQ1_AMX_PREFILL" "+dag-metal-ptq1-amx-prefill+" 17 fast-only "FastCommodity only: 16KB Direct-A 8x64/64x64 AMX prefill")
    ("KONT_DAG_CUDA_SELECTIVE_LOGITS"  "+dag-cuda-selective-logits+"  18 default   "Compact-gather selective final-token LM-head on CUDA")
    ("KONT_DAG_CUDA_LOOPED_DEPTH"      "+dag-cuda-looped-depth+"      19 default   "0-ULP CUDA Looped Recurrent Depth & Signed FWHT")
    ("KONT_DAG_CUDA_PTQ1_Q2T"          "+dag-cuda-ptq1-q2t+"          20 default   "Lossless bijective Split-SoA 2-bit Q2T on CUDA (0-ULP safe)")
    ("KONT_DAG_CUDA_GDN_STATE_F16"     "+dag-cuda-gdn-state-f16+"     21 fast-only "FastCommodity only: FP16 GDN state DRAM on CUDA (2x BW)")
    ("KONT_DAG_METAL_MMAP_WEIGHTS"     "+dag-metal-mmap-weights+"     22 default   "Zero-copy file-backed mmap Metal weights (0-ULP safe)")
    ("KONT_DAG_METAL_GDN_STATE_Q8"     "+dag-metal-gdn-state-q8+"     23 fast-only "FastCommodity only: Q8_0 GDN 128x128 state DRAM (4x BW/RAM)")
    ("KONT_DAG_CUDA_LINEAGE_GQA"       "+dag-cuda-lineage-gqa+"       24 default   "0-ULP Lineage-Batched Shared-Prefix Flash-GQA (cow4/cow8) on CUDA")
    ("KONT_DAG_CUDA_SPLITK_MLA"        "+dag-cuda-splitk-mla+"        25 default   "0-ULP 2-pass Split-8 Flash-MLA (bounded SMEM) on CUDA")
    ("KONT_DAG_CUDA_GDN_STATE_Q8"      "+dag-cuda-gdn-state-q8+"      26 fast-only "FastCommodity only: Split-SoA Q8_0 GDN state DRAM on CUDA (3.76x/4x BW)")
    ("KONT_DAG_CUDA_LINEAGE_MLA"       "+dag-cuda-lineage-mla+"       27 default   "0-ULP Lineage-Batched Shared-Prefix Flash-MLA (cow4/cow8) on CUDA")
    ("KONT_DAG_SCHEME_OWNED"           "+dag-scheme-owned+"           31 ownership "Scheme-lowered descriptor ownership bit")))

;; Format: `(scheme-sym c-fn-str ret-type-sym)` — 23 read-only `(kont_model_t*)` getters.
(def +model-prop-ffi-specs+
  '((c-kont-model-kv-block-bytes          "kont_model_kv_block_bytes"          unsigned-int32)
    (c-kont-model-kv-dtype                "kont_model_kv_dtype"                unsigned-int32)
    (c-kont-model-mla-latent-dim          "kont_model_mla_latent_dim"          unsigned-int32)
    (c-kont-model-mla-sparse-topk-blocks  "kont_model_mla_sparse_topk_blocks"  unsigned-int32)
    (c-kont-model-moe-routing-kind        "kont_model_moe_routing_kind"        unsigned-int32)
    (c-kont-model-n-routed-experts        "kont_model_n_routed_experts"        unsigned-int32)
    (c-kont-model-n-experts-per-tok       "kont_model_n_experts_per_tok"       unsigned-int32)
    (c-kont-model-tokens-per-block        "kont_model_tokens_per_block"        unsigned-int32)
    (c-kont-model-n-layers                "kont_model_n_layers"                unsigned-int32)
    (c-kont-model-hidden-dim              "kont_model_hidden_dim"              unsigned-int32)
    (c-kont-model-head-dim                "kont_model_head_dim"                unsigned-int32)
    (c-kont-model-vocab-size              "kont_model_vocab_size"              unsigned-int32)
    (c-kont-model-weight-dtype            "kont_model_weight_dtype"            unsigned-int32)
    (c-kont-model-state-kind              "kont_model_state_kind"              unsigned-int32)
    (c-kont-model-has-qk-norm             "kont_model_has_qk_norm"             unsigned-int32)
    (c-kont-model-ssm-n-heads             "kont_model_ssm_n_heads"             unsigned-int32)
    (c-kont-model-ssm-head-k-dim          "kont_model_ssm_head_k_dim"          unsigned-int32)
    (c-kont-model-ssm-head-v-dim          "kont_model_ssm_head_v_dim"          unsigned-int32)
    (c-kont-model-ssm-conv-kernel         "kont_model_ssm_conv_kernel"         unsigned-int32)
    (c-kont-model-ssm-n-layers            "kont_model_ssm_n_layers"            unsigned-int32)
    (c-kont-model-ssm-snapshot-bytes      "kont_model_ssm_snapshot_bytes"      unsigned-int32)
    (c-kont-model-logical-cache-slots     "kont_model_logical_cache_slots"     unsigned-int32)
    (c-kont-model-loop-passes             "kont_model_loop_passes"             unsigned-int32)
    (c-kont-model-loop-max-passes         "kont_model_loop_max_passes"         unsigned-int32)))

;; CBMC #41-verified C11 Program IR Budget, Atomic 6-Tuple Rollback & 0-ULP RLVR
;; Custody ABI (`csrc/include/kont_program_budget.h`, ADR-0054 Stage IV).
;; Entry format: (scheme-sym c-fn-name (arg-types ...) ret-type)
(def +program-custody-ffi-specs+
  '((c-kont-program-budget-check-params
     "kont_program_budget_check_params"
     (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32)
     int32)
    (c-kont-branch-rollback-check
     "kont_branch_rollback_check"
     (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32)
     int32)
    (c-kont-rollout-receipt-check
     "kont_rollout_receipt_check"
     (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32)
     int32)))

;; Single-source Speculation & CopySpec buffer-capacity ABI limits (ADR-0072).
;; Shared across C11 (`csrc/include/kont_spec_limits_gen.h` via `dev/codegen/spec-gen.ss`)
;; and Gerbil Scheme compile-time macros (`profiles/inference-profiles/spec-profile.ss`)
;; so C static buffers and Scheme s32vector strides can NEVER drift apart.
;; Format: `(c-macro scheme-const u32-val comment)`
(def +spec-limit-specs+
  '(("KONT_SPEC_ALLOC_MAX_W"       "+spec-alloc-max-w+"       63  "Max draft window W per request (64-row AMX tile = 1 + 63)")
    ("KONT_SPEC_ALLOC_STRIDE"      "+spec-alloc-stride+"      64  "Flat per-request output/draft stride (MAX_W + 1)")
    ("KONT_SPEC_ALLOC_MAX_REQS"    "+spec-alloc-max-reqs+"    64  "Max coalesced requests in one speculative wave")
    ("KONT_SPEC_ALLOC_MAX_NGRAM"   "+spec-alloc-max-ngram+"   16  "Max deep suffix anchor length for CopySpec/Lineage lookup")
    ("KONT_SPEC_ALLOC_TMP_MASKS"   "+spec-alloc-tmp-masks+"   256 "Bounded stack DFA mask intersection capacity per wave")
    ("KONT_SPEC_ALLOC_HIST_CAP"    "+spec-alloc-hist-cap+"    512 "Sampler penalty history window capacity")
    ("KONT_SPEC_ALLOC_HASH_PROBES" "+spec-alloc-hash-probes+" 128 "Max lineage bigram hash chain probes per lookup")
    ("KONT_SPEC_ALLOC_OWN_SCANS"   "+spec-alloc-own-scans+"   256 "Max own-history suffix scan hits per lookup")
    ("KONT_SPEC_VERIFY_ROWS_GQA"   "+spec-verify-rows-gqa+"   384 "Default coalesced speculative verify row budget for GQA (6x64)")
    ("KONT_SPEC_VERIFY_ROWS_SSM"   "+spec-verify-rows-ssm+"   128 "Default coalesced speculative verify row budget for Hybrid-SSM")))

;; Single-source Frontier / Quantized Weight Dtype Capability Matrix (ADR-0072 / POO-MOP).
;; Shared across THREE consumers with ZERO manual duplication:
;;   1. Plane-2 POO/MOP `KernelCapabilityMatrix.` (`profiles/inference-profiles/kernel-capability-matrix.ss`)
;;      which enforces `KernelMatrixCompletenessContract` fail-closed.
;;   2. Plane-3 C11 / Obj-C / Metal codegen (`dev/codegen/spec-gen.ss` -> `csrc/include/kont_dtype_matrix_gen.h`),
;;      eliminating ALL hardcoded `[7]`, `ext_names[7]`, `dtypes[7]`, `switch (w_dt)`,
;;      and hand-listed MSL macro instantiations.
;;   3. Lean 4 & Quint matrix-completeness & Audit0ULP non-downgrade verification.
;;
;; Format:
;; `(ext-slot dtype-sym c-enum-str msl-name tiled-loader fast-loader fast-codegen block-elems max-sram-bytes caps)`
;;   fast-codegen ∈ '(specialized template)
(def +dtype-capability-specs+
  '((0 bf16     "KONT_DTYPE_BF16"     "bf16"     "KontBf16Loader"    "KontFastBf16"    specialized  16 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (1 fp8_e4m3 "KONT_DTYPE_FP8_E4M3" "fp8_e4m3" "KontFp8E4m3Loader" "KontFastFp8E4m3" template     16 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (2 q8_0     "KONT_DTYPE_Q8_0"     "q8_0"     "KontQ80Loader"     "KontFastQ80"     template     32 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (3 q4_k_m   "KONT_DTYPE_Q4_K_M"   "q4_k"     "KontQ4KMLoader"    "KontFastQ4KM"    template    256 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (4 q6_k     "KONT_DTYPE_Q6_K"     "q6_k"     "KontQ6KLoader"     "KontFastQ6K"     template    256 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (5 mxfp4    "KONT_DTYPE_MXFP4"    "mxfp4"    "KontMxfp4Loader"   "KontFastMxfp4"   template     32 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (6 ptq1_0   "KONT_DTYPE_PTQ1_0"   "ptq1_0"   "KontPtq1Loader"    "KontFastPtq1"    template    128 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))
    (7 q4_0     "KONT_DTYPE_Q4_0"     "q4_0"     "KontQ40Loader"     "KontFastQ40"     coalesced-1sg2r 32 16384
       (tiled-amx fused-swiglu fused-multi fast-b1-gemv fast-b1-swiglu fast-b1-multi audit-0ulp))))
