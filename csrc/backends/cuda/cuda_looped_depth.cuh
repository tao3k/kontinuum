/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA 0-ULP Selective Final-Token Row Gather, Fail-Closed NaN-Safe
 * Masked Argmax, Looped Recurrent Depth (`WorkspaceEntry`, `CrossPassMixer`,
 * `LoopCD-Hidden`), and Blockwise Signed FWHT Hadamard Rotation
 * (`csrc/backends/cuda/cuda_looped_depth.cuh`,
 *  `Kontinuum.Runtime.SmpSpecCoexecAndCudaLoopedSelective`).
 *
 * Mirrors C11 `looped_depth.c` / `dtype_traits.c` and Apple Metal
 * `shaders_looped_depth.h` with deterministic row-independent reductions
 * (literal `memcmp == 0` across `B=1 == B=4 == B=13`).
 */

#ifndef KONT_CUDA_LOOPED_DEPTH_CUH
#define KONT_CUDA_LOOPED_DEPTH_CUH

#include <math.h>
#include <stdint.h>

/* =========================================================================
 * 1. Selective Final-Token Logits Row Gather (`compute_logits == 2`)
 * ========================================================================= */

__global__ void kont_cu_gather_rows_f32(const float *__restrict__ src,
                                        float *__restrict__ dst,
                                        const uint32_t *__restrict__ sel_idx,
                                        uint32_t sel_k, uint32_t H) {
    uint32_t k = blockIdx.y;
    uint32_t i = blockIdx.x * 256u + threadIdx.x;
    if (k >= sel_k || i >= H) return;
    uint32_t src_b = sel_idx[k];
    dst[(size_t)k * H + i] = src[(size_t)src_b * H + i];
}

static void cu_launch_gather_rows_f32(cudaStream_t stream,
                                      const float *src, float *dst,
                                      const uint32_t *sel_idx,
                                      uint32_t sel_k, uint32_t H) {
    if (sel_k == 0u || H == 0u) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t k = 0u; k < sel_k; ++k) {
        uint32_t src_b = sel_idx[k];
        memcpy(dst + (size_t)k * H, src + (size_t)src_b * H, (size_t)H * sizeof(float));
    }
#else
    uint32_t gx = (H + 255u) / 256u;
    kont_cu_gather_rows_f32<<<dim3(gx, sel_k, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        src, dst, sel_idx, sel_k, H);
#endif
}

/* Fail-closed NaN-safe masked argmax for one logits row (parity with C11
 * `kont_bitset_apply_and_argmax_f32` and `sampler.c`: returns `-1` if mask is
 * empty or no finite allowed logit exists, never a banned token `0`). */
static inline int32_t kont_cu_masked_argmax_f32_row(const float *lg,
                                                    const kont_bitset_t *mask,
                                                    uint32_t V) {
    if (!lg || V == 0u) return -1;
    int32_t best = -1;
    float best_v = 0.0f;
    for (uint32_t v = 0u; v < V; ++v) {
        if (mask) {
            if (v >= mask->vocab_size) continue;
            uint32_t w = v >> 6u;
            if (w >= mask->n_words || (((mask->words[w] >> (v & 63u)) & 1ull) == 0ull)) continue;
        }
        float lv = lg[v];
        if (!isfinite(lv)) continue;
        if (best < 0 || lv > best_v) {
            best_v = lv;
            best = (int32_t)v;
        }
    }
    return best;
}

/* =========================================================================
 * 2. Blockwise Signed FWHT Hadamard Rotation (0-ULP vs C11 & Metal)
 * ========================================================================= */

