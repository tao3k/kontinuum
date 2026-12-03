/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels for Split-SoA 2-Bit Ternary (`Q2T`):
 *   Lossless bijective runtime view of 1.75 bpw `PTQ1_0` (`34 B / 128 weights`
 *   = `32 B` naturally 16B-aligned 2-bit codes `q = t + 1 in {0, 1, 2}` at
 *   offset 0 + `2 B` FP16 scale at offset `N * nb * 32`, zero LUT, zero
 *   branches, IEEE-754 `0x6400` FP16 magic unpack into FP32-exact accumulators).
 *
 * Dual-Regime Guarantees (Scheme-DAG-governed via `kont_dag_desc_t`):
 *   - `Audit0ULP` (`KONT_DAG_METAL_PTQ1_Q2T`): `q2t_gemv_b1_{nr2,nr4}`,
 *     `q2t_gemm_0ulp_b4`, `q2t_fused_swiglu_{b1,b4}`, `q2t_fused_multi_{b1,b4}`
 *     use identical ascending `wi = lane; wi < nb*8; wi += 32` FP32 accumulation
 *     and `simd_sum` -> literal `memcmp == 0` across `B = 1..2048` and exact
 *     bijection with `PTQ1_0`.
 *   - `FastCommodity` (`KONT_DAG_METAL_PTQ1_AMX_PREFILL`, fail-closed rejected
 *     under `Audit0ULP`): `16.0 KB` exact Direct-`A_f16` `8x64` (`B = 2..24`)
 *     and `64x64` (`B >= 25`) row-major `sB[64][128]` HW-transpose AMX kernels
 *     paired with zero-padded `kont_msl_f32_to_f16_pad` (zero OOB for any B/N).
 */

#ifndef KONTINUUM_SHADERS_Q2T_H
#define KONTINUUM_SHADERS_Q2T_H

static NSString *const kKontinuumMslQ2tPart = @R"(
struct Q2tParams {
    uint  B;
    uint  N;
    uint  K;
    uint  nb;        /* K / 128 */
    ulong sc_off_h;  /* scales offset in half elements = (ulong)N * nb * 16 */
};

struct Q2tMultiParams {
    uint  B;
    uint  K;
    uint  nb;
    uint  n_outs;
    uint  n0;
    uint  n1;
    uint  n2;
    uint  n3;
    ulong sc0_h;
    ulong sc1_h;
    ulong sc2_h;
    ulong sc3_h;
};

struct F32ToF16PadParams {
    uint B;
    uint B_pad;
    uint K;
};

/* Exact IEEE-754 FP16 magic unpack of 4 packed 2-bit ternary codes q in {0,1,2}:
 *   as_type<half>(ushort(0x6400 | q)) - 1025.0h == float(q) - 1.0f in {-1, 0, +1}.
 * Zero branches, zero LUT, zero int-to-float conversion, exact for all q in {0,1,2}. */
inline half4 q2t_u8_to_h4(uint b) {
    ushort4 u = ushort4(b & 3u, (b >> 2u) & 3u, (b >> 4u) & 3u, (b >> 6u) & 3u);
    return as_type<half4>(u | ushort4(0x6400u)) - half4(1025.0h);
}

inline float4 q2t_u8_to_f4(uint b) {
    return float4(q2t_u8_to_h4(b));
}

/* Exact bijective mapping from canonical PTQ1_0 28-byte block (`kont_dequant_ptq1_0_row`):
 *   idx 0..79:   y[n*16 + m]     from bp[m]      with pow3[n] (n = idx>>4, m = idx&15)
 *   idx 80..119: y[80 + n*8 + m] from bp[16 + m] with pow3[n] (n = (idx-80)>>3, m = (idx-80)&7)
 *   idx 120..127:y[120 + n*2 + h]from bp[24 + h] with pow3[n] (n = (idx-120)>>1, h = (idx-120)&1)
 * Zero divisions, zero modulos! */
inline uint q2t_ptq1_trit_q_at(device const uchar* bp, uint idx) {
    uint b, n;
    if (idx < 80u) {
        n = idx >> 4u;
        b = uint(bp[idx & 15u]);
    } else if (idx < 120u) {
        uint r = idx - 80u;
        n = r >> 3u;
        b = uint(bp[16u + (r & 7u)]);
    } else {
        uint r = idx - 120u;
        n = r >> 1u;
        b = uint(bp[24u + (r & 1u)]);
    }
    uint pw = (n == 0u) ? 1u : ((n == 1u) ? 3u : ((n == 2u) ? 9u : ((n == 3u) ? 27u : 81u)));
    return (((b * pw) & 0xFFu) * 3u) >> 8u; /* exact q = t + 1 in {0, 1, 2} */
}

struct Q2tRepackParams {
    uint n_blks_total;
    uint blk_offset;
    uint chunk_blks;
};

/* 1. Zero-spill register-only GPU PTQ1_0 (28 B/blk) -> Split-SoA Q2T (34 B/blk) repack.
 *    Supports bounded chunked staging (blk_offset, chunk_blks) -> <= 32 MB transient RAM.
 *    1 thread per uint32 word (16 weights) = 8 threads per 128-weight block. */
