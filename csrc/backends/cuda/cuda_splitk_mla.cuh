/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA 2-Pass Split-8 Bounded-SMEM Online-Softmax Flash-MLA Kernels
 * (`csrc/backends/cuda/cuda_splitk_mla.cuh`):
 *   Saturates GPU SMs on long dense MLA contexts (`kv_len >= 64`) by splitting
 *   the latent KV sequence across `KONT_CU_MLA_SPLITS = 8` disjoint ranges,
 *   accumulating partial latent vectors & `(m_s, l_s)` statistics with constant
 *   bounded CTA shared memory (`KONT_CU_SPLITK_MLA_SMEM_BYTES = 2,320 B <= 48 KiB`,
 *   independent of `r_kv`, `d_rope`, `d_v`, `B`, and `seq_len`), followed by a
 *   canonical `s = 0..7` log-sum-exp merge + absorbed `W_uv` output projection
 *   guaranteeing exact `Audit0ULP` `B=1 == B=4 == B=13` batch invariance across
 *   `{F32, F16, Q8_0}` latent KV slabs.
 */

#ifndef KONT_CUDA_SPLITK_MLA_CUH
#define KONT_CUDA_SPLITK_MLA_CUH

#define KONT_CU_MLA_SPLITS 8u
#define KONT_CU_SPLITK_MLA_SMEM_BYTES \
    ((KONT_CU_FA_BD + KONT_CU_FA_BC * KONT_CU_FA_BD + 2u * KONT_CU_FA_BC + 4u) * 4u)

/* Pass 0: Absorb `Q_nope[b, h] * W_uk[h]` once per `(b, h)` into `qabs_buf`. */
__global__ void kont_cu_flash_mla_qabs_0ulp(const float *__restrict__ Q_buf,
                                            const uint8_t *__restrict__ W_uk,
                                            float *__restrict__ qabs_buf,
                                            kont_cu_mla_params_t p) {
    const uint32_t h = blockIdx.x, b = blockIdx.y;
    if (h >= p.n_heads || b >= p.B) return;
    const uint32_t q_hd = p.d_nope + p.d_rope;
    const size_t hb_idx = (size_t)b * p.n_heads + h;
    const float *q_nope = Q_buf + hb_idx * q_hd;
    float *q_abs = qabs_buf + hb_idx * p.r_kv;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    const uint32_t lane = 0u, step = 1u;
#else
    const uint32_t lane = threadIdx.x, step = 32u;
#endif
    for (uint32_t r = lane; r < p.r_kv; r += step) {
        float acc = 0.0f;
        for (uint32_t d = 0u; d < p.d_nope; ++d) {
            float w = cu_read_wt_elem_8dt(W_uk, h * p.d_nope + d, r, p.r_kv, p.dt_uk, p.q4_off_uk);
            acc = __fadd_rn(acc, __fmul_rn(w, q_nope[d]));
        }
        q_abs[r] = acc;
    }
}

/* Pass 1: Disjoint Split-8 online-softmax latent accumulation over `[t_start, t_end)`. */
__global__ void kont_cu_flash_mla_split8_0ulp(const float *__restrict__ Q_buf,
                                              const float *__restrict__ qabs_buf,
                                              const uint32_t *__restrict__ pos_buf,
                                              const int32_t *__restrict__ page_table,
                                              const uint8_t *__restrict__ slab_bytes,
                                              float *__restrict__ split_O,
                                              float *__restrict__ split_MS,
                                              kont_cu_mla_params_t p) {
    const uint32_t h = blockIdx.x, b = blockIdx.y, s = blockIdx.z;
    if (h >= p.n_heads || b >= p.B || s >= KONT_CU_MLA_SPLITS) return;
    const uint32_t kv_len = pos_buf[b] + 1u;
    const uint32_t chunk  = (kv_len + KONT_CU_MLA_SPLITS - 1u) / KONT_CU_MLA_SPLITS;
    const uint32_t t_start = s * chunk;
    const uint32_t t_end   = (t_start + chunk < kv_len) ? (t_start + chunk) : kv_len;
    const size_t hb_idx    = (size_t)b * p.n_heads + h;
    const size_t slot_idx  = hb_idx * KONT_CU_MLA_SPLITS + s;
    float *so  = split_O  + slot_idx * p.r_kv;
    float *sms = split_MS + slot_idx * 2u;

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    const uint32_t lane = 0u, step = 1u;
    float sQ[KONT_CU_FA_BD];
    float sLat[KONT_CU_FA_BC][KONT_CU_FA_BD];
    float sS[KONT_CU_FA_BC];
    float sP[KONT_CU_FA_BC];
    float sMeta[4] = { 0.0f, 0.0f, -FLT_MAX, 0.0f };
#else
    const uint32_t lane = threadIdx.x, step = 32u;
    __shared__ float sQ[KONT_CU_FA_BD];
    __shared__ float sLat[KONT_CU_FA_BC][KONT_CU_FA_BD];
    __shared__ float sS[KONT_CU_FA_BC];
    __shared__ float sP[KONT_CU_FA_BC];
    __shared__ float sMeta[4];
    if (lane == 0u) { sMeta[0] = 0.0f; sMeta[1] = 0.0f; sMeta[2] = -FLT_MAX; sMeta[3] = 0.0f; }
    __syncthreads();
#endif

    for (uint32_t r = lane; r < p.r_kv; r += step) so[r] = 0.0f;
    if (t_start >= t_end) {
        if (lane == 0u) { sms[0] = -FLT_MAX; sms[1] = 0.0f; }
        return;
    }
    __syncthreads();

    const uint32_t q_hd = p.d_nope + p.d_rope;
    const float *q_pe   = Q_buf + hb_idx * q_hd + p.d_nope;
    const float *q_abs  = qabs_buf + hb_idx * p.r_kv;
    const float inv_sq  = 1.0f / sqrtf((float)q_hd);
    const size_t layer_stride = (size_t)p.tokens_per_block * p.slot_bytes;
    const int32_t *pt_row = page_table + (size_t)b * p.max_blocks_per_seq;

    const uint8_t *tile_sp[KONT_CU_FA_BC];
    bool first_tile = true;
    for (uint32_t t0 = t_start; t0 < t_end; t0 += KONT_CU_FA_BC) {
        const uint32_t t_lim = (t0 + KONT_CU_FA_BC <= t_end) ? KONT_CU_FA_BC : (t_end - t0);
        for (uint32_t j = 0u; j < t_lim; ++j) {
            uint32_t t = t0 + j;
            int32_t bid = pt_row[t / p.tokens_per_block];
            tile_sp[j] = slab_bytes + (size_t)bid * p.block_bytes +
                         (size_t)p.layer * layer_stride +
                         (size_t)(t % p.tokens_per_block) * p.slot_bytes;
        }
        cu_flash_mla_flush_tile(tile_sp, t_lim, first_tile, q_abs, q_pe, so,
                                inv_sq, lane, step, sQ, sLat, sS, sP, sMeta, p);
        first_tile = false;
    }
    if (lane == 0u) {
        sms[0] = sMeta[2];
        sms[1] = sMeta[3];
    }
}

