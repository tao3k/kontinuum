/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Bounded-SMEM Online-Softmax Flash-GQA & Flash-MLA / DSA Sparse-MLA
 * Kernels + GQA RoPE/KV-Scatter & Elementwise FFN Helpers (ADR-0032;
 * Lean 4 Theorems 144--147; Quint Spec #40).
 *
 * Constant Shared-Memory Geometry (independent of head_dim, r_kv, d_rope, kv_len):
 *   - Tile widths: `BC = 16` KV tokens x `BD = 32` head/latent elements.
 *   - Flash-GQA static SMEM / CTA:
 *       sQ[32] + sK[16][32] + sV[16][32] + sS[16] + sP[16] + sMeta[4]
 *       = (32 + 512 + 512 + 16 + 16 + 4) * 4 B = 4,368 B <= 49,152 B (48 KiB).
 *   - Flash-MLA static SMEM / CTA:
 *       sQ[32] + sLat[16][32] + sS[16] + sP[16] + sMeta[4]
 *       = (32 + 512 + 16 + 16 + 4) * 4 B = 2,320 B <= 49,152 B (48 KiB).
 *   - Zero O(seq_len) score allocation, zero hardcoded head_dim/r_kv stack caps,
 *     strict ascending token/dim `__fadd_rn` / `__fmul_rn` order guaranteeing
 *     literal `B=1 == B=4 == B=13` `memcmp == 0` across F32/F16/Q8_0 KV slabs.
 */

#ifndef KONT_CUDA_FLASH_ATTN_CUH
#define KONT_CUDA_FLASH_ATTN_CUH

#define KONT_CU_FA_BC 16u
#define KONT_CU_FA_BD 32u

#define KONT_CU_FLASH_GQA_SMEM_BYTES \
    ((KONT_CU_FA_BD + 2u * KONT_CU_FA_BC * KONT_CU_FA_BD + 2u * KONT_CU_FA_BC + 4u) * 4u)
#define KONT_CU_FLASH_MLA_SMEM_BYTES \
    ((KONT_CU_FA_BD + KONT_CU_FA_BC * KONT_CU_FA_BD + 2u * KONT_CU_FA_BC + 4u) * 4u)

/* =========================================================================
 * 1. Paged COW KV Slab Helpers, GQA RoPE+Scatter & Elementwise FFN Kernels
 * ========================================================================= */

__device__ __forceinline__ void cu_store_kv_q8_split(int8_t *qs, __half *sc,
                                                     const float *src, uint32_t dim) {
    uint32_t ng = dim >> 5u;
    for (uint32_t g = 0u; g < ng; ++g) {
        float amax = 0.0f;
        for (uint32_t i = 0u; i < 32u; ++i) {
            float a = fabsf(src[g * 32u + i]);
            if (a > amax) amax = a;
        }
        float sc_f32 = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
        if (sc_f32 > 65504.0f) sc_f32 = 65504.0f;
        __half dh = __float2half(sc_f32);
        sc[g] = dh;
        float df = __half2float(dh);
        float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
        for (uint32_t i = 0u; i < 32u; ++i) {
            int q = (int)lrintf(src[g * 32u + i] * inv);
            if (q > 127) q = 127;
            if (q < -127) q = -127;
            qs[g * 32u + i] = (int8_t)q;
        }
    }
}

__device__ __forceinline__ float cu_read_gqa_kv_elem(const uint8_t *sp, uint32_t KV,
                                                     uint32_t kv_dt, uint32_t is_v, uint32_t idx) {
    if (kv_dt == 6u) {
        uint32_t ng = KV >> 5u;
        const int8_t *qs = (const int8_t *)(sp + (size_t)is_v * KV);
        const __half *sc = (const __half *)(sp + 2u * (size_t)KV + (size_t)is_v * ng * sizeof(__half));
        return (float)qs[idx] * __half2float(sc[idx >> 5u]);
    }
    if (kv_dt == 1u) {
        const __half *hp = (const __half *)sp + (size_t)is_v * KV;
        return __half2float(hp[idx]);
    }
    const float *fp = (const float *)sp + (size_t)is_v * KV;
    return fp[idx];
}

__global__ void kont_cu_gqa_rope_scatter_0ulp(float *__restrict__ Q, float *__restrict__ K,
                                              float *__restrict__ V, uint8_t *__restrict__ slab,
                                              const int32_t *__restrict__ page_table,
                                              const uint32_t *__restrict__ positions,
                                              const float *__restrict__ bq, const float *__restrict__ bk,
                                              const float *__restrict__ bv,
                                              const float *__restrict__ q_norm, const float *__restrict__ k_norm,
                                              uint32_t B, uint32_t H, uint32_t KV,
                                              uint32_t n_heads, uint32_t n_kv_heads, uint32_t hd,
                                              uint32_t layer, uint32_t tpb, uint32_t block_bytes,
                                              uint32_t slot_bytes, uint32_t max_blks,
                                              uint32_t kv_dt, uint32_t has_bias, uint32_t has_qk_norm,
                                              uint32_t rope_neox, float rope_theta, float rms_eps) {
    const uint32_t b = blockIdx.x;
    if (b >= B) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    const uint32_t tid = 0u;
    const uint32_t step = 1u;
#else
    const uint32_t tid = threadIdx.x;
    const uint32_t step = KONT_CU_CORE_TG;
#endif
    const uint32_t pos = positions[b];
    const uint32_t half_d = hd >> 1u;
    float *qb = Q + (size_t)b * H;
    float *kb = K + (size_t)b * KV;
    float *vb = V + (size_t)b * KV;
    if (has_bias && bq && bk && bv) {
        for (uint32_t i = tid; i < H; i += step) qb[i] = __fadd_rn(qb[i], bq[i]);
        for (uint32_t i = tid; i < KV; i += step) {
            kb[i] = __fadd_rn(kb[i], bk[i]);
            vb[i] = __fadd_rn(vb[i], bv[i]);
        }
        __syncthreads();
    }
    if (has_qk_norm && q_norm && k_norm) {
        for (uint32_t h = tid; h < n_heads; h += step) {
            float *v = qb + (size_t)h * hd;
            float ss = 0.0f;
            for (uint32_t d = 0u; d < hd; ++d) ss = __fadd_rn(ss, __fmul_rn(v[d], v[d]));
            float inv = 1.0f / sqrtf(ss / (float)hd + rms_eps);
            for (uint32_t d = 0u; d < hd; ++d) v[d] = __fmul_rn(__fmul_rn(v[d], inv), q_norm[d]);
        }
        for (uint32_t kh = tid; kh < n_kv_heads; kh += step) {
            float *v = kb + (size_t)kh * hd;
            float ss = 0.0f;
            for (uint32_t d = 0u; d < hd; ++d) ss = __fadd_rn(ss, __fmul_rn(v[d], v[d]));
            float inv = 1.0f / sqrtf(ss / (float)hd + rms_eps);
            for (uint32_t d = 0u; d < hd; ++d) v[d] = __fmul_rn(__fmul_rn(v[d], inv), k_norm[d]);
        }
        __syncthreads();
    }
    const uint32_t q_pairs = n_heads * half_d;
    for (uint32_t p = tid; p < q_pairs; p += step) {
        uint32_t h = p / half_d;
        uint32_t j = p % half_d;
        float *qh = qb + (size_t)h * hd;
        float ang = (float)pos / powf(rope_theta, (float)(j << 1u) / (float)hd);
        float cs = cosf(ang), sn = sinf(ang);
        uint32_t d0 = rope_neox ? j : (2u * j);
        uint32_t d1 = rope_neox ? (j + half_d) : (d0 + 1u);
        float x0 = qh[d0], x1 = qh[d1];
        qh[d0] = x0 * cs - x1 * sn;
        qh[d1] = x0 * sn + x1 * cs;
    }
    const uint32_t k_pairs = n_kv_heads * half_d;
    for (uint32_t p = tid; p < k_pairs; p += step) {
        uint32_t kh = p / half_d;
        uint32_t j = p % half_d;
        float *kvec = kb + (size_t)kh * hd;
        float ang = (float)pos / powf(rope_theta, (float)(j << 1u) / (float)hd);
        float cs = cosf(ang), sn = sinf(ang);
        uint32_t d0 = rope_neox ? j : (2u * j);
        uint32_t d1 = rope_neox ? (j + half_d) : (d0 + 1u);
        float x0 = kvec[d0], x1 = kvec[d1];
        kvec[d0] = x0 * cs - x1 * sn;
        kvec[d1] = x0 * sn + x1 * cs;
    }
    __syncthreads();
    int32_t bid = page_table[(size_t)b * max_blks + (pos / tpb)];
    uint32_t sl = pos % tpb;
    size_t layer_stride = (size_t)tpb * slot_bytes;
    uint8_t *sp = slab + (size_t)bid * block_bytes + (size_t)layer * layer_stride + (size_t)sl * slot_bytes;
    if (kv_dt == 6u) {
        uint32_t ng = KV >> 5u;
        int8_t *kqs = (int8_t *)sp;
        int8_t *vqs = (int8_t *)(sp + KV);
        __half *ksc = (__half *)(sp + 2u * (size_t)KV);
        __half *vsc = (__half *)(sp + 2u * (size_t)KV + (size_t)ng * sizeof(__half));
        for (uint32_t g = tid; g < ng; g += step) {
            cu_store_kv_q8_split(kqs + (size_t)g * 32u, ksc + g, kb + (size_t)g * 32u, 32u);
            cu_store_kv_q8_split(vqs + (size_t)g * 32u, vsc + g, vb + (size_t)g * 32u, 32u);
        }
    } else if (kv_dt == 1u) {
        __half *khp = (__half *)sp;
        __half *vhp = (__half *)sp + KV;
        for (uint32_t i = tid; i < KV; i += step) {
            khp[i] = __float2half(kb[i]);
            vhp[i] = __float2half(vb[i]);
        }
    } else {
        float *kfp = (float *)sp;
        float *vfp = (float *)sp + KV;
        for (uint32_t i = tid; i < KV; i += step) {
            kfp[i] = kb[i];
            vfp[i] = vb[i];
        }
    }
}

__global__ void kont_cu_swiglu_row_0ulp(float *__restrict__ HB, const float *__restrict__ HB2, uint32_t n) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    for (uint32_t i = 0u; i < n; ++i) {
        float g = HB[i];
        HB[i] = __fmul_rn(g / (1.0f + expf(-g)), HB2[i]);
    }
#else
    const uint32_t i = blockIdx.x * KONT_CU_CORE_TG + threadIdx.x;
    if (i < n) {
        float g = HB[i];
        HB[i] = __fmul_rn(g / (1.0f + expf(-g)), HB2[i]);
    }
#endif
}

