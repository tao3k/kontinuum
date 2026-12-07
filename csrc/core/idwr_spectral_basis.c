/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: 8D Manifold Holographic Spectral Deduplication —
 * Zero-Calibration Router-Manifold Shared Orthonormal Basis `V_r` + Compact
 * Per-Expert Spectral Quotient `C_e = W_e V_r^T` + Exact Zero-Recompute
 * Orthogonal Residual Upgrade (`csrc/core/idwr_spectral_basis.c`, `REQ-IDWR-70`). */

#include "kont_idwr_spectral_basis.h"
#include "kont_idwr_scheme_abi.h"

#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#if defined(__aarch64__) || defined(__ARM_NEON)
#include <arm_neon.h>
#define SB8_HAS_NEON 1
#else
#define SB8_HAS_NEON 0
#endif

#define SB8_PAGE_ALIGN  16384ULL
#define SB8_GGML_F32    0u
#define SB8_GGML_Q4_0   2u

struct kont_idwr_spectral_bank {
    uint32_t rank_r;
    uint32_t hidden_dim;
    uint32_t rows_per_expert;
    uint32_t full_rows_per_expert;
    uint32_t n_experts_built;
    float   *vr;     /* `[rank_r * hidden_dim]` orthonormal shared basis */
    float   *coeffs; /* `[n_experts_built * rows_per_expert * rank_r]` compact quotients `C_e` */
};

static double sb8_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e3 + (double)ts.tv_nsec * 1e-6;
}

static inline float sb8_fp16_to_f32(uint16_t h) {
    uint32_t s = ((uint32_t)(h & 0x8000u)) << 16;
    uint32_t e = (h >> 10) & 0x1Fu;
    uint32_t m = h & 0x03FFu;
    uint32_t u = 0u;
    if (e == 0u) {
        if (m != 0u) {
            e = 127u - 14u;
            while ((m & 0x0400u) == 0u) { m <<= 1; --e; }
            m &= 0x03FFu;
            u = s | (e << 23) | (m << 13);
        } else {
            u = s;
        }
    } else if (e == 31u) {
        u = s | 0x7F800000u | (m << 13);
    } else {
        u = s | ((e + (127u - 15u)) << 23) | (m << 13);
    }
    float f = 0.0f;
    memcpy(&f, &u, sizeof(f));
    return f;
}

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
 * Lightweight Zero-Copy GGUF Tensor Locator
 * ========================================================================= */
typedef struct { FILE *fp; int ok; } sb8_r_t;
static void sb8_rd(sb8_r_t *r, void *b, size_t n) { if (r->ok && fread(b, 1u, n, r->fp) != n) r->ok = 0; }
static uint32_t sb8_u32(sb8_r_t *r) { uint32_t v = 0u; sb8_rd(r, &v, 4u); return v; }
static uint64_t sb8_u64(sb8_r_t *r) { uint64_t v = 0ULL; sb8_rd(r, &v, 8u); return v; }
static size_t sb8_sc_sz(uint32_t t) {
    switch (t) {
        case 0u: case 1u: case 7u: return 1u;
        case 2u: case 3u: return 2u;
        case 4u: case 5u: case 6u: return 4u;
        case 10u: case 11u: case 12u: return 8u;
        default: return 0u;
    }
}
static void sb8_skip_val(sb8_r_t *r, uint32_t t) {
    size_t s = sb8_sc_sz(t);
    if (s > 0u) { if (r->ok && fseeko(r->fp, (off_t)s, SEEK_CUR) != 0) r->ok = 0; }
    else if (t == 8u) { uint64_t n = sb8_u64(r); if (r->ok && fseeko(r->fp, (off_t)n, SEEK_CUR) != 0) r->ok = 0; }
    else if (t == 9u) {
        uint32_t et = sb8_u32(r); uint64_t ln = sb8_u64(r); size_t es = sb8_sc_sz(et);
        if (es > 0u) { if (r->ok && fseeko(r->fp, (off_t)(ln * (uint64_t)es), SEEK_CUR) != 0) r->ok = 0; }
        else { for (uint64_t i = 0ULL; i < ln && r->ok; ++i) sb8_skip_val(r, et); }
    } else r->ok = 0;
}

