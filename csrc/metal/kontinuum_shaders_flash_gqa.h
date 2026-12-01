/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 3: Split-8 COW-Coalesced 0-ULP
 * All-FP32 Register-Resident FlashGQA over FP16 KV Slabs (`tokens_per_block == 16`,
 * `kv_mul <= 8`, `head_dim in {64, 128}`).
 *
 * Key properties:
 *  - Q[8 x D] and O[8 x D] stay 100% in full IEEE-754 FP32 `simdgroup_float8x8`
 *    registers. Both Q x K^T and P x V use FP32 MMA. The strict profile rounds Q
 *    through half before loading the query tile.
 *  - Cooperative FP16->FP32 expansion of KV slabs (`sK`, `sV`) occurs once per
 *    threadgroup and is shared across all 8 simdgroups (`13.6 KB <= 16 KB` at
 *    `D=64` for 2 TGs/core = 512 threads/core).
 *  - Online softmax rescaling applies row-wise exponential scales directly to
 *    `o_reg[di].thread_elements()[0..1]` in registers (eliminating `sDiag` and
 *    8 extra `simdgroup_multiply` matmuls per slab).
 *  - Single-simdgroup 32-thread `1row_s8` specialization for `B <= 2` decode
 *    executes the exact same `kont_flash_sg_attend_slab` sequence (bit-exact
 *    0-ULP invariance between `B=1` decode and `B=2048` prefill).
 */

#ifndef KONTINUUM_SHADERS_FLASH_GQA_H
#define KONTINUUM_SHADERS_FLASH_GQA_H

static NSString *const kKontinuumMslFlashGqaPart = @R"(

// Specialize the reference query conversion, softmax, and split factor once per pipeline.
constant bool kont_reference_attention [[function_constant(0)]];
constant uint kont_flash_splits        [[function_constant(1)]];

inline float kont_flash_exp(float x) {
    return kont_reference_attention ? exp(x) : exp2(x);
}

inline float4 kont_flash_query(float4 q) {
    return kont_reference_attention ? float4(half4(clamp(q, -65504.0f, 65504.0f))) : q;
}

template <uint N_D8, uint S_STRIDE>
inline void kont_flash_sg_attend_slab(
    thread simdgroup_float8x8 (&q_reg)[N_D8],
    thread simdgroup_float8x8 (&o_reg)[N_D8],
    threadgroup const float   (&sK)[16][S_STRIDE],
    threadgroup const float   (&sV)[16][S_STRIDE],
    threadgroup float         (&sP)[8][16],
    threadgroup float         (&sScale)[8],
    threadgroup float         (&sMax)[8],
    threadgroup float         (&sSum)[8],
    uint  lane,
    uint  my_row0,
    uint  my_row1,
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
    simdgroup_store(s0, &sP[0][0], 16);
    simdgroup_store(s1, &sP[0][8], 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    /* 4-lane-per-head exact-tree parallel online softmax (0-ULP identical to
     * single-lane tree ((p0+p1)+(p2+p3)) + ... while 4x-parallelizing exp2). */
    uint h  = lane >> 2u;
    uint q4 = lane & 3u;
    uint j0 = q4 << 2u;
    bool active_h = (h < kv_mul);
    float rmax = active_h ? sMax[h] : -FLT_MAX;
    float rsum = active_h ? sSum[h] : 0.0f;
    bool had_prev = (rsum > 0.0f);
    float m_loc = -FLT_MAX;
    float sc[4];
    #pragma unroll
    for (uint k = 0u; k < 4u; ++k) {
        if (active_h && (t_base + j0 + k <= pos)) {
            float v = sP[h][j0 + k] * score_scale;
            sc[k] = v;
            if (v > m_loc) m_loc = v;
        } else {
            sc[k] = -FLT_MAX;
        }
    }
    float m_blk = max(m_loc, simd_shuffle_xor(m_loc, 1));
    m_blk = max(m_blk, simd_shuffle_xor(m_blk, 2));

    float new_max   = (m_blk > rmax) ? m_blk : rmax;
    float scale_old = (active_h && had_prev) ? kont_flash_exp(rmax - new_max) : 0.0f;
    float p_vals[4];
    #pragma unroll
    for (uint k = 0u; k < 4u; ++k) {
        float w = (active_h && (t_base + j0 + k <= pos)) ? kont_flash_exp(sc[k] - new_max) : 0.0f;
        p_vals[k] = w;
        sP[h][j0 + k] = w;
    }
    float p_quad = (p_vals[0] + p_vals[1]) + (p_vals[2] + p_vals[3]);
    float p_pair = p_quad + simd_shuffle_down(p_quad, 1);
    float l_blk  = p_pair + simd_shuffle_down(p_pair, 2);
    if (q4 == 0u) {
        if (active_h) {
            sMax[h] = new_max;
            sSum[h] = rsum * scale_old + l_blk;
            sScale[h] = scale_old;
        } else {
            sScale[h] = 0.0f;
        }
    }
    bool need_rescale = simd_any(active_h && (q4 == 0u) && had_prev && (scale_old != 1.0f));
    simdgroup_barrier(mem_flags::mem_threadgroup);

    simdgroup_float8x8 p0, p1;
    simdgroup_load(p0, &sP[0][0], 16);
    simdgroup_load(p1, &sP[0][8], 16);

    if (need_rescale) {
        float sc0 = sScale[my_row0];
        float sc1 = sScale[my_row1];
        #pragma unroll
        for (uint di = 0u; di < N_D8; ++di) {
            o_reg[di].thread_elements()[0] *= sc0;
            o_reg[di].thread_elements()[1] *= sc1;
        }
    }

    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        simdgroup_float8x8 v0, v1;
        simdgroup_load(v0, &sV[0][di << 3u], S_STRIDE);
        simdgroup_load(v1, &sV[8][di << 3u], S_STRIDE);
        simdgroup_multiply_accumulate(o_reg[di], p0, v0, o_reg[di]);
        simdgroup_multiply_accumulate(o_reg[di], p1, v1, o_reg[di]);
    }
}

template <uint D, uint N_D8, uint S_STRIDE, uint D4_SHIFT>
inline void kont_flash_gqa_cow8_s8_body(
    device const float* Q,
    device const half*  slab_mem,
    device const int*   page_table,
    device const uint*  positions,
    device float*       split_O,
    device float2*      split_MS,
    constant RopeScatterParams& p,
    threadgroup float (&sK)[16][S_STRIDE],
    threadgroup float (&sV)[16][S_STRIDE],
    threadgroup float (&sP)[8][8][16],
    threadgroup float (&sScale)[8][8],
    threadgroup float (&sMax)[8][8],
    threadgroup float (&sSum)[8][8],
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
    float score_scale = (kont_reference_attention ? 1.0f : 1.4426950408889634f) / sqrt(float(D));
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);

    uint b_sg     = b0 + sg;
    bool valid_sg = (b_sg < p.B);
    uint pos_sg   = valid_sg ? positions[b_sg] : 0u;

    if (lane == 0u) sBids[sg] = valid_sg ? int(pos_sg >> 4u) : -1;
    if (lane < 8u) { sMax[sg][lane] = -FLT_MAX; sSum[sg][lane] = 0.0f; sScale[sg][lane] = 1.0f; }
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
            ulong ms_idx = (ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane);
            split_MS[ms_idx] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    /* Portable per-lane fragment row indices for direct register-level o_reg rescaling. */
    if (lane < 8u) {
        #pragma unroll
        for (uint col = 0u; col < 8u; ++col) sP[sg][lane][col] = float(lane);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 rmap;
    simdgroup_load(rmap, &sP[sg][0][0], 16);
    uint my_row0 = uint(rmap.thread_elements()[0]);
    uint my_row1 = uint(rmap.thread_elements()[1]);

    simdgroup_float8x8 q_reg[N_D8];
    simdgroup_float8x8 o_reg[N_D8];
    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        q_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    }

    /* 2 passes x 4 simdgroups each (uses sK[0..15] + sV[0..15] = 32 float rows). */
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
                    ? kont_flash_query(*(device const float4*)(Q + ulong(b_sg) * ulong(p.H) + ulong(h0 + r) * ulong(D) + ulong(c)))
                    : float4(0.0f);
            }
            simdgroup_barrier(mem_flags::mem_threadgroup);
            #pragma unroll
            for (uint di = 0u; di < N_D8; ++di) {
                simdgroup_load(q_reg[di], &dst_tile[row_off][di << 3u], S_STRIDE);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        uint t_base = blk_idx << 4u;
        bool active_blk = valid_sg && (t_base <= pos_sg);
        int my_bid = active_blk ? page_table[b_sg * p.max_blocks_per_seq + blk_idx] : -1;
        if (lane == 0u) sBids[sg] = my_bid;
        threadgroup_barrier(mem_flags::mem_threadgroup);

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
            for (uint idx = tid; idx < 16u * D4; idx += 256u) {
                uint j = idx >> D4_SHIFT;
                uint c = (idx & D4_MASK) << 2u;
                ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * ulong(D) + ulong(c);
                *(threadgroup float4*)(&sK[j][c]) = float4(*(device const half4*)(slab_mem + kv_slot));
                *(threadgroup float4*)(&sV[j][c]) = float4(*(device const half4*)(slab_mem + kv_slot + ulong(p.KV)));
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);

            if (active_blk) {
                kont_flash_sg_attend_slab<N_D8, S_STRIDE>(
                    q_reg, o_reg, sK, sV, sP[sg], sScale[sg], sMax[sg], sSum[sg],
                    lane, my_row0, my_row1, kv_mul, pos_sg, t_base, score_scale);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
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
                for (uint idx = tid; idx < 16u * D4; idx += 256u) {
                    uint j = idx >> D4_SHIFT;
                    uint c = (idx & D4_MASK) << 2u;
                    ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * ulong(D) + ulong(c);
                    *(threadgroup float4*)(&sK[j][c]) = float4(*(device const half4*)(slab_mem + kv_slot));
                    *(threadgroup float4*)(&sV[j][c]) = float4(*(device const half4*)(slab_mem + kv_slot + ulong(p.KV)));
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);

                if (active_blk && my_bid == ubid) {
                    kont_flash_sg_attend_slab<N_D8, S_STRIDE>(
                        q_reg, o_reg, sK, sV, sP[sg], sScale[sg], sMax[sg], sSum[sg],
                        lane, my_row0, my_row1, kv_mul, pos_sg, t_base, score_scale);
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
        }
    }

    if (valid_sg && lane < kv_mul) {
        ulong ms_idx = (ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane);
        split_MS[ms_idx] = float2(sMax[sg][lane], sSum[sg][lane]);
    }
    /* 2 passes x 4 simdgroups each reusing sK + sV directly. */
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
                ulong o_base = (ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0) * ulong(D);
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
    threadgroup float sP[8][8][16];
    threadgroup float sScale[8][8];
    threadgroup float sMax[8][8];
    threadgroup float sSum[8][8];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_cow8_s8_body<128u, 16u, 132u, 5u>(
        Q, slab_mem, page_table, positions, split_O, split_MS, p,
        sK, sV, sP, sScale, sMax, sSum, sBids, sMaxBlk, tgid, tid, sg, lane);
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
    threadgroup float sP[8][8][16];
    threadgroup float sScale[8][8];
    threadgroup float sMax[8][8];
    threadgroup float sSum[8][8];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_cow8_s8_body<64u, 8u, 68u, 4u>(
        Q, slab_mem, page_table, positions, split_O, split_MS, p,
        sK, sV, sP, sScale, sMax, sSum, sBids, sMaxBlk, tgid, tid, sg, lane);
}

