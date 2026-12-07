/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: 8D Manifold Holographic Spectral Deduplication —
 * Pure-Numeric ARM64 NEON Q4_0 Spectral Quotient Actuator
 * (`csrc/core/idwr_spectral_basis.c`, `REQ-IDWR-70` / `REQ-IDWR-111`).
 *
 * ZERO C GGUF string scanning and ZERO C Cyclic Jacobi eigensolver:
 * Tier-0 Gerbil Scheme (`server/idwr-mesh/spectral-basis.ss`) owns GGUF index
 * resolution, Cyclic Jacobi PCA + 2-pass MGS orthonormal basis `V_r` construction,
 * and endogenous self-gating. This actuator executes ONLY zero-copy Q4_0 mmap
 * projection (`C_e = W_e V_r^T`), NEON manifold forward (`y_par = C_e (V_r x)`),
 * and zero-recompute orthogonal upgrade (`y += W_e x_perp`). */

#include "kont_idwr_spectral_basis.h"
#include "kont_idwr_scheme_abi.h"
#include "idwr_zc_embd_head_internal.h"

#include <fcntl.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#if defined(__aarch64__) || defined(__ARM_NEON)
#include <arm_neon.h>
#define SB8_HAS_NEON 1
#else
#define SB8_HAS_NEON 0
#endif

#define SB8_PAGE_ALIGN  16384ULL
#define SB8_GGML_Q4_0   2u

struct kont_idwr_spectral_bank {
    uint32_t rank_r;
    uint32_t hidden_dim;
    uint32_t rows_per_expert;
    uint32_t full_rows_per_expert;
    uint32_t n_experts_built;
    uint32_t et_dtype;
    uint64_t et_file_off;
    float   *vr;     /* `[rank_r * hidden_dim]` orthonormal basis copied from Scheme */
    float   *coeffs; /* `[n_experts_built * rows_per_expert * rank_r]` compact `C_e` */
};

#define sb8_now_ms      idwr_now_ms
#define sb8_fp16_to_f32 zch_fp16_to_f32_inline

static inline float sb8_dot_f32(const float *a, const float *b, uint32_t n) {
#if SB8_HAS_NEON
    float32x4_t acc0 = vdupq_n_f32(0.0f);
    float32x4_t acc1 = vdupq_n_f32(0.0f);
    uint32_t i = 0u;
    for (; i + 8u <= n; i += 8u) {
        acc0 = vfmaq_f32(acc0, vld1q_f32(a + i),      vld1q_f32(b + i));
        acc1 = vfmaq_f32(acc1, vld1q_f32(a + i + 4u), vld1q_f32(b + i + 4u));
    }
    float s = vaddvq_f32(vaddq_f32(acc0, acc1));
    for (; i < n; ++i) s += a[i] * b[i];
    return s;
#else
    float s = 0.0f;
    for (uint32_t i = 0u; i < n; ++i) s += a[i] * b[i];
    return s;
#endif
}

static inline float sb8_dot_q4_0_row(const uint8_t *q4_row, const float *x, uint32_t nb_row) {
    float sum = 0.0f;
    for (uint32_t blk = 0u; blk < nb_row; ++blk) {
        const uint8_t *qb = q4_row + (size_t)blk * 18u;
        uint16_t hd = (uint16_t)((uint16_t)qb[0] | ((uint16_t)qb[1] << 8));
        float d = sb8_fp16_to_f32(hd);
        const uint8_t *qs = qb + 2u;
        const float *xb = x + (size_t)blk * 32u;
        float bsum = 0.0f;
        for (int k = 0; k < 16; ++k) {
            int q0 = (int)(qs[k] & 0x0Fu) - 8;
            int q1 = (int)(qs[k] >> 4)    - 8;
            bsum += (float)q0 * xb[k] + (float)q1 * xb[k + 16];
        }
        sum += d * bsum;
    }
    return sum;
}

/* =========================================================================
 * 1. Pure-Numeric Q4_0 Quotient Projection (`C_e = W_e V_r^T`, ZERO C GGUF!)
 * ========================================================================= */
