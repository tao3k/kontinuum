/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Whole-Layer EMMU Super-Wave Unification C11 Stateless Mechanisms (`ADR-0109`):
 *   1. Exact 0-ULP Subgroup/Tree Radix Merkle Super-Wave Token Compaction
 *      (`B_logical <= 1024 -> B_unique`, tenant + 64-bit policy-seal isolated,
 *      stack-allocated open-addressing table, zero heap, `memcmp == 0` gather/scatter).
 *   2. Live C11 `ATTN-3` Head-Role Physical Split (`uint64_t retrieval_head_mask`)
 *      over 1,024x Mixed-KV (`Q8_0` Hot + `Q4_0` Warm) 2D SMMLA Super32 Attention:
 *        - Retrieval heads (`bit == 1`): full Plane-A pruned Super32 scan.
 *        - Local-induction heads (`bit == 0`): constant `O(sink + local)` Q8_0 Hot
 *          2D SMMLA fast path (zero Plane-A interior scan, fail-closed Weaver +
 *          2-bit Seqlock BEFORE pinning, zero reads on poisoned interior blocks).
 *   3. Platform-neutral live available-RAM + TDP QoS tier selector bridges
 *      (`REQ-EMMU-60..61` x `ADR-0105..0108`).
 *
 * Strictly stateless (`policy_bits == 0`), zero heap allocation, zero Scheme/Gambit
 * headers, zero hardcoded model names or layer counts.
 */

#ifndef KONT_SIMD_EMMU_SUPERWAVE_UNIFY_H
#define KONT_SIMD_EMMU_SUPERWAVE_UNIFY_H

#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <math.h>
#include "kont_simd_emmu_mixed_kv.h"
#include "kont_emmu_superwave_hetero.h"
#include "kont_emmu_tdp_paced_pipeline.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Extended stateless capability bitmask (preserves frozen 48B framework_caps ABI). */
#define KONT_SUPERWAVE_CAP_MERKLE_COMPACT_0ULP     (1u << 0)
#define KONT_SUPERWAVE_CAP_ATTN3_HEAD_ROLE_SPLIT   (1u << 1)
#define KONT_SUPERWAVE_CAP_TDP_ECORE_PACED         (1u << 2)
#define KONT_SUPERWAVE_CAP_METAL_2BANK_BRIDGE      (1u << 3)

#ifdef __CPROVER__
#define KONT_SW_COMPACT_MAX_LOGICAL  4u
#define KONT_SW_COMPACT_HT_SIZE      8u
#define KONT_SW_COMPACT_HT_MASK      7u
#define KONT_SW_ATTN3_MAX_BLOCKS     4u
#define KONT_SW_ATTN3_MAX_BATCH      2u
#else
#define KONT_SW_COMPACT_MAX_LOGICAL  1024u
#define KONT_SW_COMPACT_HT_SIZE      2048u
#define KONT_SW_COMPACT_HT_MASK      2047u
#define KONT_SW_ATTN3_MAX_BLOCKS     KONT_EMMU_PIPE_MAX_BLOCKS
#define KONT_SW_ATTN3_MAX_BATCH      KONT_EMMU_PIPE_MAX_BATCH
#endif

#define KONT_SW_FNV_OFFSET 14695981039346656037ULL
#define KONT_SW_FNV_PRIME  1099511628211ULL

static inline uint64_t kont_sw_fnv_mix_u64(uint64_t h, uint64_t v) {
#ifdef __CPROVER__
    h ^= v ^ (h << 7u) ^ (h >> 3u);
    return (h == 0ULL) ? 1ULL : h;
#else
    for (uint32_t i = 0u; i < 8u; ++i) {
        h ^= (v & 0xFFULL);
        h *= KONT_SW_FNV_PRIME;
        v >>= 8u;
    }
    return (h == 0ULL) ? 1ULL : h;
#endif
}

static inline uint64_t kont_sw_fnv_mix_u32(uint64_t h, uint32_t v) {
#ifdef __CPROVER__
    h ^= (uint64_t)v ^ (h << 5u) ^ (h >> 2u);
    return (h == 0ULL) ? 1ULL : h;
#else
    for (uint32_t i = 0u; i < 4u; ++i) {
        h ^= (uint64_t)(v & 0xFFu);
        h *= KONT_SW_FNV_PRIME;
        v >>= 8u;
    }
    return (h == 0ULL) ? 1ULL : h;
#endif
}