__global__ void kont_cu_fwht_signed_0ulp(const float *__restrict__ src,
                                         const float *__restrict__ signs,
                                         float *__restrict__ dst,
                                         uint32_t B, uint32_t width,
                                         uint32_t block, uint32_t inverse) {
    uint32_t blk_idx = blockIdx.x;
    uint32_t b       = blockIdx.y;
    uint32_t n_blks  = width / block;
    if (blk_idx >= n_blks || b >= B || block == 0u || block > 1024u) return;

    uint32_t base_col = blk_idx * block;
    size_t   row_off  = (size_t)b * (size_t)width + (size_t)base_col;
    float    inv_sqrt = 1.0f / sqrtf((float)block);

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float buf[1024];
    for (uint32_t i = 0u; i < block; ++i) {
        float v = src[row_off + i];
        if (inverse == 0u && signs) v = __fmul_rn(v, signs[base_col + i]);
        buf[i] = v;
    }
    for (uint32_t h = 1u; h < block; h <<= 1u) {
        for (uint32_t i = 0u; i < block; i += (h << 1u)) {
            for (uint32_t j = 0u; j < h; ++j) {
                float u = buf[i + j];
                float v = buf[i + j + h];
                buf[i + j]     = __fadd_rn(u, v);
                buf[i + j + h] = __fadd_rn(u, -v);
            }
        }
    }
    for (uint32_t i = 0u; i < block; ++i) {
        float v = __fmul_rn(buf[i], inv_sqrt);
        if (inverse != 0u && signs) v = __fmul_rn(v, signs[base_col + i]);
        dst[row_off + i] = v;
    }
#else
    __shared__ float buf[1024];
    uint32_t tid = threadIdx.x;
    for (uint32_t i = tid; i < block; i += 256u) {
        float v = src[row_off + i];
        if (inverse == 0u && signs) v = __fmul_rn(v, signs[base_col + i]);
        buf[i] = v;
    }
    __syncthreads();
    uint32_t half_blk = block >> 1u;
    for (uint32_t h = 1u; h < block; h <<= 1u) {
        for (uint32_t pair = tid; pair < half_blk; pair += 256u) {
            uint32_t group = pair / h;
            uint32_t pos   = pair % h;
            uint32_t i0    = group * (h << 1u) + pos;
            uint32_t i1    = i0 + h;
            float u = buf[i0];
            float v = buf[i1];
            buf[i0] = __fadd_rn(u, v);
            buf[i1] = __fadd_rn(u, -v);
        }
        __syncthreads();
    }
    for (uint32_t i = tid; i < block; i += 256u) {
        float v = __fmul_rn(buf[i], inv_sqrt);
        if (inverse != 0u && signs) v = __fmul_rn(v, signs[base_col + i]);
        dst[row_off + i] = v;
    }
#endif
}

static int32_t cu_launch_fwht_signed_0ulp(cudaStream_t stream,
                                          const float *src, const float *signs, float *dst,
                                          uint32_t B, uint32_t width,
                                          uint32_t block, uint32_t inverse) {
    if (!src || !dst || B == 0u || width == 0u || block == 0u || block > 1024u) return 0;
    if ((block & (block - 1u)) != 0u || (width % block) != 0u) return 0;
    uint32_t n_blks = width / block;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t bi = 0u; bi < n_blks; ++bi) {
            blockIdx = dim3(bi, b, 0u);
            threadIdx = dim3(0u, 0u, 0u);
            kont_cu_fwht_signed_0ulp(src, signs, dst, B, width, block, inverse);
        }
    }
#else
    kont_cu_fwht_signed_0ulp<<<dim3(n_blks, B, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        src, signs, dst, B, width, block, inverse);
#endif
    return 1;
}

/* =========================================================================
 * 3. Looped Recurrent Depth (`WorkspaceEntry`, `CrossPassMixer`, `LoopCD-Hidden`)
 * ========================================================================= */

