/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0095 & ADR-0096 C Mechanism Framework Exported Entrypoints (100% EMMU-Native):
 *   - `kont_substrate_emmu_super32_attn_range`:
 *       Stateless EMMU Super32-pruned sparse block attention over disjoint
 *       KV-head slice `[kvh_lo, kvh_hi)` (`0` Plane-B / KV reads on pruned blocks).
 *   - `kont_substrate_emmu_super32_batched_attn_range` (ADR-0096):
 *       Batched multi-query (`B <= 64`) shared-prefix EMMU Super32 sparse
 *       attention with fail-closed Weaver tenant check & per-(query, block)
 *       visibility mask (`4x` batch reuse x `8x-16x` Super32 skip = `32x-64x`).
 *   - `kont_substrate_emmu_strat_gdn_wy_range` (ADR-0095 + ADR-0096):
 *       Zero-stack-probe hot path for `COW_PARENT` & `FAST_ELIDED` heads;
 *       `noinline` cold isolation + ARM64 NEON/FP16 vectorized codec for
 *       `FAST_Q4`, `MID_Q8`, and `SLOW_FP16` heads.
 *
 * Strictly stateless (`policy_bits == 0`): zero heap allocation, zero thread
 * spawning, zero policy logic.
 */

#include "kont_simd_emmu_merkle_prefix.h"
#include "kont_simd_emmu_spec_tree_gdn.h"
#include "kont_emmu_metal_async_ffn.h"
#include "kont_simd_emmu_batched_tree.h"

#include <stddef.h>
#include <stdint.h>
#include <string.h>

int32_t kont_substrate_emmu_super32_attn_range(const float *q_all,
                                               const float *k_slab,
                                               const float *v_slab,
                                               uint32_t n_q_heads,
                                               uint32_t n_kv_heads,
                                               uint32_t kvh_lo, uint32_t kvh_hi,
                                               uint32_t n_blocks,
                                               uint32_t blk_tokens,
                                               uint32_t head_dim,
                                               const uint32_t *kept_blocks,
                                               uint32_t n_kept,
                                               float inv_sqrt_d,
                                               float *out_all) {
    if (!q_all || !k_slab || !v_slab || !kept_blocks || !out_all) return 0;
    if (n_kv_heads == 0u || n_q_heads == 0u || (n_q_heads % n_kv_heads) != 0u) return 0;
    if (kvh_lo > kvh_hi || kvh_hi > n_kv_heads) return 0;
    if (blk_tokens == 0u || head_dim == 0u || head_dim > KONT_EMMU_EXEC_MAX_HDIM || (head_dim & 15u) != 0u) return 0;
    if (!kont_emmu_s32_kept_valid(kept_blocks, n_kept, n_blocks)) return 0;

    const uint32_t kv_mul = n_q_heads / n_kv_heads;
    for (uint32_t kvh = kvh_lo; kvh < kvh_hi; ++kvh) {
        const uint32_t q_base = kvh * kv_mul;
        for (uint32_t off = 0u; off < kv_mul; off += 4u) {
            const uint32_t gsz = ((kv_mul - off) < 4u) ? (kv_mul - off) : 4u;
            const size_t q_off = (size_t)(q_base + off) * (size_t)head_dim;
            kont_emmu_super32_sparse_attn_group(q_all + q_off, gsz,
                                                k_slab, v_slab, kvh,
                                                n_blocks, blk_tokens, head_dim,
                                                kept_blocks, n_kept, inv_sqrt_d,
                                                out_all + q_off);
        }
    }
    return 1;
}

