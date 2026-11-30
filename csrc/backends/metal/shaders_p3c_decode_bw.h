/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 8 (Phase F / P3c Decode Bandwidth
 * & Multi-Quant Tiled 0-ULP Kernels, Lean Theorem 38):
 *   1. `kont_msl_fused_qkv_q4_8x32`:
 *      High-occupancy 4-simdgroup (`128` threads, `5.7 KB` TG SRAM, `K_TILE = 64`)
 *      single-pass fused `QKV` for `Q4_0` (`B <= 8`), lifting the legacy `B > 2`
 *      fallback with exact `memcmp == 0` parity against `kont_msl_gemm_q4_0ulp_8x32`.
 *   2. `kont_msl_gemm_q8_0_b8_0ulp`:
 *      4-simdgroup/TG (`128` threads, 4 output rows/TG) 8-row register-tiled
 *      (explicit scalar registers `a0..a7`, zero array spills) 0-ULP `Q8_0` GEMM
 *      (`B >= 2`) reading each 34-byte Q8_0 block ONCE per 8 batch rows with
 *      exact `fma` parity (`memcmp == 0`) against `B = 1` `kont_msl_gemm_q8_0_0ulp`.
 */

#ifndef KONTINUUM_SHADERS_P3C_DECODE_BW_H
#define KONTINUUM_SHADERS_P3C_DECODE_BW_H

static NSString *const kKontinuumMslP3cDecodeBwPart = @R"(

/* =========================================================================
 * 1. High-Occupancy 4-Simdgroup Fused QKV for Q4_0 (`8x32`, B <= 8)
 *    5.7 KB TG SRAM (5 TGs/core on M2 Pro), exact step-8 MMA order -> 0-ULP.
 * ========================================================================= */

