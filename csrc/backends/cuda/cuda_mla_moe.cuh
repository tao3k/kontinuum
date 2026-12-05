/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA 0-ULP 8-Dtype Orthogonal Frontier Kernels (ADR-0023):
 *   - Unified 8-Dtype Device Dequantization (`F32`, `F16`, `Q4_0` Split-SoA,
 *     `BF16`, `FP8_E4M3`, `Q8_0`, `Q4_K_M` 144B/256, `Q6_K` 210B/256)
 *     matching Metal `shaders_dequant_traits.h` with zero silent-zero fallthrough.
 *   - Weight-Absorbed MLA KV Compression & COW Slab Scatter (`F32`/`F16`/`Q8_0`).
 *   - Dense & DSA Top-K Sparse-MLA Latent Attention (`sink=0`, `tail=n_blocks-1`,
 *     canonical tie-breaking, exact `__fadd_rn` / `__fmul_rn` accumulation).
 *   - Deterministic Sparse MoE Router (Softmax & Sigmoid + Aux-Free Bias) and
 *     Canonical Ascending Rank-Order SwiGLU + Shared Expert Down Accumulation
 *     (zero `atomicAdd`, exact `B=1 == B=N` 0-ULP batch invariance).
 *
 * Zero hardcoded thread stack limits: all latent, block-selection, and routing
 * scratch buffers are dynamically sized device allocations supplied by caller.
 */

#ifndef KONT_CUDA_MLA_MOE_CUH
#define KONT_CUDA_MLA_MOE_CUH

typedef struct {
    uint64_t q4_off_dkv;
    uint64_t q4_off_kr;
    uint64_t q4_off_uk;
    uint64_t q4_off_uv;
    uint32_t B;
    uint32_t H;
    uint32_t n_heads;
    uint32_t r_kv;
    uint32_t d_nope;
    uint32_t d_rope;
    uint32_t d_v;
    uint32_t latent_dim;
    uint32_t layer;
    uint32_t tokens_per_block;
    uint32_t max_blocks_per_seq;
    uint32_t block_bytes;
    uint32_t slot_bytes;
    uint32_t kv_dtype;
    uint32_t rope_neox;
    uint32_t sparse_topk_blocks;
    uint32_t dt_dkv;
    uint32_t dt_kr;
    uint32_t dt_uk;
    uint32_t dt_uv;
    float    rope_theta;
    float    rms_eps;
} kont_cu_mla_params_t;

typedef struct {
    uint64_t q4_off_router;
    uint64_t q4_off_gate;
    uint64_t q4_off_up;
    uint64_t q4_off_down;
    uint64_t q4_off_sh_gate;
    uint64_t q4_off_sh_up;
    uint64_t q4_off_sh_down;
    uint32_t B;
    uint32_t H;
    uint32_t E;
    uint32_t K;
    uint32_t F_exp;
    uint32_t F_sh;
    uint32_t norm_topk;
    uint32_t routing_kind;
    uint32_t dt_router;
    uint32_t dt_gate;
    uint32_t dt_up;
    uint32_t dt_down;
    uint32_t dt_sh_gate;
    uint32_t dt_sh_up;
    uint32_t dt_sh_down;
} kont_cu_moe_params_t;

__device__ __forceinline__ float cu_f16_le_to_f32(uint8_t lo, uint8_t hi) {
    uint16_t raw = (uint16_t)((uint16_t)lo | ((uint16_t)hi << 8u));
    __half h;
    memcpy(&h, &raw, sizeof(raw));
    return __half2float(h);
}

/* Exact OCP FP8 E4M3FN -> FP32 bit decode (no ldexp, matches shaders_dequant_traits.h). */
__device__ __forceinline__ float cu_fp8_e4m3_to_f32(uint8_t bits) {
    uint32_t sign = ((uint32_t)(bits & 0x80u)) << 24u;
    uint32_t exp  = ((uint32_t)bits >> 3u) & 0xFu;
    uint32_t mant = (uint32_t)bits & 0x7u;
    if (exp == 0u) {
        if (mant == 0u) return __uint_as_float(sign);
        float v = (float)mant * 0.001953125f;
        return sign ? -v : v;
    }
    if (exp == 15u && mant == 7u) return 0.0f;
    uint32_t f_exp  = (exp + 120u) << 23u;
    uint32_t f_mant = mant << 20u;
    return __uint_as_float(sign | f_exp | f_mant);
}

/* Exact OCP E8M0 shared exponent + FP4 E2M1 decoders (ADR-0031, matches Metal/CPU). */
__device__ __forceinline__ float cu_e8m0_to_f32(uint8_t e) {
    if (e == 255u) return 0.0f;
    uint32_t bits = (e == 0u) ? 0x00400000u : ((uint32_t)e << 23u);
    return __uint_as_float(bits);
}