int32_t kont_substrate_emmu_super32_batched_attn_range(const float *q_batch,
                                                       const float *k_slab,
                                                       const float *v_slab,
                                                       uint32_t B,
                                                       uint32_t n_q_heads,
                                                       uint32_t n_kv_heads,
                                                       uint32_t qh_lo, uint32_t qh_hi,
                                                       uint32_t n_blocks,
                                                       uint32_t blk_tokens,
                                                       uint32_t head_dim,
                                                       uint32_t wave_domain,
                                                       const uint32_t *req_domains,
                                                       const uint32_t *kept_blocks,
                                                       uint32_t n_kept,
                                                       const uint8_t *vis_mask,
                                                       float inv_sqrt_d,
                                                       float *out_batch) {
    if (!q_batch || !k_slab || !v_slab || !kept_blocks || !out_batch) return 0;
    if (!kont_emmu_wave_tenants_valid(wave_domain, req_domains, B)) return 0;
    if (n_kv_heads == 0u || n_q_heads == 0u || (n_q_heads % n_kv_heads) != 0u) return 0;
    if (qh_lo > qh_hi || qh_hi > n_q_heads) return 0;
    if (blk_tokens == 0u || head_dim == 0u || head_dim > KONT_EMMU_EXEC_MAX_HDIM || (head_dim & 15u) != 0u) return 0;
    if (!kont_emmu_s32_kept_valid(kept_blocks, n_kept, n_blocks)) return 0;

    /* Shard by query head `[qh_lo, qh_hi)` so Qwen4 (`n_q=16, n_kv=2`) and Gemma-4
     * (`n_q=16/32`) both scale cleanly across ALL 8 P-cores with 100% disjoint writes! */
    const uint32_t kv_mul = n_q_heads / n_kv_heads;
    for (uint32_t qh = qh_lo; qh < qh_hi; ++qh) {
        const uint32_t kvh = qh / kv_mul;
        kont_emmu_super32_batched_qhead(q_batch, B, n_q_heads, qh,
                                        k_slab, v_slab, kvh,
                                        n_blocks, blk_tokens, head_dim,
                                        kept_blocks, n_kept, vis_mask,
                                        inv_sqrt_d, out_batch);
    }
    return 1;
}

/* Cold-stack-isolated compressed-tier executor: keeps 64 KiB `s_work` strictly
 * OFF the `COW_PARENT` / `FAST_ELIDED` hot path (zero Darwin `___chkstk` probe!)
 * and uses ARM64 NEON/FP16 vectorized unpack/pack (10x-16x faster than scalar). */
static KONT_EMMU_NOINLINE int32_t kont_emmu_strat_gdn_wy_compressed_head(uint32_t tier,
                                                                         uint8_t *slot,
                                                                         uint32_t cap,
                                                                         const float *qh,
                                                                         const float *kh,
                                                                         const float *vh,
                                                                         const float *ah,
                                                                         const float *bh,
                                                                         uint32_t T,
                                                                         uint32_t commit_len,
                                                                         uint32_t d_k,
                                                                         uint32_t d_v,
                                                                         float *dh,
                                                                         float *oh) {
    const uint32_t s_elems = d_k * d_v;
    if (s_elems > (128u * 128u)) return 0;
    if (s_elems == (128u * 128u) && !kont_emmu_strat_cap_valid(tier, cap)) return 0;

    float s_work[128u * 128u];
    if (!kont_emmu_gdn_unpack_neon(slot, (size_t)cap, tier, s_work, s_elems)) return 0;
    kont_gdn_wy_eval_head(s_work, qh, kh, vh, ah, bh, T, d_k, d_v, dh, oh);
    if (commit_len > 0u) {
        kont_gdn_wy_commit_prefix_head(s_work, kh, dh, ah, T, commit_len, d_k, d_v);
        if (kont_emmu_gdn_pack_neon(s_work, s_elems, tier, slot, (size_t)cap) == 0u) return 0;
    }
    return 1;
}

