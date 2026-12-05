/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Bounded-SMEM Lineage-Batched Shared-Prefix Flash-GQA (`cow4` & `cow8`)
 * (`csrc/backends/cuda/cuda_lineage_gqa.cuh`):
 *   Clusters scrambled multi-repo agent batches into pure-lineage 4-row or 8-row
 *   CTAs using `kont_lineage_build_plan_flat`, loading every shared COW prefix KV
 *   block (`0 .. sh_blks - 1`) ONCE per CTA into constant bounded SMEM and
 *   broadcasting across all sibling rows before finishing each row's private suffix.
 *
 * Constant Shared-Memory Geometry (independent of head_dim & seq_len):
 *   - `cow4` (`ROWS_PER_CTA = 4`): sK[16][32] + sV[16][32] + sQ[4][32] + sS[4][16] +
 *       sP[4][16] + sMeta[4][4] = (512 + 512 + 128 + 64 + 64 + 16) * 4 B = 5,184 B <= 48 KiB.
 *   - `cow8` (`ROWS_PER_CTA = 8`): sK[16][32] + sV[16][32] + sQ[8][32] + sS[8][16] +
 *       sP[8][16] + sMeta[8][4] = (512 + 512 + 256 + 128 + 128 + 32) * 4 B = 6,272 B <= 48 KiB.
 *   - Executes exact ascending `(t0, d0, j, dd)` `__fadd_rn` / `__fmul_rn` order ->
 *     literal `Audit0ULP memcmp == 0` vs `kont_cu_flash_gqa_0ulp` & `B=1` across
 *     `{F32, F16, Q8_0}` KV slabs and arbitrary `head_dim` (`64, 128, 320`).
 */

#ifndef KONT_CUDA_LINEAGE_GQA_CUH
#define KONT_CUDA_LINEAGE_GQA_CUH

#include "cuda_flash_attn.cuh"

#define KONT_CU_LIN_GQA_SMEM_BYTES(R) \
    ((2u * KONT_CU_FA_BC * KONT_CU_FA_BD + (R) * (KONT_CU_FA_BD + 2u * KONT_CU_FA_BC + 4u)) * 4u)