__global__ void kont_cu_residual_add_row_0ulp(float *__restrict__ X, const float *__restrict__ Y, uint32_t n) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    for (uint32_t i = 0u; i < n; ++i) X[i] = __fadd_rn(X[i], Y[i]);
#else
    const uint32_t i = blockIdx.x * KONT_CU_CORE_TG + threadIdx.x;
    if (i < n) X[i] = __fadd_rn(X[i], Y[i]);
#endif
}

/* =========================================================================
 * 2. Bounded-SMEM Arbitrary-D Online-Softmax Flash-GQA (`BC=16, BD=32`)
 * ========================================================================= */

__global__ void kont_cu_flash_gqa_0ulp(const float *__restrict__ Q, const uint8_t *__restrict__ slab,
                                       const int32_t *__restrict__ page_table,
                                       const uint32_t *__restrict__ positions,
                                       float *__restrict__ out_buf,
                                       uint32_t B, uint32_t H, uint32_t KV,
                                       uint32_t n_heads, uint32_t n_kv_heads, uint32_t hd,
                                       uint32_t layer, uint32_t tpb, uint32_t block_bytes,
                                       uint32_t slot_bytes, uint32_t max_blks, uint32_t kv_dt) {
    const uint32_t h = blockIdx.x, b = blockIdx.y;
    if (h >= n_heads || b >= B) return;
    const uint32_t kvh = h / (n_heads / n_kv_heads);
    const uint32_t kv_len = positions[b] + 1u;
    const float *qh = Q + (size_t)b * H + (size_t)h * hd;
    float *oh = out_buf + (size_t)b * H + (size_t)h * hd;
    const float inv_sq = 1.0f / sqrtf((float)hd);
    const size_t layer_stride = (size_t)tpb * slot_bytes;
    const int32_t *pt = page_table + (size_t)b * max_blks;

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sQ[KONT_CU_FA_BD];
    float sK[KONT_CU_FA_BC][KONT_CU_FA_BD];
    float sV[KONT_CU_FA_BC][KONT_CU_FA_BD];
    float sS[KONT_CU_FA_BC];
    float sP[KONT_CU_FA_BC];
    for (uint32_t d = 0u; d < hd; ++d) oh[d] = 0.0f;
    float m_max = -FLT_MAX, l_sum = 0.0f;

    for (uint32_t t0 = 0u; t0 < kv_len; t0 += KONT_CU_FA_BC) {
        const uint32_t t_lim = (t0 + KONT_CU_FA_BC <= kv_len) ? KONT_CU_FA_BC : (kv_len - t0);
        for (uint32_t j = 0u; j < t_lim; ++j) sS[j] = 0.0f;
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            for (uint32_t dd = 0u; dd < d_lim; ++dd) sQ[dd] = qh[d0 + dd];
            for (uint32_t j = 0u; j < t_lim; ++j) {
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                    sK[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 0u, kvh * hd + d0 + dd);
                }
            }
            for (uint32_t j = 0u; j < t_lim; ++j) {
                float acc = sS[j];
                for (uint32_t dd = 0u; dd < d_lim; ++dd) acc = __fadd_rn(acc, __fmul_rn(sQ[dd], sK[j][dd]));
                sS[j] = acc;
            }
        }
        for (uint32_t j = 0u; j < t_lim; ++j) sS[j] = __fmul_rn(sS[j], inv_sq);
        float m_tile = sS[0];
        for (uint32_t j = 1u; j < t_lim; ++j) m_tile = fmaxf(m_tile, sS[j]);
        float m_new = (t0 == 0u) ? m_tile : fmaxf(m_max, m_tile);
        float alpha = (t0 == 0u) ? 0.0f : expf(m_max - m_new);
        float l_tile = 0.0f;
        for (uint32_t j = 0u; j < t_lim; ++j) {
            float pv = expf(sS[j] - m_new);
            sP[j] = pv;
            l_tile = __fadd_rn(l_tile, pv);
        }
        float l_new = __fadd_rn(__fmul_rn(l_sum, alpha), l_tile);
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            for (uint32_t j = 0u; j < t_lim; ++j) {
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                    sV[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 1u, kvh * hd + d0 + dd);
                }
            }
            for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                float acc = __fmul_rn(oh[d0 + dd], alpha);
                for (uint32_t j = 0u; j < t_lim; ++j) acc = __fadd_rn(acc, __fmul_rn(sP[j], sV[j][dd]));
                oh[d0 + dd] = acc;
            }
        }
        m_max = m_new;
        l_sum = l_new;
    }
    float inv_l = (l_sum > 0.0f) ? (1.0f / l_sum) : 0.0f;
    for (uint32_t d = 0u; d < hd; ++d) oh[d] = __fmul_rn(oh[d], inv_l);
