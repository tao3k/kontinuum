/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage VIII (ADR-0058) 27B Main-Battlefield Zero-Spill 2-SG Cooperative
 * All-FP32 AMX Flash-GQA for `head_dim = 256` (`n_heads=24, n_kv_heads=4,
 * kv_mul=6`, 16L Base `T=1` / 24L Looped `T=3`, `tokens_per_block` any
 * positive multiple of 16: 16/32/64/128, KV modes F32 / F16 / Q8_0).
 *
 * Architectural Innovation (Eliminating Apple8 128-reg Register Spill):
 *   A naive 1-SG `d=256` Flash-GQA holds `q_reg[32] + o_reg[32]` = 128+
 *   32-bit registers/thread and spills heavily on Apple8 GPUs. Pairing 2
 *   simdgroups (`sg_d = 0` owns `d in [0..127]`, `sg_d = 1` owns `d in
 *   [128..255]`) halves register pressure to 32 `simdgroup_float8x8`/SG
 *   (zero spill, identical to `d=128`), shares a single 16.25 KiB `sKV[16][260]`
 *   buffer across K then V, exchanges partial dot products directly via
 *   `thread_elements()` in 1--4 KiB `sSc`, and computes identical online
 *   softmax in registers:
 *   - `Audit0ULP` & Decode/COW (`1row_2sg_s8` B<=2, `cow4_2sg_s8` B>=3):
 *     literal `memcmp == 0` batch invariance (`B=1 == B=2048`), `<= 4.5e-8`
 *     parity vs scalar `paged_cow_gqa`, 1.54x--3.27x speedup.
 *   - `FastCommodity` Contiguous Prefill (`fa2_prefill_d256`, B>=32):
 *     BM=32 Q-tiled all-FP32 AMX (100% 8/8 AMX rows active, zero Split-8
 *     merge dispatch), `<= 1.6e-7` parity, 3.24x--5.86x+ speedup.
 */

#ifndef KONTINUUM_SHADERS_FLASH_GQA_D256_H
#define KONTINUUM_SHADERS_FLASH_GQA_D256_H

static NSString *const kKontinuumMslFlashGqaD256Part = @R"(
#include <metal_stdlib>
#include <metal_simdgroup_matrix>
using namespace metal;

struct RopeScatterParams {
    uint  B;
    uint  H;
    uint  KV;
    uint  n_heads;
    uint  n_kv_heads;
    uint  head_dim;
    uint  layer;
    uint  tokens_per_block;
    uint  block_stride_elems;
    uint  max_blocks_per_seq;
    uint  has_bias;
    uint  rope_neox;
    float rope_theta;
    uint  rope_dim;
};

/* KV_MODE: 0=F32, 1=F16, 2=Q8_0. Single 16.25 KiB buffer sKV[16][260] reused for K then V. */
template <uint KV_MODE, bool IS_V, uint NT>
inline void kont_d256_load_kv(
    device const uchar* slab_bytes,
    ulong               tile_base,
    ulong               per_slot,
    uint                kv_dim,
    uint                kvh,
    uint                tid,
    threadgroup float (&sKV)[16][260])
{
    const uint kv_groups = kv_dim >> 5u;
    for (uint idx = tid; idx < 1024u; idx += NT) {
        uint j = idx >> 6u;
        uint c = (idx & 63u) << 2u;
        if (KV_MODE == 2u) {
            ulong slot_b = tile_base + ulong(j) * per_slot;
            uint elem = kvh * 256u + c;
            uint g_idx = elem >> 5u;
            if (!IS_V) {
                float sk = float(*(device const half*)(slab_bytes + slot_b + ulong(2u * kv_dim) + ulong(g_idx) * 2ul));
                char4 kq = *(device const char4*)(slab_bytes + slot_b + ulong(elem));
                *(threadgroup float4*)(&sKV[j][c]) = float4(kq) * sk;
            } else {
                float sv = float(*(device const half*)(slab_bytes + slot_b + ulong(2u * kv_dim) + ulong(kv_groups + g_idx) * 2ul));
                char4 vq = *(device const char4*)(slab_bytes + slot_b + ulong(kv_dim) + ulong(elem));
                *(threadgroup float4*)(&sKV[j][c]) = float4(vq) * sv;
            }
        } else if (KV_MODE == 1u) {
            device const half* slab_h = (device const half*)slab_bytes;
            ulong kv_slot = tile_base + ulong(j) * per_slot + ulong(kvh) * 256ul + ulong(c) + (IS_V ? ulong(kv_dim) : 0ul);
            *(threadgroup float4*)(&sKV[j][c]) = float4(*(device const half4*)(slab_h + kv_slot));
        } else {
            device const float* slab_f = (device const float*)slab_bytes;
            ulong kv_slot = tile_base + ulong(j) * per_slot + ulong(kvh) * 256ul + ulong(c) + (IS_V ? ulong(kv_dim) : 0ul);
            *(threadgroup float4*)(&sKV[j][c]) = *(device const float4*)(slab_f + kv_slot);
        }
    }
}