__global__ void kont_cu_looped_ws_prep_0ulp(const float *__restrict__ anchor,
                                            const float *__restrict__ s_prev,
                                            const float *__restrict__ norm_s,
                                            const float *__restrict__ norm_a,
                                            float *__restrict__ cat_2h,
                                            float *__restrict__ scales,
                                            uint32_t B, uint32_t H) {
    uint32_t b = blockIdx.x;
    if (b >= B || H == 0u) return;
    const float *ab = anchor + (size_t)b * H;
    const float *sb = s_prev + (size_t)b * H;
    float       *ns = cat_2h + (size_t)b * (size_t)(2u * H);
    float       *na = ns + H;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float ss_s = 0.0f, ss_a = 0.0f;
    for (uint32_t i = 0u; i < H; ++i) {
        ss_s = __fadd_rn(ss_s, __fmul_rn(sb[i], sb[i]));
        ss_a = __fadd_rn(ss_a, __fmul_rn(ab[i], ab[i]));
    }
    float inv_s = 1.0f / sqrtf(ss_s / (float)H + 1e-5f);
    float inv_a = 1.0f / sqrtf(ss_a / (float)H + 1e-5f);
    float ss_ns = 0.0f;
    for (uint32_t i = 0u; i < H; ++i) {
        ns[i] = __fmul_rn(__fmul_rn(sb[i], inv_s), norm_s[i]);
        na[i] = __fmul_rn(__fmul_rn(ab[i], inv_a), norm_a[i]);
        ss_ns = __fadd_rn(ss_ns, __fmul_rn(ns[i], ns[i]));
    }
    float ref_rms = sqrtf(ss_a / (float)H + 1e-6f);
    float src_rms = sqrtf(ss_ns / (float)H + 1e-6f);
    scales[b] = ref_rms / src_rms;
#else
    __shared__ float sh_inv[2];
    uint32_t tid = threadIdx.x;
    if (tid == 0u) {
        float ss_s = 0.0f, ss_a = 0.0f;
        for (uint32_t i = 0u; i < H; ++i) {
            ss_s = __fadd_rn(ss_s, __fmul_rn(sb[i], sb[i]));
            ss_a = __fadd_rn(ss_a, __fmul_rn(ab[i], ab[i]));
        }
        sh_inv[0] = 1.0f / sqrtf(ss_s / (float)H + 1e-5f);
        sh_inv[1] = 1.0f / sqrtf(ss_a / (float)H + 1e-5f);
    }
    __syncthreads();
    for (uint32_t i = tid; i < H; i += 256u) {
        ns[i] = __fmul_rn(__fmul_rn(sb[i], sh_inv[0]), norm_s[i]);
        na[i] = __fmul_rn(__fmul_rn(ab[i], sh_inv[1]), norm_a[i]);
    }
    __syncthreads();
    if (tid == 0u) {
        float ss_ns = 0.0f, ss_ab = 0.0f;
        for (uint32_t i = 0u; i < H; ++i) {
            ss_ns = __fadd_rn(ss_ns, __fmul_rn(ns[i], ns[i]));
            ss_ab = __fadd_rn(ss_ab, __fmul_rn(ab[i], ab[i]));
        }
        scales[b] = sqrtf(ss_ab / (float)H + 1e-6f) / sqrtf(ss_ns / (float)H + 1e-6f);
    }
#endif
}

__global__ void kont_cu_looped_ws_combine_0ulp(const float *__restrict__ anchor,
                                               const float *__restrict__ cat_2h,
                                               const float *__restrict__ scales,
                                               const float *__restrict__ delta,
                                               const float *__restrict__ gs_eff,
                                               const float *__restrict__ gm_eff,
                                               float *__restrict__ out_x,
                                               uint32_t B, uint32_t H, uint32_t has_delta) {
    uint32_t i = blockIdx.x * 256u + threadIdx.x;
    uint32_t b = blockIdx.y;
    if (b >= B || i >= H) return;
    size_t idx = (size_t)b * H + i;
    float a  = anchor[idx];
    float ns = cat_2h[(size_t)b * (size_t)(2u * H) + i];
    float sh = __fmul_rn(ns, scales[b]);
    float d  = (has_delta != 0u && delta && gm_eff) ? __fmul_rn(gm_eff[i], delta[idx]) : 0.0f;
    out_x[idx] = __fadd_rn(__fadd_rn(a, __fmul_rn(gs_eff[i], __fadd_rn(sh, -a))), d);
}

__global__ void kont_cu_looped_mixer_combine_0ulp(float *__restrict__ x_inout,
                                                  const float *__restrict__ delta,
                                                  const float *__restrict__ one_plus_dk,
                                                  const float *__restrict__ g_eff,
                                                  uint32_t B, uint32_t H, uint32_t has_delta) {
    uint32_t i = blockIdx.x * 256u + threadIdx.x;
    uint32_t b = blockIdx.y;
    if (b >= B || i >= H) return;
    size_t idx = (size_t)b * H + i;
    float d = (has_delta != 0u && delta && g_eff) ? __fmul_rn(g_eff[i], delta[idx]) : 0.0f;
    x_inout[idx] = __fadd_rn(__fmul_rn(x_inout[idx], one_plus_dk[i]), d);
}