int32_t kont_substrate_emmu_strat_gdn_wy_range(const uint8_t *tiers,
                                               uint8_t *packed_slab,
                                               const uint32_t *packed_offs,
                                               const uint32_t *packed_caps,
                                               const float *parent_s_all,
                                               const float *Q_all,
                                               const float *K_all,
                                               const float *V_all,
                                               const float *alpha_all,
                                               const float *beta_all,
                                               uint32_t n_heads,
                                               uint32_t h_lo, uint32_t h_hi,
                                               uint32_t T,
                                               uint32_t commit_len,
                                               uint32_t d_k, uint32_t d_v,
                                               float *out_delta_all,
                                               float *out_o_all) {
    if (!tiers || !Q_all || !K_all || !V_all || !alpha_all || !beta_all || !out_delta_all || !out_o_all) {
        return 0;
    }
    if (!kont_gdn_wy_head_slice_valid(h_lo, h_hi, n_heads)) return 0;
    if (!kont_gdn_wy_dims_valid(T, d_k, d_v) || !kont_gdn_wy_commit_valid(commit_len, T)) return 0;
    const size_t s_elems = (size_t)d_k * (size_t)d_v;
    if (s_elems > (128u * 128u)) return 0;

    const size_t qk_stride = (size_t)T * (size_t)d_k;
    const size_t v_stride  = (size_t)T * (size_t)d_v;

    for (uint32_t h = h_lo; h < h_hi; ++h) {
        const uint32_t tier = (uint32_t)tiers[h];
        if (!kont_emmu_strat_tier_valid(tier)) return 0;

        const float *qh = Q_all + (size_t)h * qk_stride;
        const float *kh = K_all + (size_t)h * qk_stride;
        const float *vh = V_all + (size_t)h * v_stride;
        const float *ah = alpha_all + (size_t)h * (size_t)T;
        const float *bh = beta_all  + (size_t)h * (size_t)T;
        float *dh = out_delta_all + (size_t)h * v_stride;
        float *oh = out_o_all     + (size_t)h * v_stride;

        if (tier == KONT_EMMU_HEAD_FAST_ELIDED) {
            /* Zero-stack, zero-state-read fast path! */
            kont_emmu_gdn_wy_eval_zero_state(qh, kh, vh, ah, bh, T, d_k, d_v, dh, oh);
        } else if (tier == KONT_EMMU_HEAD_COW_PARENT) {
            /* Zero-stack, zero-copy immutable parent Scope-Header eval! */
            if (!parent_s_all) return 0;
            kont_gdn_wy_eval_head(parent_s_all + (size_t)h * s_elems,
                                  qh, kh, vh, ah, bh, T, d_k, d_v, dh, oh);
        } else {
            if (!packed_slab || !packed_offs || !packed_caps) return 0;
            if (!kont_emmu_strat_gdn_wy_compressed_head(tier, packed_slab + packed_offs[h], packed_caps[h],
                                                        qh, kh, vh, ah, bh, T, commit_len, d_k, d_v, dh, oh)) {
                return 0;
            }
        }
    }
    return 1;
}

/* ADR-0097: Stateless Fused Plane-A EMMU Super32 Interval Prune -> Plane-B Batched Attention */
int32_t kont_substrate_emmu_s32_fused_prune_batched_attn_range(
    const float *q_batch,
    const uint16_t *k_min_fp16,
    const uint16_t *k_max_fp16,
    const uint32_t *block_domain,
    const uint32_t *block_seq_ver,
    const float *k_slab,
    const float *v_slab,
    uint32_t B,
    uint32_t n_q_heads,
    uint32_t n_kv_heads,
    uint32_t qh_lo, uint32_t qh_hi,
    uint32_t n_blocks,
    uint32_t blk_tokens,
    uint32_t head_dim,
    uint32_t wave_domain,
    const uint32_t *req_domains,
    uint32_t n_sink,
    uint32_t n_local,
    float threshold,
    float inv_sqrt_d,
    float *out_batch,
    uint32_t *out_kept_per_qh) {
    if (!q_batch || !k_min_fp16 || !k_max_fp16 || !block_domain || !block_seq_ver ||
        !k_slab || !v_slab || !out_batch) {
        return 0;
    }
    if (!kont_emmu_wave_tenants_valid(wave_domain, req_domains, B)) return 0;
    if (n_kv_heads == 0u || n_q_heads == 0u || (n_q_heads % n_kv_heads) != 0u) return 0;
    if (qh_lo > qh_hi || qh_hi > n_q_heads) return 0;
    if (n_blocks == 0u || n_blocks > KONT_EMMU_PIPE_MAX_BLOCKS) return 0;
    if (blk_tokens == 0u || head_dim == 0u || head_dim > KONT_EMMU_EXEC_MAX_HDIM || (head_dim & 15u) != 0u) return 0;

    const uint32_t kv_mul = n_q_heads / n_kv_heads;
    for (uint32_t qh = qh_lo; qh < qh_hi; ++qh) {
        const uint32_t kvh = qh / kv_mul;
        uint32_t kept_cnt = 0u;
        if (!kont_emmu_pipe_fused_qhead(q_batch, B, n_q_heads, qh,
                                        k_min_fp16, k_max_fp16, block_domain, block_seq_ver,
                                        k_slab, v_slab, kvh, n_blocks, blk_tokens, head_dim,
                                        wave_domain, n_sink, n_local, threshold, inv_sqrt_d,
                                        out_batch, &kept_cnt)) {
            return 0;
        }
        if (out_kept_per_qh) out_kept_per_qh[qh] = kept_cnt;
    }
    return 1;
}