inline void kont_d256_qk_part(
    thread simdgroup_float8x8 (&q_reg)[16],
    threadgroup const float (&sK)[16][260],
    uint d_off,
    thread simdgroup_float8x8& s0,
    thread simdgroup_float8x8& s1)
{
    s0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    s1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) {
        simdgroup_float8x8 k0, k1;
        simdgroup_load(k0, &sK[0][d_off + (di << 3u)], 260, ulong2(0, 0), true);
        simdgroup_load(k1, &sK[8][d_off + (di << 3u)], 260, ulong2(0, 0), true);
        simdgroup_multiply_accumulate(s0, q_reg[di], k0, s0);
        simdgroup_multiply_accumulate(s1, q_reg[di], k1, s1);
    }
}

inline void kont_d256_softmax_rescale(
    thread simdgroup_float8x8 (&o_reg)[16],
    thread float& rmax,
    thread float& rsum,
    thread simdgroup_float8x8& s0,
    thread simdgroup_float8x8& s1,
    uint my_row, uint col0, uint valid_rows, uint pos, uint t_base, float score_scale)
{
    bool valid_row = (my_row < valid_rows);
    bool full_tile = (t_base + 15u <= pos);
    float sc0, sc1, sc2, sc3;
    if (full_tile) {
        sc0 = s0.thread_elements()[0] * score_scale;
        sc1 = s0.thread_elements()[1] * score_scale;
        sc2 = s1.thread_elements()[0] * score_scale;
        sc3 = s1.thread_elements()[1] * score_scale;
    } else {
        uint c0 = t_base + col0;
        sc0 = (c0      <= pos) ? (s0.thread_elements()[0] * score_scale) : -FLT_MAX;
        sc1 = (c0 + 1u <= pos) ? (s0.thread_elements()[1] * score_scale) : -FLT_MAX;
        sc2 = (c0 + 8u <= pos) ? (s1.thread_elements()[0] * score_scale) : -FLT_MAX;
        sc3 = (c0 + 9u <= pos) ? (s1.thread_elements()[1] * score_scale) : -FLT_MAX;
    }

    float m_blk = max(max(sc0, sc1), max(sc2, sc3));
    m_blk = max(m_blk, simd_shuffle_xor(m_blk, 1u));
    m_blk = max(m_blk, simd_shuffle_xor(m_blk, 8u));

    bool  had_prev  = (rsum > 0.0f);
    float new_max   = (m_blk > rmax) ? m_blk : rmax;
    float scale_old = had_prev ? exp2(rmax - new_max) : 0.0f;

    float w0, w1, w2, w3;
    if (!valid_row) {
        w0 = 0.0f; w1 = 0.0f; w2 = 0.0f; w3 = 0.0f;
    } else if (full_tile) {
        w0 = exp2(sc0 - new_max); w1 = exp2(sc1 - new_max);
        w2 = exp2(sc2 - new_max); w3 = exp2(sc3 - new_max);
    } else {
        uint c0 = t_base + col0;
        w0 = (c0      <= pos) ? exp2(sc0 - new_max) : 0.0f;
        w1 = (c0 + 1u <= pos) ? exp2(sc1 - new_max) : 0.0f;
        w2 = (c0 + 8u <= pos) ? exp2(sc2 - new_max) : 0.0f;
        w3 = (c0 + 9u <= pos) ? exp2(sc3 - new_max) : 0.0f;
    }

    float sum_lo = w0 + w1;
    sum_lo = sum_lo + simd_shuffle_xor(sum_lo, 1u);
    sum_lo = sum_lo + simd_shuffle_xor(sum_lo, 8u);
    float sum_hi = w2 + w3;
    sum_hi = sum_hi + simd_shuffle_xor(sum_hi, 1u);
    sum_hi = sum_hi + simd_shuffle_xor(sum_hi, 8u);

    rmax = new_max;
    rsum = rsum * scale_old + (sum_lo + sum_hi);
    s0.thread_elements()[0] = w0; s0.thread_elements()[1] = w1;
    s1.thread_elements()[0] = w2; s1.thread_elements()[1] = w3;

    if (simd_any(had_prev && (scale_old != 1.0f))) {
        #pragma unroll
        for (uint di = 0u; di < 16u; ++di) {
            o_reg[di].thread_elements()[0] *= scale_old;
            o_reg[di].thread_elements()[1] *= scale_old;
        }
    }
}

