/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage VII (ADR-0057) 27B Main-Battlefield Apple Silicon Metal Hybrid-SSM
 * Kernels (`shaders_hybrid_ssm_27b.h`):
 *   1. `kont_msl_ssm_f32_ab_bm8_0ulp`: 0-ULP batch-invariant BM=8 tiled F32
 *      `w_a + w_b` projection (8x less weight DRAM, literal `memcmp == 0` with B=1).
 *   2. `kont_msl_ssm_f32_ab_amx32`: FastCommodity 32x32 FP32 AMX `w_a + w_b`
 *      for large prefill `B >= 96` (up to 6.61x speedup, `err <= 1.2e-5`).
 *   3. `kont_msl_ssm_conv1d_d4_par_0ulp` + `kont_msl_ssm_conv1d_d4_flush_0ulp`:
 *      100% data-race-free parallel 0-ULP `d_conv=4` float4 Conv1d + SiLU across
 *      all B tokens (literal `memcmp == 0` with B=1, 2.9x--3.6x speedup).
 *   4. `kont_msl_ssm_deltanet_chunk16_d128_amx`: FastCommodity Column-Partitioned
 *      100% FP32 register-resident `S[16][2]` (`simdgroup_float8x8`), stride-132
 *      bank-conflict-free (26.25 KiB <= 32 KiB TG SRAM) Chunkwise-16 Parallel WY
 *      AMX Gated DeltaNet (`d_k=d_v=128`, F32/F16/Q8_0 state modes, Lean Thm 116
 *      block-boundary flush, 4.0x--5.7x speedup, `O_err <= 6.6e-7`, `S_err <= 1e-8`).
 */

#ifndef KONTINUUM_SHADERS_HYBRID_SSM_27B_H
#define KONTINUUM_SHADERS_HYBRID_SSM_27B_H

static NSString *const kKontinuumMslHybridSsm27bPart = @R"(
#include <metal_simdgroup_matrix>

/* 1A. 0-ULP Batch-Invariant BM=8 Tiled F32 (w_a, w_b): literal memcmp == 0 with B=1!
 *     Grid: (2 * n_h, ceil(B / 8), 1), TG: (128, 1, 1). */