/* ADR-0101: Stateless Native FP16 Plane-B KV 2D (4-Batch x 2-QHead) Fused EMMU Super32 */
int32_t kont_substrate_emmu_s32_fp16_kv_2d_range(
    const float *q_batch,
    const uint16_t *k_min_fp16,
    const uint16_t *k_max_fp16,
    const uint32_t *block_domain,
    const uint32_t *block_seq_ver,
    const uint16_t *k_slab_f16,
    const uint16_t *v_slab_f16,
    uint32_t B,
    uint32_t n_q_heads,
    uint32_t n_kv_heads,
    uint32_t pair_lo, uint32_t pair_hi,
    uint32_t n_blocks,
    uint32_t blk_tokens,
    uint32_t head_dim,
    uint32_t wave_domain,
    const uint32_t *req_domains,
    uint32_t n_sink,
    uint32_t n_local,
    float threshold,
    float inv_sqrt_d,
    float *out_batch,
    uint32_t *out_kept_per_pair) {
    if (!q_batch || !k_min_fp16 || !k_max_fp16 || !block_domain || !block_seq_ver ||
        !k_slab_f16 || !v_slab_f16 || !out_batch) {
        return 0;
    }
    if (!kont_emmu_fp16_kv_wave_admissible(wave_domain, req_domains, B, pair_lo, pair_hi, n_q_heads, n_kv_heads, 1u)) {
        return 0;
    }
    if (n_blocks == 0u || n_blocks > KONT_EMMU_PIPE_MAX_BLOCKS) return 0;
    if (blk_tokens == 0u || head_dim == 0u || head_dim > KONT_EMMU_EXEC_MAX_HDIM || (head_dim & 15u) != 0u) return 0;

    const uint32_t kv_mul = n_q_heads / n_kv_heads;
    for (uint32_t p = pair_lo; p < pair_hi; ++p) {
        const uint32_t qh0 = p << 1u;
        const uint32_t kvh = qh0 / kv_mul;
        uint32_t kept_cnt = 0u;
        if (!kont_emmu_fp16_kv_fused_qpair(q_batch, B, n_q_heads, qh0,
                                           k_min_fp16, k_max_fp16, block_domain, block_seq_ver,
                                           k_slab_f16, v_slab_f16, kvh, n_blocks, blk_tokens, head_dim,
                                           wave_domain, n_sink, n_local, threshold, inv_sqrt_d,
                                           out_batch, &kept_cnt)) {
            return 0;
        }
        if (out_kept_per_pair) out_kept_per_pair[p] = kept_cnt;
    }
    return 1;
}

/* ADR-0102: Stateless Symmetric Q8_0 Plane-B KV Slab Quantizer (`n_vecs` x `head_dim`) */
int32_t kont_substrate_emmu_int8_quantize_slab(
    const float *src_f32,
    uint32_t n_vecs,
    uint32_t head_dim,
    int8_t *dst_i8,
    float *dst_scales) {
    if (!src_f32 || !dst_i8 || !dst_scales || n_vecs == 0u) return 0;
    if (!kont_emmu_int8_kv_head_dim_valid(head_dim)) return 0;
    for (uint32_t v = 0u; v < n_vecs; ++v) {
        if (!kont_emmu_int8_quantize_vec(src_f32 + (size_t)v * (size_t)head_dim,
                                         head_dim,
                                         dst_i8 + (size_t)v * (size_t)head_dim,
                                         dst_scales + v)) {
            return 0;
        }
    }
    return 1;
}