typedef struct {
    int      found;
    uint32_t dtype;
    uint64_t dims[4];
    uint32_t ndims;
    uint64_t file_off;
} sb8_tinfo_t;

static int sb8_locate_pair(const char *gguf_path, const char *name_a, const char *name_b,
                           sb8_tinfo_t *out_a, sb8_tinfo_t *out_b) {
    memset(out_a, 0, sizeof(*out_a));
    if (out_b) memset(out_b, 0, sizeof(*out_b));
    FILE *fp = fopen(gguf_path, "rb");
    if (!fp) return 0;
    sb8_r_t r = {fp, 1};
    uint32_t magic = sb8_u32(&r), ver = sb8_u32(&r);
    if (!r.ok || magic != 0x46554747u || ver < 2u || ver > 3u) { fclose(fp); return 0; }
    uint64_t nt = sb8_u64(&r), nkv = sb8_u64(&r), align = 32ULL;

    for (uint64_t i = 0ULL; i < nkv && r.ok; ++i) {
        uint64_t kl = sb8_u64(&r);
        char kb[64];
        int is_a = 0;
        if (kl < sizeof(kb)) {
            sb8_rd(&r, kb, (size_t)kl); kb[kl] = '\0';
            if (strcmp(kb, "general.alignment") == 0) is_a = 1;
        } else if (fseeko(fp, (off_t)kl, SEEK_CUR) != 0) r.ok = 0;
        uint32_t vt = sb8_u32(&r);
        if (is_a && vt == 4u) { uint32_t a = sb8_u32(&r); if (a >= 32u) align = (uint64_t)a; }
        else sb8_skip_val(&r, vt);
    }

    size_t la = name_a ? strlen(name_a) : 0u;
    size_t lb = name_b ? strlen(name_b) : 0u;
    for (uint64_t i = 0ULL; i < nt && r.ok; ++i) {
        uint64_t nl = sb8_u64(&r);
        int ma = 0, mb = 0;
        if (nl < 128ULL && (nl == la || nl == lb)) {
            char nb[128];
            sb8_rd(&r, nb, (size_t)nl); nb[nl] = '\0';
            if (name_a && strcmp(nb, name_a) == 0) ma = 1;
            if (name_b && strcmp(nb, name_b) == 0) mb = 1;
        } else if (fseeko(fp, (off_t)nl, SEEK_CUR) != 0) r.ok = 0;
        uint32_t nd = sb8_u32(&r);
        uint64_t ds[4] = {1, 1, 1, 1};
        for (uint32_t d = 0u; d < nd && r.ok; ++d) {
            uint64_t v = sb8_u64(&r);
            if (d < 4u) ds[d] = v;
        }
        uint32_t tt = sb8_u32(&r);
        uint64_t off = sb8_u64(&r);
        if (ma) { out_a->found = 1; out_a->dtype = tt; out_a->ndims = nd; memcpy(out_a->dims, ds, sizeof(ds)); out_a->file_off = off; }
        if (mb && out_b) { out_b->found = 1; out_b->dtype = tt; out_b->ndims = nd; memcpy(out_b->dims, ds, sizeof(ds)); out_b->file_off = off; }
    }
    off_t hdr_end = ftello(fp);
    fclose(fp);
    if (!r.ok) return 0;
    uint64_t base = (((uint64_t)hdr_end + align - 1ULL) / align) * align;
    if (out_a->found) out_a->file_off += base;
    if (out_b && out_b->found) out_b->file_off += base;
    return out_a->found && (!out_b || out_b->found);
}

/* =========================================================================
 * Pure C11 Cyclic Jacobi Symmetric Eigensolver on `N x N` (`N <= 256`)
 * ========================================================================= */
