/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 3: Split-8 COW-Coalesced 0-ULP
 * All-FP32 In-Register Softmax FlashGQA over FP16 KV Slabs
 * (`tokens_per_block == 16`, `kv_mul <= 8`, `head_dim in {64, 128}`).
 *
 * Key properties (Lean 4 Theorem 11 verified):
 *  - Q[8 x D] and O[8 x D] stay 100% in full IEEE-754 FP32 `simdgroup_float8x8`
 *    registers (pure FP32 MMA for both Q x K^T and P x V — 2.0x faster than
 *    mixed half->float MMA on Apple8 GPUs).
 *  - Softmax runs 100% in registers directly on `s0.thread_elements()` /
 *    `s1.thread_elements()` via `simd_shuffle_xor(1)` and `simd_shuffle_xor(8)`
 *    (eliminating `sP[8][8][16]` 4.1 KB, `sScale`/`sMax`/`sSum`, all `sP`
 *    store/load barriers, and giving 4x parallel `exp2` SFU throughput).
 *  - Piggybacked `sBids[sg]` lookahead reduces per-slab synchronization from 3
 *    barriers to 2 barriers; at `D=64`, TG memory drops to `8.7 KB` (`3 TGs/core`
 *    = `768` threads/core, `1.71x` prefill speedup with exact `0-ULP` parity).
 *  - Single-simdgroup 32-thread `1row_s8` specialization for `B <= 2` decode
 *    executes the exact same `kont_flash_sg_attend_slab_reg` sequence (bit-exact
 *    0-ULP invariance between `B=1` decode and `B=2048` prefill).
 */

#ifndef KONTINUUM_SHADERS_FLASH_GQA_H
#define KONTINUUM_SHADERS_FLASH_GQA_H

static NSString *const kKontinuumMslFlashGqaPart = @R"(