kont_idwr_spectral_bank_t *kont_idwr_spectral_bank_build_at_offsets(const char *gguf_path,
                                                                    const uint64_t meta_u64_10[10],
                                                                    const float *vr_f32,
                                                                    uint32_t rank_r,
                                                                    uint32_t n_experts_build,
                                                                    uint32_t rows_per_expert,
                                                                    double out_f64_4[4],
                                                                    uint64_t out_u64_6[6]) {
    if (!gguf_path || !meta_u64_10 || !vr_f32 || !out_f64_4 || !out_u64_6) return NULL;
    uint64_t et_off   = meta_u64_10[5];
    uint32_t H        = (uint32_t)meta_u64_10[6];
    uint32_t R_exp    = (uint32_t)meta_u64_10[7];
    uint32_t E_tot    = (uint32_t)meta_u64_10[8];
    uint32_t et_dtype = (uint32_t)meta_u64_10[9];
    if (et_dtype != SB8_GGML_Q4_0 || H == 0u || (H % 32u) != 0u || rank_r == 0u ||
        n_experts_build == 0u || n_experts_build > E_tot ||
        rows_per_expert == 0u || rows_per_expert > R_exp) {
        return NULL;
    }

    double t0 = sb8_now_ms();
    size_t vr_elems = (size_t)rank_r * (size_t)H;
    float *vr = (float *)malloc(vr_elems * sizeof(float));
    if (!vr) return NULL;
    memcpy(vr, vr_f32, vr_elems * sizeof(float));

    int fd = open(gguf_path, O_RDONLY);
    if (fd < 0) { free(vr); return NULL; }
    uint32_t nb_row = H / 32u;
    uint64_t row_bytes  = (uint64_t)nb_row * 18ULL;
    uint64_t exp_bytes  = (uint64_t)R_exp * row_bytes;
    uint64_t span_bytes = (uint64_t)n_experts_build * exp_bytes;
    uint64_t e_moff  = (et_off / SB8_PAGE_ALIGN) * SB8_PAGE_ALIGN;
    uint64_t e_delta = et_off - e_moff;
    size_t   e_mlen  = (size_t)(((et_off + span_bytes + SB8_PAGE_ALIGN - 1ULL) / SB8_PAGE_ALIGN) * SB8_PAGE_ALIGN - e_moff);
    void *emap = mmap(NULL, e_mlen, PROT_READ, MAP_SHARED, fd, (off_t)e_moff);
    if (emap == MAP_FAILED || !emap) { free(vr); close(fd); return NULL; }
    const uint8_t *ebase = (const uint8_t *)emap + e_delta;

    float *coeffs = (float *)malloc((size_t)n_experts_build * (size_t)rows_per_expert * (size_t)rank_r * sizeof(float));
    if (!coeffs) { free(vr); munmap(emap, e_mlen); close(fd); return NULL; }

    for (uint32_t e = 0u; e < n_experts_build; ++e) {
        const uint8_t *w_e = ebase + (uint64_t)e * exp_bytes;
        float *c_e = coeffs + (size_t)e * (size_t)rows_per_expert * (size_t)rank_r;
        for (uint32_t r = 0u; r < rows_per_expert; ++r) {
            const uint8_t *row_p = w_e + (uint64_t)r * row_bytes;
            float *cr = c_e + (size_t)r * (size_t)rank_r;
            for (uint32_t k = 0u; k < rank_r; ++k) {
                cr[k] = sb8_dot_q4_0_row(row_p, vr + (size_t)k * H, nb_row);
            }
        }
    }

    (void)madvise(emap, e_mlen, MADV_DONTNEED);
    (void)munmap(emap, e_mlen);
    close(fd);

    kont_idwr_spectral_bank_t *sb = (kont_idwr_spectral_bank_t *)calloc(1u, sizeof(*sb));
    if (!sb) { free(vr); free(coeffs); return NULL; }
    sb->rank_r               = rank_r;
    sb->hidden_dim           = H;
    sb->rows_per_expert      = rows_per_expert;
    sb->full_rows_per_expert = R_exp;
    sb->n_experts_built      = n_experts_build;
    sb->et_dtype             = et_dtype;
    sb->et_file_off          = et_off;
    sb->vr                   = vr;
    sb->coeffs               = coeffs;

    uint64_t exp_fp16_bytes = (uint64_t)rows_per_expert * (uint64_t)rank_r * 2ULL;
    uint64_t exp_q4_bytes   = (uint64_t)rows_per_expert * row_bytes;
    out_f64_4[0] = sb8_now_ms() - t0;
    out_f64_4[1] = 0.0; /* Ortho err reported directly by Scheme Jacobi PCA */
    out_f64_4[2] = 0.0; /* Basis energy pct reported directly by Scheme Jacobi PCA */
    out_f64_4[3] = (exp_fp16_bytes > 0ULL) ? ((double)exp_q4_bytes / (double)exp_fp16_bytes) : 1.0;

    out_u64_6[0] = (uint64_t)rank_r;
    out_u64_6[1] = (uint64_t)H;
    out_u64_6[2] = (uint64_t)rows_per_expert;
    out_u64_6[3] = (uint64_t)n_experts_build;
    out_u64_6[4] = (exp_fp16_bytes + 1023ULL) / 1024ULL;
    out_u64_6[5] = (exp_q4_bytes + 1023ULL) / 1024ULL;
    return sb;
}