template <uint32_t ROWS_PER_CTA>
__global__ void kont_cu_flash_gqa_lineage_cow_0ulp(
    const float *__restrict__ Q,
    const uint8_t *__restrict__ slab,
    const int32_t *__restrict__ page_table,
    const uint32_t *__restrict__ positions,
    const uint32_t *__restrict__ lineage_rows,
    const uint32_t *__restrict__ tg_shared_blks,
    float *__restrict__ out_buf,
    uint32_t B, uint32_t n_groups, uint32_t H, uint32_t KV,
    uint32_t n_heads, uint32_t n_kv_heads, uint32_t hd,
    uint32_t layer, uint32_t tpb, uint32_t block_bytes,
    uint32_t slot_bytes, uint32_t max_blks, uint32_t kv_dt) {
    const uint32_t h = blockIdx.x;
    const uint32_t g = blockIdx.y;
    if (h >= n_heads || g >= n_groups) return;
    const uint32_t kvh = h / (n_heads / n_kv_heads);
    const float inv_sq = 1.0f / sqrtf((float)hd);
    const size_t layer_stride = (size_t)tpb * slot_bytes;
    const uint32_t base = g * ROWS_PER_CTA;
    const uint32_t sh_blks = tg_shared_blks[g];
    const uint32_t sh_toks = sh_blks * tpb;
    const uint32_t rep_b = lineage_rows[base];
    if (rep_b >= B) return;
    const int32_t *rep_pt = page_table + (size_t)rep_b * max_blks;

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sK[KONT_CU_FA_BC][KONT_CU_FA_BD];
    float sV[KONT_CU_FA_BC][KONT_CU_FA_BD];
    float sQ[ROWS_PER_CTA][KONT_CU_FA_BD];
    float sS[ROWS_PER_CTA][KONT_CU_FA_BC];
    float sP[ROWS_PER_CTA][KONT_CU_FA_BC];
    float m_max[ROWS_PER_CTA];
    float l_sum[ROWS_PER_CTA];
    uint32_t row_b[ROWS_PER_CTA];
    uint32_t row_len[ROWS_PER_CTA];
    uint32_t active_cnt = 0u;

    for (uint32_t w = 0u; w < ROWS_PER_CTA; ++w) {
        uint32_t rb = lineage_rows[base + w];
        row_b[w] = rb;
        m_max[w] = -FLT_MAX;
        l_sum[w] = 0.0f;
        if (rb < B) {
            active_cnt++;
            row_len[w] = positions[rb] + 1u;
            float *oh = out_buf + (size_t)rb * H + (size_t)h * hd;
            for (uint32_t d = 0u; d < hd; ++d) oh[d] = 0.0f;
        } else {
            row_len[w] = 0u;
        }
    }

    /* Pass 1: Shared COW Prefix (`0 .. sh_toks - 1`) — load each KV tile ONCE per CTA! */
    for (uint32_t t0 = 0u; t0 < sh_toks; t0 += KONT_CU_FA_BC) {
        for (uint32_t w = 0u; w < active_cnt; ++w) {
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) sS[w][j] = 0.0f;
        }
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)rep_pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                    sK[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 0u, kvh * hd + d0 + dd);
                }
            }
            for (uint32_t w = 0u; w < active_cnt; ++w) {
                const float *qh = Q + (size_t)row_b[w] * H + (size_t)h * hd;
                for (uint32_t dd = 0u; dd < d_lim; ++dd) sQ[w][dd] = qh[d0 + dd];
                for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                    float acc = sS[w][j];
                    for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                        acc = __fadd_rn(acc, __fmul_rn(sQ[w][dd], sK[j][dd]));
                    }
                    sS[w][j] = acc;
                }
            }
        }
        float alphas[ROWS_PER_CTA];
        for (uint32_t w = 0u; w < active_cnt; ++w) {
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) sS[w][j] = __fmul_rn(sS[w][j], inv_sq);
            float mt = sS[w][0];
            for (uint32_t j = 1u; j < KONT_CU_FA_BC; ++j) mt = fmaxf(mt, sS[w][j]);
            float m_new = (t0 == 0u) ? mt : fmaxf(m_max[w], mt);
            float alpha = (t0 == 0u) ? 0.0f : expf(m_max[w] - m_new);
            float lt = 0.0f;
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                float pv = expf(sS[w][j] - m_new);
                sP[w][j] = pv;
                lt = __fadd_rn(lt, pv);
            }
            l_sum[w] = __fadd_rn(__fmul_rn(l_sum[w], alpha), lt);
            m_max[w] = m_new;
            alphas[w] = alpha;
        }
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)rep_pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                    sV[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 1u, kvh * hd + d0 + dd);
                }
            }
            for (uint32_t w = 0u; w < active_cnt; ++w) {
                float *oh = out_buf + (size_t)row_b[w] * H + (size_t)h * hd;
                for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                    float acc = __fmul_rn(oh[d0 + dd], alphas[w]);
                    for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                        acc = __fadd_rn(acc, __fmul_rn(sP[w][j], sV[j][dd]));
                    }
                    oh[d0 + dd] = acc;
                }
            }
        }
    }

    /* Pass 2: Private Suffix (`sh_toks .. row_len[w] - 1`) & Final Normalization per row. */
    for (uint32_t w = 0u; w < active_cnt; ++w) {
        const uint32_t rb = row_b[w];
        const uint32_t kv_len = row_len[w];
        const float *qh = Q + (size_t)rb * H + (size_t)h * hd;
        float *oh = out_buf + (size_t)rb * H + (size_t)h * hd;
        const int32_t *pt = page_table + (size_t)rb * max_blks;
        for (uint32_t t0 = sh_toks; t0 < kv_len; t0 += KONT_CU_FA_BC) {
            const uint32_t t_lim = (t0 + KONT_CU_FA_BC <= kv_len) ? KONT_CU_FA_BC : (kv_len - t0);
            for (uint32_t j = 0u; j < t_lim; ++j) sS[w][j] = 0.0f;
            for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
                const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
                for (uint32_t dd = 0u; dd < d_lim; ++dd) sQ[w][dd] = qh[d0 + dd];
                for (uint32_t j = 0u; j < t_lim; ++j) {
                    uint32_t t = t0 + j;
                    const uint8_t *sp = slab + (size_t)pt[t / tpb] * block_bytes +
                                        (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                    for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                        sK[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 0u, kvh * hd + d0 + dd);
                    }
                }
                for (uint32_t j = 0u; j < t_lim; ++j) {
                    float acc = sS[w][j];
                    for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                        acc = __fadd_rn(acc, __fmul_rn(sQ[w][dd], sK[j][dd]));
                    }
                    sS[w][j] = acc;
                }
            }
            for (uint32_t j = 0u; j < t_lim; ++j) sS[w][j] = __fmul_rn(sS[w][j], inv_sq);
            float mt = sS[w][0];
            for (uint32_t j = 1u; j < t_lim; ++j) mt = fmaxf(mt, sS[w][j]);
            float m_new = (t0 == 0u) ? mt : fmaxf(m_max[w], mt);
            float alpha = (t0 == 0u) ? 0.0f : expf(m_max[w] - m_new);
            float lt = 0.0f;
            for (uint32_t j = 0u; j < t_lim; ++j) {
                float pv = expf(sS[w][j] - m_new);
                sP[w][j] = pv;
                lt = __fadd_rn(lt, pv);
            }
            l_sum[w] = __fadd_rn(__fmul_rn(l_sum[w], alpha), lt);
            m_max[w] = m_new;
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
                    for (uint32_t j = 0u; j < t_lim; ++j) {
                        acc = __fadd_rn(acc, __fmul_rn(sP[w][j], sV[j][dd]));
                    }
                    oh[d0 + dd] = acc;
                }
            }
        }
        float inv_l = (l_sum[w] > 0.0f) ? (1.0f / l_sum[w]) : 0.0f;
        for (uint32_t d = 0u; d < hd; ++d) oh[d] = __fmul_rn(oh[d], inv_l);
    }