/* Pass 2: Canonical `s = 0..7` log-sum-exp combine into `olat_buf` + `W_uv` projection. */
__global__ void kont_cu_flash_mla_merge_uv_0ulp(const float *__restrict__ split_O,
                                                const float *__restrict__ split_MS,
                                                const uint8_t *__restrict__ W_uv,
                                                float *__restrict__ olat_buf,
                                                float *__restrict__ out_buf,
                                                kont_cu_mla_params_t p) {
    const uint32_t h = blockIdx.x, b = blockIdx.y;
    if (h >= p.n_heads || b >= p.B) return;
    const size_t hb_idx = (size_t)b * p.n_heads + h;
    const size_t base_s = hb_idx * KONT_CU_MLA_SPLITS;
    float *o_lat = olat_buf + hb_idx * p.r_kv;

    float g_max = -FLT_MAX;
    for (uint32_t s = 0u; s < KONT_CU_MLA_SPLITS; ++s) {
        float ls = split_MS[(base_s + s) * 2u + 1u];
        float ms = split_MS[(base_s + s) * 2u + 0u];
        if (ls > 0.0f && ms > g_max) g_max = ms;
    }
    float g_sum = 0.0f;
    float sc[KONT_CU_MLA_SPLITS];
    for (uint32_t s = 0u; s < KONT_CU_MLA_SPLITS; ++s) {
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
    const uint32_t lane = 0u, step = 1u;
#else
    const uint32_t lane = threadIdx.x, step = 32u;
#endif
    for (uint32_t r = lane; r < p.r_kv; r += step) {
        float acc = 0.0f;
        for (uint32_t s = 0u; s < KONT_CU_MLA_SPLITS; ++s) {
            if (sc[s] > 0.0f) {
                acc = __fadd_rn(acc, __fmul_rn(split_O[(base_s + s) * p.r_kv + r], sc[s]));
            }
        }
        o_lat[r] = __fmul_rn(acc, inv_l);
    }
    __syncthreads();

    float *oh = out_buf + (size_t)b * p.H + (size_t)h * p.d_v;
    for (uint32_t d = 0u; d < p.d_v; ++d) {
        float acc = cu_mla_dot_wt_row_0ulp(o_lat, W_uv, h * p.d_v + d, p.r_kv, p.dt_uv, p.q4_off_uv, lane);
        if (lane == 0u) oh[d] = acc;
    }
}

static void cu_launch_flash_mla_split8_0ulp(cudaStream_t stream,
                                            const float *Q_buf, const uint8_t *W_uk, const uint8_t *W_uv,
                                            const uint32_t *pos_buf, const int32_t *page_table,
                                            const uint8_t *slab_bytes, float *out_buf,
                                            float *qabs_buf, float *olat_buf,
                                            float *split_O, float *split_MS,
                                            kont_cu_mla_params_t p) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < p.B; ++b) {
        for (uint32_t h = 0u; h < p.n_heads; ++h) {
            blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_flash_mla_qabs_0ulp(Q_buf, W_uk, qabs_buf, p);
            for (uint32_t s = 0u; s < KONT_CU_MLA_SPLITS; ++s) {
                blockIdx = dim3(h, b, s); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_flash_mla_split8_0ulp(Q_buf, qabs_buf, pos_buf, page_table, slab_bytes,
                                              split_O, split_MS, p);
            }
            blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_flash_mla_merge_uv_0ulp(split_O, split_MS, W_uv, olat_buf, out_buf, p);
        }
    }
#else
    kont_cu_flash_mla_qabs_0ulp<<<dim3(p.n_heads, p.B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
        Q_buf, W_uk, qabs_buf, p);
    kont_cu_flash_mla_split8_0ulp<<<dim3(p.n_heads, p.B, KONT_CU_MLA_SPLITS), dim3(32u, 1u, 1u), 0, stream>>>(
        Q_buf, qabs_buf, pos_buf, page_table, slab_bytes, split_O, split_MS, p);
    kont_cu_flash_mla_merge_uv_0ulp<<<dim3(p.n_heads, p.B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
        split_O, split_MS, W_uv, olat_buf, out_buf, p);
#endif
}

#endif /* KONT_CUDA_SPLITK_MLA_CUH */
