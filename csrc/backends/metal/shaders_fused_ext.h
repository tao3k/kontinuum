/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — ADR-0035 Frontier 0-ULP Fusion:
 *   1. Zero-Spill `BK=64` Parametric Fused `Gate + Up + SwiGLU` (`8x32` with 2
 *      accumulators/sg & `10.9 KB` TG SRAM; `16x32` with 4 accumulators/sg &
 *      `13.1 KB` TG SRAM) across all 6 extended frontier dtypes (`BF16`, `2D
 *      Block-Scaled FP8`, `Q8_0`, `Q4_K_M`, `Q6_K`, `OCP MXFP4`) with full 128B
 *      cache-line BF16 row fetches, independent `scale_off_gate`/`scale_off_up`,
 *      and literal `memcmp == 0` parity vs unfused across `B = 1..48`.
 *   2. Parametric Fused Multi-Output Projection (`n_projs in [2, 4]`: GQA `QKV`,
 *      MLA `Q+DKV+KR`, Hybrid-SSM `QKV+Z+A+B`) reusing `8x32` (`BK=64`), `16x64`,
 *      and `32x64` GEMM bodies verbatim with tile-boundary-safe partitioning.
 */

#ifndef KONTINUUM_SHADERS_FUSED_EXT_H
#define KONTINUUM_SHADERS_FUSED_EXT_H

static NSString *const kKontinuumMslFusedExtPart = @R"(

struct ExtFusedSwigluParams {
    ulong scale_off_gate;
    ulong scale_off_up;
    uint  B;
    uint  F;
    uint  H;
    uint  _pad;
};

struct ExtFusedMultiProjParams {
    ulong scale_off[4];
    uint  N[4];
    uint  tile_end[4];
    uint  B;
    uint  K;
    uint  n_projs;
    uint  _pad;
};

/* =========================================================================
 * 1. Zero-Spill BK=64 Fused `Gate + Up + SwiGLU` (`8x32` & `16x32`)
 * ========================================================================= */