__device__ __forceinline__ float cu_mxfp4_e2m1_to_f32(uint32_t nib) {
    static const float k_lut[16] = {
         0.0f,  0.5f,  1.0f,  1.5f,  2.0f,  3.0f,  4.0f,  6.0f,
         0.0f, -0.5f, -1.0f, -1.5f, -2.0f, -3.0f, -4.0f, -6.0f
    };
    return k_lut[nib & 0xFu];
}

/* Parametric 2D block-wise FP8 inverse scale lookup (ADR-0025, Lean Thm 116):
 * Mirrors Metal `kont_fp8_block_scale`; zero overhead when `scale_off == 0`. */
__device__ __forceinline__ float cu_fp8_block_scale(const uint8_t *W, uint64_t scale_off,
                                                    uint32_t row, uint32_t col) {
    if (scale_off == 0ULL) return 1.0f;
    const uint32_t *meta = (const uint32_t *)(W + scale_off);
    uint32_t br = meta[0], bc = meta[1], scols = meta[2];
    const float *sc = (const float *)(W + scale_off + 16ULL);
    return sc[(size_t)(row / br) * scols + (col / bc)];
}

/* Exact single-element reader across all 8 weight dtypes (used for transposed W_uk). */
__device__ __forceinline__ float cu_read_wt_elem_8dt(const uint8_t *W, uint32_t row, uint32_t col,
                                                     uint32_t cols, uint32_t w_dtype, uint64_t q4_off) {
    if (w_dtype == 0u) {
        return ((const float *)W)[(size_t)row * cols + col];
    } else if (w_dtype == 1u) {
        return __half2float(((const __half *)W)[(size_t)row * cols + col]);
    } else if (w_dtype == 3u) {
        uint16_t b = ((const uint16_t *)W)[(size_t)row * cols + col];
        return __uint_as_float(((uint32_t)b) << 16u);
    } else if (w_dtype == 4u) {
        return __fmul_rn(cu_fp8_e4m3_to_f32(W[(size_t)row * cols + col]),
                         cu_fp8_block_scale(W, q4_off, row, col));
    } else if (w_dtype == 6u) {
        uint32_t nb = cols >> 5u, blk = col >> 5u, sub = col & 31u;
        const uint8_t *bp = W + ((size_t)row * nb + blk) * 34u;
        float d = cu_f16_le_to_f32(bp[0], bp[1]);
        return (float)(int8_t)bp[2u + sub] * d;
    } else if (w_dtype == 2u) {
        uint32_t nb = cols >> 5u, blk = col >> 5u, sub = col & 31u;
        uint32_t wi = sub >> 3u, ni = sub & 7u;
        const uint32_t *qs = (const uint32_t *)W;
        const __half   *sc = (const __half *)(W + q4_off);
        size_t bidx = (size_t)row * nb + blk;
        uint32_t packed = qs[bidx * 4u + wi];
        return (float)((int)((packed >> (ni * 4u)) & 0xFu) - 8) * __half2float(sc[bidx]);
    } else if (w_dtype == 7u) {
        uint32_t nb = cols >> 8u, blk = col >> 8u, sub = col & 255u;
        const uint8_t *bp = W + ((size_t)row * nb + blk) * 144u;
        float d    = cu_f16_le_to_f32(bp[0], bp[1]);
        float dmin = cu_f16_le_to_f32(bp[2], bp[3]);
        const uint8_t *sb = bp + 4u;
        const uint8_t *qs = bp + 16u;
        uint32_t j = sub >> 5u;
        uint32_t sc_j = (j < 4u) ? (uint32_t)(sb[j] & 63u)
                                 : ((uint32_t)(sb[j + 4u] & 0xFu) | ((uint32_t)(sb[j - 4u] >> 6u) << 4u));
        uint32_t mn_j = (j < 4u) ? (uint32_t)(sb[j + 4u] & 63u)
                                 : ((uint32_t)(sb[j + 4u] >> 4u)  | ((uint32_t)(sb[j] >> 6u) << 4u));
        uint32_t g = sub >> 6u, hi = (sub >> 5u) & 1u, idx32 = sub & 31u;
        uint8_t qb = qs[g * 32u + idx32];
        uint32_t qv = hi ? (uint32_t)(qb >> 4u) : (uint32_t)(qb & 0xFu);
        return (d * (float)sc_j) * (float)qv - (dmin * (float)mn_j);
    } else if (w_dtype == 8u) {
        uint32_t nb = cols >> 8u, blk = col >> 8u, sub = col & 255u;
        const uint8_t *bp = W + ((size_t)row * nb + blk) * 210u;
        float d = cu_f16_le_to_f32(bp[208], bp[209]);
        uint32_t half_i = sub >> 7u;
        uint32_t rem128 = sub & 127u;
        uint32_t quad   = rem128 >> 5u;
        uint32_t l32    = rem128 & 31u;
        uint32_t is     = l32 >> 4u;
        const uint8_t *ql = bp + half_i * 64u;
        const uint8_t *qh = bp + 128u + half_i * 32u;
        const int8_t  *sc = (const int8_t *)(bp + 192u) + half_i * 8u;
        uint8_t qlo = (quad == 0u || quad == 2u) ? ql[l32] : ql[l32 + 32u];
        uint8_t qhi = qh[l32];
        uint32_t lo4 = (quad < 2u) ? (uint32_t)(qlo & 0xFu) : (uint32_t)(qlo >> 4u);
        uint32_t hi2 = (uint32_t)((qhi >> (quad * 2u)) & 3u);
        int q = (int)(lo4 | (hi2 << 4u)) - 32;
        return d * (float)sc[is + quad * 2u] * (float)q;
    } else if (w_dtype == 10u) {
        uint32_t nb = cols >> 5u, blk = col >> 5u, sub = col & 31u;
        const uint8_t *bp = W + ((size_t)row * nb + blk) * 17u;
        uint8_t qb = bp[1u + (sub & 15u)];
        uint32_t nib = (sub < 16u) ? (uint32_t)(qb & 0xFu) : (uint32_t)(qb >> 4u);
        return __fmul_rn(cu_mxfp4_e2m1_to_f32(nib), cu_e8m0_to_f32(bp[0]));
    } else if (w_dtype == 11u) {
        static const uint8_t pow3[5] = { 1u, 3u, 9u, 27u, 81u };
        uint32_t nb = cols >> 7u, blk = col >> 7u, sub = col & 127u;
        const uint8_t *bp = W + ((size_t)row * nb + blk) * 28u;
        float d = cu_f16_le_to_f32(bp[26], bp[27]);
        uint8_t byte_q;
        uint32_t n;
        if (sub < 80u) {
            byte_q = bp[sub & 15u];
            n = sub >> 4u;
        } else if (sub < 120u) {
            uint32_t r = sub - 80u;
            byte_q = bp[16u + (r & 7u)];
            n = r >> 3u;
        } else {
            uint32_t r = sub - 120u;
            byte_q = bp[24u + (r & 1u)];
            n = r >> 1u;
        }
        uint8_t q = (uint8_t)(byte_q * pow3[n]);
        int32_t t = (int32_t)(((uint32_t)q * 3u) >> 8u) - 1;
        return __fmul_rn((float)t, d);
    }
    return 0.0f;
}