typedef struct {
    uint64_t chain_hash;
    uint64_t policy_hash64;
    uint32_t domain;
    uint32_t pos;
    uint32_t unique_idx;
    uint32_t occupied;
} kont_sw_radix_slot_t;

/* -------------------------------------------------------------------------
 * 1. Exact 0-ULP Subgroup/Tree Radix Merkle Super-Wave Compaction
 * ------------------------------------------------------------------------- */
static inline int32_t kont_emmu_merkle_compact_superwave(
    const uint32_t *tok_ids,
    const uint32_t *req_domains,
    const uint64_t *policy_hashes64,
    uint32_t n_reqs,
    uint32_t seq_len,
    uint32_t *out_gather_idx,
    uint32_t *out_scatter_map,
    uint64_t *out_unique_hashes,
    uint32_t *out_unique_count,
    uint32_t *out_saved_tokens) {
    if (!tok_ids || !req_domains || !policy_hashes64 ||
        !out_gather_idx || !out_scatter_map || !out_unique_hashes ||
        !out_unique_count || !out_saved_tokens) {
        return 0;
    }
    if (n_reqs == 0u || seq_len == 0u) return 0;
    uint64_t total64 = (uint64_t)n_reqs * (uint64_t)seq_len;
#ifndef MUTANT_SW_ALLOW_LOGICAL_OVERFLOW
    if (total64 == 0ULL || total64 > (uint64_t)KONT_SW_COMPACT_MAX_LOGICAL) return 0;
#endif
    uint32_t b_logical = (uint32_t)total64;

    for (uint32_t r = 0u; r < n_reqs; ++r) {
#ifndef MUTANT_SW_ALLOW_ZERO_DOMAIN_OR_POLICY
        if (req_domains[r] == 0u || policy_hashes64[r] == 0ULL) return 0;
#endif
    }

    kont_sw_radix_slot_t ht[KONT_SW_COMPACT_HT_SIZE];
    memset(ht, 0, sizeof(ht));

    uint32_t uniq = 0u;
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        uint32_t dom = req_domains[r];
        uint64_t pol = policy_hashes64[r];
        uint64_t h = KONT_SW_FNV_OFFSET;
#ifndef MUTANT_SW_SKIP_DOMAIN_IN_MERKLE
        h = kont_sw_fnv_mix_u32(h, dom);
#endif
#ifndef MUTANT_SW_SKIP_POLICY_IN_MERKLE
        h = kont_sw_fnv_mix_u64(h, pol);
#endif
        uint32_t row_base = r * seq_len;
        for (uint32_t p = 0u; p < seq_len; ++p) {
            uint32_t lidx = row_base + p;
            uint32_t tok  = tok_ids[lidx];
            h = kont_sw_fnv_mix_u32(h, p);
            h = kont_sw_fnv_mix_u32(h, tok);

            uint32_t slot = (uint32_t)((h ^ (h >> 32u)) & (uint64_t)KONT_SW_COMPACT_HT_MASK);
            int found = 0;
            uint32_t matched_u = 0u;

            for (uint32_t probe = 0u; probe < KONT_SW_COMPACT_HT_SIZE; ++probe) {
                uint32_t idx = (slot + probe) & KONT_SW_COMPACT_HT_MASK;
                if (!ht[idx].occupied) {
                    if (uniq >= b_logical) return 0;
                    ht[idx].chain_hash    = h;
                    ht[idx].policy_hash64 = pol;
                    ht[idx].domain        = dom;
                    ht[idx].pos           = p;
                    ht[idx].unique_idx    = uniq;
                    ht[idx].occupied      = 1u;
                    out_gather_idx[uniq]    = lidx;
                    out_unique_hashes[uniq] = h;
                    matched_u = uniq;
                    uniq++;
                    found = 1;
                    break;
                }
                int key_match = (ht[idx].chain_hash == h && ht[idx].pos == p);
#ifndef MUTANT_SW_SKIP_DOMAIN_IN_MERKLE
                key_match = key_match && (ht[idx].domain == dom);
#endif
#ifndef MUTANT_SW_SKIP_POLICY_IN_MERKLE
                key_match = key_match && (ht[idx].policy_hash64 == pol);
#endif
                if (key_match) {
#ifdef MUTANT_SW_SKIP_EXACT_PREFIX_VERIFY
                    int exact_eq = 1;
#else
                    uint32_t cand_lidx = out_gather_idx[ht[idx].unique_idx];
                    uint32_t cand_base = cand_lidx - p;
                    int exact_eq = 1;
                    for (uint32_t k = 0u; k <= p; ++k) {
                        if (tok_ids[cand_base + k] != tok_ids[row_base + k]) {
                            exact_eq = 0;
                            break;
                        }
                    }
#endif
                    if (exact_eq) {
                        matched_u = ht[idx].unique_idx;
                        found = 1;
                        break;
                    }
                }
            }
            if (!found) return 0;
            out_scatter_map[lidx] = matched_u;
        }
    }

    *out_unique_count = uniq;
    *out_saved_tokens = b_logical - uniq;
    return 1;
}

