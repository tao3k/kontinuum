/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Scheme-Lowered Compute DAG Execution Descriptor ABI (`csrc/include/kont_dag_desc.h`):
 *   Single source of truth for per-graph compute-fusion, tiling, parallelism,
 *   and graph-capture configuration lowered by compiled Gerbil Scheme
 *   (`compiler/graph-ir/dag-lowerer.ss`) into the refcounted engine execution
 *   graph. C/Metal/CUDA hot loops read ONLY this 64-byte cacheline-aligned
 *   descriptor with ZERO per-layer `getenv()` scans.
 */

#ifndef KONT_DAG_DESC_H
#define KONT_DAG_DESC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Lowered Compute DAG execution feature flags (synthesized by Gerbil Scheme). */
#define KONT_DAG_CPU_GQA_PARALLEL     (1u << 0)
#define KONT_DAG_CPU_MLA_PARALLEL     (1u << 1)
#define KONT_DAG_CPU_SSM_PARALLEL     (1u << 2)
#define KONT_DAG_METAL_MLA_AMX        (1u << 3)
#define KONT_DAG_METAL_MOE_FUSED_GU   (1u << 4)
#define KONT_DAG_METAL_MOE_4SG        (1u << 5)
#define KONT_DAG_METAL_MOE_FUSED_RMS  (1u << 6)
#define KONT_DAG_METAL_HYBRID_LINEAGE (1u << 7)
#define KONT_DAG_CUDA_GRAPH_CAPTURE   (1u << 8)
#define KONT_DAG_CUDA_CROSS_LAYER_RMS (1u << 9)
#define KONT_DAG_REQUIRE_0ULP         (1u << 10)
#define KONT_DAG_METAL_FAST_B1_DECODE   (1u << 11) /* FastCommodity only; fail-closed rejected under Audit0ULP */
#define KONT_DAG_METAL_FUSED_QKV        (1u << 12)
#define KONT_DAG_CUDA_SPLITK_GQA        (1u << 13) /* 2-pass Split-8 Flash-Decoding GQA on CUDA */
#define KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE (1u << 14) /* Pure float-pipe algebraic-collapse PTQ1_0 on CUDA */
#define KONT_DAG_METAL_PTQ1_Q2T         (1u << 15) /* Lossless bijective Split-SoA 2-bit Q2T view (0-ULP safe) */
#define KONT_DAG_METAL_GDN_STATE_F16    (1u << 16) /* FastCommodity only: FP16 GDN 128x128 state DRAM (2x BW) */
#define KONT_DAG_METAL_PTQ1_AMX_PREFILL (1u << 17) /* FastCommodity only: 16KB Direct-A 8x64/64x64 AMX prefill */
#define KONT_DAG_CUDA_SELECTIVE_LOGITS  (1u << 18) /* Compact-gather selective final-token LM-head on CUDA */
#define KONT_DAG_CUDA_LOOPED_DEPTH      (1u << 19) /* 0-ULP CUDA Looped Recurrent Depth & Signed FWHT */
#define KONT_DAG_CUDA_PTQ1_Q2T          (1u << 20) /* Lossless bijective Split-SoA 2-bit Q2T on CUDA (0-ULP safe) */
#define KONT_DAG_CUDA_GDN_STATE_F16     (1u << 21) /* FastCommodity only: FP16 GDN state DRAM on CUDA (2x BW) */
#define KONT_DAG_METAL_MMAP_WEIGHTS     (1u << 22) /* Zero-copy file-backed mmap Metal weights (0-ULP safe) */
#define KONT_DAG_METAL_GDN_STATE_Q8     (1u << 23) /* FastCommodity only: Q8_0 GDN 128x128 state DRAM (4x BW/RAM) */
#define KONT_DAG_CUDA_LINEAGE_GQA       (1u << 24) /* 0-ULP Lineage-Batched Shared-Prefix Flash-GQA (cow4/cow8) on CUDA */
#define KONT_DAG_CUDA_SPLITK_MLA        (1u << 25) /* 0-ULP 2-pass Split-8 Flash-MLA (bounded SMEM) on CUDA */
#define KONT_DAG_CUDA_GDN_STATE_Q8      (1u << 26) /* FastCommodity only: Split-SoA Q8_0 GDN state DRAM on CUDA (3.76x/4x BW) */
#define KONT_DAG_CUDA_LINEAGE_MLA       (1u << 27) /* 0-ULP Lineage-Batched Shared-Prefix Flash-MLA (cow4/cow8) on CUDA */
#define KONT_DAG_SCHEME_OWNED           (1u << 31)