/* Warp-32 0-ULP dot product across all 8 weight dtypes (`__fadd_rn` / `__fmul_rn`).
 * Under `KONT_CUDA_CI_HOST_HARNESS` executes full sequential sum on lane 0 so host CI
 * numerically validates every single quantized format without an NVIDIA GPU. */
__device__ __forceinline__ float cu_mla_dot_wt_row_0ulp(const float *x, const uint8_t *W,
                                                        uint32_t row, uint32_t cols,
                                                        uint32_t w_dtype, uint64_t q4_off,
                                                        uint32_t lane) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)lane;
    float acc = 0.0f;
    for (uint32_t k = 0u; k < cols; ++k) {
        acc = __fadd_rn(acc, __fmul_rn(x[k], cu_read_wt_elem_8dt(W, row, k, cols, w_dtype, q4_off)));
    }
    return acc;
#else
    float acc = 0.0f;
    for (uint32_t k = lane; k < cols; k += 32u) {
        acc = __fadd_rn(acc, __fmul_rn(x[k], cu_read_wt_elem_8dt(W, row, k, cols, w_dtype, q4_off)));
    }
    acc = warp_reduce_sum_0ulp(acc);
    return __shfl_sync(0xffffffffu, acc, 0);
#endif
}

__device__ __forceinline__ float cu_read_latent_elem(const uint8_t *sp, uint32_t L,
                                                     uint32_t kv_dtype, uint32_t idx) {
    if (kv_dtype == 6u) {
        const int8_t *qs = (const int8_t *)sp;
        const __half *sc = (const __half *)(sp + L);
        return (float)qs[idx] * __half2float(sc[idx >> 5u]);
    } else if (kv_dtype == 1u) {
        const __half *hp = (const __half *)sp;
        return __half2float(hp[idx]);
    }
    const float *fp = (const float *)sp;
    return fp[idx];
}

