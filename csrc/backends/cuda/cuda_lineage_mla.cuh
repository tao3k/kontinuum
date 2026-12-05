/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Bounded-SMEM Lineage-Batched Shared-Prefix Flash-MLA (`cow4` & `cow8`)
 * (`csrc/backends/cuda/cuda_lineage_mla.cuh`):
 *   Clusters scrambled multi-repo MLA batches into pure-lineage 4-row or 8-row
 *   CTAs using the canonical `kont_lineage_build_plan_flat` planner, loading each
 *   shared COW latent KV prefix block (`0 .. sh_blks - 1`) ONCE per CTA into a
 *   single constant bounded SMEM latent tile `sLat[16][32]` and broadcasting across
 *   all sibling queries before finishing each query's private suffix and `W_uv`
 *   absorbed output projection.
 *
 * Constant Shared-Memory Geometry (independent of r_kv, d_rope, d_v & seq_len):
 *   - `cow4` (`ROWS_PER_CTA = 4`): sLat[16][32] + sQ[4][32] + sS[4][16] +
 *       sP[4][16] + sMeta[4][4] = (512 + 128 + 64 + 64 + 16) * 4 B = 3,136 B <= 48 KiB.
 *   - `cow8` (`ROWS_PER_CTA = 8`): sLat[16][32] + sQ[8][32] + sS[8][16] +
 *       sP[8][16] + sMeta[8][4] = (512 + 256 + 128 + 128 + 32) * 4 B = 4,224 B <= 48 KiB.
 *   - Executes exact ascending `(t0, r0, dd)` / `(t0, d0, dd)` / `(t0, j)`
 *     `__fadd_rn` / `__fmul_rn` order -> literal `Audit0ULP memcmp == 0` vs
 *     `kont_cu_flash_mla_dsa_0ulp` & `B=1` across `{F32, F16, Q8_0}` latent KV
 *     slabs and arbitrary `r_kv` (`64 .. 640+`).
 */

#ifndef KONT_CUDA_LINEAGE_MLA_CUH
#define KONT_CUDA_LINEAGE_MLA_CUH

#include "cuda_flash_attn.cuh"
#include "cuda_splitk_mla.cuh"

#define KONT_CU_LIN_MLA_SMEM_BYTES(R) \
    ((KONT_CU_FA_BC * KONT_CU_FA_BD + (R) * (KONT_CU_FA_BD + 2u * KONT_CU_FA_BC + 4u)) * 4u)