/* Exact 0-ULP Gather (`X_logical[b_logical, hidden_dim] -> X_unique[b_unique, hidden_dim]`). */
static inline int32_t kont_emmu_superwave_gather_f32(
    const float *x_logical,
    const uint32_t *gather_idx,
    uint32_t b_logical,
    uint32_t b_unique,
    uint32_t hidden_dim,
    float *x_unique) {
    if (!x_logical || !gather_idx || !x_unique) return 0;
    if (b_logical == 0u || b_unique == 0u || b_unique > b_logical || hidden_dim == 0u) return 0;
    for (uint32_t u = 0u; u < b_unique; ++u) {
        uint32_t src = gather_idx[u];
        if (src >= b_logical) return 0;
        memcpy(x_unique + (size_t)u * hidden_dim,
               x_logical + (size_t)src * hidden_dim,
               (size_t)hidden_dim * sizeof(float));
    }
    return 1;
}

/* Exact 0-ULP Fan-Out Scatter (`Y_unique[b_unique, hidden_dim] -> Y_logical[b_logical, hidden_dim]`). */
static inline int32_t kont_emmu_superwave_scatter_f32(
    const float *y_unique,
    const uint32_t *scatter_map,
    uint32_t b_logical,
    uint32_t b_unique,
    uint32_t hidden_dim,
    float *y_logical) {
    if (!y_unique || !scatter_map || !y_logical) return 0;
    if (b_logical == 0u || b_unique == 0u || b_unique > b_logical || hidden_dim == 0u) return 0;
    for (uint32_t l = 0u; l < b_logical; ++l) {
        uint32_t u = scatter_map[l];
        if (u >= b_unique) return 0;
        memcpy(y_logical + (size_t)l * hidden_dim,
               y_unique + (size_t)u * hidden_dim,
               (size_t)hidden_dim * sizeof(float));
    }
    return 1;
}

/* -------------------------------------------------------------------------
 * 2. Live C11 `ATTN-3` Head-Role Physical Split 2D SMMLA Mixed-KV Attention
 * -------------------------------------------------------------------------
 * Pure contract predicate for ATTN-3 head-role split admission. */
static inline int kont_emmu_attn3_head_role_plan_ok(uint32_t n_q_heads,
                                                    uint32_t n_kv_heads,
                                                    uint32_t pair_lo,
                                                    uint32_t pair_hi,
                                                    uint32_t n_blocks,
                                                    uint32_t n_sink,
                                                    uint32_t n_local,
                                                    uint32_t wave_domain) {
    if (wave_domain == 0u || n_blocks == 0u || n_blocks > KONT_EMMU_PIPE_MAX_BLOCKS) return 0;
#ifndef MUTANT_SW_ALLOW_ANCHOR_EXCEEDS_BLOCKS
    if (n_sink + n_local > n_blocks) return 0;
#endif
    if (!kont_emmu_fp16_kv_pair_slice_valid(pair_lo, pair_hi, n_q_heads, n_kv_heads)) return 0;
    if (n_q_heads > 64u) return 0;
    return 1;
}

/* Executes `[pair_lo, pair_hi)` query-head pairs with `uint64_t retrieval_head_mask`:
 *   - Retrieval head (`bit == 1`): full Plane-A pruned Super32 + Mixed-KV (`Q8_0`/`Q4_0`).
 *   - Local-induction head (`bit == 0`): skips Plane-A interior scan & ALL interior blocks,
 *     attending ONLY to `O(sink + local)` `Q8_0` Hot anchor blocks via 2D SMMLA!
 *   - Enforces fail-closed Weaver tenant + 2-bit Seqlock + RT-1 anti-downgrade BEFORE pinning! */