#define KONT_DAG_FAST_ONLY_FLAGS_MASK \
    (KONT_DAG_METAL_FAST_B1_DECODE | KONT_DAG_METAL_GDN_STATE_F16 | \
     KONT_DAG_METAL_PTQ1_AMX_PREFILL | KONT_DAG_CUDA_GDN_STATE_F16 | \
     KONT_DAG_METAL_GDN_STATE_Q8 | KONT_DAG_CUDA_GDN_STATE_Q8)

#define KONT_DAG_KNOWN_FLAGS_MASK \
    (KONT_DAG_CPU_GQA_PARALLEL | KONT_DAG_CPU_MLA_PARALLEL | KONT_DAG_CPU_SSM_PARALLEL | \
     KONT_DAG_METAL_MLA_AMX | KONT_DAG_METAL_MOE_FUSED_GU | KONT_DAG_METAL_MOE_4SG | \
     KONT_DAG_METAL_MOE_FUSED_RMS | KONT_DAG_METAL_HYBRID_LINEAGE | \
     KONT_DAG_CUDA_GRAPH_CAPTURE | KONT_DAG_CUDA_CROSS_LAYER_RMS | \
     KONT_DAG_REQUIRE_0ULP | KONT_DAG_METAL_FAST_B1_DECODE | \
     KONT_DAG_METAL_FUSED_QKV | KONT_DAG_CUDA_SPLITK_GQA | \
     KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE | KONT_DAG_METAL_PTQ1_Q2T | \
     KONT_DAG_METAL_GDN_STATE_F16 | KONT_DAG_METAL_PTQ1_AMX_PREFILL | \
     KONT_DAG_CUDA_SELECTIVE_LOGITS | KONT_DAG_CUDA_LOOPED_DEPTH | \
     KONT_DAG_CUDA_PTQ1_Q2T | KONT_DAG_CUDA_GDN_STATE_F16 | \
     KONT_DAG_METAL_MMAP_WEIGHTS | KONT_DAG_METAL_GDN_STATE_Q8 | \
     KONT_DAG_CUDA_LINEAGE_GQA | KONT_DAG_CUDA_SPLITK_MLA | \
     KONT_DAG_CUDA_GDN_STATE_Q8 | KONT_DAG_CUDA_LINEAGE_MLA | \
     KONT_DAG_SCHEME_OWNED)

#define KONT_DAG_DEFAULT_FLAGS \
    (KONT_DAG_CPU_GQA_PARALLEL | KONT_DAG_CPU_MLA_PARALLEL | KONT_DAG_CPU_SSM_PARALLEL | \
     KONT_DAG_METAL_MLA_AMX | KONT_DAG_METAL_MOE_FUSED_GU | KONT_DAG_METAL_MOE_4SG | \
     KONT_DAG_METAL_MOE_FUSED_RMS | KONT_DAG_METAL_HYBRID_LINEAGE | \
     KONT_DAG_CUDA_GRAPH_CAPTURE | KONT_DAG_CUDA_CROSS_LAYER_RMS | \
     KONT_DAG_METAL_FUSED_QKV | KONT_DAG_CUDA_SPLITK_GQA | \
     KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE | KONT_DAG_METAL_PTQ1_Q2T | \
     KONT_DAG_CUDA_SELECTIVE_LOGITS | KONT_DAG_CUDA_LOOPED_DEPTH | \
     KONT_DAG_CUDA_PTQ1_Q2T | KONT_DAG_METAL_MMAP_WEIGHTS | \
     KONT_DAG_CUDA_LINEAGE_GQA | KONT_DAG_CUDA_SPLITK_MLA | \
     KONT_DAG_CUDA_LINEAGE_MLA)

/* Hardware ceiling bounds enforced fail-closed by `kont_dag_desc_validate`. */
#define KONT_DAG_MAX_CPU_MIN_OPS          67108864u /* 64M ops upper safety cap */
#define KONT_DAG_MAX_METAL_SWIGLU_BATCH   64u
#define KONT_DAG_MAX_METAL_MULTI_BATCH    64u
#define KONT_DAG_MAX_CUDA_GRAPH_BATCH     32u
#define KONT_DAG_MAX_METAL_MOE_BATCH      256u
#define KONT_DAG_MAX_METAL_MOE_DIM        16384u