#else
    __shared__ float sQ[KONT_CU_FA_BD];
    __shared__ float sK[KONT_CU_FA_BC][KONT_CU_FA_BD];
    __shared__ float sV[KONT_CU_FA_BC][KONT_CU_FA_BD];
    __shared__ float sS[KONT_CU_FA_BC];
    __shared__ float sP[KONT_CU_FA_BC];
    __shared__ float sMeta[4]; /* [0]=alpha, [1]=inv_l, [2]=m_max, [3]=l_sum */
    const uint32_t tid = threadIdx.x; /* 0..31 */

    for (uint32_t d = tid; d < hd; d += 32u) oh[d] = 0.0f;
    if (tid == 0u) { sMeta[2] = -FLT_MAX; sMeta[3] = 0.0f; }
    __syncthreads();

    for (uint32_t t0 = 0u; t0 < kv_len; t0 += KONT_CU_FA_BC) {
        const uint32_t t_lim = (t0 + KONT_CU_FA_BC <= kv_len) ? KONT_CU_FA_BC : (kv_len - t0);
        if (tid < t_lim) sS[tid] = 0.0f;
        __syncthreads();
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            if (tid < d_lim) sQ[tid] = qh[d0 + tid];
            for (uint32_t idx = tid; idx < t_lim * d_lim; idx += 32u) {
                uint32_t j = idx / d_lim, dd = idx % d_lim;
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                sK[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 0u, kvh * hd + d0 + dd);
            }
            __syncthreads();
            if (tid < t_lim) {
                float acc = sS[tid];
                for (uint32_t dd = 0u; dd < d_lim; ++dd) acc = __fadd_rn(acc, __fmul_rn(sQ[dd], sK[tid][dd]));
                sS[tid] = acc;
            }
            __syncthreads();
        }
        if (tid == 0u) {
            for (uint32_t j = 0u; j < t_lim; ++j) sS[j] = __fmul_rn(sS[j], inv_sq);
            float m_tile = sS[0];
            for (uint32_t j = 1u; j < t_lim; ++j) m_tile = fmaxf(m_tile, sS[j]);
            float m_new = (t0 == 0u) ? m_tile : fmaxf(sMeta[2], m_tile);
            float alpha = (t0 == 0u) ? 0.0f : expf(sMeta[2] - m_new);
            float l_tile = 0.0f;
            for (uint32_t j = 0u; j < t_lim; ++j) {
                float pv = expf(sS[j] - m_new);
                sP[j] = pv;
                l_tile = __fadd_rn(l_tile, pv);
            }
            sMeta[0] = alpha;
            sMeta[2] = m_new;
            sMeta[3] = __fadd_rn(__fmul_rn(sMeta[3], alpha), l_tile);
        }
        __syncthreads();
        const float alpha = sMeta[0];
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            for (uint32_t idx = tid; idx < t_lim * d_lim; idx += 32u) {
                uint32_t j = idx / d_lim, dd = idx % d_lim;
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                sV[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 1u, kvh * hd + d0 + dd);
            }
            __syncthreads();
            if (tid < d_lim) {
                float acc = __fmul_rn(oh[d0 + tid], alpha);
                for (uint32_t j = 0u; j < t_lim; ++j) acc = __fadd_rn(acc, __fmul_rn(sP[j], sV[j][tid]));
                oh[d0 + tid] = acc;
            }
            __syncthreads();
        }
    }
    if (tid == 0u) sMeta[1] = (sMeta[3] > 0.0f) ? (1.0f / sMeta[3]) : 0.0f;
    __syncthreads();
    const float inv_l = sMeta[1];
    for (uint32_t d = tid; d < hd; d += 32u) oh[d] = __fmul_rn(oh[d], inv_l);