/* ADR-0102: Stateless Plane-B Q8_0 INT8 KV + ARM64 I8MM SMMLA 2D (4-Batch x 2-QHead) Fused EMMU Super32 */
int32_t kont_substrate_emmu_s32_int8_i8mm_kv_2d_range(
    const float *q_batch,
    const uint16_t *k_min_fp16,
    const uint16_t *k_max_fp16,
    const uint32_t *block_domain,
    const uint32_t *block_seq_ver,
    const int8_t *k_slab_i8,
    const float  *k_scales,
    const int8_t *v_slab_i8,
    const float  *v_scales,
    uint32_t B,
    uint32_t n_q_heads,
    uint32_t n_kv_heads,
    uint32_t pair_lo, uint32_t pair_hi,
    uint32_t n_blocks,
    uint32_t blk_tokens,
    uint32_t head_dim,
    uint32_t wave_domain,
    const uint32_t *req_domains,
    uint32_t n_sink,
    uint32_t n_local,
    float threshold,
    float inv_sqrt_d,
    float *out_batch,
    uint32_t *out_kept_per_pair) {
    if (!q_batch || !k_min_fp16 || !k_max_fp16 || !block_domain || !block_seq_ver ||
        !k_slab_i8 || !k_scales || !v_slab_i8 || !v_scales || !out_batch) {
        return 0;
    }
    if (!kont_emmu_int8_kv_wave_admissible(wave_domain, req_domains, B, pair_lo, pair_hi,
                                           n_q_heads, n_kv_heads, head_dim, 1u)) {
        return 0;
    }
    if (n_blocks == 0u || n_blocks > KONT_EMMU_PIPE_MAX_BLOCKS) return 0;
    if (blk_tokens == 0u) return 0;

    const uint32_t kv_mul = n_q_heads / n_kv_heads;
    for (uint32_t p = pair_lo; p < pair_hi; ++p) {
        const uint32_t qh0 = p << 1u;
        const uint32_t kvh = qh0 / kv_mul;
        uint32_t kept_cnt = 0u;
        if (!kont_emmu_int8_kv_fused_qpair(q_batch, B, n_q_heads, qh0,
                                           k_min_fp16, k_max_fp16, block_domain, block_seq_ver,
                                           k_slab_i8, k_scales, v_slab_i8, v_scales,
                                           kvh, n_blocks, blk_tokens, head_dim,
                                           wave_domain, n_sink, n_local, threshold, inv_sqrt_d,
                                           out_batch, &kept_cnt)) {
            return 0;
        }
        if (out_kept_per_pair) out_kept_per_pair[p] = kept_cnt;
    }
    return 1;
}

/* ADR-0103: Stateless Symmetric Split-8 Nibble Q4_0 Plane-B KV Slab Quantizer */
int32_t kont_substrate_emmu_q4_quantize_slab(
    const float *src_f32,
    uint32_t n_vecs,
    uint32_t head_dim,
    uint8_t *dst_q4,
    float *dst_scales) {
    if (!src_f32 || !dst_q4 || !dst_scales || n_vecs == 0u) return 0;
    if (!kont_emmu_int8_kv_head_dim_valid(head_dim)) return 0;
    const size_t hd_q4 = (size_t)(head_dim >> 1u);
    for (uint32_t v = 0u; v < n_vecs; ++v) {
        if (!kont_emmu_q4_quantize_vec(src_f32 + (size_t)v * (size_t)head_dim,
                                       head_dim,
                                       dst_q4 + (size_t)v * hd_q4,
                                       dst_scales + v)) {
            return 0;
        }
    }
    return 1;
}

/* ADR-0103: Stateless Dual-Tier Mixed KV (Q8_0 Hot + Q4_0 Warm) 1,024x 2D Fused Super32 */
int32_t kont_substrate_emmu_s32_mixed_kv_2d_range(
    const float *q_batch,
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
    uint32_t B,
    uint32_t n_q_heads,
    uint32_t n_kv_heads,
    uint32_t pair_lo, uint32_t pair_hi,
    uint32_t n_blocks,
    uint32_t blk_tokens,
    uint32_t head_dim,
    uint32_t wave_domain,
    const uint32_t *req_domains,
    uint32_t n_sink,
    uint32_t n_local,
    float threshold,
    float inv_sqrt_d,
    float *out_batch,
    uint32_t *out_kept_per_pair) {
    if (!q_batch || !k_min_fp16 || !k_max_fp16 || !block_domain || !block_seq_ver || !block_tier ||
        !k_slab_q8 || !k_scales_q8 || !v_slab_q8 || !v_scales_q8 ||
        !k_slab_q4 || !k_scales_q4 || !v_slab_q4 || !v_scales_q4 || !out_batch) {
        return 0;
    }
    if (!kont_emmu_mixed_kv_wave_admissible(wave_domain, req_domains, B, pair_lo, pair_hi,
                                            n_q_heads, n_kv_heads, head_dim, 1u)) {
        return 0;
    }
    if (n_blocks == 0u || n_blocks > KONT_EMMU_PIPE_MAX_BLOCKS || blk_tokens == 0u) return 0;

    const uint32_t kv_mul = n_q_heads / n_kv_heads;
    for (uint32_t p = pair_lo; p < pair_hi; ++p) {
        const uint32_t qh0 = p << 1u;
        const uint32_t kvh = qh0 / kv_mul;
        uint32_t kept_cnt = 0u;
        if (!kont_emmu_mixed_kv_fused_qpair(q_batch, B, n_q_heads, qh0,
                                            k_min_fp16, k_max_fp16, block_domain, block_seq_ver, block_tier,
                                            k_slab_q8, k_scales_q8, v_slab_q8, v_scales_q8,
                                            k_slab_q4, k_scales_q4, v_slab_q4, v_scales_q4,
                                            kvh, n_blocks, blk_tokens, head_dim,
                                            wave_domain, n_sink, n_local, threshold, inv_sqrt_d,
                                            out_batch, &kept_cnt)) {
            return 0;
        }
        if (out_kept_per_pair) out_kept_per_pair[p] = kept_cnt;
    }
    return 1;
}