kernel void kont_msl_fused_qkv_q4_8x32(
    device const float* A   [[buffer(0)]],
    device const uchar* Wq  [[buffer(1)]],
    device const uchar* Wk  [[buffer(2)]],
    device const uchar* Wv  [[buffer(3)]],
    device float*       Q   [[buffer(4)]],
    device float*       K   [[buffer(5)]],
    device float*       V   [[buffer(6)]],
    constant FusedQkvParams& p [[buffer(7)]],
    uint2 tgid              [[threadgroup_position_in_grid]],
    uint  tid               [[thread_index_in_threadgroup]],
    uint  sg                [[simdgroup_index_in_threadgroup]])
{
    uint b0   = tgid.y * 8u;
    uint g_n0 = tgid.x * 32u;

    device const uchar* W_sel;
    device float*       C_sel;
    ulong               qs_off;
    uint                local_n0, local_N;
    if (g_n0 < p.H) {
        W_sel = Wq; C_sel = Q; qs_off = p.qs_off_q;  local_n0 = g_n0;               local_N = p.H;
    } else if (g_n0 < p.H + p.KV) {
        W_sel = Wk; C_sel = K; qs_off = p.qs_off_kv; local_n0 = g_n0 - p.H;         local_N = p.KV;
    } else {
        W_sel = Wv; C_sel = V; qs_off = p.qs_off_kv; local_n0 = g_n0 - p.H - p.KV;  local_N = p.KV;
    }

    threadgroup half sA[8][72];
    threadgroup half sW[32][72];

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 8u;

    ulong nb = ulong(p.H >> 5u);
    device const uint2* q2 = (device const uint2*)W_sel;
    device const half*  sc = (device const half*)(W_sel + qs_off);

    uint r_a = tid >> 4u;
    uint ca0 = (tid & 15u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 2u;
    uint bi  = (tid >> 1u) & 1u;
    uint hi  = tid & 1u;
    uint ng  = local_n0 + r_w;
    bool valid_w = (ng < local_N);

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        if (valid_a && (k_base + ulong(ca0) < ulong(p.H))) {
            *(threadgroup half4*)(&sA[r_a][ca0]) =
                q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.H) + k_base + ulong(ca0)));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][(bi << 5u) + (hi << 4u)]);
        if (valid_w && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = q2[idx * 2ul + ulong(hi)];
            half  d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h);
            dst[2] = half4(0.0h); dst[3] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_half8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 72);
            simdgroup_load(w_m, &sW[sg_n][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc, a_m, w_m, acc);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(acc, sOut + sg_n, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    uint ro = tid >> 4u;
    uint co = (tid & 15u) << 1u;
    if (b0 + ro < p.B) {
        if (local_n0 + co < local_N)
            C_sel[ulong(b0 + ro) * ulong(local_N) + ulong(local_n0 + co)]      = sOut[ro * 32u + co];
        if (local_n0 + co + 1u < local_N)
            C_sel[ulong(b0 + ro) * ulong(local_N) + ulong(local_n0 + co + 1u)] = sOut[ro * 32u + co + 1u];
    }
}

/* =========================================================================
 * 2. 4-Simdgroup/TG 8-Row Register-Tiled 0-ULP Q8_0 GEMM (`q8_0_b8`, B >= 2)
 *    Explicit scalar accumulators `a0..a7` (zero array stack spills!) and
 *    exact `fma(a, wv, acc)` matching `B = 1` `kont_msl_gemm_q8_0_0ulp`.
 * ========================================================================= */

kernel void kont_msl_gemm_q8_0_b8_0ulp(
    device const float* A  [[buffer(0)]],
    device const uchar* W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  sg               [[simdgroup_index_in_threadgroup]],
    uint  lane             [[thread_index_in_simdgroup]])
{
    uint n  = tgid.x * 4u + sg;
    uint b0 = tgid.y * 8u;
    if (b0 >= p.B || n >= p.N) return;

    uint nr = min(8u, p.B - b0);
    uint nb = p.K >> 5u;
    ulong k_stride = ulong(p.K);
    device const float* a_base = A + ulong(b0) * k_stride;
    device const uchar* wr     = W + ulong(n) * ulong(nb) * 34ul;

    float a0 = 0.0f, a1 = 0.0f, a2 = 0.0f, a3 = 0.0f;
    float a4 = 0.0f, a5 = 0.0f, a6 = 0.0f, a7 = 0.0f;
    for (uint blk = 0u; blk < nb; ++blk) {
        device const uchar* bp = wr + ulong(blk) * 34ul;
        float d  = kont_f16_le_to_f32(bp[0], bp[1]);
        float wv = float(char(bp[2u + lane])) * d;
        ulong col = ulong(blk) * 32ul + ulong(lane);
        a0 = fma(a_base[col], wv, a0);
        if (nr > 1u) a1 = fma(a_base[1ul * k_stride + col], wv, a1);
        if (nr > 2u) a2 = fma(a_base[2ul * k_stride + col], wv, a2);
        if (nr > 3u) a3 = fma(a_base[3ul * k_stride + col], wv, a3);
        if (nr > 4u) a4 = fma(a_base[4ul * k_stride + col], wv, a4);
        if (nr > 5u) a5 = fma(a_base[5ul * k_stride + col], wv, a5);
        if (nr > 6u) a6 = fma(a_base[6ul * k_stride + col], wv, a6);
        if (nr > 7u) a7 = fma(a_base[7ul * k_stride + col], wv, a7);
    }
    if (lane == 0u) {
        /* Reduced below; keep exact uniform simd reduction order across all lanes */
    }
    #define KONT_Q8_STORE_ROW(R, ACC) if (nr > R) { \
        float v = kont_simd_reduce_sum_0ulp(ACC); \
        if (lane == 0u) C[ulong(b0 + R) * ulong(p.N) + ulong(n)] = v; \
    }
    KONT_Q8_STORE_ROW(0u, a0);
    KONT_Q8_STORE_ROW(1u, a1);
    KONT_Q8_STORE_ROW(2u, a2);
    KONT_Q8_STORE_ROW(3u, a3);
    KONT_Q8_STORE_ROW(4u, a4);
    KONT_Q8_STORE_ROW(5u, a5);
    KONT_Q8_STORE_ROW(6u, a6);
    KONT_Q8_STORE_ROW(7u, a7);
    #undef KONT_Q8_STORE_ROW
}
)";

#endif /* KONTINUUM_SHADERS_P3C_DECODE_BW_H */