kernel void kont_msl_ptq1_to_q2t_repack(
    device const uchar*      ptq_in  [[buffer(0)]],
    device uint*             q2t_out [[buffer(1)]],
    constant Q2tRepackParams& p      [[buffer(2)]],
    uint gid [[thread_position_in_grid]])
{
    uint local_blk = gid >> 3u;
    uint w_in_blk  = gid & 7u;
    if (local_blk >= p.chunk_blks) return;
    uint global_blk = p.blk_offset + local_blk;
    device const uchar* bp = ptq_in + ulong(local_blk) * 28ul;
    if (w_in_blk == 0u) {
        device half* scales = (device half*)(q2t_out + ulong(p.n_blks_total) * 8ul);
        scales[global_blk] = *(device const half*)(bp + 26u);
    }
    uint base = w_in_blk * 16u;
    uint acc = 0u;
    #pragma unroll
    for (uint j = 0u; j < 16u; ++j) {
        acc |= (q2t_ptq1_trit_q_at(bp, base + j) << (j * 2u));
    }
    q2t_out[ulong(global_blk) * 8ul + ulong(w_in_blk)] = acc;
}

/* 2. Padded F32 -> F16 activation converter (zero-fills rows [B .. B_pad - 1]
 *    so Direct-A_f16 8x64 and 64x64 AMX kernels have ZERO OOB reads for any B). */
kernel void kont_msl_f32_to_f16_pad(
    device const float*        src [[buffer(0)]],
    device half*               dst [[buffer(1)]],
    constant F32ToF16PadParams& p  [[buffer(2)]],
    uint gid [[thread_position_in_grid]])
{
    uint total = p.B_pad * p.K;
    if (gid >= total) return;
    uint valid = p.B * p.K;
    dst[gid] = (gid < valid) ? half(src[gid]) : half(0.0h);
}

/* Canonical 16-weight FP32-exact inner dot shared identically by B=1 and B>=2 0-ULP kernels. */
inline float q2t_dot16_f32(uint w, float4 x0, float4 x1, float4 x2, float4 x3) {
    float4 d = q2t_u8_to_f4(w) * x0;
    d = fma(q2t_u8_to_f4(w >> 8u),  x1, d);
    d = fma(q2t_u8_to_f4(w >> 16u), x2, d);
    d = fma(q2t_u8_to_f4(w >> 24u), x3, d);
    return (d.x + d.y) + (d.z + d.w);
}

/* 3A/3B. Parametric 0-ULP B=1 Q2T GEMV (2SG = 64t, NR in {2, 4}):
 *   NR=2 -> 4 rows/TG (large-N K<=8192); NR=4 -> 8 rows/TG (5120x17408 w_down). */
template <uint NR>
static inline void kont_q2t_gemv_b1_impl(device const float4* A, device const uint* W,
                                         device float* C, constant Q2tParams& p,
                                         uint3 tgid, uint sgid, uint lane) {
    const uint row_base = tgid.x * (2u * NR) + sgid * NR;
    const uint nb = p.nb, n_w = nb * 8u;
    device const half* scales = ((device const half*)W) + p.sc_off_h;
    float acc[NR];
    #pragma unroll
    for (uint r = 0u; r < NR; ++r) acc[r] = 0.0f;
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        float4 x0 = A[wi * 4u + 0u], x1 = A[wi * 4u + 1u];
        float4 x2 = A[wi * 4u + 2u], x3 = A[wi * 4u + 3u];
        #pragma unroll
        for (uint r = 0u; r < NR; ++r) {
            uint row = row_base + r;
            if (row < p.N) {
                uint w = W[ulong(row) * ulong(n_w) + ulong(wi)];
                acc[r] += float(scales[ulong(row) * ulong(nb) + ulong(blk)]) * q2t_dot16_f32(w, x0, x1, x2, x3);
            }
        }
    }
    #pragma unroll
    for (uint r = 0u; r < NR; ++r) {
        float v = simd_sum(acc[r]);
        if (lane == 0u && row_base + r < p.N) C[row_base + r] = v;
    }
}

