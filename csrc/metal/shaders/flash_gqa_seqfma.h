/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) — Phase 13 Bank-Conflict-Free Zero-MMA Sequential-FMA 0-ULP FlashGQA (D=64, D=128).
 */

#ifndef KONTINUUM_METAL_SHADERS_FLASH_GQA_SEQFMA_H
#define KONTINUUM_METAL_SHADERS_FLASH_GQA_SEQFMA_H

static NSString *const kKontinuumMslFlashGqaSeqfmaPart = @R"(
// =========================================================================
// Phase 13: Bank-Conflict-Free Zero-MMA Sequential-FMA FlashGQA (H16/S32)
//
// Runtime-gated by `rt->seqfma_0ulp_verified`: proves strict IEEE-754
// bit-exact (`memcmp == 0`, `opts.fastMathEnabled = NO`) equivalence with
// hardware `simdgroup_half8x8` MMA `1row`/`cow4`/`cow8`/`uni4`/`2slab` on
// Apple Silicon while eliminating all MMA staging barriers and TG bank
// conflicts (`sK[16][D+4]`, `sV[16][D+4]`).
// =========================================================================

// 4-SG (128 thr, MaxThr=1024) 1row seqfma D=128: 4.19x on B=1, 1.63x on B=3.
kernel void kont_msl_flash_gqa_h16_s32_1row_4sg_seqfma_d128(
    device const float* Q          [[buffer(0)]],
    device const half*  slab_mem   [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    uint kvh = tgid.x, b = tgid.y, split = tgid.z;
    if (b >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads, h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(128.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV), per_slot = 2ul * ulong(p.KV);
    uint pos = positions[b], max_blk = pos >> 4u;
    if (split > max_blk) {
        if (tid < kv_mul) split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + tid)] = float2(-FLT_MAX, 0.0f);
        return;
    }
    threadgroup half sQ[8][128];
    threadgroup half sK[16][132];
    threadgroup half sV[16][132];
    threadgroup half sPh[8][16];

    for (uint idx = tid; idx < 256u; idx += 128u) {
        uint r = idx >> 5u, c = (idx & 31u) << 2u;
        *(threadgroup half4*)(&sQ[r][c]) = (r < kv_mul)
            ? half4(clamp(*(device const float4*)(Q + ulong(b) * ulong(p.H) + ulong(h0 + r) * 128ul + ulong(c)), -65504.0f, 65504.0f))
            : half4(0.0h);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    uint h = tid >> 4u, j = tid & 15u, d0 = j << 3u;
    bool active_h = (h < kv_mul);
    float rmax = -FLT_MAX, rsum = 0.0f;
    float4 o0 = float4(0.0f), o1 = float4(0.0f);

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        int bid = page_table[ulong(b) * ulong(p.max_blocks_per_seq) + ulong(blk_idx)];
        ulong blk_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
        for (uint idx = tid; idx < 512u; idx += 128u) {
            uint tj = idx >> 5u, tc = (idx & 31u) << 2u;
            ulong kv_slot = blk_base + ulong(tj) * per_slot + ulong(kvh) * 128ul + ulong(tc);
            *(threadgroup half4*)(&sK[tj][tc]) = *(device const half4*)(slab_mem + kv_slot);
            *(threadgroup half4*)(&sV[tj][tc]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint t_base = blk_idx << 4u;
        bool valid_tok = (active_h && (t_base + j <= pos));
        float sc = -FLT_MAX;
        if (valid_tok) {
            float dot = 0.0f;
            threadgroup const half4* qp = (threadgroup const half4*)(&sQ[h][0]);
            threadgroup const half4* kp = (threadgroup const half4*)(&sK[j][0]);
            #pragma unroll
            for (uint di = 0u; di < 32u; ++di) dot = kont_seq_fma4(dot, qp[di], kp[di]);
            sc = dot * score_scale;
        }
        float m_blk = sc;
        m_blk = max(m_blk, simd_shuffle_xor(m_blk, 1));
        m_blk = max(m_blk, simd_shuffle_xor(m_blk, 2));
        m_blk = max(m_blk, simd_shuffle_xor(m_blk, 4));
        m_blk = max(m_blk, simd_shuffle_xor(m_blk, 8));
        bool had_prev = (rsum > 0.0f);
        float new_max = (m_blk > rmax) ? m_blk : rmax;
        float scale_old = (active_h && had_prev) ? exp2(rmax - new_max) : 0.0f;
        float pw = valid_tok ? exp2(sc - new_max) : 0.0f;
        sPh[h][j] = half(pw);
        float p2 = pw + simd_shuffle_down(pw, 1);
        float p4 = p2 + simd_shuffle_down(p2, 2);
        float p8 = p4 + simd_shuffle_down(p4, 4);
        float l_blk = simd_shuffle(p8 + simd_shuffle_down(p8, 8), (lane & 16u));
        if (active_h) {
            rmax = new_max;
            rsum = rsum * scale_old + l_blk;
            if (had_prev && scale_old != 1.0f) { o0 *= scale_old; o1 *= scale_old; }
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);

        if (active_h) {
            #pragma unroll
            for (uint tj = 0u; tj < 16u; ++tj) {
                float pf = float(sPh[h][tj]);
                o0 = fma(pf, float4(*(threadgroup const half4*)(&sV[tj][d0 + 0u])), o0);
                o1 = fma(pf, float4(*(threadgroup const half4*)(&sV[tj][d0 + 4u])), o1);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (active_h) {
        if (j == 0u) split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + h)] = float2(rmax, rsum);
        ulong o_base = (ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0 + h) * 128ul + ulong(d0);
        *(device float4*)(split_O + o_base + 0ul) = o0;
        *(device float4*)(split_O + o_base + 4ul) = o1;
    }
}

// 8-SG (256 thr, MaxThr=896) COW2 seqfma D=128: shares COW sK/sV across 2 peers
// with 1 peer/thread (zero register spill); 3.38x B=2, 1.65x B=4, 1.72x B=8, 1.74x B=16.
kernel void kont_msl_flash_gqa_h16_s32_cow2_8sg_seqfma_d128(
    device const float* Q          [[buffer(0)]],
    device const half*  slab_mem   [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    uint kvh = tgid.x, b0 = tgid.y * 2u, split = tgid.z;
    if (b0 >= p.B || kvh >= p.n_kv_heads) return;
    uint rem = min(2u, p.B - b0);
    uint kv_mul = p.n_heads / p.n_kv_heads, h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(128.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV), per_slot = 2ul * ulong(p.KV);

    uint pos0 = positions[b0], pos1 = (rem > 1u) ? positions[b0 + 1u] : 0u;
    uint max_blk = max(pos0, pos1) >> 4u;
    if (split > max_blk) {
        if (tid < kv_mul) {
            split_MS[(ulong(b0) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + tid)] = float2(-FLT_MAX, 0.0f);
            if (rem > 1u) split_MS[(ulong(b0 + 1u) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + tid)] = float2(-FLT_MAX, 0.0f);
        }
        return;
    }

    threadgroup half sQ[2][8][128];
    threadgroup half sK[16][132];
    threadgroup half sV[16][132];
    threadgroup half sPh[2][8][16];
    threadgroup int  sBids[2];

    uint peer = tid >> 7u;
    uint ltid = tid & 127u;
    uint b = b0 + peer;
    bool active_peer = (peer < rem);
    uint my_pos = (peer == 0u) ? pos0 : pos1;

    for (uint idx = tid; idx < 512u; idx += 256u) {
        uint pr = idx >> 8u, hr = (idx >> 5u) & 7u, c = (idx & 31u) << 2u;
        *(threadgroup half4*)(&sQ[pr][hr][c]) = (pr < rem && hr < kv_mul)
            ? half4(clamp(*(device const float4*)(Q + ulong(b0 + pr) * ulong(p.H) + ulong(h0 + hr) * 128ul + ulong(c)), -65504.0f, 65504.0f))
            : half4(0.0h);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    uint h = ltid >> 4u, j = ltid & 15u, d0 = j << 3u;
    bool active_h = (active_peer && h < kv_mul);
    float rmax = -FLT_MAX, rsum = 0.0f;
    float4 o0 = float4(0.0f), o1 = float4(0.0f);

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        uint t_base = blk_idx << 4u;
        if (tid < 2u) {
            uint p_i = (tid == 0u) ? pos0 : pos1;
            sBids[tid] = (tid < rem && t_base <= p_i) ? page_table[ulong(b0 + tid) * ulong(p.max_blocks_per_seq) + ulong(blk_idx)] : -1;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        int b_id0 = sBids[0], b_id1 = sBids[1];
        uint n_passes = (b_id0 >= 0 && b_id1 >= 0 && b_id0 != b_id1) ? 2u : 1u;
        for (uint pass = 0u; pass < n_passes; ++pass) {
            int cur_bid = (pass == 0u) ? ((b_id0 >= 0) ? b_id0 : b_id1) : b_id1;
            if (cur_bid < 0) continue;
            ulong blk_base = ulong(cur_bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
            for (uint idx = tid; idx < 512u; idx += 256u) {
                uint tj = idx >> 5u, tc = (idx & 31u) << 2u;
                ulong kv_slot = blk_base + ulong(tj) * per_slot + ulong(kvh) * 128ul + ulong(tc);
                *(threadgroup half4*)(&sK[tj][tc]) = *(device const half4*)(slab_mem + kv_slot);
                *(threadgroup half4*)(&sV[tj][tc]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);

            bool my_turn = (active_h && sBids[peer] == cur_bid);
            bool valid_tok = (my_turn && (t_base + j <= my_pos));
            float sc = -FLT_MAX;
            if (valid_tok) {
                float dot = 0.0f;
                threadgroup const half4* qp = (threadgroup const half4*)(&sQ[peer][h][0]);
                threadgroup const half4* kp = (threadgroup const half4*)(&sK[j][0]);
                #pragma unroll
                for (uint di = 0u; di < 32u; ++di) dot = kont_seq_fma4(dot, qp[di], kp[di]);
                sc = dot * score_scale;
            }
            float m_blk = sc;
            m_blk = max(m_blk, simd_shuffle_xor(m_blk, 1));
            m_blk = max(m_blk, simd_shuffle_xor(m_blk, 2));
            m_blk = max(m_blk, simd_shuffle_xor(m_blk, 4));
            m_blk = max(m_blk, simd_shuffle_xor(m_blk, 8));
            bool had_prev = (rsum > 0.0f);
            float new_max = (m_blk > rmax) ? m_blk : rmax;
            float scale_old = (my_turn && had_prev) ? exp2(rmax - new_max) : 0.0f;
            float pw = valid_tok ? exp2(sc - new_max) : 0.0f;
            sPh[peer][h][j] = half(pw);
            float p2 = pw + simd_shuffle_down(pw, 1);
            float p4 = p2 + simd_shuffle_down(p2, 2);
            float p8 = p4 + simd_shuffle_down(p4, 4);
            float l_blk = simd_shuffle(p8 + simd_shuffle_down(p8, 8), (lane & 16u));
            if (my_turn) {
                rmax = new_max;
                rsum = rsum * scale_old + l_blk;
                if (had_prev && scale_old != 1.0f) { o0 *= scale_old; o1 *= scale_old; }
            }
            simdgroup_barrier(mem_flags::mem_threadgroup);

            if (my_turn) {
                #pragma unroll
                for (uint tj = 0u; tj < 16u; ++tj) {
                    float pf = float(sPh[peer][h][tj]);
                    o0 = fma(pf, float4(*(threadgroup const half4*)(&sV[tj][d0 + 0u])), o0);
                    o1 = fma(pf, float4(*(threadgroup const half4*)(&sV[tj][d0 + 4u])), o1);
                }
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
    }
    if (active_h) {
        if (j == 0u) split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + h)] = float2(rmax, rsum);
        ulong o_base = (ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0 + h) * 128ul + ulong(d0);
        *(device float4*)(split_O + o_base + 0ul) = o0;
        *(device float4*)(split_O + o_base + 4ul) = o1;
    }
}

// 4-SG (128 thr, MaxThr=1024, 5.5 KB TG) 1row seqfma D=64: 2.92x B=1, 1.93x B=4, 1.58x B=8.
kernel void kont_msl_flash_gqa_h16_s32_1row_4sg_seqfma_d64(
    device const float* Q          [[buffer(0)]],
    device const half*  slab_mem   [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       split_O    [[buffer(4)]],
    device float2*      split_MS   [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    uint kvh = tgid.x, b = tgid.y, split = tgid.z;
    if (b >= p.B || kvh >= p.n_kv_heads) return;
    uint kv_mul = p.n_heads / p.n_kv_heads, h0 = kvh * kv_mul;
    float score_scale = 1.4426950408889634f / sqrt(64.0f);
    ulong per_layer = ulong(p.tokens_per_block) * 2ul * ulong(p.KV), per_slot = 2ul * ulong(p.KV);
    uint pos = positions[b], max_blk = pos >> 4u;
    if (split > max_blk) {
        if (tid < kv_mul) split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + tid)] = float2(-FLT_MAX, 0.0f);
        return;
    }
    threadgroup half sQ[8][64];
    threadgroup half sK[16][68];
    threadgroup half sV[16][68];
    threadgroup half sPh[8][16];

    {
        uint r = tid >> 4u, c = (tid & 15u) << 2u;
        *(threadgroup half4*)(&sQ[r][c]) = (r < kv_mul)
            ? half4(clamp(*(device const float4*)(Q + ulong(b) * ulong(p.H) + ulong(h0 + r) * 64ul + ulong(c)), -65504.0f, 65504.0f))
            : half4(0.0h);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    uint h = tid >> 4u, j = tid & 15u, d0 = j << 2u;
    bool active_h = (h < kv_mul);
    float rmax = -FLT_MAX, rsum = 0.0f;
    float4 o0 = float4(0.0f);

    for (uint blk_idx = split; blk_idx <= max_blk; blk_idx += kont_flash_splits) {
        int bid = page_table[ulong(b) * ulong(p.max_blocks_per_seq) + ulong(blk_idx)];
        ulong blk_base = ulong(bid) * ulong(p.block_stride_elems) + ulong(p.layer) * per_layer;
        for (uint idx = tid; idx < 256u; idx += 128u) {
            uint tj = idx >> 4u, tc = (idx & 15u) << 2u;
            ulong kv_slot = blk_base + ulong(tj) * per_slot + ulong(kvh) * 64ul + ulong(tc);
            *(threadgroup half4*)(&sK[tj][tc]) = *(device const half4*)(slab_mem + kv_slot);
            *(threadgroup half4*)(&sV[tj][tc]) = *(device const half4*)(slab_mem + kv_slot + ulong(p.KV));
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint t_base = blk_idx << 4u;
        bool valid_tok = (active_h && (t_base + j <= pos));
        float sc = -FLT_MAX;
        if (valid_tok) {
            float dot = 0.0f;
            threadgroup const half4* qp = (threadgroup const half4*)(&sQ[h][0]);
            threadgroup const half4* kp = (threadgroup const half4*)(&sK[j][0]);
            #pragma unroll
            for (uint di = 0u; di < 16u; ++di) dot = kont_seq_fma4(dot, qp[di], kp[di]);
            sc = dot * score_scale;
        }
        float m_blk = sc;
        m_blk = max(m_blk, simd_shuffle_xor(m_blk, 1));
        m_blk = max(m_blk, simd_shuffle_xor(m_blk, 2));
        m_blk = max(m_blk, simd_shuffle_xor(m_blk, 4));
        m_blk = max(m_blk, simd_shuffle_xor(m_blk, 8));
        bool had_prev = (rsum > 0.0f);
        float new_max = (m_blk > rmax) ? m_blk : rmax;
        float scale_old = (active_h && had_prev) ? exp2(rmax - new_max) : 0.0f;
        float pw = valid_tok ? exp2(sc - new_max) : 0.0f;
        sPh[h][j] = half(pw);
        float p2 = pw + simd_shuffle_down(pw, 1);
        float p4 = p2 + simd_shuffle_down(p2, 2);
        float p8 = p4 + simd_shuffle_down(p4, 4);
        float l_blk = simd_shuffle(p8 + simd_shuffle_down(p8, 8), (lane & 16u));
        if (active_h) {
            rmax = new_max;
            rsum = rsum * scale_old + l_blk;
            if (had_prev && scale_old != 1.0f) o0 *= scale_old;
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);

        if (active_h) {
            #pragma unroll
            for (uint tj = 0u; tj < 16u; ++tj) {
                float pf = float(sPh[h][tj]);
                o0 = fma(pf, float4(*(threadgroup const half4*)(&sV[tj][d0])), o0);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (active_h) {
        if (j == 0u) split_MS[(ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.n_heads) + ulong(h0 + h)] = float2(rmax, rsum);
        ulong o_base = (ulong(b) * ulong(kont_flash_splits) + ulong(split)) * ulong(p.H) + ulong(h0 + h) * 64ul + ulong(d0);
        *(device float4*)(split_O + o_base) = o0;
    }
}
)";

#endif /* KONTINUUM_METAL_SHADERS_FLASH_GQA_SEQFMA_H */