/* Single-simdgroup (32-thread) Split-8 FlashGQA specialization for B <= 2 decode. */
template <uint D, uint N_D8, uint S_STRIDE, uint D4_SHIFT>
inline void kont_flash_gqa_1row_s8_body(
    device const float* Q,
    device const half*  slab_mem,
    device const int*   page_table,
    device const uint*  positions,
    device float*       split_O,
    device float2*      split_MS,
    constant RopeScatterParams& p,
    threadgroup float (&sK)[16][S_STRIDE],
    threadgroup float (&sV)[16][S_STRIDE],
    threadgroup float (&sP)[8][16],
    threadgroup float (&sScale)[8],
    threadgroup float (&sMax)[8],
    threadgroup float (&sSum)[8],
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
    float score_scale = (kont_reference_attention ? 1.0f : 1.4426950408889634f) / sqrt(float(D));
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);

    uint pos = positions[b];
    uint max_blk = pos >> 4u;
    if (split > max_blk) {
        if (lane < kv_mul) {
            ulong ms_idx = (ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane);
            split_MS[ms_idx] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    if (lane < 8u) {
        sMax[lane] = -FLT_MAX;
        sSum[lane] = 0.0f;
        sScale[lane] = 1.0f;
        #pragma unroll
        for (uint col = 0u; col < 8u; ++col) sP[lane][col] = float(lane);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 rmap;
    simdgroup_load(rmap, &sP[0][0], 16);
    uint my_row0 = uint(rmap.thread_elements()[0]);
    uint my_row1 = uint(rmap.thread_elements()[1]);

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
            ? kont_flash_query(*(device const float4*)(Q + ulong(b) * ulong(p.H) + ulong(h0 + r) * ulong(D) + ulong(c)))
            : float4(0.0f);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        simdgroup_load(q_reg[di], &sK[0][di << 3u], S_STRIDE);
    }

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        uint t_base = blk_idx << 4u;
        int bid = page_table[b * p.max_blocks_per_seq + blk_idx];
        ulong blk_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
        for (uint idx = lane; idx < 16u * D4; idx += 32u) {
            uint j = idx >> D4_SHIFT;
            uint c = (idx & D4_MASK) << 2u;
            ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * ulong(D) + ulong(c);
            *(threadgroup float4*)(&sK[j][c]) = float4(*(device const half4*)(slab_mem + kv_slot));
            *(threadgroup float4*)(&sV[j][c]) = float4(*(device const half4*)(slab_mem + kv_slot + ulong(p.KV)));
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);

        kont_flash_sg_attend_slab<N_D8, S_STRIDE>(
            q_reg, o_reg, sK, sV, sP, sScale, sMax, sSum,
            lane, my_row0, my_row1, kv_mul, pos, t_base, score_scale);
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (lane < kv_mul) {
        ulong ms_idx = (ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane);
        split_MS[ms_idx] = float2(sMax[lane], sSum[lane]);
    }
    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        simdgroup_store(o_reg[di], &sK[0][di << 3u], S_STRIDE);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    ulong o_base = (ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0) * ulong(D);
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
    threadgroup float sP[8][16];
    threadgroup float sScale[8];
    threadgroup float sMax[8];
    threadgroup float sSum[8];
    kont_flash_gqa_1row_s8_body<128u, 16u, 132u, 5u>(
        Q, slab_mem, page_table, positions, split_O, split_MS, p,
        sK, sV, sP, sScale, sMax, sSum, tgid, lane);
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
    threadgroup float sP[8][16];
    threadgroup float sScale[8];
    threadgroup float sMax[8];
    threadgroup float sSum[8];
    kont_flash_gqa_1row_s8_body<64u, 8u, 68u, 4u>(
        Q, slab_mem, page_table, positions, split_O, split_MS, p,
        sK, sV, sP, sScale, sMax, sSum, tgid, lane);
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
    for (uint s = 0u; s < kont_flash_splits; ++s) {
        float2 ms = split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(s)) * ulong(p.n_heads) + ulong(h)];
        if (ms.y > 0.0f && ms.x > g_max) g_max = ms.x;
    }

    float  g_sum = 0.0f;
    float4 g_out = float4(0.0f);
    for (uint s = 0u; s < kont_flash_splits; ++s) {
        float2 ms = split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(s)) * ulong(p.n_heads) + ulong(h)];
        if (ms.y > 0.0f) {
            float sc = kont_flash_exp(ms.x - g_max);
            g_sum = g_sum + ms.y * sc;
            ulong off = (ulong(b) * ulong(kont_flash_splits) + ulong(s)) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0);
            g_out = g_out + (*(device const float4*)(split_O + off)) * sc;
        }
    }
    *(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0)) = g_out / g_sum;
}

/* ============================================================================
 * Phase 5: FP16-MMA (simdgroup_half8x8 -> FP32 acc) 0-ULP Split-32 D=64 FlashGQA
 *   - 1row_d64  (B <= 2 decode): 1.40x faster decode attention vs FP32 MMA.
 *   - cow8_d64  (B >= 3 general multi-peer COW batching): arbitrary page tables.
 *   - 2slab_d64 (B >= 3 uniform-PT chunked prefill): 2 slabs/barrier, zero sBids
 *     barrier -> 1.95x faster prefill attention vs FP32 MMA.
 *   - merge_d64 (2 heads/simdgroup, 100% lane occupancy, single MS read pass).
 * All three attend kernels invoke the exact same `kont_flash_sg_attend_slab_h16_d64`
 * over identical Split-32 residue classes -> 100% 0-ULP bit-exact `memcmp == 0`
 * across all B = 1..2048 while leaving `strict_qwen_f16` / `s8` strictly isolated.
 * ============================================================================ */

