/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 5 (ADR-0006 Step B):
 *   - Strict IEEE-754 (`fastMathEnabled = NO`) 0-ULP Multi-Quant Embeddings & GEMM:
 *       BF16, FP8_E4M3 (constant 256-entry LUT), Q8_0, Q4_K_M (GGML 144B), Q6_K (GGML 210B)
 *   - Qwen3 per-head QK-RMSNorm (`kont_msl_head_rmsnorm_0ulp`)
 *   - Fixed 32-lane simdgroup binary shuffle-down reduction guarantees bit-exact
 *     0-ULP invariance across all batch sizes B=1..2048.
 */

#ifndef KONTINUUM_SHADERS_QUANT_EXT_H
#define KONTINUUM_SHADERS_QUANT_EXT_H

static NSString *const kKontinuumMslQuantExtPart = @R"(

static inline float kont_bf16_bits_to_f32(ushort b) {
    return as_type<float>(uint(b) << 16u);
}

static inline float kont_f16_le_to_f32(uchar lo, uchar hi) {
    ushort bits = ushort(lo) | (ushort(hi) << 8u);
    return float(as_type<half>(bits));
}

static inline float kont_fp8_e4m3_unpack(uchar bits) {
    uint sign = (uint(bits) >> 7u) & 1u;
    uint exp  = (uint(bits) >> 3u) & 0xFu;
    uint mant = uint(bits) & 0x7u;
    float v;
    if (exp == 0u) {
        v = float(mant) * 0.001953125f; /* 2^-9 */
    } else if (exp == 15u && mant == 7u) {
        return 0.0f;
    } else {
        v = ldexp(1.0f + float(mant) * 0.125f, int(exp) - 7);
    }
    return sign ? -v : v;
}

static inline float kont_simd_reduce_sum_0ulp(float v) {
    v = v + simd_shuffle_down(v, 16);
    v = v + simd_shuffle_down(v, 8);
    v = v + simd_shuffle_down(v, 4);
    v = v + simd_shuffle_down(v, 2);
    v = v + simd_shuffle_down(v, 1);
    return v;
}

/* =========================================================================
 * 1. Qwen3 Per-Head Q/K RMSNorm (before RoPE)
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
    constant EmbedParams& p       [[buffer(3)]],
    uint2 gid                     [[thread_position_in_grid]])
{
    uint h = gid.x, b = gid.y;
    if (b >= p.B || h >= p.H) return;
    uint tid = uint(in_tokens[b]);
    X[ulong(b) * p.H + h] = kont_fp8_e4m3_unpack(tok_embed[ulong(tid) * p.H + h]);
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

/* =========================================================================
 * 3. Deterministic 0-ULP Multi-Quant GEMM Kernels (1 simdgroup per (b, n))
 * ========================================================================= */

