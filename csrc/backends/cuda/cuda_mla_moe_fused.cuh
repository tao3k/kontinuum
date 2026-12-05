/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Parallel Post-MultiProj MLA RoPE & Latent Norm/Scatter,
 * Tiled MoE Router Select, and Cross-Layer Fused MoE Canonical Reduce + RMSNorm
 * (`csrc/backends/cuda/cuda_mla_moe_fused.cuh`).
 *
 * Extracted from `cuda_fused_frontier.cuh` to keep every CUDA header compact
 * and well below the 1,000-line structural ceiling.
 */

#ifndef KONT_CUDA_MLA_MOE_FUSED_CUH
#define KONT_CUDA_MLA_MOE_FUSED_CUH

__global__ void kont_cu_mla_q_rope_inplace_0ulp(
    float *__restrict__ Q_buf,
    const uint32_t *__restrict__ pos_buf,
    uint32_t B, uint32_t n_heads, uint32_t d_nope, uint32_t d_rope,
    uint32_t rope_neox, float rope_theta)
{
    const uint32_t h = blockIdx.x, b = blockIdx.y;
    if (h >= n_heads || b >= B) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    const uint32_t lane = 0u, step = 1u;
#else
    const uint32_t lane = threadIdx.x, step = 32u;
#endif
    const uint32_t q_hd = d_nope + d_rope;
    const uint32_t pos = pos_buf[b];
    const uint32_t half_d = d_rope >> 1u;
    float *qh = Q_buf + ((size_t)b * n_heads + h) * q_hd;
    for (uint32_t j = lane; j < half_d; j += step) {
        float freq = 1.0f / powf(rope_theta, (2.0f * (float)j) / (float)d_rope);
        float ang  = (float)pos * freq;
        float cs = cosf(ang), sn = sinf(ang);
        uint32_t i0 = d_nope + (rope_neox ? j : (2u * j));
        uint32_t i1 = d_nope + (rope_neox ? (j + half_d) : (2u * j + 1u));
        float x0 = qh[i0], x1 = qh[i1];
        qh[i0] = x0 * cs - x1 * sn;
        qh[i1] = x0 * sn + x1 * cs;
    }
}