#endif
}

/* =========================================================================
 * 3. Bounded-SMEM Arbitrary-r_kv Online-Softmax Flash-MLA & DSA Sparse-MLA
 * ========================================================================= */

__device__ __forceinline__ void cu_flash_mla_flush_tile(
    const uint8_t *const tile_sp[KONT_CU_FA_BC],
    uint32_t tile_len,
    bool first_tile,
    const float *q_abs,
    const float *q_pe,
    float *o_lat,
    float inv_sq,
    uint32_t lane,
    uint32_t step,
    float sQ[KONT_CU_FA_BD],
    float sLat[KONT_CU_FA_BC][KONT_CU_FA_BD],
    float sS[KONT_CU_FA_BC],
    float sP[KONT_CU_FA_BC],
    float sMeta[4],
    const kont_cu_mla_params_t &p)
{
    for (uint32_t j = lane; j < tile_len; j += step) sS[j] = 0.0f;
    __syncthreads();

    /* Score Pass 1: absorbed latent dot (chunked by BD=32 over arbitrary r_kv) */
    for (uint32_t r0 = 0u; r0 < p.r_kv; r0 += KONT_CU_FA_BD) {
        const uint32_t r_lim = (r0 + KONT_CU_FA_BD <= p.r_kv) ? KONT_CU_FA_BD : (p.r_kv - r0);
        for (uint32_t dd = lane; dd < r_lim; dd += step) sQ[dd] = q_abs[r0 + dd];
        for (uint32_t idx = lane; idx < tile_len * r_lim; idx += step) {
            uint32_t j = idx / r_lim, dd = idx % r_lim;
            sLat[j][dd] = cu_read_latent_elem(tile_sp[j], p.latent_dim, p.kv_dtype, r0 + dd);
        }
        __syncthreads();
        for (uint32_t j = lane; j < tile_len; j += step) {
            float acc = sS[j];
            for (uint32_t dd = 0u; dd < r_lim; ++dd) acc = __fadd_rn(acc, __fmul_rn(sQ[dd], sLat[j][dd]));
            sS[j] = acc;
        }
        __syncthreads();
    }
    /* Score Pass 2: decoupled RoPE dot (chunked by BD=32 over arbitrary d_rope) */
    for (uint32_t d0 = 0u; d0 < p.d_rope; d0 += KONT_CU_FA_BD) {
        const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= p.d_rope) ? KONT_CU_FA_BD : (p.d_rope - d0);
        for (uint32_t dd = lane; dd < d_lim; dd += step) sQ[dd] = q_pe[d0 + dd];
        for (uint32_t idx = lane; idx < tile_len * d_lim; idx += step) {
            uint32_t j = idx / d_lim, dd = idx % d_lim;
            sLat[j][dd] = cu_read_latent_elem(tile_sp[j], p.latent_dim, p.kv_dtype, p.r_kv + d0 + dd);
        }
        __syncthreads();
        for (uint32_t j = lane; j < tile_len; j += step) {
            float acc = sS[j];
            for (uint32_t dd = 0u; dd < d_lim; ++dd) acc = __fadd_rn(acc, __fmul_rn(sQ[dd], sLat[j][dd]));
            sS[j] = acc;
        }
        __syncthreads();
    }
    /* Blockwise Online Softmax Merge */
    if (lane == 0u) {
        for (uint32_t j = 0u; j < tile_len; ++j) sS[j] = __fmul_rn(sS[j], inv_sq);
        float m_tile = sS[0];
        for (uint32_t j = 1u; j < tile_len; ++j) m_tile = fmaxf(m_tile, sS[j]);
        float m_new = first_tile ? m_tile : fmaxf(sMeta[2], m_tile);
        float alpha = first_tile ? 0.0f : expf(sMeta[2] - m_new);
        float l_tile = 0.0f;
        for (uint32_t j = 0u; j < tile_len; ++j) {
            float pv = expf(sS[j] - m_new);
            sP[j] = pv;
            l_tile = __fadd_rn(l_tile, pv);
        }
        sMeta[0] = alpha;
        sMeta[2] = m_new;
        sMeta[3] = __fadd_rn(__fmul_rn(sMeta[3], alpha), l_tile);
    }
    __syncthreads();
    const float alpha = sMeta[0];
    /* Value Accumulation Pass: latent V == c_KV[0..r_kv-1] chunked by BD=32 */
    for (uint32_t r0 = 0u; r0 < p.r_kv; r0 += KONT_CU_FA_BD) {
        const uint32_t r_lim = (r0 + KONT_CU_FA_BD <= p.r_kv) ? KONT_CU_FA_BD : (p.r_kv - r0);
        for (uint32_t idx = lane; idx < tile_len * r_lim; idx += step) {
            uint32_t j = idx / r_lim, dd = idx % r_lim;
            sLat[j][dd] = cu_read_latent_elem(tile_sp[j], p.latent_dim, p.kv_dtype, r0 + dd);
        }
        __syncthreads();
        for (uint32_t dd = lane; dd < r_lim; dd += step) {
            float acc = __fmul_rn(o_lat[r0 + dd], alpha);
            for (uint32_t j = 0u; j < tile_len; ++j) acc = __fadd_rn(acc, __fmul_rn(sP[j], sLat[j][dd]));
            o_lat[r0 + dd] = acc;
        }
        __syncthreads();
    }
}