kernel void kont_msl_q2t_gemv_b1_nr2(
    device const float4* A [[buffer(0)]], device const uint* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Q2tParams& p [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint sgid [[simdgroup_index_in_threadgroup]],
    uint lane [[thread_index_in_simdgroup]]) {
    kont_q2t_gemv_b1_impl<2u>(A, W, C, p, tgid, sgid, lane);
}

kernel void kont_msl_q2t_gemv_b1_nr4(
    device const float4* A [[buffer(0)]], device const uint* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Q2tParams& p [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint sgid [[simdgroup_index_in_threadgroup]],
    uint lane [[thread_index_in_simdgroup]]) {
    kont_q2t_gemv_b1_impl<4u>(A, W, C, p, tgid, sgid, lane);
}

/* 3C. Audit0ULP Batch Q2T GEMM (BM=4, 2SG = 64t, NR=2 -> 4 rows x 4 cols/TG).
 *     Bit-exact `memcmp == 0` with `kont_msl_q2t_gemv_b1_{nr2,nr4}` across B=1..2048! */
kernel void kont_msl_q2t_gemm_0ulp_b4(
    device const float4* A  [[buffer(0)]],
    device const uint*   W  [[buffer(1)]],
    device float*        C  [[buffer(2)]],
    constant Q2tParams&  p  [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    const uint rb = tgid.x * 4u + sgid * 2u;
    const uint mb = tgid.y * 4u;
    if (rb >= p.N || mb >= p.B) return;
    const uint nb = p.nb, n_w = nb * 8u, k_f4 = p.K >> 2u;
    const bool has1 = (rb + 1u < p.N);
    const uint bn = min(4u, p.B - mb);
    device const uint* w0p = W + ulong(rb) * ulong(n_w);
    device const uint* w1p = has1 ? (w0p + ulong(n_w)) : w0p;
    device const half* s0p = ((device const half*)W) + p.sc_off_h + ulong(rb) * ulong(nb);
    device const half* s1p = has1 ? (s0p + ulong(nb)) : s0p;

    float acc0[4] = {0,0,0,0}, acc1[4] = {0,0,0,0};
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        uint w0 = w0p[wi];
        uint w1 = has1 ? w1p[wi] : 0x55555555u;
        float s0 = float(s0p[blk]);
        float s1 = has1 ? float(s1p[blk]) : 0.0f;
        /* Hoist unpack outside bm loop (4x less unpack ALU, literal bit-exact 0-ULP!). */
        float4 v00 = q2t_u8_to_f4(w0),       v01 = q2t_u8_to_f4(w0 >> 8u),
               v02 = q2t_u8_to_f4(w0 >> 16u), v03 = q2t_u8_to_f4(w0 >> 24u);
        float4 v10 = q2t_u8_to_f4(w1),       v11 = q2t_u8_to_f4(w1 >> 8u),
               v12 = q2t_u8_to_f4(w1 >> 16u), v13 = q2t_u8_to_f4(w1 >> 24u);
        ulong koff = ulong(wi) * 4ul;
        #pragma unroll
        for (uint bm = 0u; bm < 4u; ++bm) {
            if (bm < bn) {
                device const float4* am = A + ulong(mb + bm) * ulong(k_f4) + koff;
                float4 x0 = am[0], x1 = am[1], x2 = am[2], x3 = am[3];
                float4 d0 = v00 * x0; d0 = fma(v01, x1, d0); d0 = fma(v02, x2, d0); d0 = fma(v03, x3, d0);
                acc0[bm] += s0 * ((d0.x + d0.y) + (d0.z + d0.w));
                if (has1) {
                    float4 d1 = v10 * x0; d1 = fma(v11, x1, d1); d1 = fma(v12, x2, d1); d1 = fma(v13, x3, d1);
                    acc1[bm] += s1 * ((d1.x + d1.y) + (d1.z + d1.w));
                }
            }
        }
    }
    #pragma unroll
    for (uint bm = 0u; bm < 4u; ++bm) {
        float v0 = simd_sum(acc0[bm]), v1 = simd_sum(acc1[bm]);
        if (lane == 0u && bm < bn) {
            C[ulong(mb + bm) * ulong(p.N) + ulong(rb)] = v0;
            if (has1) C[ulong(mb + bm) * ulong(p.N) + ulong(rb + 1u)] = v1;
        }
    }
}

/* 4A. B=1 Q2T Fused Gate+Up+SwiGLU (2SG = 64t, NR=4 -> 8 rows/TG, FP32-exact 0-ULP). */
kernel void kont_msl_q2t_fused_swiglu_b1(
    device const float4* A   [[buffer(0)]],
    device const uint*   Wg  [[buffer(1)]],
    device const uint*   Wu  [[buffer(2)]],
    device float*        C   [[buffer(3)]],
    constant Q2tParams&  p   [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    const uint row_base = tgid.x * 8u + sgid * 4u;
    const uint nb = p.nb;
    const uint n_w = nb * 8u;
    device const half* sg = ((device const half*)Wg) + p.sc_off_h;
    device const half* su = ((device const half*)Wu) + p.sc_off_h;
    float ag[4] = {0,0,0,0}, au[4] = {0,0,0,0};
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        float4 x0 = A[wi * 4u + 0u], x1 = A[wi * 4u + 1u];
        float4 x2 = A[wi * 4u + 2u], x3 = A[wi * 4u + 3u];
        #pragma unroll
        for (uint r = 0u; r < 4u; ++r) {
            uint row = row_base + r;
            if (row < p.N) {
                ulong wo = ulong(row) * ulong(n_w) + ulong(wi);
                ulong so = ulong(row) * ulong(nb)  + ulong(blk);
                ag[r] += float(sg[so]) * q2t_dot16_f32(Wg[wo], x0, x1, x2, x3);
                au[r] += float(su[so]) * q2t_dot16_f32(Wu[wo], x0, x1, x2, x3);
            }
        }
    }
    #pragma unroll
    for (uint r = 0u; r < 4u; ++r) {
        float vg = simd_sum(ag[r]);
        float vu = simd_sum(au[r]);
        uint row = row_base + r;
        if (lane == 0u && row < p.N) {
            C[row] = (vg / (1.0f + exp(-vg))) * vu;
        }
    }
}

/* 4B. Audit0ULP Batch Q2T Fused Gate+Up+SwiGLU (BM=4, 2SG = 64t, NR=1 -> 2 cols/TG, memcmp == 0 with B=1). */
kernel void kont_msl_q2t_fused_swiglu_0ulp_b4(
    device const float4* A   [[buffer(0)]],
    device const uint*   Wg  [[buffer(1)]],
    device const uint*   Wu  [[buffer(2)]],
    device float*        C   [[buffer(3)]],
    constant Q2tParams&  p   [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    const uint row    = tgid.x * 2u + sgid;
    const uint m_base = tgid.y * 4u;
    if (row >= p.N) return;
    const uint nb = p.nb;
    const uint n_w = nb * 8u;
    const uint k_f4 = p.K >> 2u;
    device const half* sg = ((device const half*)Wg) + p.sc_off_h;
    device const half* su = ((device const half*)Wu) + p.sc_off_h;
    float ag[4] = {0,0,0,0}, au[4] = {0,0,0,0};
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        ulong wo = ulong(row) * ulong(n_w) + ulong(wi);
        ulong so = ulong(row) * ulong(nb)  + ulong(blk);
        uint wg = Wg[wo], wu = Wu[wo];
        float dsg = float(sg[so]), dsu = float(su[so]);
        float4 g0 = q2t_u8_to_f4(wg),       g1 = q2t_u8_to_f4(wg >> 8u),
               g2 = q2t_u8_to_f4(wg >> 16u), g3 = q2t_u8_to_f4(wg >> 24u);
        float4 u0 = q2t_u8_to_f4(wu),       u1 = q2t_u8_to_f4(wu >> 8u),
               u2 = q2t_u8_to_f4(wu >> 16u), u3 = q2t_u8_to_f4(wu >> 24u);
        #pragma unroll
        for (uint bm = 0u; bm < 4u; ++bm) {
            uint gm = m_base + bm;
            if (gm < p.B) {
                device const float4* am = A + ulong(gm) * ulong(k_f4) + ulong(wi * 4u);
                float4 x0 = am[0], x1 = am[1], x2 = am[2], x3 = am[3];
                float4 dg = g0 * x0; dg = fma(g1, x1, dg); dg = fma(g2, x2, dg); dg = fma(g3, x3, dg);
                float4 du = u0 * x0; du = fma(u1, x1, du); du = fma(u2, x2, du); du = fma(u3, x3, du);
                ag[bm] += dsg * ((dg.x + dg.y) + (dg.z + dg.w));
                au[bm] += dsu * ((du.x + du.y) + (du.z + du.w));
            }
        }
    }
    #pragma unroll
    for (uint bm = 0u; bm < 4u; ++bm) {
        uint gm = m_base + bm;
        float vg = simd_sum(ag[bm]);
        float vu = simd_sum(au[bm]);
        if (lane == 0u && gm < p.B) {
            C[ulong(gm) * ulong(p.N) + ulong(row)] = (vg / (1.0f + exp(-vg))) * vu;
        }
    }
}

/* 5A. B=1 Q2T Fused Multi-Proj (2..4 outputs in one dispatch, 2SG = 64t, NR=4 -> 8 rows/TG). */
kernel void kont_msl_q2t_fused_multi_b1(
    device const float4*    A  [[buffer(0)]],
    device const uint*      W0 [[buffer(1)]],
    device const uint*      W1 [[buffer(2)]],
    device const uint*      W2 [[buffer(3)]],
    device const uint*      W3 [[buffer(4)]],
    device float*           C0 [[buffer(5)]],
    device float*           C1 [[buffer(6)]],
    device float*           C2 [[buffer(7)]],
    device float*           C3 [[buffer(8)]],
    constant Q2tMultiParams& p [[buffer(9)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    uint g_base = tgid.x * 8u + sgid * 4u;
    uint off = g_base, out_idx = 0u, out_n = p.n0;
    device const uint* W = W0; device float* C = C0; ulong sc_h = p.sc0_h;
    if (off >= p.n0) {
        off -= p.n0; out_idx = 1u; out_n = p.n1; W = W1; C = C1; sc_h = p.sc1_h;
        if (off >= p.n1 && p.n_outs > 2u) {
            off -= p.n1; out_idx = 2u; out_n = p.n2; W = W2; C = C2; sc_h = p.sc2_h;
            if (off >= p.n2 && p.n_outs > 3u) {
                off -= p.n2; out_idx = 3u; out_n = p.n3; W = W3; C = C3; sc_h = p.sc3_h;
            }
        }
    }
    if (out_idx >= p.n_outs || off >= out_n) return;
    /* All 4 rows of this simdgroup stay inside one matrix because every matrix N is a multiple of 8 (or checked). */
    const uint nb = p.nb, n_w = nb * 8u;
    device const half* scales = ((device const half*)W) + sc_h;
    float acc[4] = {0,0,0,0};
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        float4 x0 = A[wi * 4u + 0u], x1 = A[wi * 4u + 1u];
        float4 x2 = A[wi * 4u + 2u], x3 = A[wi * 4u + 3u];
        #pragma unroll
        for (uint r = 0u; r < 4u; ++r) {
            uint row = off + r;
            if (row < out_n) {
                uint w = W[ulong(row) * ulong(n_w) + ulong(wi)];
                acc[r] += float(scales[ulong(row) * ulong(nb) + ulong(blk)]) * q2t_dot16_f32(w, x0, x1, x2, x3);
            }
        }
    }
    #pragma unroll
    for (uint r = 0u; r < 4u; ++r) {
        float v = simd_sum(acc[r]);
        if (lane == 0u && off + r < out_n) C[off + r] = v;
    }
}

/* 6A. FastCommodity 16.0 KB Direct-A_f16 Q2T AMX 8x64 (BK=128, 4 SGs = 128t, HW transpose!).
 *     Covers B in [2..24] (speculative w=4..8, concurrent COW K=4..8, P=16 prefill).
 *     Requires `A_f16` padded to ceil(B/8)*8 rows via `kont_msl_f32_to_f16_pad`. */
kernel void kont_msl_q2t_amx_8x64_dirA(
    device const half*  A_f16 [[buffer(0)]],
    device const uint4* W_q2t [[buffer(1)]],
    device float*       C     [[buffer(2)]],
    constant Q2tParams& p     [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]])
{
    threadgroup union {
        half  sB[64][128]; /* 16.0 KB exact -> 2 concurrent TGs/core, zero bank conflicts! */
        float sOut[8][64];
    } smem;

    const uint bm = tgid.y * 8u;
    const uint bn = tgid.x * 64u;
    const uint sg_n = sgid * 16u;
    const uint nb = p.nb;
    const uint n_u4 = nb * 2u;
    device const half* scales = ((device const half*)W_q2t) + p.sc_off_h;

    simdgroup_float8x8 acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    const uint lr = tid >> 1u;       /* 0..63 */
    const uint half_blk = tid & 1u;  /* 0 or 1 */
    const uint gr = bn + lr;
    const bool valid_r = (gr < p.N);

    for (uint blk = 0u; blk < nb; ++blk) {
        uint4 w = valid_r ? W_q2t[ulong(gr) * ulong(n_u4) + ulong(blk * 2u + half_blk)] : uint4(0x55555555u);
        half  s = valid_r ? scales[ulong(gr) * ulong(nb) + ulong(blk)] : half(0.0h);
        threadgroup half4* dst = (threadgroup half4*)(&smem.sB[lr][half_blk * 64u]);
        uint x = w.x;
        dst[0] = q2t_u8_to_h4(x) * s;        dst[1] = q2t_u8_to_h4(x >> 8u) * s;
        dst[2] = q2t_u8_to_h4(x >> 16u) * s; dst[3] = q2t_u8_to_h4(x >> 24u) * s;
        x = w.y;
        dst[4] = q2t_u8_to_h4(x) * s;        dst[5] = q2t_u8_to_h4(x >> 8u) * s;
        dst[6] = q2t_u8_to_h4(x >> 16u) * s; dst[7] = q2t_u8_to_h4(x >> 24u) * s;
        x = w.z;
        dst[8] = q2t_u8_to_h4(x) * s;        dst[9] = q2t_u8_to_h4(x >> 8u) * s;
        dst[10] = q2t_u8_to_h4(x >> 16u) * s; dst[11] = q2t_u8_to_h4(x >> 24u) * s;
        x = w.w;
        dst[12] = q2t_u8_to_h4(x) * s;        dst[13] = q2t_u8_to_h4(x >> 8u) * s;
        dst[14] = q2t_u8_to_h4(x >> 16u) * s; dst[15] = q2t_u8_to_h4(x >> 24u) * s;
        threadgroup_barrier(mem_flags::mem_threadgroup);

        const uint k_base = blk * 128u;
        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1;
            simdgroup_load(ma,  A_f16 + ulong(bm) * ulong(p.K) + ulong(k_base + kk), p.K);
            simdgroup_load(mb0, &smem.sB[sg_n + 0u][kk], 128, ulong2(0, 0), true);
            simdgroup_load(mb1, &smem.sB[sg_n + 8u][kk], 128, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc0, ma, mb0, acc0);
            simdgroup_multiply_accumulate(acc1, ma, mb1, acc1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    simdgroup_store(acc0, &smem.sOut[0][sg_n + 0u], 64);
    simdgroup_store(acc1, &smem.sOut[0][sg_n + 8u], 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint idx = tid; idx < 8u * 64u; idx += 128u) {
        uint lm = idx >> 6u, ln = idx & 63u;
        uint gm = bm + lm, gn = bn + ln;
        if (gm < p.B && gn < p.N) C[ulong(gm) * ulong(p.N) + ulong(gn)] = smem.sOut[lm][ln];
    }
}

/* 6B. FastCommodity 11.0 KB Direct-A_f16 Q2T AMX 64x64 (BK=64, 4 SGs = 128t, HW transpose!).
 *     Bank-conflict-free `sB[64][72]` (9 KB) + `lut[256]` (2 KB) + direct interior store.
 *     Covers B >= 25 (prefill P=32/64/128/256/512). Requires `A_f16` padded to ceil(B/64)*64 rows. */
kernel void kont_msl_q2t_amx_64x64_dirA(
    device const half*  A_f16 [[buffer(0)]],
    device const uint2* W_q2t [[buffer(1)]],
    device float*       C     [[buffer(2)]],
    constant Q2tParams& p     [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]])
{
    threadgroup half4 lut[256];
    for (uint i = tid; i < 256u; i += 128u) lut[i] = q2t_u8_to_h4(i);
    threadgroup union {
        half  sB[64][72];
        float sOut[32][64];
    } smem;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint bm = tgid.y * 64u, bn = tgid.x * 64u;
    const uint sg_m = (sgid >> 1u) * 32u, sg_n = (sgid & 1u) * 32u;
    const uint nb = p.nb, n_u2 = nb * 4u, n_hblks = nb * 2u;
    device const half* scales = ((device const half*)W_q2t) + p.sc_off_h;

    simdgroup_float8x8 acc[4][4];
    #pragma unroll
    for (uint i = 0u; i < 4u; ++i)
        #pragma unroll
        for (uint j = 0u; j < 4u; ++j)
            acc[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    const uint lr = tid >> 1u, wh = tid & 1u, gr = bn + lr;
    const bool valid_r = (gr < p.N);

    for (uint hblk = 0u; hblk < n_hblks; ++hblk) {
        uint blk = hblk >> 1u;
        uint2 w = valid_r ? W_q2t[ulong(gr) * ulong(n_u2) + ulong(hblk * 2u + wh)] : uint2(0x55555555u);
        half  s = valid_r ? scales[ulong(gr) * ulong(nb) + ulong(blk)] : half(0.0h);
        threadgroup half4* dst = (threadgroup half4*)(&smem.sB[lr][wh * 32u]);
        uchar4 bx = as_type<uchar4>(w.x), by = as_type<uchar4>(w.y);
        dst[0] = lut[bx.x] * s; dst[1] = lut[bx.y] * s; dst[2] = lut[bx.z] * s; dst[3] = lut[bx.w] * s;
        dst[4] = lut[by.x] * s; dst[5] = lut[by.y] * s; dst[6] = lut[by.z] * s; dst[7] = lut[by.w] * s;
        threadgroup_barrier(mem_flags::mem_threadgroup);

        const uint k_base = hblk * 64u;
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma[4], mb[4];
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i)
                simdgroup_load(ma[i], A_f16 + ulong(bm + sg_m + i * 8u) * ulong(p.K) + ulong(k_base + kk), p.K);
            #pragma unroll
            for (uint j = 0u; j < 4u; ++j)
                simdgroup_load(mb[j], &smem.sB[sg_n + j * 8u][kk], 72, ulong2(0, 0), true);
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i)
                #pragma unroll
                for (uint j = 0u; j < 4u; ++j)
                    simdgroup_multiply_accumulate(acc[i][j], ma[i], mb[j], acc[i][j]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (bm + 64u <= p.B && bn + 64u <= p.N) {
        #pragma unroll
        for (uint i = 0u; i < 4u; ++i)
            #pragma unroll
            for (uint j = 0u; j < 4u; ++j)
                simdgroup_store(acc[i][j], C + ulong(bm + sg_m + i * 8u) * ulong(p.N) + ulong(bn + sg_n + j * 8u), p.N);
    } else {
        for (uint half_m = 0u; half_m < 2u; ++half_m) {
            if ((sgid >> 1u) == half_m) {
                #pragma unroll
                for (uint i = 0u; i < 4u; ++i)
                    #pragma unroll
                    for (uint j = 0u; j < 4u; ++j)
                        simdgroup_store(acc[i][j], &smem.sOut[i * 8u][sg_n + j * 8u], 64);
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
            for (uint idx = tid; idx < 32u * 64u; idx += 128u) {
                uint lm = idx >> 6u, ln = idx & 63u;
                uint gm = bm + half_m * 32u + lm, gn = bn + ln;
                if (gm < p.B && gn < p.N) C[ulong(gm) * ulong(p.N) + ulong(gn)] = smem.sOut[lm][ln];
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }
    }
}

/* 6C/6D. Parametric FastCommodity 2.25 KB 1-Simdgroup Exact-Scale Q2T AMX (BK=64, 32t, zero cross-SG barrier!).
 *        Uses exact `q2t_u8_to_h4(x) * s` (eliminates FP16 catastrophic cancellation on non-pow2 scales).
 *        BM_TILES=1 -> 8x16 (B in [2..8]); BM_TILES=2 -> 16x16 (B in [9..24], halves weight reads). */
template <uint BM_TILES>
union KontQ2tAmx1SgSmem {
    half  sB[16][72]; /* 2.25 KB, stride-72 bank-conflict-free -> max TG occupancy! */
    float sOut[BM_TILES * 8u][16];
};

template <uint BM_TILES>
static inline void kont_q2t_amx_1sg_impl(device const half* A_f16, device const uint2* W_q2t,
                                         device float* C, constant Q2tParams& p,
                                         threadgroup KontQ2tAmx1SgSmem<BM_TILES>& smem,
                                         uint3 tgid, uint tid) {
    constexpr uint BM = BM_TILES * 8u;
    const uint bm = tgid.y * BM, bn = tgid.x * 16u;
    const uint nb = p.nb, n_u2 = nb * 4u, n_hblks = nb * 2u;
    device const half* scales = ((device const half*)W_q2t) + p.sc_off_h;

    simdgroup_float8x8 acc[BM_TILES][2];
    #pragma unroll
    for (uint mi = 0u; mi < BM_TILES; ++mi) {
        acc[mi][0] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        acc[mi][1] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    }

    const uint lr = tid >> 1u, w_half = tid & 1u, gr = bn + lr;
    const bool valid_r = (gr < p.N);

    for (uint hblk = 0u; hblk < n_hblks; ++hblk) {
        uint blk = hblk >> 1u;
        uint2 w = valid_r ? W_q2t[ulong(gr) * ulong(n_u2) + ulong(hblk * 2u + w_half)] : uint2(0x55555555u);
        half  s = valid_r ? scales[ulong(gr) * ulong(nb) + ulong(blk)] : half(0.0h);
        threadgroup half4* dst = (threadgroup half4*)(&smem.sB[lr][w_half * 32u]);
        uint x = w.x;
        dst[0] = q2t_u8_to_h4(x) * s;        dst[1] = q2t_u8_to_h4(x >> 8u) * s;
        dst[2] = q2t_u8_to_h4(x >> 16u) * s; dst[3] = q2t_u8_to_h4(x >> 24u) * s;
        x = w.y;
        dst[4] = q2t_u8_to_h4(x) * s;        dst[5] = q2t_u8_to_h4(x >> 8u) * s;
        dst[6] = q2t_u8_to_h4(x >> 16u) * s; dst[7] = q2t_u8_to_h4(x >> 24u) * s;
        simdgroup_barrier(mem_flags::mem_threadgroup);

        const uint k_base = hblk * 64u;
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 mb0, mb1;
            simdgroup_load(mb0, &smem.sB[0][kk], 72, ulong2(0, 0), true);
            simdgroup_load(mb1, &smem.sB[8][kk], 72, ulong2(0, 0), true);
            #pragma unroll
            for (uint mi = 0u; mi < BM_TILES; ++mi) {
                simdgroup_half8x8 ma;
                simdgroup_load(ma, A_f16 + ulong(bm + mi * 8u) * ulong(p.K) + ulong(k_base + kk), p.K);
                simdgroup_multiply_accumulate(acc[mi][0], ma, mb0, acc[mi][0]);
                simdgroup_multiply_accumulate(acc[mi][1], ma, mb1, acc[mi][1]);
            }
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    #pragma unroll
    for (uint mi = 0u; mi < BM_TILES; ++mi) {
        simdgroup_store(acc[mi][0], &smem.sOut[mi * 8u][0], 16);
        simdgroup_store(acc[mi][1], &smem.sOut[mi * 8u][8], 16);
    }
    simdgroup_barrier(mem_flags::mem_threadgroup);

    for (uint idx = tid; idx < BM * 16u; idx += 32u) {
        uint lm = idx >> 4u, ln = idx & 15u;
        uint gm = bm + lm, gn = bn + ln;
        if (gm < p.B && gn < p.N) C[ulong(gm) * ulong(p.N) + ulong(gn)] = smem.sOut[lm][ln];
    }
}

kernel void kont_msl_q2t_amx_8x16_bk64_1sg(
    device const half* A_f16 [[buffer(0)]], device const uint2* W_q2t [[buffer(1)]],
    device float* C [[buffer(2)]], constant Q2tParams& p [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]]) {
    threadgroup KontQ2tAmx1SgSmem<1u> smem;
    kont_q2t_amx_1sg_impl<1u>(A_f16, W_q2t, C, p, smem, tgid, tid);
}

kernel void kont_msl_q2t_amx_16x16_bk64_1sg(
    device const half* A_f16 [[buffer(0)]], device const uint2* W_q2t [[buffer(1)]],
    device float* C [[buffer(2)]], constant Q2tParams& p [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]]) {
    threadgroup KontQ2tAmx1SgSmem<2u> smem;
    kont_q2t_amx_1sg_impl<2u>(A_f16, W_q2t, C, p, smem, tgid, tid);
}

/* 6E. FastCommodity 11.0 KB Direct-A_f16 Fused Gate+Up+SwiGLU Q2T AMX 64x32 (BK=64, 4 SGs = 128t).
 *     Eliminates intermediate buf_gate / buf_up DRAM traffic for B in [25..256] (P=64..256). */
kernel void kont_msl_q2t_amx_fused_swiglu_64x32_dirA(
    device const half*  A_f16 [[buffer(0)]],
    device const uint*  Wg    [[buffer(1)]],
    device const uint*  Wu    [[buffer(2)]],
    device float*       C     [[buffer(3)]],
    constant Q2tParams& p     [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]])
{
    threadgroup half4 lut[256];
    for (uint i = tid; i < 256u; i += 128u) lut[i] = q2t_u8_to_h4(i);
    threadgroup union {
        struct { half sBg[32][72]; half sBu[32][72]; } b;
        struct { float g[32][32]; float u[32][32]; } out;
    } smem;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint bm = tgid.y * 64u, bn = tgid.x * 32u;
    const uint sg_m = (sgid >> 1u) * 32u, sg_n = (sgid & 1u) * 16u;
    const uint nb = p.nb, n_u = nb * 8u, n_hblks = nb * 2u;
    device const half* sg = ((device const half*)Wg) + p.sc_off_h;
    device const half* su = ((device const half*)Wu) + p.sc_off_h;

    simdgroup_float8x8 ag[4][2], au[4][2];
    #pragma unroll
    for (uint i = 0u; i < 4u; ++i)
        #pragma unroll
        for (uint j = 0u; j < 2u; ++j) {
            ag[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
            au[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        }

    const uint lr = tid >> 2u, q4 = tid & 3u, gr = bn + lr;
    const bool valid_r = (gr < p.N);
    const uint ac = q4 * 16u;

    for (uint hblk = 0u; hblk < n_hblks; ++hblk) {
        uint blk = hblk >> 1u;
        ulong woff = ulong(gr) * ulong(n_u) + ulong(hblk * 4u + q4);
        ulong soff = ulong(gr) * ulong(nb)  + ulong(blk);
        uint wg = valid_r ? Wg[woff] : 0x55555555u;
        uint wu = valid_r ? Wu[woff] : 0x55555555u;
        half scg = valid_r ? sg[soff] : half(0.0h);
        half scu = valid_r ? su[soff] : half(0.0h);
        threadgroup half4* dg = (threadgroup half4*)(&smem.b.sBg[lr][ac]);
        threadgroup half4* du = (threadgroup half4*)(&smem.b.sBu[lr][ac]);
        uchar4 bg = as_type<uchar4>(wg), bu = as_type<uchar4>(wu);
        dg[0]=lut[bg.x]*scg; dg[1]=lut[bg.y]*scg; dg[2]=lut[bg.z]*scg; dg[3]=lut[bg.w]*scg;
        du[0]=lut[bu.x]*scu; du[1]=lut[bu.y]*scu; du[2]=lut[bu.z]*scu; du[3]=lut[bu.w]*scu;
        threadgroup_barrier(mem_flags::mem_threadgroup);

        const uint k_base = hblk * 64u;
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma[4], mbg0, mbg1, mbu0, mbu1;
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i)
                simdgroup_load(ma[i], A_f16 + ulong(bm + sg_m + i * 8u) * ulong(p.K) + ulong(k_base + kk), p.K);
            simdgroup_load(mbg0, &smem.b.sBg[sg_n + 0u][kk], 72, ulong2(0, 0), true);
            simdgroup_load(mbg1, &smem.b.sBg[sg_n + 8u][kk], 72, ulong2(0, 0), true);
            simdgroup_load(mbu0, &smem.b.sBu[sg_n + 0u][kk], 72, ulong2(0, 0), true);
            simdgroup_load(mbu1, &smem.b.sBu[sg_n + 8u][kk], 72, ulong2(0, 0), true);
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) {
                simdgroup_multiply_accumulate(ag[i][0], ma[i], mbg0, ag[i][0]);
                simdgroup_multiply_accumulate(ag[i][1], ma[i], mbg1, ag[i][1]);
                simdgroup_multiply_accumulate(au[i][0], ma[i], mbu0, au[i][0]);
                simdgroup_multiply_accumulate(au[i][1], ma[i], mbu1, au[i][1]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    for (uint half_m = 0u; half_m < 2u; ++half_m) {
        if ((sgid >> 1u) == half_m) {
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i)
                #pragma unroll
                for (uint j = 0u; j < 2u; ++j) {
                    simdgroup_store(ag[i][j], &smem.out.g[i * 8u][sg_n + j * 8u], 32);
                    simdgroup_store(au[i][j], &smem.out.u[i * 8u][sg_n + j * 8u], 32);
                }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 32u * 32u; idx += 128u) {
            uint lm = idx >> 5u, ln = idx & 31u;
            uint gm = bm + half_m * 32u + lm, gn = bn + ln;
            if (gm < p.B && gn < p.N) {
                float gv = smem.out.g[lm][ln];
                C[ulong(gm) * ulong(p.N) + ulong(gn)] = (gv / (1.0f + exp(-gv))) * smem.out.u[lm][ln];
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}
)";

#endif /* KONTINUUM_SHADERS_Q2T_H */