template <typename Loader>
inline void kont_msl_ext_fused_swiglu_8x32_body(
    device const float* A, device const uchar* W_gate, device const uchar* W_up,
    device float* HB, constant ExtFusedSwigluParams& p,
    uint2 tgid, uint tid, uint sg,
    threadgroup float (&sA)[8][68], threadgroup float (&sW)[32][68])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 32u;
    if (b0 >= p.B || n0 >= p.F) return;

    /* ONLY 2 accumulators/sg -> zero register spill; 10.9 KB TG SRAM; 128B BF16 cache lines. */
    simdgroup_float8x8 acc_g = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc_u = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 8u;

    uint r_a = tid >> 4u;
    uint ca0 = (tid & 15u) << 2u;
    uint bg  = b0 + r_a;
    bool va  = (bg < p.B);
    if (!va) *(threadgroup float4*)(&sA[r_a][ca0]) = float4(0.0f);

    uint r_w = tid >> 2u;
    uint bi  = (tid >> 1u) & 1u;
    uint hw  = tid & 1u;
    uint ng  = n0 + r_w;

    for (uint k_base = 0u; k_base < p.H; k_base += 64u) {
        if (va) {
            if ((p.H & 3u) == 0u && k_base + ca0 + 3u < p.H) {
                *(threadgroup float4*)(&sA[r_a][ca0]) =
                    *(device const float4*)(A + ulong(bg) * ulong(p.H) + ulong(k_base + ca0));
            } else {
                for (uint j = 0u; j < 4u; ++j)
                    sA[r_a][ca0 + j] = (k_base + ca0 + j < p.H)
                        ? A[ulong(bg) * ulong(p.H) + ulong(k_base + ca0 + j)] : 0.0f;
            }
        }
        uint kb32 = k_base + (bi << 5u);
        uint sw_c = (bi << 5u) + (hw << 4u);

        /* Pass 1: Gate weights */
        Loader::load_16(W_gate, p.scale_off_gate, ng, p.F, kb32, p.H, hw, &sW[r_w][sw_c]);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 68);
            simdgroup_load(w_m, &sW[sg_n][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc_g, a_m, w_m, acc_g);
        }
        /* ADR-0038 (Lean Thm 169): Each simdgroup `sg` exclusively writes & reads
         * `sW[sg*8 .. sg*8+7]` while `sA` is read-only across Pass 1 -> Pass 2.
         * Replacing Pass-2 `threadgroup_barrier` with `simdgroup_barrier` halves
         * cross-simdgroup stalls while keeping literal 0-ULP (`memcmp == 0`). */
        simdgroup_barrier(mem_flags::mem_threadgroup);

        /* Pass 2: Up weights (reuses resident sA & disjoint per-sg sW slice!) */
        Loader::load_16(W_up, p.scale_off_up, ng, p.F, kb32, p.H, hw, &sW[r_w][sw_c]);
        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 68);
            simdgroup_load(w_m, &sW[sg_n][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc_u, a_m, w_m, acc_u);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sGate = &sW[0][0];
    threadgroup float* sUp   = sGate + 256u;
    simdgroup_store(acc_g, sGate + sg_n, 32);
    simdgroup_store(acc_u, sUp   + sg_n, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (va) {
        uint co = (tid & 15u) << 1u;
        if (n0 + co < p.F) {
            float g = sGate[r_a * 32u + co];
            float u = sUp  [r_a * 32u + co];
            HB[ulong(bg) * ulong(p.F) + ulong(n0 + co)] = (g / (1.0f + exp(-g))) * u;
        }
        if (n0 + co + 1u < p.F) {
            float g = sGate[r_a * 32u + co + 1u];
            float u = sUp  [r_a * 32u + co + 1u];
            HB[ulong(bg) * ulong(p.F) + ulong(n0 + co + 1u)] = (g / (1.0f + exp(-g))) * u;
        }
    }
}

template <typename Loader>
inline void kont_msl_ext_fused_swiglu_16x64_body(
    device const float* A, device const uchar* W_gate, device const uchar* W_up,
    device float* HB, constant ExtFusedSwigluParams& p,
    uint2 tgid, uint tid, uint sg,
    threadgroup float (&sA)[16][36], threadgroup float (&sW)[64][36])
{
    uint b0 = tgid.y * 16u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.F) return;

    simdgroup_float8x8 g00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint sg_n = sg * 16u;
    uint ra   = tid >> 3u;
    uint ca   = (tid & 7u) << 2u;
    uint bg   = b0 + ra;
    bool va   = (bg < p.B);
    if (!va) *(threadgroup float4*)(&sA[ra][ca]) = float4(0.0f);

    uint rw = tid >> 1u;
    uint hw = tid & 1u;
    uint ng = n0 + rw;

    for (uint k_base = 0u; k_base < p.H; k_base += 32u) {
        if (va) {
            if ((p.H & 3u) == 0u && k_base + ca + 3u < p.H) {
                *(threadgroup float4*)(&sA[ra][ca]) =
                    *(device const float4*)(A + ulong(bg) * ulong(p.H) + ulong(k_base + ca));
            } else {
                for (uint j = 0u; j < 4u; ++j)
                    sA[ra][ca + j] = (k_base + ca + j < p.H)
                        ? A[ulong(bg) * ulong(p.H) + ulong(k_base + ca + j)] : 0.0f;
            }
        }
        Loader::load_16(W_gate, p.scale_off_gate, ng, p.F, k_base, p.H, hw, &sW[rw][hw << 4u]);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a0, a1, w0, w1;
            simdgroup_load(a0, &sA[0][ks], 36);
            simdgroup_load(a1, &sA[8][ks], 36);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(g00, a0, w0, g00);
            simdgroup_multiply_accumulate(g01, a0, w1, g01);
            simdgroup_multiply_accumulate(g10, a1, w0, g10);
            simdgroup_multiply_accumulate(g11, a1, w1, g11);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        Loader::load_16(W_up, p.scale_off_up, ng, p.F, k_base, p.H, hw, &sW[rw][hw << 4u]);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a0, a1, w0, w1;
            simdgroup_load(a0, &sA[0][ks], 36);
            simdgroup_load(a1, &sA[8][ks], 36);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(u00, a0, w0, u00);
            simdgroup_multiply_accumulate(u01, a0, w1, u01);
            simdgroup_multiply_accumulate(u10, a1, w0, u10);
            simdgroup_multiply_accumulate(u11, a1, w1, u11);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sGate = &sW[0][0];
    threadgroup float* sUp   = sGate + 1024u;
    simdgroup_store(g00, sGate + 0u * 64u + sg_n + 0u, 64);
    simdgroup_store(g01, sGate + 0u * 64u + sg_n + 8u, 64);
    simdgroup_store(g10, sGate + 8u * 64u + sg_n + 0u, 64);
    simdgroup_store(g11, sGate + 8u * 64u + sg_n + 8u, 64);
    simdgroup_store(u00, sUp   + 0u * 64u + sg_n + 0u, 64);
    simdgroup_store(u01, sUp   + 0u * 64u + sg_n + 8u, 64);
    simdgroup_store(u10, sUp   + 8u * 64u + sg_n + 0u, 64);
    simdgroup_store(u11, sUp   + 8u * 64u + sg_n + 8u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (va) {
        uint co = (tid & 7u) << 3u;
        for (uint j = 0u; j < 8u; ++j) {
            uint c = co + j;
            if (n0 + c < p.F) {
                float g = sGate[ra * 64u + c];
                float u = sUp  [ra * 64u + c];
                HB[ulong(bg) * ulong(p.F) + ulong(n0 + c)] = (g / (1.0f + exp(-g))) * u;
            }
        }
    }
}

/* =========================================================================
 * 2. Parametric 0-ULP Fused Multi-Output Projection (`n_projs in [2, 4]`)
 *    Reuses `kont_msl_ext_gemm_{8x32,16x64,32x64}_body<Loader>` verbatim!
 * ========================================================================= */

inline void kont_select_multi_proj(
    device const uchar* W0, device const uchar* W1, device const uchar* W2, device const uchar* W3,
    device float* C0, device float* C1, device float* C2, device float* C3,
    constant ExtFusedMultiProjParams& p, uint tgid_x,
    thread device const uchar*& W_sel, thread device float*& C_sel,
    thread Q4GemmParams& gp, thread uint& local_tgid_x)
{
    uint pi = 0u;
    uint t0 = 0u;
    if (tgid_x < p.tile_end[0]) {
        pi = 0u; t0 = 0u;
    } else if (tgid_x < p.tile_end[1]) {
        pi = 1u; t0 = p.tile_end[0];
    } else if (tgid_x < p.tile_end[2]) {
        pi = 2u; t0 = p.tile_end[1];
    } else {
        pi = 3u; t0 = p.tile_end[2];
    }
    W_sel = (pi == 0u) ? W0 : ((pi == 1u) ? W1 : ((pi == 2u) ? W2 : W3));
    C_sel = (pi == 0u) ? C0 : ((pi == 1u) ? C1 : ((pi == 2u) ? C2 : C3));
    gp.qs_offset_bytes = p.scale_off[pi];
    gp.B               = p.B;
    gp.N               = p.N[pi];
    gp.K               = p.K;
    gp._pad            = 0u;
    local_tgid_x       = tgid_x - t0;
}

#define KONT_DEFINE_EXT_FUSED_KERNELS(NAME, LOADER) \
kernel void kont_msl_ext_fused_swiglu_##NAME##_8x32( \
    device const float* A [[buffer(0)]], device const uchar* W_gate [[buffer(1)]], \
    device const uchar* W_up [[buffer(2)]], device float* HB [[buffer(3)]], \
    constant ExtFusedSwigluParams& p [[buffer(4)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sg [[simdgroup_index_in_threadgroup]]) { \
    threadgroup float sA[8][68]; threadgroup float sW[32][68]; \
    kont_msl_ext_fused_swiglu_8x32_body<LOADER>(A, W_gate, W_up, HB, p, tgid, tid, sg, sA, sW); \
} \
kernel void kont_msl_ext_fused_swiglu_##NAME##_16x64( \
    device const float* A [[buffer(0)]], device const uchar* W_gate [[buffer(1)]], \
    device const uchar* W_up [[buffer(2)]], device float* HB [[buffer(3)]], \
    constant ExtFusedSwigluParams& p [[buffer(4)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sg [[simdgroup_index_in_threadgroup]]) { \
    threadgroup float sA[16][36]; threadgroup float sW[64][36]; \
    kont_msl_ext_fused_swiglu_16x64_body<LOADER>(A, W_gate, W_up, HB, p, tgid, tid, sg, sA, sW); \
} \
kernel void kont_msl_ext_fused_multi_##NAME##_8x32( \
    device const float* A [[buffer(0)]], \
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]], \
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]], \
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]], \
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]], \
    constant ExtFusedMultiProjParams& p [[buffer(9)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sg [[simdgroup_index_in_threadgroup]]) { \
    device const uchar* W_sel; device float* C_sel; Q4GemmParams gp; uint lx; \
    kont_select_multi_proj(W0, W1, W2, W3, C0, C1, C2, C3, p, tgid.x, W_sel, C_sel, gp, lx); \
    threadgroup float sA[8][68]; threadgroup float sW[32][68]; \
    kont_msl_ext_gemm_8x32_body<LOADER>(A, W_sel, C_sel, gp, uint2(lx, tgid.y), tid, sg, sA, sW); \
} \
kernel void kont_msl_ext_fused_multi_##NAME##_16x64( \
    device const float* A [[buffer(0)]], \
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]], \
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]], \
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]], \
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]], \
    constant ExtFusedMultiProjParams& p [[buffer(9)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sg [[simdgroup_index_in_threadgroup]]) { \
    device const uchar* W_sel; device float* C_sel; Q4GemmParams gp; uint lx; \
    kont_select_multi_proj(W0, W1, W2, W3, C0, C1, C2, C3, p, tgid.x, W_sel, C_sel, gp, lx); \
    threadgroup float sA[16][36]; threadgroup float sW[64][36]; \
    kont_msl_ext_gemm_16x64_body<LOADER>(A, W_sel, C_sel, gp, uint2(lx, tgid.y), tid, sg, sA, sW); \
} \
kernel void kont_msl_ext_fused_multi_##NAME##_32x64( \
    device const float* A [[buffer(0)]], \
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]], \
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]], \
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]], \
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]], \
    constant ExtFusedMultiProjParams& p [[buffer(9)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sg [[simdgroup_index_in_threadgroup]]) { \
    device const uchar* W_sel; device float* C_sel; Q4GemmParams gp; uint lx; \
    kont_select_multi_proj(W0, W1, W2, W3, C0, C1, C2, C3, p, tgid.x, W_sel, C_sel, gp, lx); \
    threadgroup float sA[32][36]; threadgroup float sW[64][36]; \
    kont_msl_ext_gemm_32x64_body<LOADER>(A, W_sel, C_sel, gp, uint2(lx, tgid.y), tid, sg, sA, sW); \
}

KONT_DEFINE_EXT_FUSED_KERNELS(bf16,     KontBf16Loader)
KONT_DEFINE_EXT_FUSED_KERNELS(fp8_e4m3, KontFp8E4m3Loader)
KONT_DEFINE_EXT_FUSED_KERNELS(q8_0,     KontQ80Loader)
KONT_DEFINE_EXT_FUSED_KERNELS(q4_k,     KontQ4KMLoader)
KONT_DEFINE_EXT_FUSED_KERNELS(q6_k,     KontQ6KLoader)
KONT_DEFINE_EXT_FUSED_KERNELS(mxfp4,    KontMxfp4Loader)
KONT_DEFINE_EXT_FUSED_KERNELS(ptq1_0,   KontPtq1Loader)
#undef KONT_DEFINE_EXT_FUSED_KERNELS
)";

#endif /* KONTINUUM_SHADERS_FUSED_EXT_H */