static void sb8_jacobi_eigen(double *A, double *V, uint32_t n) {
    for (uint32_t i = 0u; i < n; ++i) {
        for (uint32_t j = 0u; j < n; ++j) V[(size_t)i * n + j] = (i == j) ? 1.0 : 0.0;
    }
    for (uint32_t sweep = 0u; sweep < 18u; ++sweep) {
        double off_norm = 0.0;
        for (uint32_t p = 0u; p < n; ++p) {
            for (uint32_t q = p + 1u; q < n; ++q) {
                double apq = A[(size_t)p * n + q];
                off_norm += apq * apq;
            }
        }
        if (off_norm < 1e-18) break;
        for (uint32_t p = 0u; p < n; ++p) {
            for (uint32_t q = p + 1u; q < n; ++q) {
                double apq = A[(size_t)p * n + q];
                if (fabs(apq) < 1e-12) continue;
                double app = A[(size_t)p * n + p];
                double aqq = A[(size_t)q * n + q];
                double tau = (aqq - app) / (2.0 * apq);
                double t = (tau >= 0.0) ? (1.0 / (tau + sqrt(1.0 + tau * tau)))
                                        : (-1.0 / (-tau + sqrt(1.0 + tau * tau)));
                double c = 1.0 / sqrt(1.0 + t * t);
                double s = t * c;
                A[(size_t)p * n + p] = app - t * apq;
                A[(size_t)q * n + q] = aqq + t * apq;
                A[(size_t)p * n + q] = 0.0;
                A[(size_t)q * n + p] = 0.0;
                for (uint32_t r = 0u; r < n; ++r) {
                    if (r == p || r == q) continue;
                    double arp = A[(size_t)r * n + p];
                    double arq = A[(size_t)r * n + q];
                    double nrp = c * arp - s * arq;
                    double nrq = s * arp + c * arq;
                    A[(size_t)r * n + p] = nrp; A[(size_t)p * n + r] = nrp;
                    A[(size_t)r * n + q] = nrq; A[(size_t)q * n + r] = nrq;
                }
                for (uint32_t r = 0u; r < n; ++r) {
                    double vrp = V[(size_t)r * n + p];
                    double vrq = V[(size_t)r * n + q];
                    V[(size_t)r * n + p] = c * vrp - s * vrq;
                    V[(size_t)r * n + q] = s * vrp + c * vrq;
                }
            }
        }
    }
}

/* Shared helper: build orthonormal `V_r` (`rank_r x H`) from any `N x H` matrix `G`
 * via `N x N` Cyclic Jacobi eigendecomposition + 2-pass Modified Gram-Schmidt,
 * then project `n_experts_build` real Q4_0 experts into compact `C_e = W_e V_r^T`. */