#else
    __shared__ float sK[KONT_CU_FA_BC][KONT_CU_FA_BD];
    __shared__ float sV[KONT_CU_FA_BC][KONT_CU_FA_BD];
    __shared__ float sQ[ROWS_PER_CTA][KONT_CU_FA_BD];
    __shared__ float sS[ROWS_PER_CTA][KONT_CU_FA_BC];
    __shared__ float sP[ROWS_PER_CTA][KONT_CU_FA_BC];
    __shared__ float sMeta[ROWS_PER_CTA][4]; /* [0]=alpha, [1]=inv_l, [2]=m_max, [3]=l_sum */

    const uint32_t tid  = threadIdx.x;
    const uint32_t w    = tid >> 5u;
    const uint32_t lane = tid & 31u;
    const uint32_t NT   = ROWS_PER_CTA * 32u;
    const uint32_t rb   = lineage_rows[base + w];
    const int valid_w   = (rb < B) ? 1 : 0;
    const uint32_t kv_len = valid_w ? (positions[rb] + 1u) : 0u;
    const float *qh = valid_w ? (Q + (size_t)rb * H + (size_t)h * hd) : NULL;
    float *oh = valid_w ? (out_buf + (size_t)rb * H + (size_t)h * hd) : NULL;

    if (valid_w) {
        for (uint32_t d = lane; d < hd; d += 32u) oh[d] = 0.0f;
    }
    if (lane == 0u) {
        sMeta[w][0] = 0.0f; sMeta[w][1] = 0.0f; sMeta[w][2] = -FLT_MAX; sMeta[w][3] = 0.0f;
    }
    __syncthreads();

    /* Pass 1: Shared COW Prefix loaded ONCE cooperatively across all `ROWS_PER_CTA` warps. */
    for (uint32_t t0 = 0u; t0 < sh_toks; t0 += KONT_CU_FA_BC) {
        if (valid_w && lane < KONT_CU_FA_BC) sS[w][lane] = 0.0f;
        __syncthreads();
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            if (valid_w && lane < d_lim) sQ[w][lane] = qh[d0 + lane];
            for (uint32_t idx = tid; idx < KONT_CU_FA_BC * d_lim; idx += NT) {
                uint32_t j = idx / d_lim, dd = idx % d_lim;
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)rep_pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                sK[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 0u, kvh * hd + d0 + dd);
            }
            __syncthreads();
            if (valid_w && lane < KONT_CU_FA_BC) {
                float acc = sS[w][lane];
                for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                    acc = __fadd_rn(acc, __fmul_rn(sQ[w][dd], sK[lane][dd]));
                }
                sS[w][lane] = acc;
            }
            __syncthreads();
        }
        if (valid_w && lane == 0u) {
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) sS[w][j] = __fmul_rn(sS[w][j], inv_sq);
            float mt = sS[w][0];
            for (uint32_t j = 1u; j < KONT_CU_FA_BC; ++j) mt = fmaxf(mt, sS[w][j]);
            float m_new = (t0 == 0u) ? mt : fmaxf(sMeta[w][2], mt);
            float alpha = (t0 == 0u) ? 0.0f : expf(sMeta[w][2] - m_new);
            float lt = 0.0f;
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                float pv = expf(sS[w][j] - m_new);
                sP[w][j] = pv;
                lt = __fadd_rn(lt, pv);
            }
            sMeta[w][0] = alpha;
            sMeta[w][2] = m_new;
            sMeta[w][3] = __fadd_rn(__fmul_rn(sMeta[w][3], alpha), lt);
        }
        __syncthreads();
        for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
            for (uint32_t idx = tid; idx < KONT_CU_FA_BC * d_lim; idx += NT) {
                uint32_t j = idx / d_lim, dd = idx % d_lim;
                uint32_t t = t0 + j;
                const uint8_t *sp = slab + (size_t)rep_pt[t / tpb] * block_bytes +
                                    (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                sV[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 1u, kvh * hd + d0 + dd);
            }
            __syncthreads();
            if (valid_w && lane < d_lim) {
                float acc = __fmul_rn(oh[d0 + lane], sMeta[w][0]);
                for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                    acc = __fadd_rn(acc, __fmul_rn(sP[w][j], sV[j][lane]));
                }
                oh[d0 + lane] = acc;
            }
            __syncthreads();
        }
    }

    /* Pass 2: Private Suffix per active row (warp-local, reusing sK/sV sequentially per owner). */
    for (uint32_t ow = 0u; ow < ROWS_PER_CTA; ++ow) {
        const uint32_t ob = lineage_rows[base + ow];
        if (ob >= B) continue;
        const uint32_t olen = positions[ob] + 1u;
        const float *oq = Q + (size_t)ob * H + (size_t)h * hd;
        float *oo = out_buf + (size_t)ob * H + (size_t)h * hd;
        const int32_t *opt = page_table + (size_t)ob * max_blks;
        for (uint32_t t0 = sh_toks; t0 < olen; t0 += KONT_CU_FA_BC) {
            const uint32_t t_lim = (t0 + KONT_CU_FA_BC <= olen) ? KONT_CU_FA_BC : (olen - t0);
            if (tid < t_lim) sS[ow][tid] = 0.0f;
            __syncthreads();
            for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
                const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
                if (tid < d_lim) sQ[ow][tid] = oq[d0 + tid];
                for (uint32_t idx = tid; idx < t_lim * d_lim; idx += NT) {
                    uint32_t j = idx / d_lim, dd = idx % d_lim;
                    uint32_t t = t0 + j;
                    const uint8_t *sp = slab + (size_t)opt[t / tpb] * block_bytes +
                                        (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                    sK[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 0u, kvh * hd + d0 + dd);
                }
                __syncthreads();
                if (tid < t_lim) {
                    float acc = sS[ow][tid];
                    for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                        acc = __fadd_rn(acc, __fmul_rn(sQ[ow][dd], sK[tid][dd]));
                    }
                    sS[ow][tid] = acc;
                }
                __syncthreads();
            }
            if (tid == 0u) {
                for (uint32_t j = 0u; j < t_lim; ++j) sS[ow][j] = __fmul_rn(sS[ow][j], inv_sq);
                float mt = sS[ow][0];
                for (uint32_t j = 1u; j < t_lim; ++j) mt = fmaxf(mt, sS[ow][j]);
                float m_new = (t0 == 0u) ? mt : fmaxf(sMeta[ow][2], mt);
                float alpha = (t0 == 0u) ? 0.0f : expf(sMeta[ow][2] - m_new);
                float lt = 0.0f;
                for (uint32_t j = 0u; j < t_lim; ++j) {
                    float pv = expf(sS[ow][j] - m_new);
                    sP[ow][j] = pv;
                    lt = __fadd_rn(lt, pv);
                }
                sMeta[ow][0] = alpha;
                sMeta[ow][2] = m_new;
                sMeta[ow][3] = __fadd_rn(__fmul_rn(sMeta[ow][3], alpha), lt);
            }
            __syncthreads();
            for (uint32_t d0 = 0u; d0 < hd; d0 += KONT_CU_FA_BD) {
                const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= hd) ? KONT_CU_FA_BD : (hd - d0);
                for (uint32_t idx = tid; idx < t_lim * d_lim; idx += NT) {
                    uint32_t j = idx / d_lim, dd = idx % d_lim;
                    uint32_t t = t0 + j;
                    const uint8_t *sp = slab + (size_t)opt[t / tpb] * block_bytes +
                                        (size_t)layer * layer_stride + (size_t)(t % tpb) * slot_bytes;
                    sV[j][dd] = cu_read_gqa_kv_elem(sp, KV, kv_dt, 1u, kvh * hd + d0 + dd);
                }
                __syncthreads();
                if (tid < d_lim) {
                    float acc = __fmul_rn(oo[d0 + tid], sMeta[ow][0]);
                    for (uint32_t j = 0u; j < t_lim; ++j) {
                        acc = __fadd_rn(acc, __fmul_rn(sP[ow][j], sV[j][tid]));
                    }
                    oo[d0 + tid] = acc;
                }
                __syncthreads();
            }
        }
    }

    if (valid_w) {
        float inv_l = (sMeta[w][3] > 0.0f) ? (1.0f / sMeta[w][3]) : 0.0f;
        for (uint32_t d = lane; d < hd; d += 32u) oh[d] = __fmul_rn(oh[d], inv_l);
    }