__global__ void kont_cu_looped_cd_hidden_0ulp(const float *__restrict__ s_final,
                                              const float *__restrict__ s_ref,
                                              float *__restrict__ out_x,
                                              uint32_t B, uint32_t H,
                                              float omega, uint32_t rms_match) {
    uint32_t b = blockIdx.x;
    if (b >= B || H == 0u) return;
    const float *sf = s_final + (size_t)b * H;
    const float *sr = s_ref   + (size_t)b * H;
    float       *ob = out_x   + (size_t)b * H;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    for (uint32_t i = 0u; i < H; ++i) {
        ob[i] = __fadd_rn(sf[i], __fmul_rn(omega, __fadd_rn(sf[i], -sr[i])));
    }
    if (rms_match == 0u) return;
    float ss_sf = 0.0f, ss_ob = 0.0f;
    for (uint32_t i = 0u; i < H; ++i) {
        ss_sf = __fadd_rn(ss_sf, __fmul_rn(sf[i], sf[i]));
        ss_ob = __fadd_rn(ss_ob, __fmul_rn(ob[i], ob[i]));
    }
    float sc = sqrtf(ss_sf / (float)H + 1e-6f) / sqrtf(ss_ob / (float)H + 1e-6f);
    for (uint32_t i = 0u; i < H; ++i) ob[i] = __fmul_rn(ob[i], sc);
#else
    __shared__ float sh_sc[1];
    uint32_t tid = threadIdx.x;
    for (uint32_t i = tid; i < H; i += 256u) {
        ob[i] = __fadd_rn(sf[i], __fmul_rn(omega, __fadd_rn(sf[i], -sr[i])));
    }
    if (rms_match == 0u) return;
    __syncthreads();
    if (tid == 0u) {
        float ss_sf = 0.0f, ss_ob = 0.0f;
        for (uint32_t i = 0u; i < H; ++i) {
            ss_sf = __fadd_rn(ss_sf, __fmul_rn(sf[i], sf[i]));
            ss_ob = __fadd_rn(ss_ob, __fmul_rn(ob[i], ob[i]));
        }
        sh_sc[0] = sqrtf(ss_sf / (float)H + 1e-6f) / sqrtf(ss_ob / (float)H + 1e-6f);
    }
    __syncthreads();
    float sc = sh_sc[0];
    for (uint32_t i = tid; i < H; i += 256u) ob[i] = __fmul_rn(ob[i], sc);
#endif
}

static void cu_launch_looped_ws_prep_0ulp(cudaStream_t stream,
                                          const float *anchor, const float *s_prev,
                                          const float *norm_s, const float *norm_a,
                                          float *cat_2h, float *scales,
                                          uint32_t B, uint32_t H) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_looped_ws_prep_0ulp(anchor, s_prev, norm_s, norm_a, cat_2h, scales, B, H);
    }
#else
    kont_cu_looped_ws_prep_0ulp<<<dim3(B, 1u, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        anchor, s_prev, norm_s, norm_a, cat_2h, scales, B, H);
#endif
}

static void cu_launch_looped_ws_combine_0ulp(cudaStream_t stream,
                                             const float *anchor, const float *cat_2h,
                                             const float *scales, const float *delta,
                                             const float *gs_eff, const float *gm_eff,
                                             float *out_x, uint32_t B, uint32_t H,
                                             uint32_t has_delta) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t i = 0u; i < H; ++i) {
            blockIdx = dim3(i / 256u, b, 0u); threadIdx = dim3(i % 256u, 0u, 0u);
            kont_cu_looped_ws_combine_0ulp(anchor, cat_2h, scales, delta, gs_eff, gm_eff,
                                           out_x, B, H, has_delta);
        }
    }
#else
    uint32_t gx = (H + 255u) / 256u;
    kont_cu_looped_ws_combine_0ulp<<<dim3(gx, B, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        anchor, cat_2h, scales, delta, gs_eff, gm_eff, out_x, B, H, has_delta);
#endif
}