static kont_idwr_spectral_bank_t *sb8_build_from_matrix(const char *gguf_path,
                                                        const sb8_tinfo_t *et,
                                                        const float *G,
                                                        uint32_t N_rows,
                                                        uint32_t H,
                                                        uint32_t rank_r,
                                                        uint32_t n_experts_build,
                                                        uint32_t rows_per_expert,
                                                        double t0,
                                                        double out_f64_4[4],
                                                        uint64_t out_u64_6[6]) {
    uint32_t R_exp_full = et ? (uint32_t)et->dims[1] : 0u;
    uint32_t E_tot      = et ? (uint32_t)et->dims[2] : 0u;
    if (et && H != (uint32_t)et->dims[0]) return NULL;
    if ((H % 32u) != 0u || rank_r == 0u || rank_r > N_rows || N_rows > 256u) return NULL;
    if (et && (n_experts_build > E_tot || rows_per_expert > R_exp_full)) return NULL;

    double *K = (double *)calloc((size_t)N_rows * (size_t)N_rows, sizeof(double));
    double *U = (double *)calloc((size_t)N_rows * (size_t)N_rows, sizeof(double));
    if (!K || !U) { free(K); free(U); return NULL; }
    for (uint32_t i = 0u; i < N_rows; ++i) {
        for (uint32_t j = i; j < N_rows; ++j) {
            double d = (double)sb8_dot_f32(G + (size_t)i * H, G + (size_t)j * H, H);
            K[(size_t)i * N_rows + j] = d;
            K[(size_t)j * N_rows + i] = d;
        }
    }
    sb8_jacobi_eigen(K, U, N_rows);

    uint32_t order[256];
    double evals[256];
    double tot_e = 0.0;
    for (uint32_t i = 0u; i < N_rows; ++i) {
        order[i] = i;
        evals[i] = K[(size_t)i * N_rows + i];
        if (evals[i] > 0.0) tot_e += evals[i];
    }
    for (uint32_t i = 0u; i < N_rows; ++i) {
        uint32_t best = i;
        for (uint32_t j = i + 1u; j < N_rows; ++j) {
            if (evals[order[j]] > evals[order[best]]) best = j;
        }
        uint32_t tmp = order[i]; order[i] = order[best]; order[best] = tmp;
    }

    float *vr = (float *)calloc((size_t)rank_r * (size_t)H, sizeof(float));
    if (!vr) { free(K); free(U); return NULL; }

    double top_e = 0.0;
    uint32_t eff_r = 0u;
    for (uint32_t k = 0u; k < rank_r; ++k) {
        uint32_t idx = order[k];
        if (evals[idx] > 0.0) top_e += evals[idx];
        float *vk = vr + (size_t)k * H;
        for (uint32_t i = 0u; i < N_rows; ++i) {
            float uik = (float)U[(size_t)i * N_rows + idx];
            const float *gi = G + (size_t)i * H;
            for (uint32_t d = 0u; d < H; ++d) vk[d] += uik * gi[d];
        }
        for (int pass = 0; pass < 2; ++pass) {
            for (uint32_t prev = 0u; prev < eff_r; ++prev) {
                const float *vp = vr + (size_t)prev * H;
                float proj = sb8_dot_f32(vk, vp, H);
                for (uint32_t d = 0u; d < H; ++d) vk[d] -= proj * vp[d];
            }
        }
        float nrm = sqrtf(sb8_dot_f32(vk, vk, H));
        if (nrm > 1e-6f) {
            float inv = 1.0f / nrm;
            for (uint32_t d = 0u; d < H; ++d) vk[d] *= inv;
            ++eff_r;
        } else {
            /* Deterministic canonical fallback axis if input subspace rank < rank_r */
            memset(vk, 0, (size_t)H * sizeof(float));
            vk[(k * 37u) % H] = 1.0f;
            for (int pass = 0; pass < 2; ++pass) {
                for (uint32_t prev = 0u; prev < eff_r; ++prev) {
                    const float *vp = vr + (size_t)prev * H;
                    float proj = sb8_dot_f32(vk, vp, H);
                    for (uint32_t d = 0u; d < H; ++d) vk[d] -= proj * vp[d];
                }
            }
            float n2 = sqrtf(sb8_dot_f32(vk, vk, H));
            if (n2 > 1e-12f) { float inv = 1.0f / n2; for (uint32_t d = 0u; d < H; ++d) vk[d] *= inv; }
            ++eff_r;
        }
    }
    free(K); free(U);

    double ortho_err = 0.0;
    for (uint32_t i = 0u; i < rank_r; ++i) {
        for (uint32_t j = i; j < rank_r; ++j) {
            double d = (double)sb8_dot_f32(vr + (size_t)i * H, vr + (size_t)j * H, H);
            double err = fabs(d - ((i == j) ? 1.0 : 0.0));
            if (err > ortho_err) ortho_err = err;
        }
    }

    if (!et) {
        kont_idwr_spectral_bank_t *sb = (kont_idwr_spectral_bank_t *)calloc(1u, sizeof(*sb));
        if (!sb) { free(vr); return NULL; }
        sb->rank_r     = rank_r;
        sb->hidden_dim = H;
        sb->vr         = vr;
        out_f64_4[0]   = sb8_now_ms() - t0;
        out_f64_4[1]   = ortho_err;
        out_f64_4[2]   = (tot_e > 1e-12) ? (100.0 * top_e / tot_e) : 0.0;
        out_f64_4[3]   = 1.0;
        out_u64_6[0]   = (uint64_t)rank_r;
        out_u64_6[1]   = (uint64_t)H;
        out_u64_6[2]   = 0ULL;
        out_u64_6[3]   = 0ULL;
        out_u64_6[4]   = ((uint64_t)rank_r * (uint64_t)H * 4ULL + 1023ULL) / 1024ULL;
        out_u64_6[5]   = 0ULL;
        return sb;
    }

    int fd = open(gguf_path, O_RDONLY);
    if (fd < 0) { free(vr); return NULL; }
    uint32_t nb_row = H / 32u;
    uint64_t row_bytes = (uint64_t)nb_row * 18ULL;
    uint64_t exp_bytes = (uint64_t)R_exp_full * row_bytes;
    uint64_t span_bytes = (uint64_t)n_experts_build * exp_bytes;
    uint64_t e_moff  = (et->file_off / SB8_PAGE_ALIGN) * SB8_PAGE_ALIGN;
    uint64_t e_delta = et->file_off - e_moff;
    size_t   e_mlen  = (size_t)(((et->file_off + span_bytes + SB8_PAGE_ALIGN - 1ULL) / SB8_PAGE_ALIGN) * SB8_PAGE_ALIGN - e_moff);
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
    sb->full_rows_per_expert = R_exp_full;
    sb->n_experts_built      = n_experts_build;
    sb->vr                   = vr;
    sb->coeffs               = coeffs;

    uint64_t exp_fp16_bytes = (uint64_t)rows_per_expert * (uint64_t)rank_r * 2ULL;
    uint64_t exp_q4_bytes   = (uint64_t)rows_per_expert * row_bytes;
    out_f64_4[0] = sb8_now_ms() - t0;
    out_f64_4[1] = ortho_err;
    out_f64_4[2] = (tot_e > 1e-12) ? (100.0 * top_e / tot_e) : 0.0;
    out_f64_4[3] = (exp_fp16_bytes > 0ULL) ? ((double)exp_q4_bytes / (double)exp_fp16_bytes) : 1.0;

    out_u64_6[0] = (uint64_t)rank_r;
    out_u64_6[1] = (uint64_t)H;
    out_u64_6[2] = (uint64_t)rows_per_expert;
    out_u64_6[3] = (uint64_t)n_experts_build;
    out_u64_6[4] = (exp_fp16_bytes + 1023ULL) / 1024ULL;
    out_u64_6[5] = (exp_q4_bytes + 1023ULL) / 1024ULL;
    return sb;
}