template <uint32_t ROWS_PER_CTA>
__global__ void kont_cu_flash_mla_lineage_cow_0ulp(
    const float *__restrict__ Q_buf,
    const float *__restrict__ qabs_buf,
    const uint8_t *__restrict__ W_uv,
    const uint32_t *__restrict__ pos_buf,
    const int32_t *__restrict__ page_table,
    const uint8_t *__restrict__ slab_bytes,
    const uint32_t *__restrict__ lineage_rows,
    const uint32_t *__restrict__ tg_shared_blks,
    float *__restrict__ olat_buf,
    float *__restrict__ out_buf,
    uint32_t n_groups,
    kont_cu_mla_params_t p) {
    const uint32_t h = blockIdx.x;
    const uint32_t g = blockIdx.y;
    if (h >= p.n_heads || g >= n_groups) return;

    const uint32_t q_hd = p.d_nope + p.d_rope;
    const float inv_sq  = 1.0f / sqrtf((float)q_hd);
    const size_t layer_stride = (size_t)p.tokens_per_block * p.slot_bytes;
    const uint32_t base = g * ROWS_PER_CTA;
    const uint32_t sh_blks = tg_shared_blks[g];
    const uint32_t sh_toks = sh_blks * p.tokens_per_block;
    const uint32_t rep_b = lineage_rows[base];
    if (rep_b >= p.B) return;
    const int32_t *rep_pt = page_table + (size_t)rep_b * p.max_blocks_per_seq;

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sLat[KONT_CU_FA_BC][KONT_CU_FA_BD];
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
        if (rb < p.B) {
            active_cnt++;
            row_len[w] = pos_buf[rb] + 1u;
            float *ol = olat_buf + ((size_t)rb * p.n_heads + h) * p.r_kv;
            for (uint32_t r = 0u; r < p.r_kv; ++r) ol[r] = 0.0f;
        } else {
            row_len[w] = 0u;
        }
    }

    /* Pass 1: Shared COW Prefix (`0 .. sh_toks - 1`) — load each latent tile ONCE per CTA! */
    for (uint32_t t0 = 0u; t0 < sh_toks; t0 += KONT_CU_FA_BC) {
        for (uint32_t w = 0u; w < active_cnt; ++w) {
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) sS[w][j] = 0.0f;
        }
        for (uint32_t r0 = 0u; r0 < p.r_kv; r0 += KONT_CU_FA_BD) {
            const uint32_t r_lim = (r0 + KONT_CU_FA_BD <= p.r_kv) ? KONT_CU_FA_BD : (p.r_kv - r0);
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                uint32_t t = t0 + j;
                const uint8_t *sp = slab_bytes + (size_t)rep_pt[t / p.tokens_per_block] * p.block_bytes +
                                    (size_t)p.layer * layer_stride +
                                    (size_t)(t % p.tokens_per_block) * p.slot_bytes;
                for (uint32_t dd = 0u; dd < r_lim; ++dd) {
                    sLat[j][dd] = cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r0 + dd);
                }
            }
            for (uint32_t w = 0u; w < active_cnt; ++w) {
                const float *q_abs = qabs_buf + ((size_t)row_b[w] * p.n_heads + h) * p.r_kv;
                for (uint32_t dd = 0u; dd < r_lim; ++dd) sQ[w][dd] = q_abs[r0 + dd];
                for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                    float acc = sS[w][j];
                    for (uint32_t dd = 0u; dd < r_lim; ++dd) {
                        acc = __fadd_rn(acc, __fmul_rn(sQ[w][dd], sLat[j][dd]));
                    }
                    sS[w][j] = acc;
                }
            }
        }
        for (uint32_t d0 = 0u; d0 < p.d_rope; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= p.d_rope) ? KONT_CU_FA_BD : (p.d_rope - d0);
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                uint32_t t = t0 + j;
                const uint8_t *sp = slab_bytes + (size_t)rep_pt[t / p.tokens_per_block] * p.block_bytes +
                                    (size_t)p.layer * layer_stride +
                                    (size_t)(t % p.tokens_per_block) * p.slot_bytes;
                for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                    sLat[j][dd] = cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, p.r_kv + d0 + dd);
                }
            }
            for (uint32_t w = 0u; w < active_cnt; ++w) {
                const float *q_pe = Q_buf + ((size_t)row_b[w] * p.n_heads + h) * q_hd + p.d_nope;
                for (uint32_t dd = 0u; dd < d_lim; ++dd) sQ[w][dd] = q_pe[d0 + dd];
                for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                    float acc = sS[w][j];
                    for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                        acc = __fadd_rn(acc, __fmul_rn(sQ[w][dd], sLat[j][dd]));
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
        for (uint32_t r0 = 0u; r0 < p.r_kv; r0 += KONT_CU_FA_BD) {
            const uint32_t r_lim = (r0 + KONT_CU_FA_BD <= p.r_kv) ? KONT_CU_FA_BD : (p.r_kv - r0);
            for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                uint32_t t = t0 + j;
                const uint8_t *sp = slab_bytes + (size_t)rep_pt[t / p.tokens_per_block] * p.block_bytes +
                                    (size_t)p.layer * layer_stride +
                                    (size_t)(t % p.tokens_per_block) * p.slot_bytes;
                for (uint32_t dd = 0u; dd < r_lim; ++dd) {
                    sLat[j][dd] = cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r0 + dd);
                }
            }
            for (uint32_t w = 0u; w < active_cnt; ++w) {
                float *ol = olat_buf + ((size_t)row_b[w] * p.n_heads + h) * p.r_kv;
                for (uint32_t dd = 0u; dd < r_lim; ++dd) {
                    float acc = __fmul_rn(ol[r0 + dd], alphas[w]);
                    for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                        acc = __fadd_rn(acc, __fmul_rn(sP[w][j], sLat[j][dd]));
                    }
                    ol[r0 + dd] = acc;
                }
            }
        }
    }

    /* Pass 2: Private Suffix (`sh_toks .. row_len[w] - 1`), normalization & `W_uv` projection. */
    for (uint32_t w = 0u; w < active_cnt; ++w) {
        const uint32_t rb = row_b[w];
        const uint32_t kv_len = row_len[w];
        const size_t hb_idx = (size_t)rb * p.n_heads + h;
        const float *q_abs = qabs_buf + hb_idx * p.r_kv;
        const float *q_pe  = Q_buf + hb_idx * q_hd + p.d_nope;
        float *ol = olat_buf + hb_idx * p.r_kv;
        const int32_t *pt = page_table + (size_t)rb * p.max_blocks_per_seq;
        float meta[4] = { 0.0f, 0.0f, m_max[w], l_sum[w] };
        const uint8_t *tile_sp[KONT_CU_FA_BC];
        for (uint32_t t0 = sh_toks; t0 < kv_len; t0 += KONT_CU_FA_BC) {
            const uint32_t t_lim = (t0 + KONT_CU_FA_BC <= kv_len) ? KONT_CU_FA_BC : (kv_len - t0);
            for (uint32_t j = 0u; j < t_lim; ++j) {
                uint32_t t = t0 + j;
                tile_sp[j] = slab_bytes + (size_t)pt[t / p.tokens_per_block] * p.block_bytes +
                             (size_t)p.layer * layer_stride +
                             (size_t)(t % p.tokens_per_block) * p.slot_bytes;
            }
            cu_flash_mla_flush_tile(tile_sp, t_lim, (t0 == 0u), q_abs, q_pe, ol,
                                    inv_sq, 0u, 1u, sQ[w], sLat, sS[w], sP[w], meta, p);
        }
        float inv_l = (meta[3] > 0.0f) ? (1.0f / meta[3]) : 0.0f;
        for (uint32_t r = 0u; r < p.r_kv; ++r) ol[r] = __fmul_rn(ol[r], inv_l);
        float *oh = out_buf + (size_t)rb * p.H + (size_t)h * p.d_v;
        for (uint32_t d = 0u; d < p.d_v; ++d) {
            oh[d] = cu_mla_dot_wt_row_0ulp(ol, W_uv, h * p.d_v + d, p.r_kv, p.dt_uv, p.q4_off_uv, 0u);
        }
    }
