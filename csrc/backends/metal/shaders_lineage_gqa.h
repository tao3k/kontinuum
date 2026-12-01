/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 6 (Phase E1 / ADR-0008 Track 1):
 * Zero-Spill Single-Pass Lineage-Clustered 0-ULP Split-8 FlashGQA (`cow4` & `cow8`).
 *
 * Hardware-profiled on Apple M2 Pro (128 FP32 regs/thread, 16 MB SLC/L2):
 *  - Grouping arbitrary scrambled multi-repo batches by physical COW prefix
 *    lineage (`lineage_rows[slot]`) ensures every 4-row (`B=2..4`) or 8-row
 *    (`B>=5`) threadgroup shares identical prefix slabs `0 .. tg_shared_blks-1`.
 *  - Keeps 1 row per simdgroup (32 FP32 regs on D=64 -> 3 TGs/core; 64 FP32 regs
 *    on D=128 -> 2 TGs/core): ZERO register spills, ZERO Phase-2 launch overhead,
 *    and ZERO `split_O` round-trip, while eliminating cross-repo `sBids` thrashing
 *    and per-row redundant KV reads in unordered multi-repo swarms.
 *  - Executes the exact same `kont_flash_sg_attend_slab_reg` sequence in ascending
 *    Split-8 order -> literal `memcmp == 0` (0-ULP) parity with `B=1` `1row_s8`
 *    (Quint Spec #9 & Lean Theorems 35--36).
 */

#ifndef KONTINUUM_SHADERS_LINEAGE_GQA_H
#define KONTINUUM_SHADERS_LINEAGE_GQA_H

static NSString *const kKontinuumMslLineageGqaPart = @R"(

template <bool IS_Q8, uint D, uint N_D8, uint S_STRIDE, uint D4_SHIFT, uint ROWS_PER_TG>
inline void kont_flash_gqa_lineage_cow_body(
    device const float* Q,
    device const uchar* slab_bytes,
    device const int*   page_table,
    device const uint*  positions,
    device const uint*  lineage_rows,
    device const uint*  tg_shared_blks,
    device float*       split_O,
    device float2*      split_MS,
    constant RopeScatterParams& p,
    threadgroup float (&sK)[16][S_STRIDE],
    threadgroup float (&sV)[16][S_STRIDE],
    threadgroup int   (&sBids)[ROWS_PER_TG],
    threadgroup uint& sMaxBlk,
    uint3 tgid,
    uint  tid,
    uint  sg,
    uint  lane)
{
    uint kvh   = tgid.x;
    uint g_idx = tgid.y;
    uint b0    = g_idx * ROWS_PER_TG;
    uint split = tgid.z;
    if (kvh >= p.n_kv_heads) return;

    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0     = kvh * kv_mul;
    constexpr uint D4      = D >> 2u;
    constexpr uint D4_MASK = D4 - 1u;
    constexpr uint NT      = ROWS_PER_TG * 32u;
    float score_scale = 1.4426950408889634f / sqrt(float(D));
    ulong per_slot  = IS_Q8 ? ulong(2u * p.KV + 4u * (p.KV >> 5u)) : (2ul * ulong(p.KV));
    ulong per_layer = ulong(p.tokens_per_block) * per_slot;

    uint raw_b    = lineage_rows[b0 + sg];
    bool valid_sg = (raw_b < p.B);
    uint b_orig   = valid_sg ? raw_b : 0u;
    uint pos_sg   = valid_sg ? positions[b_orig] : 0u;
    uint rep_orig = lineage_rows[b0];
    uint sh_blks  = tg_shared_blks[g_idx];

    if (lane == 0u) sBids[sg] = valid_sg ? int(pos_sg >> 4u) : -1;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (tid == 0u) {
        int mb = -1;
        for (uint s = 0u; s < ROWS_PER_TG; ++s) if (sBids[s] > mb) mb = sBids[s];
        sMaxBlk = (mb < 0) ? 0u : uint(mb);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint max_blk = sMaxBlk;

    if (split > max_blk) {
        if (valid_sg && lane < kv_mul) {
            ulong ms_idx = (ulong(b_orig) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane);
            split_MS[ms_idx] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    uint my_row = ((lane & 16u) >> 2u) | ((lane & 6u) >> 1u);
    uint col0   = ((lane & 8u)  >> 1u) | ((lane & 1u) << 1u);
    float rmax  = -FLT_MAX;
    float rsum  = 0.0f;

    simdgroup_float8x8 q_reg[N_D8];
    simdgroup_float8x8 o_reg[N_D8];
    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        q_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    }

    constexpr uint Q_PASSES = (ROWS_PER_TG <= 4u) ? 1u : 2u;
    for (uint pass = 0u; pass < Q_PASSES; ++pass) {
        uint sg_lo = pass * 4u;
        if (sg >= sg_lo && sg < sg_lo + 4u) {
            uint local = sg - sg_lo;
            threadgroup float (*dst_tile)[S_STRIDE] = (local < 2u) ? sK : sV;
            uint row_off = (local & 1u) * 8u;
            for (uint idx = lane; idx < 8u * D4; idx += 32u) {
                uint r = idx >> D4_SHIFT;
                uint c = (idx & D4_MASK) << 2u;
                *(threadgroup float4*)(&dst_tile[row_off + r][c]) = (valid_sg && r < kv_mul)
                    ? *(device const float4*)(Q + ulong(b_orig) * ulong(p.H) + ulong(h0 + r) * ulong(D) + ulong(c))
                    : float4(0.0f);
            }
            simdgroup_barrier(mem_flags::mem_threadgroup);
            #pragma unroll
            for (uint di = 0u; di < N_D8; ++di) {
                simdgroup_load(q_reg[di], &dst_tile[row_off][di << 3u], S_STRIDE);
            }
        }
        if (pass + 1u == Q_PASSES && lane == 0u && split >= sh_blks) {
            bool act = valid_sg && ((split << 4u) <= pos_sg);
            sBids[sg] = act ? page_table[ulong(b_orig) * ulong(p.max_blocks_per_seq) + ulong(split)] : -1;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    ulong rep_pt_base = ulong(rep_orig) * ulong(p.max_blocks_per_seq);
    ulong my_pt_base  = ulong(b_orig) * ulong(p.max_blocks_per_seq);

    /* Fast path (Phase 1 inline): statically guaranteed homogeneous shared prefix `[0..sh_blks)`.
     * Zero `sBids` comparisons, zero branch divergence, static `full_slab = true`! */
    uint blk_idx = split;
    for (; blk_idx < sh_blks; blk_idx += 8u) {
        int bid = page_table[rep_pt_base + ulong(blk_idx)];
        ulong blk_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
        kont_flash_load_slab_tile<IS_Q8, D, S_STRIDE, D4_SHIFT, NT>(
            slab_bytes, blk_base, per_slot, p.KV, kvh, tid, sK, sV);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (valid_sg) {
            uint t_base = blk_idx << 4u;
            kont_flash_sg_attend_slab_reg<N_D8, S_STRIDE>(
                q_reg, o_reg, rmax, rsum, sK, sV,
                my_row, col0, kv_mul, t_base + 15u, t_base, score_scale);
        }
        uint nxt = blk_idx + 8u;
        if (nxt >= sh_blks && nxt <= max_blk && lane == 0u) {
            bool nact = valid_sg && ((nxt << 4u) <= pos_sg);
            sBids[sg] = nact ? page_table[my_pt_base + ulong(nxt)] : -1;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    /* Private suffix loop (Phase 2 inline): exact continuation from `blk_idx >= sh_blks` (Lean Thm 35). */
    for (; blk_idx <= max_blk; blk_idx += 8u) {
        uint t_base = blk_idx << 4u;
        bool active_blk = valid_sg && (t_base <= pos_sg);
        int my_bid = sBids[sg];

        int first_bid = -1;
        bool all_same = true;
        for (uint s = 0u; s < ROWS_PER_TG; ++s) {
            int b_s = sBids[s];
            if (b_s >= 0) {
                if (first_bid < 0) first_bid = b_s;
                else if (b_s != first_bid) { all_same = false; break; }
            }
        }

        if (all_same && first_bid >= 0) {
            ulong blk_base = ulong(first_bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
            kont_flash_load_slab_tile<IS_Q8, D, S_STRIDE, D4_SHIFT, NT>(
                slab_bytes, blk_base, per_slot, p.KV, kvh, tid, sK, sV);
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (active_blk) {
                kont_flash_sg_attend_slab_reg<N_D8, S_STRIDE>(
                    q_reg, o_reg, rmax, rsum, sK, sV,
                    my_row, col0, kv_mul, pos_sg, t_base, score_scale);
            }
        } else {
            for (uint u = 0u; u < ROWS_PER_TG; ++u) {
                int ubid = sBids[u];
                if (ubid < 0) continue;
                bool seen = false;
                for (uint prev = 0u; prev < u; ++prev) {
                    if (sBids[prev] == ubid) { seen = true; break; }
                }
                if (seen) continue;

                ulong blk_base = ulong(ubid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
                kont_flash_load_slab_tile<IS_Q8, D, S_STRIDE, D4_SHIFT, NT>(
                    slab_bytes, blk_base, per_slot, p.KV, kvh, tid, sK, sV);
                threadgroup_barrier(mem_flags::mem_threadgroup);
                if (active_blk && my_bid == ubid) {
                    kont_flash_sg_attend_slab_reg<N_D8, S_STRIDE>(
                        q_reg, o_reg, rmax, rsum, sK, sV,
                        my_row, col0, kv_mul, pos_sg, t_base, score_scale);
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
        }

        uint nxt = blk_idx + 8u;
        if (nxt <= max_blk && lane == 0u) {
            bool nact = valid_sg && ((nxt << 4u) <= pos_sg);
            sBids[sg] = nact ? page_table[my_pt_base + ulong(nxt)] : -1;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (valid_sg && col0 == 0u && my_row < kv_mul) {
        ulong ms_idx = (ulong(b_orig) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + my_row);
        split_MS[ms_idx] = float2(rmax, rsum);
    }
    for (uint pass = 0u; pass < Q_PASSES; ++pass) {
        uint sg_lo = pass * 4u;
        if (sg >= sg_lo && sg < sg_lo + 4u) {
            uint local = sg - sg_lo;
            threadgroup float (*dst_tile)[S_STRIDE] = (local < 2u) ? sK : sV;
            uint row_off = (local & 1u) * 8u;
            #pragma unroll
            for (uint di = 0u; di < N_D8; ++di) {
                simdgroup_store(o_reg[di], &dst_tile[row_off][di << 3u], S_STRIDE);
            }
            simdgroup_barrier(mem_flags::mem_threadgroup);
            if (valid_sg) {
                ulong o_base = (ulong(b_orig) * 8ul + ulong(split)) * ulong(p.H) + ulong(h0) * ulong(D);
                for (uint idx = lane; idx < kv_mul * D4; idx += 32u) {
                    uint r = idx >> D4_SHIFT;
                    uint c = (idx & D4_MASK) << 2u;
                    *(device float4*)(split_O + o_base + ulong(r) * ulong(D) + ulong(c)) =
                        *(threadgroup float4*)(&dst_tile[row_off + r][c]);
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

kernel void kont_msl_flash_gqa_lineage_cow8_d128(
    device const float* Q              [[buffer(0)]],
    device const half*  slab_mem       [[buffer(1)]],
    device const int*   page_table     [[buffer(2)]],
    device const uint*  positions      [[buffer(3)]],
    device const uint*  lineage_rows   [[buffer(4)]],
    device const uint*  tg_shared_blks [[buffer(5)]],
    device float*       split_O        [[buffer(6)]],
    device float2*      split_MS       [[buffer(7)]],
    constant RopeScatterParams& p      [[buffer(8)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][132];
    threadgroup float sV[16][132];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_lineage_cow_body<false, 128u, 16u, 132u, 5u, 8u>(
        Q, (device const uchar*)slab_mem, page_table, positions, lineage_rows, tg_shared_blks,
        split_O, split_MS, p, sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

kernel void kont_msl_flash_gqa_lineage_cow8_d64(
    device const float* Q              [[buffer(0)]],
    device const half*  slab_mem       [[buffer(1)]],
    device const int*   page_table     [[buffer(2)]],
    device const uint*  positions      [[buffer(3)]],
    device const uint*  lineage_rows   [[buffer(4)]],
    device const uint*  tg_shared_blks [[buffer(5)]],
    device float*       split_O        [[buffer(6)]],
    device float2*      split_MS       [[buffer(7)]],
    constant RopeScatterParams& p      [[buffer(8)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][68];
    threadgroup float sV[16][68];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_lineage_cow_body<false, 64u, 8u, 68u, 4u, 8u>(
        Q, (device const uchar*)slab_mem, page_table, positions, lineage_rows, tg_shared_blks,
        split_O, split_MS, p, sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

kernel void kont_msl_flash_gqa_lineage_cow4_d128(
    device const float* Q              [[buffer(0)]],
    device const half*  slab_mem       [[buffer(1)]],
    device const int*   page_table     [[buffer(2)]],
    device const uint*  positions      [[buffer(3)]],
    device const uint*  lineage_rows   [[buffer(4)]],
    device const uint*  tg_shared_blks [[buffer(5)]],
    device float*       split_O        [[buffer(6)]],
    device float2*      split_MS       [[buffer(7)]],
    constant RopeScatterParams& p      [[buffer(8)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][132];
    threadgroup float sV[16][132];
    threadgroup int   sBids[4];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_lineage_cow_body<false, 128u, 16u, 132u, 5u, 4u>(
        Q, (device const uchar*)slab_mem, page_table, positions, lineage_rows, tg_shared_blks,
        split_O, split_MS, p, sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

kernel void kont_msl_flash_gqa_lineage_cow4_d64(
    device const float* Q              [[buffer(0)]],
    device const half*  slab_mem       [[buffer(1)]],
    device const int*   page_table     [[buffer(2)]],
    device const uint*  positions      [[buffer(3)]],
    device const uint*  lineage_rows   [[buffer(4)]],
    device const uint*  tg_shared_blks [[buffer(5)]],
    device float*       split_O        [[buffer(6)]],
    device float2*      split_MS       [[buffer(7)]],
    constant RopeScatterParams& p      [[buffer(8)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][68];
    threadgroup float sV[16][68];
    threadgroup int   sBids[4];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_lineage_cow_body<false, 64u, 8u, 68u, 4u, 4u>(
        Q, (device const uchar*)slab_mem, page_table, positions, lineage_rows, tg_shared_blks,
        split_O, split_MS, p, sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

kernel void kont_msl_flash_gqa_lineage_q8_cow8_d128(
    device const float* Q              [[buffer(0)]],
    device const uchar* slab_bytes     [[buffer(1)]],
    device const int*   page_table     [[buffer(2)]],
    device const uint*  positions      [[buffer(3)]],
    device const uint*  lineage_rows   [[buffer(4)]],
    device const uint*  tg_shared_blks [[buffer(5)]],
    device float*       split_O        [[buffer(6)]],
    device float2*      split_MS       [[buffer(7)]],
    constant RopeScatterParams& p      [[buffer(8)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][132];
    threadgroup float sV[16][132];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_lineage_cow_body<true, 128u, 16u, 132u, 5u, 8u>(
        Q, slab_bytes, page_table, positions, lineage_rows, tg_shared_blks,
        split_O, split_MS, p, sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

kernel void kont_msl_flash_gqa_lineage_q8_cow8_d64(
    device const float* Q              [[buffer(0)]],
    device const uchar* slab_bytes     [[buffer(1)]],
    device const int*   page_table     [[buffer(2)]],
    device const uint*  positions      [[buffer(3)]],
    device const uint*  lineage_rows   [[buffer(4)]],
    device const uint*  tg_shared_blks [[buffer(5)]],
    device float*       split_O        [[buffer(6)]],
    device float2*      split_MS       [[buffer(7)]],
    constant RopeScatterParams& p      [[buffer(8)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][68];
    threadgroup float sV[16][68];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_lineage_cow_body<true, 64u, 8u, 68u, 4u, 8u>(
        Q, slab_bytes, page_table, positions, lineage_rows, tg_shared_blks,
        split_O, split_MS, p, sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

kernel void kont_msl_flash_gqa_lineage_q8_cow4_d128(
    device const float* Q              [[buffer(0)]],
    device const uchar* slab_bytes     [[buffer(1)]],
    device const int*   page_table     [[buffer(2)]],
    device const uint*  positions      [[buffer(3)]],
    device const uint*  lineage_rows   [[buffer(4)]],
    device const uint*  tg_shared_blks [[buffer(5)]],
    device float*       split_O        [[buffer(6)]],
    device float2*      split_MS       [[buffer(7)]],
    constant RopeScatterParams& p      [[buffer(8)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][132];
    threadgroup float sV[16][132];
    threadgroup int   sBids[4];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_lineage_cow_body<true, 128u, 16u, 132u, 5u, 4u>(
        Q, slab_bytes, page_table, positions, lineage_rows, tg_shared_blks,
        split_O, split_MS, p, sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

kernel void kont_msl_flash_gqa_lineage_q8_cow4_d64(
    device const float* Q              [[buffer(0)]],
    device const uchar* slab_bytes     [[buffer(1)]],
    device const int*   page_table     [[buffer(2)]],
    device const uint*  positions      [[buffer(3)]],
    device const uint*  lineage_rows   [[buffer(4)]],
    device const uint*  tg_shared_blks [[buffer(5)]],
    device float*       split_O        [[buffer(6)]],
    device float2*      split_MS       [[buffer(7)]],
    constant RopeScatterParams& p      [[buffer(8)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][68];
    threadgroup float sV[16][68];
    threadgroup int   sBids[4];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_lineage_cow_body<true, 64u, 8u, 68u, 4u, 4u>(
        Q, slab_bytes, page_table, positions, lineage_rows, tg_shared_blks,
        split_O, split_MS, p, sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}
)";

#endif /* KONTINUUM_SHADERS_LINEAGE_GQA_H */