static inline int32_t kont_emmu_s32_attn3_head_role_qpair_range(
    const float    *q_batch,
    const uint16_t *k_min_fp16,
    const uint16_t *k_max_fp16,
    const uint32_t *block_domain,
    const uint32_t *block_seq_ver,
    const uint8_t  *block_tier,
    const int8_t   *k_slab_q8,
    const float    *k_scales_q8,
    const int8_t   *v_slab_q8,
    const float    *v_scales_q8,
    const uint8_t  *k_slab_q4,
    const float    *k_scales_q4,
    const uint8_t  *v_slab_q4,
    const float    *v_scales_q4,
    const uint32_t *req_domains,
    uint32_t        B,
    uint32_t        n_q_heads,
    uint32_t        n_kv_heads,
    uint32_t        pair_lo,
    uint32_t        pair_hi,
    uint32_t        n_blocks,
    uint32_t        blk_tokens,
    uint32_t        head_dim,
    uint32_t        wave_domain,
    uint32_t        n_sink,
    uint32_t        n_local,
    float           threshold,
    uint64_t        retrieval_head_mask,
    float          *out_batch,
    uint32_t       *out_retrieval_heads_ran,
    uint32_t       *out_local_heads_ran,
    uint32_t       *out_blocks_evaluated) {
    if (!q_batch || !k_min_fp16 || !k_max_fp16 || !block_domain || !block_seq_ver || !block_tier ||
        !k_slab_q8 || !k_scales_q8 || !v_slab_q8 || !v_scales_q8 ||
        !k_slab_q4 || !k_scales_q4 || !v_slab_q4 || !v_scales_q4 ||
        !req_domains || !out_batch ||
        !out_retrieval_heads_ran || !out_local_heads_ran || !out_blocks_evaluated) {
        return 0;
    }
    if (B == 0u || B > KONT_SW_ATTN3_MAX_BATCH) return 0;
    if (!kont_emmu_int8_kv_head_dim_valid(head_dim)) return 0;
    if (n_blocks > KONT_SW_ATTN3_MAX_BLOCKS) return 0;
    if (!kont_emmu_attn3_head_role_plan_ok(n_q_heads, n_kv_heads, pair_lo, pair_hi,
                                           n_blocks, n_sink, n_local, wave_domain)) {
        return 0;
    }
#ifndef MUTANT_SW_SKIP_ATTN3_TENANT
    if (!kont_emmu_wave_tenants_valid(wave_domain, req_domains, B)) return 0;
#endif

    const uint32_t pairs_per_kv = (n_q_heads / n_kv_heads) >> 1u;
    const size_t   q_b_stride   = (size_t)n_q_heads * (size_t)head_dim;
    const float    inv_sqrt_d   = 1.0f / sqrtf((float)head_dim);

    uint32_t ret_heads = 0u;
    uint32_t loc_heads = 0u;
    uint32_t blk_evals = 0u;

    uint32_t kept_buf[KONT_SW_ATTN3_MAX_BLOCKS];
    uint8_t  kept_tier[KONT_SW_ATTN3_MAX_BLOCKS];
    uint8_t  vis0[KONT_SW_ATTN3_MAX_BATCH * KONT_SW_ATTN3_MAX_BLOCKS];
    uint8_t  vis1[KONT_SW_ATTN3_MAX_BATCH * KONT_SW_ATTN3_MAX_BLOCKS];

    for (uint32_t pi = pair_lo; pi < pair_hi; ++pi) {
        const uint32_t qh0 = pi << 1u;
        const uint32_t qh1 = qh0 + 1u;
        const uint32_t kv_head = pi / pairs_per_kv;
        const int is_ret0 = (((retrieval_head_mask >> qh0) & 1ULL) != 0ULL) ? 1 : 0;
        const int is_ret1 = (((retrieval_head_mask >> qh1) & 1ULL) != 0ULL) ? 1 : 0;
        ret_heads += (uint32_t)(is_ret0 + is_ret1);
        loc_heads += (uint32_t)((1 - is_ret0) + (1 - is_ret1));

        if (is_ret0 && is_ret1) {
#ifndef __CPROVER__
            uint32_t n_kept = 0u;
            if (!kont_emmu_mixed_kv_fused_qpair(
                    q_batch, B, n_q_heads, qh0,
                    k_min_fp16, k_max_fp16, block_domain, block_seq_ver, block_tier,
                    k_slab_q8, k_scales_q8, v_slab_q8, v_scales_q8,
                    k_slab_q4, k_scales_q4, v_slab_q4, v_scales_q4,
                    kv_head, n_blocks, blk_tokens, head_dim,
                    wave_domain, n_sink, n_local, threshold, inv_sqrt_d,
                    out_batch, &n_kept)) {
                return 0;
            }
            blk_evals += n_kept;
            continue;
#endif
        }

        const size_t q0_off       = (size_t)qh0 * (size_t)head_dim;
        const size_t q1_off       = (size_t)qh1 * (size_t)head_dim;
        const size_t meta_kv_base = (size_t)kv_head * (size_t)n_blocks;
        uint32_t n_kept = 0u;

        for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
            const int is_pin = (blk < n_sink || blk + n_local >= n_blocks) ? 1 : 0;
            /* Pure local-induction pair: SKIP interior blocks completely (0 Plane-A & 0 Plane-B)! */
#ifndef MUTANT_SW_LOCAL_HEAD_LEAKS_INTERIOR
            if (!is_ret0 && !is_ret1 && !is_pin) {
                continue;
            }
#endif
            const size_t mb = meta_kv_base + (size_t)blk;
            const uint32_t tier = (uint32_t)block_tier[mb];
            if (!kont_emmu_mixed_kv_tier_valid(tier, blk, n_blocks, n_sink, n_local)) {
                return 0;
            }
#ifndef MUTANT_SW_SKIP_ANCHOR_SEQLOCK
            if (!kont_emmu_super32_block_eligible(block_domain[mb], wave_domain, block_seq_ver[mb])) {
                continue;
            }
#endif
            uint8_t r0[KONT_SW_ATTN3_MAX_BATCH], r1[KONT_SW_ATTN3_MAX_BATCH];
            int any = 0;

            if (is_pin) {
                for (uint32_t b = 0u; b < B; ++b) { r0[b] = 1u; r1[b] = 1u; }
                any = 1;
            } else {
                const uint16_t *bmin = k_min_fp16 + mb * (size_t)head_dim;
                const uint16_t *bmax = k_max_fp16 + mb * (size_t)head_dim;
                for (uint32_t b = 0u; b < B; ++b) {
                    if (is_ret0) {
                        const float *qa = q_batch + (size_t)b * q_b_stride + q0_off;
                        float u0 = kont_emmu_pipe_upper_bound_f32(qa, bmin, bmax, head_dim) * inv_sqrt_d;
                        r0[b] = (u0 >= threshold) ? 1u : 0u;
                    } else {
                        r0[b] = 0u;
                    }
                    if (is_ret1) {
                        const float *qb = q_batch + (size_t)b * q_b_stride + q1_off;
                        float u1 = kont_emmu_pipe_upper_bound_f32(qb, bmin, bmax, head_dim) * inv_sqrt_d;
                        r1[b] = (u1 >= threshold) ? 1u : 0u;
                    } else {
                        r1[b] = 0u;
                    }
                    any |= (int)(r0[b] | r1[b]);
                }
            }

            if (any) {
                const uint32_t m = n_kept++;
                kept_buf[m]  = blk;
                kept_tier[m] = (uint8_t)tier;
                for (uint32_t b = 0u; b < B; ++b) {
                    vis0[(size_t)b * (size_t)n_blocks + (size_t)m] = r0[b];
                    vis1[(size_t)b * (size_t)n_blocks + (size_t)m] = r1[b];
                }
            }
        }

        blk_evals += n_kept;
        if (n_kept == 0u) {
            for (uint32_t b = 0u; b < B; ++b) {
                memset(out_batch + (size_t)b * q_b_stride + q0_off, 0, (size_t)head_dim * sizeof(float));
                memset(out_batch + (size_t)b * q_b_stride + q1_off, 0, (size_t)head_dim * sizeof(float));
            }
            continue;
        }

        if (n_kept < n_blocks) {
            for (uint32_t b = 1u; b < B; ++b) {
                memmove(vis0 + (size_t)b * (size_t)n_kept, vis0 + (size_t)b * (size_t)n_blocks, (size_t)n_kept);
                memmove(vis1 + (size_t)b * (size_t)n_kept, vis1 + (size_t)b * (size_t)n_blocks, (size_t)n_kept);
            }
        }

#ifdef __CPROVER__
        for (uint32_t b = 0u; b < B; ++b) {
            out_batch[(size_t)b * q_b_stride + q0_off] = (float)n_kept;
            out_batch[(size_t)b * q_b_stride + q1_off] = (float)n_kept;
        }
#else
        kont_emmu_mixed_kv_batched_qpair(
            q_batch, B, n_q_heads, qh0,
            k_slab_q8, k_scales_q8, v_slab_q8, v_scales_q8,
            k_slab_q4, k_scales_q4, v_slab_q4, v_scales_q4,
            kv_head, n_blocks, blk_tokens, head_dim,
            kept_buf, kept_tier, n_kept, vis0, vis1,
            inv_sqrt_d, out_batch);
#endif
    }

    *out_retrieval_heads_ran = ret_heads;
    *out_local_heads_ran     = loc_heads;
    *out_blocks_evaluated    = blk_evals;
    return 1;
}