void kont_idwr_spectral_bank_close(kont_idwr_spectral_bank_t *sb) {
    if (!sb) return;
    free(sb->vr);
    free(sb->coeffs);
    free(sb);
}

/* =========================================================================
 * 2. Fast 8D Manifold Forward Pass (`z = V_r x`, `y_par = C_e z`, 0 cold I/O!)
 * ========================================================================= */
int32_t kont_idwr_spectral_manifold_forward(const kont_idwr_spectral_bank_t *sb,
                                            uint32_t expert_idx,
                                            const float *x_f32,
                                            uint32_t wave_tokens,
                                            float *out_y_par_f32,
                                            float *out_z_f32,
                                            double out_f64_4[4],
                                            uint64_t out_u64_6[6]) {
    if (!sb || !x_f32 || !out_y_par_f32 || !out_z_f32 ||
        !out_f64_4 || !out_u64_6 || wave_tokens == 0u) return 0;

    uint32_t R = sb->rank_r, H = sb->hidden_dim, M = sb->rows_per_expert;
    double t0 = sb8_now_ms();
    /* Basis-projection-only ARM64 NEON mode (`expert_idx == UINT32_MAX`):
     * computes `z = V_r x` and `out_y_par_f32[b] = ||x_b||^2` for pure-Scheme
     * epistemic gating (`mesh-runtime.ss`), ZERO extra FFI! */
    if (expert_idx == UINT32_MAX) {
        for (uint32_t b = 0u; b < wave_tokens; ++b) {
            const float *xb = x_f32 + (size_t)b * H;
            out_y_par_f32[b] = sb8_dot_f32(xb, xb, H);
            float *zb = out_z_f32 + (size_t)b * R;
            for (uint32_t k = 0u; k < R; ++k) {
                zb[k] = sb8_dot_f32(sb->vr + (size_t)k * H, xb, H);
            }
        }
        double proj_ms = sb8_now_ms() - t0;
        out_f64_4[0] = proj_ms; out_f64_4[1] = 0.0; out_f64_4[2] = 0.0; out_f64_4[3] = proj_ms;
        out_u64_6[0] = (uint64_t)expert_idx; out_u64_6[1] = (uint64_t)wave_tokens;
        out_u64_6[2] = 0ULL; out_u64_6[3] = (uint64_t)R; out_u64_6[4] = 0ULL; out_u64_6[5] = 0ULL;
        return 1;
    }
    if (expert_idx >= sb->n_experts_built) return 0;
    for (uint32_t b = 0u; b < wave_tokens; ++b) {
        const float *xb = x_f32 + (size_t)b * H;
        float *zb = out_z_f32 + (size_t)b * R;
        for (uint32_t k = 0u; k < R; ++k) {
            zb[k] = sb8_dot_f32(sb->vr + (size_t)k * H, xb, H);
        }
    }
    double proj_ms = sb8_now_ms() - t0;

    const float *c_e = sb->coeffs + (size_t)expert_idx * (size_t)M * (size_t)R;
    uint64_t nan_inf = 0ULL;
    double l2sq = 0.0;
    for (uint32_t b = 0u; b < wave_tokens; ++b) {
        const float *zb = out_z_f32 + (size_t)b * R;
        float *yb = out_y_par_f32 + (size_t)b * M;
        for (uint32_t r = 0u; r < M; ++r) {
            float v = sb8_dot_f32(c_e + (size_t)r * R, zb, R);
            yb[r] = v;
            if (!isfinite(v)) ++nan_inf; else l2sq += (double)v * (double)v;
        }
    }
    double wall_ms = sb8_now_ms() - t0;
    double flops = 2.0 * (double)wave_tokens * ((double)R * (double)H + (double)M * (double)R);

    out_f64_4[0] = wall_ms;
    out_f64_4[1] = (wall_ms > 0.0) ? (flops / (wall_ms * 1e6)) : 0.0;
    out_f64_4[2] = sqrt(l2sq);
    out_f64_4[3] = proj_ms;

    out_u64_6[0] = (uint64_t)expert_idx;
    out_u64_6[1] = (uint64_t)wave_tokens;
    out_u64_6[2] = (uint64_t)M;
    out_u64_6[3] = (uint64_t)R;
    out_u64_6[4] = 0ULL; /* ZERO `.gguf` cold expert bytes touched! */
    out_u64_6[5] = nan_inf;
    return 1;
}

/* =========================================================================
 * 3. Exact Zero-Recompute Orthogonal Residual Upgrade (`y += W_e * x_perp`)
 * ========================================================================= */