static void cu_launch_looped_ws_0ulp(cudaStream_t stream,
                                     const float *anchor, const float *s_prev,
                                     const float *norm_s, const float *norm_a,
                                     float *cat_2h, float *scales,
                                     const float *delta, const float *gs_eff, const float *gm_eff,
                                     float *out_x, uint32_t B, uint32_t H, uint32_t has_delta) {
    cu_launch_looped_ws_prep_0ulp(stream, anchor, s_prev, norm_s, norm_a, cat_2h, scales, B, H);
    cu_launch_looped_ws_combine_0ulp(stream, anchor, cat_2h, scales, delta, gs_eff, gm_eff,
                                     out_x, B, H, has_delta);
}

__global__ void kont_cu_scale_rows_0ulp(float *__restrict__ x_inout,
                                        const float *__restrict__ scale,
                                        uint32_t B, uint32_t R) {
    uint32_t r = blockIdx.x * 256u + threadIdx.x;
    uint32_t b = blockIdx.y;
    if (b >= B || r >= R) return;
    size_t idx = (size_t)b * R + r;
    x_inout[idx] = __fmul_rn(x_inout[idx], scale[r]);
}

static void cu_launch_scale_rows_0ulp(cudaStream_t stream, float *x_inout,
                                      const float *scale, uint32_t B, uint32_t R) {
    if (!x_inout || !scale || B == 0u || R == 0u) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t r = 0u; r < R; ++r) {
            blockIdx = dim3(r / 256u, b, 0u); threadIdx = dim3(r % 256u, 0u, 0u);
            kont_cu_scale_rows_0ulp(x_inout, scale, B, R);
        }
    }
#else
    uint32_t gx = (R + 255u) / 256u;
    kont_cu_scale_rows_0ulp<<<dim3(gx, B, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        x_inout, scale, B, R);
#endif
}

/* =========================================================================
 * 4. Qwen3.5 (`qwen35`) Leaf Operators: Split-QG, Sigmoid Gate & GDN V-Perm
 * ========================================================================= */

__global__ void kont_cu_split_qg_0ulp(const float *__restrict__ q_full,
                                      float *__restrict__ q_out,
                                      float *__restrict__ gate_out,
                                      uint32_t total_heads, uint32_t hd) {
    uint32_t d  = blockIdx.x * 256u + threadIdx.x;
    uint32_t bh = blockIdx.y;
    if (bh >= total_heads || d >= hd) return;
    const float *src = q_full + (size_t)bh * (size_t)(2u * hd);
    q_out[(size_t)bh * hd + d]    = src[d];
    gate_out[(size_t)bh * hd + d] = src[hd + d];
}

static void cu_launch_split_qg_0ulp(cudaStream_t stream, const float *q_full,
                                    float *q_out, float *gate_out,
                                    uint32_t B, uint32_t n_heads, uint32_t hd) {
    const uint32_t total_heads = B * n_heads;
    if (!q_full || !q_out || !gate_out || total_heads == 0u || hd == 0u) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t bh = 0u; bh < total_heads; ++bh) {
        const float *src = q_full + (size_t)bh * (size_t)(2u * hd);
        memcpy(q_out    + (size_t)bh * hd, src,      (size_t)hd * sizeof(float));
        memcpy(gate_out + (size_t)bh * hd, src + hd, (size_t)hd * sizeof(float));
    }
#else
    uint32_t gx = (hd + 255u) / 256u;
    kont_cu_split_qg_0ulp<<<dim3(gx, total_heads, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        q_full, q_out, gate_out, total_heads, hd);
#endif
}

__global__ void kont_cu_sigmoid_gate_0ulp(float *__restrict__ x_inout,
                                          const float *__restrict__ gate,
                                          uint32_t count) {
    uint32_t i = blockIdx.x * 256u + threadIdx.x;
    if (i >= count) return;
    float sig = 1.0f / __fadd_rn(1.0f, expf(-gate[i]));
    x_inout[i] = __fmul_rn(x_inout[i], sig);
}

static void cu_launch_sigmoid_gate_0ulp(cudaStream_t stream, float *x_inout,
                                        const float *gate, uint32_t count) {
    if (!x_inout || !gate || count == 0u) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t i = 0u; i < count; ++i) {
        float sig = 1.0f / __fadd_rn(1.0f, expf(-gate[i]));
        x_inout[i] = __fmul_rn(x_inout[i], sig);
    }