/* Default silicon-calibrated thresholds (Apple Silicon / Portable SMP / CUDA SM90). */
#define KONT_DAG_DEFAULT_CPU_MIN_OPS      786432u
#define KONT_DAG_DEFAULT_MOE_4SG_MIN_B    16u
#define KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM  512u
#define KONT_DAG_DEFAULT_MOE_RMS_MIN_B    8u
#define KONT_DAG_DEFAULT_SWIGLU_MAX_B     16u
#define KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B 48u
#define KONT_DAG_DEFAULT_CUDA_GRAPH_MAX_B 32u

typedef struct kont_dag_desc {
    uint64_t dag_digest_fnv64;          /* Canonical FNV-64 over flags + thresholds */
    uint32_t flags;                     /* KONT_DAG_* bitmask */
    uint32_t cpu_gqa_min_ops;           /* Min ops before CPU GQA pool wakeup (0 = always) */
    uint32_t cpu_mla_min_ops;           /* Min ops before CPU MLA pool wakeup (0 = always) */
    uint32_t cpu_ssm_min_ops;           /* Min ops before CPU SSM pool wakeup (0 = always) */
    uint16_t metal_moe_4sg_min_batch;   /* Min batch B for Metal 4sg 8x64 MoE (>= 1) */
    uint16_t metal_moe_4sg_min_dim;     /* Min N_per_exp for Metal 4sg 8x64 MoE */
    uint16_t metal_moe_rms_min_batch;   /* Min batch B for Metal fused MoE Reduce+RMSNorm (>= 1) */
    uint16_t metal_fused_swiglu_max_b;  /* Max batch B for Metal fused Gate+Up+SwiGLU */
    uint16_t metal_multi_proj_max_b;    /* Max batch B for Metal fused Multi-Proj */
    uint16_t cuda_graph_max_batch;      /* Max bucketed batch B for CUDA Graph capture */
    uint32_t generation;                /* Monotonic Scheme DAG compiler generation */
    uint32_t _reserved;
} kont_dag_desc_t;

/* Pure C11 canonical FNV-64 DAG digest (exact match with Scheme `scheme-dag-digest-fnv64`). */
uint64_t kont_dag_desc_digest_fnv64(const kont_dag_desc_t *dag);

/* Populate canonical default DAG descriptor with computed digest (`KONT_DAG_SCHEME_OWNED` clear). */
void     kont_dag_desc_init_default(kont_dag_desc_t *out, uint8_t require_0ulp);

/* Fail-closed DAG descriptor validator: rejects unknown flags, custody downgrade, out-of-range
 * thresholds, zero digest, or mismatched canonical digest. Returns 1 if valid, 0 otherwise. */
int32_t  kont_dag_desc_validate(const kont_dag_desc_t *dag, uint8_t require_0ulp);

/* Flat-argument canonical digest helper for cross-language Scheme <-> C11 FFI verification. */
uint64_t kont_dag_desc_compute_digest_fields(uint32_t flags,
                                             uint32_t cpu_gqa_min_ops,
                                             uint32_t cpu_mla_min_ops,
                                             uint32_t cpu_ssm_min_ops,
                                             uint32_t metal_moe_4sg_min_batch,
                                             uint32_t metal_moe_4sg_min_dim,
                                             uint32_t metal_moe_rms_min_batch,
                                             uint32_t metal_fused_swiglu_max_b,
                                             uint32_t metal_multi_proj_max_b,
                                             uint32_t cuda_graph_max_batch);

/* O(1) L1-cached hot-loop DAG predicates (ZERO `getenv()` scans). */
static inline int kont_dag_cpu_gqa_parallel(const kont_dag_desc_t *d, uint64_t ops) {
    if (!d || !(d->flags & KONT_DAG_CPU_GQA_PARALLEL)) return 0;
    return (ops >= (uint64_t)d->cpu_gqa_min_ops) ? 1 : 0;
}

static inline int kont_dag_cpu_mla_parallel(const kont_dag_desc_t *d, uint64_t ops) {
    if (!d || !(d->flags & KONT_DAG_CPU_MLA_PARALLEL)) return 0;
    return (ops >= (uint64_t)d->cpu_mla_min_ops) ? 1 : 0;
}