#else
    __shared__ float sLat[KONT_CU_FA_BC][KONT_CU_FA_BD];
    __shared__ float sQ[ROWS_PER_CTA][KONT_CU_FA_BD];
    __shared__ float sS[ROWS_PER_CTA][KONT_CU_FA_BC];
    __shared__ float sP[ROWS_PER_CTA][KONT_CU_FA_BC];
    __shared__ float sMeta[ROWS_PER_CTA][4];

    const uint32_t tid  = threadIdx.x;
    const uint32_t w    = tid >> 5u;
    const uint32_t lane = tid & 31u;
    const uint32_t NT   = ROWS_PER_CTA * 32u;
    const uint32_t rb   = lineage_rows[base + w];
    const int valid_w   = (rb < p.B) ? 1 : 0;
    const size_t hb_idx = valid_w ? ((size_t)rb * p.n_heads + h) : 0u;
    const float *q_abs  = valid_w ? (qabs_buf + hb_idx * p.r_kv) : NULL;
    const float *q_pe   = valid_w ? (Q_buf + hb_idx * q_hd + p.d_nope) : NULL;
    float *ol           = valid_w ? (olat_buf + hb_idx * p.r_kv) : NULL;

    if (valid_w) {
        for (uint32_t r = lane; r < p.r_kv; r += 32u) ol[r] = 0.0f;
    }
    if (lane == 0u) {
        sMeta[w][0] = 0.0f; sMeta[w][1] = 0.0f; sMeta[w][2] = -FLT_MAX; sMeta[w][3] = 0.0f;
    }
    __syncthreads();

    /* Pass 1: Shared COW Prefix loaded ONCE cooperatively across all `ROWS_PER_CTA` warps. */
    for (uint32_t t0 = 0u; t0 < sh_toks; t0 += KONT_CU_FA_BC) {
        if (valid_w && lane < KONT_CU_FA_BC) sS[w][lane] = 0.0f;
        __syncthreads();
        for (uint32_t r0 = 0u; r0 < p.r_kv; r0 += KONT_CU_FA_BD) {
            const uint32_t r_lim = (r0 + KONT_CU_FA_BD <= p.r_kv) ? KONT_CU_FA_BD : (p.r_kv - r0);
            if (valid_w && lane < r_lim) sQ[w][lane] = q_abs[r0 + lane];
            for (uint32_t idx = tid; idx < KONT_CU_FA_BC * r_lim; idx += NT) {
                uint32_t j = idx / r_lim, dd = idx % r_lim;
                uint32_t t = t0 + j;
                const uint8_t *sp = slab_bytes + (size_t)rep_pt[t / p.tokens_per_block] * p.block_bytes +
                                    (size_t)p.layer * layer_stride +
                                    (size_t)(t % p.tokens_per_block) * p.slot_bytes;
                sLat[j][dd] = cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r0 + dd);
            }
            __syncthreads();
            if (valid_w && lane < KONT_CU_FA_BC) {
                float acc = sS[w][lane];
                for (uint32_t dd = 0u; dd < r_lim; ++dd) {
                    acc = __fadd_rn(acc, __fmul_rn(sQ[w][dd], sLat[lane][dd]));
                }
                sS[w][lane] = acc;
            }
            __syncthreads();
        }
        for (uint32_t d0 = 0u; d0 < p.d_rope; d0 += KONT_CU_FA_BD) {
            const uint32_t d_lim = (d0 + KONT_CU_FA_BD <= p.d_rope) ? KONT_CU_FA_BD : (p.d_rope - d0);
            if (valid_w && lane < d_lim) sQ[w][lane] = q_pe[d0 + lane];
            for (uint32_t idx = tid; idx < KONT_CU_FA_BC * d_lim; idx += NT) {
                uint32_t j = idx / d_lim, dd = idx % d_lim;
                uint32_t t = t0 + j;
                const uint8_t *sp = slab_bytes + (size_t)rep_pt[t / p.tokens_per_block] * p.block_bytes +
                                    (size_t)p.layer * layer_stride +
                                    (size_t)(t % p.tokens_per_block) * p.slot_bytes;
                sLat[j][dd] = cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, p.r_kv + d0 + dd);
            }
            __syncthreads();
            if (valid_w && lane < KONT_CU_FA_BC) {
                float acc = sS[w][lane];
                for (uint32_t dd = 0u; dd < d_lim; ++dd) {
                    acc = __fadd_rn(acc, __fmul_rn(sQ[w][dd], sLat[lane][dd]));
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
        for (uint32_t r0 = 0u; r0 < p.r_kv; r0 += KONT_CU_FA_BD) {
            const uint32_t r_lim = (r0 + KONT_CU_FA_BD <= p.r_kv) ? KONT_CU_FA_BD : (p.r_kv - r0);
            for (uint32_t idx = tid; idx < KONT_CU_FA_BC * r_lim; idx += NT) {
                uint32_t j = idx / r_lim, dd = idx % r_lim;
                uint32_t t = t0 + j;
                const uint8_t *sp = slab_bytes + (size_t)rep_pt[t / p.tokens_per_block] * p.block_bytes +
                                    (size_t)p.layer * layer_stride +
                                    (size_t)(t % p.tokens_per_block) * p.slot_bytes;
                sLat[j][dd] = cu_read_latent_elem(sp, p.latent_dim, p.kv_dtype, r0 + dd);
            }
            __syncthreads();
            if (valid_w && lane < r_lim) {
                float acc = __fmul_rn(ol[r0 + lane], sMeta[w][0]);
                for (uint32_t j = 0u; j < KONT_CU_FA_BC; ++j) {
                    acc = __fadd_rn(acc, __fmul_rn(sP[w][j], sLat[j][lane]));
                }
                ol[r0 + lane] = acc;
            }
            __syncthreads();
        }
    }

    /* Pass 2: Private Suffix per active row reusing `sLat` cleanly across the CTA. */
    for (uint32_t ow = 0u; ow < ROWS_PER_CTA; ++ow) {
        const uint32_t ob = lineage_rows[base + ow];
        if (ob >= p.B) continue;
        const uint32_t olen = pos_buf[ob] + 1u;
        const size_t ohb = (size_t)ob * p.n_heads + h;
        const float *oq_abs = qabs_buf + ohb * p.r_kv;
        const float *oq_pe  = Q_buf + ohb * q_hd + p.d_nope;
        float *ool = olat_buf + ohb * p.r_kv;
        const int32_t *opt = page_table + (size_t)ob * p.max_blocks_per_seq;
        const uint8_t *tile_sp[KONT_CU_FA_BC];
        for (uint32_t t0 = sh_toks; t0 < olen; t0 += KONT_CU_FA_BC) {
            const uint32_t t_lim = (t0 + KONT_CU_FA_BC <= olen) ? KONT_CU_FA_BC : (olen - t0);
            for (uint32_t j = 0u; j < t_lim; ++j) {
                uint32_t t = t0 + j;
                tile_sp[j] = slab_bytes + (size_t)opt[t / p.tokens_per_block] * p.block_bytes +
                             (size_t)p.layer * layer_stride +
                             (size_t)(t % p.tokens_per_block) * p.slot_bytes;
            }
            cu_flash_mla_flush_tile(tile_sp, t_lim, (t0 == 0u), oq_abs, oq_pe, ool,
                                    inv_sq, tid, NT, sQ[ow], sLat, sS[ow], sP[ow], sMeta[ow], p);
        }
    }

    if (valid_w) {
        float inv_l = (sMeta[w][3] > 0.0f) ? (1.0f / sMeta[w][3]) : 0.0f;
        for (uint32_t r = lane; r < p.r_kv; r += 32u) ol[r] = __fmul_rn(ol[r], inv_l);
        __syncwarp();
        float *oh = out_buf + (size_t)rb * p.H + (size_t)h * p.d_v;
        for (uint32_t d = 0u; d < p.d_v; ++d) {
            float acc = cu_mla_dot_wt_row_0ulp(ol, W_uv, h * p.d_v + d, p.r_kv, p.dt_uv, p.q4_off_uv, lane);
            if (lane == 0u) oh[d] = acc;
        }
    }
#endif
}