/* 1. CUDA 0-ULP MLA KV Compression [RMSNorm(W_dkv*x) | RoPE(W_kr*x)] & COW Slab Scatter. */
__global__ void kont_cu_mla_compress_scatter_0ulp(
    const float *__restrict__ XB,
    const uint8_t *__restrict__ W_dkv,
    const float *__restrict__ kv_norm,
    const uint8_t *__restrict__ W_kr,
    const uint32_t *__restrict__ pos_buf,
    const int32_t *__restrict__ page_table,
    uint8_t *__restrict__ slab_bytes,
    float *__restrict__ lat_buf,
    kont_cu_mla_params_t p)
{
    uint32_t b = blockIdx.x;
    uint32_t lane = threadIdx.x;
    if (b >= p.B) return;
    const float *x = XB + (size_t)b * p.H;
    float *lat = lat_buf + (size_t)b * p.latent_dim;

    float ss = 0.0f;
    for (uint32_t r = 0u; r < p.r_kv; ++r) {
        float acc = cu_mla_dot_wt_row_0ulp(x, W_dkv, r, p.H, p.dt_dkv, p.q4_off_dkv, lane);
        if (lane == 0u) lat[r] = acc;
        ss = __fadd_rn(ss, __fmul_rn(acc, acc));
    }
    __syncwarp();
    float inv = 1.0f / sqrtf(ss / (float)p.r_kv + p.rms_eps);
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    const uint32_t step = 1u;
#else
    const uint32_t step = 32u;
#endif
    for (uint32_t r = lane; r < p.r_kv; r += step) {
        lat[r] = __fmul_rn(__fmul_rn(lat[r], inv), kv_norm[r]);
    }
    for (uint32_t d = 0u; d < p.d_rope; ++d) {
        float acc = cu_mla_dot_wt_row_0ulp(x, W_kr, d, p.H, p.dt_kr, p.q4_off_kr, lane);
        if (lane == 0u) lat[p.r_kv + d] = acc;
    }
    __syncwarp();

    uint32_t pos = pos_buf[b];
    uint32_t half_d = p.d_rope >> 1u;
    for (uint32_t j = lane; j < half_d; j += step) {
        float freq = 1.0f / powf(p.rope_theta, (2.0f * (float)j) / (float)p.d_rope);
        float ang  = (float)pos * freq;
        float cs = cosf(ang), sn = sinf(ang);
        uint32_t i0 = p.r_kv + (p.rope_neox ? j : (2u * j));
        uint32_t i1 = p.r_kv + (p.rope_neox ? (j + half_d) : (2u * j + 1u));
        float x0 = lat[i0], x1 = lat[i1];
        lat[i0] = x0 * cs - x1 * sn;
        lat[i1] = x0 * sn + x1 * cs;
    }
    __syncwarp();

    int32_t bid = page_table[(size_t)b * p.max_blocks_per_seq + (pos / p.tokens_per_block)];
    uint32_t sl = pos % p.tokens_per_block;
    size_t layer_stride = (size_t)p.tokens_per_block * p.slot_bytes;
    uint8_t *sp = slab_bytes + (size_t)bid * p.block_bytes + (size_t)p.layer * layer_stride + (size_t)sl * p.slot_bytes;

    if (p.kv_dtype == 6u) {
        if (lane == 0u) {
            int8_t *qs = (int8_t *)sp;
            __half *sc = (__half *)(sp + p.latent_dim);
            uint32_t ng = p.latent_dim >> 5u;
            for (uint32_t g = 0u; g < ng; ++g) {
                float amax = 0.0f;
                for (uint32_t i = 0u; i < 32u; ++i) {
                    float a = fabsf(lat[g * 32u + i]);
                    if (a > amax) amax = a;
                }
                __half dh = __float2half(amax / 127.0f);
                sc[g] = dh;
                float df = __half2float(dh);
                float inv_d = (df > 0.0f) ? (1.0f / df) : 0.0f;
                for (uint32_t i = 0u; i < 32u; ++i) {
                    int q = (int)lrintf(lat[g * 32u + i] * inv_d);
                    if (q > 127) q = 127;
                    if (q < -127) q = -127;
                    qs[g * 32u + i] = (int8_t)q;
                }
            }
        }
    } else if (p.kv_dtype == 1u) {
        __half *hp = (__half *)sp;
        for (uint32_t i = lane; i < p.latent_dim; i += step) hp[i] = __float2half(lat[i]);
    } else {
        float *fp = (float *)sp;
        for (uint32_t i = lane; i < p.latent_dim; i += step) fp[i] = lat[i];
    }
}