/* -------------------------------------------------------------------------
 * 3. Exposed C11 ABI Entry Points (`csrc/core/substrate_superwave_ops.c`)
 * ------------------------------------------------------------------------- */
uint32_t kont_substrate_emmu_superwave_unify_caps(void);
uint64_t kont_substrate_live_avail_ram_bytes(void);
uint32_t kont_substrate_live_os_pressure_level(uint32_t *out_avail_pct);
int32_t  kont_substrate_tdp_live_ram_admit(uint64_t model_bytes, uint64_t min_headroom_bytes);
uint32_t kont_substrate_tdp_select_qos_tier(uint64_t cpu_e_core_us, uint64_t gpu_ffn_us,
                                            uint32_t reserve_p_cores_for_os);
int32_t  kont_substrate_apply_tdp_qos_self(uint32_t tdp_qos_tier);
int32_t  kont_substrate_superwave_plan_valid(uint32_t batch_tokens, uint32_t n_experts,
                                             uint32_t top_k, uint32_t hidden_dim,
                                             uint32_t ffn_dim, uint32_t group_cap);
int32_t  kont_substrate_async_cb_overlap_valid(uint64_t submit_epoch, uint64_t await_epoch,
                                               uint32_t n_slots);
int32_t  kont_substrate_emmu_merkle_compact_sw(
    const uint32_t *tok_ids, const uint32_t *req_domains, const uint64_t *policy_hashes64,
    uint32_t n_reqs, uint32_t seq_len,
    uint32_t *out_gather_idx, uint32_t *out_scatter_map, uint64_t *out_unique_hashes,
    uint32_t *out_unique_count, uint32_t *out_saved_tokens);