int32_t kont_idwr_spectral_orthogonal_upgrade(const kont_idwr_spectral_bank_t *sb,
                                              const char *gguf_path,
                                              uint32_t expert_idx,
                                              const float *x_f32,
                                              const float *z_f32,
                                              uint32_t dirty_mask_u32,
                                              uint32_t wave_tokens,
                                              float *io_y_f32,
                                              double out_f64_4[4],
                                              uint64_t out_u64_6[6]) {
    if (!sb || !gguf_path || sb->et_dtype != SB8_GGML_Q4_0 ||
        expert_idx >= sb->n_experts_built || !x_f32 || !z_f32 || !io_y_f32 ||
        !out_f64_4 || !out_u64_6 || wave_tokens == 0u || wave_tokens > 32u) return 0;

    uint32_t dirty_idx[32], n_dirty = 0u;
    for (uint32_t b = 0u; b < wave_tokens; ++b) {
        if ((dirty_mask_u32 >> b) & 1u) dirty_idx[n_dirty++] = b;
    }
    if (n_dirty == 0u) return 0;

    uint32_t R = sb->rank_r, H = sb->hidden_dim, M = sb->rows_per_expert;
    uint32_t nb_row = H / 32u;
    uint64_t row_bytes = (uint64_t)nb_row * 18ULL;
    uint64_t exp_bytes = (uint64_t)sb->full_rows_per_expert * row_bytes;
    uint64_t slice_off = sb->et_file_off + (uint64_t)expert_idx * exp_bytes;
    uint64_t slice_len = (uint64_t)M * row_bytes;

    double t0 = sb8_now_ms();
    float *x_perp = (float *)malloc((size_t)n_dirty * (size_t)H * sizeof(float));
    if (!x_perp) return 0;
    double x_norm_sq = 0.0, xp_norm_sq = 0.0;
    for (uint32_t i = 0u; i < n_dirty; ++i) {
        uint32_t b = dirty_idx[i];
        const float *xb = x_f32 + (size_t)b * H;
        const float *zb = z_f32 + (size_t)b * R;
        float *xp = x_perp + (size_t)i * H;
        memcpy(xp, xb, (size_t)H * sizeof(float));
        for (uint32_t k = 0u; k < R; ++k) {
            float zbk = zb[k];
            const float *vk = sb->vr + (size_t)k * H;
            for (uint32_t d = 0u; d < H; ++d) xp[d] -= zbk * vk[d];
        }
        for (uint32_t d = 0u; d < H; ++d) {
            x_norm_sq  += (double)xb[d] * (double)xb[d];
            xp_norm_sq += (double)xp[d] * (double)xp[d];
        }
    }

    int fd = open(gguf_path, O_RDONLY);
    if (fd < 0) { free(x_perp); return 0; }
    uint64_t moff  = (slice_off / SB8_PAGE_ALIGN) * SB8_PAGE_ALIGN;
    uint64_t delta = slice_off - moff;
    size_t   mlen  = (size_t)(((slice_off + slice_len + SB8_PAGE_ALIGN - 1ULL) / SB8_PAGE_ALIGN) * SB8_PAGE_ALIGN - moff);
    void *emap = mmap(NULL, mlen, PROT_READ, MAP_SHARED, fd, (off_t)moff);
    if (emap == MAP_FAILED || !emap) { free(x_perp); close(fd); return 0; }
    const uint8_t *w_e = (const uint8_t *)emap + delta;

    uint64_t nan_inf = 0ULL;
    double l2sq = 0.0;
    for (uint32_t r = 0u; r < M; ++r) {
        const uint8_t *row_p = w_e + (uint64_t)r * row_bytes;
        for (uint32_t i = 0u; i < n_dirty; ++i) {
            uint32_t b = dirty_idx[i];
            float dy = sb8_dot_q4_0_row(row_p, x_perp + (size_t)i * H, nb_row);
            float v  = io_y_f32[(size_t)b * M + r] + dy;
            io_y_f32[(size_t)b * M + r] = v;
            if (!isfinite(v)) ++nan_inf; else l2sq += (double)v * (double)v;
        }
    }

    (void)madvise(emap, mlen, MADV_DONTNEED);
    (void)munmap(emap, mlen);
    close(fd);
    free(x_perp);

    double wall_ms = sb8_now_ms() - t0;
    double flops = 2.0 * (double)n_dirty * (double)M * (double)H;
    out_f64_4[0] = wall_ms;
    out_f64_4[1] = (x_norm_sq > 1e-12) ? sqrt(xp_norm_sq / x_norm_sq) : 0.0;
    out_f64_4[2] = sqrt(l2sq);
    out_f64_4[3] = (wall_ms > 0.0) ? (flops / (wall_ms * 1e6)) : 0.0;

    out_u64_6[0] = (uint64_t)n_dirty;
    out_u64_6[1] = (uint64_t)(wave_tokens - n_dirty);
    out_u64_6[2] = slice_len;
    out_u64_6[3] = 0ULL;
    out_u64_6[4] = 0ULL;
    out_u64_6[5] = nan_inf;
    return 1;
}