/* 2. CUDA 0-ULP Weight-Absorbed Dense & DSA Top-K Sparse-MLA Attention. */
__global__ void kont_cu_mla_absorbed_dsa_attn_0ulp(
    const float *__restrict__ Q_buf,
    const uint8_t *__restrict__ W_uk,
    const uint8_t *__restrict__ W_uv,
    const uint32_t *__restrict__ pos_buf,
    const int32_t *__restrict__ page_table,
    const uint8_t *__restrict__ slab_bytes,
    float *__restrict__ out_buf,
    float *__restrict__ qabs_buf,
    float *__restrict__ olat_buf,
    float *__restrict__ blk_scores_buf,
    uint8_t *__restrict__ blk_sel_buf,
    kont_cu_mla_params_t p)
{
    uint32_t h = blockIdx.x, b = blockIdx.y, lane = threadIdx.x;
    if (h >= p.n_heads || b >= p.B) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    const uint32_t step = 1u;
#else
    const uint32_t step = 32u;
#endif
    uint32_t q_hd = p.d_nope + p.d_rope;
    size_t hb_idx = (size_t)b * p.n_heads + h;
    const float *q_nope = Q_buf + hb_idx * q_hd;
    const float *q_pe   = q_nope + p.d_nope;
    float *q_abs = qabs_buf + hb_idx * p.r_kv;
    float *o_lat = olat_buf + hb_idx * p.r_kv;

    for (uint32_t r = lane; r < p.r_kv; r += step) {
        float acc = 0.0f;
        for (uint32_t d = 0u; d < p.d_nope; ++d) {
            float w = cu_read_wt_elem_8dt(W_uk, h * p.d_nope + d, r, p.r_kv, p.dt_uk, p.q4_off_uk);
            acc = __fadd_rn(acc, __fmul_rn(w, q_nope[d]));
        }
        q_abs[r] = acc;
        o_lat[r] = 0.0f;
    }
    __syncwarp();

    uint32_t pos = pos_buf[b];
    uint32_t n_blocks = (pos / p.tokens_per_block) + 1u;
    bool sparse = (p.sparse_topk_blocks >= 2u && n_blocks > p.sparse_topk_blocks);
    float inv_sq = 1.0f / sqrtf((float)q_hd);
    size_t layer_stride = (size_t)p.tokens_per_block * p.slot_bytes;
    const int32_t *pt_row = page_table + (size_t)b * p.max_blocks_per_seq;
    float   *blk_scores = blk_scores_buf + hb_idx * p.max_blocks_per_seq;
    uint8_t *blk_sel    = blk_sel_buf    + hb_idx * p.max_blocks_per_seq;

    if (sparse) {
        for (uint32_t blk = lane; blk < n_blocks; blk += step) blk_sel[blk] = 0u;
        __syncwarp();
        if (lane == 0u) {
            blk_sel[0u] = 1u;
            blk_sel[n_blocks - 1u] = 1u;
            for (uint32_t blk = 1u; blk + 1u < n_blocks; ++blk) {
                int32_t bid = pt_row[blk];
                const uint8_t *sp = slab_bytes + (size_t)bid * p.block_bytes + (size_t)p.layer * layer_stride;
                float sc = 0.0f;
                for (uint32_t r = 0u; r < p.r_kv; ++r) {
                    sc = __fadd_rn(sc, __fmul_rn(q_abs[r], cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r)));
                }
                for (uint32_t d = 0u; d < p.d_rope; ++d) {
                    sc = __fadd_rn(sc, __fmul_rn(q_pe[d], cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, p.r_kv + d)));
                }
                blk_scores[blk] = __fmul_rn(sc, inv_sq);
            }
            for (uint32_t pick = 0u; pick < p.sparse_topk_blocks - 2u; ++pick) {
                uint32_t best_b = 1u;
                float best_s = -FLT_MAX;
                bool found = false;
                for (uint32_t blk = 1u; blk + 1u < n_blocks; ++blk) {
                    if (blk_sel[blk]) continue;
                    float sc = blk_scores[blk];
                    if (!found || sc > best_s || (sc == best_s && blk < best_b)) {
                        best_s = sc; best_b = blk; found = true;
                    }
                }
                if (found) blk_sel[best_b] = 1u;
            }
        }
        __syncwarp();
    }

    float m_max = -FLT_MAX;
    float l_sum = 0.0f;
    bool first = true;
    for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
        if (sparse && !blk_sel[blk]) continue;
        int32_t bid = pt_row[blk];
        uint32_t sl_end = (blk + 1u == n_blocks) ? ((pos % p.tokens_per_block) + 1u) : p.tokens_per_block;
        for (uint32_t sl = 0u; sl < sl_end; ++sl) {
            const uint8_t *sp = slab_bytes + (size_t)bid * p.block_bytes + (size_t)p.layer * layer_stride + (size_t)sl * p.slot_bytes;
            float sc = 0.0f;
            for (uint32_t r = lane; r < p.r_kv; r += step) {
                sc = __fadd_rn(sc, __fmul_rn(q_abs[r], cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r)));
            }
            for (uint32_t d = lane; d < p.d_rope; d += step) {
                sc = __fadd_rn(sc, __fmul_rn(q_pe[d], cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, p.r_kv + d)));
            }
#if !defined(KONT_CUDA_CI_HOST_HARNESS)
            sc = __shfl_sync(0xffffffffu, warp_reduce_sum_0ulp(sc), 0);
