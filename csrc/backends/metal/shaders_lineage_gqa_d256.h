/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage IX / ADR-0060: 27B Multi-Branch Shared-Prefix Leverage (`head_dim == 256`,
 * `tokens_per_block` any multiple of 16, KV in `{F32, F16, Q8_0}`):
 *   1. Zero-Spill 2-SG 0-ULP Single-Pass Lineage-Clustered `cow4_d256`:
 *      Literal `memcmp == 0` against `B=1` `1row_2sg_s8_d256` (Audit0ULP-safe).
 *   2. FastCommodity `SUPER32` Packed-32 `(branch, h_sub)` Shared-Prefix Cascade
 *      (`split 0..6`) + Private-Suffix Tail (`split 7`) -> `s8_merge_d256`:
 *      100% 8/8 AMX row utilization even for `kv_mul=6`, zero extra GPU buffers.
 */

#ifndef KONTINUUM_SHADERS_LINEAGE_GQA_D256_H
#define KONTINUUM_SHADERS_LINEAGE_GQA_D256_H

#import <Foundation/Foundation.h>
#include "shaders_flash_gqa_d256.h"

static NSString *const kKontinuumMslLineageGqaD256Part = @R"(

/* 1. Single-Pass 0-ULP Lineage-Clustered 2-SG cow4 d=256 (memcmp==0 vs B=1 1row_s8). */
template <uint KV_MODE>
inline void kont_d256_lineage_cow4_body(
    device const float* Q, device const uchar* slab_bytes,
    device const int* page_table, device const uint* positions,
    device const uint* lineage_rows, device const uint* tg_shared_blks,
    device float* split_O, device float2* split_MS,
    constant RopeScatterParams& p,
    threadgroup float (&sKV)[16][260],
    threadgroup float (&sSc)[8][128],
    threadgroup int   (&sBids)[4],
    threadgroup uint& sMaxTile,
    uint3 tgid, uint tid, uint sg, uint lane)
{
    uint kvh = tgid.x, g_idx = tgid.y, split = tgid.z;
    if (kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    uint pair_id = sg >> 1u, sg_d = sg & 1u, d_off = sg_d * 128u;
    float score_scale = 1.4426950408889634f / sqrt(256.0f);
    ulong per_slot  = (KV_MODE == 2u) ? ulong(2u * p.KV + 4u * (p.KV >> 5u)) : (2ul * ulong(p.KV));
    ulong per_layer = ulong(p.tokens_per_block) * per_slot;

    uint raw_b = lineage_rows[g_idx * 4u + pair_id];
    bool valid_b = (raw_b < p.B);
    uint b_orig  = valid_b ? raw_b : 0u;
    uint rep_orig = lineage_rows[g_idx * 4u];
    uint tiles_per_blk = p.tokens_per_block >> 4u;
    uint sh_tiles = tg_shared_blks[g_idx] * tiles_per_blk;

    uint pos = valid_b ? positions[b_orig] : 0u;
    uint my_max_tile = valid_b ? (pos >> 4u) : 0u;
    if (sg_d == 0u && lane == 0u) sBids[pair_id] = valid_b ? int(my_max_tile) : -1;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        uint mt = 0u;
        for (uint s = 0u; s < 4u; ++s) if (sBids[s] >= 0 && uint(sBids[s]) > mt) mt = uint(sBids[s]);
        sMaxTile = mt;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint max_tile = sMaxTile;

    if (split > max_tile) {
        if (valid_b && sg_d == 0u && lane < kv_mul)
            split_MS[(ulong(b_orig) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        return;
    }

    uint my_row = ((lane & 16u) >> 2u) | ((lane & 6u) >> 1u);
    uint col0   = ((lane & 8u)  >> 1u) | ((lane & 1u) << 1u);
    float rmax = -FLT_MAX, rsum = 0.0f;

    simdgroup_float8x8 q_reg[16], o_reg[16];
    for (uint di = 0u; di < 16u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint pass = 0u; pass < 2u; ++pass) {
        uint pA = pass * 2u, pB = pass * 2u + 1u;
        if (pair_id == pA || pair_id == pB) {
            uint row_off = (pair_id == pB) ? 8u : 0u;
            uint local_tid = sg_d * 32u + lane;
            for (uint idx = local_tid; idx < 8u * 64u; idx += 64u) {
                uint r = idx >> 6u, c = (idx & 63u) << 2u;
                *(threadgroup float4*)(&sKV[row_off + r][c]) = (valid_b && r < kv_mul)
                    ? *(device const float4*)(Q + ulong(b_orig) * ulong(p.H) + ulong(h0 + r) * 256ul + ulong(c))
                    : float4(0.0f);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (pair_id == pA || pair_id == pB) {
            uint row_off = (pair_id == pB) ? 8u : 0u;
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_load(q_reg[di], &sKV[row_off][d_off + (di << 3u)], 260);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    ulong rep_pt = ulong(rep_orig) * ulong(p.max_blocks_per_seq);
    ulong my_pt  = ulong(b_orig)   * ulong(p.max_blocks_per_seq);

    /* Phase 1: guaranteed homogeneous shared prefix [0..sh_tiles), zero sBids sync. */
    uint tile_idx = split;
    for (; tile_idx < sh_tiles; tile_idx += 8u) {
        uint t_base = tile_idx << 4u;
        uint blk_idx = t_base / p.tokens_per_block;
        uint blk_slot = t_base % p.tokens_per_block;
        int bid = page_table[rep_pt + ulong(blk_idx)];
        ulong tile_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer + ulong(blk_slot) * per_slot;

        kont_d256_load_kv<KV_MODE, false, 256u>(slab_bytes, tile_base, per_slot, p.KV, kvh, tid, sKV);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        simdgroup_float8x8 s0, s1;
        if (valid_b) {
            kont_d256_qk_part(q_reg, sKV, d_off, s0, s1);
            sSc[sg][lane * 4u + 0u] = s0.thread_elements()[0];
            sSc[sg][lane * 4u + 1u] = s0.thread_elements()[1];
            sSc[sg][lane * 4u + 2u] = s1.thread_elements()[0];
            sSc[sg][lane * 4u + 3u] = s1.thread_elements()[1];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (valid_b) {
            uint other = sg ^ 1u;
            s0.thread_elements()[0] += sSc[other][lane * 4u + 0u];
            s0.thread_elements()[1] += sSc[other][lane * 4u + 1u];
            s1.thread_elements()[0] += sSc[other][lane * 4u + 2u];
            s1.thread_elements()[1] += sSc[other][lane * 4u + 3u];
            kont_d256_softmax_rescale(o_reg, rmax, rsum, s0, s1, my_row, col0, kv_mul, t_base + 15u, t_base, score_scale);
        }
        kont_d256_load_kv<KV_MODE, true, 256u>(slab_bytes, tile_base, per_slot, p.KV, kvh, tid, sKV);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (valid_b) kont_d256_pv_part(o_reg, s0, s1, sKV, d_off);
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    /* Phase 2: private suffix [sh_tiles..max_tile] with unique-bid coalescing. */
    for (; tile_idx <= max_tile; tile_idx += 8u) {
        uint t_base = tile_idx << 4u;
        uint blk_idx = t_base / p.tokens_per_block;
        uint blk_slot = t_base % p.tokens_per_block;
        bool active = valid_b && (tile_idx <= my_max_tile);
        int my_bid = active ? page_table[my_pt + ulong(blk_idx)] : -1;
        if (sg_d == 0u && lane == 0u) sBids[pair_id] = my_bid;
        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint mask_done = 0u;
        for (uint leader = 0u; leader < 4u; ++leader) {
            if ((mask_done & (1u << leader)) != 0u) continue;
            int bid = sBids[leader];
            if (bid < 0) continue;
            uint group_mask = 0u;
            for (uint s = leader; s < 4u; ++s) if (sBids[s] == bid) group_mask |= (1u << s);
            mask_done |= group_mask;
            ulong tile_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer + ulong(blk_slot) * per_slot;
            kont_d256_load_kv<KV_MODE, false, 256u>(slab_bytes, tile_base, per_slot, p.KV, kvh, tid, sKV);
            threadgroup_barrier(mem_flags::mem_threadgroup);
            simdgroup_float8x8 s0, s1;
            bool mine = ((group_mask & (1u << pair_id)) != 0u);
            if (mine) {
                kont_d256_qk_part(q_reg, sKV, d_off, s0, s1);
                sSc[sg][lane * 4u + 0u] = s0.thread_elements()[0];
                sSc[sg][lane * 4u + 1u] = s0.thread_elements()[1];
                sSc[sg][lane * 4u + 2u] = s1.thread_elements()[0];
                sSc[sg][lane * 4u + 3u] = s1.thread_elements()[1];
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (mine) {
                uint other = sg ^ 1u;
                s0.thread_elements()[0] += sSc[other][lane * 4u + 0u];
                s0.thread_elements()[1] += sSc[other][lane * 4u + 1u];
                s1.thread_elements()[0] += sSc[other][lane * 4u + 2u];
                s1.thread_elements()[1] += sSc[other][lane * 4u + 3u];
                kont_d256_softmax_rescale(o_reg, rmax, rsum, s0, s1, my_row, col0, kv_mul, pos, t_base, score_scale);
            }
            kont_d256_load_kv<KV_MODE, true, 256u>(slab_bytes, tile_base, per_slot, p.KV, kvh, tid, sKV);
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (mine) kont_d256_pv_part(o_reg, s0, s1, sKV, d_off);
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
    }

    if (valid_b && sg_d == 0u && col0 == 0u && my_row < kv_mul) {
        split_MS[(ulong(b_orig) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + my_row)] = float2(rmax, rsum);
    }
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint pA = pass * 2u, pB = pass * 2u + 1u;
        if (pair_id == pA || pair_id == pB) {
            uint row_off = (pair_id == pB) ? 8u : 0u;
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_store(o_reg[di], &sKV[row_off][d_off + (di << 3u)], 260);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if ((pair_id == pA || pair_id == pB) && valid_b) {
            uint row_off = (pair_id == pB) ? 8u : 0u;
            uint local_tid = sg_d * 32u + lane;
            ulong o_base = (ulong(b_orig) * 8ul + ulong(split)) * ulong(p.H) + ulong(h0) * 256ul;
            for (uint idx = local_tid; idx < kv_mul * 64u; idx += 64u) {
                uint r = idx >> 6u, c = (idx & 63u) << 2u;
                *(device float4*)(split_O + o_base + ulong(r) * 256ul + ulong(c)) = *(threadgroup float4*)(&sKV[row_off + r][c]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* 2. FastCommodity SUPER32 Cascade Shared-Prefix Kernel (splits 0..6, 32 packed queries/TG). */
struct KontCascadeSuperTile {
    uint row_start;
    uint row_cnt;
    uint q_offset;
    uint sh_blks;
};

template <uint KV_MODE>
inline void kont_d256_cascade_super32_body(
    device const float* Q, device const uchar* slab_bytes,
    device const int* page_table,
    device const uint* sorted_rows,
    device const KontCascadeSuperTile* tiles,
    device float* split_O, device float2* split_MS,
    constant RopeScatterParams& p,
    threadgroup float (&sKV)[16][260],
    threadgroup float (&sSc)[8][128],
    uint3 tgid, uint tid, uint sg, uint lane)
{
    uint kvh = tgid.x, t_idx = tgid.y, split = tgid.z;
    if (kvh >= p.n_kv_heads) return;
    KontCascadeSuperTile st = tiles[t_idx];
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    uint total_q = st.row_cnt * kv_mul;
    uint q_base = st.q_offset;
    uint tiles_per_blk = p.tokens_per_block >> 4u;
    uint sh_tiles = st.sh_blks * tiles_per_blk;

    uint pair_id = sg >> 1u, sg_d = sg & 1u, d_off = sg_d * 128u;
    uint pq_base = q_base + pair_id * 8u;
    uint valid_rows = (pq_base < total_q) ? min(8u, total_q - pq_base) : 0u;

    uint my_row = ((lane & 16u) >> 2u) | ((lane & 6u) >> 1u);
    uint col0   = ((lane & 8u)  >> 1u) | ((lane & 1u) << 1u);
    uint my_q   = pq_base + my_row;
    uint my_b   = (my_row < valid_rows) ? sorted_rows[st.row_start + (my_q / kv_mul)] : 0u;
    uint my_h   = (my_row < valid_rows) ? (h0 + (my_q % kv_mul)) : 0u;

    if (split >= sh_tiles) {
        if (sg_d == 0u && col0 == 0u && my_row < valid_rows)
            split_MS[(ulong(my_b) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(my_h)] = float2(-FLT_MAX, 0.0f);
        return;
    }

    float score_scale = 1.4426950408889634f / sqrt(256.0f);
    ulong per_slot  = (KV_MODE == 2u) ? ulong(2u * p.KV + 4u * (p.KV >> 5u)) : (2ul * ulong(p.KV));
    ulong per_layer = ulong(p.tokens_per_block) * per_slot;

    float rmax = -FLT_MAX, rsum = 0.0f;
    simdgroup_float8x8 q_reg[16], o_reg[16];
    for (uint di = 0u; di < 16u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint pass = 0u; pass < 2u; ++pass) {
        uint pA = pass * 2u, pB = pass * 2u + 1u;
        uint q_pass = q_base + pass * 16u;
        for (uint idx = tid; idx < 16u * 64u; idx += 256u) {
            uint r = idx >> 6u, c = (idx & 63u) << 2u;
            uint qr = q_pass + r;
            if (qr < total_q) {
                uint br = sorted_rows[st.row_start + (qr / kv_mul)];
                uint hr = h0 + (qr % kv_mul);
                *(threadgroup float4*)(&sKV[r][c]) = *(device const float4*)(Q + ulong(br) * ulong(p.H) + ulong(hr) * 256ul + ulong(c));
            } else {
                *(threadgroup float4*)(&sKV[r][c]) = float4(0.0f);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (pair_id == pA || pair_id == pB) {
            uint row_off = (pair_id == pB) ? 8u : 0u;
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_load(q_reg[di], &sKV[row_off][d_off + (di << 3u)], 260);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    uint rep_row = sorted_rows[st.row_start];
    ulong rep_pt = ulong(rep_row) * ulong(p.max_blocks_per_seq);
    for (uint tile_idx = split; tile_idx < sh_tiles; tile_idx += 7u) {
        uint t_base = tile_idx << 4u;
        uint blk_idx = t_base / p.tokens_per_block;
        uint blk_slot = t_base % p.tokens_per_block;
        int bid = page_table[rep_pt + ulong(blk_idx)];
        ulong tile_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer + ulong(blk_slot) * per_slot;

        kont_d256_load_kv<KV_MODE, false, 256u>(slab_bytes, tile_base, per_slot, p.KV, kvh, tid, sKV);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        simdgroup_float8x8 s0, s1;
        kont_d256_qk_part(q_reg, sKV, d_off, s0, s1);
        sSc[sg][lane * 4u + 0u] = s0.thread_elements()[0];
        sSc[sg][lane * 4u + 1u] = s0.thread_elements()[1];
        sSc[sg][lane * 4u + 2u] = s1.thread_elements()[0];
        sSc[sg][lane * 4u + 3u] = s1.thread_elements()[1];
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint other = sg ^ 1u;
        s0.thread_elements()[0] += sSc[other][lane * 4u + 0u];
        s0.thread_elements()[1] += sSc[other][lane * 4u + 1u];
        s1.thread_elements()[0] += sSc[other][lane * 4u + 2u];
        s1.thread_elements()[1] += sSc[other][lane * 4u + 3u];
        kont_d256_softmax_rescale(o_reg, rmax, rsum, s0, s1, my_row, col0, valid_rows, t_base + 15u, t_base, score_scale);
        kont_d256_load_kv<KV_MODE, true, 256u>(slab_bytes, tile_base, per_slot, p.KV, kvh, tid, sKV);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        kont_d256_pv_part(o_reg, s0, s1, sKV, d_off);
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (sg_d == 0u && col0 == 0u && my_row < valid_rows) {
        split_MS[(ulong(my_b) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(my_h)] = float2(rmax, rsum);
    }
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint pA = pass * 2u, pB = pass * 2u + 1u;
        if (pair_id == pA || pair_id == pB) {
            uint row_off = (pair_id == pB) ? 8u : 0u;
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_store(o_reg[di], &sKV[row_off][d_off + (di << 3u)], 260);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint q_pass = q_base + pass * 16u;
        for (uint idx = tid; idx < 16u * 64u; idx += 256u) {
            uint r = idx >> 6u, c = (idx & 63u) << 2u;
            uint qr = q_pass + r;
            if (qr < total_q) {
                uint br = sorted_rows[st.row_start + (qr / kv_mul)];
                uint hr = h0 + (qr % kv_mul);
                ulong off = (ulong(br) * 8ul + ulong(split)) * ulong(p.H) + ulong(hr) * 256ul + ulong(c);
                *(device float4*)(split_O + off) = *(threadgroup float4*)(&sKV[r][c]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* 3. Private-Suffix Tail Kernel (writes split 7 for [row_sh_blks[b]*tpb .. pos[b]]). */
template <uint KV_MODE>
inline void kont_d256_cascade_priv_tail_body(
    device const float* Q, device const uchar* slab_bytes,
    device const int* page_table, device const uint* positions,
    device const uint* row_sh_blks,
    device float* split_O, device float2* split_MS,
    constant RopeScatterParams& p,
    threadgroup float (&sKV)[16][260],
    threadgroup float (&sSc)[2][128],
    uint2 tgid, uint tid, uint sg, uint lane)
{
    uint kvh = tgid.x, b = tgid.y;
    if (b >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    uint d_off = sg * 128u;
    uint pos = positions[b];
    uint max_tile = pos >> 4u;
    uint start_tile = row_sh_blks[b] * (p.tokens_per_block >> 4u);
    if (start_tile > max_tile) {
        if (sg == 0u && lane < kv_mul)
            split_MS[(ulong(b) * 8ul + 7ul) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        return;
    }

    float score_scale = 1.4426950408889634f / sqrt(256.0f);
    ulong per_slot  = (KV_MODE == 2u) ? ulong(2u * p.KV + 4u * (p.KV >> 5u)) : (2ul * ulong(p.KV));
    ulong per_layer = ulong(p.tokens_per_block) * per_slot;
    uint my_row = ((lane & 16u) >> 2u) | ((lane & 6u) >> 1u);
    uint col0   = ((lane & 8u)  >> 1u) | ((lane & 1u) << 1u);
    float rmax = -FLT_MAX, rsum = 0.0f;

    simdgroup_float8x8 q_reg[16], o_reg[16];
    for (uint di = 0u; di < 16u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint idx = tid; idx < 8u * 64u; idx += 64u) {
        uint r = idx >> 6u, c = (idx & 63u) << 2u;
        *(threadgroup float4*)(&sKV[r][c]) = (r < kv_mul)
            ? *(device const float4*)(Q + ulong(b) * ulong(p.H) + ulong(h0 + r) * 256ul + ulong(c))
            : float4(0.0f);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) simdgroup_load(q_reg[di], &sKV[0][d_off + (di << 3u)], 260);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong my_pt = ulong(b) * ulong(p.max_blocks_per_seq);
    for (uint tile_idx = start_tile; tile_idx <= max_tile; ++tile_idx) {
        uint t_base = tile_idx << 4u;
        uint blk_idx = t_base / p.tokens_per_block;
        uint blk_slot = t_base % p.tokens_per_block;
        int bid = page_table[my_pt + ulong(blk_idx)];
        ulong tile_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer + ulong(blk_slot) * per_slot;

        kont_d256_load_kv<KV_MODE, false, 64u>(slab_bytes, tile_base, per_slot, p.KV, kvh, tid, sKV);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        simdgroup_float8x8 s0, s1;
        kont_d256_qk_part(q_reg, sKV, d_off, s0, s1);
        sSc[sg][lane * 4u + 0u] = s0.thread_elements()[0];
        sSc[sg][lane * 4u + 1u] = s0.thread_elements()[1];
        sSc[sg][lane * 4u + 2u] = s1.thread_elements()[0];
        sSc[sg][lane * 4u + 3u] = s1.thread_elements()[1];
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint other = sg ^ 1u;
        s0.thread_elements()[0] += sSc[other][lane * 4u + 0u];
        s0.thread_elements()[1] += sSc[other][lane * 4u + 1u];
        s1.thread_elements()[0] += sSc[other][lane * 4u + 2u];
        s1.thread_elements()[1] += sSc[other][lane * 4u + 3u];
        kont_d256_softmax_rescale(o_reg, rmax, rsum, s0, s1, my_row, col0, kv_mul, pos, t_base, score_scale);
        kont_d256_load_kv<KV_MODE, true, 64u>(slab_bytes, tile_base, per_slot, p.KV, kvh, tid, sKV);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        kont_d256_pv_part(o_reg, s0, s1, sKV, d_off);
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (sg == 0u && col0 == 0u && my_row < kv_mul)
        split_MS[(ulong(b) * 8ul + 7ul) * ulong(p.n_heads) + ulong(h0 + my_row)] = float2(rmax, rsum);
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) simdgroup_store(o_reg[di], &sKV[0][d_off + (di << 3u)], 260);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    ulong o_base = (ulong(b) * 8ul + 7ul) * ulong(p.H) + ulong(h0) * 256ul;
    for (uint idx = tid; idx < kv_mul * 64u; idx += 64u) {
        uint r = idx >> 6u, c = (idx & 63u) << 2u;
        *(device float4*)(split_O + o_base + ulong(r) * 256ul + ulong(c)) = *(threadgroup float4*)(&sKV[r][c]);
    }
}

#define KONT_DEF_D256_LIN_KERNELS(TAG, KV_MODE) \
kernel void kont_msl_flash_gqa_lineage_##TAG##_cow4_d256( \
    device const float* Q [[buffer(0)]], device const uchar* slab [[buffer(1)]], \
    device const int* pt [[buffer(2)]], device const uint* pos [[buffer(3)]], \
    device const uint* lr [[buffer(4)]], device const uint* sb [[buffer(5)]], \
    device float* sO [[buffer(6)]], device float2* sMS [[buffer(7)]], \
    constant RopeScatterParams& p [[buffer(8)]], uint3 tgid [[threadgroup_position_in_grid]], \
    uint tid [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sKV[16][260]; threadgroup float sSc[8][128]; threadgroup int sBids[4]; threadgroup uint sMaxTile; \
    kont_d256_lineage_cow4_body<KV_MODE>(Q, slab, pt, pos, lr, sb, sO, sMS, p, sKV, sSc, sBids, sMaxTile, tgid, tid, sg, lane); \
} \
kernel void kont_msl_flash_gqa_cascade_super32_##TAG##_d256( \
    device const float* Q [[buffer(0)]], device const uchar* slab [[buffer(1)]], \
    device const int* pt [[buffer(2)]], device const uint* sr [[buffer(3)]], \
    device const KontCascadeSuperTile* tiles [[buffer(4)]], \
    device float* sO [[buffer(5)]], device float2* sMS [[buffer(6)]], \
    constant RopeScatterParams& p [[buffer(7)]], uint3 tgid [[threadgroup_position_in_grid]], \
    uint tid [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sKV[16][260]; threadgroup float sSc[8][128]; \
    kont_d256_cascade_super32_body<KV_MODE>(Q, slab, pt, sr, tiles, sO, sMS, p, sKV, sSc, tgid, tid, sg, lane); \
} \
kernel void kont_msl_flash_gqa_cascade_priv_##TAG##_d256( \
    device const float* Q [[buffer(0)]], device const uchar* slab [[buffer(1)]], \
    device const int* pt [[buffer(2)]], device const uint* pos [[buffer(3)]], \
    device const uint* rsb [[buffer(4)]], \
    device float* sO [[buffer(5)]], device float2* sMS [[buffer(6)]], \
    constant RopeScatterParams& p [[buffer(7)]], uint2 tgid [[threadgroup_position_in_grid]], \
    uint tid [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sKV[16][260]; threadgroup float sSc[2][128]; \
    kont_d256_cascade_priv_tail_body<KV_MODE>(Q, slab, pt, pos, rsb, sO, sMS, p, sKV, sSc, tgid, tid, sg, lane); \
}

KONT_DEF_D256_LIN_KERNELS(f32, 0u)
KONT_DEF_D256_LIN_KERNELS(f16, 1u)
KONT_DEF_D256_LIN_KERNELS(q8,  2u)
#undef KONT_DEF_D256_LIN_KERNELS
)";

#if defined(__OBJC__) && defined(KONT_METAL_INTERNAL_H)
#include <dispatch/dispatch.h>
#include "kont_profile_dispatch.h"

typedef struct { uint32_t row_start, row_cnt, q_offset, sh_blks; } kont_d256_cascade_tile_t;

typedef struct {
    id<MTLComputePipelineState> lin4[3], super32[3], priv[3], merge;
} kont_d256_lineage_psos_t;

static const kont_d256_lineage_psos_t *kont_get_d256_lineage_psos(id<MTLDevice> dev) {
    static dispatch_once_t once;
    static kont_d256_lineage_psos_t psos;
    dispatch_once(&once, ^{
        @autoreleasepool {
            if (!dev) return;
            MTLCompileOptions *opts = [MTLCompileOptions new];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
            NSError *err = nil;
            NSString *src = [kKontinuumMslFlashGqaD256Part stringByAppendingString:kKontinuumMslLineageGqaD256Part];
            id<MTLLibrary> lib = [dev newLibraryWithSource:src options:opts error:&err];
            if (!lib) return;
            static NSString *const ln[3] = {
                @"kont_msl_flash_gqa_lineage_f32_cow4_d256",
                @"kont_msl_flash_gqa_lineage_f16_cow4_d256",
                @"kont_msl_flash_gqa_lineage_q8_cow4_d256"
            };
            static NSString *const sn[3] = {
                @"kont_msl_flash_gqa_cascade_super32_f32_d256",
                @"kont_msl_flash_gqa_cascade_super32_f16_d256",
                @"kont_msl_flash_gqa_cascade_super32_q8_d256"
            };
            static NSString *const pn[3] = {
                @"kont_msl_flash_gqa_cascade_priv_f32_d256",
                @"kont_msl_flash_gqa_cascade_priv_f16_d256",
                @"kont_msl_flash_gqa_cascade_priv_q8_d256"
            };
            for (int k = 0; k < 3; ++k) {
                psos.lin4[k]    = kont_metal_compile_pso(dev, lib, ln[k]);
                psos.super32[k] = kont_metal_compile_pso(dev, lib, sn[k]);
                psos.priv[k]    = kont_metal_compile_pso(dev, lib, pn[k]);
            }
            psos.merge = kont_metal_compile_pso(dev, lib, @"kont_msl_flash_gqa_s8_merge_d256");
        }
    });
    return &psos;
}

static inline uint32_t kont_d256_pt_full_blks(const uint32_t *pos, uint32_t b, uint32_t mb, uint32_t tpb) {
    uint32_t f = (pos[b] + 1u) / tpb;
    return (f > mb) ? mb : f;
}

static inline uint32_t kont_d256_pt_lcp(const int32_t *pt, const uint32_t *pos,
                                        uint32_t a, uint32_t b, uint32_t mb, uint32_t tpb) {
    uint32_t fa = kont_d256_pt_full_blks(pos, a, mb, tpb);
    uint32_t fb = kont_d256_pt_full_blks(pos, b, mb, tpb);
    uint32_t lim = (fa < fb) ? fa : fb;
    const int32_t *pa = pt + (size_t)a * mb;
    const int32_t *pb = pt + (size_t)b * mb;
    uint32_t k = 0u;
    while (k < lim && pa[k] >= 0 && pa[k] == pb[k]) ++k;
    return k;
}

static inline int kont_d256_pt_cmp(const int32_t *pt, const uint32_t *pos,
                                   uint32_t a, uint32_t b, uint32_t mb, uint32_t tpb) {
    uint32_t fa = kont_d256_pt_full_blks(pos, a, mb, tpb);
    uint32_t fb = kont_d256_pt_full_blks(pos, b, mb, tpb);
    uint32_t lim = (fa < fb) ? fa : fb;
    const int32_t *pa = pt + (size_t)a * mb;
    const int32_t *pb = pt + (size_t)b * mb;
    for (uint32_t k = 0u; k < lim; ++k) {
        if (pa[k] != pb[k]) return (pa[k] < pb[k]) ? -1 : 1;
    }
    if (fa != fb) return (fa > fb) ? -1 : 1;
    return (a < b) ? -1 : (a > b ? 1 : 0);
}

static inline int kont_metal_try_encode_lineage_or_cascade_d256(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                                kont_metal_cmd_slot_t *slot,
                                                                id<MTLComputeCommandEncoder> enc,
                                                                const host_rope_params_t *rp, NSUInteger layer_off,
                                                                int use_f16_kv, int use_q8_kv, int already_counted) {
    const uint32_t B = rp->B, tpb = rp->tokens_per_block, mb = rp->max_blocks_per_seq;
    const uint32_t kv_mul = rp->n_heads / rp->n_kv_heads;
    if (rp->head_dim != 256u || B < 4u || B > KONT_LINEAGE_MAX_BATCH ||
        (mc->active_dag.flags & KONT_DAG_METAL_HYBRID_LINEAGE) == 0u ||
        kv_mul == 0u || kv_mul > 8u || tpb < 16u || (tpb & 15u) != 0u ||
        !mc->buf_attn_split_O || !mc->buf_attn_split_MS ||
        mc->buf_attn_split_O.length < (size_t)B * 8u * rp->H * sizeof(float)) return 0;

    const int req_0ulp = ((mc->active_dag.flags & KONT_DAG_REQUIRE_0ULP) != 0u);
    /* Preserve FastCommodity FA2 causal tiling for contiguous single-sequence prefill (POO-governed). */
    if (!req_0ulp && kont_d256_is_contiguous_single_seq(slot, rp)) {
        const uint32_t fa2_def = (B >= 32u) ? (uint32_t)KONT_KSLOT_M_FLASH_GQA_FA2_D256
                                            : (uint32_t)KONT_KSLOT_M_FLASH_GQA_COW4_D256;
        if (kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_FLASH_GQA, (uint16_t)KONT_KDTYPE_ANY,
                                               (uint8_t)KONT_KREGIME_FAST, B, rp->head_dim, 0u, fa2_def)
            == (uint32_t)KONT_KSLOT_M_FLASH_GQA_FA2_D256) return 0;
    }

    const kont_d256_lineage_psos_t *lp = kont_get_d256_lineage_psos(rt->device);
    const int km = use_q8_kv ? 2 : (use_f16_kv ? 1 : 0);
    if (!lp->lin4[km] || !lp->merge) return 0;

    const int32_t  *pt  = (const int32_t  *)slot->buf_page_table.contents;
    const uint32_t *pos = (const uint32_t *)slot->buf_positions.contents;
    const uint32_t min_sh_blks = (64u + tpb - 1u) / tpb;

    uint32_t sorted[KONT_LINEAGE_MAX_BATCH];
    for (uint32_t i = 0u; i < B; ++i) sorted[i] = i;
    for (uint32_t i = 1u; i < B; ++i) {
        uint32_t key = sorted[i], j = i;
        while (j > 0u && kont_d256_pt_cmp(pt, pos, key, sorted[j - 1u], mb, tpb) < 0) {
            sorted[j] = sorted[j - 1u];
            --j;
        }
        sorted[j] = key;
    }

    uint32_t cl_start[KONT_LINEAGE_MAX_BATCH], cl_len[KONT_LINEAGE_MAX_BATCH], cl_sh[KONT_LINEAGE_MAX_BATCH];
    uint32_t n_cl = 0u, max_cl = 0u, max_sh_tokens = 0u;
    for (uint32_t i = 0u; i < B; ) {
        uint32_t j = i + 1u;
        while (j < B && kont_d256_pt_lcp(pt, pos, sorted[i], sorted[j], mb, tpb) >= min_sh_blks) ++j;
        uint32_t len = j - i, sh = 0u;
        if (len >= 2u) {
            sh = kont_d256_pt_lcp(pt, pos, sorted[i], sorted[i + 1u], mb, tpb);
            for (uint32_t k = 2u; k < len && sh > 0u; ++k) {
                uint32_t l = kont_d256_pt_lcp(pt, pos, sorted[i], sorted[i + k], mb, tpb);
                if (l < sh) sh = l;
            }
        }
        cl_start[n_cl] = i; cl_len[n_cl] = len; cl_sh[n_cl] = sh;
        if (len > max_cl) max_cl = len;
        if (sh * tpb > max_sh_tokens) max_sh_tokens = sh * tpb;
        n_cl++;
        i = j;
    }
    if (max_sh_tokens < 64u || max_cl < 2u) return 0;

    /* Check FastCommodity SUPER32 Cascade Pareto conditions via POO Kernel Dispatch Table. */
    const uint32_t lin_def = (!req_0ulp && max_cl >= 12u && max_sh_tokens >= 512u)
        ? (uint32_t)KONT_KSLOT_M_LINEAGE_SUPER32_D256 : (uint32_t)KONT_KSLOT_M_LINEAGE_LIN4_D256;
    const uint32_t lin_sel = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_LINEAGE_GQA, (uint16_t)KONT_KDTYPE_ANY,
        req_0ulp ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST,
        max_cl, max_sh_tokens, req_0ulp ? 1u : 0u, lin_def);
    if (!req_0ulp && lp->super32[km] && lp->priv[km] &&
        lin_sel == (uint32_t)KONT_KSLOT_M_LINEAGE_SUPER32_D256) {
        kont_d256_cascade_tile_t tiles[KONT_LINEAGE_MAX_BATCH];
        uint32_t row_sh[KONT_LINEAGE_MAX_BATCH];
        uint32_t n_tiles = 0u, max_priv_tiles = 0u;
        uint64_t saved_slabs = 0ULL;
        int super_ok = 1;
        for (uint32_t c = 0u; c < n_cl && super_ok; ++c) {
            uint32_t total_q = cl_len[c] * kv_mul;
            if (cl_len[c] >= 2u && cl_sh[c] >= min_sh_blks) saved_slabs += (uint64_t)(cl_len[c] - 1u) * cl_sh[c];
            for (uint32_t k = 0u; k < cl_len[c]; ++k) {
                uint32_t b = sorted[cl_start[c] + k];
                row_sh[b] = cl_sh[c];
                uint32_t st = cl_sh[c] * (tpb >> 4u);
                uint32_t mt = pos[b] >> 4u;
                uint32_t ptiles = (mt >= st) ? (mt - st + 1u) : 0u;
                if (ptiles > max_priv_tiles) max_priv_tiles = ptiles;
            }
            for (uint32_t q_off = 0u; q_off < total_q; q_off += 32u) {
                if (n_tiles >= KONT_LINEAGE_MAX_BATCH) { super_ok = 0; break; }
                tiles[n_tiles++] = (kont_d256_cascade_tile_t){ cl_start[c], cl_len[c], q_off, cl_sh[c] };
            }
        }
        if (super_ok && n_tiles > 0u && max_priv_tiles <= 32u) {
            if (!already_counted && saved_slabs > 0ULL) {
                uint32_t kv_dt = use_q8_kv ? (uint32_t)KONT_DTYPE_Q8_0 : (use_f16_kv ? (uint32_t)KONT_DTYPE_F16 : (uint32_t)KONT_DTYPE_F32);
                uint64_t per_layer_kv_b = (uint64_t)tpb * (uint64_t)kont_kv_slot_bytes(rp->KV, kv_dt);
                if (layer_off == 0u && rp->layer == 0u) mc->lineage_gqa_batches += 1ULL;
                mc->lineage_shared_slabs_saved += saved_slabs;
                mc->lineage_kv_bytes_saved += saved_slabs * per_layer_kv_b;
            }
            [enc setComputePipelineState:lp->super32[km]];
            [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
            [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
            [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
            [enc setBytes:sorted                 length:(size_t)B * sizeof(uint32_t) atIndex:3];
            [enc setBytes:tiles                  length:(size_t)n_tiles * sizeof(kont_d256_cascade_tile_t) atIndex:4];
            [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:5];
            [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:6];
            [enc setBytes:rp                     length:sizeof(*rp) atIndex:7];
            [enc dispatchThreadgroups:MTLSizeMake(rp->n_kv_heads, n_tiles, 7) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            [enc setComputePipelineState:lp->priv[km]];
            [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
            [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
            [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
            [enc setBuffer:slot->buf_positions   offset:0         atIndex:3];
            [enc setBytes:row_sh                 length:(size_t)B * sizeof(uint32_t) atIndex:4];
            [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:5];
            [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:6];
            [enc setBytes:rp                     length:sizeof(*rp) atIndex:7];
            [enc dispatchThreadgroups:MTLSizeMake(rp->n_kv_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

            [enc setComputePipelineState:lp->merge];
            [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
            [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
            [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
            [enc setBytes:rp                     length:sizeof(*rp) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            return 1;
        }
    }

    /* 0-ULP Single-Pass Lineage-Clustered cow4_d256 (literal memcmp==0 vs B=1 1row_s8). */
    uint32_t lin_rows[KONT_LINEAGE_MAX_BATCH * 4u];
    uint32_t tg_sh[KONT_LINEAGE_MAX_BATCH];
    uint32_t n_tgs = 0u;
    uint64_t saved_slabs = 0ULL;
    for (uint32_t c = 0u; c < n_cl; ++c) {
        uint32_t p0 = cl_start[c], rem = cl_len[c];
        while (rem > 0u) {
            if (n_tgs >= KONT_LINEAGE_MAX_BATCH) return 0;
            uint32_t cnt = (rem < 4u) ? rem : 4u;
            for (uint32_t k = 0u; k < 4u; ++k) lin_rows[n_tgs * 4u + k] = (k < cnt) ? sorted[p0 + k] : 0xFFFFFFFFu;
            uint32_t sh = 0u;
            if (cnt >= 2u) {
                sh = kont_d256_pt_lcp(pt, pos, sorted[p0], sorted[p0 + 1u], mb, tpb);
                for (uint32_t k = 2u; k < cnt && sh > 0u; ++k) {
                    uint32_t l = kont_d256_pt_lcp(pt, pos, sorted[p0], sorted[p0 + k], mb, tpb);
                    if (l < sh) sh = l;
                }
            }
            tg_sh[n_tgs] = sh;
            if (cnt >= 2u && sh >= min_sh_blks) saved_slabs += (uint64_t)(cnt - 1u) * sh;
            n_tgs++;
            p0 += cnt;
            rem -= cnt;
        }
    }
    if (saved_slabs == 0ULL) return 0;
    if (!already_counted) {
        uint32_t kv_dt = use_q8_kv ? (uint32_t)KONT_DTYPE_Q8_0 : (use_f16_kv ? (uint32_t)KONT_DTYPE_F16 : (uint32_t)KONT_DTYPE_F32);
        uint64_t per_layer_kv_b = (uint64_t)tpb * (uint64_t)kont_kv_slot_bytes(rp->KV, kv_dt);
        if (layer_off == 0u && rp->layer == 0u) mc->lineage_gqa_batches += 1ULL;
        mc->lineage_shared_slabs_saved += saved_slabs;
        mc->lineage_kv_bytes_saved += saved_slabs * per_layer_kv_b;
    }
    [enc setComputePipelineState:lp->lin4[km]];
    [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
    [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
    [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
    [enc setBuffer:slot->buf_positions   offset:0         atIndex:3];
    [enc setBytes:lin_rows               length:(size_t)n_tgs * 4u * sizeof(uint32_t) atIndex:4];
    [enc setBytes:tg_sh                  length:(size_t)n_tgs * sizeof(uint32_t) atIndex:5];
    [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:6];
    [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:7];
    [enc setBytes:rp                     length:sizeof(*rp) atIndex:8];
    [enc dispatchThreadgroups:MTLSizeMake(rp->n_kv_heads, n_tgs, 8) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

    [enc setComputePipelineState:lp->merge];
    [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
    [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
    [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
    [enc setBytes:rp                     length:sizeof(*rp) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    return 1;
}
#endif /* __OBJC__ && KONT_METAL_INTERNAL_H */

#endif /* KONTINUUM_SHADERS_LINEAGE_GQA_D256_H */