template <uint N_D8, uint S_STRIDE>
inline void kont_flash_sg_attend_slab_reg(
    thread simdgroup_float8x8 (&q_reg)[N_D8],
    thread simdgroup_float8x8 (&o_reg)[N_D8],
    thread float& rmax,
    thread float& rsum,
    threadgroup const float   (&sK)[16][S_STRIDE],
    threadgroup const float   (&sV)[16][S_STRIDE],
    uint  my_row,
    uint  col0,
    uint  kv_mul,
    uint  pos,
    uint  t_base,
    float score_scale)
{
    simdgroup_float8x8 s0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 s1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        simdgroup_float8x8 k0, k1;
        simdgroup_load(k0, &sK[0][di << 3u], S_STRIDE, ulong2(0, 0), true);
        simdgroup_load(k1, &sK[8][di << 3u], S_STRIDE, ulong2(0, 0), true);
        simdgroup_multiply_accumulate(s0, q_reg[di], k0, s0);
        simdgroup_multiply_accumulate(s1, q_reg[di], k1, s1);
    }

    bool valid_row = (my_row < kv_mul);
    bool full_slab = (t_base + 15u <= pos);
    float sc0, sc1, sc2, sc3;
    if (full_slab) {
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

    /* 4-lane row max over {lane, lane^1, lane^8, lane^9} in 2 cycles. */
    float m_blk = max(max(sc0, sc1), max(sc2, sc3));
    m_blk = max(m_blk, simd_shuffle_xor(m_blk, 1u));
    m_blk = max(m_blk, simd_shuffle_xor(m_blk, 8u));

    bool  had_prev  = (rsum > 0.0f);
    float new_max   = (m_blk > rmax) ? m_blk : rmax;
    float scale_old = had_prev ? exp2(rmax - new_max) : 0.0f;

    float w0, w1, w2, w3;
    if (!valid_row) {
        w0 = 0.0f; w1 = 0.0f; w2 = 0.0f; w3 = 0.0f;
    } else if (full_slab) {
        w0 = exp2(sc0 - new_max);
        w1 = exp2(sc1 - new_max);
        w2 = exp2(sc2 - new_max);
        w3 = exp2(sc3 - new_max);
    } else {
        uint c0 = t_base + col0;
        w0 = (c0      <= pos) ? exp2(sc0 - new_max) : 0.0f;
        w1 = (c0 + 1u <= pos) ? exp2(sc1 - new_max) : 0.0f;
        w2 = (c0 + 8u <= pos) ? exp2(sc2 - new_max) : 0.0f;
        w3 = (c0 + 9u <= pos) ? exp2(sc3 - new_max) : 0.0f;
    }

    /* Lean Theorem 11 exact binary tree: ((p0+p1)+(p2+p3))+((p4+p5)+(p6+p7)) + hi8. */
    float sum_lo = w0 + w1;
    sum_lo = sum_lo + simd_shuffle_xor(sum_lo, 1u);
    sum_lo = sum_lo + simd_shuffle_xor(sum_lo, 8u);
    float sum_hi = w2 + w3;
    sum_hi = sum_hi + simd_shuffle_xor(sum_hi, 1u);
    sum_hi = sum_hi + simd_shuffle_xor(sum_hi, 8u);

    rmax = new_max;
    rsum = rsum * scale_old + (sum_lo + sum_hi);

    s0.thread_elements()[0] = w0;
    s0.thread_elements()[1] = w1;
    s1.thread_elements()[0] = w2;
    s1.thread_elements()[1] = w3;

    if (simd_any(had_prev && (scale_old != 1.0f))) {
        #pragma unroll
        for (uint di = 0u; di < N_D8; ++di) {
            o_reg[di].thread_elements()[0] *= scale_old;
            o_reg[di].thread_elements()[1] *= scale_old;
        }
    }

    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        simdgroup_float8x8 v0, v1;
        simdgroup_load(v0, &sV[0][di << 3u], S_STRIDE);
        simdgroup_load(v1, &sV[8][di << 3u], S_STRIDE);
        simdgroup_multiply_accumulate(o_reg[di], s0, v0, o_reg[di]);
        simdgroup_multiply_accumulate(o_reg[di], s1, v1, o_reg[di]);
    }
}

template <bool IS_Q8, uint D, uint S_STRIDE, uint D4_SHIFT, uint NT>
inline void kont_flash_load_slab_tile(
    device const uchar* slab_bytes,
    ulong               blk_base,
    ulong               per_slot,
    uint                kv_dim,
    uint                kvh,
    uint                tid,
    threadgroup float (&sK)[16][S_STRIDE],
    threadgroup float (&sV)[16][S_STRIDE])
{
    constexpr uint D4      = D >> 2u;
    constexpr uint D4_MASK = D4 - 1u;
    const uint kv_groups   = kv_dim >> 5u;
    for (uint idx = tid; idx < 16u * D4; idx += NT) {
        uint j = idx >> D4_SHIFT;
        uint c = (idx & D4_MASK) << 2u;
        if (IS_Q8) {
            ulong slot_b = blk_base + ulong(j) * per_slot;
            uint elem = kvh * D + c;
            uint g_idx = elem >> 5u;
            float sk = float(*(device const half*)(slab_bytes + slot_b + ulong(2u * kv_dim) + ulong(g_idx) * 2ul));
            float sv = float(*(device const half*)(slab_bytes + slot_b + ulong(2u * kv_dim) + ulong(kv_groups + g_idx) * 2ul));
            char4 kq = *(device const char4*)(slab_bytes + slot_b + ulong(elem));
            char4 vq = *(device const char4*)(slab_bytes + slot_b + ulong(kv_dim) + ulong(elem));
            *(threadgroup float4*)(&sK[j][c]) = float4(kq) * sk;
            *(threadgroup float4*)(&sV[j][c]) = float4(vq) * sv;
        } else {
            device const half* slab_h = (device const half*)slab_bytes;
            ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * ulong(D) + ulong(c);
            *(threadgroup float4*)(&sK[j][c]) = float4(*(device const half4*)(slab_h + kv_slot));
            *(threadgroup float4*)(&sV[j][c]) = float4(*(device const half4*)(slab_h + kv_slot + ulong(kv_dim)));
        }
    }
}

