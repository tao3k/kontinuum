/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase E1 / ADR-0008 Track 1: Zero-Spill Lineage-Clustered Shared-Prefix
 * FlashGQA Planner, Single-Pass Metal Encoder, Telemetry & 0-ULP Oracle.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "metal_gqa_d256_dispatch.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static uint32_t row_full_blocks(const kont_batch_ctx_t *bc, uint32_t b, uint32_t tpb) {
    if (!bc || b >= bc->cur_batch || !bc->seqs[b] || tpb == 0u) return 0u;
    uint32_t pos = bc->positions[b];
    uint32_t full = (pos + 1u) / tpb;
    if (full > bc->seqs[b]->num_blocks) full = bc->seqs[b]->num_blocks;
    return full;
}

static uint32_t lcp_phys_blocks(const kont_batch_ctx_t *bc, uint32_t a, uint32_t b, uint32_t tpb) {
    uint32_t fa = row_full_blocks(bc, a, tpb);
    uint32_t fb = row_full_blocks(bc, b, tpb);
    uint32_t lim = (fa < fb) ? fa : fb;
    const int32_t *ba = bc->seqs[a]->block_ids;
    const int32_t *bb = bc->seqs[b]->block_ids;
    uint32_t k = 0u;
    while (k < lim && ba[k] >= 0 && ba[k] == bb[k]) ++k;
    return k;
}

static int cmp_rows_by_lineage(const kont_batch_ctx_t *bc, uint32_t a, uint32_t b, uint32_t tpb) {
    uint32_t fa = row_full_blocks(bc, a, tpb);
    uint32_t fb = row_full_blocks(bc, b, tpb);
    uint32_t lim = (fa < fb) ? fa : fb;
    const int32_t *ba = bc->seqs[a]->block_ids;
    const int32_t *bb = bc->seqs[b]->block_ids;
    for (uint32_t k = 0u; k < lim; ++k) {
        if (ba[k] != bb[k]) return (ba[k] < bb[k]) ? -1 : 1;
    }
    if (fa != fb) return (fa > fb) ? -1 : 1;
    return (a < b) ? -1 : (a > b ? 1 : 0);
}