kernel void kont_msl_ssm_f32_ab_bm8_0ulp(
    device const float4*      A    [[buffer(0)]],
    device const float4*      Wa   [[buffer(1)]],
    device const float4*      Wb   [[buffer(2)]],
    device float*             Ca   [[buffer(3)]],
    device float*             Cb   [[buffer(4)]],
    constant SsmAbKparParams& p    [[buffer(5)]],
    uint2                     tgid [[threadgroup_position_in_grid]],
    uint                      tid  [[thread_index_in_threadgroup]],
    uint                      sg   [[simdgroup_index_in_threadgroup]],
    uint                      lane [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 8u;
    uint g  = tgid.x;
    if (b0 >= p.B || g >= 2u * p.n_h) return;
    uint is_b = (g >= p.n_h) ? 1u : 0u;
    uint row  = is_b ? (g - p.n_h) : g;
    uint nb_r = min(8u, p.B - b0);

    device const float4* wrow = (is_b ? Wb : Wa) + ulong(row) * ulong(p.K4);
    float4 acc[8];
    for (uint r = 0u; r < 8u; ++r) acc[r] = float4(0.0f);

    if (nb_r == 8u) {
        device const float4* a0 = A + ulong(b0 + 0u) * ulong(p.K4);
        device const float4* a1 = A + ulong(b0 + 1u) * ulong(p.K4);
        device const float4* a2 = A + ulong(b0 + 2u) * ulong(p.K4);
        device const float4* a3 = A + ulong(b0 + 3u) * ulong(p.K4);
        device const float4* a4 = A + ulong(b0 + 4u) * ulong(p.K4);
        device const float4* a5 = A + ulong(b0 + 5u) * ulong(p.K4);
        device const float4* a6 = A + ulong(b0 + 6u) * ulong(p.K4);
        device const float4* a7 = A + ulong(b0 + 7u) * ulong(p.K4);
        for (uint i = tid; i < p.K4; i += 128u) {
            float4 wv = wrow[i];
            acc[0] = fma(a0[i], wv, acc[0]);
            acc[1] = fma(a1[i], wv, acc[1]);
            acc[2] = fma(a2[i], wv, acc[2]);
            acc[3] = fma(a3[i], wv, acc[3]);
            acc[4] = fma(a4[i], wv, acc[4]);
            acc[5] = fma(a5[i], wv, acc[5]);
            acc[6] = fma(a6[i], wv, acc[6]);
            acc[7] = fma(a7[i], wv, acc[7]);
        }
    } else {
        for (uint i = tid; i < p.K4; i += 128u) {
            float4 wv = wrow[i];
            for (uint r = 0u; r < nb_r; ++r) {
                acc[r] = fma(A[ulong(b0 + r) * ulong(p.K4) + i], wv, acc[r]);
            }
        }
    }

    threadgroup float sh[8][4];
    for (uint r = 0u; r < nb_r; ++r) {
        float s = simd_sum((acc[r].x + acc[r].y) + (acc[r].z + acc[r].w));
        if (lane == 0u) sh[r][sg] = s;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid < nb_r) {
        float tot = (sh[tid][0] + sh[tid][1]) + (sh[tid][2] + sh[tid][3]);
        ulong out_idx = ulong(b0 + tid) * ulong(p.n_h) + ulong(row);
        if (is_b != 0u) Cb[out_idx] = tot;
        else            Ca[out_idx] = tot;
    }
}

/* 1B. FastCommodity 32x32 FP32 AMX (w_a, w_b) for B >= 96.
 *     Grid: (ceil(2 * n_h / 32), ceil(B / 32), 1), TG: (128, 1, 1). */
kernel void kont_msl_ssm_f32_ab_amx32(
    device const float*       A    [[buffer(0)]],
    device const float*       Wa   [[buffer(1)]],
    device const float*       Wb   [[buffer(2)]],
    device float*             Ca   [[buffer(3)]],
    device float*             Cb   [[buffer(4)]],
    constant SsmAbKparParams& p    [[buffer(5)]],
    uint2                     tgid [[threadgroup_position_in_grid]],
    uint                      tid  [[thread_index_in_threadgroup]],
    uint                      sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 32u;
    const uint g0 = tgid.x * 32u;
    const uint K  = p.K4 * 4u;
    const uint G2 = p.n_h * 2u;
    if (b0 >= p.B || g0 >= G2) return;

    threadgroup float sA[32][36];
    threadgroup float sW[32][36];
    simdgroup_float8x8 acc[2][2];
    for (uint i = 0u; i < 2u; ++i)
        for (uint j = 0u; j < 2u; ++j)
            acc[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    const uint sg_r = (sg >> 1u) * 16u;
    const uint sg_c = (sg & 1u) * 16u;
    const uint ld_r = tid >> 2u;
    const uint ld_c = (tid & 3u) * 8u;
    const uint bg = b0 + ld_r;
    const uint gg = g0 + ld_r;
    const bool valid_a = (bg < p.B);
    const bool valid_w = (gg < G2);
    const uint is_b = (gg >= p.n_h) ? 1u : 0u;
    const uint wrow_idx = is_b ? (gg - p.n_h) : gg;
    device const float* a_ptr = valid_a ? (A + ulong(bg) * ulong(K)) : A;
    device const float* w_ptr = valid_w ? ((is_b ? Wb : Wa) + ulong(wrow_idx) * ulong(K)) : Wa;

    for (uint k0 = 0u; k0 < K; k0 += 32u) {
        if (valid_a && (k0 + ld_c + 7u < K)) {
            *(threadgroup float4*)(&sA[ld_r][ld_c + 0u]) = *(device const float4*)(a_ptr + k0 + ld_c + 0u);
            *(threadgroup float4*)(&sA[ld_r][ld_c + 4u]) = *(device const float4*)(a_ptr + k0 + ld_c + 4u);
        } else {
            for (uint x = 0u; x < 8u; ++x)
                sA[ld_r][ld_c + x] = (valid_a && (k0 + ld_c + x < K)) ? a_ptr[k0 + ld_c + x] : 0.0f;
        }
        if (valid_w && (k0 + ld_c + 7u < K)) {
            *(threadgroup float4*)(&sW[ld_r][ld_c + 0u]) = *(device const float4*)(w_ptr + k0 + ld_c + 0u);
            *(threadgroup float4*)(&sW[ld_r][ld_c + 4u]) = *(device const float4*)(w_ptr + k0 + ld_c + 4u);
        } else {
            for (uint x = 0u; x < 8u; ++x)
                sW[ld_r][ld_c + x] = (valid_w && (k0 + ld_c + x < K)) ? w_ptr[k0 + ld_c + x] : 0.0f;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 am0, am1, wm0, wm1;
            simdgroup_load(am0, &sA[sg_r + 0u][ks], 36);
            simdgroup_load(am1, &sA[sg_r + 8u][ks], 36);
            simdgroup_load(wm0, &sW[sg_c + 0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(wm1, &sW[sg_c + 8u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc[0][0], am0, wm0, acc[0][0]);
            simdgroup_multiply_accumulate(acc[0][1], am0, wm1, acc[0][1]);
            simdgroup_multiply_accumulate(acc[1][0], am1, wm0, acc[1][0]);
            simdgroup_multiply_accumulate(acc[1][1], am1, wm1, acc[1][1]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    simdgroup_store(acc[0][0], &sA[sg_r + 0u][sg_c + 0u], 36);
    simdgroup_store(acc[0][1], &sA[sg_r + 0u][sg_c + 8u], 36);
    simdgroup_store(acc[1][0], &sA[sg_r + 8u][sg_c + 0u], 36);
    simdgroup_store(acc[1][1], &sA[sg_r + 8u][sg_c + 8u], 36);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint x = 0u; x < 8u; ++x) {
        uint gc = g0 + ld_c + x;
        if (valid_a && gc < G2) {
            uint ob = (gc >= p.n_h) ? 1u : 0u;
            uint orow = ob ? (gc - p.n_h) : gc;
            ulong oidx = ulong(bg) * ulong(p.n_h) + ulong(orow);
            if (ob) Cb[oidx] = sA[ld_r][ld_c + x];
            else    Ca[oidx] = sA[ld_r][ld_c + x];
        }
    }
}

/* 2A. Parallel 0-ULP d_conv=4 Float4 Conv1d + SiLU (READ-ONLY on slab -> 100% race-free!).
 *     Grid: (ceil(D_qkv / 256), max_chain_len, n_chains), TG: (64, 1, 1). */
kernel void kont_msl_ssm_conv1d_d4_par_0ulp(
    device const float* qkv_in         [[buffer(0)]],
    device const float* conv_w         [[buffer(1)]],
    device float*       qkv_act        [[buffer(2)]],
    device const float* slab_layer_f32 [[buffer(3)]],
    device const int*   page_table     [[buffer(4)]],
    device const uint*  positions      [[buffer(5)]],
    device const uint*  chain_offsets  [[buffer(6)]],
    device const uint*  chain_rows     [[buffer(7)]],
    constant SsmLayerParams& p         [[buffer(8)]],
    device const int*   ssm_slots      [[buffer(9)]],
    uint3 tgid                         [[threadgroup_position_in_grid]],
    uint  tid                          [[thread_index_in_threadgroup]])
{
    uint c4 = (tgid.x * 64u + tid) * 4u;
    uint t  = tgid.y;
    uint g  = tgid.z;
    if (c4 >= p.D_qkv || g >= p.n_chains) return;
    uint c_start = chain_offsets[g];
    uint c_end   = chain_offsets[g + 1u];
    if (t >= (c_end - c_start)) return;

    uint idx = c_start + t;
    uint b   = chain_rows[idx];

    float4 cw0 = *(device const float4*)(conv_w + ulong(c4 + 0u) * 4ul);
    float4 cw1 = *(device const float4*)(conv_w + ulong(c4 + 1u) * 4ul);
    float4 cw2 = *(device const float4*)(conv_w + ulong(c4 + 2u) * 4ul);
    float4 cw3 = *(device const float4*)(conv_w + ulong(c4 + 3u) * 4ul);
    float4 w0 = float4(cw0.x, cw1.x, cw2.x, cw3.x);
    float4 w1 = float4(cw0.y, cw1.y, cw2.y, cw3.y);
    float4 w2 = float4(cw0.z, cw1.z, cw2.z, cw3.z);
    float4 w3 = float4(cw0.w, cw1.w, cw2.w, cw3.w);

    float4 r0 = float4(0.0f), r1 = float4(0.0f), r2 = float4(0.0f);
    if (t < 3u) {
        uint b0 = chain_rows[c_start];
        uint pos0 = positions[b0];
        float4 h0 = float4(0.0f), h1 = float4(0.0f), h2 = float4(0.0f);
        if (pos0 > 0u) {
            int src_bid = ssm_resolve_src_bid(page_table, ssm_slots, b0, pos0, p);
            device const float* src = slab_layer_f32 + ulong(src_bid) * ulong(p.block_stride_f32) + ulong(c4) * 3ul;
            h0 = float4(src[0], src[3], src[6], src[9]);
            h1 = float4(src[1], src[4], src[7], src[10]);
            h2 = float4(src[2], src[5], src[8], src[11]);
        }
        if (t == 0u) {
            r0 = h0; r1 = h1; r2 = h2;
        } else if (t == 1u) {
            r0 = h1; r1 = h2;
            r2 = *(device const float4*)(qkv_in + ulong(chain_rows[c_start + 0u]) * ulong(p.D_qkv) + ulong(c4));
        } else {
            r0 = h2;
            r1 = *(device const float4*)(qkv_in + ulong(chain_rows[c_start + 0u]) * ulong(p.D_qkv) + ulong(c4));
            r2 = *(device const float4*)(qkv_in + ulong(chain_rows[c_start + 1u]) * ulong(p.D_qkv) + ulong(c4));
        }
    } else {
        r0 = *(device const float4*)(qkv_in + ulong(chain_rows[idx - 3u]) * ulong(p.D_qkv) + ulong(c4));
        r1 = *(device const float4*)(qkv_in + ulong(chain_rows[idx - 2u]) * ulong(p.D_qkv) + ulong(c4));
        r2 = *(device const float4*)(qkv_in + ulong(chain_rows[idx - 1u]) * ulong(p.D_qkv) + ulong(c4));
    }

    float4 x_cur = *(device const float4*)(qkv_in + ulong(b) * ulong(p.D_qkv) + ulong(c4));
    float4 acc = r0 * w0;
    acc = acc + r1 * w1;
    acc = acc + r2 * w2;
    acc = acc + x_cur * w3;
    *(device float4*)(qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(c4)) =
        float4(ssm_silu(acc.x), ssm_silu(acc.y), ssm_silu(acc.z), ssm_silu(acc.w));
}

inline void ssm_conv1d_d4_flush_at(device const float* qkv_in, device float* slab_layer_f32,
                                   device const int* page_table, device const uint* positions,
                                   device const uint* chain_rows, device const int* ssm_slots,
                                   constant SsmLayerParams& p, uint c4, uint c_start, uint t,
                                   float4 h1, float4 h2) {
    uint idx = c_start + t;
    uint b   = chain_rows[idx];
    uint pos = positions[b];
    float4 x2 = *(device const float4*)(qkv_in + ulong(b) * ulong(p.D_qkv) + ulong(c4));
    float4 x1 = (t >= 1u) ? *(device const float4*)(qkv_in + ulong(chain_rows[idx - 1u]) * ulong(p.D_qkv) + ulong(c4)) : h2;
    float4 x0 = (t >= 2u) ? *(device const float4*)(qkv_in + ulong(chain_rows[idx - 2u]) * ulong(p.D_qkv) + ulong(c4))
                          : ((t == 1u) ? h2 : h1);
    int dst_bid = ssm_resolve_dst_bid(page_table, ssm_slots, b, pos, p);
    device float* dst = slab_layer_f32 + ulong(dst_bid) * ulong(p.block_stride_f32) + ulong(c4) * 3ul;
    dst[0] = x0.x; dst[1] = x1.x; dst[2] = x2.x;
    dst[3] = x0.y; dst[4] = x1.y; dst[5] = x2.y;
    dst[6] = x0.z; dst[7] = x1.z; dst[8] = x2.z;
    dst[9] = x0.w; dst[10]= x1.w; dst[11]= x2.w;
}

/* 2B. Race-Free Conv1d d_conv=4 Checkpoint Flush (runs after par_0ulp finishes).
 *     Flushes strictly at coupled block boundaries + chain end.
 *     Grid: (ceil(D_qkv / 256), n_chains, 1), TG: (64, 1, 1). */
kernel void kont_msl_ssm_conv1d_d4_flush_0ulp(
    device const float* qkv_in         [[buffer(0)]],
    device float*       slab_layer_f32 [[buffer(1)]],
    device const int*   page_table     [[buffer(2)]],
    device const uint*  positions      [[buffer(3)]],
    device const uint*  chain_offsets  [[buffer(4)]],
    device const uint*  chain_rows     [[buffer(5)]],
    constant SsmLayerParams& p         [[buffer(6)]],
    device const int*   ssm_slots      [[buffer(7)]],
    uint2 tgid                         [[threadgroup_position_in_grid]],
    uint  tid                          [[thread_index_in_threadgroup]])
{
    uint c4 = (tgid.x * 64u + tid) * 4u;
    uint g  = tgid.y;
    if (c4 >= p.D_qkv || g >= p.n_chains) return;
    uint c_start = chain_offsets[g];
    uint c_end   = chain_offsets[g + 1u];
    if (c_start >= c_end) return;
    uint c_len = c_end - c_start;

    /* Load initial ring (h1, h2) once before any overwrite (needed if any flush occurs at t < 2). */
    float4 h1 = float4(0.0f), h2 = float4(0.0f);
    uint b0 = chain_rows[c_start];
    uint pos0 = positions[b0];
    if (pos0 > 0u) {
        int src_bid = ssm_resolve_src_bid(page_table, ssm_slots, b0, pos0, p);
        device const float* src = slab_layer_f32 + ulong(src_bid) * ulong(p.block_stride_f32) + ulong(c4) * 3ul;
        h1 = float4(src[1], src[4], src[7], src[10]);
        h2 = float4(src[2], src[5], src[8], src[11]);
    }

    if (p.decoupled_ssm == 0u) {
        uint first_rem = (p.tokens_per_block - 1u) - (pos0 % p.tokens_per_block);
        for (uint t = first_rem; t + 1u < c_len; t += p.tokens_per_block) {
            ssm_conv1d_d4_flush_at(qkv_in, slab_layer_f32, page_table, positions, chain_rows, ssm_slots, p, c4, c_start, t, h1, h2);
        }
    }
    ssm_conv1d_d4_flush_at(qkv_in, slab_layer_f32, page_table, positions, chain_rows, ssm_slots, p, c4, c_start, c_len - 1u, h1, h2);
}

/* 3. FastCommodity Column-Partitioned FP32 Register-Resident Chunkwise-16 WY AMX Gated DeltaNet
 *    (`d_k = d_v = 128`, F32/F16/Q8_0 state modes, Lean Thm 116 block-boundary flush).
 *    Grid: (n_heads, n_chains, 1), TG: (256, 1, 1) (8 simdgroups).
 *    TG SRAM = 26.25 KiB <= 32 KiB (stride=132 floats -> zero bank conflicts). */
inline void ssm_d128_amx_store_state(device uchar* dst_reg, uint h, uint n_heads, uint state_mode,
                                     uint tid, uint sg, uint lane, uint col0,
                                     threadgroup float sW[16][132],
                                     thread const simdgroup_float8x8 S[16][2]) {
    if (state_mode == 0u) {
        device float* s32 = (device float*)(dst_reg + ulong(h) * 65536ul);
        for (uint k = 0u; k < 16u; ++k) {
            simdgroup_store(S[k][0], s32 + ulong(k * 8u) * 128ul + col0 + 0u, 128);
            simdgroup_store(S[k][1], s32 + ulong(k * 8u) * 128ul + col0 + 8u, 128);
        }
    } else if (state_mode == 1u) {
        for (uint kb = 0u; kb < 8u; ++kb) {
            simdgroup_store(S[kb * 2u + 0u][0], &sW[0u][col0 + 0u], 132);
            simdgroup_store(S[kb * 2u + 0u][1], &sW[0u][col0 + 8u], 132);
            simdgroup_store(S[kb * 2u + 1u][0], &sW[8u][col0 + 0u], 132);
            simdgroup_store(S[kb * 2u + 1u][1], &sW[8u][col0 + 8u], 132);
            threadgroup_barrier(mem_flags::mem_threadgroup);
            for (uint rt = 0u; rt < 2u; ++rt) {
                uint r = sg * 2u + rt;
                uint gr = kb * 16u + r;
                device half4* s16 = (device half4*)(dst_reg + ulong(h) * 32768ul) + ulong(gr) * 32ul;
                s16[lane] = half4(*(threadgroup float4*)(&sW[r][lane * 4u]));
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
    } else {
        device char* s_q8 = (device char*)(dst_reg + ulong(h) * 16384ul);
        device half* s_sc = (device half*)(dst_reg + ulong(n_heads) * 16384ul) + ulong(h) * 256ul;
        for (uint q = 0u; q < 2u; ++q) {
            float amax = 0.0f;
            for (uint kb = 0u; kb < 4u; ++kb) {
                uint k0 = q * 8u + kb * 2u;
                simdgroup_store(S[k0 + 0u][0], &sW[0u][col0 + 0u], 132);
                simdgroup_store(S[k0 + 0u][1], &sW[0u][col0 + 8u], 132);
                simdgroup_store(S[k0 + 1u][0], &sW[8u][col0 + 0u], 132);
                simdgroup_store(S[k0 + 1u][1], &sW[8u][col0 + 8u], 132);
                threadgroup_barrier(mem_flags::mem_threadgroup);
                if (tid < 128u) {
                    for (uint r = 0u; r < 16u; ++r) amax = fmax(amax, fabs(sW[r][tid]));
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
            float inv_sc = (amax > 1e-12f) ? (127.0f / amax) : 0.0f;
            if (tid < 128u) s_sc[ulong(q) * 128ul + ulong(tid)] = half(amax * (1.0f / 127.0f));
            for (uint kb = 0u; kb < 4u; ++kb) {
                uint k0 = q * 8u + kb * 2u;
                simdgroup_store(S[k0 + 0u][0], &sW[0u][col0 + 0u], 132);
                simdgroup_store(S[k0 + 0u][1], &sW[0u][col0 + 8u], 132);
                simdgroup_store(S[k0 + 1u][0], &sW[8u][col0 + 0u], 132);
                simdgroup_store(S[k0 + 1u][1], &sW[8u][col0 + 8u], 132);
                threadgroup_barrier(mem_flags::mem_threadgroup);
                if (tid < 128u) {
                    uint r_base = q * 64u + kb * 16u;
                    for (uint r = 0u; r < 16u; ++r) {
                        float v = clamp(rint(sW[r][tid] * inv_sc), -127.0f, 127.0f);
                        s_q8[ulong(r_base + r) * 128ul + ulong(tid)] = char(int(v));
                    }
                }
                threadgroup_barrier(mem_flags::mem_threadgroup);
            }
        }
    }
}

kernel void kont_msl_ssm_deltanet_chunk16_d128_amx(
    device const float* qkv_act        [[buffer(0)]],
    device const float* z_all          [[buffer(1)]],
    device const float* a_all          [[buffer(2)]],
    device const float* b_all          [[buffer(3)]],
    device const float* a_bias         [[buffer(4)]],
    device const float* norm_w         [[buffer(5)]],
    device float*       o_all          [[buffer(6)]],
    device float*       slab_layer_f32 [[buffer(7)]],
    device const int*   page_table     [[buffer(8)]],
    device const uint*  positions      [[buffer(9)]],
    device const uint*  chain_offsets  [[buffer(10)]],
    device const uint*  chain_rows     [[buffer(11)]],
    constant SsmLayerParams& p         [[buffer(12)]],
    device const float* a_scale        [[buffer(13)]],
    device const int*   ssm_slots      [[buffer(14)]],
    uint2 tgid                         [[threadgroup_position_in_grid]],
    uint  tid                          [[thread_index_in_threadgroup]],
    uint  lane                         [[thread_index_in_simdgroup]],
    uint  sg                           [[simdgroup_index_in_threadgroup]])
{
    uint h = tgid.x;
    uint g = tgid.y;
    if (h >= p.n_heads || g >= p.n_chains) return;
    uint c_start = chain_offsets[g];
    uint c_end   = chain_offsets[g + 1u];
    if (c_start >= c_end) return;

    const uint col0 = sg * 16u;
    const uint k_h  = (p.n_k_heads > 0u) ? (h % p.n_k_heads) : h;
    const float q_sc = (p.q_scale_inv_sqrt != 0u) ? (1.0f / sqrt(128.0f)) : 1.0f;
    const float ab_h = a_bias[h];
    const float as_h = (p.has_a_scale != 0u) ? a_scale[h] : 0.0f;
    const ulong conv_bytes = ulong(p.conv_elems) * 4ul;

    threadgroup float sK[16][132];
    threadgroup float sU[16][132];
    threadgroup float sW[16][132];
    threadgroup float sM[16][20];
    threadgroup float sG[16];
    threadgroup float sBeta[16];

    simdgroup_float8x8 S[16][2];

    /* Load initial recurrent state S[h, 128, 128] once per contiguous chain. */
    {
        uint b0 = chain_rows[c_start];
        uint pos0 = positions[b0];
        if (pos0 == 0u) {
            for (uint k = 0u; k < 16u; ++k) {
                S[k][0] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
                S[k][1] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
            }
        } else {
            int src_bid = ssm_resolve_src_bid(page_table, ssm_slots, b0, pos0, p);
            device const uchar* src_reg = (device const uchar*)(slab_layer_f32 + ulong(src_bid) * ulong(p.block_stride_f32)) + conv_bytes;
            if (p.state_mode == 0u) {
                device const float* s32 = (device const float*)(src_reg + ulong(h) * 65536ul);
                for (uint k = 0u; k < 16u; ++k) {
                    simdgroup_load(S[k][0], s32 + ulong(k * 8u) * 128ul + col0 + 0u, 128);
                    simdgroup_load(S[k][1], s32 + ulong(k * 8u) * 128ul + col0 + 8u, 128);
                }
            } else {
                for (uint kb = 0u; kb < 8u; ++kb) {
                    uint r_base = kb * 16u;
                    for (uint rt = 0u; rt < 2u; ++rt) {
                        uint r = sg * 2u + rt;
                        uint gr = r_base + r;
                        if (p.state_mode == 1u) {
                            device const half4* s16 = (device const half4*)(src_reg + ulong(h) * 32768ul) + ulong(gr) * 32ul;
                            *(threadgroup float4*)(&sW[r][lane * 4u]) = float4(s16[lane]);
                        } else {
                            device const char4* sq8 = (device const char4*)(src_reg + ulong(h) * 16384ul) + ulong(gr) * 32ul;
                            device const half4* ssc = (device const half4*)(src_reg + ulong(p.n_heads) * 16384ul)
                                                    + ulong(h) * 64ul + ulong(gr >> 6u) * 32ul;
                            *(threadgroup float4*)(&sW[r][lane * 4u]) = float4(sq8[lane]) * float4(ssc[lane]);
                        }
                    }
                    threadgroup_barrier(mem_flags::mem_threadgroup);
                    simdgroup_load(S[kb * 2u + 0u][0], &sW[0u][col0 + 0u], 132);
                    simdgroup_load(S[kb * 2u + 0u][1], &sW[0u][col0 + 8u], 132);
                    simdgroup_load(S[kb * 2u + 1u][0], &sW[8u][col0 + 0u], 132);
                    simdgroup_load(S[kb * 2u + 1u][1], &sW[8u][col0 + 8u], 132);
                    threadgroup_barrier(mem_flags::mem_threadgroup);
                }
            }
        }
    }

    for (uint c0 = c_start; c0 < c_end; ) {
        uint C = min(16u, c_end - c0);
        if (p.decoupled_ssm == 0u) {
            uint rem = p.tokens_per_block - (positions[chain_rows[c0]] % p.tokens_per_block);
            if (rem < C) C = rem;
        }

        for (uint rt = 0u; rt < 2u; ++rt) {
            uint t = sg * 2u + rt;
            if (t < C) {
                uint b = chain_rows[c0 + t];
                device const float4* k4 = (device const float4*)(qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(p.D_k) + ulong(k_h) * 128ul);
                device const float4* v4 = (device const float4*)(qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(2u * p.D_k) + ulong(h) * 128ul);
                float4 kv = k4[lane];
                float4 vv = v4[lane];
                float inv_k = rsqrt(simd_sum(dot(kv, kv)) + p.rms_eps);
                *(threadgroup float4*)(&sK[t][lane * 4u]) = kv * inv_k;
                float bt = 0.0f;
                if (lane == 0u) {
                    float a_in = a_all[ulong(b) * ulong(p.n_heads) + ulong(h)] + ab_h;
                    sG[t] = (p.has_a_scale != 0u) ? (as_h * ssm_softplus(a_in)) : log(max(ssm_sigmoid(a_in), 1e-30f));
                    bt = ssm_sigmoid(b_all[ulong(b) * ulong(p.n_heads) + ulong(h)]);
                    sBeta[t] = bt;
                }
                bt = simd_broadcast(bt, 0u);
                *(threadgroup float4*)(&sU[t][lane * 4u]) = vv * bt;
            } else {
                *(threadgroup float4*)(&sK[t][lane * 4u]) = float4(0.0f);
                *(threadgroup float4*)(&sU[t][lane * 4u]) = float4(0.0f);
                if (lane == 0u) { sG[t] = 0.0f; sBeta[t] = 0.0f; }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (sg < 4u) {
            uint tr = (sg >> 1u) * 8u, tc = (sg & 1u) * 8u;
            simdgroup_float8x8 kk = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
            for (uint ks = 0u; ks < 128u; ks += 8u) {
                simdgroup_float8x8 am, bm;
                simdgroup_load(am, &sK[tr][ks], 132);
                simdgroup_load(bm, &sK[tc][ks], 132, ulong2(0, 0), true);
                simdgroup_multiply_accumulate(kk, am, bm, kk);
            }
            simdgroup_store(kk, &sM[tr][tc], 20);
        } else if (sg == 4u) {
            float gv = (lane < 16u) ? sG[lane] : 0.0f;
            float gsum = simd_prefix_inclusive_sum(gv);
            if (lane < 16u) sG[lane] = gsum;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint rt = 0u; rt < 2u; ++rt) {
            uint t = sg * 2u + rt;
            float neg_sbe = -(sBeta[t] * exp(sG[t]));
            *(threadgroup float4*)(&sW[t][lane * 4u]) = (*(threadgroup float4*)(&sK[t][lane * 4u])) * neg_sbe;
        }
        {
            uint r = tid >> 4u, c = tid & 15u;
            sM[r][c] = (c < r && r < C) ? (sBeta[r] * exp(sG[r] - sG[c]) * sM[r][c]) : ((r == c) ? 1.0f : 0.0f);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (sg == 0u && lane < 16u) {
            float col_t[16];
            for (uint r = 0u; r < 16u; ++r) col_t[r] = (r == lane) ? 1.0f : 0.0f;
            for (uint r = 1u; r < C; ++r) {
                float acc = 0.0f;
                if (lane < r) {
                    for (uint k = lane; k < r; ++k) acc -= sM[r][k] * col_t[k];
                    col_t[r] = acc;
                }
                sM[r][lane] = col_t[r];
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        simdgroup_float8x8 u00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        simdgroup_float8x8 u01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        simdgroup_float8x8 u10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        simdgroup_float8x8 u11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        simdgroup_float8x8 w00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        simdgroup_float8x8 w01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        simdgroup_float8x8 w10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        simdgroup_float8x8 w11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        for (uint ks = 0u; ks < 16u; ks += 8u) {
            simdgroup_float8x8 t0, t1, v0, v1, k0, k1;
            simdgroup_load(t0, &sM[0u][ks], 20);
            simdgroup_load(t1, &sM[8u][ks], 20);
            simdgroup_load(v0, &sU[ks][col0 + 0u], 132);
            simdgroup_load(v1, &sU[ks][col0 + 8u], 132);
            simdgroup_load(k0, &sW[ks][col0 + 0u], 132);
            simdgroup_load(k1, &sW[ks][col0 + 8u], 132);
            simdgroup_multiply_accumulate(u00, t0, v0, u00);
            simdgroup_multiply_accumulate(u01, t0, v1, u01);
            simdgroup_multiply_accumulate(u10, t1, v0, u10);
            simdgroup_multiply_accumulate(u11, t1, v1, u11);
            simdgroup_multiply_accumulate(w00, t0, k0, w00);
            simdgroup_multiply_accumulate(w01, t0, k1, w01);
            simdgroup_multiply_accumulate(w10, t1, k0, w10);
            simdgroup_multiply_accumulate(w11, t1, k1, w11);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        simdgroup_store(w00, &sW[0u][col0 + 0u], 132);
        simdgroup_store(w01, &sW[0u][col0 + 8u], 132);
        simdgroup_store(w10, &sW[8u][col0 + 0u], 132);
        simdgroup_store(w11, &sW[8u][col0 + 8u], 132);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint k = 0u; k < 16u; ++k) {
            simdgroup_float8x8 wm0, wm1;
            simdgroup_load(wm0, &sW[0u][k * 8u], 132);
            simdgroup_load(wm1, &sW[8u][k * 8u], 132);
            simdgroup_multiply_accumulate(u00, wm0, S[k][0], u00);
            simdgroup_multiply_accumulate(u01, wm0, S[k][1], u01);
            simdgroup_multiply_accumulate(u10, wm1, S[k][0], u10);
            simdgroup_multiply_accumulate(u11, wm1, S[k][1], u11);
        }
        simdgroup_store(u00, &sU[0u][col0 + 0u], 132);
        simdgroup_store(u01, &sU[0u][col0 + 8u], 132);
        simdgroup_store(u10, &sU[8u][col0 + 0u], 132);
        simdgroup_store(u11, &sU[8u][col0 + 8u], 132);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint rt = 0u; rt < 2u; ++rt) {
            uint t = sg * 2u + rt;
            if (t < C) {
                uint b = chain_rows[c0 + t];
                device const float4* q4 = (device const float4*)(qkv_act + ulong(b) * ulong(p.D_qkv) + ulong(k_h) * 128ul);
                float4 qv = q4[lane];
                float inv_q = q_sc * rsqrt(simd_sum(dot(qv, qv)) + p.rms_eps);
                *(threadgroup float4*)(&sW[t][lane * 4u]) = qv * inv_q;
            } else {
                *(threadgroup float4*)(&sW[t][lane * 4u]) = float4(0.0f);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (sg < 4u) {
            uint tr = (sg >> 1u) * 8u, tc = (sg & 1u) * 8u;
            simdgroup_float8x8 qk = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
            for (uint ks = 0u; ks < 128u; ks += 8u) {
                simdgroup_float8x8 am, bm;
                simdgroup_load(am, &sW[tr][ks], 132);
                simdgroup_load(bm, &sK[tc][ks], 132, ulong2(0, 0), true);
                simdgroup_multiply_accumulate(qk, am, bm, qk);
            }
            simdgroup_store(qk, &sM[tr][tc], 20);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        const float g_last = sG[C - 1u];
        {
            uint r = tid >> 4u, c = tid & 15u;
            sM[r][c] = (c <= r && r < C) ? (exp(sG[r] - sG[c]) * sM[r][c]) : 0.0f;
        }
        for (uint rt = 0u; rt < 2u; ++rt) {
            uint t = sg * 2u + rt;
            float eg = exp(sG[t]);
            float ek = (t < C) ? exp(g_last - sG[t]) : 0.0f;
            *(threadgroup float4*)(&sW[t][lane * 4u]) = (*(threadgroup float4*)(&sW[t][lane * 4u])) * eg;
            *(threadgroup float4*)(&sK[t][lane * 4u]) = (*(threadgroup float4*)(&sK[t][lane * 4u])) * ek;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        simdgroup_float8x8 o00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        simdgroup_float8x8 o01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        simdgroup_float8x8 o10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        simdgroup_float8x8 o11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        for (uint k = 0u; k < 16u; ++k) {
            simdgroup_float8x8 qm0, qm1;
            simdgroup_load(qm0, &sW[0u][k * 8u], 132);
            simdgroup_load(qm1, &sW[8u][k * 8u], 132);
            simdgroup_multiply_accumulate(o00, qm0, S[k][0], o00);
            simdgroup_multiply_accumulate(o01, qm0, S[k][1], o01);
            simdgroup_multiply_accumulate(o10, qm1, S[k][0], o10);
            simdgroup_multiply_accumulate(o11, qm1, S[k][1], o11);
        }
        for (uint ks = 0u; ks < 16u; ks += 8u) {
            simdgroup_float8x8 m0, m1, u0, u1;
            simdgroup_load(m0, &sM[0u][ks], 20);
            simdgroup_load(m1, &sM[8u][ks], 20);
            simdgroup_load(u0, &sU[ks][col0 + 0u], 132);
            simdgroup_load(u1, &sU[ks][col0 + 8u], 132);
            simdgroup_multiply_accumulate(o00, m0, u0, o00);
            simdgroup_multiply_accumulate(o01, m0, u1, o01);
            simdgroup_multiply_accumulate(o10, m1, u0, o10);
            simdgroup_multiply_accumulate(o11, m1, u1, o11);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        simdgroup_store(o00, &sW[0u][col0 + 0u], 132);
        simdgroup_store(o01, &sW[0u][col0 + 8u], 132);
        simdgroup_store(o10, &sW[8u][col0 + 0u], 132);
        simdgroup_store(o11, &sW[8u][col0 + 8u], 132);
        if (tid < 64u) {
            uint r = tid >> 3u, c = tid & 7u;
            sM[r][c] = (r == c) ? exp(g_last) : 0.0f;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint rt = 0u; rt < 2u; ++rt) {
            uint t = sg * 2u + rt;
            if (t < C) {
                uint b = chain_rows[c0 + t];
                float4 ov = *(threadgroup float4*)(&sW[t][lane * 4u]);
                float inv_rms = rsqrt(simd_sum(dot(ov, ov)) / 128.0f + p.rms_eps);
                device const float4* nw4 = (device const float4*)norm_w;
                device const float4* z4  = (device const float4*)(z_all + ulong(b) * ulong(p.D_v) + ulong(h) * 128ul);
                device float4*       o4  = (device float4*)(o_all + ulong(b) * ulong(p.D_v) + ulong(h) * 128ul);
                float4 zv = z4[lane];
                o4[lane] = ov * inv_rms * nw4[lane] * float4(ssm_silu(zv.x), ssm_silu(zv.y), ssm_silu(zv.z), ssm_silu(zv.w));
            }
        }

        simdgroup_float8x8 d_mat, u_t00, u_t01, u_t10, u_t11;
        simdgroup_load(d_mat, &sM[0u][0u], 20);
        simdgroup_load(u_t00, &sU[0u][col0 + 0u], 132);
        simdgroup_load(u_t01, &sU[0u][col0 + 8u], 132);
        simdgroup_load(u_t10, &sU[8u][col0 + 0u], 132);
        simdgroup_load(u_t11, &sU[8u][col0 + 8u], 132);
        for (uint k = 0u; k < 16u; ++k) {
            simdgroup_multiply(S[k][0], d_mat, S[k][0]);
            simdgroup_multiply(S[k][1], d_mat, S[k][1]);
            simdgroup_float8x8 kt0, kt1;
            simdgroup_load(kt0, &sK[0u][k * 8u], 132, ulong2(0, 0), true);
            simdgroup_load(kt1, &sK[8u][k * 8u], 132, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(S[k][0], kt0, u_t00, S[k][0]);
            simdgroup_multiply_accumulate(S[k][1], kt0, u_t01, S[k][1]);
            simdgroup_multiply_accumulate(S[k][0], kt1, u_t10, S[k][0]);
            simdgroup_multiply_accumulate(S[k][1], kt1, u_t11, S[k][1]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint b_last = chain_rows[c0 + C - 1u];
        uint pos_last = positions[b_last];
        if (((p.decoupled_ssm == 0u) && ((pos_last % p.tokens_per_block) == (p.tokens_per_block - 1u))) ||
            (c0 + C == c_end)) {
            int dst_bid = ssm_resolve_dst_bid(page_table, ssm_slots, b_last, pos_last, p);
            device uchar* dst_reg = (device uchar*)(slab_layer_f32 + ulong(dst_bid) * ulong(p.block_stride_f32)) + conv_bytes;
            ssm_d128_amx_store_state(dst_reg, h, p.n_heads, p.state_mode, tid, sg, lane, col0, sW, S);
        }
        c0 += C;
    }
}
)";

#endif /* KONTINUUM_SHADERS_HYBRID_SSM_27B_H */