__global__ void kont_cu_flash_mla_dsa_0ulp(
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
    const uint32_t h = blockIdx.x, b = blockIdx.y;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    const uint32_t step = 1u;
    const uint32_t lane = 0u;
    float sQ[KONT_CU_FA_BD];
    float sLat[KONT_CU_FA_BC][KONT_CU_FA_BD];
    float sS[KONT_CU_FA_BC];
    float sP[KONT_CU_FA_BC];
    float sMeta[4] = { 0.0f, 0.0f, -FLT_MAX, 0.0f };
    if (h >= p.n_heads || b >= p.B) return;
#else
    const uint32_t tid = threadIdx.x;
    const uint32_t step = 32u;
    const uint32_t lane = tid;
    if (h >= p.n_heads || b >= p.B) return;
    __shared__ float sQ[KONT_CU_FA_BD];
    __shared__ float sLat[KONT_CU_FA_BC][KONT_CU_FA_BD];
    __shared__ float sS[KONT_CU_FA_BC];
    __shared__ float sP[KONT_CU_FA_BC];
    __shared__ float sMeta[4];
    if (tid == 0u) { sMeta[0] = 0.0f; sMeta[1] = 0.0f; sMeta[2] = -FLT_MAX; sMeta[3] = 0.0f; }
    __syncthreads();
#endif
    const uint32_t q_hd = p.d_nope + p.d_rope;
    const size_t hb_idx = (size_t)b * p.n_heads + h;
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
    __syncthreads();

    const uint32_t pos = pos_buf[b];
    const uint32_t n_blocks = (pos / p.tokens_per_block) + 1u;
    const bool sparse = (p.sparse_topk_blocks >= 2u && n_blocks > p.sparse_topk_blocks);
    const float inv_sq = 1.0f / sqrtf((float)q_hd);
    const size_t layer_stride = (size_t)p.tokens_per_block * p.slot_bytes;
    const int32_t *pt_row = page_table + (size_t)b * p.max_blocks_per_seq;
    float   *blk_scores = blk_scores_buf + hb_idx * p.max_blocks_per_seq;
    uint8_t *blk_sel    = blk_sel_buf    + hb_idx * p.max_blocks_per_seq;

    if (sparse) {
        for (uint32_t blk = lane; blk < n_blocks; blk += step) blk_sel[blk] = 0u;
        __syncthreads();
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
        __syncthreads();
    }

    const uint8_t *tile_sp[KONT_CU_FA_BC];
    uint32_t tile_len = 0u;
    bool first_tile = true;

    for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
        if (sparse && !blk_sel[blk]) continue;
        const int32_t bid = pt_row[blk];
        const uint32_t sl_end = (blk + 1u == n_blocks) ? ((pos % p.tokens_per_block) + 1u) : p.tokens_per_block;
        for (uint32_t sl = 0u; sl < sl_end; ++sl) {
            tile_sp[tile_len++] = slab_bytes + (size_t)bid * p.block_bytes +
                                  (size_t)p.layer * layer_stride + (size_t)sl * p.slot_bytes;
            if (tile_len == KONT_CU_FA_BC) {
                cu_flash_mla_flush_tile(tile_sp, tile_len, first_tile, q_abs, q_pe, o_lat,
                                        inv_sq, lane, step, sQ, sLat, sS, sP, sMeta, p);
                tile_len = 0u;
                first_tile = false;
            }
        }
    }
    if (tile_len > 0u) {
        cu_flash_mla_flush_tile(tile_sp, tile_len, first_tile, q_abs, q_pe, o_lat,
                                inv_sq, lane, step, sQ, sLat, sS, sP, sMeta, p);
    }

    if (lane == 0u) sMeta[1] = (sMeta[3] > 0.0f) ? (1.0f / sMeta[3]) : 0.0f;
    __syncthreads();
    const float inv_l = sMeta[1];
    for (uint32_t r = lane; r < p.r_kv; r += step) o_lat[r] = __fmul_rn(o_lat[r], inv_l);
    __syncthreads();

    float *oh = out_buf + (size_t)b * p.H + (size_t)h * p.d_v;
    for (uint32_t d = 0u; d < p.d_v; ++d) {
        float acc = cu_mla_dot_wt_row_0ulp(o_lat, W_uv, h * p.d_v + d, p.r_kv, p.dt_uv, p.q4_off_uv, lane);
        if (lane == 0u) oh[d] = acc;
    }
}

/* =========================================================================
 * 4. Stream-Bound Host/Device Launchers for Flash-GQA & Flash-MLA
 * ========================================================================= */