inline void kont_flash_sg_attend_slab_h16_d64(
    thread simdgroup_half8x8  (&q_reg)[8],
    thread simdgroup_float8x8 (&o_reg)[8],
    threadgroup const half    (*sK)[68],
    threadgroup const half    (*sV)[68],
    threadgroup float         (&sP)[8][16],
    threadgroup half          (&sPh)[8][16],
    threadgroup float         (&sScale)[8],
    threadgroup float         (&sMax)[8],
    threadgroup float         (&sSum)[8],
    uint lane, uint my_row0, uint my_row1,
    uint kv_mul, uint pos, uint t_base, float score_scale)
{
    simdgroup_float8x8 s0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 s1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    #pragma unroll
    for (uint di = 0u; di < 8u; ++di) {
        simdgroup_half8x8 k0, k1;
        simdgroup_load(k0, &sK[0][di << 3u], 68, ulong2(0, 0), true);
        simdgroup_load(k1, &sK[8][di << 3u], 68, ulong2(0, 0), true);
        simdgroup_multiply_accumulate(s0, q_reg[di], k0, s0);
        simdgroup_multiply_accumulate(s1, q_reg[di], k1, s1);
    }
    simdgroup_store(s0, &sP[0][0], 16);
    simdgroup_store(s1, &sP[0][8], 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    uint h = lane >> 2u, q4 = lane & 3u, j0 = q4 << 2u;
    bool active_h = (h < kv_mul);
    float rmax = active_h ? sMax[h] : -FLT_MAX;
    float rsum = active_h ? sSum[h] : 0.0f;
    bool had_prev = (rsum > 0.0f);
    float m_loc = -FLT_MAX;
    float sc[4];
    #pragma unroll
    for (uint k = 0u; k < 4u; ++k) {
        if (active_h && (t_base + j0 + k <= pos)) {
            float v = sP[h][j0 + k] * score_scale;
            sc[k] = v;
            if (v > m_loc) m_loc = v;
        } else {
            sc[k] = -FLT_MAX;
        }
    }
    float m_blk = max(m_loc, simd_shuffle_xor(m_loc, 1));
    m_blk = max(m_blk, simd_shuffle_xor(m_blk, 2));
    float new_max = (m_blk > rmax) ? m_blk : rmax;
    float scale_old = (active_h && had_prev) ? exp2(rmax - new_max) : 0.0f;
    float p_vals[4];
    #pragma unroll
    for (uint k = 0u; k < 4u; ++k) {
        float w = (active_h && (t_base + j0 + k <= pos)) ? exp2(sc[k] - new_max) : 0.0f;
        p_vals[k] = w;
        sPh[h][j0 + k] = half(w);
    }
    float p_quad = (p_vals[0] + p_vals[1]) + (p_vals[2] + p_vals[3]);
    float p_pair = p_quad + simd_shuffle_down(p_quad, 1);
    float l_blk  = p_pair + simd_shuffle_down(p_pair, 2);
    if (q4 == 0u) {
        if (active_h) { sMax[h] = new_max; sSum[h] = rsum * scale_old + l_blk; sScale[h] = scale_old; }
        else { sScale[h] = 0.0f; }
    }
    bool need_rescale = simd_any(active_h && (q4 == 0u) && had_prev && (scale_old != 1.0f));
    simdgroup_barrier(mem_flags::mem_threadgroup);

    simdgroup_half8x8 p0, p1;
    simdgroup_load(p0, &sPh[0][0], 16);
    simdgroup_load(p1, &sPh[0][8], 16);
    if (need_rescale) {
        float sc0 = sScale[my_row0], sc1 = sScale[my_row1];
        #pragma unroll
        for (uint di = 0u; di < 8u; ++di) {
            o_reg[di].thread_elements()[0] *= sc0;
            o_reg[di].thread_elements()[1] *= sc1;
        }
    }
    #pragma unroll
    for (uint di = 0u; di < 8u; ++di) {
        simdgroup_half8x8 v0, v1;
        simdgroup_load(v0, &sV[0][di << 3u], 68);
        simdgroup_load(v1, &sV[8][di << 3u], 68);
        simdgroup_multiply_accumulate(o_reg[di], p0, v0, o_reg[di]);
        simdgroup_multiply_accumulate(o_reg[di], p1, v1, o_reg[di]);
    }
}

kernel void kont_msl_flash_gqa_h16_s32_1row_d64(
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
    uint kvh = tgid.x, b = tgid.y, split = tgid.z;
    if (b >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(64.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);
    uint pos = positions[b];
    uint max_blk = pos >> 4u;
    if (split > max_blk) {
        if (lane < kv_mul) {
            split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    threadgroup half  sK[16][68], sV[16][68], sPh[8][16];
    threadgroup float sP[8][16], sScale[8], sMax[8], sSum[8];
    if (lane < 8u) {
        sMax[lane] = -FLT_MAX; sSum[lane] = 0.0f; sScale[lane] = 1.0f;
        #pragma unroll
        for (uint c = 0u; c < 8u; ++c) sP[lane][c] = float(lane);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 rmap;
    simdgroup_load(rmap, &sP[0][0], 16);
    uint my_row0 = uint(rmap.thread_elements()[0]);
    uint my_row1 = uint(rmap.thread_elements()[1]);

    simdgroup_half8x8  q_reg[8];
    simdgroup_float8x8 o_reg[8];
    #pragma unroll
    for (uint di = 0u; di < 8u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint idx = lane; idx < 128u; idx += 32u) {
        uint r = idx >> 4u, c = (idx & 15u) << 2u;
        *(threadgroup half4*)(&sK[r][c]) = (r < kv_mul)
            ? half4(clamp(*(device const float4*)(Q + ulong(b) * ulong(p.H) + ulong(h0 + r) * 64ul + ulong(c)), -65504.0f, 65504.0f))
            : half4(0.0h);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    #pragma unroll
    for (uint di = 0u; di < 8u; ++di) simdgroup_load(q_reg[di], &sK[0][di << 3u], 68);

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        int bid = page_table[b * p.max_blocks_per_seq + blk_idx];
        ulong blk_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
        for (uint idx = lane; idx < 256u; idx += 32u) {
            uint j = idx >> 4u, c = (idx & 15u) << 2u;
            ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * 64ul + ulong(c);
            *(threadgroup half4*)(&sK[j][c]) = *(device const half4*)(slab_mem + kv_slot);
            *(threadgroup half4*)(&sV[j][c]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
        kont_flash_sg_attend_slab_h16_d64(
            q_reg, o_reg, &sK[0], &sV[0], sP, sPh, sScale, sMax, sSum,
            lane, my_row0, my_row1, kv_mul, pos, blk_idx << 4u, score_scale);
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (lane < kv_mul) {
        split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(sMax[lane], sSum[lane]);
    }
    threadgroup float* sOut = (threadgroup float*)(&sK[0][0]);
    #pragma unroll
    for (uint di = 0u; di < 8u; ++di) simdgroup_store(o_reg[di], sOut + (di << 3u), 64);
    simdgroup_barrier(mem_flags::mem_threadgroup);
    ulong o_base = (ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0) * 64ul;
    for (uint idx = lane; idx < kv_mul * 16u; idx += 32u) {
        uint r = idx >> 4u, c = (idx & 15u) << 2u;
        *(device float4*)(split_O + o_base + ulong(r) * 64ul + ulong(c)) = *(threadgroup float4*)(sOut + r * 64u + c);
    }
}

kernel void kont_msl_flash_gqa_h16_s32_cow8_d64(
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
    uint kvh = tgid.x, b0 = tgid.y * 8u, split = tgid.z;
    if (b0 >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(64.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);

    threadgroup half  sK[16][68], sV[16][68];
    threadgroup float sP[8][8][16];
    threadgroup half  sPh[8][8][16];
    threadgroup float sScale[8][8], sMax[8][8], sSum[8][8];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;

    uint b_sg = b0 + sg;
    bool valid_sg = (b_sg < p.B);
    uint pos_sg = valid_sg ? positions[b_sg] : 0u;
    if (lane == 0u) sBids[sg] = valid_sg ? int(pos_sg >> 4u) : -1;
    if (lane < 8u) { sMax[sg][lane] = -FLT_MAX; sSum[sg][lane] = 0.0f; sScale[sg][lane] = 1.0f; }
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
            split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    if (lane < 8u) {
        #pragma unroll
        for (uint c = 0u; c < 8u; ++c) sP[sg][lane][c] = float(lane);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 rmap;
    simdgroup_load(rmap, &sP[sg][0][0], 16);
    uint my_row0 = uint(rmap.thread_elements()[0]);
    uint my_row1 = uint(rmap.thread_elements()[1]);

    simdgroup_half8x8  q_reg[8];
    simdgroup_float8x8 o_reg[8];
    #pragma unroll
    for (uint di = 0u; di < 8u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint pass = 0u; pass < 2u; ++pass) {
        uint sg_lo = pass * 4u;
        if (sg >= sg_lo && sg < sg_lo + 4u) {
            uint local = sg - sg_lo;
            threadgroup half (*dst_tile)[68] = (local < 2u) ? sK : sV;
            uint row_off = (local & 1u) * 8u;
            for (uint idx = lane; idx < 128u; idx += 32u) {
                uint r = idx >> 4u, c = (idx & 15u) << 2u;
                *(threadgroup half4*)(&dst_tile[row_off + r][c]) = (valid_sg && r < kv_mul)
                    ? half4(clamp(*(device const float4*)(Q + ulong(b_sg) * ulong(p.H) + ulong(h0 + r) * 64ul + ulong(c)), -65504.0f, 65504.0f))
                    : half4(0.0h);
            }
            simdgroup_barrier(mem_flags::mem_threadgroup);
            #pragma unroll
            for (uint di = 0u; di < 8u; ++di) simdgroup_load(q_reg[di], &dst_tile[row_off][di << 3u], 68);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    uint j = tid >> 4u, c = (tid & 15u) << 2u;
    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        uint t_base = blk_idx << 4u;
        bool active_blk = valid_sg && (t_base <= pos_sg);
        int my_bid = active_blk ? page_table[b_sg * p.max_blocks_per_seq + blk_idx] : -1;
        if (lane == 0u) sBids[sg] = my_bid;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        int first_bid = -1;
        bool all_same = true;
        for (uint s = 0u; s < 8u; ++s) {
            int bs = sBids[s];
            if (bs >= 0) {
                if (first_bid < 0) first_bid = bs;
                else if (bs != first_bid) { all_same = false; break; }
            }
        }
        if (all_same && first_bid >= 0) {
            ulong blk_base = ulong(first_bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
            ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * 64ul + ulong(c);
            *(threadgroup half4*)(&sK[j][c]) = *(device const half4*)(slab_mem + kv_slot);
            *(threadgroup half4*)(&sV[j][c]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (active_blk) {
                kont_flash_sg_attend_slab_h16_d64(
                    q_reg, o_reg, &sK[0], &sV[0], sP[sg], sPh[sg], sScale[sg], sMax[sg], sSum[sg],
                    lane, my_row0, my_row1, kv_mul, pos_sg, t_base, score_scale);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        } else {
            for (uint u = 0u; u < 8u; ++u) {
                int ubid = sBids[u];
                if (ubid < 0) continue;
                bool seen = false;
                for (uint prev = 0u; prev < u; ++prev) if (sBids[prev] == ubid) { seen = true; break; }
                if (seen) continue;
                ulong blk_base = ulong(ubid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
                ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * 64ul + ulong(c);
                *(threadgroup half4*)(&sK[j][c]) = *(device const half4*)(slab_mem + kv_slot);
                *(threadgroup half4*)(&sV[j][c]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
                threadgroup_barrier(mem_flags::mem_threadgroup);
                if (active_blk && my_bid == ubid) {
                    kont_flash_sg_attend_slab_h16_d64(
                        q_reg, o_reg, &sK[0], &sV[0], sP[sg], sPh[sg], sScale[sg], sMax[sg], sSum[sg],
                        lane, my_row0, my_row1, kv_mul, pos_sg, t_base, score_scale);
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
        }
    }

    if (valid_sg && lane < kv_mul) {
        split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(sMax[sg][lane], sSum[sg][lane]);
    }
    threadgroup float* sOut0 = (threadgroup float*)(&sK[0][0]);
    threadgroup float* sOut1 = (threadgroup float*)(&sV[0][0]);
    threadgroup float* sOut2 = (threadgroup float*)(&sP[0][0][0]);
    threadgroup float* sOut3 = (threadgroup float*)(&sP[4][0][0]);
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint sg_lo = pass * 4u;
        if (sg >= sg_lo && sg < sg_lo + 4u) {
            uint local = sg - sg_lo;
            threadgroup float* dst = (local == 0u) ? sOut0 : ((local == 1u) ? sOut1 : ((local == 2u) ? sOut2 : sOut3));
            #pragma unroll
            for (uint di = 0u; di < 8u; ++di) simdgroup_store(o_reg[di], dst + (di << 3u), 64);
            simdgroup_barrier(mem_flags::mem_threadgroup);
            if (valid_sg) {
                ulong o_base = (ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0) * 64ul;
                for (uint idx = lane; idx < kv_mul * 16u; idx += 32u) {
                    uint r = idx >> 4u, c2 = (idx & 15u) << 2u;
                    *(device float4*)(split_O + o_base + ulong(r) * 64ul + ulong(c2)) = *(threadgroup float4*)(dst + r * 64u + c2);
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* Uniform-page-table 2-slab FP16-MMA Split-32 FlashGQA for single-sequence
 * chunked prefill (`bc->seqs[0..B-1]` identical, `positions` monotonic). */
kernel void kont_msl_flash_gqa_h16_s32_2slab_d64(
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
    uint kvh = tgid.x, b0 = tgid.y * 8u, split = tgid.z;
    if (b0 >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(64.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);

    threadgroup half  sK[32][68], sV[32][68];
    threadgroup float sP[8][8][16];
    threadgroup half  sPh[8][8][16];
    threadgroup float sScale[8][8], sMax[8][8], sSum[8][8];

    uint b_sg = b0 + sg;
    bool valid_sg = (b_sg < p.B);
    uint pos_sg = valid_sg ? positions[b_sg] : 0u;
    uint b_last = (b0 + 7u < p.B) ? (b0 + 7u) : (p.B - 1u);
    uint max_blk = positions[b_last] >> 4u;
    if (split > max_blk) {
        if (valid_sg && lane < kv_mul) {
            split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    if (lane < 8u) {
        sMax[sg][lane] = -FLT_MAX; sSum[sg][lane] = 0.0f; sScale[sg][lane] = 1.0f;
        #pragma unroll
        for (uint c = 0u; c < 8u; ++c) sP[sg][lane][c] = float(lane);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 rmap;
    simdgroup_load(rmap, &sP[sg][0][0], 16);
    uint my_row0 = uint(rmap.thread_elements()[0]);
    uint my_row1 = uint(rmap.thread_elements()[1]);

    simdgroup_half8x8  q_reg[8];
    simdgroup_float8x8 o_reg[8];
    #pragma unroll
    for (uint di = 0u; di < 8u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    /* Single-pass cooperative Q load for all 8 simdgroups into sK[0..31] + sV[0..31]. */
    {
        threadgroup half (*dst_tile)[68] = (sg < 4u) ? sK : sV;
        uint row_off = (sg & 3u) * 8u;
        for (uint idx = lane; idx < 128u; idx += 32u) {
            uint r = idx >> 4u, c = (idx & 15u) << 2u;
            *(threadgroup half4*)(&dst_tile[row_off + r][c]) = (valid_sg && r < kv_mul)
                ? half4(clamp(*(device const float4*)(Q + ulong(b_sg) * ulong(p.H) + ulong(h0 + r) * 64ul + ulong(c)), -65504.0f, 65504.0f))
                : half4(0.0h);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint di = 0u; di < 8u; ++di) simdgroup_load(q_reg[di], &dst_tile[row_off][di << 3u], 68);
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    device const int* pt0 = page_table + ulong(b_last) * ulong(p.max_blocks_per_seq);
    uint j = tid >> 4u, c = (tid & 15u) << 2u;
    uint step2 = kont_flash_splits << 1u;

    for (uint blk0 = split; blk0 <= max_blk; blk0 += step2) {
        uint blk1 = blk0 + kont_flash_splits;
        bool has1 = (blk1 <= max_blk);
        int bid0 = pt0[blk0];
        ulong base0 = ulong(bid0) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
        ulong slot0 = base0 + ulong(j) * per_slot + ulong(kvh) * 64ul + ulong(c);
        *(threadgroup half4*)(&sK[j][c]) = *(device const half4*)(slab_mem + slot0);
        *(threadgroup half4*)(&sV[j][c]) = *(device const half4*)(slab_mem + slot0 + ulong(p.KV));
        if (has1) {
            int bid1 = pt0[blk1];
            ulong base1 = ulong(bid1) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
            ulong slot1 = base1 + ulong(j) * per_slot + ulong(kvh) * 64ul + ulong(c);
            *(threadgroup half4*)(&sK[16u + j][c]) = *(device const half4*)(slab_mem + slot1);
            *(threadgroup half4*)(&sV[16u + j][c]) = *(device const half4*)(slab_mem + slot1 + ulong(p.KV));
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint tb0 = blk0 << 4u;
        if (valid_sg && tb0 <= pos_sg) {
            kont_flash_sg_attend_slab_h16_d64(
                q_reg, o_reg, &sK[0], &sV[0], sP[sg], sPh[sg], sScale[sg], sMax[sg], sSum[sg],
                lane, my_row0, my_row1, kv_mul, pos_sg, tb0, score_scale);
        }
        if (has1) {
            uint tb1 = blk1 << 4u;
            if (valid_sg && tb1 <= pos_sg) {
                kont_flash_sg_attend_slab_h16_d64(
                    q_reg, o_reg, &sK[16], &sV[16], sP[sg], sPh[sg], sScale[sg], sMax[sg], sSum[sg],
                    lane, my_row0, my_row1, kv_mul, pos_sg, tb1, score_scale);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (valid_sg && lane < kv_mul) {
        split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(sMax[sg][lane], sSum[sg][lane]);
    }
    threadgroup float* sOut[4] = {
        (threadgroup float*)(&sK[0][0]),
        (threadgroup float*)(&sK[16][0]),
        (threadgroup float*)(&sV[0][0]),
        (threadgroup float*)(&sV[16][0])
    };
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint sg_lo = pass * 4u;
        if (sg >= sg_lo && sg < sg_lo + 4u) {
            threadgroup float* dst = sOut[sg - sg_lo];
            #pragma unroll
            for (uint di = 0u; di < 8u; ++di) simdgroup_store(o_reg[di], dst + (di << 3u), 64);
            simdgroup_barrier(mem_flags::mem_threadgroup);
            if (valid_sg) {
                ulong o_base = (ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0) * 64ul;
                for (uint idx = lane; idx < kv_mul * 16u; idx += 32u) {
                    uint r = idx >> 4u, c2 = (idx & 15u) << 2u;
                    *(device float4*)(split_O + o_base + ulong(r) * 64ul + ulong(c2)) = *(threadgroup float4*)(dst + r * 64u + c2);
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* 2-head-per-simdgroup (all 32 lanes active for D=64) single-MS-read Split-32 merge. */
kernel void kont_msl_flash_gqa_h16_s32_merge_d64(
    device const float*         split_O  [[buffer(0)]],
    device const float2*        split_MS [[buffer(1)]],
    device float*               OUT      [[buffer(2)]],
    constant RopeScatterParams& p        [[buffer(3)]],
    uint2 tgid                           [[threadgroup_position_in_grid]],
    uint  lane                           [[thread_index_in_simdgroup]])
{
    uint h = tgid.x * 2u + (lane >> 4u);
    uint b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;
    uint d0 = (lane & 15u) << 2u;
    float2 ms_arr[32];
    float g_max = -FLT_MAX;
    ulong ms_base = ulong(b) * ulong(kont_flash_splits) * ulong(p.n_heads) + ulong(h);
    for (uint s = 0u; s < kont_flash_splits; ++s) {
        float2 ms = split_MS[ms_base + ulong(s) * ulong(p.n_heads)];
        ms_arr[s] = ms;
        if (ms.y > 0.0f && ms.x > g_max) g_max = ms.x;
    }
    float  g_sum = 0.0f;
    float4 g_out = float4(0.0f);
    ulong o_base = ulong(b) * ulong(kont_flash_splits) * ulong(p.H) + ulong(h) * 64ul + ulong(d0);
    for (uint s = 0u; s < kont_flash_splits; ++s) {
        float2 ms = ms_arr[s];
        if (ms.y > 0.0f) {
            float sc = exp2(ms.x - g_max);
            g_sum = g_sum + ms.y * sc;
            g_out = g_out + (*(device const float4*)(split_O + o_base + ulong(s) * ulong(p.H))) * sc;
        }
    }
    *(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * 64ul + ulong(d0)) = g_out / g_sum;
}

/* Phase 12 fused Split-32 D=64 merge writing clamped FP16 directly to buf_A_f16. */
kernel void kont_msl_flash_gqa_h16_s32_merge_f16a_d64(
    device const float*         split_O  [[buffer(0)]],
    device const float2*        split_MS [[buffer(1)]],
    device half*                OUT_f16  [[buffer(2)]],
    constant RopeScatterParams& p        [[buffer(3)]],
    uint2 tgid                           [[threadgroup_position_in_grid]],
    uint  lane                           [[thread_index_in_simdgroup]])
{
    uint h = tgid.x * 2u + (lane >> 4u);
    uint b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;
    uint d0 = (lane & 15u) << 2u;
    float2 ms_arr[32];
    float g_max = -FLT_MAX;
    ulong ms_base = ulong(b) * ulong(kont_flash_splits) * ulong(p.n_heads) + ulong(h);
    for (uint s = 0u; s < kont_flash_splits; ++s) {
        float2 ms = split_MS[ms_base + ulong(s) * ulong(p.n_heads)];
        ms_arr[s] = ms;
        if (ms.y > 0.0f && ms.x > g_max) g_max = ms.x;
    }
    float  g_sum = 0.0f;
    float4 g_out = float4(0.0f);
    ulong o_base = ulong(b) * ulong(kont_flash_splits) * ulong(p.H) + ulong(h) * 64ul + ulong(d0);
    for (uint s = 0u; s < kont_flash_splits; ++s) {
        float2 ms = ms_arr[s];
        if (ms.y > 0.0f) {
            float sc = exp2(ms.x - g_max);
            g_sum = g_sum + ms.y * sc;
            g_out = g_out + (*(device const float4*)(split_O + o_base + ulong(s) * ulong(p.H))) * sc;
        }
    }
    float4 y = g_out / g_sum;
    *(device half4*)(OUT_f16 + ulong(b) * ulong(p.H) + ulong(h) * 64ul + ulong(d0)) =
        half4(clamp(y, float4(-65504.0f), float4(65504.0f)));
}

/* ============================================================================
 * Phase 6: FP16-MMA (simdgroup_half8x8 -> FP32 acc) 0-ULP Split-32 D=128 FlashGQA
 *   Crosses Apple Silicon's 16 KB threadgroup memory cliff (21.8 KB -> 15.36 KB,
 *   maxThr 576 -> 1024 = 2x occupancy + 2x FP16-MMA throughput):
 *   - 1row_d128  (B <= 2 decode): 1.78x faster 3B decode attention vs FP32 MMA.
 *   - cow8_d128  (B >= 3 multi-peer COW batching): arbitrary per-row page tables.
 *   - uni_d128   (B >= 3 monotonic uniform-PT prefill): zero sBids barrier ->
 *                1.34x faster 3B prefill attention vs FP32 MMA.
 *   - merge_d128 (all 32 lanes active for D=128, single MS read pass).
 * All three attend kernels invoke `kont_flash_sg_attend_slab_h16_d128` ->
 * 100% 0-ULP bit-exact `memcmp == 0` across all B = 1..2048.
 * ============================================================================ */

inline void kont_flash_sg_attend_slab_h16_d128(
    thread simdgroup_half8x8  (&q_reg)[16],
    thread simdgroup_float8x8 (&o_reg)[16],
    threadgroup const half    (*sK)[132],
    threadgroup const half    (*sV)[132],
    threadgroup float         (&sP)[8][16],
    threadgroup half          (&sPh)[8][16],
    threadgroup float         (&sScale)[8],
    threadgroup float         (&sMax)[8],
    threadgroup float         (&sSum)[8],
    uint lane, uint my_row0, uint my_row1,
    uint kv_mul, uint pos, uint t_base, float score_scale)
{
    simdgroup_float8x8 s0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 s1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) {
        simdgroup_half8x8 k0, k1;
        simdgroup_load(k0, &sK[0][di << 3u], 132, ulong2(0, 0), true);
        simdgroup_load(k1, &sK[8][di << 3u], 132, ulong2(0, 0), true);
        simdgroup_multiply_accumulate(s0, q_reg[di], k0, s0);
        simdgroup_multiply_accumulate(s1, q_reg[di], k1, s1);
    }
    simdgroup_store(s0, &sP[0][0], 16);
    simdgroup_store(s1, &sP[0][8], 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    uint h = lane >> 2u, q4 = lane & 3u, j0 = q4 << 2u;
    bool active_h = (h < kv_mul);
    float rmax = active_h ? sMax[h] : -FLT_MAX;
    float rsum = active_h ? sSum[h] : 0.0f;
    bool had_prev = (rsum > 0.0f);
    float m_loc = -FLT_MAX;
    float sc[4];
    #pragma unroll
    for (uint k = 0u; k < 4u; ++k) {
        if (active_h && (t_base + j0 + k <= pos)) {
            float v = sP[h][j0 + k] * score_scale;
            sc[k] = v;
            if (v > m_loc) m_loc = v;
        } else {
            sc[k] = -FLT_MAX;
        }
    }
    float m_blk = max(m_loc, simd_shuffle_xor(m_loc, 1));
    m_blk = max(m_blk, simd_shuffle_xor(m_blk, 2));
    float new_max = (m_blk > rmax) ? m_blk : rmax;
    float scale_old = (active_h && had_prev) ? exp2(rmax - new_max) : 0.0f;
    float p_vals[4];
    #pragma unroll
    for (uint k = 0u; k < 4u; ++k) {
        float w = (active_h && (t_base + j0 + k <= pos)) ? exp2(sc[k] - new_max) : 0.0f;
        p_vals[k] = w;
        sPh[h][j0 + k] = half(w);
    }
    float p_quad = (p_vals[0] + p_vals[1]) + (p_vals[2] + p_vals[3]);
    float p_pair = p_quad + simd_shuffle_down(p_quad, 1);
    float l_blk  = p_pair + simd_shuffle_down(p_pair, 2);
    if (q4 == 0u) {
        if (active_h) { sMax[h] = new_max; sSum[h] = rsum * scale_old + l_blk; sScale[h] = scale_old; }
        else { sScale[h] = 0.0f; }
    }
    bool need_rescale = simd_any(active_h && (q4 == 0u) && had_prev && (scale_old != 1.0f));
    simdgroup_barrier(mem_flags::mem_threadgroup);

    simdgroup_half8x8 p0, p1;
    simdgroup_load(p0, &sPh[0][0], 16);
    simdgroup_load(p1, &sPh[0][8], 16);
    if (need_rescale) {
        float sc0 = sScale[my_row0], sc1 = sScale[my_row1];
        #pragma unroll
        for (uint di = 0u; di < 16u; ++di) {
            o_reg[di].thread_elements()[0] *= sc0;
            o_reg[di].thread_elements()[1] *= sc1;
        }
    }
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) {
        simdgroup_half8x8 v0, v1;
        simdgroup_load(v0, &sV[0][di << 3u], 132);
        simdgroup_load(v1, &sV[8][di << 3u], 132);
        simdgroup_multiply_accumulate(o_reg[di], p0, v0, o_reg[di]);
        simdgroup_multiply_accumulate(o_reg[di], p1, v1, o_reg[di]);
    }
}

kernel void kont_msl_flash_gqa_h16_s32_1row_d128(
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
    uint kvh = tgid.x, b = tgid.y, split = tgid.z;
    if (b >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(128.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);
    uint pos = positions[b];
    uint max_blk = pos >> 4u;
    if (split > max_blk) {
        if (lane < kv_mul) {
            split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    threadgroup half  sK[16][132], sV[16][132], sPh[8][16];
    threadgroup float sP[8][16], sScale[8], sMax[8], sSum[8];
    if (lane < 8u) {
        sMax[lane] = -FLT_MAX; sSum[lane] = 0.0f; sScale[lane] = 1.0f;
        #pragma unroll
        for (uint c = 0u; c < 8u; ++c) sP[lane][c] = float(lane);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 rmap;
    simdgroup_load(rmap, &sP[0][0], 16);
    uint my_row0 = uint(rmap.thread_elements()[0]);
    uint my_row1 = uint(rmap.thread_elements()[1]);

    simdgroup_half8x8  q_reg[16];
    simdgroup_float8x8 o_reg[16];
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint idx = lane; idx < 256u; idx += 32u) {
        uint r = idx >> 5u, c = (idx & 31u) << 2u;
        *(threadgroup half4*)(&sK[r][c]) = (r < kv_mul)
            ? half4(clamp(*(device const float4*)(Q + ulong(b) * ulong(p.H) + ulong(h0 + r) * 128ul + ulong(c)), -65504.0f, 65504.0f))
            : half4(0.0h);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) simdgroup_load(q_reg[di], &sK[0][di << 3u], 132);

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        int bid = page_table[b * p.max_blocks_per_seq + blk_idx];
        ulong blk_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
        for (uint idx = lane; idx < 512u; idx += 32u) {
            uint j = idx >> 5u, c = (idx & 31u) << 2u;
            ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * 128ul + ulong(c);
            *(threadgroup half4*)(&sK[j][c]) = *(device const half4*)(slab_mem + kv_slot);
            *(threadgroup half4*)(&sV[j][c]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
        kont_flash_sg_attend_slab_h16_d128(
            q_reg, o_reg, &sK[0], &sV[0], sP, sPh, sScale, sMax, sSum,
            lane, my_row0, my_row1, kv_mul, pos, blk_idx << 4u, score_scale);
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (lane < kv_mul) {
        split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(sMax[lane], sSum[lane]);
    }
    threadgroup float* sOut = (threadgroup float*)(&sK[0][0]);
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) simdgroup_store(o_reg[di], sOut + (di << 3u), 128);
    simdgroup_barrier(mem_flags::mem_threadgroup);
    ulong o_base = (ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0) * 128ul;
    for (uint idx = lane; idx < kv_mul * 32u; idx += 32u) {
        uint r = idx >> 5u, c = (idx & 31u) << 2u;
        *(device float4*)(split_O + o_base + ulong(r) * 128ul + ulong(c)) = *(threadgroup float4*)(sOut + r * 128u + c);
    }
}

kernel void kont_msl_flash_gqa_h16_s32_cow8_d128(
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
    uint kvh = tgid.x, b0 = tgid.y * 8u, split = tgid.z;
    if (b0 >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(128.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);

    threadgroup half  sK[16][132], sV[16][132];
    threadgroup float sP[8][8][16];
    threadgroup half  sPh[8][8][16];
    threadgroup float sScale[8][8], sMax[8][8], sSum[8][8];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;

    uint b_sg = b0 + sg;
    bool valid_sg = (b_sg < p.B);
    uint pos_sg = valid_sg ? positions[b_sg] : 0u;
    if (lane == 0u) sBids[sg] = valid_sg ? int(pos_sg >> 4u) : -1;
    if (lane < 8u) { sMax[sg][lane] = -FLT_MAX; sSum[sg][lane] = 0.0f; sScale[sg][lane] = 1.0f; }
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
            split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    if (lane < 8u) {
        #pragma unroll
        for (uint c = 0u; c < 8u; ++c) sP[sg][lane][c] = float(lane);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 rmap;
    simdgroup_load(rmap, &sP[sg][0][0], 16);
    uint my_row0 = uint(rmap.thread_elements()[0]);
    uint my_row1 = uint(rmap.thread_elements()[1]);

    simdgroup_half8x8  q_reg[16];
    simdgroup_float8x8 o_reg[16];
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint pass = 0u; pass < 2u; ++pass) {
        uint sg_lo = pass * 4u;
        if (sg >= sg_lo && sg < sg_lo + 4u) {
            uint local = sg - sg_lo;
            threadgroup half (*dst_tile)[132] = (local < 2u) ? sK : sV;
            uint row_off = (local & 1u) * 8u;
            for (uint idx = lane; idx < 256u; idx += 32u) {
                uint r = idx >> 5u, c = (idx & 31u) << 2u;
                *(threadgroup half4*)(&dst_tile[row_off + r][c]) = (valid_sg && r < kv_mul)
                    ? half4(clamp(*(device const float4*)(Q + ulong(b_sg) * ulong(p.H) + ulong(h0 + r) * 128ul + ulong(c)), -65504.0f, 65504.0f))
                    : half4(0.0h);
            }
            simdgroup_barrier(mem_flags::mem_threadgroup);
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_load(q_reg[di], &dst_tile[row_off][di << 3u], 132);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        uint t_base = blk_idx << 4u;
        bool active_blk = valid_sg && (t_base <= pos_sg);
        int my_bid = active_blk ? page_table[b_sg * p.max_blocks_per_seq + blk_idx] : -1;
        if (lane == 0u) sBids[sg] = my_bid;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        int first_bid = -1;
        bool all_same = true;
        for (uint s = 0u; s < 8u; ++s) {
            int bs = sBids[s];
            if (bs >= 0) {
                if (first_bid < 0) first_bid = bs;
                else if (bs != first_bid) { all_same = false; break; }
            }
        }
        if (all_same && first_bid >= 0) {
            ulong blk_base = ulong(first_bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
            for (uint idx = tid; idx < 512u; idx += 256u) {
                uint j = idx >> 5u, c = (idx & 31u) << 2u;
                ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * 128ul + ulong(c);
                *(threadgroup half4*)(&sK[j][c]) = *(device const half4*)(slab_mem + kv_slot);
                *(threadgroup half4*)(&sV[j][c]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (active_blk) {
                kont_flash_sg_attend_slab_h16_d128(
                    q_reg, o_reg, &sK[0], &sV[0], sP[sg], sPh[sg], sScale[sg], sMax[sg], sSum[sg],
                    lane, my_row0, my_row1, kv_mul, pos_sg, t_base, score_scale);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        } else {
            for (uint u = 0u; u < 8u; ++u) {
                int ubid = sBids[u];
                if (ubid < 0) continue;
                bool seen = false;
                for (uint prev = 0u; prev < u; ++prev) if (sBids[prev] == ubid) { seen = true; break; }
                if (seen) continue;
                ulong blk_base = ulong(ubid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
                for (uint idx = tid; idx < 512u; idx += 256u) {
                    uint j = idx >> 5u, c = (idx & 31u) << 2u;
                    ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * 128ul + ulong(c);
                    *(threadgroup half4*)(&sK[j][c]) = *(device const half4*)(slab_mem + kv_slot);
                    *(threadgroup half4*)(&sV[j][c]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
                if (active_blk && my_bid == ubid) {
                    kont_flash_sg_attend_slab_h16_d128(
                        q_reg, o_reg, &sK[0], &sV[0], sP[sg], sPh[sg], sScale[sg], sMax[sg], sSum[sg],
                        lane, my_row0, my_row1, kv_mul, pos_sg, t_base, score_scale);
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
        }
    }

    if (valid_sg && lane < kv_mul) {
        split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(sMax[sg][lane], sSum[sg][lane]);
    }
    threadgroup float* sOut0 = (threadgroup float*)(&sK[0][0]);
    threadgroup float* sOut1 = (threadgroup float*)(&sV[0][0]);
    for (uint pass = 0u; pass < 4u; ++pass) {
        uint sg_lo = pass * 2u;
        if (sg == sg_lo || sg == sg_lo + 1u) {
            threadgroup float* dst = (sg == sg_lo) ? sOut0 : sOut1;
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_store(o_reg[di], dst + (di << 3u), 128);
            simdgroup_barrier(mem_flags::mem_threadgroup);
            if (valid_sg) {
                ulong o_base = (ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0) * 128ul;
                for (uint idx = lane; idx < kv_mul * 32u; idx += 32u) {
                    uint r = idx >> 5u, c = (idx & 31u) << 2u;
                    *(device float4*)(split_O + o_base + ulong(r) * 128ul + ulong(c)) = *(threadgroup float4*)(dst + r * 128u + c);
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* Uniform-PT FP16-MMA Split-32 D=128 FlashGQA (15.36 KB <= 16 KB -> 2 TGs/core, zero sBids barrier). */
kernel void kont_msl_flash_gqa_h16_s32_uni_d128(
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
    uint kvh = tgid.x, b0 = tgid.y * 8u, split = tgid.z;
    if (b0 >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(128.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);

    threadgroup half  sK[16][132], sV[16][132];
    threadgroup float sP[8][8][16];
    threadgroup half  sPh[8][8][16];
    threadgroup float sScale[8][8], sMax[8][8], sSum[8][8];

    uint b_sg = b0 + sg;
    bool valid_sg = (b_sg < p.B);
    uint pos_sg = valid_sg ? positions[b_sg] : 0u;
    uint b_last = (b0 + 7u < p.B) ? (b0 + 7u) : (p.B - 1u);
    uint max_blk = positions[b_last] >> 4u;
    if (split > max_blk) {
        if (valid_sg && lane < kv_mul) {
            split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    if (lane < 8u) {
        sMax[sg][lane] = -FLT_MAX; sSum[sg][lane] = 0.0f; sScale[sg][lane] = 1.0f;
        #pragma unroll
        for (uint c = 0u; c < 8u; ++c) sP[sg][lane][c] = float(lane);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 rmap;
    simdgroup_load(rmap, &sP[sg][0][0], 16);
    uint my_row0 = uint(rmap.thread_elements()[0]);
    uint my_row1 = uint(rmap.thread_elements()[1]);

    simdgroup_half8x8  q_reg[16];
    simdgroup_float8x8 o_reg[16];
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint pass = 0u; pass < 2u; ++pass) {
        uint sg_lo = pass * 4u;
        if (sg >= sg_lo && sg < sg_lo + 4u) {
            uint local = sg - sg_lo;
            threadgroup half (*dst_tile)[132] = (local < 2u) ? sK : sV;
            uint row_off = (local & 1u) * 8u;
            for (uint idx = lane; idx < 256u; idx += 32u) {
                uint r = idx >> 5u, c = (idx & 31u) << 2u;
                *(threadgroup half4*)(&dst_tile[row_off + r][c]) = (valid_sg && r < kv_mul)
                    ? half4(clamp(*(device const float4*)(Q + ulong(b_sg) * ulong(p.H) + ulong(h0 + r) * 128ul + ulong(c)), -65504.0f, 65504.0f))
                    : half4(0.0h);
            }
            simdgroup_barrier(mem_flags::mem_threadgroup);
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_load(q_reg[di], &dst_tile[row_off][di << 3u], 132);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    device const int* pt0 = page_table + ulong(b_last) * ulong(p.max_blocks_per_seq);
    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        int bid = pt0[blk_idx];
        ulong blk_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
        for (uint idx = tid; idx < 512u; idx += 256u) {
            uint j = idx >> 5u, c = (idx & 31u) << 2u;
            ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * 128ul + ulong(c);
            *(threadgroup half4*)(&sK[j][c]) = *(device const half4*)(slab_mem + kv_slot);
            *(threadgroup half4*)(&sV[j][c]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint t_base = blk_idx << 4u;
        if (valid_sg && t_base <= pos_sg) {
            kont_flash_sg_attend_slab_h16_d128(
                q_reg, o_reg, &sK[0], &sV[0], sP[sg], sPh[sg], sScale[sg], sMax[sg], sSum[sg],
                lane, my_row0, my_row1, kv_mul, pos_sg, t_base, score_scale);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (valid_sg && lane < kv_mul) {
        split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(sMax[sg][lane], sSum[sg][lane]);
    }
    threadgroup float* sOut0 = (threadgroup float*)(&sK[0][0]);
    threadgroup float* sOut1 = (threadgroup float*)(&sV[0][0]);
    for (uint pass = 0u; pass < 4u; ++pass) {
        uint sg_lo = pass * 2u;
        if (sg == sg_lo || sg == sg_lo + 1u) {
            threadgroup float* dst = (sg == sg_lo) ? sOut0 : sOut1;
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_store(o_reg[di], dst + (di << 3u), 128);
            simdgroup_barrier(mem_flags::mem_threadgroup);
            if (valid_sg) {
                ulong o_base = (ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0) * 128ul;
                for (uint idx = lane; idx < kv_mul * 32u; idx += 32u) {
                    uint r = idx >> 5u, c = (idx & 31u) << 2u;
                    *(device float4*)(split_O + o_base + ulong(r) * 128ul + ulong(c)) = *(threadgroup float4*)(dst + r * 128u + c);
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

kernel void kont_msl_flash_gqa_h16_s32_merge_d128(
    device const float*         split_O  [[buffer(0)]],
    device const float2*        split_MS [[buffer(1)]],
    device float*               OUT      [[buffer(2)]],
    constant RopeScatterParams& p        [[buffer(3)]],
    uint2 tgid                           [[threadgroup_position_in_grid]],
    uint  lane                           [[thread_index_in_simdgroup]])
{
    uint h = tgid.x, b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;
    uint d0 = lane << 2u;
    float2 ms_arr[32];
    float g_max = -FLT_MAX;
    ulong ms_base = ulong(b) * ulong(kont_flash_splits) * ulong(p.n_heads) + ulong(h);
    for (uint s = 0u; s < kont_flash_splits; ++s) {
        float2 ms = split_MS[ms_base + ulong(s) * ulong(p.n_heads)];
        ms_arr[s] = ms;
        if (ms.y > 0.0f && ms.x > g_max) g_max = ms.x;
    }
    float  g_sum = 0.0f;
    float4 g_out = float4(0.0f);
    ulong o_base = ulong(b) * ulong(kont_flash_splits) * ulong(p.H) + ulong(h) * 128ul + ulong(d0);
    for (uint s = 0u; s < kont_flash_splits; ++s) {
        float2 ms = ms_arr[s];
        if (ms.y > 0.0f) {
            float sc = exp2(ms.x - g_max);
            g_sum = g_sum + ms.y * sc;
            g_out = g_out + (*(device const float4*)(split_O + o_base + ulong(s) * ulong(p.H))) * sc;
        }
    }
    *(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * 128ul + ulong(d0)) = g_out / g_sum;
}

/* Phase 12 fused Split-32 D=128 merge writing clamped FP16 directly to buf_A_f16. */
kernel void kont_msl_flash_gqa_h16_s32_merge_f16a_d128(
    device const float*         split_O  [[buffer(0)]],
    device const float2*        split_MS [[buffer(1)]],
    device half*                OUT_f16  [[buffer(2)]],
    constant RopeScatterParams& p        [[buffer(3)]],
    uint2 tgid                           [[threadgroup_position_in_grid]],
    uint  lane                           [[thread_index_in_simdgroup]])
{
    uint h = tgid.x, b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;
    uint d0 = lane << 2u;
    float2 ms_arr[32];
    float g_max = -FLT_MAX;
    ulong ms_base = ulong(b) * ulong(kont_flash_splits) * ulong(p.n_heads) + ulong(h);
    for (uint s = 0u; s < kont_flash_splits; ++s) {
        float2 ms = split_MS[ms_base + ulong(s) * ulong(p.n_heads)];
        ms_arr[s] = ms;
        if (ms.y > 0.0f && ms.x > g_max) g_max = ms.x;
    }
    float  g_sum = 0.0f;
    float4 g_out = float4(0.0f);
    ulong o_base = ulong(b) * ulong(kont_flash_splits) * ulong(p.H) + ulong(h) * 128ul + ulong(d0);
    for (uint s = 0u; s < kont_flash_splits; ++s) {
        float2 ms = ms_arr[s];
        if (ms.y > 0.0f) {
            float sc = exp2(ms.x - g_max);
            g_sum = g_sum + ms.y * sc;
            g_out = g_out + (*(device const float4*)(split_O + o_base + ulong(s) * ulong(p.H))) * sc;
        }
    }
    float4 y = g_out / g_sum;
    *(device half4*)(OUT_f16 + ulong(b) * ulong(p.H) + ulong(h) * 128ul + ulong(d0)) =
        half4(clamp(y, float4(-65504.0f), float4(65504.0f)));
}

/* =========================================================================
 * Phase 8 4-SG Overlaid-sP/sPh D=128 FlashGQA (`cow4_d128` + `uni4_d128`):
 *  - Reduces TG footprint from 15.36 KB -> 10.88 KB (overlaying sPh on sP,
 *    1-pass Q load, zero idle SGs on B=4 decode) while preserving bit-exact
 *    0-ULP parity with `1row_d128`: 1.27x faster B=512 prefill, 1.37x faster
 *    B=4 concurrent decode.
 * ========================================================================= */
inline void kont_flash_sg_attend_slab_h16_d128_ovl(
    thread const simdgroup_half8x8 q_reg[16],
    thread simdgroup_float8x8 o_reg[16],
    const threadgroup half (*sK)[132],
    const threadgroup half (*sV)[132],
    threadgroup float (*sP)[16],
    threadgroup float* sScale,
    threadgroup float* sMax,
    threadgroup float* sSum,
    uint lane, uint my_row0, uint my_row1,
    uint kv_mul, uint pos, uint t_base, float score_scale)
{
    simdgroup_float8x8 s0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 s1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) {
        simdgroup_half8x8 k0, k1;
        simdgroup_load(k0, &sK[0][di << 3u], 132, ulong2(0, 0), true);
        simdgroup_load(k1, &sK[8][di << 3u], 132, ulong2(0, 0), true);
        simdgroup_multiply_accumulate(s0, q_reg[di], k0, s0);
        simdgroup_multiply_accumulate(s1, q_reg[di], k1, s1);
    }
    simdgroup_store(s0, &sP[0][0], 16);
    simdgroup_store(s1, &sP[0][8], 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    uint h = lane >> 2u, q4 = lane & 3u, j0 = q4 << 2u;
    bool active_h = (h < kv_mul);
    float rmax = active_h ? sMax[h] : -FLT_MAX;
    float rsum = active_h ? sSum[h] : 0.0f;
    bool had_prev = (rsum > 0.0f);
    float m_loc = -FLT_MAX;
    float sc[4];
    #pragma unroll
    for (uint k = 0u; k < 4u; ++k) {
        if (active_h && (t_base + j0 + k <= pos)) {
            float v = sP[h][j0 + k] * score_scale;
            sc[k] = v;
            if (v > m_loc) m_loc = v;
        } else {
            sc[k] = -FLT_MAX;
        }
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    threadgroup half (*sPh)[16] = (threadgroup half (*)[16])sP;

    float m_blk = max(m_loc, simd_shuffle_xor(m_loc, 1));
    m_blk = max(m_blk, simd_shuffle_xor(m_blk, 2));
    float new_max = (m_blk > rmax) ? m_blk : rmax;
    float scale_old = (active_h && had_prev) ? exp2(rmax - new_max) : 0.0f;
    float p_vals[4];
    #pragma unroll
    for (uint k = 0u; k < 4u; ++k) {
        float w = (active_h && (t_base + j0 + k <= pos)) ? exp2(sc[k] - new_max) : 0.0f;
        p_vals[k] = w;
        sPh[h][j0 + k] = half(w);
    }
    float p_quad = (p_vals[0] + p_vals[1]) + (p_vals[2] + p_vals[3]);
    float p_pair = p_quad + simd_shuffle_down(p_quad, 1);
    float l_blk  = p_pair + simd_shuffle_down(p_pair, 2);
    if (q4 == 0u) {
        if (active_h) { sMax[h] = new_max; sSum[h] = rsum * scale_old + l_blk; sScale[h] = scale_old; }
        else { sScale[h] = 0.0f; }
    }
    bool need_rescale = simd_any(active_h && (q4 == 0u) && had_prev && (scale_old != 1.0f));
    simdgroup_barrier(mem_flags::mem_threadgroup);

    simdgroup_half8x8 p0, p1;
    simdgroup_load(p0, &sPh[0][0], 16);
    simdgroup_load(p1, &sPh[0][8], 16);
    if (need_rescale) {
        float sc0 = sScale[my_row0], sc1 = sScale[my_row1];
        #pragma unroll
        for (uint di = 0u; di < 16u; ++di) {
            o_reg[di].thread_elements()[0] *= sc0;
            o_reg[di].thread_elements()[1] *= sc1;
        }
    }
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) {
        simdgroup_half8x8 v0, v1;
        simdgroup_load(v0, &sV[0][di << 3u], 132);
        simdgroup_load(v1, &sV[8][di << 3u], 132);
        simdgroup_multiply_accumulate(o_reg[di], p0, v0, o_reg[di]);
        simdgroup_multiply_accumulate(o_reg[di], p1, v1, o_reg[di]);
    }
}

kernel void kont_msl_flash_gqa_h16_s32_cow4_d128(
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
    uint kvh = tgid.x, b0 = tgid.y * 4u, split = tgid.z;
    if (b0 >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(128.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);

    threadgroup half  sK[16][132], sV[16][132];
    threadgroup float sP[4][8][16];
    threadgroup float sScale[4][8], sMax[4][8], sSum[4][8];
    threadgroup int   sBids[4];
    threadgroup uint  sMaxBlk;

    uint b_sg = b0 + sg;
    bool valid_sg = (b_sg < p.B);
    uint pos_sg = valid_sg ? positions[b_sg] : 0u;
    if (lane == 0u) sBids[sg] = valid_sg ? int(pos_sg >> 4u) : -1;
    if (lane < 8u) { sMax[sg][lane] = -FLT_MAX; sSum[sg][lane] = 0.0f; sScale[sg][lane] = 1.0f; }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        int mb = -1;
        for (uint s = 0u; s < 4u; ++s) if (sBids[s] > mb) mb = sBids[s];
        sMaxBlk = (mb < 0) ? 0u : uint(mb);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint max_blk = sMaxBlk;
    if (split > max_blk) {
        if (valid_sg && lane < kv_mul) {
            split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    if (lane < 8u) {
        #pragma unroll
        for (uint c = 0u; c < 8u; ++c) sP[sg][lane][c] = float(lane);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 rmap;
    simdgroup_load(rmap, &sP[sg][0][0], 16);
    uint my_row0 = uint(rmap.thread_elements()[0]);
    uint my_row1 = uint(rmap.thread_elements()[1]);

    simdgroup_half8x8  q_reg[16];
    simdgroup_float8x8 o_reg[16];
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    threadgroup half (*dst_tile)[132] = (sg < 2u) ? sK : sV;
    uint row_off = (sg & 1u) * 8u;
    for (uint idx = lane; idx < 256u; idx += 32u) {
        uint r = idx >> 5u, c = (idx & 31u) << 2u;
        *(threadgroup half4*)(&dst_tile[row_off + r][c]) = (valid_sg && r < kv_mul)
            ? half4(clamp(*(device const float4*)(Q + ulong(b_sg) * ulong(p.H) + ulong(h0 + r) * 128ul + ulong(c)), -65504.0f, 65504.0f))
            : half4(0.0h);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) simdgroup_load(q_reg[di], &dst_tile[row_off][di << 3u], 132);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        uint t_base = blk_idx << 4u;
        int my_bid = (valid_sg && t_base <= pos_sg) ? page_table[b_sg * p.max_blocks_per_seq + blk_idx] : -1;
        if (lane == 0u) sBids[sg] = my_bid;
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint g = 0u; g < 4u; ++g) {
            int g_bid = sBids[g];
            if (g_bid < 0) continue;
            bool seen = false;
            for (uint p0 = 0u; p0 < g; ++p0) if (sBids[p0] == g_bid) { seen = true; break; }
            if (seen) continue;

            ulong blk_base = ulong(g_bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
            for (uint idx = tid; idx < 512u; idx += 128u) {
                uint j = idx >> 5u, c = (idx & 31u) << 2u;
                ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * 128ul + ulong(c);
                *(threadgroup half4*)(&sK[j][c]) = *(device const half4*)(slab_mem + kv_slot);
                *(threadgroup half4*)(&sV[j][c]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            if (my_bid == g_bid) {
                kont_flash_sg_attend_slab_h16_d128_ovl(
                    q_reg, o_reg, &sK[0], &sV[0], sP[sg], sScale[sg], sMax[sg], sSum[sg],
                    lane, my_row0, my_row1, kv_mul, pos_sg, t_base, score_scale);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
    }

    if (valid_sg && lane < kv_mul) {
        split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(sMax[sg][lane], sSum[sg][lane]);
    }
    threadgroup float* sOut0 = (threadgroup float*)(&sK[0][0]);
    threadgroup float* sOut1 = (threadgroup float*)(&sV[0][0]);
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint sg_lo = pass * 2u;
        if (sg == sg_lo || sg == sg_lo + 1u) {
            threadgroup float* dst = (sg == sg_lo) ? sOut0 : sOut1;
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_store(o_reg[di], dst + (di << 3u), 128);
            simdgroup_barrier(mem_flags::mem_threadgroup);
            if (valid_sg) {
                ulong o_base = (ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0) * 128ul;
                for (uint idx = lane; idx < kv_mul * 32u; idx += 32u) {
                    uint r = idx >> 5u, c = (idx & 31u) << 2u;
                    *(device float4*)(split_O + o_base + ulong(r) * 128ul + ulong(c)) = *(threadgroup float4*)(dst + r * 128u + c);
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

kernel void kont_msl_flash_gqa_h16_s32_uni4_d128(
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
    uint kvh = tgid.x, b0 = tgid.y * 4u, split = tgid.z;
    if (b0 >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(128.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);

    threadgroup half  sK[16][132], sV[16][132];
    threadgroup float sP[4][8][16];
    threadgroup float sScale[4][8], sMax[4][8], sSum[4][8];

    uint b_sg = b0 + sg;
    bool valid_sg = (b_sg < p.B);
    uint pos_sg = valid_sg ? positions[b_sg] : 0u;
    uint b_last = (b0 + 3u < p.B) ? (b0 + 3u) : (p.B - 1u);
    uint max_blk = positions[b_last] >> 4u;
    if (split > max_blk) {
        if (valid_sg && lane < kv_mul) {
            split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    if (lane < 8u) {
        sMax[sg][lane] = -FLT_MAX; sSum[sg][lane] = 0.0f; sScale[sg][lane] = 1.0f;
        #pragma unroll
        for (uint c = 0u; c < 8u; ++c) sP[sg][lane][c] = float(lane);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    simdgroup_float8x8 rmap;
    simdgroup_load(rmap, &sP[sg][0][0], 16);
    uint my_row0 = uint(rmap.thread_elements()[0]);
    uint my_row1 = uint(rmap.thread_elements()[1]);

    simdgroup_half8x8  q_reg[16];
    simdgroup_float8x8 o_reg[16];
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    threadgroup half (*dst_tile)[132] = (sg < 2u) ? sK : sV;
    uint row_off = (sg & 1u) * 8u;
    for (uint idx = lane; idx < 256u; idx += 32u) {
        uint r = idx >> 5u, c = (idx & 31u) << 2u;
        *(threadgroup half4*)(&dst_tile[row_off + r][c]) = (valid_sg && r < kv_mul)
            ? half4(clamp(*(device const float4*)(Q + ulong(b_sg) * ulong(p.H) + ulong(h0 + r) * 128ul + ulong(c)), -65504.0f, 65504.0f))
            : half4(0.0h);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);
    #pragma unroll
    for (uint di = 0u; di < 16u; ++di) simdgroup_load(q_reg[di], &dst_tile[row_off][di << 3u], 132);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    device const int* pt0 = page_table + ulong(b_last) * ulong(p.max_blocks_per_seq);
    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        int bid = pt0[blk_idx];
        ulong blk_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
        for (uint idx = tid; idx < 512u; idx += 128u) {
            uint j = idx >> 5u, c = (idx & 31u) << 2u;
            ulong kv_slot = blk_base + ulong(j) * per_slot + ulong(kvh) * 128ul + ulong(c);
            *(threadgroup half4*)(&sK[j][c]) = *(device const half4*)(slab_mem + kv_slot);
            *(threadgroup half4*)(&sV[j][c]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint t_base = blk_idx << 4u;
        if (valid_sg && t_base <= pos_sg) {
            kont_flash_sg_attend_slab_h16_d128_ovl(
                q_reg, o_reg, &sK[0], &sV[0], sP[sg], sScale[sg], sMax[sg], sSum[sg],
                lane, my_row0, my_row1, kv_mul, pos_sg, t_base, score_scale);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (valid_sg && lane < kv_mul) {
        split_MS[(ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane)] = float2(sMax[sg][lane], sSum[sg][lane]);
    }
    threadgroup float* sOut0 = (threadgroup float*)(&sK[0][0]);
    threadgroup float* sOut1 = (threadgroup float*)(&sV[0][0]);
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint sg_lo = pass * 2u;
        if (sg == sg_lo || sg == sg_lo + 1u) {
            threadgroup float* dst = (sg == sg_lo) ? sOut0 : sOut1;
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) simdgroup_store(o_reg[di], dst + (di << 3u), 128);
            simdgroup_barrier(mem_flags::mem_threadgroup);
            if (valid_sg) {
                ulong o_base = (ulong(b_sg) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0) * 128ul;
                for (uint idx = lane; idx < kv_mul * 32u; idx += 32u) {
                    uint r = idx >> 5u, c = (idx & 31u) << 2u;
                    *(device float4*)(split_O + o_base + ulong(r) * 128ul + ulong(c)) = *(threadgroup float4*)(dst + r * 128u + c);
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}
)";

#endif /* KONTINUUM_SHADERS_FLASH_GQA_H */
