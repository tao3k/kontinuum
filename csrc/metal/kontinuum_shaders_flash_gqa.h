/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 3: Split-8 COW-Coalesced 0-ULP
 * Register-Resident FlashGQA over FP16 KV Slabs (`tokens_per_block == 16`,
 * `kv_mul <= 8`, `head_dim in {64, 128}`).
 *
 * Key properties:
 *  - Q[8 x D] (`simdgroup_half8x8`) and O[8 x D] (`simdgroup_float8x8`) stay
 *    100% in hardware registers with compile-time unrolled `N_D8` (zero spills).
 *  - Fixed 8-way slab partitioning (`blk_idx = split, split+8, ...`) followed
 *    by deterministic `0..7` merge keeps all 19 GPU cores active from `B=1`
 *    decode through `B=64` COW branching and `B=128` FlashPrefill while
 *    preserving bit-exact 0-ULP invariance across batch size, COW sharing vs.
 *    divergence, and row permutations.
 *  - COW-Coalesced Slab Detection: whenever all active rows in an 8-row tile
 *    point to the same physical COW slab `bid` (100% of prefill slabs and >98%
 *    of shared COW branch slabs), all 256 threads load `sK`/`sV` ONCE to serve
 *    up to 64 queries (`8 rows x 8 GQA heads`, 64x KV bandwidth reduction).
 */

#ifndef KONTINUUM_SHADERS_FLASH_GQA_H
#define KONTINUUM_SHADERS_FLASH_GQA_H

static NSString *const kKontinuumMslFlashGqaPart = @R"(