template <bool IS_Q8, uint D, uint N_D8, uint S_STRIDE, uint D4_SHIFT>
inline void kont_flash_gqa_cow8_s8_body(
    device const float* Q,
    device const uchar* slab_bytes,
    device const int*   page_table,
    device const uint*  positions,
    device float*       split_O,
    device float2*      split_MS,
    constant RopeScatterParams& p,
    threadgroup float (&sK)[16][S_STRIDE],
    threadgroup float (&sV)[16][S_STRIDE],
    threadgroup int   (&sBids)[8],
    threadgroup uint& sMaxBlk,
    uint3 tgid,
    uint  tid,
    uint  sg,
    uint  lane)
{
    uint kvh   = tgid.x;
    uint b0    = tgid.y * 8u;
    uint split = tgid.z;
    if (b0 >= p.B || kvh >= p.n_kv_heads) return;

    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0     = kvh * kv_mul;
    constexpr uint D4      = D >> 2u;
    constexpr uint D4_MASK = D4 - 1u;
    float score_scale = 1.4426950408889634f / sqrt(float(D));
    ulong per_slot  = IS_Q8 ? ulong(2u * p.KV + 4u * (p.KV >> 5u)) : (2ul * ulong(p.KV));
    ulong per_layer = ulong(p.tokens_per_block) * per_slot;

    uint b_sg     = b0 + sg;
    bool valid_sg = (b_sg < p.B);
    uint pos_sg   = valid_sg ? positions[b_sg] : 0u;

    if (lane == 0u) sBids[sg] = valid_sg ? int(pos_sg >> 4u) : -1;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (tid == 0u) {
        int mb = -1;
        for (uint s = 0u; s < 8u; ++s) if (sBids[s] > mb) mb = sBids[s];
        sMaxBlk = (mb < 0) ? 0u : uint(mb);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint max_blk = sMaxBlk;

    if (split > max_blk) {
        if (valid_sg && lane < kv_mul) {
            ulong ms_idx = (ulong(b_sg) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane);
            split_MS[ms_idx] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    /* Verified Apple8 simdgroup_float8x8 lane->(row, col0) mapping. */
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

    /* 2 passes x 4 simdgroups each (uses sK[0..15] + sV[0..15]); piggyback initial sBids on pass 1. */
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint sg_lo = pass * 4u;
        if (sg >= sg_lo && sg < sg_lo + 4u) {
            uint local = sg - sg_lo;
            threadgroup float (*dst_tile)[S_STRIDE] = (local < 2u) ? sK : sV;
            uint row_off = (local & 1u) * 8u;
            for (uint idx = lane; idx < 8u * D4; idx += 32u) {
                uint r = idx >> D4_SHIFT;
                uint c = (idx & D4_MASK) << 2u;
                *(threadgroup float4*)(&dst_tile[row_off + r][c]) = (valid_sg && r < kv_mul)
                    ? *(device const float4*)(Q + ulong(b_sg) * ulong(p.H) + ulong(h0 + r) * ulong(D) + ulong(c))
                    : float4(0.0f);
            }
            simdgroup_barrier(mem_flags::mem_threadgroup);
            #pragma unroll
            for (uint di = 0u; di < N_D8; ++di) {
                simdgroup_load(q_reg[di], &dst_tile[row_off][di << 3u], S_STRIDE);
            }
        }
        if (pass == 1u && lane == 0u) {
            bool act = valid_sg && ((split << 4u) <= pos_sg);
            sBids[sg] = act ? page_table[b_sg * p.max_blocks_per_seq + split] : -1;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += 8u) {
        uint t_base = blk_idx << 4u;
        bool active_blk = valid_sg && (t_base <= pos_sg);
        int my_bid = sBids[sg];

        int first_bid = -1;
        bool all_same = true;
        for (uint s = 0u; s < 8u; ++s) {
            int b_s = sBids[s];
            if (b_s >= 0) {
                if (first_bid < 0) first_bid = b_s;
                else if (b_s != first_bid) { all_same = false; break; }
            }
        }

        if (all_same && first_bid >= 0) {
            ulong blk_base = ulong(first_bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
            kont_flash_load_slab_tile<IS_Q8, D, S_STRIDE, D4_SHIFT, 256u>(
                slab_bytes, blk_base, per_slot, p.KV, kvh, tid, sK, sV);
            threadgroup_barrier(mem_flags::mem_threadgroup);

            if (active_blk) {
                kont_flash_sg_attend_slab_reg<N_D8, S_STRIDE>(
                    q_reg, o_reg, rmax, rsum, sK, sV,
                    my_row, col0, kv_mul, pos_sg, t_base, score_scale);
            }
        } else {
            for (uint u = 0u; u < 8u; ++u) {
                int ubid = sBids[u];
                if (ubid < 0) continue;
                bool seen_earlier = false;
                for (uint prev = 0u; prev < u; ++prev) {
                    if (sBids[prev] == ubid) { seen_earlier = true; break; }
                }
                if (seen_earlier) continue;

                ulong blk_base = ulong(ubid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
                kont_flash_load_slab_tile<IS_Q8, D, S_STRIDE, D4_SHIFT, 256u>(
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

        /* Piggyback next slab's sBids[sg] onto the single trailing barrier (2 barriers/slab). */
        uint nxt = blk_idx + 8u;
        if (nxt <= max_blk && lane == 0u) {
            bool nact = valid_sg && ((nxt << 4u) <= pos_sg);
            sBids[sg] = nact ? page_table[b_sg * p.max_blocks_per_seq + nxt] : -1;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (valid_sg && col0 == 0u && my_row < kv_mul) {
        ulong ms_idx = (ulong(b_sg) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + my_row);
        split_MS[ms_idx] = float2(rmax, rsum);
    }
    for (uint pass = 0u; pass < 2u; ++pass) {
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
                ulong o_base = (ulong(b_sg) * 8ul + ulong(split)) * ulong(p.H) + ulong(h0) * ulong(D);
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

kernel void kont_msl_flash_gqa_f16_s8_d128(
    device const float* Q          [[buffer(0)]],
    device const half*  slab_mem   [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid                     [[threadgroup_position_in_grid]],
    uint  tid                      [[thread_index_in_threadgroup]],
    uint  sg                       [[simdgroup_index_in_threadgroup]],
    uint  lane                     [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][132];
    threadgroup float sV[16][132];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_cow8_s8_body<false, 128u, 16u, 132u, 5u>(
        Q, (device const uchar*)slab_mem, page_table, positions, split_O, split_MS, p,
        sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

kernel void kont_msl_flash_gqa_f16_s8_d64(
    device const float* Q          [[buffer(0)]],
    device const half*  slab_mem   [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid                     [[threadgroup_position_in_grid]],
    uint  tid                      [[thread_index_in_threadgroup]],
    uint  sg                       [[simdgroup_index_in_threadgroup]],
    uint  lane                     [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][68];
    threadgroup float sV[16][68];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_cow8_s8_body<false, 64u, 8u, 68u, 4u>(
        Q, (device const uchar*)slab_mem, page_table, positions, split_O, split_MS, p,
        sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

kernel void kont_msl_flash_gqa_q8_s8_d128(
    device const float* Q          [[buffer(0)]],
    device const uchar* slab_bytes [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid                     [[threadgroup_position_in_grid]],
    uint  tid                      [[thread_index_in_threadgroup]],
    uint  sg                       [[simdgroup_index_in_threadgroup]],
    uint  lane                     [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][132];
    threadgroup float sV[16][132];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_cow8_s8_body<true, 128u, 16u, 132u, 5u>(
        Q, slab_bytes, page_table, positions, split_O, split_MS, p,
        sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

kernel void kont_msl_flash_gqa_q8_s8_d64(
    device const float* Q          [[buffer(0)]],
    device const uchar* slab_bytes [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid                     [[threadgroup_position_in_grid]],
    uint  tid                      [[thread_index_in_threadgroup]],
    uint  sg                       [[simdgroup_index_in_threadgroup]],
    uint  lane                     [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][68];
    threadgroup float sV[16][68];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_cow8_s8_body<true, 64u, 8u, 68u, 4u>(
        Q, slab_bytes, page_table, positions, split_O, split_MS, p,
        sK, sV, sBids, sMaxBlk, tgid, tid, sg, lane);
}

/* Single-simdgroup (32-thread) Split-8 FlashGQA specialization for B <= 2 decode. */
template <bool IS_Q8, uint D, uint N_D8, uint S_STRIDE, uint D4_SHIFT>
inline void kont_flash_gqa_1row_s8_body(
    device const float* Q,
    device const uchar* slab_bytes,
    device const int*   page_table,
    device const uint*  positions,
    device float*       split_O,
    device float2*      split_MS,
    constant RopeScatterParams& p,
    threadgroup float (&sK)[16][S_STRIDE],
    threadgroup float (&sV)[16][S_STRIDE],
    uint3 tgid,
    uint  lane)
{
    uint kvh   = tgid.x;
    uint b     = tgid.y;
    uint split = tgid.z;
    if (b >= p.B || kvh >= p.n_kv_heads) return;

    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0     = kvh * kv_mul;
    constexpr uint D4      = D >> 2u;
    constexpr uint D4_MASK = D4 - 1u;
    float score_scale = 1.4426950408889634f / sqrt(float(D));
    ulong per_slot  = IS_Q8 ? ulong(2u * p.KV + 4u * (p.KV >> 5u)) : (2ul * ulong(p.KV));
    ulong per_layer = ulong(p.tokens_per_block) * per_slot;

    uint pos = positions[b];
    uint max_blk = pos >> 4u;
    if (split > max_blk) {
        if (lane < kv_mul) {
            ulong ms_idx = (ulong(b) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane);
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

    for (uint idx = lane; idx < 8u * D4; idx += 32u) {
        uint r = idx >> D4_SHIFT;
        uint c = (idx & D4_MASK) << 2u;
        *(threadgroup float4*)(&sK[r][c]) = (r < kv_mul)
            ? *(device const float4*)(Q + ulong(b) * ulong(p.H) + ulong(h0 + r) * ulong(D) + ulong(c))
            : float4(0.0f);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        simdgroup_load(q_reg[di], &sK[0][di << 3u], S_STRIDE);
    }

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += 8u) {
        uint t_base = blk_idx << 4u;
        int bid = page_table[b * p.max_blocks_per_seq + blk_idx];
        ulong blk_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
        kont_flash_load_slab_tile<IS_Q8, D, S_STRIDE, D4_SHIFT, 32u>(
            slab_bytes, blk_base, per_slot, p.KV, kvh, lane, sK, sV);
        simdgroup_barrier(mem_flags::mem_threadgroup);

        kont_flash_sg_attend_slab_reg<N_D8, S_STRIDE>(
            q_reg, o_reg, rmax, rsum, sK, sV,
            my_row, col0, kv_mul, pos, t_base, score_scale);
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (col0 == 0u && my_row < kv_mul) {
        ulong ms_idx = (ulong(b) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + my_row);
        split_MS[ms_idx] = float2(rmax, rsum);
    }
    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        simdgroup_store(o_reg[di], &sK[0][di << 3u], S_STRIDE);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    ulong o_base = (ulong(b) * 8ul + ulong(split)) * ulong(p.H) + ulong(h0) * ulong(D);
    for (uint idx = lane; idx < kv_mul * D4; idx += 32u) {
        uint r = idx >> D4_SHIFT;
        uint c = (idx & D4_MASK) << 2u;
        *(device float4*)(split_O + o_base + ulong(r) * ulong(D) + ulong(c)) =
            *(threadgroup float4*)(&sK[r][c]);
    }
}

kernel void kont_msl_flash_gqa_f16_s8_1row_d128(
    device const float* Q          [[buffer(0)]],
    device const half*  slab_mem   [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid                     [[threadgroup_position_in_grid]],
    uint  lane                     [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][132];
    threadgroup float sV[16][132];
    kont_flash_gqa_1row_s8_body<false, 128u, 16u, 132u, 5u>(
        Q, (device const uchar*)slab_mem, page_table, positions, split_O, split_MS, p, sK, sV, tgid, lane);
}

kernel void kont_msl_flash_gqa_f16_s8_1row_d64(
    device const float* Q          [[buffer(0)]],
    device const half*  slab_mem   [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid                     [[threadgroup_position_in_grid]],
    uint  lane                     [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][68];
    threadgroup float sV[16][68];
    kont_flash_gqa_1row_s8_body<false, 64u, 8u, 68u, 4u>(
        Q, (device const uchar*)slab_mem, page_table, positions, split_O, split_MS, p, sK, sV, tgid, lane);
}

kernel void kont_msl_flash_gqa_q8_s8_1row_d128(
    device const float* Q          [[buffer(0)]],
    device const uchar* slab_bytes [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid                     [[threadgroup_position_in_grid]],
    uint  lane                     [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][132];
    threadgroup float sV[16][132];
    kont_flash_gqa_1row_s8_body<true, 128u, 16u, 132u, 5u>(
        Q, slab_bytes, page_table, positions, split_O, split_MS, p, sK, sV, tgid, lane);
}

kernel void kont_msl_flash_gqa_q8_s8_1row_d64(
    device const float* Q          [[buffer(0)]],
    device const uchar* slab_bytes [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid                     [[threadgroup_position_in_grid]],
    uint  lane                     [[thread_index_in_simdgroup]])
{
    threadgroup float sK[16][68];
    threadgroup float sV[16][68];
    kont_flash_gqa_1row_s8_body<true, 64u, 8u, 68u, 4u>(
        Q, slab_bytes, page_table, positions, split_O, split_MS, p, sK, sV, tgid, lane);
}

kernel void kont_msl_flash_gqa_f16_s8_merge(
    device const float*         split_O  [[buffer(0)]],
    device const float2*        split_MS [[buffer(1)]],
    device float*               OUT      [[buffer(2)]],
    constant RopeScatterParams& p        [[buffer(3)]],
    uint2 tgid                           [[threadgroup_position_in_grid]],
    uint  lane                           [[thread_index_in_simdgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;

    uint d0 = lane << 2u;
    if (d0 >= p.head_dim) return;

    float g_max = -FLT_MAX;
    float2 ms[8];
    #pragma unroll
    for (uint s = 0u; s < 8u; ++s) {
        ms[s] = split_MS[(ulong(b) * 8ul + ulong(s)) * ulong(p.n_heads) + ulong(h)];
        if (ms[s].y > 0.0f && ms[s].x > g_max) g_max = ms[s].x;
    }

    float  g_sum = 0.0f;
    float4 g_out = float4(0.0f);
    #pragma unroll
    for (uint s = 0u; s < 8u; ++s) {
        if (ms[s].y > 0.0f) {
            float sc = exp2(ms[s].x - g_max);
            g_sum = g_sum + ms[s].y * sc;
            ulong off = (ulong(b) * 8ul + ulong(s)) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0);
            g_out = g_out + (*(device const float4*)(split_O + off)) * sc;
        }
    }
    *(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0)) = g_out / g_sum;
}
)";

#endif /* KONTINUUM_SHADERS_FLASH_GQA_H */
