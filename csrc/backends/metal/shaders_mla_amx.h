/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Batched 9-Dtype AMX MLA Projection Kernels
 * (`Kontinuum.Compute.ParallelAttentionAndFusion`):
 *   1. `kont_msl_mla_batched_wuk_amx_8x32_<dt>` (all 9 production weight dtypes):
 *      Batched NN-layout AMX `Q_nope[B, d_nope] @ W_uk[d_nope, r_kv] -> q_abs[B, r_kv]`
 *      per head (`grid = (ceil(r_kv/32), ceil(B/8), n_heads)`, `tg = 32`,
 *      `2,944 B <= 32 KiB` TG SRAM, zero `threadgroup_barrier`, up to 8x weight reuse
 *      and block-amortized `Loader::load_16` dequantization).
 *   2. `kont_msl_mla_batched_wuv_amx_8x16_<dt>` (all 9 production weight dtypes):
 *      Batched NT-layout AMX `O_lat[B, r_kv] @ W_uv[d_v, r_kv]^T -> out[B, n_heads, d_v]`
 *      per head (`grid = (ceil(d_v/16), ceil(B/8), n_heads)`, `tg = 32`,
 *      `3,456 B <= 32 KiB` TG SRAM, zero `threadgroup_barrier`, up to 8x weight reuse).
 *   Fixed step-8 `simdgroup_float8x8` reduction trees preserve literal `memcmp == 0`
 *   batch invariance (`B=1 == B=8 == B=32`) across all 9 weight dtypes.
 */

#ifndef KONT_METAL_SHADERS_MLA_AMX_H
#define KONT_METAL_SHADERS_MLA_AMX_H

static NSString *const kKontinuumMslMlaAmxPart = @R"(

template <typename Loader>
inline void kont_msl_mla_batched_wuk_amx_8x32_body(
    device const float* Q_buf,
    device const uchar* W_uk,
    device float*       qabs_buf,
    constant MlaParams& p,
    uint3 tgid, uint lane,
    threadgroup float (&sQ)[8][20],
    threadgroup float (&sW)[16][36])
{
    uint r0 = tgid.x * 32u;
    uint b0 = tgid.y * 8u;
    uint h  = tgid.z;
    if (r0 >= p.r_kv || b0 >= p.B || h >= p.n_heads) return;

    uint nr      = min(8u, p.B - b0);
    uint q_hd    = p.d_nope + p.d_rope;
    uint row_h0  = h * p.d_nope;
    uint row_lim = row_h0 + p.d_nope;

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint rw = lane >> 1u; /* 0..15 */
    uint hw = lane & 1u;  /* 0..1  */

    for (uint d_base = 0u; d_base < p.d_nope; d_base += 16u) {
        for (uint idx = lane; idx < 128u; idx += 32u) {
            uint r = idx >> 4u;
            uint c = idx & 15u;
            float v = 0.0f;
            if (r < nr && d_base + c < p.d_nope) {
                ulong hb = ulong(b0 + r) * ulong(p.n_heads) + ulong(h);
                v = Q_buf[hb * ulong(q_hd) + ulong(d_base + c)];
            }
            sQ[r][c] = v;
        }
        uint row_g = row_h0 + d_base + rw;
        Loader::load_16(W_uk, p.q4_off_uk, row_g, row_lim, r0, p.r_kv, hw, &sW[rw][hw << 4u]);
        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ds = 0u; ds < 16u; ds += 8u) {
            simdgroup_float8x8 q_m, w0, w1, w2, w3;
            simdgroup_load(q_m, &sQ[0][ds], 20);
            simdgroup_load(w0,  &sW[ds][ 0u], 36, ulong2(0, 0), false);
            simdgroup_load(w1,  &sW[ds][ 8u], 36, ulong2(0, 0), false);
            simdgroup_load(w2,  &sW[ds][16u], 36, ulong2(0, 0), false);
            simdgroup_load(w3,  &sW[ds][24u], 36, ulong2(0, 0), false);
            simdgroup_multiply_accumulate(c0, q_m, w0, c0);
            simdgroup_multiply_accumulate(c1, q_m, w1, c1);
            simdgroup_multiply_accumulate(c2, q_m, w2, c2);
            simdgroup_multiply_accumulate(c3, q_m, w3, c3);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(c0, sOut +  0u, 32);
    simdgroup_store(c1, sOut +  8u, 32);
    simdgroup_store(c2, sOut + 16u, 32);
    simdgroup_store(c3, sOut + 24u, 32);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    for (uint idx = lane; idx < nr * 32u; idx += 32u) {
        uint r = idx >> 5u;
        uint c = idx & 31u;
        if (r0 + c < p.r_kv) {
            ulong hb = ulong(b0 + r) * ulong(p.n_heads) + ulong(h);
            qabs_buf[hb * ulong(p.r_kv) + ulong(r0 + c)] = sOut[idx];
        }
    }
}

#define KONT_DEFINE_MLA_WUK_AMX_KERNEL(NAME, LOADER) \
kernel void kont_msl_mla_batched_wuk_amx_8x32_##NAME( \
    device const float* Q_buf    [[buffer(0)]], \
    device const uchar* W_uk     [[buffer(1)]], \
    device float*       qabs_buf [[buffer(2)]], \
    constant MlaParams& p        [[buffer(3)]], \
    uint3 tgid [[threadgroup_position_in_grid]], \
    uint  lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sQ[8][20]; \
    threadgroup float sW[16][36]; \
    kont_msl_mla_batched_wuk_amx_8x32_body<LOADER>(Q_buf, W_uk, qabs_buf, p, tgid, lane, sQ, sW); \
}