__global__ void kont_cu_mla_norm_rope_scatter_0ulp(
    const float *__restrict__ ckv_buf,
    const float *__restrict__ kv_norm,
    const float *__restrict__ kpe_buf,
    const uint32_t *__restrict__ pos_buf,
    const int32_t *__restrict__ page_table,
    uint8_t *__restrict__ slab_bytes,
    float *__restrict__ lat_buf,
    kont_cu_mla_params_t p)
{
    const uint32_t b = blockIdx.x;
    if (b >= p.B) return;
    const float *ckv = ckv_buf + (size_t)b * p.r_kv;
    const float *kpe = kpe_buf + (size_t)b * p.d_rope;
    float *lat       = lat_buf + (size_t)b * p.latent_dim;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sdata[KONT_CU_CORE_TG];
    for (uint32_t t = 0u; t < KONT_CU_CORE_TG; ++t) {
        float acc = 0.0f;
        for (uint32_t r = t; r < p.r_kv; r += KONT_CU_CORE_TG) {
            acc = __fadd_rn(acc, __fmul_rn(ckv[r], ckv[r]));
        }
        sdata[t] = acc;
    }
    for (uint32_t stride = KONT_CU_CORE_TG >> 1u; stride > 0u; stride >>= 1u) {
        for (uint32_t t = 0u; t < stride; ++t) sdata[t] = __fadd_rn(sdata[t], sdata[t + stride]);
    }
    const float inv = 1.0f / sqrtf(sdata[0] / (float)p.r_kv + p.rms_eps);
    for (uint32_t r = 0u; r < p.r_kv; ++r) lat[r] = __fmul_rn(__fmul_rn(ckv[r], inv), kv_norm[r]);
    const uint32_t tid = 0u, step = 1u;
#else
    __shared__ float sdata[KONT_CU_CORE_TG];
    const uint32_t tid = threadIdx.x, step = KONT_CU_CORE_TG;
    float partial = 0.0f;
    for (uint32_t r = tid; r < p.r_kv; r += KONT_CU_CORE_TG) {
        partial = __fadd_rn(partial, __fmul_rn(ckv[r], ckv[r]));
    }
    sdata[tid] = partial;
    __syncthreads();
    for (uint32_t stride = KONT_CU_CORE_TG >> 1u; stride > 0u; stride >>= 1u) {
        if (tid < stride) sdata[tid] = __fadd_rn(sdata[tid], sdata[tid + stride]);
        __syncthreads();
    }
    const float inv = 1.0f / sqrtf(sdata[0] / (float)p.r_kv + p.rms_eps);
    for (uint32_t r = tid; r < p.r_kv; r += KONT_CU_CORE_TG) {
        lat[r] = __fmul_rn(__fmul_rn(ckv[r], inv), kv_norm[r]);
    }
#endif
    const uint32_t pos = pos_buf[b];
    const uint32_t half_d = p.d_rope >> 1u;
    for (uint32_t j = tid; j < half_d; j += step) {
        float freq = 1.0f / powf(p.rope_theta, (2.0f * (float)j) / (float)p.d_rope);
        float ang  = (float)pos * freq;
        float cs = cosf(ang), sn = sinf(ang);
        uint32_t k0 = p.rope_neox ? j : (2u * j);
        uint32_t k1 = p.rope_neox ? (j + half_d) : (2u * j + 1u);
        float x0 = kpe[k0], x1 = kpe[k1];
        lat[p.r_kv + k0] = x0 * cs - x1 * sn;
        lat[p.r_kv + k1] = x0 * sn + x1 * cs;
    }
    __syncthreads();
    const int32_t bid = page_table[(size_t)b * p.max_blocks_per_seq + (pos / p.tokens_per_block)];
    const uint32_t sl = pos % p.tokens_per_block;
    const size_t layer_stride = (size_t)p.tokens_per_block * p.slot_bytes;
    uint8_t *sp = slab_bytes + (size_t)bid * p.block_bytes + (size_t)p.layer * layer_stride + (size_t)sl * p.slot_bytes;
    if (p.kv_dtype == 6u) {
        int8_t *qs = (int8_t *)sp;
        __half *sc = (__half *)(sp + p.latent_dim);
        uint32_t ng = p.latent_dim >> 5u;
        for (uint32_t g = tid; g < ng; g += step) {
            const float *src = lat + (size_t)g * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float a = fabsf(src[i]);
                if (a > amax) amax = a;
            }
            float sc_f32 = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
            if (sc_f32 > 65504.0f) sc_f32 = 65504.0f;
            __half dh = __float2half(sc_f32);
            sc[g] = dh;
            float df = __half2float(dh);
            float inv_d = (df > 0.0f) ? (1.0f / df) : 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                int q = (int)lrintf(src[i] * inv_d);
                if (q > 127) q = 127;
                if (q < -127) q = -127;
                qs[(size_t)g * 32u + i] = (int8_t)q;
            }
        }
    } else if (p.kv_dtype == 1u) {
        __half *hp = (__half *)sp;
        for (uint32_t i = tid; i < p.latent_dim; i += step) hp[i] = __float2half(lat[i]);
    } else {
        float *fp = (float *)sp;
        for (uint32_t i = tid; i < p.latent_dim; i += step) fp[i] = lat[i];
    }
}

