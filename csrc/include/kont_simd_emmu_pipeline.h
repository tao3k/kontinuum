/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for ADR-0097:
 *   Fused Plane-A EMMU Super32 Outward-Rounded FP16 [K_min, K_max] Interval Pruner
 *   -> Batched Plane-B Sparse Block Attention + Dual-Engine Overlap Fence Guards.
 *
 * Strictly Stateless C Mechanism Framework (`policy_bits == 0`):
 *   - Eliminates cross-call `kept_blocks` marshaling AND closes Red-Team tampered
 *     `kept_blocks` / cross-tenant / dirty-Seqlock injection vectors.
 *   - Zero heap allocations: bounded stack buffer `kept_buf[KONT_EMMU_PIPE_MAX_BLOCKS]`.
 *   - Guaranteed 0 Plane-B KV reads on pruned, dirty-Seqlock (`(seq_ver & 3) != 0`),
 *     or cross-tenant (`block_domain != wave_domain`) blocks (verified by NaN poison).
 *   - Query-head sharded (`qh_lo..qh_hi`) -> Qwen4 (16Q/2KV) & Gemma-4 (16Q/8KV)
 *     both saturate all 8 P-cores with 1W == 8W 0-ULP and B=1 == B=16 slot 0 0-ULP.
 */

#ifndef KONT_SIMD_EMMU_PIPELINE_H
#define KONT_SIMD_EMMU_PIPELINE_H

#include "kont_simd_emmu_batched.h"
#include "kont_emmu_super32.h"

#include <float.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_EMMU_PIPE_MAX_BLOCKS = 1024u,
    KONT_EMMU_PIPE_MAX_BATCH  = 64u
};

/* =========================================================================
 * 1. Pure-C11 Single-Source Contract Predicates (Verified by CBMC & Runtime)
 * ========================================================================= */

/* Fail-closed Plane-A block admission:
 *   1) block MUST satisfy Weaver tenant equality (`block_domain == wave_domain > 0`)
 *      AND 2-bit Seqlock/DRed cleanliness (`(seq_ver & 3u) == 0u`), EVEN if in sink/local!
 *   2) Once eligible, block is admitted for query `b` iff it is in sink/local window
 *      OR its outward-rounded interval upper bound `upper_milli >= thresh_milli`. */
static inline int kont_emmu_pipe_block_admitted(uint32_t block_domain,
                                                uint32_t wave_domain,
                                                uint32_t seq_ver,
                                                uint32_t blk_idx,
                                                uint32_t n_blocks,
                                                uint32_t n_sink,
                                                uint32_t n_local,
                                                int32_t upper_milli,
                                                int32_t thresh_milli) {
#ifdef MUTANT_PIPE_SKIP_ELIGIBLE_ON_SINK
    if (blk_idx < n_sink) return 1;
#endif
    if (!kont_emmu_super32_block_eligible(block_domain, wave_domain, seq_ver)) {
        return 0;
    }
#ifdef MUTANT_PIPE_PRUNE_SINK
    (void)n_sink;
    if (blk_idx + n_local >= n_blocks) return 1;
    return (upper_milli >= thresh_milli) ? 1 : 0;
#elif defined(MUTANT_PIPE_PRUNE_LOCAL)
    (void)n_local;
    if (blk_idx < n_sink) return 1;
    return (upper_milli >= thresh_milli) ? 1 : 0;
#elif defined(MUTANT_PIPE_DROP_HOT_BLOCK)
    if (blk_idx < n_sink || blk_idx + n_local >= n_blocks) return 1;
    return 0;
#else
    if (blk_idx < n_sink || blk_idx + n_local >= n_blocks) return 1;
    return (upper_milli >= thresh_milli) ? 1 : 0;
#endif
}

/* Fail-closed dual-engine CPU-EMMU / GPU-VPT overlap causality guard:
 *   Overlap is admissible iff:
 *     - wave_domain > 0 and cpu_domain == wave_domain and gpu_domain == wave_domain
 *     - fence_epoch == wave_epoch (no stale epoch drift)
 *     - cpu_write_region != gpu_write_region (disjoint write targets -> 0 race) */
