/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 8 (Phase F / P3c Decode Bandwidth):
 *   `kont_msl_fused_qkv_q4_8x32`:
 *   High-occupancy 4-simdgroup (`128` threads, `5.7 KB` TG SRAM, `K_TILE = 64`)
 *   single-pass fused `QKV` for `Q4_0` (`B <= 8`), lifting the legacy `B > 2`
 *   fallback with exact `memcmp == 0` parity against `kont_msl_gemm_q4_0ulp_8x32`.
 *   (Legacy scalar `q8_0_b8` superseded by ADR-0019 parametric `simdgroup_float8x8`
 *   tiled multi-quant GEMM in `shaders_quant_ext.h`.)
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
)";

#endif /* KONTINUUM_SHADERS_P3C_DECODE_BW_H */