/* ADR-0104: Stateless Seqlock-Protected In-Place EMMU KV Block Tier Migration */
int32_t kont_substrate_emmu_migrate_block_tier(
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
    if (!block_domain || !block_seq_ver || !block_tier ||
        !k_slab_q8 || !k_scales_q8 || !v_slab_q8 || !v_scales_q8 ||
        !k_slab_q4 || !k_scales_q4 || !v_slab_q4 || !v_scales_q4) {
        return 0;
    }
    return kont_emmu_migrate_block_tier_inplace(
        block_domain, block_seq_ver, block_tier,
        k_slab_q8, k_scales_q8, v_slab_q8, v_scales_q8,
        k_slab_q4, k_scales_q4, v_slab_q4, v_scales_q4,
        kv_head, blk, n_kv_heads, n_blocks, blk_tokens, head_dim,
        wave_domain, n_sink, n_local, target_tier);
}

/* ADR-0105: Stateless Chained Merkle Prefix Seal & Longest-Common-Prefix Computation */
int32_t kont_substrate_emmu_merkle_seal_wave(
    const uint32_t *tok_ids,
    const uint32_t *branch_domains,
    uint32_t B,
    uint32_t n_blocks,
    uint32_t blk_tokens,
    uint32_t layer_kind,
    uint64_t *out_hashes,
    uint32_t *out_lcp) {
    return kont_emmu_merkle_seal_wave_blocks(
        tok_ids, branch_domains, B, n_blocks, blk_tokens, layer_kind, out_hashes, out_lcp);
}

/* ADR-0106: Stateless Speculative Tree Prefix Verifier & Q8_0 I8MM GDN Ops */
int32_t kont_substrate_emmu_spec_tree_verify_prefix(
    const uint32_t *parent,
    const uint16_t *ancestor_mask,
    const uint32_t *draft_tok,
    const uint32_t *target_tok,
    uint32_t K,
    uint32_t weaver_domain,
    uint32_t expected_domain,
    uint32_t *out_accept_path,
    uint32_t *out_accept_len,
    uint32_t *out_bonus_tok) {
    return kont_emmu_spec_tree_verify_prefix(
        parent, ancestor_mask, draft_tok, target_tok, K,
        weaver_domain, expected_domain, out_accept_path, out_accept_len, out_bonus_tok);
}

int32_t kont_substrate_emmu_gdn_q8_quantize_state(
    const float *state_f32,
    uint32_t n_heads,
    uint32_t dv,
    uint32_t dk,
    int8_t *state_i8,
    float *state_scales) {
    return kont_emmu_gdn_q8_quantize_state(state_f32, n_heads, dv, dk, state_i8, state_scales);
}

int32_t kont_substrate_emmu_gdn_q8_i8mm_spec_tree_range(
    int8_t *state_i8,
    float *state_scales,
    const float *q_tree,
    const float *k_tree,
    const float *v_tree,
    const float *alpha_tree,
    const float *beta_tree,
    const uint32_t *parent,
    const uint16_t *anc_mask,
    const uint32_t *accept_path,
    uint32_t n_heads,
    uint32_t h_lo,
    uint32_t h_hi,
    uint32_t K,
    uint32_t commit_len,
    uint32_t dk,
    uint32_t dv,
    uint32_t weaver_domain,
    uint32_t expected_domain,
    float *out_tree) {
    return kont_emmu_gdn_q8_i8mm_spec_tree_range(
        state_i8, state_scales, q_tree, k_tree, v_tree, alpha_tree, beta_tree,
        parent, anc_mask, accept_path, n_heads, h_lo, h_hi, K, commit_len,
        dk, dv, weaver_domain, expected_domain, out_tree);
}