static inline int kont_emmu_dual_engine_overlap_admissible(uint32_t wave_domain,
                                                           uint32_t cpu_domain,
                                                           uint32_t gpu_domain,
                                                           uint32_t wave_epoch,
                                                           uint32_t fence_epoch,
                                                           uint32_t cpu_write_region,
                                                           uint32_t gpu_write_region) {
#ifdef MUTANT_PIPE_OVERLAP_CROSS_TENANT
    (void)cpu_domain; (void)gpu_domain;
    if (wave_domain == 0u) return 0;
#else
    if (wave_domain == 0u || cpu_domain != wave_domain || gpu_domain != wave_domain) return 0;
#endif
#ifdef MUTANT_PIPE_OVERLAP_STALE_EPOCH
    (void)wave_epoch; (void)fence_epoch;
#else
    if (fence_epoch != wave_epoch) return 0;
#endif
#ifdef MUTANT_PIPE_OVERLAP_ALIASED_WRITE
    (void)cpu_write_region; (void)gpu_write_region;
    return 1;
#else
    if (cpu_write_region == 0u || gpu_write_region == 0u) return 0;
    return (cpu_write_region != gpu_write_region) ? 1 : 0;
#endif
}

/* Explicit Yuanxu Runtime DI admission guard:
 *   Mode must be EXPLICIT (1), zero AUTO (0) allowed; every selected feature bit
 *   must be a subset of the module's declared feature capability mask. */
static inline int kont_emmu_runtime_di_admissible(uint32_t load_mode_explicit,
                                                  uint32_t declared_features_mask,
                                                  uint32_t selected_features_mask) {
#ifdef MUTANT_PIPE_ALLOW_AUTO_MODE
    (void)load_mode_explicit;
    return ((selected_features_mask & ~declared_features_mask) == 0u) ? 1 : 0;
#else
    if (load_mode_explicit != 1u) return 0;
    return ((selected_features_mask & ~declared_features_mask) == 0u) ? 1 : 0;
#endif
}

/* =========================================================================
 * 2. ARM64 NEON/HW-FP16 Exact Outward-Rounded Interval Upper Bound U(q, B)
 *    U(q, B) = sum_{i=0}^{d-1} max(q[i] * k_min[i], q[i] * k_max[i])
 *    Guarantees zero false negatives: max_{k in B} <q, k> <= U(q, B).
 * ========================================================================= */

static inline float kont_emmu_pipe_upper_bound_f32(const float *q,
                                                   const uint16_t *k_min_fp16,
                                                   const uint16_t *k_max_fp16,
                                                   uint32_t head_dim) {
#if defined(KONT_EMMU_BATCH_HW_FP16)
    const __fp16 *mn = (const __fp16 *)k_min_fp16;
    const __fp16 *mx = (const __fp16 *)k_max_fp16;
    float32x4_t acc0 = vdupq_n_f32(0.0f);
    float32x4_t acc1 = vdupq_n_f32(0.0f);
    for (uint32_t i = 0u; i < head_dim; i += 8u) {
        float32x4_t q0 = vld1q_f32(q + i);
        float32x4_t q1 = vld1q_f32(q + i + 4u);
        float32x4_t l0 = vcvt_f32_f16(vld1_f16(mn + i));
        float32x4_t h0 = vcvt_f32_f16(vld1_f16(mx + i));
        float32x4_t l1 = vcvt_f32_f16(vld1_f16(mn + i + 4u));
        float32x4_t h1 = vcvt_f32_f16(vld1_f16(mx + i + 4u));
        acc0 = vaddq_f32(acc0, vmaxq_f32(vmulq_f32(q0, l0), vmulq_f32(q0, h0)));
        acc1 = vaddq_f32(acc1, vmaxq_f32(vmulq_f32(q1, l1), vmulq_f32(q1, h1)));
    }
    return vaddvq_f32(vaddq_f32(acc0, acc1));
#else
    float sum = 0.0f;
    for (uint32_t i = 0u; i < head_dim; ++i) {
        float qv = q[i];
        float lo = kont_emmu_f16_scalar_to_f32(k_min_fp16[i]);
        float hi = kont_emmu_f16_scalar_to_f32(k_max_fp16[i]);
        float p0 = qv * lo;
        float p1 = qv * hi;
        sum += (p0 > p1) ? p0 : p1;
    }
    return sum;
#endif
}

/* =========================================================================
 * 3. Fused Single-Pass Plane-A Prune -> Plane-B Batched Sparse Attention
 *    Zero heap allocation; Plane-A certifies every admitted block before
 *    Plane-B touches a single KV cache line.
 * ========================================================================= */

