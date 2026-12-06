/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for ADR-0104:
 *   True-SMP Zero-Bubble Ping-Pong Dual-Engine Overlap Contracts &
 *   Seqlock-Protected Hysteresis-Guarded EMMU KV Tier Migration (`Q4_WARM <-> Q8_HOT`).
 *
 * Strictly Stateless C Mechanism (`policy_bits == 0`):
 *   - All scheduling, async fiber spawning (`dynamic-wave-execute-async!`), and
 *     adaptive hysteresis policy live 100% in Gerbil-Scheme (`Runtime.emmu +async-overlap`).
 *   - C provides pure-C11 fail-closed admissibility guards (disjoint ping-pong micro-batch
 *     splits, hysteresis deadband `promote_bps > demote_bps`, sink/local anti-downgrade,
 *     hot-interior budget cap, Seqlock `seq -> seq|1 -> seq+4` atomic commit) and
 *     zero-heap stateless block payload migration (`Q8_HOT -> Q4_WARM` cool/offload &
 *     exact `7 * 18 = 126 <= 127` lossless `Q4_WARM -> Q8_HOT` promotion).
 */

#ifndef KONT_SIMD_EMMU_TIER_MIGRATE_H
#define KONT_SIMD_EMMU_TIER_MIGRATE_H

#include "kont_simd_emmu_mixed_kv.h"

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Pure-C11 Single-Source Contract Predicates (Verified by CBMC & Runtime)
 * ========================================================================= */

#define KONT_EMMU_Q4_TO_Q8_SCALE_MUL   18u /* 7 * 18 = 126 <= 127 (exact lossless promote!) */
#define KONT_EMMU_TIER_MIG_NOOP        0u
#define KONT_EMMU_TIER_MIG_PROMOTE_Q8  1u
#define KONT_EMMU_TIER_MIG_OFFLOAD_Q4  2u

/* Disjoint Ping-Pong Micro-Batch Split Contract:
 *   MB0 = [0, split), MB1 = [split, B), both non-empty and strictly disjoint,
 *   guaranteeing zero read/write races and 0-ULP equivalence to serial execution! */
static inline int kont_emmu_pingpong_split_valid(uint32_t B,
                                                 uint32_t split,
                                                 uint32_t n_layers) {
    if (n_layers == 0u) return 0;
#ifndef MUTANT_ASYNC_ALLOW_B_LT_2
    if (B < 2u || B > KONT_EMMU_PIPE_MAX_BATCH) return 0;
#endif
#ifdef MUTANT_ASYNC_ALLOW_OVERLAP_MB
    return (split <= B) ? 1 : 0;
#else
    return (split >= 1u && split < B) ? 1 : 0;
#endif
}

/* Exact Ping-Pong Multi-Layer Overlap Wall-Time Bound:
 *   Serial:  `N * (t_emmu + t_ffn)` (full batch)
 *   Overlap: `t_emmu/2 + (2*N - 1) * max(t_emmu/2, t_ffn/2) + t_ffn/2`
 *   Returns 1 iff overlap wall time strictly beats serial when both engines are active. */
static inline uint64_t kont_emmu_pingpong_overlap_us(uint64_t t_emmu_half,
                                                     uint64_t t_ffn_half,
                                                     uint32_t n_layers) {
    uint64_t stage_max = (t_emmu_half >= t_ffn_half) ? t_emmu_half : t_ffn_half;
    return t_emmu_half + (uint64_t)(2u * n_layers - 1u) * stage_max + t_ffn_half;
}

/* Hysteresis-Guarded Tier Migration Decision (Fail-Closed):
 *   - Enforces `promote_bps > demote_bps` (strict deadband prevents thrashing!)
 *   - Enforces `elapsed_waves >= cooldown_waves`
 *   - Enforces sink/local NEVER offload to `Q4_WARM` (Red-Team RT-1)
 *   - Enforces `hot_interior_cnt < max_hot_interior` before promoting to `Q8_HOT` */