static inline void cu_launch_flash_mla_lineage_0ulp(
    cudaStream_t stream,
    const float *Q_buf, const uint8_t *W_uk, const uint8_t *W_uv,
    const uint32_t *pos_buf, const int32_t *page_table,
    const uint8_t *slab_bytes,
    const uint32_t *lineage_rows, const uint32_t *tg_shared_blks,
    float *out_buf, float *qabs_buf, float *olat_buf,
    uint32_t tg_rows, uint32_t n_groups,
    kont_cu_mla_params_t p) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < p.B; ++b) {
        for (uint32_t h = 0u; h < p.n_heads; ++h) {
            blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_flash_mla_qabs_0ulp(Q_buf, W_uk, qabs_buf, p);
        }
    }
    for (uint32_t h = 0u; h < p.n_heads; ++h) {
        for (uint32_t g = 0u; g < n_groups; ++g) {
            blockIdx = dim3(h, g, 0u); threadIdx = dim3(0u, 0u, 0u);
            if (tg_rows <= 4u) {
                kont_cu_flash_mla_lineage_cow_0ulp<4u>(
                    Q_buf, qabs_buf, W_uv, pos_buf, page_table, slab_bytes,
                    lineage_rows, tg_shared_blks, olat_buf, out_buf, n_groups, p);
            } else {
                kont_cu_flash_mla_lineage_cow_0ulp<8u>(
                    Q_buf, qabs_buf, W_uv, pos_buf, page_table, slab_bytes,
                    lineage_rows, tg_shared_blks, olat_buf, out_buf, n_groups, p);
            }
        }
    }
#else
    kont_cu_flash_mla_qabs_0ulp<<<dim3(p.n_heads, p.B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
        Q_buf, W_uk, qabs_buf, p);
    dim3 grid(p.n_heads, n_groups, 1u);
    if (tg_rows <= 4u) {
        kont_cu_flash_mla_lineage_cow_0ulp<4u><<<grid, 128u, 0, stream>>>(
            Q_buf, qabs_buf, W_uv, pos_buf, page_table, slab_bytes,
            lineage_rows, tg_shared_blks, olat_buf, out_buf, n_groups, p);
    } else {
        kont_cu_flash_mla_lineage_cow_0ulp<8u><<<grid, 256u, 0, stream>>>(
            Q_buf, qabs_buf, W_uv, pos_buf, page_table, slab_bytes,
            lineage_rows, tg_shared_blks, olat_buf, out_buf, n_groups, p);
    }
#endif
}

#endif /* KONT_CUDA_LINEAGE_MLA_CUH */