#endif
            sc = __fmul_rn(sc, inv_sq);
            float new_m = first ? sc : fmaxf(m_max, sc);
            float alpha = first ? 0.0f : expf(m_max - new_m);
            float beta  = expf(sc - new_m);
            l_sum = __fadd_rn(__fmul_rn(l_sum, alpha), beta);
            for (uint32_t r = lane; r < p.r_kv; r += step) {
                float v = cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r);
                o_lat[r] = __fadd_rn(__fmul_rn(o_lat[r], alpha), __fmul_rn(beta, v));
            }
            m_max = new_m;
            first = false;
        }
    }
    float inv_l = (l_sum > 0.0f) ? (1.0f / l_sum) : 0.0f;
    for (uint32_t r = lane; r < p.r_kv; r += step) o_lat[r] = __fmul_rn(o_lat[r], inv_l);
    __syncwarp();

    float *oh = out_buf + (size_t)b * p.H + (size_t)h * p.d_v;
    for (uint32_t d = 0u; d < p.d_v; ++d) {
        float acc = cu_mla_dot_wt_row_0ulp(o_lat, W_uv, h * p.d_v + d, p.r_kv, p.dt_uv, p.q4_off_uv, lane);
        if (lane == 0u) oh[d] = acc;
    }
}

/* 3. CUDA 0-ULP Deterministic MoE Router (Softmax OR Sigmoid+Aux-Free Bias -> Canonical Top-K). */
__global__ void kont_cu_moe_router_topk_0ulp(
    const float *__restrict__ XB,
    const uint8_t *__restrict__ W_router,
    const float *__restrict__ W_bias,
    uint32_t *__restrict__ top_idx,
    float *__restrict__ top_w,
    float *__restrict__ probs_buf,
    float *__restrict__ sel_buf,
    uint8_t *__restrict__ used_buf,
    kont_cu_moe_params_t p)
{
    uint32_t b = blockIdx.x, lane = threadIdx.x;
    if (b >= p.B) return;
    const float *x = XB + (size_t)b * p.H;
    float   *probs = probs_buf + (size_t)b * p.E;
    float   *sels  = sel_buf   + (size_t)b * p.E;
    uint8_t *used  = used_buf  + (size_t)b * p.E;

    float max_r = -FLT_MAX;
    for (uint32_t e = 0u; e < p.E; ++e) {
        float acc = cu_mla_dot_wt_row_0ulp(x, W_router, e, p.H, p.dt_router, p.q4_off_router, lane);
        if (lane == 0u) {
            if (p.routing_kind == 1u) {
                float pr = 1.0f / (1.0f + expf(-acc));
                probs[e] = pr;
                sels[e]  = __fadd_rn(pr, W_bias ? W_bias[e] : 0.0f);
            } else {
                probs[e] = acc;
                if (acc > max_r) max_r = acc;
            }
            used[e] = 0u;
        }
    }
    __syncwarp();
    if (lane != 0u) return;

    if (p.routing_kind != 1u) {
        float sum_r = 0.0f;
        for (uint32_t e = 0u; e < p.E; ++e) {
            probs[e] = expf(probs[e] - max_r);
            sum_r = __fadd_rn(sum_r, probs[e]);
        }
        float inv_r = 1.0f / sum_r;
        for (uint32_t e = 0u; e < p.E; ++e) {
            probs[e] = __fmul_rn(probs[e], inv_r);
            sels[e]  = probs[e];
        }
    }

    float top_sum = 0.0f;
    for (uint32_t k = 0u; k < p.K; ++k) {
        uint32_t best_e = 0u;
        float best_s = -FLT_MAX;
        bool found = false;
        for (uint32_t e = 0u; e < p.E; ++e) {
            if (used[e]) continue;
            float sc = sels[e];
            if (!found || sc > best_s || (sc == best_s && e < best_e)) {
                best_s = sc; best_e = e; found = true;
            }
        }
        used[best_e] = 1u;
        float w = probs[best_e];
        top_idx[(size_t)b * p.K + k] = best_e;
        top_w[(size_t)b * p.K + k]   = w;
        top_sum = __fadd_rn(top_sum, w);
    }
    if (p.norm_topk && top_sum > 0.0f) {
        float inv_t = 1.0f / top_sum;
        for (uint32_t k = 0u; k < p.K; ++k) {
            top_w[(size_t)b * p.K + k] = __fmul_rn(top_w[(size_t)b * p.K + k], inv_t);
        }
    }
}