static inline int kont_dag_cpu_ssm_parallel(const kont_dag_desc_t *d, uint64_t ops) {
    if (!d || !(d->flags & KONT_DAG_CPU_SSM_PARALLEL)) return 0;
    return (ops >= (uint64_t)d->cpu_ssm_min_ops) ? 1 : 0;
}

static inline int kont_dag_metal_moe_4sg(const kont_dag_desc_t *d, uint32_t N_per_exp, uint32_t B) {
    if (!d || !(d->flags & KONT_DAG_METAL_MOE_4SG)) return 0;
    return (B >= (uint32_t)d->metal_moe_4sg_min_batch &&
            N_per_exp >= (uint32_t)d->metal_moe_4sg_min_dim) ? 1 : 0;
}

static inline int kont_dag_metal_moe_fused_rms(const kont_dag_desc_t *d, uint32_t B) {
    if (!d || !(d->flags & KONT_DAG_METAL_MOE_FUSED_RMS)) return 0;
    return (B >= (uint32_t)d->metal_moe_rms_min_batch) ? 1 : 0;
}

static inline int kont_dag_metal_fast_b1_allowed(const kont_dag_desc_t *d, int deterministic_gemm) {
    if (deterministic_gemm || !d) return 0;
    if ((d->flags & KONT_DAG_REQUIRE_0ULP) != 0u) return 0;
    return ((d->flags & KONT_DAG_METAL_FAST_B1_DECODE) != 0u) ? 1 : 0;
}

static inline int kont_dag_metal_fused_qkv_allowed(const kont_dag_desc_t *d, uint32_t B) {
    if (!d || !(d->flags & KONT_DAG_METAL_FUSED_QKV)) return 0;
    return (B <= (uint32_t)d->metal_multi_proj_max_b) ? 1 : 0;
}

/* Split-8 Flash-Decoding GQA on CUDA: enabled declaratively by Scheme DAG for long contexts
 * (`max_pos >= 63`, i.e. >= 64 KV tokens) to saturate GPU SMs with exact B=1==B=N 0-ULP parity. */
static inline int kont_dag_cuda_splitk_gqa(const kont_dag_desc_t *d, uint32_t max_pos) {
    if (!d || !(d->flags & KONT_DAG_CUDA_SPLITK_GQA)) return 0;
    return (max_pos >= 63u) ? 1 : 0;
}

/* Pure float-pipe algebraic-collapse PTQ1_0 GEMM/Matvec on CUDA: enabled declaratively
 * by Scheme DAG for 128-aligned ternary PTQ1_0 weights (`w_dtype == 11`, zero LUT/SMEM). */
static inline int kont_dag_cuda_ptq1_alg_collapse(const kont_dag_desc_t *d,
                                                  uint32_t w_dtype, uint32_t cols) {
    if (!d || !(d->flags & KONT_DAG_CUDA_PTQ1_ALG_COLLAPSE)) return 0;
    return (w_dtype == 11u && cols >= 128u && (cols & 127u) == 0u) ? 1 : 0;
}

static inline int kont_dag_metal_ptq1_q2t_allowed(const kont_dag_desc_t *d) {
    if (!d) return 0;
    return ((d->flags & KONT_DAG_METAL_PTQ1_Q2T) != 0u) ? 1 : 0;
}

static inline int kont_dag_metal_gdn_state_f16_allowed(const kont_dag_desc_t *d, int deterministic_gemm) {
    if (deterministic_gemm || !d) return 0;
    if ((d->flags & KONT_DAG_REQUIRE_0ULP) != 0u) return 0;
    return ((d->flags & KONT_DAG_METAL_GDN_STATE_F16) != 0u) ? 1 : 0;
}

static inline int kont_dag_metal_ptq1_amx_allowed(const kont_dag_desc_t *d, int deterministic_gemm) {
    if (deterministic_gemm || !d) return 0;
    if ((d->flags & KONT_DAG_REQUIRE_0ULP) != 0u) return 0;
    return ((d->flags & KONT_DAG_METAL_PTQ1_AMX_PREFILL) != 0u) ? 1 : 0;
}

/* Compact-gather selective final-token LM-head on CUDA (`compute_logits == 2`). */
static inline int kont_dag_cuda_selective_logits(const kont_dag_desc_t *d,
                                                 int32_t compute_logits) {
    if (!d || !(d->flags & KONT_DAG_CUDA_SELECTIVE_LOGITS)) return 0;
    return (compute_logits == 2) ? 1 : 0;
}