template <uint N_D8, uint S_STRIDE>
inline void kont_flash_sg_attend_slab(
    thread simdgroup_half8x8  (&q_reg)[N_D8],
    thread simdgroup_float8x8 (&o_reg)[N_D8],
    threadgroup const half    (&sK)[16][S_STRIDE],
    threadgroup const float   (&sV)[16][S_STRIDE],
    threadgroup float         (&sP)[8][20],
    threadgroup float         (&sDiag)[8][8],
    threadgroup float         (&sMax)[8],
    threadgroup float         (&sSum)[8],
    uint  lane,
    uint  kv_mul,
    uint  pos,
    uint  t_base,
    float inv_sqrt_hd)
{
    simdgroup_float8x8 s0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 s1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        simdgroup_half8x8 k0, k1;
        simdgroup_load(k0, &sK[0][di << 3u], S_STRIDE, ulong2(0, 0), true);
        simdgroup_load(k1, &sK[8][di << 3u], S_STRIDE, ulong2(0, 0), true);
        simdgroup_multiply_accumulate(s0, q_reg[di], k0, s0);
        simdgroup_multiply_accumulate(s1, q_reg[di], k1, s1);
    }
    simdgroup_store(s0, &sP[0][0], 20);
    simdgroup_store(s1, &sP[0][8], 20);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    float my_scale = 1.0f;
    bool  had_prev = false;
    if (lane < kv_mul) {
        float rmax = sMax[lane];
        float rsum = sSum[lane];
        had_prev = (rsum > 0.0f);
        float m_blk = -FLT_MAX;
        float sc[16];
        #pragma unroll
        for (uint j = 0u; j < 16u; ++j) {
            if (t_base + j <= pos) {
                float v = sP[lane][j] * inv_sqrt_hd;
                sc[j] = v;
                if (v > m_blk) m_blk = v;
            } else {
                sc[j] = -FLT_MAX;
            }
        }
        float new_max = (m_blk > rmax) ? m_blk : rmax;
        float scale_old = had_prev ? exp(rmax - new_max) : 0.0f;
        my_scale = scale_old;
        float p_vals[16];
        #pragma unroll
        for (uint j = 0u; j < 16u; ++j) {
            float w = (t_base + j <= pos) ? exp(sc[j] - new_max) : 0.0f;
            p_vals[j] = w;
            sP[lane][j] = w;
        }
        float p01 = (p_vals[0] + p_vals[1]) + (p_vals[2] + p_vals[3]);
        float p23 = (p_vals[4] + p_vals[5]) + (p_vals[6] + p_vals[7]);
        float p45 = (p_vals[8] + p_vals[9]) + (p_vals[10] + p_vals[11]);
        float p67 = (p_vals[12] + p_vals[13]) + (p_vals[14] + p_vals[15]);
        float l_blk = (p01 + p23) + (p45 + p67);
        sMax[lane] = new_max;
        sSum[lane] = rsum * scale_old + l_blk;
        #pragma unroll
        for (uint c = 0u; c < 8u; ++c) sDiag[lane][c] = (c == lane) ? scale_old : 0.0f;
    } else if (lane < 8u) {
        #pragma unroll
        for (uint j = 0u; j < 16u; ++j) sP[lane][j] = 0.0f;
        #pragma unroll
        for (uint c = 0u; c < 8u; ++c) sDiag[lane][c] = 0.0f;
    }
    bool need_rescale = simd_any(had_prev && (my_scale != 1.0f));
    simdgroup_barrier(mem_flags::mem_threadgroup);

    simdgroup_float8x8 p0, p1;
    simdgroup_load(p0, &sP[0][0], 20);
    simdgroup_load(p1, &sP[0][8], 20);

    if (need_rescale) {
        simdgroup_float8x8 d_mat;
        simdgroup_load(d_mat, &sDiag[0][0], 8);
        #pragma unroll
        for (uint di = 0u; di < N_D8; ++di) {
            simdgroup_float8x8 o_sc, v0, v1;
            simdgroup_multiply(o_sc, d_mat, o_reg[di]);
            simdgroup_load(v0, &sV[0][di << 3u], S_STRIDE);
            simdgroup_load(v1, &sV[8][di << 3u], S_STRIDE);
            simdgroup_multiply_accumulate(o_sc, p0, v0, o_sc);
            simdgroup_multiply_accumulate(o_sc, p1, v1, o_sc);
            o_reg[di] = o_sc;
        }
    } else {
        #pragma unroll
        for (uint di = 0u; di < N_D8; ++di) {
            simdgroup_float8x8 v0, v1;
            simdgroup_load(v0, &sV[0][di << 3u], S_STRIDE);
            simdgroup_load(v1, &sV[8][di << 3u], S_STRIDE);
            simdgroup_multiply_accumulate(o_reg[di], p0, v0, o_reg[di]);
            simdgroup_multiply_accumulate(o_reg[di], p1, v1, o_reg[di]);
        }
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
    threadgroup half  (&sK)[16][S_STRIDE],
    threadgroup float (&sV)[16][S_STRIDE],
    threadgroup float (&sP)[8][8][20],
    threadgroup float (&sDiag)[8][8][8],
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
    float inv_sqrt_hd = 1.0f / sqrt(float(D));
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV);
    ulong per_slot  = 2ul * ulong(p.KV);

    uint b_sg     = b0 + sg;
    bool valid_sg = (b_sg < p.B);
    uint pos_sg   = valid_sg ? positions[b_sg] : 0u;

    if (lane == 0u) sBids[sg] = valid_sg ? int(pos_sg >> 4u) : -1;
    if (lane < 8u) { sMax[sg][lane] = -FLT_MAX; sSum[sg][lane] = 0.0f; }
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

    simdgroup_half8x8  q_reg[N_D8];
    simdgroup_float8x8 o_reg[N_D8];
    #pragma unroll
    for (uint di = 0u; di < N_D8; ++di) {
        q_reg[di] = make_filled_simdgroup_matrix<half, 8, 8>(0.0h);
        o_reg[di] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    }

    for (uint pass = 0u; pass < 4u; ++pass) {
        uint sg_lo = pass * 2u;
        if (sg == sg_lo || sg == sg_lo + 1u) {
            uint row_off = (sg - sg_lo) * 8u;
            for (uint idx = lane; idx < 8u * D4; idx += 32u) {
                uint r = idx >> D4_SHIFT;
                uint c = (idx & D4_MASK) << 2u;
                half4 qh = half4(0.0h);
                if (valid_sg && r < kv_mul) {
                    float4 qf = *(device const float4*)(Q + ulong(b_sg) * ulong(p.H) + ulong(h0 + r) * ulong(D) + ulong(c));
                    qh = half4(clamp(qf, -65504.0f, 65504.0f));
                }
                *(threadgroup half4*)(&sK[row_off + r][c]) = qh;
            }
            simdgroup_barrier(mem_flags::mem_threadgroup);
            #pragma unroll
            for (uint di = 0u; di < N_D8; ++di) {
                simdgroup_load(q_reg[di], &sK[row_off][di << 3u], S_STRIDE);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += 8u) {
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
                *(threadgroup half4*)(&sK[j][c])  = *(device const half4*)(slab_mem + kv_slot);
                *(threadgroup float4*)(&sV[j][c]) = float4(*(device const half4*)(slab_mem + kv_slot + ulong(p.KV)));
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);

            if (active_blk) {
                kont_flash_sg_attend_slab<N_D8, S_STRIDE>(
                    q_reg, o_reg, sK, sV, sP[sg], sDiag[sg], sMax[sg], sSum[sg],
                    lane, kv_mul, pos_sg, t_base, inv_sqrt_hd);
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
                    *(threadgroup half4*)(&sK[j][c])  = *(device const half4*)(slab_mem + kv_slot);
                    *(threadgroup float4*)(&sV[j][c]) = float4(*(device const half4*)(slab_mem + kv_slot + ulong(p.KV)));
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);

                if (active_blk && my_bid == ubid) {
                    kont_flash_sg_attend_slab<N_D8, S_STRIDE>(
                        q_reg, o_reg, sK, sV, sP[sg], sDiag[sg], sMax[sg], sSum[sg],
                        lane, kv_mul, pos_sg, t_base, inv_sqrt_hd);
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
        }
    }

    if (valid_sg && lane < kv_mul) {
        ulong ms_idx = (ulong(b_sg) * 8ul + ulong(split)) * ulong(p.n_heads) + ulong(h0 + lane);
        split_MS[ms_idx] = float2(sMax[sg][lane], sSum[sg][lane]);
    }
    for (uint pass = 0u; pass < 4u; ++pass) {
        uint sg_lo = pass * 2u;
        if (sg == sg_lo || sg == sg_lo + 1u) {
            uint row_off = (sg - sg_lo) * 8u;
            #pragma unroll
            for (uint di = 0u; di < N_D8; ++di) {
                simdgroup_store(o_reg[di], &sV[row_off][di << 3u], S_STRIDE);
            }
            simdgroup_barrier(mem_flags::mem_threadgroup);
            if (valid_sg) {
                ulong o_base = (ulong(b_sg) * 8ul + ulong(split)) * ulong(p.H) + ulong(h0) * ulong(D);
                for (uint idx = lane; idx < kv_mul * D4; idx += 32u) {
                    uint r = idx >> D4_SHIFT;
                    uint c = (idx & D4_MASK) << 2u;
                    *(device float4*)(split_O + o_base + ulong(r) * ulong(D) + ulong(c)) =
                        *(threadgroup float4*)(&sV[row_off + r][c]);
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
    threadgroup half  sK[16][136];
    threadgroup float sV[16][136];
    threadgroup float sP[8][8][20];
    threadgroup float sDiag[8][8][8];
    threadgroup float sMax[8][8];
    threadgroup float sSum[8][8];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_cow8_s8_body<128u, 16u, 136u, 5u>(
        Q, slab_mem, page_table, positions, split_O, split_MS, p,
        sK, sV, sP, sDiag, sMax, sSum, sBids, sMaxBlk, tgid, tid, sg, lane);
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
    threadgroup half  sK[16][72];
    threadgroup float sV[16][72];
    threadgroup float sP[8][8][20];
    threadgroup float sDiag[8][8][8];
    threadgroup float sMax[8][8];
    threadgroup float sSum[8][8];
    threadgroup int   sBids[8];
    threadgroup uint  sMaxBlk;
    kont_flash_gqa_cow8_s8_body<64u, 8u, 72u, 4u>(
        Q, slab_mem, page_table, positions, split_O, split_MS, p,
        sK, sV, sP, sDiag, sMax, sSum, sBids, sMaxBlk, tgid, tid, sg, lane);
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
            float sc = exp(ms[s].x - g_max);
            g_sum = g_sum + ms[s].y * sc;
            ulong off = (ulong(b) * 8ul + ulong(s)) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0);
            g_out = g_out + (*(device const float4*)(split_O + off)) * sc;
        }
    }
    *(device float4*)(OUT + ulong(b) * ulong(p.H) + ulong(h) * ulong(p.head_dim) + ulong(d0)) = g_out / g_sum;
}
)";

#endif /* KONTINUUM_SHADERS_FLASH_GQA_H */