int32_t  kont_substrate_emmu_sw_gather_f32(
    const float *x_logical, const uint32_t *gather_idx,
    uint32_t b_logical, uint32_t b_unique, uint32_t hidden_dim, float *x_unique);
int32_t  kont_substrate_emmu_sw_scatter_f32(
    const float *y_unique, const uint32_t *scatter_map,
    uint32_t b_logical, uint32_t b_unique, uint32_t hidden_dim, float *y_logical);
int32_t  kont_substrate_emmu_attn3_head_role_qpair_range(
    const float *q_batch, const uint16_t *k_min_fp16, const uint16_t *k_max_fp16,
    const uint32_t *block_domain, const uint32_t *block_seq_ver, const uint8_t *block_tier,
    const int8_t *k_slab_q8, const float *k_scales_q8, const int8_t *v_slab_q8, const float *v_scales_q8,
    const uint8_t *k_slab_q4, const float *k_scales_q4, const uint8_t *v_slab_q4, const float *v_scales_q4,
    const uint32_t *req_domains,
    uint32_t B, uint32_t n_q_heads, uint32_t n_kv_heads, uint32_t pair_lo, uint32_t pair_hi,
    uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim,
    uint32_t wave_domain, uint32_t n_sink, uint32_t n_local,
    float threshold, uint64_t retrieval_head_mask,
    float *out_batch, uint32_t *out_retrieval_heads_ran,
    uint32_t *out_local_heads_ran, uint32_t *out_blocks_evaluated);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_EMMU_SUPERWAVE_UNIFY_H */