/* 0-ULP CUDA Looped Recurrent Depth & Signed FWHT kernels. */
static inline int kont_dag_cuda_looped_depth(const kont_dag_desc_t *d,
                                             uint32_t active_passes,
                                             uint32_t hadamard_block) {
    if (!d || !(d->flags & KONT_DAG_CUDA_LOOPED_DEPTH)) return 0;
    return (active_passes > 1u || hadamard_block > 0u) ? 1 : 0;
}

/* 0-ULP Split-SoA 2-bit ternary Q2T on CUDA (lossless bijection with PTQ1_0). */
static inline int kont_dag_cuda_ptq1_q2t_allowed(const kont_dag_desc_t *d,
                                                 uint32_t w_dtype, uint32_t cols) {
    if (!d || !(d->flags & KONT_DAG_CUDA_PTQ1_Q2T)) return 0;
    return (w_dtype == 11u && cols >= 128u && (cols & 127u) == 0u) ? 1 : 0;
}

/* FastCommodity only: FP16 Gated DeltaNet state storage on CUDA (fail-closed under Audit0ULP). */
static inline int kont_dag_cuda_gdn_state_f16_allowed(const kont_dag_desc_t *d, int deterministic_gemm) {
    if (deterministic_gemm || !d) return 0;
    if ((d->flags & KONT_DAG_REQUIRE_0ULP) != 0u) return 0;
    return ((d->flags & KONT_DAG_CUDA_GDN_STATE_F16) != 0u) ? 1 : 0;
}

static inline int kont_dag_metal_mmap_weights_allowed(const kont_dag_desc_t *d) {
    if (!d) return 0;
    return ((d->flags & KONT_DAG_METAL_MMAP_WEIGHTS) != 0u) ? 1 : 0;
}

static inline int kont_dag_metal_gdn_state_q8_allowed(const kont_dag_desc_t *d, int deterministic_gemm) {
    if (deterministic_gemm || !d) return 0;
    if ((d->flags & KONT_DAG_REQUIRE_0ULP) != 0u) return 0;
    return ((d->flags & KONT_DAG_METAL_GDN_STATE_Q8) != 0u) ? 1 : 0;
}

/* 0-ULP Lineage-Batched Shared-Prefix Flash-GQA (cow4/cow8) on CUDA. */
static inline int kont_dag_cuda_lineage_gqa(const kont_dag_desc_t *d, uint32_t batch_size) {
    if (!d || !(d->flags & KONT_DAG_CUDA_LINEAGE_GQA)) return 0;
    return (batch_size >= 2u && batch_size <= 256u) ? 1 : 0;
}

/* 0-ULP 2-pass Split-8 Flash-MLA on CUDA for long dense MLA contexts (`max_pos >= 63`). */
static inline int kont_dag_cuda_splitk_mla(const kont_dag_desc_t *d, uint32_t max_pos,
                                           uint32_t sparse_topk_blocks) {
    if (!d || !(d->flags & KONT_DAG_CUDA_SPLITK_MLA)) return 0;
    if (sparse_topk_blocks >= 2u) return 0;
    return (max_pos >= 63u) ? 1 : 0;
}

/* FastCommodity only: Split-SoA Q8_0 GDN state storage on CUDA (fail-closed under Audit0ULP). */
static inline int kont_dag_cuda_gdn_state_q8_allowed(const kont_dag_desc_t *d, int deterministic_gemm) {
    if (deterministic_gemm || !d) return 0;
    if ((d->flags & KONT_DAG_REQUIRE_0ULP) != 0u) return 0;
    return ((d->flags & KONT_DAG_CUDA_GDN_STATE_Q8) != 0u) ? 1 : 0;
}

/* 0-ULP Lineage-Batched Shared-Prefix Flash-MLA (cow4/cow8) on CUDA for dense MLA. */
static inline int kont_dag_cuda_lineage_mla(const kont_dag_desc_t *d, uint32_t batch_size,
                                            uint32_t sparse_topk_blocks) {
    if (!d || !(d->flags & KONT_DAG_CUDA_LINEAGE_MLA)) return 0;
    if (sparse_topk_blocks >= 2u) return 0;
    return (batch_size >= 2u && batch_size <= 256u) ? 1 : 0;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_DAG_DESC_H */