#endif
}

static inline void cu_launch_flash_gqa_lineage_0ulp(
    cudaStream_t stream,
    const float *Q, const uint8_t *slab,
    const int32_t *page_table, const uint32_t *positions,
    const uint32_t *lineage_rows, const uint32_t *tg_shared_blks,
    float *out_buf,
    uint32_t B, uint32_t tg_rows, uint32_t n_groups,
    uint32_t H, uint32_t KV, uint32_t n_heads, uint32_t n_kv_heads, uint32_t hd,
    uint32_t layer, uint32_t tpb, uint32_t block_bytes,
    uint32_t slot_bytes, uint32_t max_blks, uint32_t kv_dt) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t h = 0u; h < n_heads; ++h) {
        for (uint32_t g = 0u; g < n_groups; ++g) {
            blockIdx.x = h; blockIdx.y = g; blockIdx.z = 0u;
            if (tg_rows <= 4u) {
                kont_cu_flash_gqa_lineage_cow_0ulp<4u>(
                    Q, slab, page_table, positions, lineage_rows, tg_shared_blks, out_buf,
                    B, n_groups, H, KV, n_heads, n_kv_heads, hd, layer, tpb, block_bytes, slot_bytes, max_blks, kv_dt);
            } else {
                kont_cu_flash_gqa_lineage_cow_0ulp<8u>(
                    Q, slab, page_table, positions, lineage_rows, tg_shared_blks, out_buf,
                    B, n_groups, H, KV, n_heads, n_kv_heads, hd, layer, tpb, block_bytes, slot_bytes, max_blks, kv_dt);
            }
        }
    }
#else
    dim3 grid(n_heads, n_groups);
    if (tg_rows <= 4u) {
        kont_cu_flash_gqa_lineage_cow_0ulp<4u><<<grid, 128u, 0, stream>>>(
            Q, slab, page_table, positions, lineage_rows, tg_shared_blks, out_buf,
            B, n_groups, H, KV, n_heads, n_kv_heads, hd, layer, tpb, block_bytes, slot_bytes, max_blks, kv_dt);
    } else {
        kont_cu_flash_gqa_lineage_cow_0ulp<8u><<<grid, 256u, 0, stream>>>(
            Q, slab, page_table, positions, lineage_rows, tg_shared_blks, out_buf,
            B, n_groups, H, KV, n_heads, n_kv_heads, hd, layer, tpb, block_bytes, slot_bytes, max_blks, kv_dt);
    }
#endif
}

#endif /* KONT_CUDA_LINEAGE_GQA_CUH */