/* Activation + canonical tie-broken Top-K over tiled GEMM router logits in `probs_buf`. */
__global__ void kont_cu_moe_router_select_topk_0ulp(
    float *__restrict__ probs_buf,
    const float *__restrict__ W_bias,
    uint32_t *__restrict__ top_idx,
    float *__restrict__ top_w,
    float *__restrict__ sel_buf,
    uint8_t *__restrict__ used_buf,
    kont_cu_moe_params_t p)
{
    const uint32_t b = blockIdx.x;
    if (b >= p.B) return;
#if !defined(KONT_CUDA_CI_HOST_HARNESS)
    if (threadIdx.x != 0u) return;
#endif
    float   *probs = probs_buf + (size_t)b * p.E;
    float   *sels  = sel_buf   + (size_t)b * p.E;
    uint8_t *used  = used_buf  + (size_t)b * p.E;

    if (p.routing_kind == 1u) {
        for (uint32_t e = 0u; e < p.E; ++e) {
            float pr = 1.0f / (1.0f + expf(-probs[e]));
            probs[e] = pr;
            sels[e]  = __fadd_rn(pr, W_bias ? W_bias[e] : 0.0f);
            used[e]  = 0u;
        }
    } else {
        float max_r = -FLT_MAX;
        for (uint32_t e = 0u; e < p.E; ++e) {
            if (probs[e] > max_r) max_r = probs[e];
            used[e] = 0u;
        }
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

/* Single-pass 256-thread Canonical Ascending Rank-Order MoE Residual Reduction
 * + Optional Shared-Expert Residual + Optional Cross-Layer Next RMSNorm (`1,024 B` SMEM).
 * Matches `kont_cu_rmsnorm_0ulp`'s exact 256-thread binary tree for literal `memcmp == 0`. */
__global__ void kont_cu_moe_canonical_reduce_rmsnorm_0ulp(
    const float *__restrict__ moe_out_bk,
    const float *__restrict__ top_w,
    const float *__restrict__ sh_out,
    float *__restrict__ X_inout,
    const float *__restrict__ next_rms_w,
    float *__restrict__ XB_out,
    uint32_t B, uint32_t H, uint32_t K, uint32_t F_sh, float rms_eps)
{
    const uint32_t b = blockIdx.x;
    if (b >= B) return;
    const size_t base = (size_t)b * H;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sdata[KONT_CU_CORE_TG];
    for (uint32_t t = 0u; t < KONT_CU_CORE_TG; ++t) {
        float acc = 0.0f;
        for (uint32_t h = t; h < H; h += KONT_CU_CORE_TG) {
            float y = 0.0f;
            for (uint32_t k = 0u; k < K; ++k) {
                size_t bk = (size_t)b * K + k;
                y = __fadd_rn(y, __fmul_rn(top_w[bk], moe_out_bk[bk * H + h]));
            }
            if (F_sh > 0u && sh_out) y = __fadd_rn(y, sh_out[base + h]);
            float v = __fadd_rn(X_inout[base + h], y);
            X_inout[base + h] = v;
            if (next_rms_w && XB_out) acc = __fadd_rn(acc, __fmul_rn(v, v));
        }
        sdata[t] = acc;
    }
    if (next_rms_w && XB_out) {
        for (uint32_t stride = KONT_CU_CORE_TG >> 1u; stride > 0u; stride >>= 1u) {
            for (uint32_t t = 0u; t < stride; ++t) sdata[t] = __fadd_rn(sdata[t], sdata[t + stride]);
        }
        const float inv = 1.0f / sqrtf(sdata[0] / (float)H + rms_eps);
        for (uint32_t h = 0u; h < H; ++h) {
            XB_out[base + h] = __fmul_rn(__fmul_rn(X_inout[base + h], inv), next_rms_w[h]);
        }
    }
#else
    __shared__ float sdata[KONT_CU_CORE_TG];
    const uint32_t tid = threadIdx.x;
    float partial = 0.0f;
    for (uint32_t h = tid; h < H; h += KONT_CU_CORE_TG) {
        float y = 0.0f;
        for (uint32_t k = 0u; k < K; ++k) {
            size_t bk = (size_t)b * K + k;
            y = __fadd_rn(y, __fmul_rn(top_w[bk], moe_out_bk[bk * H + h]));
        }
        if (F_sh > 0u && sh_out) y = __fadd_rn(y, sh_out[base + h]);
        float v = __fadd_rn(X_inout[base + h], y);
        X_inout[base + h] = v;
        if (next_rms_w && XB_out) partial = __fadd_rn(partial, __fmul_rn(v, v));
    }
    if (next_rms_w && XB_out) {
        sdata[tid] = partial;
        __syncthreads();
        for (uint32_t stride = KONT_CU_CORE_TG >> 1u; stride > 0u; stride >>= 1u) {
            if (tid < stride) sdata[tid] = __fadd_rn(sdata[tid], sdata[tid + stride]);
            __syncthreads();
        }
        const float inv = 1.0f / sqrtf(sdata[0] / (float)H + rms_eps);
        for (uint32_t h = tid; h < H; h += KONT_CU_CORE_TG) {
            XB_out[base + h] = __fmul_rn(__fmul_rn(X_inout[base + h], inv), next_rms_w[h]);
        }
    }
#endif
}

static void cu_launch_mla_q_rope_inplace_0ulp(cudaStream_t stream, float *Q_buf,
                                              const uint32_t *pos_buf, uint32_t B,
                                              uint32_t n_heads, uint32_t d_nope, uint32_t d_rope,
                                              uint32_t rope_neox, float rope_theta) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t h = 0u; h < n_heads; ++h) {
            blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_mla_q_rope_inplace_0ulp(Q_buf, pos_buf, B, n_heads, d_nope, d_rope, rope_neox, rope_theta);
        }
    }