kernel void kont_msl_gemm_bf16_0ulp(
    device const float*  A [[buffer(0)]],
    device const ushort* W [[buffer(1)]],
    device float*        C [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  lane             [[thread_index_in_simdgroup]])
{
    uint n = tgid.x, b = tgid.y;
    if (b >= p.B || n >= p.N) return;
    device const float*  ar = A + ulong(b) * p.K;
    device const ushort* wr = W + ulong(n) * p.K;
    float acc = 0.0f;
    for (uint k = lane; k < p.K; k += 32u) {
        acc = acc + (ar[k] * kont_bf16_bits_to_f32(wr[k]));
    }
    acc = kont_simd_reduce_sum_0ulp(acc);
    if (lane == 0u) C[ulong(b) * p.N + n] = acc;
}

kernel void kont_msl_gemm_fp8_e4m3_0ulp(
    device const float* A [[buffer(0)]],
    device const uchar* W [[buffer(1)]],
    device float*       C [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  lane             [[thread_index_in_simdgroup]])
{
    uint n = tgid.x, b = tgid.y;
    if (b >= p.B || n >= p.N) return;
    device const float* ar = A + ulong(b) * p.K;
    device const uchar* wr = W + ulong(n) * p.K;
    float acc = 0.0f;
    for (uint k = lane; k < p.K; k += 32u) {
        acc = acc + (ar[k] * kont_fp8_e4m3_unpack(wr[k]));
    }
    acc = kont_simd_reduce_sum_0ulp(acc);
    if (lane == 0u) C[ulong(b) * p.N + n] = acc;
}

kernel void kont_msl_gemm_q8_0_0ulp(
    device const float* A [[buffer(0)]],
    device const uchar* W [[buffer(1)]],
    device float*       C [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  lane             [[thread_index_in_simdgroup]])
{
    uint n = tgid.x, b = tgid.y;
    if (b >= p.B || n >= p.N) return;
    uint nb = p.K >> 5u;
    device const float* ar = A + ulong(b) * p.K;
    device const uchar* wr = W + ulong(n) * ulong(nb) * 34ul;
    float acc = 0.0f;
    for (uint blk = 0u; blk < nb; ++blk) {
        device const uchar* bp = wr + ulong(blk) * 34ul;
        float d = kont_f16_le_to_f32(bp[0], bp[1]);
        float prod = ar[blk * 32u + lane] * (float(char(bp[2u + lane])) * d);
        acc = acc + prod;
    }
    acc = kont_simd_reduce_sum_0ulp(acc);
    if (lane == 0u) C[ulong(b) * p.N + n] = acc;
}

kernel void kont_msl_gemm_q4_k_0ulp(
    device const float* A [[buffer(0)]],
    device const uchar* W [[buffer(1)]],
    device float*       C [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  lane             [[thread_index_in_simdgroup]])
{
    uint n = tgid.x, b = tgid.y;
    if (b >= p.B || n >= p.N) return;
    uint nb = p.K >> 8u;
    device const float* ar = A + ulong(b) * p.K;
    device const uchar* wr = W + ulong(n) * ulong(nb) * 144ul;
    float acc = 0.0f;
    for (uint blk = 0u; blk < nb; ++blk) {
        device const uchar* bp = wr + ulong(blk) * 144ul;
        float d    = kont_f16_le_to_f32(bp[0], bp[1]);
        float dmin = kont_f16_le_to_f32(bp[2], bp[3]);
        device const uchar* sb = bp + 4u;
        device const uchar* qs = bp + 16u;
        uint sc[8], mn[8];
        for (uint j = 0u; j < 4u; ++j) {
            sc[j] = uint(sb[j] & 63u);
            mn[j] = uint(sb[j + 4u] & 63u);
        }
        for (uint j = 4u; j < 8u; ++j) {
            sc[j] = uint(sb[j + 4u] & 0xFu) | (uint(sb[j - 4u] >> 6u) << 4u);
            mn[j] = uint(sb[j + 4u] >> 4u)  | (uint(sb[j] >> 6u) << 4u);
        }
        device const float* ab = ar + ulong(blk) * 256ul;
        for (uint g = 0u; g < 4u; ++g) {
            float d1 = d * float(sc[2u * g]);
            float m1 = dmin * float(mn[2u * g]);
            float d2 = d * float(sc[2u * g + 1u]);
            float m2 = dmin * float(mn[2u * g + 1u]);
            uchar qb = qs[g * 32u + lane];
            float w1 = d1 * float(qb & 0xFu) - m1;
            float w2 = d2 * float(qb >> 4u)  - m2;
            acc = acc + (ab[g * 64u + lane] * w1);
            acc = acc + (ab[g * 64u + 32u + lane] * w2);
        }
    }
    acc = kont_simd_reduce_sum_0ulp(acc);
    if (lane == 0u) C[ulong(b) * p.N + n] = acc;
}

kernel void kont_msl_gemm_q6_k_0ulp(
    device const float* A [[buffer(0)]],
    device const uchar* W [[buffer(1)]],
    device float*       C [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  lane             [[thread_index_in_simdgroup]])
{
    uint n = tgid.x, b = tgid.y;
    if (b >= p.B || n >= p.N) return;
    uint nb = p.K >> 8u;
    device const float* ar = A + ulong(b) * p.K;
    device const uchar* wr = W + ulong(n) * ulong(nb) * 210ul;
    uint is = lane >> 4u;
    float acc = 0.0f;
    for (uint blk = 0u; blk < nb; ++blk) {
        device const uchar* bp = wr + ulong(blk) * 210ul;
        float d = kont_f16_le_to_f32(bp[208], bp[209]);
        device const float* ab = ar + ulong(blk) * 256ul;
        for (uint half_i = 0u; half_i < 2u; ++half_i) {
            device const uchar* ql = bp + half_i * 64u;
            device const uchar* qh = bp + 128u + half_i * 32u;
            device const char*  sc = (device const char*)(bp + 192u) + half_i * 8u;
            uchar qlo0 = ql[lane];
            uchar qlo1 = ql[lane + 32u];
            uchar qhi  = qh[lane];
            int q1 = int((qlo0 & 0xFu) | (((qhi >> 0u) & 3u) << 4u)) - 32;
            int q2 = int((qlo1 & 0xFu) | (((qhi >> 2u) & 3u) << 4u)) - 32;
            int q3 = int((qlo0 >> 4u)  | (((qhi >> 4u) & 3u) << 4u)) - 32;
            int q4 = int((qlo1 >> 4u)  | (((qhi >> 6u) & 3u) << 4u)) - 32;
            device const float* ah = ab + half_i * 128u;
            acc = acc + (ah[lane +  0u] * (d * float(sc[is + 0u]) * float(q1)));
            acc = acc + (ah[lane + 32u] * (d * float(sc[is + 2u]) * float(q2)));
            acc = acc + (ah[lane + 64u] * (d * float(sc[is + 4u]) * float(q3)));
            acc = acc + (ah[lane + 96u] * (d * float(sc[is + 6u]) * float(q4)));
        }
    }
    acc = kont_simd_reduce_sum_0ulp(acc);
    if (lane == 0u) C[ulong(b) * p.N + n] = acc;
}
)";

#endif /* KONTINUUM_SHADERS_QUANT_EXT_H */