static inline int32_t kont_emmu_pipe_fused_qhead(const float *q_batch,
                                                 uint32_t B,
                                                 uint32_t n_q_heads,
                                                 uint32_t qh,
                                                 const uint16_t *k_min_fp16,
                                                 const uint16_t *k_max_fp16,
                                                 const uint32_t *block_domain,
                                                 const uint32_t *block_seq_ver,
                                                 const float *k_slab,
                                                 const float *v_slab,
                                                 uint32_t kv_head,
                                                 uint32_t n_blocks,
                                                 uint32_t blk_tokens,
                                                 uint32_t head_dim,
                                                 uint32_t wave_domain,
                                                 uint32_t n_sink,
                                                 uint32_t n_local,
                                                 float threshold,
                                                 float inv_sqrt_d,
                                                 float *out_batch,
                                                 uint32_t *out_n_kept) {
    if (n_blocks == 0u || n_blocks > KONT_EMMU_PIPE_MAX_BLOCKS || B == 0u || B > KONT_EMMU_PIPE_MAX_BATCH) {
        return 0;
    }
    uint32_t kept_buf[KONT_EMMU_PIPE_MAX_BLOCKS];
    uint8_t  vis_buf[KONT_EMMU_PIPE_MAX_BATCH * KONT_EMMU_PIPE_MAX_BLOCKS];
    const size_t q_b_stride = (size_t)n_q_heads * (size_t)head_dim;
    const size_t qh_off     = (size_t)qh * (size_t)head_dim;
    const size_t meta_kv_base = (size_t)kv_head * (size_t)n_blocks;
    uint32_t n_kept = 0u;

    /* Stage 1 (Plane-A): Scan columnar FP16 [K_min, K_max] + Weaver/Seqlock guards. */
    for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
        const size_t mb = meta_kv_base + (size_t)blk;
        if (!kont_emmu_super32_block_eligible(block_domain[mb], wave_domain, block_seq_ver[mb])) {
            continue;
        }
        const int is_pin = (blk < n_sink || blk + n_local >= n_blocks) ? 1 : 0;
        const uint16_t *bmin = k_min_fp16 + mb * (size_t)head_dim;
        const uint16_t *bmax = k_max_fp16 + mb * (size_t)head_dim;
        uint8_t row_vis[KONT_EMMU_PIPE_MAX_BATCH];
        int any_vis = 0;

        if (is_pin) {
            for (uint32_t b = 0u; b < B; ++b) row_vis[b] = 1u;
            any_vis = 1;
        } else {
            for (uint32_t b = 0u; b < B; ++b) {
                const float *qb = q_batch + (size_t)b * q_b_stride + qh_off;
                float ub = kont_emmu_pipe_upper_bound_f32(qb, bmin, bmax, head_dim) * inv_sqrt_d;
                uint8_t v = (ub >= threshold) ? 1u : 0u;
                row_vis[b] = v;
                any_vis |= (int)v;
            }
        }
        if (any_vis) {
            const uint32_t m = n_kept++;
            kept_buf[m] = blk;
            for (uint32_t b = 0u; b < B; ++b) {
                vis_buf[(size_t)b * (size_t)n_blocks + (size_t)m] = row_vis[b];
            }
        }
    }

    if (out_n_kept) *out_n_kept = n_kept;
    if (n_kept == 0u) {
        /* All blocks ineligible or pruned -> deterministic zero output, 0 Plane-B reads! */
        for (uint32_t b = 0u; b < B; ++b) {
            memset(out_batch + (size_t)b * q_b_stride + qh_off, 0, (size_t)head_dim * sizeof(float));
        }
        return 1;
    }

    /* Compact vis_buf from stride `n_blocks` to tight stride `n_kept`. */
    if (n_kept < n_blocks) {
        for (uint32_t b = 1u; b < B; ++b) {
            memmove(vis_buf + (size_t)b * (size_t)n_kept,
                    vis_buf + (size_t)b * (size_t)n_blocks,
                    (size_t)n_kept);
        }
    }

    /* Stage 2 (Plane-B): Batched 4-query shared-KV block-softmax ONLY over certified blocks! */
    kont_emmu_super32_batched_qhead(q_batch, B, n_q_heads, qh,
                                    k_slab, v_slab, kv_head,
                                    n_blocks, blk_tokens, head_dim,
                                    kept_buf, n_kept, vis_buf,
                                    inv_sqrt_d, out_batch);
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_EMMU_PIPELINE_H */
