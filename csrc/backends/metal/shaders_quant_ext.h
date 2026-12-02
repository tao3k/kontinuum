/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 5 (ADR-0006 Step B + ADR-0021):
 *   - Qwen3 per-head QK-RMSNorm (`kont_msl_head_rmsnorm_0ulp`)
 *   - Multi-Quant Embedding Gathers (`BF16`, `FP8_E4M3`, `Q8_0`, `Q4_K_M`, `Q6_K`)
 *   - ADR-0021 Parametric 0-ULP `simdgroup_float8x8` Tiled AMX GEMM Family
 *     (`1sg_8x16`, `16x64`, `32x64`, `64x64`, `BK=32`, Quint #29 & Lean Thms 100--102):
 *     ONE C++14 MSL template family parameterized by 5 compact `DequantLoader`
 *     trait structs replaces all 5 legacy scalar 1x1 GEMV loops and ad-hoc `q8_0_b8`,
 *     delivering 8x--64x weight reuse and literal `memcmp == 0` (0-ULP) invariance
 *     across every batch size `B = 1..2048` on Apple Silicon AMX.
 */

#ifndef KONTINUUM_SHADERS_QUANT_EXT_H
#define KONTINUUM_SHADERS_QUANT_EXT_H

static NSString *const kKontinuumMslQuantExtPart = @R"(

/* =========================================================================
 * 1. Qwen3 Per-Head Q/K RMSNorm (before RoPE)
 *    Scalar helpers & 8-dtype DequantLoader traits live in `shaders_dequant_traits.h`.
 * ========================================================================= */
struct HeadRmsParams {
    uint  B;
    uint  n_heads;
    uint  head_dim;
    float eps;
};

kernel void kont_msl_head_rmsnorm_0ulp(
    device float*       X      [[buffer(0)]],
    device const float* weight [[buffer(1)]],
    constant HeadRmsParams& p  [[buffer(2)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  lane                 [[thread_index_in_simdgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;
    uint base = (b * p.n_heads + h) * p.head_dim;
    float ssq = 0.0f;
    for (uint d = lane; d < p.head_dim; d += 32u) {
        float v = X[base + d];
        ssq = ssq + (v * v);
    }
    float total = simd_broadcast(kont_simd_reduce_sum_0ulp(ssq), 0);
    float inv_rms = 1.0f / sqrt(total / float(p.head_dim) + p.eps);
    for (uint d = lane; d < p.head_dim; d += 32u) {
        X[base + d] = (X[base + d] * inv_rms) * weight[d];
    }
}

/* =========================================================================
 * 2. Multi-Quant Embedding Gathers (BF16, FP8_E4M3, Q8_0, Q4_K_M, Q6_K)
 * ========================================================================= */

kernel void kont_msl_embed_gather_bf16(
    device const ushort* tok_embed [[buffer(0)]],
    device const int*    in_tokens [[buffer(1)]],
    device float*        X         [[buffer(2)]],
    constant EmbedParams& p        [[buffer(3)]],
    uint2 gid                      [[thread_position_in_grid]])
{
    uint h = gid.x, b = gid.y;
    if (b >= p.B || h >= p.H) return;
    uint tid = uint(in_tokens[b]);
    X[ulong(b) * p.H + h] = kont_bf16_bits_to_f32(tok_embed[ulong(tid) * p.H + h]);
}

kernel void kont_msl_embed_gather_fp8_e4m3(
    device const uchar* tok_embed [[buffer(0)]],
    device const int*   in_tokens [[buffer(1)]],
    device float*       X         [[buffer(2)]],
    constant Q4EmbedParams& p     [[buffer(3)]],
    uint2 gid                     [[thread_position_in_grid]])
{
    uint h = gid.x, b = gid.y;
    if (b >= p.B || h >= p.H) return;
    uint tid = uint(in_tokens[b]);
    X[ulong(b) * p.H + h] = kont_fp8_e4m3_unpack(tok_embed[ulong(tid) * p.H + h])
                          * kont_fp8_block_scale(tok_embed, p.qs_offset_bytes, tid, h);
}

kernel void kont_msl_embed_gather_q8_0(
    device const uchar* tok_embed [[buffer(0)]],
    device const int*   in_tokens [[buffer(1)]],
    device float*       X         [[buffer(2)]],
    constant EmbedParams& p       [[buffer(3)]],
    uint2 gid                     [[thread_position_in_grid]])
{
    uint h = gid.x, b = gid.y;
    if (b >= p.B || h >= p.H) return;
    ulong tid = ulong(uint(in_tokens[b]));
    ulong nb  = ulong(p.H >> 5u);
    ulong blk = ulong(h >> 5u);
    uint  inb = h & 31u;
    device const uchar* bp = tok_embed + (tid * nb + blk) * 34ul;
    float d = kont_f16_le_to_f32(bp[0], bp[1]);
    int   q = int(char(bp[2u + inb]));
    X[ulong(b) * p.H + h] = float(q) * d;
}

kernel void kont_msl_embed_gather_q4_k(
    device const uchar* tok_embed [[buffer(0)]],
    device const int*   in_tokens [[buffer(1)]],
    device float*       X         [[buffer(2)]],
    constant EmbedParams& p       [[buffer(3)]],
    uint2 gid                     [[thread_position_in_grid]])
{
    uint h = gid.x, b = gid.y;
    if (b >= p.B || h >= p.H) return;
    ulong tid = ulong(uint(in_tokens[b]));
    ulong nb  = ulong(p.H >> 8u);
    ulong blk = ulong(h >> 8u);
    uint  inb = h & 255u;
    device const uchar* bp = tok_embed + (tid * nb + blk) * 144ul;
    float d    = kont_f16_le_to_f32(bp[0], bp[1]);
    float dmin = kont_f16_le_to_f32(bp[2], bp[3]);
    device const uchar* sb = bp + 4u;
    device const uchar* qs = bp + 16u;
    uint j = inb >> 5u;
    uint sc, mn;
    if (j < 4u) {
        sc = uint(sb[j] & 63u);
        mn = uint(sb[j + 4u] & 63u);
    } else {
        sc = uint(sb[j + 4u] & 0xFu) | (uint(sb[j - 4u] >> 6u) << 4u);
        mn = uint(sb[j + 4u] >> 4u)  | (uint(sb[j] >> 6u) << 4u);
    }
    uint g  = inb >> 6u;
    uint l  = inb & 31u;
    uchar qb = qs[g * 32u + l];
    uint qv = ((inb & 32u) == 0u) ? uint(qb & 0xFu) : uint(qb >> 4u);
    X[ulong(b) * p.H + h] = (d * float(sc)) * float(qv) - (dmin * float(mn));
}

kernel void kont_msl_embed_gather_q6_k(
    device const uchar* tok_embed [[buffer(0)]],
    device const int*   in_tokens [[buffer(1)]],
    device float*       X         [[buffer(2)]],
    constant EmbedParams& p       [[buffer(3)]],
    uint2 gid                     [[thread_position_in_grid]])
{
    uint h = gid.x, b = gid.y;
    if (b >= p.B || h >= p.H) return;
    ulong tid = ulong(uint(in_tokens[b]));
    ulong nb  = ulong(p.H >> 8u);
    ulong blk = ulong(h >> 8u);
    uint  inb = h & 255u;
    device const uchar* bp = tok_embed + (tid * nb + blk) * 210ul;
    uint half_i = inb >> 7u;
    uint rem    = inb & 127u;
    uint quad   = rem >> 5u;
    uint l      = rem & 31u;
    uint is     = l >> 4u;
    device const uchar* ql = bp + half_i * 64u;
    device const uchar* qh = bp + 128u + half_i * 32u;
    device const char*  sc = (device const char*)(bp + 192u) + half_i * 8u;
    float d = kont_f16_le_to_f32(bp[208], bp[209]);
    uint ql_v = ((quad == 0u) ? uint(ql[l] & 0xFu) :
                 (quad == 1u) ? uint(ql[l + 32u] & 0xFu) :
                 (quad == 2u) ? uint(ql[l] >> 4u) :
                                uint(ql[l + 32u] >> 4u));
    uint qh_v = (uint(qh[l]) >> (quad * 2u)) & 3u;
    int  q    = int(ql_v | (qh_v << 4u)) - 32;
    X[ulong(b) * p.H + h] = d * float(sc[is + quad * 2u]) * float(q);
}

kernel void kont_msl_embed_gather_mxfp4(
    device const uchar* tok_embed [[buffer(0)]],
    device const int*   in_tokens [[buffer(1)]],
    device float*       X         [[buffer(2)]],
    constant EmbedParams& p       [[buffer(3)]],
    uint2 gid                     [[thread_position_in_grid]])
{
    uint h = gid.x, b = gid.y;
    if (b >= p.B || h >= p.H) return;
    ulong tid = ulong(uint(in_tokens[b]));
    ulong nb  = ulong(p.H >> 5u);
    ulong blk = ulong(h >> 5u);
    uint  inb = h & 31u;
    device const uchar* bp = tok_embed + (tid * nb + blk) * 17ul;
    uchar qb = bp[1u + (inb & 15u)];
    uint nib = (inb < 16u) ? uint(qb & 0xFu) : uint(qb >> 4u);
    X[ulong(b) * p.H + h] = kont_mxfp4_e2m1_to_f32(nib) * kont_e8m0_to_f32(bp[0]);
}

kernel void kont_msl_embed_gather_ptq1_0(
    device const uchar* tok_embed [[buffer(0)]],
    device const int*   in_tokens [[buffer(1)]],
    device float*       X         [[buffer(2)]],
    constant EmbedParams& p       [[buffer(3)]],
    uint2 gid                     [[thread_position_in_grid]])
{
    uint h = gid.x, b = gid.y;
    if (b >= p.B || h >= p.H) return;
    ulong tid = ulong(uint(in_tokens[b]));
    ulong nb  = ulong(p.H >> 7u);
    ulong blk = ulong(h >> 7u);
    uint  inb = h & 127u;
    device const uchar* bp = tok_embed + (tid * nb + blk) * 28ul;
    X[ulong(b) * p.H + h] = kont_ptq1_read_in_block(bp, inb, kont_f16_le_to_f32(bp[26], bp[27]));
}

/* =========================================================================
 * 3. Universal 0-ULP `simdgroup_float8x8` Tile Templates (`BK=32`, step-8 MMA)
 *    DequantLoader traits (`KontBf16Loader`, `KontFp8E4m3Loader`, `KontQ80Loader`,
 *    `KontQ4KMLoader`, `KontQ6KLoader`) are shared from `shaders_dequant_traits.h`.
 * ========================================================================= */

template <typename Loader>
inline void kont_msl_ext_gemm_1sg_8x16_body(
    device const float* A, device const uchar* W, device float* C,
    constant Q4GemmParams& p, uint2 tgid, uint lane,
    threadgroup float (&sA)[8][36], threadgroup float (&sW)[16][36])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 16u;
    if (b0 >= p.B || n0 >= p.N) return;
    uint nr = min(8u, p.B - b0);

    /* BK=32: 3,456 B TG SRAM -> zero threadgroup_barrier, peak simdgroup occupancy. */
    for (uint r = nr; r < 8u; ++r) sA[r][lane] = 0.0f;

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint rw = lane >> 1u;
    uint hw = lane & 1u;
    uint ng = n0 + rw;

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        bool valid_k = (k_base + lane < p.K);
        for (uint r = 0u; r < nr; ++r) {
            sA[r][lane] = valid_k ? A[ulong(b0 + r) * ulong(p.K) + ulong(k_base + lane)] : 0.0f;
        }
        Loader::load_16(W, p.qs_offset_bytes, ng, p.N, k_base, p.K, hw, &sW[rw][hw << 4u]);
        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w0,  &sW[0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1,  &sW[8][ks], 36, ulong2(0, 0), true);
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
        if (n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = sOut[idx];
    }
}

/* ADR-0035: High-Occupancy 4-Simdgroup BK=64 8x32 Extended AMX Tile (`128` threads,
 * `10.9 KB` TG SRAM <= 16 KB, full 128B cache-line row fetches for BF16, ONLY 1
 * accumulator/sg -> zero register spill, 2x fewer barriers, identical step-8 MMA -> 0-ULP). */
template <typename Loader>
inline void kont_msl_ext_gemm_8x32_body(
    device const float* A, device const uchar* W, device float* C,
    Q4GemmParams p, uint2 tgid, uint tid, uint sg,
    threadgroup float (&sA)[8][68], threadgroup float (&sW)[32][68])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 32u;
    if (b0 >= p.B || n0 >= p.N) return;

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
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

    for (uint k_base = 0u; k_base < p.K; k_base += 64u) {
        if (va) {
            if ((p.K & 3u) == 0u && k_base + ca0 + 3u < p.K) {
                *(threadgroup float4*)(&sA[r_a][ca0]) =
                    *(device const float4*)(A + ulong(bg) * ulong(p.K) + ulong(k_base + ca0));
            } else {
                for (uint j = 0u; j < 4u; ++j)
                    sA[r_a][ca0 + j] = (k_base + ca0 + j < p.K)
                        ? A[ulong(bg) * ulong(p.K) + ulong(k_base + ca0 + j)] : 0.0f;
            }
        }
        uint kb32 = k_base + (bi << 5u);
        Loader::load_16(W, p.qs_offset_bytes, ng, p.N, kb32, p.K, hw, &sW[r_w][(bi << 5u) + (hw << 4u)]);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 68);
            simdgroup_load(w_m, &sW[sg_n][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc, a_m, w_m, acc);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(acc, sOut + sg_n, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (va) {
        uint co = (tid & 15u) << 1u;
        if ((p.N & 1u) == 0u && n0 + co + 1u < p.N) {
            *(device float2*)(C + ulong(bg) * ulong(p.N) + ulong(n0 + co)) =
                *(threadgroup float2*)(&sOut[r_a * 32u + co]);
        } else {
            if (n0 + co      < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + co)]      = sOut[r_a * 32u + co];
            if (n0 + co + 1u < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + co + 1u)] = sOut[r_a * 32u + co + 1u];
        }
    }
}

template <typename Loader>
inline void kont_msl_ext_gemm_16x64_body(
    device const float* A, device const uchar* W, device float* C,
    Q4GemmParams p, uint2 tgid, uint tid, uint sg,
    threadgroup float (&sA)[16][36], threadgroup float (&sW)[64][36])
{
    uint b0 = tgid.y * 16u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    /* 11,520 B TG SRAM (<= 16 KB -> 2 TGs/core). */
    simdgroup_float8x8 c00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint sg_n = sg * 16u;
    uint ra   = tid >> 3u;
    uint ca   = (tid & 7u) << 2u;
    uint bg   = b0 + ra;
    bool va   = (bg < p.B);
    if (!va) *(threadgroup float4*)(&sA[ra][ca]) = float4(0.0f);

    uint rw = tid >> 1u;
    uint hw = tid & 1u;
    uint ng = n0 + rw;

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        if (va) {
            if ((p.K & 3u) == 0u && k_base + ca + 3u < p.K) {
                *(threadgroup float4*)(&sA[ra][ca]) =
                    *(device const float4*)(A + ulong(bg) * ulong(p.K) + ulong(k_base + ca));
            } else {
                for (uint j = 0u; j < 4u; ++j)
                    sA[ra][ca + j] = (k_base + ca + j < p.K) ? A[ulong(bg) * ulong(p.K) + ulong(k_base + ca + j)] : 0.0f;
            }
        }
        Loader::load_16(W, p.qs_offset_bytes, ng, p.N, k_base, p.K, hw, &sW[rw][hw << 4u]);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a0, a1, w0, w1;
            simdgroup_load(a0, &sA[0][ks], 36);
            simdgroup_load(a1, &sA[8][ks], 36);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c00, a0, w0, c00);
            simdgroup_multiply_accumulate(c01, a0, w1, c01);
            simdgroup_multiply_accumulate(c10, a1, w0, c10);
            simdgroup_multiply_accumulate(c11, a1, w1, c11);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(c00, sOut + 0u * 64u + sg_n + 0u, 64);
    simdgroup_store(c01, sOut + 0u * 64u + sg_n + 8u, 64);
    simdgroup_store(c10, sOut + 8u * 64u + sg_n + 0u, 64);
    simdgroup_store(c11, sOut + 8u * 64u + sg_n + 8u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (va) {
        uint co = (tid & 7u) << 3u;
        if ((p.N & 3u) == 0u && n0 + co + 7u < p.N) {
            *(device float4*)(C + ulong(bg) * ulong(p.N) + ulong(n0 + co + 0u)) = *(threadgroup float4*)(sOut + ra * 64u + co + 0u);
            *(device float4*)(C + ulong(bg) * ulong(p.N) + ulong(n0 + co + 4u)) = *(threadgroup float4*)(sOut + ra * 64u + co + 4u);
        } else {
            for (uint j = 0u; j < 8u; ++j)
                if (n0 + co + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + co + j)] = sOut[ra * 64u + co + j];
        }
    }
}

template <typename Loader>
inline void kont_msl_ext_gemm_32x64_body(
    device const float* A, device const uchar* W, device float* C,
    Q4GemmParams p, uint2 tgid, uint tid, uint sg,
    threadgroup float (&sA)[32][36], threadgroup float (&sW)[64][36])
{
    uint b0 = tgid.y * 32u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    /* 13,824 B TG SRAM (<= 16 KB -> 2 TGs/core). */
    simdgroup_float8x8 c00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u) * 32u;

    uint ra = tid >> 2u;
    uint ca = (tid & 3u) << 3u;
    uint bg = b0 + ra;
    bool va = (bg < p.B);
    if (!va) {
        *(threadgroup float4*)(&sA[ra][ca + 0u]) = float4(0.0f);
        *(threadgroup float4*)(&sA[ra][ca + 4u]) = float4(0.0f);
    }

    uint rw = tid >> 1u;
    uint hw = tid & 1u;
    uint ng = n0 + rw;

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        if (va) {
            if ((p.K & 3u) == 0u && k_base + ca + 7u < p.K) {
                *(threadgroup float4*)(&sA[ra][ca + 0u]) = *(device const float4*)(A + ulong(bg) * ulong(p.K) + ulong(k_base + ca + 0u));
                *(threadgroup float4*)(&sA[ra][ca + 4u]) = *(device const float4*)(A + ulong(bg) * ulong(p.K) + ulong(k_base + ca + 4u));
            } else {
                for (uint j = 0u; j < 8u; ++j)
                    sA[ra][ca + j] = (k_base + ca + j < p.K) ? A[ulong(bg) * ulong(p.K) + ulong(k_base + ca + j)] : 0.0f;
            }
        }
        Loader::load_16(W, p.qs_offset_bytes, ng, p.N, k_base, p.K, hw, &sW[rw][hw << 4u]);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a0, a1, w0, w1, w2, w3;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 36);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 36);
            simdgroup_load(w0, &sW[sg_n +  0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n +  8u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w2, &sW[sg_n + 16u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w3, &sW[sg_n + 24u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c00, a0, w0, c00);
            simdgroup_multiply_accumulate(c01, a0, w1, c01);
            simdgroup_multiply_accumulate(c02, a0, w2, c02);
            simdgroup_multiply_accumulate(c03, a0, w3, c03);
            simdgroup_multiply_accumulate(c10, a1, w0, c10);
            simdgroup_multiply_accumulate(c11, a1, w1, c11);
            simdgroup_multiply_accumulate(c12, a1, w2, c12);
            simdgroup_multiply_accumulate(c13, a1, w3, c13);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(c00, sOut + (sg_m + 0u) * 64u + sg_n +  0u, 64);
    simdgroup_store(c01, sOut + (sg_m + 0u) * 64u + sg_n +  8u, 64);
    simdgroup_store(c02, sOut + (sg_m + 0u) * 64u + sg_n + 16u, 64);
    simdgroup_store(c03, sOut + (sg_m + 0u) * 64u + sg_n + 24u, 64);
    simdgroup_store(c10, sOut + (sg_m + 8u) * 64u + sg_n +  0u, 64);
    simdgroup_store(c11, sOut + (sg_m + 8u) * 64u + sg_n +  8u, 64);
    simdgroup_store(c12, sOut + (sg_m + 8u) * 64u + sg_n + 16u, 64);
    simdgroup_store(c13, sOut + (sg_m + 8u) * 64u + sg_n + 24u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (va) {
        uint co = (tid & 3u) << 4u;
        if ((p.N & 3u) == 0u && n0 + co + 15u < p.N) {
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u)
                *(device float4*)(C + ulong(bg) * ulong(p.N) + ulong(n0 + co + j)) =
                    *(threadgroup float4*)(sOut + ra * 64u + co + j);
        } else {
            for (uint j = 0u; j < 16u; ++j)
                if (n0 + co + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + co + j)] = sOut[ra * 64u + co + j];
        }
    }
}

template <typename Loader>
inline void kont_msl_ext_gemm_64x64_body(
    device const float* A, device const uchar* W, device float* C,
    constant Q4GemmParams& p, uint2 tgid, uint tid, uint sg,
    threadgroup float (&sA)[64][36], threadgroup float (&sW)[64][36])
{
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    /* 18,432 B TG SRAM (<= 32 KB); 64x weight reuse; parallel A & W staging. */
    simdgroup_float8x8 c00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u) * 32u;

    uint t2 = tid & 127u;
    uint r_half = t2 >> 1u;
    uint h_half = t2 & 1u;
    uint ca0 = h_half << 4u;
    uint bg_a = b0 + r_half;
    bool va = (bg_a < p.B);
    if (tid >= 128u && !va) {
        #pragma unroll
        for (uint j = 0u; j < 16u; j += 4u) *(threadgroup float4*)(&sA[r_half][ca0 + j]) = float4(0.0f);
    }

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        if (tid < 128u) {
            Loader::load_16(W, p.qs_offset_bytes, n0 + r_half, p.N, k_base, p.K, h_half, &sW[r_half][ca0]);
        } else if (va) {
            if ((p.K & 3u) == 0u && k_base + ca0 + 15u < p.K) {
                device const float* ap = A + ulong(bg_a) * ulong(p.K) + ulong(k_base + ca0);
                #pragma unroll
                for (uint j = 0u; j < 16u; j += 4u)
                    *(threadgroup float4*)(&sA[r_half][ca0 + j]) = *(device const float4*)(ap + j);
            } else {
                for (uint j = 0u; j < 16u; ++j)
                    sA[r_half][ca0 + j] = (k_base + ca0 + j < p.K)
                        ? A[ulong(bg_a) * ulong(p.K) + ulong(k_base + ca0 + j)] : 0.0f;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a0, a1, w0, w1, w2, w3;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 36);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 36);
            simdgroup_load(w0, &sW[sg_n +  0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n +  8u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w2, &sW[sg_n + 16u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w3, &sW[sg_n + 24u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c00, a0, w0, c00);
            simdgroup_multiply_accumulate(c01, a0, w1, c01);
            simdgroup_multiply_accumulate(c02, a0, w2, c02);
            simdgroup_multiply_accumulate(c03, a0, w3, c03);
            simdgroup_multiply_accumulate(c10, a1, w0, c10);
            simdgroup_multiply_accumulate(c11, a1, w1, c11);
            simdgroup_multiply_accumulate(c12, a1, w2, c12);
            simdgroup_multiply_accumulate(c13, a1, w3, c13);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (b0 + 64u <= p.B && n0 + 64u <= p.N) {
        simdgroup_store(c00, C + ulong(b0 + sg_m + 0u) * ulong(p.N) + ulong(n0 + sg_n +  0u), ulong(p.N));
        simdgroup_store(c01, C + ulong(b0 + sg_m + 0u) * ulong(p.N) + ulong(n0 + sg_n +  8u), ulong(p.N));
        simdgroup_store(c02, C + ulong(b0 + sg_m + 0u) * ulong(p.N) + ulong(n0 + sg_n + 16u), ulong(p.N));
        simdgroup_store(c03, C + ulong(b0 + sg_m + 0u) * ulong(p.N) + ulong(n0 + sg_n + 24u), ulong(p.N));
        simdgroup_store(c10, C + ulong(b0 + sg_m + 8u) * ulong(p.N) + ulong(n0 + sg_n +  0u), ulong(p.N));
        simdgroup_store(c11, C + ulong(b0 + sg_m + 8u) * ulong(p.N) + ulong(n0 + sg_n +  8u), ulong(p.N));
        simdgroup_store(c12, C + ulong(b0 + sg_m + 8u) * ulong(p.N) + ulong(n0 + sg_n + 16u), ulong(p.N));
        simdgroup_store(c13, C + ulong(b0 + sg_m + 8u) * ulong(p.N) + ulong(n0 + sg_n + 24u), ulong(p.N));
        return;
    }

    threadgroup float* outL = &sA[0][0];
    threadgroup float* outR = &sW[0][0];
    threadgroup float* dst = (sg_n == 0u) ? outL : outR;
    simdgroup_store(c00, dst + (sg_m + 0u) * 32u +  0u, 32);
    simdgroup_store(c01, dst + (sg_m + 0u) * 32u +  8u, 32);
    simdgroup_store(c02, dst + (sg_m + 0u) * 32u + 16u, 32);
    simdgroup_store(c03, dst + (sg_m + 0u) * 32u + 24u, 32);
    simdgroup_store(c10, dst + (sg_m + 8u) * 32u +  0u, 32);
    simdgroup_store(c11, dst + (sg_m + 8u) * 32u +  8u, 32);
    simdgroup_store(c12, dst + (sg_m + 8u) * 32u + 16u, 32);
    simdgroup_store(c13, dst + (sg_m + 8u) * 32u + 24u, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    uint ro = tid >> 2u;
    uint co = (tid & 3u) << 3u;
    uint bg = b0 + ro;
    if (bg < p.B) {
        for (uint j = 0u; j < 8u; ++j) {
            if (n0 + co + j < p.N)
                C[ulong(bg) * ulong(p.N) + ulong(n0 + co + j)] = outL[ro * 32u + co + j];
            if (n0 + 32u + co + j < p.N)
                C[ulong(bg) * ulong(p.N) + ulong(n0 + 32u + co + j)] = outR[ro * 32u + co + j];
        }
    }
}

/* ADR-0038: Direct-A Zero-Copy `64x64` (`BK=64`, `sW[64][64] = 16,384 B <= 16 KB`):
 *   - Eliminates `sA[64][36]` completely (doubles TG occupancy to 2 TGs/core).
 *   - All 256 threads load 64x64 full 128B BF16 cache lines with 2x fewer barriers.
 *   - Exact step-8 `simdgroup_float8x8` MMA order -> literal 0-ULP (`memcmp == 0`)!
 *   - Caller guarantees interior alignment: `B % 64 == 0 && N % 64 == 0 && K % 64 == 0`. */
template <typename Loader>
inline void kont_msl_ext_gemm_64x64_dirA_body(
    device const float* A, device const uchar* W, device float* C,
    constant Q4GemmParams& p, uint2 tgid, uint tid, uint sg,
    threadgroup float (&sW)[64][64])
{
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    simdgroup_float8x8 c00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u) * 32u;
    uint r_w  = tid >> 2u;
    uint bi   = (tid >> 1u) & 1u;
    uint hw   = tid & 1u;

    for (uint k_base = 0u; k_base < p.K; k_base += 64u) {
        Loader::load_16(W, p.qs_offset_bytes, n0 + r_w, p.N,
                        k_base + (bi << 5u), p.K, hw, &sW[r_w][(bi << 5u) + (hw << 4u)]);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a0, a1, w0, w1, w2, w3;
            simdgroup_load(a0, A + ulong(b0 + sg_m + 0u) * ulong(p.K) + ulong(k_base + ks), ulong(p.K));
            simdgroup_load(a1, A + ulong(b0 + sg_m + 8u) * ulong(p.K) + ulong(k_base + ks), ulong(p.K));
            simdgroup_load(w0, &sW[sg_n +  0u][ks], 64, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n +  8u][ks], 64, ulong2(0, 0), true);
            simdgroup_load(w2, &sW[sg_n + 16u][ks], 64, ulong2(0, 0), true);
            simdgroup_load(w3, &sW[sg_n + 24u][ks], 64, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c00, a0, w0, c00);
            simdgroup_multiply_accumulate(c01, a0, w1, c01);
            simdgroup_multiply_accumulate(c02, a0, w2, c02);
            simdgroup_multiply_accumulate(c03, a0, w3, c03);
            simdgroup_multiply_accumulate(c10, a1, w0, c10);
            simdgroup_multiply_accumulate(c11, a1, w1, c11);
            simdgroup_multiply_accumulate(c12, a1, w2, c12);
            simdgroup_multiply_accumulate(c13, a1, w3, c13);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    simdgroup_store(c00, C + ulong(b0 + sg_m + 0u) * ulong(p.N) + ulong(n0 + sg_n +  0u), ulong(p.N));
    simdgroup_store(c01, C + ulong(b0 + sg_m + 0u) * ulong(p.N) + ulong(n0 + sg_n +  8u), ulong(p.N));
    simdgroup_store(c02, C + ulong(b0 + sg_m + 0u) * ulong(p.N) + ulong(n0 + sg_n + 16u), ulong(p.N));
    simdgroup_store(c03, C + ulong(b0 + sg_m + 0u) * ulong(p.N) + ulong(n0 + sg_n + 24u), ulong(p.N));
    simdgroup_store(c10, C + ulong(b0 + sg_m + 8u) * ulong(p.N) + ulong(n0 + sg_n +  0u), ulong(p.N));
    simdgroup_store(c11, C + ulong(b0 + sg_m + 8u) * ulong(p.N) + ulong(n0 + sg_n +  8u), ulong(p.N));
    simdgroup_store(c12, C + ulong(b0 + sg_m + 8u) * ulong(p.N) + ulong(n0 + sg_n + 16u), ulong(p.N));
    simdgroup_store(c13, C + ulong(b0 + sg_m + 8u) * ulong(p.N) + ulong(n0 + sg_n + 24u), ulong(p.N));
}

#define KONT_DEFINE_EXT_TILED_KERNELS(NAME, LOADER) \
kernel void kont_msl_gemm_##NAME##_tiled_1sg_8x16( \
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]], \
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup float sA[8][36]; threadgroup float sW[16][36]; \
    kont_msl_ext_gemm_1sg_8x16_body<LOADER>(A, W, C, p, tgid, lane, sA, sW); \
} \
kernel void kont_msl_gemm_##NAME##_tiled_8x32( \
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]], \
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sg [[simdgroup_index_in_threadgroup]]) { \
    threadgroup float sA[8][68]; threadgroup float sW[32][68]; \
    kont_msl_ext_gemm_8x32_body<LOADER>(A, W, C, p, tgid, tid, sg, sA, sW); \
} \
kernel void kont_msl_gemm_##NAME##_tiled_16x64( \
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]], \
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sg [[simdgroup_index_in_threadgroup]]) { \
    threadgroup float sA[16][36]; threadgroup float sW[64][36]; \
    kont_msl_ext_gemm_16x64_body<LOADER>(A, W, C, p, tgid, tid, sg, sA, sW); \
} \
kernel void kont_msl_gemm_##NAME##_tiled_32x64( \
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]], \
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sg [[simdgroup_index_in_threadgroup]]) { \
    threadgroup float sA[32][36]; threadgroup float sW[64][36]; \
    kont_msl_ext_gemm_32x64_body<LOADER>(A, W, C, p, tgid, tid, sg, sA, sW); \
} \
kernel void kont_msl_gemm_##NAME##_tiled_64x64( \
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]], \
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sg [[simdgroup_index_in_threadgroup]]) { \
    threadgroup float sA[64][36]; threadgroup float sW[64][36]; \
    kont_msl_ext_gemm_64x64_body<LOADER>(A, W, C, p, tgid, tid, sg, sA, sW); \
} \
kernel void kont_msl_gemm_##NAME##_tiled_64x64_dirA( \
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]], \
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]], \
    uint2 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sg [[simdgroup_index_in_threadgroup]]) { \
    threadgroup float sW[64][64]; \
    kont_msl_ext_gemm_64x64_dirA_body<LOADER>(A, W, C, p, tgid, tid, sg, sW); \
}

KONT_DEFINE_EXT_TILED_KERNELS(bf16,     KontBf16Loader)
KONT_DEFINE_EXT_TILED_KERNELS(fp8_e4m3, KontFp8E4m3Loader)
KONT_DEFINE_EXT_TILED_KERNELS(q8_0,     KontQ80Loader)
KONT_DEFINE_EXT_TILED_KERNELS(q4_k,     KontQ4KMLoader)
KONT_DEFINE_EXT_TILED_KERNELS(q6_k,     KontQ6KLoader)
KONT_DEFINE_EXT_TILED_KERNELS(mxfp4,    KontMxfp4Loader)
KONT_DEFINE_EXT_TILED_KERNELS(ptq1_0,   KontPtq1Loader)
#undef KONT_DEFINE_EXT_TILED_KERNELS
)";

#endif /* KONTINUUM_SHADERS_QUANT_EXT_H */
