/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA 2-Pass Split-8 Bounded-SMEM Flash-Decoding GQA
 * (`csrc/backends/cuda/cuda_flash_gqa_split8.cuh`):
 *   Extracted from `cuda_flash_attn.cuh` to keep every CUDA header cleanly
 *   modular and well below the 1,000-line structural ceiling.
 *   Preserves bounded SMEM (4,368 B <= 48 KiB) for arbitrary `head_dim`
 *   (including `hd=320`), supports F32/F16/Q8_0 paged COW slabs, and is
 *   100% `B=1 == B=N` batch-invariant.
 */

#ifndef KONT_CUDA_FLASH_GQA_SPLIT8_CUH
#define KONT_CUDA_FLASH_GQA_SPLIT8_CUH

#define KONT_CU_GQA_SPLITS 8u

/* 2-Pass Split-8 Flash-Decoding GQA (Pass 1: disjoint KV range per split `s in 0..7`). */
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

#endif /* KONT_CUDA_FLASH_GQA_SPLIT8_CUH */
