/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * AUTO-GENERATED via S-expr C-AST (`dev/codegen/spec-gen.ss`) — DO NOT HAND-EDIT.
 * Single-source Compute DAG flags, composite masks & C11 `_Static_assert` custody proofs.
 */

#ifndef KONT_DAG_FLAGS_GEN_H
#define KONT_DAG_FLAGS_GEN_H

/* Lowered Compute DAG execution feature flags (synthesized by Gerbil Scheme). */
#define KONT_DAG_CPU_GQA_PARALLEL (1u << 0) /* Parallel CPU GQA attention */
#define KONT_DAG_CPU_MLA_PARALLEL (1u << 1) /* Parallel CPU MLA/MoE */
#define KONT_DAG_CPU_SSM_PARALLEL (1u << 2) /* Parallel CPU Hybrid SSM */
#define KONT_DAG_METAL_MLA_AMX (1u << 3) /* Metal batched AMX MLA projections */
#define KONT_DAG_METAL_MOE_FUSED_GU (1u << 4) /* Metal fused MoE Gate+Up+SwiGLU */
#define KONT_DAG_METAL_MOE_4SG (1u << 5) /* Metal 4-simdgroup 8x64 AMX MoE */
#define KONT_DAG_METAL_MOE_FUSED_RMS (1u << 6) /* Metal fused MoE Reduce+RMSNorm */
#define KONT_DAG_METAL_HYBRID_LINEAGE (1u << 7) /* Metal Lineage-Clustered Flash-GQA */
#define KONT_DAG_CUDA_GRAPH_CAPTURE (1u << 8) /* CUDA piecewise graph capture */
#define KONT_DAG_CUDA_CROSS_LAYER_RMS (1u << 9) /* CUDA cross-layer Reduce+RMSNorm */
#define KONT_DAG_REQUIRE_0ULP (1u << 10) /* Strict Audit0ULP custody latch */
#define KONT_DAG_METAL_FAST_B1_DECODE (1u << 11) /* FastCommodity only; fail-closed rejected under Audit0ULP */
#define KONT_DAG_METAL_FUSED_QKV (1u << 12) /* Fused single-pass QKV projection (0-ULP safe) */
#define KONT_DAG_CUDA_SPLITK_GQA (1u << 13) /* 2-pass Split-8 Flash-Decoding GQA on CUDA */
#define KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE (1u << 14) /* Pure float-pipe algebraic-collapse PTQ1_0 on CUDA */
#define KONT_DAG_METAL_PTQ1_Q2T (1u << 15) /* Lossless bijective Split-SoA 2-bit Q2T view (0-ULP safe) */
#define KONT_DAG_METAL_GDN_STATE_F16 (1u << 16) /* FastCommodity only: FP16 GDN 128x128 state DRAM (2x BW) */
#define KONT_DAG_METAL_PTQ1_AMX_PREFILL (1u << 17) /* FastCommodity only: 16KB Direct-A 8x64/64x64 AMX prefill */
#define KONT_DAG_CUDA_SELECTIVE_LOGITS (1u << 18) /* Compact-gather selective final-token LM-head on CUDA */
#define KONT_DAG_CUDA_LOOPED_DEPTH (1u << 19) /* 0-ULP CUDA Looped Recurrent Depth & Signed FWHT */
#define KONT_DAG_CUDA_PTQ1_Q2T (1u << 20) /* Lossless bijective Split-SoA 2-bit Q2T on CUDA (0-ULP safe) */
#define KONT_DAG_CUDA_GDN_STATE_F16 (1u << 21) /* FastCommodity only: FP16 GDN state DRAM on CUDA (2x BW) */
#define KONT_DAG_METAL_MMAP_WEIGHTS (1u << 22) /* Zero-copy file-backed mmap Metal weights (0-ULP safe) */
#define KONT_DAG_METAL_GDN_STATE_Q8 (1u << 23) /* FastCommodity only: Q8_0 GDN 128x128 state DRAM (4x BW/RAM) */
#define KONT_DAG_CUDA_LINEAGE_GQA (1u << 24) /* 0-ULP Lineage-Batched Shared-Prefix Flash-GQA (cow4/cow8) on CUDA */
#define KONT_DAG_CUDA_SPLITK_MLA (1u << 25) /* 0-ULP 2-pass Split-8 Flash-MLA (bounded SMEM) on CUDA */
#define KONT_DAG_CUDA_GDN_STATE_Q8 (1u << 26) /* FastCommodity only: Split-SoA Q8_0 GDN state DRAM on CUDA (3.76x/4x BW) */
#define KONT_DAG_CUDA_LINEAGE_MLA (1u << 27) /* 0-ULP Lineage-Batched Shared-Prefix Flash-MLA (cow4/cow8) on CUDA */
#define KONT_DAG_SCHEME_OWNED (1u << 31) /* Scheme-lowered descriptor ownership bit */