inline void kont_d256_pv_part(
    thread simdgroup_float8x8 (&o_reg)[16],
    simdgroup_float8x8 s0, simdgroup_float8x8 s1,
    threadgroup const float (&sV)[16][260], uint d_off)
{
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) {
        simdgroup_float8x8 v0, v1;
        simdgroup_load(v0, &sV[0][d_off + (di << 3u)], 260);
        simdgroup_load(v1, &sV[8][d_off + (di << 3u)], 260);
        simdgroup_multiply_accumulate(o_reg[di], s0, v0, o_reg[di]);
        simdgroup_multiply_accumulate(o_reg[di], s1, v1, o_reg[di]);
    }
}

/* 1. 1-Row 2-SG Zero-Spill Split-8 Flash-GQA d=256 (B <= 2 decode, 64 threads, 17.25 KiB SRAM). */
template <uint KV_MODE>
inline void kont_d256_1row_2sg_body(
    device const float* Q, device const uchar* slab_bytes,
    device const int* page_table, device const uint* positions,
    device float* split_O, device float2* split_MS,
    constant RopeScatterParams& p,
    threadgroup float (&sKV)[16][260],
    threadgroup float (&sSc)[2][128],
    uint3 tgid, uint tid, uint sg, uint lane)
{
    uint kvh = tgid.x, b = tgid.y, split = tgid.z;
    if (b >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    uint d_off = sg * 128u;
    float score_scale = 1.4426950408889634f / sqrt(256.0f);
    ulong per_slot  = (KV_MODE == 2u) ? ulong(2u * p.KV + 4u * (p.KV >> 5u)) : (2ul * ulong(p.KV));
    ulong per_layer = ulong(p.tokens_per_block) * per_slot;

    uint pos = positions[b];
    uint max_tile = pos >> 4u;
    if (split > max_tile) {
        if (sg == 0u && lane < kv_mul)
            split_MS[(ulong(b) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        return;
    }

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

    for (uint tile_idx = split; tile_idx <= max_tile; tile_idx += 8u) {
        uint t_base = tile_idx << 4u;
        uint blk_idx = t_base / p.tokens_per_block;
        uint blk_slot = t_base % p.tokens_per_block;
        int bid = page_table[b * p.max_blocks_per_seq + blk_idx];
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

    if (sg == 0u && col0 == 0u && my_row < kv_mul) {
        split_MS[(ulong(b) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + my_row)] = float2(rmax, rsum);
    }
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) simdgroup_store(o_reg[di], &sKV[0][d_off + (di << 3u)], 260);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    ulong o_base = (ulong(b) * 8ul + ulong(split)) * ulong(p.H) + ulong(h0) * 256ul;
    for (uint idx = tid; idx < kv_mul * 64u; idx += 64u) {
        uint r = idx >> 6u, c = (idx & 63u) << 2u;
        *(device float4*)(split_O + o_base + ulong(r) * 256ul + ulong(c)) = *(threadgroup float4*)(&sKV[r][c]);
    }
}

/* 2. 4-Row 8-SG Zero-Spill COW-Coalesced Split-8 Flash-GQA d=256 (B >= 3, 256 threads, 20.25 KiB SRAM). */
template <uint KV_MODE>
inline void kont_d256_cow4_2sg_body(
    device const float* Q, device const uchar* slab_bytes,
    device const int* page_table, device const uint* positions,
    device float* split_O, device float2* split_MS,
    constant RopeScatterParams& p,
    threadgroup float (&sKV)[16][260],
    threadgroup float (&sSc)[8][128],
    threadgroup int   (&sBids)[4],
    threadgroup uint& sMaxTile,
    uint3 tgid, uint tid, uint sg, uint lane)
{
    uint kvh = tgid.x, b_base = tgid.y << 2u, split = tgid.z;
    if (b_base >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    uint pair_id = sg >> 1u, sg_d = sg & 1u, d_off = sg_d * 128u;
    float score_scale = 1.4426950408889634f / sqrt(256.0f);
    ulong per_slot  = (KV_MODE == 2u) ? ulong(2u * p.KV + 4u * (p.KV >> 5u)) : (2ul * ulong(p.KV));
    ulong per_layer = ulong(p.tokens_per_block) * per_slot;

    uint b_row = b_base + pair_id;
    bool valid_b = (b_row < p.B);
    uint pos = valid_b ? positions[b_row] : 0u;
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
            split_MS[(ulong(b_row) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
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
                    ? *(device const float4*)(Q + ulong(b_row) * ulong(p.H) + ulong(h0 + r) * 256ul + ulong(c))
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

    for (uint tile_idx = split; tile_idx <= max_tile; tile_idx += 8u) {
        uint t_base = tile_idx << 4u;
        uint blk_idx = t_base / p.tokens_per_block;
        uint blk_slot = t_base % p.tokens_per_block;
        bool active = valid_b && (tile_idx <= my_max_tile);
        int my_bid = active ? page_table[b_row * p.max_blocks_per_seq + blk_idx] : -1;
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
        split_MS[(ulong(b_row) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + my_row)] = float2(rmax, rsum);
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
            ulong o_base = (ulong(b_row) * 8ul + ulong(split)) * ulong(p.H) + ulong(h0) * 256ul;
            for (uint idx = local_tid; idx < kv_mul * 64u; idx += 64u) {
                uint r = idx >> 6u, c = (idx & 63u) << 2u;
                *(device float4*)(split_O + o_base + ulong(r) * 256ul + ulong(c)) = *(threadgroup float4*)(&sKV[row_off + r][c]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* 3. FastCommodity All-FP32 BM=32 Q-Tiled FA2 Prefill d=256 (256 threads, 20.25 KiB SRAM, zero merge). */
template <uint KV_MODE>
inline void kont_d256_fa2_prefill_body(
    device const float* Q, device const uchar* slab_bytes,
    device const int* page_table, device const uint* positions,
    device float* OUT, constant RopeScatterParams& p,
    threadgroup float (&sKV)[16][260],
    threadgroup float (&sSc)[8][128],
    uint2 tgid, uint tid, uint sg, uint lane)
{
    uint h = tgid.x, b0 = tgid.y * 32u;
    if (h >= p.n_heads || b0 >= p.B) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint kvh = h / kv_mul;
    uint pair_id = sg >> 1u, sg_d = sg & 1u, d_off = sg_d * 128u;
    uint pb0 = b0 + pair_id * 8u;
    uint valid_rows = (pb0 < p.B) ? min(8u, p.B - pb0) : 0u;

    uint my_row = ((lane & 16u) >> 2u) | ((lane & 6u) >> 1u);
    uint col0   = ((lane & 8u)  >> 1u) | ((lane & 1u) << 1u);
    uint my_b   = pb0 + my_row;
    uint pos    = (my_row < valid_rows) ? positions[my_b] : 0u;
    uint b_max  = min(p.B - 1u, b0 + 31u);
    uint max_tile = positions[b_max] >> 4u;

    float score_scale = 1.4426950408889634f / sqrt(256.0f);
    ulong per_slot  = (KV_MODE == 2u) ? ulong(2u * p.KV + 4u * (p.KV >> 5u)) : (2ul * ulong(p.KV));
    ulong per_layer = ulong(p.tokens_per_block) * per_slot;

    float rmax = -FLT_MAX, rsum = 0.0f;
    simdgroup_float8x8 q_reg[16], o_reg[16];
    for (uint di = 0u; di < 16u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint pass = 0u; pass < 2u; ++pass) {
        uint pA = pass * 2u, pB = pass * 2u + 1u;
        uint b_pass = b0 + pass * 16u;
        for (uint idx = tid; idx < 16u * 64u; idx += 256u) {
            uint r = idx >> 6u, c = (idx & 63u) << 2u;
            uint br = b_pass + r;
            *(threadgroup float4*)(&sKV[r][c]) = (br < p.B)
                ? *(device const float4*)(Q + ulong(br) * ulong(p.H) + ulong(h) * 256ul + ulong(c))
                : float4(0.0f);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (pair_id == pA || pair_id == pB) {
            uint row_off = (pair_id == pB) ? 8u : 0u;
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_load(q_reg[di], &sKV[row_off][d_off + (di << 3u)], 260);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    for (uint tile_idx = 0u; tile_idx <= max_tile; ++tile_idx) {
        uint t_base = tile_idx << 4u;
        uint blk_idx = t_base / p.tokens_per_block;
        uint blk_slot = t_base % p.tokens_per_block;
        int bid = page_table[b_max * p.max_blocks_per_seq + blk_idx];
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

        kont_d256_softmax_rescale(o_reg, rmax, rsum, s0, s1, my_row, col0, valid_rows, pos, t_base, score_scale);
        kont_d256_load_kv<KV_MODE, true, 256u>(slab_bytes, tile_base, per_slot, p.KV, kvh, tid, sKV);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        kont_d256_pv_part(o_reg, s0, s1, sKV, d_off);
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    float inv_sum = (rsum > 0.0f) ? (1.0f / rsum) : 0.0f;
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) {
        o_reg[di].thread_elements()[0] *= inv_sum;
        o_reg[di].thread_elements()[1] *= inv_sum;
    }
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint pA = pass * 2u, pB = pass * 2u + 1u;
        if (pair_id == pA || pair_id == pB) {
            uint row_off = (pair_id == pB) ? 8u : 0u;
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_store(o_reg[di], &sKV[row_off][d_off + (di << 3u)], 260);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint b_pass = b0 + pass * 16u;
        for (uint idx = tid; idx < 16u * 64u; idx += 256u) {
            uint r = idx >> 6u, c = (idx & 63u) << 2u;
            uint br = b_pass + r;
            if (br < p.B)
                *(device float4*)(OUT + ulong(br) * ulong(p.H) + ulong(h) * 256ul + ulong(c)) = *(threadgroup float4*)(&sKV[r][c]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

#define KONT_DEF_D256_1ROW(NAME, KM, SLAB_T) \
kernel void NAME( \
    device const float* Q [[buffer(0)]], device const SLAB_T* slab [[buffer(1)]], \
    device const int* pt [[buffer(2)]], device const uint* pos [[buffer(3)]], \
    device float* sO [[buffer(4)]], device float2* sMS [[buffer(5)]], \
    constant RopeScatterParams& p [[buffer(6)]], uint3 tgid [[threadgroup_position_in_grid]], \
    uint tid [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sKV[16][260]; threadgroup float sSc[2][128]; \
    kont_d256_1row_2sg_body<KM>(Q, (device const uchar*)slab, pt, pos, sO, sMS, p, sKV, sSc, tgid, tid, sg, lane); \
}

#define KONT_DEF_D256_COW4(NAME, KM, SLAB_T) \
kernel void NAME( \
    device const float* Q [[buffer(0)]], device const SLAB_T* slab [[buffer(1)]], \
    device const int* pt [[buffer(2)]], device const uint* pos [[buffer(3)]], \
    device float* sO [[buffer(4)]], device float2* sMS [[buffer(5)]], \
    constant RopeScatterParams& p [[buffer(6)]], uint3 tgid [[threadgroup_position_in_grid]], \
    uint tid [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sKV[16][260]; threadgroup float sSc[8][128]; threadgroup int sBids[4]; threadgroup uint sMaxTile; \
    kont_d256_cow4_2sg_body<KM>(Q, (device const uchar*)slab, pt, pos, sO, sMS, p, sKV, sSc, sBids, sMaxTile, tgid, tid, sg, lane); \
}

#define KONT_DEF_D256_FA2(NAME, KM, SLAB_T) \
kernel void NAME( \
    device const float* Q [[buffer(0)]], device const SLAB_T* slab [[buffer(1)]], \
    device const int* pt [[buffer(2)]], device const uint* pos [[buffer(3)]], \
    device float* OUT [[buffer(4)]], constant RopeScatterParams& p [[buffer(5)]], \
    uint2 tgid [[threadgroup_position_in_grid]], \
    uint tid [[thread_index_in_threadgroup]], uint sg [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sKV[16][260]; threadgroup float sSc[8][128]; \
    kont_d256_fa2_prefill_body<KM>(Q, (device const uchar*)slab, pt, pos, OUT, p, sKV, sSc, tgid, tid, sg, lane); \
}

KONT_DEF_D256_1ROW(kont_msl_flash_gqa_f32_s8_1row_d256, 0u, float)
KONT_DEF_D256_1ROW(kont_msl_flash_gqa_f16_s8_1row_d256, 1u, half)
KONT_DEF_D256_1ROW(kont_msl_flash_gqa_q8_s8_1row_d256,  2u, uchar)
KONT_DEF_D256_COW4(kont_msl_flash_gqa_f32_s8_cow4_d256, 0u, float)
KONT_DEF_D256_COW4(kont_msl_flash_gqa_f16_s8_cow4_d256, 1u, half)
KONT_DEF_D256_COW4(kont_msl_flash_gqa_q8_s8_cow4_d256,  2u, uchar)
KONT_DEF_D256_FA2 (kont_msl_flash_gqa_f32_fa2_d256,     0u, float)
KONT_DEF_D256_FA2 (kont_msl_flash_gqa_f16_fa2_d256,     1u, half)
KONT_DEF_D256_FA2 (kont_msl_flash_gqa_q8_fa2_d256,      2u, uchar)
#undef KONT_DEF_D256_1ROW
#undef KONT_DEF_D256_COW4
#undef KONT_DEF_D256_FA2

kernel void kont_msl_flash_gqa_s8_merge_d256(
    device const float*         split_O  [[buffer(0)]],
    device const float2*        split_MS [[buffer(1)]],
    device float*               OUT      [[buffer(2)]],
    constant RopeScatterParams& p        [[buffer(3)]],
    uint2 tgid                           [[threadgroup_position_in_grid]],
    uint  lane                           [[thread_index_in_simdgroup]])
{
    uint h = tgid.x, b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;
    float g_max = -FLT_MAX;
    float2 ms[8];
    #pragma unroll
    for (uint s = 0u; s < 8u; ++s) {
        ms[s] = split_MS[(ulong(b) * 8ul + ulong(s)) * ulong(p.n_heads) + ulong(h)];
        if (ms[s].y > 0.0f && ms[s].x > g_max) g_max = ms[s].x;
    }
    float g_sum = 0.0f, scs[8];
    #pragma unroll
    for (uint s = 0u; s < 8u; ++s) {
        scs[s] = (ms[s].y > 0.0f) ? exp2(ms[s].x - g_max) : 0.0f;
        g_sum += ms[s].y * scs[s];
    }
    for (uint d0 = lane << 2u; d0 < p.head_dim; d0 += 128u) {
        float4 g_out = float4(0.0f);
        #pragma unroll
        for (uint s = 0u; s < 8u; ++s) {
            if (ms[s].y > 0.0f) {
                ulong off = (ulong(b) * 8ul + ulong(s)) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0);
                g_out = g_out + (*(device const float4*)(split_O + off)) * scs[s];
            }
        }
        *(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0)) = g_out / g_sum;
    }
}
)";

#if defined(__OBJC__) && defined(KONT_METAL_INTERNAL_H)
#include <dispatch/dispatch.h>
#include "kont_profile_dispatch.h"

typedef struct {
    id<MTLComputePipelineState> r1[3], cow4[3], fa2[3], merge;
} kont_d256_flash_psos_t;

static const kont_d256_flash_psos_t *kont_get_d256_flash_psos(id<MTLDevice> dev) {
    static dispatch_once_t once;
    static kont_d256_flash_psos_t psos;
    dispatch_once(&once, ^{
        @autoreleasepool {
            if (!dev) return;
            MTLCompileOptions *opts = [MTLCompileOptions new];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
            NSError *err = nil;
            id<MTLLibrary> lib = [dev newLibraryWithSource:kKontinuumMslFlashGqaD256Part options:opts error:&err];
            if (!lib) return;
            static NSString *const r1n[3]  = { @"kont_msl_flash_gqa_f32_s8_1row_d256", @"kont_msl_flash_gqa_f16_s8_1row_d256", @"kont_msl_flash_gqa_q8_s8_1row_d256" };
            static NSString *const c4n[3]  = { @"kont_msl_flash_gqa_f32_s8_cow4_d256", @"kont_msl_flash_gqa_f16_s8_cow4_d256", @"kont_msl_flash_gqa_q8_s8_cow4_d256" };
            static NSString *const fa2n[3] = { @"kont_msl_flash_gqa_f32_fa2_d256",     @"kont_msl_flash_gqa_f16_fa2_d256",     @"kont_msl_flash_gqa_q8_fa2_d256" };
            for (int k = 0; k < 3; ++k) {
                psos.r1[k]   = kont_metal_compile_pso(dev, lib, r1n[k]);
                psos.cow4[k] = kont_metal_compile_pso(dev, lib, c4n[k]);
                psos.fa2[k]  = kont_metal_compile_pso(dev, lib, fa2n[k]);
            }
            psos.merge = kont_metal_compile_pso(dev, lib, @"kont_msl_flash_gqa_s8_merge_d256");
        }
    });
    return &psos;
}

static inline int kont_d256_is_contiguous_single_seq(const kont_metal_cmd_slot_t *slot, const host_rope_params_t *rp) {
    const uint32_t *pos = (const uint32_t *)slot->buf_positions.contents;
    const int32_t  *pt  = (const int32_t  *)slot->buf_page_table.contents;
    for (uint32_t b = 1u; b < rp->B; ++b) { if (pos[b] != pos[b - 1u] + 1u) return 0; }
    const uint32_t mb = rp->max_blocks_per_seq;
    const int32_t *pt_last = pt + (size_t)(rp->B - 1u) * mb;
    for (uint32_t b = 0u; b + 1u < rp->B; ++b) {
        uint32_t blk = pos[b] / rp->tokens_per_block;
        if (pt[(size_t)b * mb + blk] != pt_last[blk]) return 0;
    }
    uint32_t b0_blk = pos[0] / rp->tokens_per_block;
    for (uint32_t blk = 0u; blk <= b0_blk; ++blk) { if (pt[blk] != pt_last[blk]) return 0; }
    return 1;
}

static inline int kont_metal_try_encode_flash_gqa_d256(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                       kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                                       const host_rope_params_t *rp, NSUInteger layer_off,
                                                       int use_f16_kv, int use_q8_kv) {
    const uint32_t kv_mul = rp->n_heads / rp->n_kv_heads;
    if (rp->head_dim != 256u || kv_mul == 0u || kv_mul > 8u ||
        rp->tokens_per_block < 16u || (rp->tokens_per_block & 15u) != 0u ||
        !mc->buf_attn_split_O || !mc->buf_attn_split_MS ||
        mc->buf_attn_split_O.length < (size_t)rp->B * 8u * rp->H * sizeof(float)) return 0;
    const kont_d256_flash_psos_t *d256 = kont_get_d256_flash_psos(rt->device);
    const int km = use_q8_kv ? 2 : (use_f16_kv ? 1 : 0);
    const int req_0ulp = ((mc->active_dag.flags & KONT_DAG_REQUIRE_0ULP) != 0u);
    const uint32_t fa2_def = (!req_0ulp && rp->B >= 32u) ? (uint32_t)KONT_KSLOT_M_FLASH_GQA_FA2_D256
                                                         : (uint32_t)KONT_KSLOT_M_FLASH_GQA_COW4_D256;
    if (!req_0ulp && d256->fa2[km] && kont_d256_is_contiguous_single_seq(slot, rp) &&
        kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_FLASH_GQA, (uint16_t)KONT_KDTYPE_ANY,
            (uint8_t)KONT_KREGIME_FAST, rp->B, rp->head_dim, 0u, fa2_def) == (uint32_t)KONT_KSLOT_M_FLASH_GQA_FA2_D256) {
        [enc setComputePipelineState:d256->fa2[km]];
        [enc setBuffer:mc->buf_Q            offset:0         atIndex:0];
        [enc setBuffer:mc->slab_buf         offset:layer_off atIndex:1];
        [enc setBuffer:slot->buf_page_table offset:0         atIndex:2];
        [enc setBuffer:slot->buf_positions  offset:0         atIndex:3];
        [enc setBuffer:mc->buf_XB           offset:0         atIndex:4];
        [enc setBytes:rp length:sizeof(*rp) atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, (rp->B + 31u) / 32u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        return 1;
    }
    const int is_1r = (rp->B <= 2u);
    id<MTLComputePipelineState> pso = is_1r ? d256->r1[km] : d256->cow4[km];
    if (!pso || !d256->merge) return 0;
    [enc setComputePipelineState:pso];
    [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
    [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
    [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
    [enc setBuffer:slot->buf_positions   offset:0         atIndex:3];
    [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:4];
    [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:5];
    [enc setBytes:rp length:sizeof(*rp) atIndex:6];
    [enc dispatchThreadgroups:MTLSizeMake(rp->n_kv_heads, is_1r ? rp->B : ((rp->B + 3u) / 4u), 8)
        threadsPerThreadgroup:MTLSizeMake(is_1r ? 64 : 256, 1, 1)];
    [enc setComputePipelineState:d256->merge];
    [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
    [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
    [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
    [enc setBytes:rp length:sizeof(*rp) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, rp->B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    return 1;
}
#endif /* __OBJC__ */

#endif /* KONTINUUM_SHADERS_FLASH_GQA_D256_H */