static void cu_launch_flash_gqa_0ulp(cudaStream_t stream,
                                     const float *Q, const uint8_t *slab,
                                     const int32_t *page_table, const uint32_t *positions,
                                     float *out_buf, uint32_t B, uint32_t H, uint32_t KV,
                                     uint32_t n_heads, uint32_t n_kv_heads, uint32_t hd,
                                     uint32_t layer, uint32_t tpb, uint32_t block_bytes,
                                     uint32_t slot_bytes, uint32_t max_blks, uint32_t kv_dt) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t h = 0u; h < n_heads; ++h) {
            blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_flash_gqa_0ulp(Q, slab, page_table, positions, out_buf,
                                   B, H, KV, n_heads, n_kv_heads, hd,
                                   layer, tpb, block_bytes, slot_bytes, max_blks, kv_dt);
        }
    }
#else
    kont_cu_flash_gqa_0ulp<<<dim3(n_heads, B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
        Q, slab, page_table, positions, out_buf,
        B, H, KV, n_heads, n_kv_heads, hd,
        layer, tpb, block_bytes, slot_bytes, max_blks, kv_dt);
#endif
}

static void cu_launch_flash_mla_dsa_0ulp(cudaStream_t stream,
                                         const float *Q_buf, const uint8_t *W_uk, const uint8_t *W_uv,
                                         const uint32_t *pos_buf, const int32_t *page_table,
                                         const uint8_t *slab_bytes, float *out_buf,
                                         float *qabs_buf, float *olat_buf,
                                         float *blk_scores_buf, uint8_t *blk_sel_buf,
                                         kont_cu_mla_params_t p) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < p.B; ++b) {
        for (uint32_t h = 0u; h < p.n_heads; ++h) {
            blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_flash_mla_dsa_0ulp(Q_buf, W_uk, W_uv, pos_buf, page_table, slab_bytes,
                                       out_buf, qabs_buf, olat_buf, blk_scores_buf, blk_sel_buf, p);
        }
    }
#else
    kont_cu_flash_mla_dsa_0ulp<<<dim3(p.n_heads, p.B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
        Q_buf, W_uk, W_uv, pos_buf, page_table, slab_bytes,
        out_buf, qabs_buf, olat_buf, blk_scores_buf, blk_sel_buf, p);
#endif
}

static void cu_launch_gqa_rope_scatter_0ulp(
    cudaStream_t stream, float *Q, float *K, float *V, uint8_t *slab,
    const int32_t *page_table, const uint32_t *positions,
    const float *bq, const float *bk, const float *bv,
    const float *q_norm, const float *k_norm,
    uint32_t B, uint32_t H, uint32_t KV, uint32_t n_heads, uint32_t n_kv_heads, uint32_t hd,
    uint32_t layer, uint32_t tpb, uint32_t block_bytes, uint32_t slot_bytes, uint32_t max_blks,
    uint32_t kv_dt, uint32_t has_bias, uint32_t has_qk_norm,
    uint32_t rope_neox, float rope_theta, float rms_eps) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_gqa_rope_scatter_0ulp(Q, K, V, slab, page_table, positions, bq, bk, bv, q_norm, k_norm,
                                      B, H, KV, n_heads, n_kv_heads, hd, layer, tpb, block_bytes, slot_bytes,
                                      max_blks, kv_dt, has_bias, has_qk_norm, rope_neox, rope_theta, rms_eps);
    }
#else
    kont_cu_gqa_rope_scatter_0ulp<<<dim3(B, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(
        Q, K, V, slab, page_table, positions, bq, bk, bv, q_norm, k_norm,
        B, H, KV, n_heads, n_kv_heads, hd, layer, tpb, block_bytes, slot_bytes,
        max_blks, kv_dt, has_bias, has_qk_norm, rope_neox, rope_theta, rms_eps);
#endif
}