#else
    uint32_t gx = (count + 255u) / 256u;
    kont_cu_sigmoid_gate_0ulp<<<dim3(gx, 1u, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        x_inout, gate, count);
#endif
}

__global__ void kont_cu_gdn_v_perm_0ulp(const float *__restrict__ src_tiled,
                                        float *__restrict__ dst_grouped,
                                        uint32_t B, uint32_t n_k, uint32_t n_v, uint32_t d_v) {
    uint32_t d  = blockIdx.x * 256u + threadIdx.x;
    uint32_t bv = blockIdx.y;
    if (d >= d_v || bv >= B * n_v) return;
    uint32_t b = bv / n_v;
    uint32_t dst_h = bv % n_v;
    uint32_t rep = n_v / n_k;
    uint32_t k = dst_h / rep;
    uint32_t r = dst_h % rep;
    uint32_t src_h = r * n_k + k;
    size_t D_v = (size_t)n_v * d_v;
    dst_grouped[(size_t)b * D_v + (size_t)dst_h * d_v + d] =
        src_tiled[(size_t)b * D_v + (size_t)src_h * d_v + d];
}

static void cu_launch_gdn_v_perm_0ulp(cudaStream_t stream, const float *src_tiled,
                                      float *dst_grouped, uint32_t B,
                                      uint32_t n_k, uint32_t n_v, uint32_t d_v) {
    if (!src_tiled || !dst_grouped || B == 0u || n_v == 0u || d_v == 0u) return;
    const size_t D_v = (size_t)n_v * d_v;
    if (n_k == 0u || n_k >= n_v || (n_v % n_k) != 0u) {
        if (dst_grouped != src_tiled) {
            (void)cudaMemcpy(dst_grouped, src_tiled, (size_t)B * D_v * sizeof(float), cudaMemcpyDeviceToDevice);
        }
        return;
    }
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    const uint32_t rep = n_v / n_k;
    for (uint32_t b = 0u; b < B; ++b) {
        const float *sb = src_tiled   + (size_t)b * D_v;
        float       *db = dst_grouped + (size_t)b * D_v;
        for (uint32_t k = 0u; k < n_k; ++k) {
            for (uint32_t r = 0u; r < rep; ++r) {
                uint32_t src_h = r * n_k + k;
                uint32_t dst_h = k * rep + r;
                memcpy(db + (size_t)dst_h * d_v, sb + (size_t)src_h * d_v, (size_t)d_v * sizeof(float));
            }
        }
    }
#else
    uint32_t gx = (d_v + 255u) / 256u;
    kont_cu_gdn_v_perm_0ulp<<<dim3(gx, B * n_v, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        src_tiled, dst_grouped, B, n_k, n_v, d_v);
#endif
}

static void cu_launch_looped_mixer_combine_0ulp(cudaStream_t stream,
                                                float *x_inout, const float *delta,
                                                const float *one_plus_dk, const float *g_eff,
                                                uint32_t B, uint32_t H, uint32_t has_delta) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t i = 0u; i < H; ++i) {
            blockIdx = dim3(i / 256u, b, 0u); threadIdx = dim3(i % 256u, 0u, 0u);
            kont_cu_looped_mixer_combine_0ulp(x_inout, delta, one_plus_dk, g_eff, B, H, has_delta);
        }
    }
#else
    uint32_t gx = (H + 255u) / 256u;
    kont_cu_looped_mixer_combine_0ulp<<<dim3(gx, B, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        x_inout, delta, one_plus_dk, g_eff, B, H, has_delta);
#endif
}

static void cu_launch_looped_cd_hidden_0ulp(cudaStream_t stream,
                                            const float *s_final, const float *s_ref,
                                            float *out_x, uint32_t B, uint32_t H,
                                            float omega, uint32_t rms_match) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_looped_cd_hidden_0ulp(s_final, s_ref, out_x, B, H, omega, rms_match);
    }
#else
    kont_cu_looped_cd_hidden_0ulp<<<dim3(B, 1u, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        s_final, s_ref, out_x, B, H, omega, rms_match);
#endif
}

#endif /* KONT_CUDA_LOOPED_DEPTH_CUH */