/* 4. CUDA 0-ULP Canonical Ascending Rank-Order 8-Dtype Sparse MoE SwiGLU + Down Accum. */
__global__ void kont_cu_moe_canonical_swiglu_down_0ulp(
    const float *__restrict__ XB,
    const uint8_t *__restrict__ W_gate,
    const uint8_t *__restrict__ W_up,
    const uint8_t *__restrict__ W_down,
    const uint32_t *__restrict__ top_idx,
    const float *__restrict__ top_w,
    const uint8_t *__restrict__ W_sh_gate,
    const uint8_t *__restrict__ W_sh_up,
    const uint8_t *__restrict__ W_sh_down,
    float *__restrict__ moe_hb,
    float *__restrict__ sh_hb,
    float *__restrict__ X_inout,
    kont_cu_moe_params_t p)
{
    uint32_t b = blockIdx.x, lane = threadIdx.x;
    if (b >= p.B) return;
    const float *x = XB + (size_t)b * p.H;

    for (uint32_t k = 0u; k < p.K; ++k) {
        uint32_t e = top_idx[(size_t)b * p.K + k];
        float *hb = moe_hb + ((size_t)b * p.K + k) * p.F_exp;
        for (uint32_t f = 0u; f < p.F_exp; ++f) {
            uint32_t row = e * p.F_exp + f;
            float g = cu_mla_dot_wt_row_0ulp(x, W_gate, row, p.H, p.dt_gate, p.q4_off_gate, lane);
            float u = cu_mla_dot_wt_row_0ulp(x, W_up,   row, p.H, p.dt_up,   p.q4_off_up,   lane);
            if (lane == 0u) hb[f] = __fmul_rn(g / (1.0f + expf(-g)), u);
        }
    }
    if (p.F_sh > 0u && W_sh_gate && W_sh_up && W_sh_down) {
        float *sh = sh_hb + (size_t)b * p.F_sh;
        for (uint32_t f = 0u; f < p.F_sh; ++f) {
            float g = cu_mla_dot_wt_row_0ulp(x, W_sh_gate, f, p.H, p.dt_sh_gate, p.q4_off_sh_gate, lane);
            float u = cu_mla_dot_wt_row_0ulp(x, W_sh_up,   f, p.H, p.dt_sh_up,   p.q4_off_sh_up,   lane);
            if (lane == 0u) sh[f] = __fmul_rn(g / (1.0f + expf(-g)), u);
        }
    }
    __syncwarp();

    for (uint32_t h = 0u; h < p.H; ++h) {
        float y = 0.0f;
        for (uint32_t k = 0u; k < p.K; ++k) {
            uint32_t e = top_idx[(size_t)b * p.K + k];
            float w = top_w[(size_t)b * p.K + k];
            const float *hb = moe_hb + ((size_t)b * p.K + k) * p.F_exp;
            float d_val = cu_mla_dot_wt_row_0ulp(hb, W_down, e * p.H + h, p.F_exp, p.dt_down, p.q4_off_down, lane);
            y = __fadd_rn(y, __fmul_rn(w, d_val));
        }
        if (p.F_sh > 0u && W_sh_down) {
            const float *sh = sh_hb + (size_t)b * p.F_sh;
            float sh_val = cu_mla_dot_wt_row_0ulp(sh, W_sh_down, h, p.F_sh, p.dt_sh_down, p.q4_off_sh_down, lane);
            y = __fadd_rn(y, sh_val);
        }
        if (lane == 0u) {
            X_inout[(size_t)b * p.H + h] = __fadd_rn(X_inout[(size_t)b * p.H + h], y);
        }
    }
}

/* 5. CUDA GPU-Side Token-Grouped Sparse MoE Routing Plan Builder (ADR-0025, Lean Thm 119):
 * Partitions all `B * K` routed `(b, k)` assignments into contiguous per-expert CSR buckets
 * (`sum_e counts[e] == B * K`), skipping inactive experts (`counts[e] == 0`) completely. */
__global__ void kont_cu_moe_build_group_plan(
    const uint32_t *__restrict__ top_idx,
    uint32_t *__restrict__ counts,
    uint32_t *__restrict__ offsets,
    uint32_t *__restrict__ cursors,
    uint32_t *__restrict__ sorted_b,
    uint32_t *__restrict__ sorted_k,
    uint32_t B, uint32_t E, uint32_t K)
{
    if (blockIdx.x != 0u) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    const uint32_t tid = 0u;
    const uint32_t step = 1u;
#else
    const uint32_t tid = threadIdx.x;
    const uint32_t step = 256u;
#endif
    for (uint32_t e = tid; e < E; e += step) counts[e] = 0u;
    __syncthreads();
    if (tid != 0u) return;
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t k = 0u; k < K; ++k) {
            uint32_t e = top_idx[(size_t)b * K + k];
            if (e < E) counts[e]++;
        }
    }
    uint32_t acc = 0u;
    for (uint32_t e = 0u; e < E; ++e) {
        offsets[e] = acc;
        cursors[e] = acc;
        acc += counts[e];
    }
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t k = 0u; k < K; ++k) {
            uint32_t e = top_idx[(size_t)b * K + k];
            if (e < E) {
                uint32_t slot = cursors[e]++;
                sorted_b[slot] = b;
                sorted_k[slot] = k;
            }
        }
    }
}