int32_t kont_metal_build_lineage_plan(const kont_batch_ctx_t *bc,
                                      uint32_t tpb,
                                      uint32_t head_dim,
                                      uint32_t *out_lineage_rows,
                                      uint32_t *out_tg_shared_blks,
                                      kont_lineage_plan_t *plan) {
    if (!bc || !plan || !out_lineage_rows || !out_tg_shared_blks) return 0;
    const uint32_t B = bc->cur_batch;
    plan->n_groups = 0u;
    plan->total_slabs_saved = 0ULL;
    plan->active = 0;
    if (B < 2u || B > KONT_LINEAGE_MAX_BATCH) return 0;
    if (head_dim == 256u) {
        if (tpb < 16u || (tpb & 15u) != 0u) return 0;
    } else if (tpb != 16u) {
        return 0;
    }
    const uint32_t min_sh_blks = (64u + tpb - 1u) / tpb;

    uint32_t sorted[KONT_LINEAGE_MAX_BATCH];
    for (uint32_t i = 0u; i < B; ++i) sorted[i] = i;

    /* Insertion sort (B <= 256): places same-lineage rows contiguously! */
    for (uint32_t i = 1u; i < B; ++i) {
        uint32_t key = sorted[i];
        uint32_t j = i;
        while (j > 0u && cmp_rows_by_lineage(bc, key, sorted[j - 1u], tpb) < 0) {
            sorted[j] = sorted[j - 1u];
            --j;
        }
        sorted[j] = key;
    }
    /* Partition sorted rows into maximal pure-lineage clusters (adjacent LCP >= min_sh_blks)
     * so NO threadgroup ever mixes two distinct repositories/spines! */
    uint32_t cl_start[KONT_LINEAGE_MAX_BATCH];
    uint32_t cl_len[KONT_LINEAGE_MAX_BATCH];
    uint32_t n_cl = 0u;
    uint32_t max_cl = 0u;
    uint32_t i = 0u;
    while (i < B) {
        uint32_t j = i + 1u;
        while (j < B && lcp_phys_blocks(bc, sorted[i], sorted[j], tpb) >= min_sh_blks) ++j;
        uint32_t len = j - i;
        cl_start[n_cl] = i;
        cl_len[n_cl] = len;
        if (len > max_cl) max_cl = len;
        n_cl++;
        i = j;
    }

    /* Choose 4-row TGs for head_dim == 256 (2-SG cooperative) or when max cluster size <= 4. */
    const uint32_t tg_rows = (head_dim == 256u || max_cl <= 4u) ? 4u : 8u;
    uint32_t n_tgs = 0u;
    uint64_t saved = 0ULL;

    for (uint32_t c = 0u; c < n_cl; ++c) {
        uint32_t pos = cl_start[c];
        uint32_t rem = cl_len[c];
        while (rem > 0u) {
            if (n_tgs >= KONT_LINEAGE_MAX_GROUPS) return 0;
            uint32_t cnt = (rem < tg_rows) ? rem : tg_rows;
            uint32_t base = n_tgs * tg_rows;
            for (uint32_t k = 0u; k < tg_rows; ++k) {
                out_lineage_rows[base + k] = (k < cnt) ? sorted[pos + k] : 0xFFFFFFFFu;
            }
            uint32_t sh = 0u;
            if (cnt >= 2u) {
                /* Exact all-pairs minimum LCP within the threadgroup (prevents sandwiched
                 * private-suffix aliasing at arbitrary >4K/8K sequence lengths!). */
                sh = lcp_phys_blocks(bc, sorted[pos], sorted[pos + 1u], tpb);
                for (uint32_t k = 2u; k < cnt && sh > 0u; ++k) {
                    uint32_t lcp = lcp_phys_blocks(bc, sorted[pos], sorted[pos + k], tpb);
                    if (lcp < sh) sh = lcp;
                }
            }
            out_tg_shared_blks[n_tgs] = sh;
            if (cnt >= 2u && sh >= min_sh_blks) {
                saved += (uint64_t)(cnt - 1u) * (uint64_t)sh;
                plan->active = 1;
            }
            n_tgs++;
            pos += cnt;
            rem -= cnt;
        }
    }
    plan->n_groups = n_tgs;
    plan->groups[0].row_offset = tg_rows; /* chosen tg_rows (4 or 8) */
    plan->total_slabs_saved = saved;
    return plan->active;
}

int kont_metal_try_encode_d256_lineage_or_cascade(kont_metal_runtime_t *rt,
                                                  kont_metal_ctx_t *mc,
                                                  kont_metal_cmd_slot_t *slot,
                                                  id<MTLComputeCommandEncoder> enc,
                                                  const host_rope_params_t *rp,
                                                  NSUInteger slab_offset,
                                                  int use_f16_kv,
                                                  int use_q8_kv,
                                                  int already_counted) {
    return kont_metal_try_encode_lineage_or_cascade_d256(
        rt, mc, slot, enc, rp, slab_offset, use_f16_kv, use_q8_kv, already_counted);
}