#define KONT_DAG_FAST_ONLY_FLAGS_MASK \
    (KONT_DAG_METAL_FAST_B1_DECODE | \
     KONT_DAG_METAL_GDN_STATE_F16 | \
     KONT_DAG_METAL_PTQ1_AMX_PREFILL | \
     KONT_DAG_CUDA_GDN_STATE_F16 | \
     KONT_DAG_METAL_GDN_STATE_Q8 | \
     KONT_DAG_CUDA_GDN_STATE_Q8)

#define KONT_DAG_KNOWN_FLAGS_MASK \
    (KONT_DAG_CPU_GQA_PARALLEL | \
     KONT_DAG_CPU_MLA_PARALLEL | \
     KONT_DAG_CPU_SSM_PARALLEL | \
     KONT_DAG_METAL_MLA_AMX | \
     KONT_DAG_METAL_MOE_FUSED_GU | \
     KONT_DAG_METAL_MOE_4SG | \
     KONT_DAG_METAL_MOE_FUSED_RMS | \
     KONT_DAG_METAL_HYBRID_LINEAGE | \
     KONT_DAG_CUDA_GRAPH_CAPTURE | \
     KONT_DAG_CUDA_CROSS_LAYER_RMS | \
     KONT_DAG_REQUIRE_0ULP | \
     KONT_DAG_METAL_FAST_B1_DECODE | \
     KONT_DAG_METAL_FUSED_QKV | \
     KONT_DAG_CUDA_SPLITK_GQA | \
     KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE | \
     KONT_DAG_METAL_PTQ1_Q2T | \
     KONT_DAG_METAL_GDN_STATE_F16 | \
     KONT_DAG_METAL_PTQ1_AMX_PREFILL | \
     KONT_DAG_CUDA_SELECTIVE_LOGITS | \
     KONT_DAG_CUDA_LOOPED_DEPTH | \
     KONT_DAG_CUDA_PTQ1_Q2T | \
     KONT_DAG_CUDA_GDN_STATE_F16 | \
     KONT_DAG_METAL_MMAP_WEIGHTS | \
     KONT_DAG_METAL_GDN_STATE_Q8 | \
     KONT_DAG_CUDA_LINEAGE_GQA | \
     KONT_DAG_CUDA_SPLITK_MLA | \
     KONT_DAG_CUDA_GDN_STATE_Q8 | \
     KONT_DAG_CUDA_LINEAGE_MLA | \
     KONT_DAG_SCHEME_OWNED)

#define KONT_DAG_DEFAULT_FLAGS \
    (KONT_DAG_CPU_GQA_PARALLEL | \
     KONT_DAG_CPU_MLA_PARALLEL | \
     KONT_DAG_CPU_SSM_PARALLEL | \
     KONT_DAG_METAL_MLA_AMX | \
     KONT_DAG_METAL_MOE_FUSED_GU | \
     KONT_DAG_METAL_MOE_4SG | \
     KONT_DAG_METAL_MOE_FUSED_RMS | \
     KONT_DAG_METAL_HYBRID_LINEAGE | \
     KONT_DAG_CUDA_GRAPH_CAPTURE | \
     KONT_DAG_CUDA_CROSS_LAYER_RMS | \
     KONT_DAG_METAL_FUSED_QKV | \
     KONT_DAG_CUDA_SPLITK_GQA | \
     KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE | \
     KONT_DAG_METAL_PTQ1_Q2T | \
     KONT_DAG_CUDA_SELECTIVE_LOGITS | \
     KONT_DAG_CUDA_LOOPED_DEPTH | \
     KONT_DAG_CUDA_PTQ1_Q2T | \
     KONT_DAG_METAL_MMAP_WEIGHTS | \
     KONT_DAG_CUDA_LINEAGE_GQA | \
     KONT_DAG_CUDA_SPLITK_MLA | \
     KONT_DAG_CUDA_LINEAGE_MLA)

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(((KONT_DAG_DEFAULT_FLAGS & KONT_DAG_FAST_ONLY_FLAGS_MASK) == 0u), "Audit0ULP default DAG flags must never include FastCommodity-only bits");
_Static_assert(((KONT_DAG_REQUIRE_0ULP & KONT_DAG_FAST_ONLY_FLAGS_MASK) == 0u), "KONT_DAG_REQUIRE_0ULP must be disjoint from FastCommodity-only bits");
_Static_assert(((KONT_DAG_DEFAULT_FLAGS & KONT_DAG_KNOWN_FLAGS_MASK) == KONT_DAG_DEFAULT_FLAGS), "All default DAG flags must belong to KONT_DAG_KNOWN_FLAGS_MASK");
_Static_assert(((KONT_DAG_FAST_ONLY_FLAGS_MASK & KONT_DAG_KNOWN_FLAGS_MASK) == KONT_DAG_FAST_ONLY_FLAGS_MASK), "All FastCommodity DAG flags must belong to KONT_DAG_KNOWN_FLAGS_MASK");
_Static_assert(((KONT_DAG_SCHEME_OWNED & KONT_DAG_KNOWN_FLAGS_MASK) != 0u), "KONT_DAG_SCHEME_OWNED must belong to KONT_DAG_KNOWN_FLAGS_MASK");
#endif

#endif /* KONT_DAG_FLAGS_GEN_H */