/* =========================================================================
 * 1. Build Zero-Calibration Router-Manifold & Online Context Spectral Banks
 * ========================================================================= */
static kont_idwr_spectral_bank_t *sb8_build_from_pair(const char *gguf_path,
                                                      const sb8_tinfo_t *rt,
                                                      const sb8_tinfo_t *et,
                                                      uint32_t rank_r,
                                                      uint32_t n_experts_build,
                                                      uint32_t rows_per_expert,
                                                      double t0,
                                                      double out_f64_4[4],
                                                      uint64_t out_u64_6[6]) {
    if (rt->dtype != SB8_GGML_F32 || et->dtype != SB8_GGML_Q4_0) return NULL;
    uint32_t H = (uint32_t)rt->dims[0], E_router = (uint32_t)rt->dims[1];
    int fd = open(gguf_path, O_RDONLY);
    if (fd < 0) return NULL;
    uint64_t r_bytes = (uint64_t)E_router * (uint64_t)H * 4ULL;
    uint64_t r_moff  = (rt->file_off / SB8_PAGE_ALIGN) * SB8_PAGE_ALIGN;
    uint64_t r_delta = rt->file_off - r_moff;
    size_t   r_mlen  = (size_t)(((rt->file_off + r_bytes + SB8_PAGE_ALIGN - 1ULL) / SB8_PAGE_ALIGN) * SB8_PAGE_ALIGN - r_moff);
    void *rmap = mmap(NULL, r_mlen, PROT_READ, MAP_SHARED, fd, (off_t)r_moff);
    close(fd);
    if (rmap == MAP_FAILED || !rmap) return NULL;
    const float *G = (const float *)((const uint8_t *)rmap + r_delta);
    kont_idwr_spectral_bank_t *sb = sb8_build_from_matrix(
        gguf_path, et, G, E_router, H, rank_r, n_experts_build, rows_per_expert, t0, out_f64_4, out_u64_6);
    (void)madvise(rmap, r_mlen, MADV_DONTNEED);
    (void)munmap(rmap, r_mlen);
    return sb;
}