static void cu_launch_swiglu_0ulp(cudaStream_t stream, float *HB, const float *HB2, uint32_t n) {
    if (n == 0u) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    kont_cu_swiglu_row_0ulp(HB, HB2, n);
#else
    uint32_t gx = (n + KONT_CU_CORE_TG - 1u) / KONT_CU_CORE_TG;
    kont_cu_swiglu_row_0ulp<<<dim3(gx, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(HB, HB2, n);
#endif
}

static void cu_launch_residual_add_0ulp(cudaStream_t stream, float *X, const float *Y, uint32_t n) {
    if (n == 0u) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    kont_cu_residual_add_row_0ulp(X, Y, n);
#else
    uint32_t gx = (n + KONT_CU_CORE_TG - 1u) / KONT_CU_CORE_TG;
    kont_cu_residual_add_row_0ulp<<<dim3(gx, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(X, Y, n);
#endif
}

#define KONT_CU_GQA_SPLITS 8u

/* 2-Pass Split-8 Flash-Decoding GQA (Pass 1: disjoint KV range per split `s in 0..7`).
 * Preserves bounded SMEM (4,368 B <= 48 KiB) for arbitrary head_dim (including hd=320),
 * supports F32/F16/Q8_0 paged COW slabs, and is 100% B=1 == B=N batch-invariant. */
__global__ void kont_cu_flash_gqa_split8_0ulp(const float *__restrict__ Q, const uint8_t *__restrict__ slab,
                                              const int32_t *__restrict__ page_table,
                                              const uint32_t *__restrict__ positions,
                                              float *__restrict__ split_O,
                                              float *__restrict__ split_MS,
                                              uint32_t B, uint32_t H, uint32_t KV,
                                              uint32_t n_heads, uint32_t n_kv_heads, uint32_t hd,
                                              uint32_t layer, uint32_t tpb, uint32_t block_bytes,
                                              uint32_t slot_bytes, uint32_t max_blks, uint32_t kv_dt) {
    const uint32_t h = blockIdx.x, b = blockIdx.y, s = blockIdx.z;
    if (h >= n_heads || b >= B || s >= KONT_CU_GQA_SPLITS) return;
    const uint32_t kvh = h / (n_heads / n_kv_heads);
    const uint32_t kv_len = positions[b] + 1u;
    const uint32_t chunk = (kv_len + KONT_CU_GQA_SPLITS - 1u) / KONT_CU_GQA_SPLITS;
    const uint32_t t_start = s * chunk;
    const uint32_t t_end = (t_start + chunk < kv_len) ? (t_start + chunk) : kv_len;
    const size_t slot_idx = ((size_t)b * n_heads + h) * KONT_CU_GQA_SPLITS + s;
    float *so = split_O + slot_idx * hd;
    float *sms = split_MS + slot_idx * 2u;
    if (t_start >= t_end) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
        for (uint32_t d = 0u; d < hd; ++d) so[d] = 0.0f;
        sms[0] = -FLT_MAX; sms[1] = 0.0f;
#else
        for (uint32_t d = threadIdx.x; d < hd; d += 32u) so[d] = 0.0f;
        if (threadIdx.x == 0u) { sms[0] = -FLT_MAX; sms[1] = 0.0f; }
#endif
        return;
    }
    const float *qh = Q + (size_t)b * H + (size_t)h * hd;
    const float inv_sq = 1.0f / sqrtf((float)hd);
    const size_t layer_stride = (size_t)tpb * slot_bytes;
    const int32_t *pt = page_table + (size_t)b * max_blks;

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sQ[KONT_CU_FA_BD];
    float sK[KONT_CU_FA_BC][KONT_CU_FA_BD];
    float sV[KONT_CU_FA_BC][KONT_CU_FA_BD];
    float sS[KONT_CU_FA_BC];
    float sP[KONT_CU_FA_BC];
    for (uint32_t d = 0u; d < hd; ++d) so[d] = 0.0f;
    float m_max = -FLT_MAX, l_sum = 0.0f;

    for (uint32_t t0 = t_start; t0 < t_end; t0 += KONT_CU_FA_BC) {
        const uint32_t t_lim = (t0 + KONT_CU_FA_BC <= t_end) ? KONT_CU_FA_BC : (t_end - t0);
        for (uint32_t j = 0u; j < t_lim; ++j) sS[j] = 0.0f;
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            for (uint32_t dd = 0u; dd < d_lim; ++dd) sQ[dd] = qh[d0 + dd];
            for (uint32_t j = 0u; j < t_lim; ++j) {
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                    sK[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 0u, kvh * hd + d0 + dd);
                }
            }
            for (uint32_t j = 0u; j < t_lim; ++j) {
                float acc = sS[j];
                for (uint32_t dd = 0u; dd < d_lim; ++dd) acc = __fadd_rn(acc, __fmul_rn(sQ[dd], sK[j][dd]));
                sS[j] = acc;
            }
        }
        for (uint32_t j = 0u; j < t_lim; ++j) sS[j] = __fmul_rn(sS[j], inv_sq);
        float m_tile = sS[0];
        for (uint32_t j = 1u; j < t_lim; ++j) m_tile = fmaxf(m_tile, sS[j]);
        float m_new = (t0 == t_start) ? m_tile : fmaxf(m_max, m_tile);
        float alpha = (t0 == t_start) ? 0.0f : expf(m_max - m_new);
        float l_tile = 0.0f;
        for (uint32_t j = 0u; j < t_lim; ++j) {
            float pv = expf(sS[j] - m_new);
            sP[j] = pv;
            l_tile = __fadd_rn(l_tile, pv);
        }
        float l_new = __fadd_rn(__fmul_rn(l_sum, alpha), l_tile);
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            for (uint32_t j = 0u; j < t_lim; ++j) {
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                    sV[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 1u, kvh * hd + d0 + dd);
                }
            }
            for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                float acc = __fmul_rn(so[d0 + dd], alpha);
                for (uint32_t j = 0u; j < t_lim; ++j) acc = __fadd_rn(acc, __fmul_rn(sP[j], sV[j][dd]));
                so[d0 + dd] = acc;
            }
        }
        m_max = m_new;
        l_sum = l_new;
    }
    sms[0] = m_max;
    sms[1] = l_sum;
#else
    __shared__ float sQ[KONT_CU_FA_BD];
    __shared__ float sK[KONT_CU_FA_BC][KONT_CU_FA_BD];
    __shared__ float sV[KONT_CU_FA_BC][KONT_CU_FA_BD];
    __shared__ float sS[KONT_CU_FA_BC];
    __shared__ float sP[KONT_CU_FA_BC];
    __shared__ float sMeta[4];
    const uint32_t tid = threadIdx.x;
    for (uint32_t d = tid; d < hd; d += 32u) so[d] = 0.0f;
    if (tid == 0u) { sMeta[2] = -FLT_MAX; sMeta[3] = 0.0f; }
    __syncthreads();

    for (uint32_t t0 = t_start; t0 < t_end; t0 += KONT_CU_FA_BC) {
        const uint32_t t_lim = (t0 + KONT_CU_FA_BC <= t_end) ? KONT_CU_FA_BC : (t_end - t0);
        if (tid < t_lim) sS[tid] = 0.0f;
        __syncthreads();
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            if (tid < d_lim) sQ[tid] = qh[d0 + tid];
            for (uint32_t idx = tid; idx < t_lim * d_lim; idx += 32u) {
                uint32_t j = idx / d_lim, dd = idx % d_lim;
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                sK[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 0u, kvh * hd + d0 + dd);
            }
            __syncthreads();
            if (tid < t_lim) {
                float acc = sS[tid];
                for (uint32_t dd = 0u; dd < d_lim; ++dd) acc = __fadd_rn(acc, __fmul_rn(sQ[dd], sK[tid][dd]));
                sS[tid] = acc;
            }
            __syncthreads();
        }
        if (tid == 0u) {
            for (uint32_t j = 0u; j < t_lim; ++j) sS[j] = __fmul_rn(sS[j], inv_sq);
            float m_tile = sS[0];
            for (uint32_t j = 1u; j < t_lim; ++j) m_tile = fmaxf(m_tile, sS[j]);
            float m_new = (t0 == t_start) ? m_tile : fmaxf(sMeta[2], m_tile);
            float alpha = (t0 == t_start) ? 0.0f : expf(sMeta[2] - m_new);
            float l_tile = 0.0f;
            for (uint32_t j = 0u; j < t_lim; ++j) {
                float pv = expf(sS[j] - m_new);
                sP[j] = pv;
                l_tile = __fadd_rn(l_tile, pv);
            }
            sMeta[0] = alpha; sMeta[2] = m_new;
            sMeta[3] = __fadd_rn(__fmul_rn(sMeta[3], alpha), l_tile);
        }
        __syncthreads();
        const float alpha = sMeta[0];
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            for (uint32_t idx = tid; idx < t_lim * d_lim; idx += 32u) {
                uint32_t j = idx / d_lim, dd = idx % d_lim;
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                sV[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 1u, kvh * hd + d0 + dd);
            }
            __syncthreads();
            if (tid < d_lim) {
                float acc = __fmul_rn(so[d0 + tid], alpha);
                for (uint32_t j = 0u; j < t_lim; ++j) acc = __fadd_rn(acc, __fmul_rn(sP[j], sV[j][tid]));
                so[d0 + tid] = acc;
            }
            __syncthreads();
        }
    }
    if (tid == 0u) { sms[0] = sMeta[2]; sms[1] = sMeta[3]; }