KONT_DEFINE_MLA_WUK_AMX_KERNEL(f32,      KontF32Loader)
KONT_DEFINE_MLA_WUK_AMX_KERNEL(f16,      KontF16Loader)
KONT_DEFINE_MLA_WUK_AMX_KERNEL(q4_0,     KontQ40Loader)
KONT_DEFINE_MLA_WUK_AMX_KERNEL(bf16,     KontBf16Loader)
KONT_DEFINE_MLA_WUK_AMX_KERNEL(fp8_e4m3, KontFp8E4m3Loader)
KONT_DEFINE_MLA_WUK_AMX_KERNEL(q8_0,     KontQ80Loader)
KONT_DEFINE_MLA_WUK_AMX_KERNEL(q4_k,     KontQ4KMLoader)
KONT_DEFINE_MLA_WUK_AMX_KERNEL(q6_k,     KontQ6KLoader)
KONT_DEFINE_MLA_WUK_AMX_KERNEL(mxfp4,    KontMxfp4Loader)
KONT_DEFINE_MLA_WUK_AMX_KERNEL(ptq1_0,   KontPtq1Loader)
#undef KONT_DEFINE_MLA_WUK_AMX_KERNEL

template <typename Loader>
inline void kont_msl_mla_batched_wuv_amx_8x16_body(
    device const float* olat_buf,
    device const uchar* W_uv,
    device float*       out_buf,
    constant MlaParams& p,
    uint3 tgid, uint lane,
    threadgroup float (&sA)[8][36],
    threadgroup float (&sW)[16][36])
{
    uint d0 = tgid.x * 16u;
    uint b0 = tgid.y * 8u;
    uint h  = tgid.z;
    if (d0 >= p.d_v || b0 >= p.B || h >= p.n_heads) return;

    uint nr      = min(8u, p.B - b0);
    uint row_h0  = h * p.d_v;
    uint row_lim = row_h0 + p.d_v;
    for (uint r = nr; r < 8u; ++r) sA[r][lane] = 0.0f;

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint rw    = lane >> 1u;
    uint hw    = lane & 1u;
    uint row_g = row_h0 + d0 + rw;

    for (uint r_base = 0u; r_base < p.r_kv; r_base += 32u) {
        bool vr = (r_base + lane < p.r_kv);
        for (uint r = 0u; r < nr; ++r) {
            ulong hb = ulong(b0 + r) * ulong(p.n_heads) + ulong(h);
            sA[r][lane] = vr ? olat_buf[hb * ulong(p.r_kv) + ulong(r_base + lane)] : 0.0f;
        }
        Loader::load_16(W_uv, p.q4_off_uv, row_g, row_lim, r_base, p.r_kv, hw, &sW[rw][hw << 4u]);
        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint rs = 0u; rs < 32u; rs += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][rs], 36);
            simdgroup_load(w0,  &sW[0][rs], 36, ulong2(0, 0), true);
            simdgroup_load(w1,  &sW[8][rs], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(c0, sOut + 0u, 16);
    simdgroup_store(c1, sOut + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    for (uint idx = lane; idx < nr * 16u; idx += 32u) {
        uint r = idx >> 4u;
        uint c = idx & 15u;
        if (d0 + c < p.d_v) {
            out_buf[ulong(b0 + r) * ulong(p.H) + ulong(h) * ulong(p.d_v) + ulong(d0 + c)] = sOut[idx];
        }
    }
}

#define KONT_DEFINE_MLA_WUV_AMX_KERNEL(NAME, LOADER) \
kernel void kont_msl_mla_batched_wuv_amx_8x16_##NAME( \
    device const float* olat_buf [[buffer(0)]], \
    device const uchar* W_uv     [[buffer(1)]], \
    device float*       out_buf  [[buffer(2)]], \
    constant MlaParams& p        [[buffer(3)]], \
    uint3 tgid [[threadgroup_position_in_grid]], \
    uint  lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sA[8][36]; \
    threadgroup float sW[16][36]; \
    kont_msl_mla_batched_wuv_amx_8x16_body<LOADER>(olat_buf, W_uv, out_buf, p, tgid, lane, sA, sW); \
}

KONT_DEFINE_MLA_WUV_AMX_KERNEL(f32,      KontF32Loader)
KONT_DEFINE_MLA_WUV_AMX_KERNEL(f16,      KontF16Loader)
KONT_DEFINE_MLA_WUV_AMX_KERNEL(q4_0,     KontQ40Loader)
KONT_DEFINE_MLA_WUV_AMX_KERNEL(bf16,     KontBf16Loader)
KONT_DEFINE_MLA_WUV_AMX_KERNEL(fp8_e4m3, KontFp8E4m3Loader)
KONT_DEFINE_MLA_WUV_AMX_KERNEL(q8_0,     KontQ80Loader)
KONT_DEFINE_MLA_WUV_AMX_KERNEL(q4_k,     KontQ4KMLoader)
KONT_DEFINE_MLA_WUV_AMX_KERNEL(q6_k,     KontQ6KLoader)
KONT_DEFINE_MLA_WUV_AMX_KERNEL(mxfp4,    KontMxfp4Loader)
KONT_DEFINE_MLA_WUV_AMX_KERNEL(ptq1_0,   KontPtq1Loader)
#undef KONT_DEFINE_MLA_WUV_AMX_KERNEL

)";

#endif /* KONT_METAL_SHADERS_MLA_AMX_H */