#else
    kont_cu_mla_q_rope_inplace_0ulp<<<dim3(n_heads, B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
        Q_buf, pos_buf, B, n_heads, d_nope, d_rope, rope_neox, rope_theta);
#endif
}

static void cu_launch_mla_norm_rope_scatter_0ulp(cudaStream_t stream,
                                                 const float *ckv_buf, const float *kv_norm,
                                                 const float *kpe_buf, const uint32_t *pos_buf,
                                                 const int32_t *page_table, uint8_t *slab_bytes,
                                                 float *lat_buf, kont_cu_mla_params_t p) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < p.B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_mla_norm_rope_scatter_0ulp(ckv_buf, kv_norm, kpe_buf, pos_buf, page_table, slab_bytes, lat_buf, p);
    }
#else
    kont_cu_mla_norm_rope_scatter_0ulp<<<dim3(p.B, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(
        ckv_buf, kv_norm, kpe_buf, pos_buf, page_table, slab_bytes, lat_buf, p);
#endif
}

static void cu_launch_moe_router_select_topk_0ulp(cudaStream_t stream,
                                                  float *probs_buf, const float *W_bias,
                                                  uint32_t *top_idx, float *top_w,
                                                  float *sel_buf, uint8_t *used_buf,
                                                  kont_cu_moe_params_t p) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < p.B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_moe_router_select_topk_0ulp(probs_buf, W_bias, top_idx, top_w, sel_buf, used_buf, p);
    }
#else
    kont_cu_moe_router_select_topk_0ulp<<<dim3(p.B, 1u, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
        probs_buf, W_bias, top_idx, top_w, sel_buf, used_buf, p);
#endif
}

static void cu_launch_moe_canonical_reduce_rmsnorm_0ulp(cudaStream_t stream,
                                                        const float *moe_out_bk, const float *top_w,
                                                        const float *sh_out, float *X_inout,
                                                        const float *next_rms_w, float *XB_out,
                                                        uint32_t B, uint32_t H, uint32_t K,
                                                        uint32_t F_sh, float rms_eps) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_moe_canonical_reduce_rmsnorm_0ulp(moe_out_bk, top_w, sh_out, X_inout,
                                                  next_rms_w, XB_out, B, H, K, F_sh, rms_eps);
    }
#else
    kont_cu_moe_canonical_reduce_rmsnorm_0ulp<<<dim3(B, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(
        moe_out_bk, top_w, sh_out, X_inout, next_rms_w, XB_out, B, H, K, F_sh, rms_eps);
#endif
}

#endif /* KONT_CUDA_MLA_MOE_FUSED_CUH */