#endif
}

/* Pass 2: Canonical deterministic order `s = 0..7` log-sum-exp combine. */
__global__ void kont_cu_flash_gqa_merge_0ulp(const float *__restrict__ split_O,
                                             const float *__restrict__ split_MS,
                                             float *__restrict__ out_buf,
                                             uint32_t B, uint32_t H, uint32_t n_heads, uint32_t hd) {
    const uint32_t h = blockIdx.x, b = blockIdx.y;
    if (h >= n_heads || b >= B) return;
    const size_t base_s = ((size_t)b * n_heads + h) * KONT_CU_GQA_SPLITS;
    float *oh = out_buf + (size_t)b * H + (size_t)h * hd;
    float g_max = -FLT_MAX;
    for (uint32_t s = 0u; s < KONT_CU_GQA_SPLITS; ++s) {
        float ls = split_MS[(base_s + s) * 2u + 1u];
        float ms = split_MS[(base_s + s) * 2u + 0u];
        if (ls > 0.0f && ms > g_max) g_max = ms;
    }
    float g_sum = 0.0f;
    float sc[KONT_CU_GQA_SPLITS];
    for (uint32_t s = 0u; s < KONT_CU_GQA_SPLITS; ++s) {
        float ls = split_MS[(base_s + s) * 2u + 1u];
        float ms = split_MS[(base_s + s) * 2u + 0u];
        if (ls > 0.0f) {
            sc[s] = expf(ms - g_max);
            g_sum = __fadd_rn(g_sum, __fmul_rn(ls, sc[s]));
        } else {
            sc[s] = 0.0f;
        }
    }
    const float inv_l = (g_sum > 0.0f) ? (1.0f / g_sum) : 0.0f;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    for (uint32_t d = 0u; d < hd; ++d) {
        float acc = 0.0f;
        for (uint32_t s = 0u; s < KONT_CU_GQA_SPLITS; ++s) {
            if (sc[s] > 0.0f) {
                acc = __fadd_rn(acc, __fmul_rn(split_O[(base_s + s) * hd + d], sc[s]));
            }
        }
        oh[d] = __fmul_rn(acc, inv_l);
    }
#else
    for (uint32_t d = threadIdx.x; d < hd; d += 32u) {
        float acc = 0.0f;
        for (uint32_t s = 0u; s < KONT_CU_GQA_SPLITS; ++s) {
            if (sc[s] > 0.0f) {
                acc = __fadd_rn(acc, __fmul_rn(split_O[(base_s + s) * hd + d], sc[s]));
            }
        }
        oh[d] = __fmul_rn(acc, inv_l);
    }
#endif
}

static void cu_launch_flash_gqa_split8_0ulp(cudaStream_t stream,
                                            const float *Q, const uint8_t *slab,
                                            const int32_t *page_table, const uint32_t *positions,
                                            float *split_O, float *split_MS, float *out_buf,
                                            uint32_t B, uint32_t H, uint32_t KV,
                                            uint32_t n_heads, uint32_t n_kv_heads, uint32_t hd,
                                            uint32_t layer, uint32_t tpb, uint32_t block_bytes,
                                            uint32_t slot_bytes, uint32_t max_blks, uint32_t kv_dt) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t h = 0u; h < n_heads; ++h) {
            for (uint32_t s = 0u; s < KONT_CU_GQA_SPLITS; ++s) {
                blockIdx = dim3(h, b, s); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_flash_gqa_split8_0ulp(Q, slab, page_table, positions, split_O, split_MS,
                                              B, H, KV, n_heads, n_kv_heads, hd,
                                              layer, tpb, block_bytes, slot_bytes, max_blks, kv_dt);
            }
            blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_flash_gqa_merge_0ulp(split_O, split_MS, out_buf, B, H, n_heads, hd);
        }
    }
#else
    kont_cu_flash_gqa_split8_0ulp<<<dim3(n_heads, B, KONT_CU_GQA_SPLITS), dim3(32u, 1u, 1u), 0, stream>>>(
        Q, slab, page_table, positions, split_O, split_MS,
        B, H, KV, n_heads, n_kv_heads, hd,
        layer, tpb, block_bytes, slot_bytes, max_blks, kv_dt);
    kont_cu_flash_gqa_merge_0ulp<<<dim3(n_heads, B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
        split_O, split_MS, out_buf, B, H, n_heads, hd);
#endif
}

#endif /* KONT_CUDA_FLASH_ATTN_CUH */