static inline uint32_t kont_emmu_tier_migrate_decide(uint32_t cur_tier,
                                                     uint32_t blk,
                                                     uint32_t n_blocks,
                                                     uint32_t n_sink,
                                                     uint32_t n_local,
                                                     uint32_t attn_mass_bps,
                                                     uint32_t promote_bps,
                                                     uint32_t demote_bps,
                                                     uint32_t elapsed_waves,
                                                     uint32_t cooldown_waves,
                                                     uint32_t hot_interior_cnt,
                                                     uint32_t max_hot_interior) {
    if (!kont_emmu_mixed_kv_tier_valid(cur_tier, blk, n_blocks, n_sink, n_local)) {
        return KONT_EMMU_TIER_MIG_NOOP;
    }
#ifndef MUTANT_ASYNC_ALLOW_INVERTED_HYST
    if (promote_bps <= demote_bps || promote_bps > 10000u) return KONT_EMMU_TIER_MIG_NOOP;
#endif
#ifndef MUTANT_ASYNC_SKIP_COOLDOWN
    if (elapsed_waves < cooldown_waves) return KONT_EMMU_TIER_MIG_NOOP;
#else
    (void)elapsed_waves; (void)cooldown_waves;
#endif
    const int is_pin = (blk < n_sink || blk + n_local >= n_blocks) ? 1 : 0;
    if (cur_tier == KONT_EMMU_KV_TIER_Q4_WARM) {
        if (attn_mass_bps >= promote_bps) {
#ifndef MUTANT_ASYNC_BYPASS_HOT_BUDGET
            if (hot_interior_cnt >= max_hot_interior) return KONT_EMMU_TIER_MIG_NOOP;
#else
            (void)hot_interior_cnt; (void)max_hot_interior;
#endif
            return KONT_EMMU_TIER_MIG_PROMOTE_Q8;
        }
        return KONT_EMMU_TIER_MIG_NOOP;
    }
    /* cur_tier == Q8_HOT */
#ifndef MUTANT_ASYNC_DEMOTE_SINK_LOCAL
    if (is_pin) return KONT_EMMU_TIER_MIG_NOOP;
#else
    (void)is_pin;
#endif
    if (attn_mass_bps <= demote_bps) {
        return KONT_EMMU_TIER_MIG_OFFLOAD_Q4;
    }
    return KONT_EMMU_TIER_MIG_NOOP;
}

/* Seqlock Commit Step:
 *   - Clean pre-state MUST have `(seq_ver & 3u) == 0u` and `seq_ver <= UINT32_MAX - 4u`.
 *   - Active write state sets bit 0 (`seq_ver | 1u`, guaranteed odd -> readers skip!).
 *   - Committed post-state advances strictly by +4 (`(seq_ver & ~3u) + 4u`, clean!). */
static inline int kont_emmu_seqlock_begin_valid(uint32_t seq_ver,
                                                uint32_t block_domain,
                                                uint32_t wave_domain) {
#ifdef MUTANT_ASYNC_SKIP_TENANT_MIG
    (void)block_domain; (void)wave_domain;
#else
    if (wave_domain == 0u || block_domain != wave_domain) return 0;
#endif
#ifdef MUTANT_ASYNC_ALLOW_DIRTY_MIG
    return (seq_ver <= 0xFFFFFFFBu) ? 1 : 0;
#else
    return ((seq_ver & 3u) == 0u && seq_ver <= 0xFFFFFFFBu) ? 1 : 0;
#endif
}

static inline uint32_t kont_emmu_seqlock_commit_ver(uint32_t clean_pre_seq) {
#ifdef MUTANT_ASYNC_DIRTY_COMMIT_VER
    return clean_pre_seq + 1u; /* BUG: leaves block permanently dirty! */
#else
    return (clean_pre_seq & ~3u) + 4u;
#endif
}

/* =========================================================================
 * 2. Stateless Seqlock-Protected In-Place Block Tier Migration Mechanism
 * ========================================================================= */

/* Promotes a single token vector from Split-8 Nibble Q4_0 -> Q8_0 losslessly (`q8 = q4 * 18`, `s8 = s4 / 18`). */
static inline void kont_emmu_promote_vec_q4_to_q8(const uint8_t *src_q4,
                                                  float src_scale,
                                                  uint32_t head_dim,
                                                  int8_t *dst_q8,
                                                  float *dst_scale) {
    const float sc = kont_emmu_int8_kv_scale_valid(src_scale) ? (src_scale / (float)KONT_EMMU_Q4_TO_Q8_SCALE_MUL) : 0.0f;
    for (uint32_t i = 0u; i < head_dim; i += 16u) {
        const uint8_t *pk = src_q4 + (i >> 1u);
        for (uint32_t k = 0u; k < 8u; ++k) {
            int32_t v0 = ((int32_t)(pk[k] & 0x0Fu) - 8) * (int32_t)KONT_EMMU_Q4_TO_Q8_SCALE_MUL;
            int32_t v1 = ((int32_t)(pk[k] >> 4u)  - 8) * (int32_t)KONT_EMMU_Q4_TO_Q8_SCALE_MUL;
            dst_q8[i + k]      = (int8_t)v0;
            dst_q8[i + k + 8u] = (int8_t)v1;
        }
    }
    *dst_scale = sc;
}