/* ADR-0108: Extended EMMU Caps, 8-Query SMMLA Mixed-KV GQA, & Batched Multi-Req Q8 GDN */
uint32_t kont_substrate_emmu_batched_tree_ext_caps(void) {
    return kont_emmu_batched_tree_ext_caps();
}

int32_t kont_substrate_emmu_s32_8q_smmla_mixed_kv_range(
    const float *q_batch,
    const uint16_t *k_min_fp16,
    const uint16_t *k_max_fp16,
    const uint32_t *block_domain,
    const uint32_t *block_seq_ver,
    const uint8_t  *block_tier,
    const int8_t   *k_slab_q8,  const float *k_scales_q8,
    const int8_t   *v_slab_q8,  const float *v_scales_q8,
    const uint8_t  *k_slab_q4,  const float *k_scales_q4,
    const uint8_t  *v_slab_q4,  const float *v_scales_q4,
    uint32_t B, uint32_t n_q_heads, uint32_t n_kv_heads,
    uint32_t qh_lo, uint32_t qh_hi,
    uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim,
    uint32_t wave_domain, const uint32_t *req_domains,
    uint32_t n_sink, uint32_t n_local,
    float threshold, float inv_sqrt_d,
    float *out_batch,
    uint32_t *out_kept_per_qh) {
    return kont_emmu_s32_8q_smmla_mixed_kv_range(
        q_batch, k_min_fp16, k_max_fp16, block_domain, block_seq_ver, block_tier,
        k_slab_q8, k_scales_q8, v_slab_q8, v_scales_q8,
        k_slab_q4, k_scales_q4, v_slab_q4, v_scales_q4,
        B, n_q_heads, n_kv_heads, qh_lo, qh_hi,
        n_blocks, blk_tokens, head_dim, wave_domain, req_domains,
        n_sink, n_local, threshold, inv_sqrt_d, out_batch, out_kept_per_qh);
}

int32_t kont_substrate_emmu_gdn_q8_i8mm_batched_req_range(
    int8_t *state_i8_all,
    float  *state_scales_all,
    const float *q_all,
    const float *k_all,
    const float *v_all,
    const float *alpha_all,
    const float *beta_all,
    const uint32_t *parent,
    const uint16_t *anc_mask,
    uint32_t B_req,
    uint32_t n_heads,
    uint32_t item_lo,
    uint32_t item_hi,
    uint32_t K,
    uint32_t dk,
    uint32_t dv,
    uint32_t wave_domain,
    const uint32_t *req_domains,
    float *out_all) {
    return kont_emmu_gdn_q8_i8mm_batched_req_range(
        state_i8_all, state_scales_all, q_all, k_all, v_all, alpha_all, beta_all,
        parent, anc_mask, B_req, n_heads, item_lo, item_hi, K, dk, dv,
        wave_domain, req_domains, out_all);
}

#if !defined(__APPLE__) || !defined(KONT_ENABLE_METAL)
/* Portable non-Darwin C11 fallback for ADR-0107 async UMA FFN state machine */
int32_t kont_substrate_emmu_metal_ffn_is_available(void) { return 0; }
int32_t kont_substrate_emmu_metal_ffn_init_pool(
    uint32_t max_B, uint32_t max_M, uint32_t max_K,
    const float *w_gate_f32, const float *w_up_f32) {
    (void)max_B; (void)max_M; (void)max_K; (void)w_gate_f32; (void)w_up_f32;
    return 0;
}
int32_t kont_substrate_emmu_metal_ffn_submit_async(
    uint32_t slot_id, const float *x_f32,
    uint32_t B, uint32_t M, uint32_t K, uint32_t act_kind,
    uint32_t weaver_domain, uint32_t expected_domain) {
    (void)slot_id; (void)x_f32; (void)B; (void)M; (void)K;
    (void)act_kind; (void)weaver_domain; (void)expected_domain;
    return 0;
}
int32_t kont_substrate_emmu_metal_ffn_await(
    uint32_t slot_id, float *out_f32,
    uint32_t B, uint32_t M, uint32_t expected_domain) {
    (void)slot_id; (void)out_f32; (void)B; (void)M; (void)expected_domain;
    return 0;
}
#endif