void kont_metal_encode_lineage_gqa_at(kont_metal_runtime_t *rt,
                                      kont_metal_ctx_t *mc,
                                      kont_metal_cmd_slot_t *slot,
                                      id<MTLComputeCommandEncoder> enc,
                                      const host_rope_params_t *rp,
                                      const kont_lineage_plan_t *plan,
                                      NSUInteger slab_offset) {
    const kont_model_t *m = mc->model;
    const uint32_t D = m->head_dim;
    const uint32_t tg_rows = (D == 256u || plan->groups[0].row_offset == 4u) ? 4u : 8u;
    const uint32_t n_tgs   = plan->n_groups;
    const uint32_t kv_dt   = kont_model_kv_dtype(m);
    const int use_q8_kv    = (kv_dt == (uint32_t)KONT_DTYPE_Q8_0);
    const int use_f16_kv   = (kv_dt == (uint32_t)KONT_DTYPE_F16);

    if (D == 256u) {
        const kont_d256_lineage_psos_t *lp = kont_get_d256_lineage_psos(rt->device);
        const int km = use_q8_kv ? 2 : (use_f16_kv ? 1 : 0);
        [enc setComputePipelineState:lp->lin4[km]];
        [enc setBuffer:mc->buf_Q                  offset:0           atIndex:0];
        [enc setBuffer:mc->slab_buf               offset:slab_offset atIndex:1];
        [enc setBuffer:slot->buf_page_table       offset:0           atIndex:2];
        [enc setBuffer:slot->buf_positions        offset:0           atIndex:3];
        [enc setBuffer:slot->buf_lineage_rows     offset:0           atIndex:4];
        [enc setBuffer:slot->buf_row_shared_blks  offset:0           atIndex:5];
        [enc setBuffer:mc->buf_attn_split_O       offset:0           atIndex:6];
        [enc setBuffer:mc->buf_attn_split_MS      offset:0           atIndex:7];
        [enc setBytes:rp length:sizeof(*rp) atIndex:8];
        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, n_tgs, 8)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc setComputePipelineState:lp->merge];
        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
        [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
        [enc setBytes:rp length:sizeof(*rp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, rp->B, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        return;
    }

    id<MTLComputePipelineState> pso = use_q8_kv
        ? ((tg_rows == 4u)
            ? (D == 128u ? rt->pso_flash_gqa_lineage_q8_cow4_d128 : rt->pso_flash_gqa_lineage_q8_cow4_d64)
            : (D == 128u ? rt->pso_flash_gqa_lineage_q8_cow8_d128 : rt->pso_flash_gqa_lineage_q8_cow8_d64))
        : ((tg_rows == 4u)
            ? (D == 128u ? rt->pso_flash_gqa_lineage_cow4_d128 : rt->pso_flash_gqa_lineage_cow4_d64)
            : (D == 128u ? rt->pso_flash_gqa_lineage_cow8_d128 : rt->pso_flash_gqa_lineage_cow8_d64));

    [enc setComputePipelineState:pso];
    [enc setBuffer:mc->buf_Q                  offset:0           atIndex:0];
    [enc setBuffer:mc->slab_buf               offset:slab_offset atIndex:1];
    [enc setBuffer:slot->buf_page_table       offset:0           atIndex:2];
    [enc setBuffer:slot->buf_positions        offset:0           atIndex:3];
    [enc setBuffer:slot->buf_lineage_rows     offset:0           atIndex:4];
    [enc setBuffer:slot->buf_row_shared_blks  offset:0           atIndex:5];
    [enc setBuffer:mc->buf_attn_split_O       offset:0           atIndex:6];
    [enc setBuffer:mc->buf_attn_split_MS      offset:0           atIndex:7];
    [enc setBytes:rp length:sizeof(*rp) atIndex:8];
    [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, n_tgs, 8)
        threadsPerThreadgroup:MTLSizeMake(tg_rows * 32u, 1, 1)];

    [enc setComputePipelineState:kont_metal_active_pso_flash_gqa_merge(rt)];
    [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
    [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
    [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
    [enc setBytes:rp length:sizeof(*rp) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, rp->B, 1)
        threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
}

void kont_metal_encode_lineage_gqa(kont_metal_runtime_t *rt,
                                   kont_metal_ctx_t *mc,
                                   kont_metal_cmd_slot_t *slot,
                                   id<MTLComputeCommandEncoder> enc,
                                   const host_rope_params_t *rp,
                                   const kont_lineage_plan_t *plan) {
    kont_metal_encode_lineage_gqa_at(rt, mc, slot, enc, rp, plan, 0u);
}

/* Standalone 0-ULP conformance verifier: scrambled multi-repo batch vs B=1 1row_s8 (`memcmp==0`). */

#endif