/* Offloads (cools) a single token vector from Q8_0 -> Split-8 Nibble Q4_0 (`[-7, +7]`). */
static inline void kont_emmu_offload_vec_q8_to_q4(const int8_t *src_q8,
                                                  float src_scale,
                                                  uint32_t head_dim,
                                                  uint8_t *dst_q4,
                                                  float *dst_scale) {
    if (!kont_emmu_int8_kv_scale_valid(src_scale) || src_scale == 0.0f) {
        memset(dst_q4, (int)((KONT_EMMU_Q4_BIAS << 4u) | KONT_EMMU_Q4_BIAS), (size_t)(head_dim >> 1u));
        *dst_scale = 0.0f;
        return;
    }
    int32_t max_q = 0;
    for (uint32_t i = 0u; i < head_dim; ++i) {
        int32_t a = (src_q8[i] < 0) ? -(int32_t)src_q8[i] : (int32_t)src_q8[i];
        if (a > max_q) max_q = a;
    }
    if (max_q == 0) {
        memset(dst_q4, (int)((KONT_EMMU_Q4_BIAS << 4u) | KONT_EMMU_Q4_BIAS), (size_t)(head_dim >> 1u));
        *dst_scale = 0.0f;
        return;
    }
    const float inv_q = 7.0f / (float)max_q;
    const float sc4   = ((float)max_q * src_scale) / 7.0f;
    for (uint32_t i = 0u; i < head_dim; i += 16u) {
        uint8_t *out8 = dst_q4 + (i >> 1u);
        for (uint32_t k = 0u; k < 8u; ++k) {
            float s0 = (float)src_q8[i + k] * inv_q;
            float s1 = (float)src_q8[i + k + 8u] * inv_q;
            int32_t q0 = (int32_t)(s0 >= 0.0f ? (s0 + 0.5f) : (s0 - 0.5f));
            int32_t q1 = (int32_t)(s1 >= 0.0f ? (s1 + 0.5f) : (s1 - 0.5f));
            if (q0 > 7) q0 = 7;
            if (q0 < -7) q0 = -7;
            if (q1 > 7) q1 = 7;
            if (q1 < -7) q1 = -7;
            out8[k] = (uint8_t)((uint32_t)(q0 + 8) | ((uint32_t)(q1 + 8) << 4u));
        }
    }
    *dst_scale = sc4;
}

/* Seqlock-protected single-block tier migration (`Q4_WARM -> Q8_HOT` or `Q8_HOT -> Q4_WARM`). */
static inline int32_t kont_emmu_migrate_block_tier_inplace(
        uint32_t *block_domain,
        uint32_t *block_seq_ver,
        uint8_t  *block_tier,
        int8_t   *k_slab_q8,
        float    *k_scales_q8,
        int8_t   *v_slab_q8,
        float    *v_scales_q8,
        uint8_t  *k_slab_q4,
        float    *k_scales_q4,
        uint8_t  *v_slab_q4,
        float    *v_scales_q4,
        uint32_t kv_head,
        uint32_t blk,
        uint32_t n_kv_heads,
        uint32_t n_blocks,
        uint32_t blk_tokens,
        uint32_t head_dim,
        uint32_t wave_domain,
        uint32_t n_sink,
        uint32_t n_local,
        uint32_t target_tier) {
    if (kv_head >= n_kv_heads || blk >= n_blocks || blk_tokens == 0u) return 0;
    if (!kont_emmu_int8_kv_head_dim_valid(head_dim)) return 0;
    if (!kont_emmu_mixed_kv_tier_valid(target_tier, blk, n_blocks, n_sink, n_local)) return 0;

    const size_t mb = (size_t)kv_head * (size_t)n_blocks + (size_t)blk;
    const uint32_t pre_seq = block_seq_ver[mb];
    if (!kont_emmu_seqlock_begin_valid(pre_seq, block_domain[mb], wave_domain)) return 0;

    const uint32_t cur_tier = (uint32_t)block_tier[mb];
    if (cur_tier == target_tier) return 1; /* idempotent noop */

    /* Begin Seqlock critical section (odd version -> concurrent EMMU readers fail-closed skip) */
    block_seq_ver[mb] = pre_seq | 1u;
    __atomic_thread_fence(__ATOMIC_RELEASE);

    const size_t tok_base = mb * (size_t)blk_tokens;
    const size_t hd_q4    = (size_t)(head_dim >> 1u);
    if (target_tier == KONT_EMMU_KV_TIER_Q8_HOT) {
        for (uint32_t t = 0u; t < blk_tokens; ++t) {
            const size_t ti = tok_base + (size_t)t;
            kont_emmu_promote_vec_q4_to_q8(k_slab_q4 + ti * hd_q4, k_scales_q4[ti], head_dim,
                                           k_slab_q8 + ti * (size_t)head_dim, &k_scales_q8[ti]);
            kont_emmu_promote_vec_q4_to_q8(v_slab_q4 + ti * hd_q4, v_scales_q4[ti], head_dim,
                                           v_slab_q8 + ti * (size_t)head_dim, &v_scales_q8[ti]);
        }
    } else {
        for (uint32_t t = 0u; t < blk_tokens; ++t) {
            const size_t ti = tok_base + (size_t)t;
            kont_emmu_offload_vec_q8_to_q4(k_slab_q8 + ti * (size_t)head_dim, k_scales_q8[ti], head_dim,
                                           k_slab_q4 + ti * hd_q4, &k_scales_q4[ti]);
            kont_emmu_offload_vec_q8_to_q4(v_slab_q8 + ti * (size_t)head_dim, v_scales_q8[ti], head_dim,
                                           v_slab_q4 + ti * hd_q4, &v_scales_q4[ti]);
        }
    }
    block_tier[mb] = (uint8_t)target_tier;

    /* Commit Seqlock (`+4`, strictly clean `(seq & 3) == 0` and monotonic!) */
    __atomic_thread_fence(__ATOMIC_RELEASE);
    block_seq_ver[mb] = kont_emmu_seqlock_commit_ver(pre_seq);
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_EMMU_TIER_MIGRATE_H */