kont_idwr_spectral_bank_t *kont_idwr_spectral_bank_build_at_offsets(const char *gguf_path,
                                                                    const uint64_t meta_u64_10[10],
                                                                    uint32_t rank_r,
                                                                    uint32_t n_experts_build,
                                                                    uint32_t rows_per_expert,
                                                                    double out_f64_4[4],
                                                                    uint64_t out_u64_6[6]) {
    if (!gguf_path || !meta_u64_10 || !out_f64_4 || !out_u64_6) return NULL;
    double t0 = sb8_now_ms();
    sb8_tinfo_t rt, et;
    memset(&rt, 0, sizeof(rt)); memset(&et, 0, sizeof(et));
    rt.found = 1; rt.file_off = meta_u64_10[0]; rt.dims[0] = meta_u64_10[1]; rt.dims[1] = meta_u64_10[2];
    rt.dtype = (uint32_t)meta_u64_10[3]; rt.ndims = 2u;
    et.found = 1; et.file_off = meta_u64_10[5]; et.dims[0] = meta_u64_10[6]; et.dims[1] = meta_u64_10[7];
    et.dims[2] = meta_u64_10[8]; et.dtype = (uint32_t)meta_u64_10[9]; et.ndims = 3u;
    return sb8_build_from_pair(gguf_path, &rt, &et, rank_r, n_experts_build, rows_per_expert, t0, out_f64_4, out_u64_6);
}

kont_idwr_spectral_bank_t *kont_idwr_spectral_bank_build(const char *gguf_path,
                                                         const char *router_tensor_name,
                                                         const char *exps_tensor_name,
                                                         uint32_t rank_r,
                                                         uint32_t n_experts_build,
                                                         uint32_t rows_per_expert,
                                                         double out_f64_4[4],
                                                         uint64_t out_u64_6[6]) {
    if (!gguf_path || !router_tensor_name || !exps_tensor_name || !out_f64_4 || !out_u64_6) return NULL;
    double t0 = sb8_now_ms();
    sb8_tinfo_t rt, et;
    if (!sb8_locate_pair(gguf_path, router_tensor_name, exps_tensor_name, &rt, &et)) return NULL;
    return sb8_build_from_pair(gguf_path, &rt, &et, rank_r, n_experts_build, rows_per_expert, t0, out_f64_4, out_u64_6);
}

kont_idwr_spectral_bank_t *kont_idwr_spectral_bank_build_from_context(
    const char *gguf_path,
    const char *exps_tensor_name,
    const float *ctx_x_f32,
    uint32_t n_ctx_tokens,
    uint32_t rank_r,
    uint32_t n_experts_build,
    uint32_t rows_per_expert,
    double out_f64_4[4],
    uint64_t out_u64_6[6]) {
    if (!gguf_path || !exps_tensor_name || !ctx_x_f32 || n_ctx_tokens == 0u ||
        !out_f64_4 || !out_u64_6) return NULL;
    double t0 = sb8_now_ms();
    sb8_tinfo_t et;
    if (!sb8_locate_pair(gguf_path, exps_tensor_name, NULL, &et, NULL)) return NULL;
    if (et.dtype != SB8_GGML_Q4_0) return NULL;
    return sb8_build_from_matrix(
        gguf_path, &et, ctx_x_f32, n_ctx_tokens, (uint32_t)et.dims[0],
        rank_r, n_experts_build, rows_per_expert, t0, out_f64_4, out_u64_6);
}

kont_idwr_spectral_bank_t *kont_idwr_spectral_bank_build_basis_only(
    const float *ctx_x_f32,
    uint32_t n_ctx_tokens,
    uint32_t hidden_dim,
    uint32_t rank_r,
    double out_f64_4[4],
    uint64_t out_u64_6[6]) {
    if (!ctx_x_f32 || n_ctx_tokens == 0u || hidden_dim == 0u ||
        !out_f64_4 || !out_u64_6) return NULL;
    double t0 = sb8_now_ms();
    return sb8_build_from_matrix(
        NULL, NULL, ctx_x_f32, n_ctx_tokens, hidden_dim,
        rank_r, 0u, 0u, t0, out_f64_4, out_u64_6);
}