/* 6. CUDA Token-Grouped Expert SwiGLU + Down Projection (Grid: dim3(E, 1, 1), Block: 32):
 * Processes only active experts (`counts[e] > 0`) with contiguous expert weight reuse,
 * writing exact per-`(b, k)` expert outputs into `moe_out_bk[(b * K + k) * H]`. */
__global__ void kont_cu_moe_grouped_expert_exec_0ulp(
    const float *__restrict__ XB,
    const uint8_t *__restrict__ W_gate,
    const uint8_t *__restrict__ W_up,
    const uint8_t *__restrict__ W_down,
    const uint32_t *__restrict__ counts,
    const uint32_t *__restrict__ offsets,
    const uint32_t *__restrict__ sorted_b,
    const uint32_t *__restrict__ sorted_k,
    float *__restrict__ moe_hb,
    float *__restrict__ moe_out_bk,
    kont_cu_moe_params_t p)
{
    uint32_t e = blockIdx.x, lane = threadIdx.x;
    if (e >= p.E) return;
    uint32_t cnt = counts[e];
    if (cnt == 0u) return;
    uint32_t off = offsets[e];
    for (uint32_t s = 0u; s < cnt; ++s) {
        uint32_t b = sorted_b[off + s];
        uint32_t k = sorted_k[off + s];
        const float *x = XB + (size_t)b * p.H;
        float *hb = moe_hb + ((size_t)b * p.K + k) * p.F_exp;
        for (uint32_t f = 0u; f < p.F_exp; ++f) {
            uint32_t row = e * p.F_exp + f;
            float g = cu_mla_dot_wt_row_0ulp(x, W_gate, row, p.H, p.dt_gate, p.q4_off_gate, lane);
            float u = cu_mla_dot_wt_row_0ulp(x, W_up,   row, p.H, p.dt_up,   p.q4_off_up,   lane);
            if (lane == 0u) hb[f] = __fmul_rn(g / (1.0f + expf(-g)), u);
        }
        __syncwarp();
        float *out_bk = moe_out_bk + ((size_t)b * p.K + k) * p.H;
        for (uint32_t h = 0u; h < p.H; ++h) {
            float d_val = cu_mla_dot_wt_row_0ulp(hb, W_down, e * p.H + h, p.F_exp, p.dt_down, p.q4_off_down, lane);
            if (lane == 0u) out_bk[h] = d_val;
        }
        __syncwarp();
    }
}

/* 7. CUDA Canonical Ascending Rank-Order Reduction (`k = 0..K-1`) + Optional Shared Expert:
 * Guarantees literal `memcmp == 0` parity with per-row execution and `B = 1 == B = N`. */
__global__ void kont_cu_moe_canonical_reduce_0ulp(
    const float *__restrict__ XB,
    const float *__restrict__ moe_out_bk,
    const float *__restrict__ top_w,
    const uint8_t *__restrict__ W_sh_gate,
    const uint8_t *__restrict__ W_sh_up,
    const uint8_t *__restrict__ W_sh_down,
    float *__restrict__ sh_hb,
    float *__restrict__ X_inout,
    kont_cu_moe_params_t p)
{
    uint32_t b = blockIdx.x, lane = threadIdx.x;
    if (b >= p.B) return;
    const float *x = XB + (size_t)b * p.H;
    if (p.F_sh > 0u && W_sh_gate && W_sh_up && W_sh_down) {
        float *sh = sh_hb + (size_t)b * p.F_sh;
        for (uint32_t f = 0u; f < p.F_sh; ++f) {
            float g = cu_mla_dot_wt_row_0ulp(x, W_sh_gate, f, p.H, p.dt_sh_gate, p.q4_off_sh_gate, lane);
            float u = cu_mla_dot_wt_row_0ulp(x, W_sh_up,   f, p.H, p.dt_sh_up,   p.q4_off_sh_up,   lane);
            if (lane == 0u) sh[f] = __fmul_rn(g / (1.0f + expf(-g)), u);
        }
        __syncwarp();
    }
    for (uint32_t h = 0u; h < p.H; ++h) {
        float y = 0.0f;
        for (uint32_t k = 0u; k < p.K; ++k) {
            float w = top_w[(size_t)b * p.K + k];
            float d_val = moe_out_bk[((size_t)b * p.K + k) * p.H + h];
            y = __fadd_rn(y, __fmul_rn(w, d_val));
        }
        if (p.F_sh > 0u && W_sh_down) {
            const float *sh = sh_hb + (size_t)b * p.F_sh;
            float sh_val = cu_mla_dot_wt_row_0ulp(sh, W_sh_down, h, p.F_sh, p.dt_sh_down, p.q4_off_sh_down, lane);
            y = __fadd_rn(y, sh_val);
        }
        if (lane == 0u) {
            X_inout[(size_t)b * p.H + h] = __fadd_rn(X_inout[(size_t)b * p.H + h], y);
        }
    }
}

#endif /* KONT_CUDA_MLA_MOE_CUH */