void kont_idwr_spectral_bank_close(kont_idwr_spectral_bank_t *sb) {
    if (!sb) return;
    free(sb->vr);
    free(sb->coeffs);
    free(sb);
}

int32_t kont_idwr_spectral_bank_raw_vr(const kont_idwr_spectral_bank_t *sb,
                                       const float **out_vr,
                                       uint32_t *out_rank_r,
                                       uint32_t *out_hidden_dim) {
    if (!sb || !sb->vr) return 0;
    if (out_vr)         *out_vr         = sb->vr;
    if (out_rank_r)     *out_rank_r     = sb->rank_r;
    if (out_hidden_dim) *out_hidden_dim = sb->hidden_dim;
    return 1;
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
    if (!sb || expert_idx >= sb->n_experts_built || !x_f32 || !out_y_par_f32 ||
        !out_z_f32 || !out_f64_4 || !out_u64_6 || wave_tokens == 0u) return 0;

    uint32_t R = sb->rank_r, H = sb->hidden_dim, M = sb->rows_per_expert;
    double t0 = sb8_now_ms();
    /* Step 1: Shared basis projection `z[b, k] = dot(v_k, x[b])` */
    for (uint32_t b = 0u; b < wave_tokens; ++b) {
        const float *xb = x_f32 + (size_t)b * H;
        float *zb = out_z_f32 + (size_t)b * R;
        for (uint32_t k = 0u; k < R; ++k) {
            zb[k] = sb8_dot_f32(sb->vr + (size_t)k * H, xb, H);
        }
    }
    double proj_ms = sb8_now_ms() - t0;

    /* Step 2: Compact quotient matmul `y_par[b, r] = dot(C_e[r], z[b])` */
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
                                              const char *exps_tensor_name,
                                              uint32_t expert_idx,
                                              const float *x_f32,
                                              const float *z_f32,
                                              uint32_t dirty_mask_u32,
                                              uint32_t wave_tokens,
                                              float *io_y_f32,
                                              double out_f64_4[4],
                                              uint64_t out_u64_6[6]) {
    if (!sb || !gguf_path || !exps_tensor_name || expert_idx >= sb->n_experts_built ||
        !x_f32 || !z_f32 || !io_y_f32 || !out_f64_4 || !out_u64_6 ||
        wave_tokens == 0u || wave_tokens > 32u) return 0;

    uint32_t dirty_idx[32], n_dirty = 0u;
    for (uint32_t b = 0u; b < wave_tokens; ++b) {
        if ((dirty_mask_u32 >> b) & 1u) dirty_idx[n_dirty++] = b;
    }
    if (n_dirty == 0u) return 0;

    sb8_tinfo_t et;
    if (!sb8_locate_pair(gguf_path, exps_tensor_name, NULL, &et, NULL)) return 0;
    if (et.dtype != SB8_GGML_Q4_0) return 0;

    uint32_t R = sb->rank_r, H = sb->hidden_dim, M = sb->rows_per_expert;
    uint32_t nb_row = H / 32u;
    uint64_t row_bytes = (uint64_t)nb_row * 18ULL;
    uint64_t exp_bytes = (uint64_t)sb->full_rows_per_expert * row_bytes;
    uint64_t slice_off = et.file_off + (uint64_t)expert_idx * exp_bytes;
    uint64_t slice_len = (uint64_t)M * row_bytes;

    double t0 = sb8_now_ms();
    /* Compute exact orthogonal input residual `x_perp = x - V_r^T z` for dirty slots ONLY */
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

    /* Stream ONLY `W_e * x_perp` for dirty slots and add in-place (`0` manifold recompute!) */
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
    out_u64_6[3] = 0ULL; /* ZERO manifold recomputation! */
    out_u64_6[4] = 0ULL; /* 0 B MAP_ANON */
    out_u64_6[5] = nan_inf;
    return 1;
}
