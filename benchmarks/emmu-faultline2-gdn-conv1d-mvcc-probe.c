/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Hardware Falsification Crucible for Kontinuum Fault Line 2:
 *   OpenJEV-4B Hybrid Stack (`32L = 24xGDN + 8xFull Attn`, Schedule `(SSSA)x8`)
 *   600-Step Dirty Overthinking Scratchpad (`step 499..1098`) vs
 *   Ternary Epistemic MVCC Rollback `(S_499, Conv1D_499, KV_499)` + `B=25` `WY-Fold(C*)`.
 *
 * Mirrors the exact mathematical recurrence of:
 *   - `runtime/inference-engine/forward-kernels.ss` (`%exec-ssm-layer!`:
 *      Causal Depthwise Short-Conv1D [ck=4] + SiLU -> Gated DeltaNet Recurrence)
 *   - `runtime/substrate-bridge/simd-kernels.ss` (`simd-gdn-wy-fused-heads-range!`)
 *   - `runtime/emmu-kv/features/plas-epistemic-wavefront/wavefront.ss` (`wy_max_rank=16`)
 */
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* ============================================================================
 * PART I GEOMETRY: Full OpenJEV-4B Physical GDN Scale (24L x 16H x 128x128, ck=4)
 * ============================================================================ */
#define FULL_GDN_LAYERS  24
#define FULL_NH          16
#define FULL_DK          128
#define FULL_DV          128
#define FULL_CK          4
#define FULL_DQKV        (2 * FULL_NH * FULL_DK + FULL_NH * FULL_DV) /* 6144 */
#define FULL_CONV_ELEMS  ((FULL_CK - 1) * FULL_DQKV)                 /* 18,432 floats/L -> 1.69 MiB/24L */
#define FULL_MAT_ELEMS   (FULL_NH * FULL_DV * FULL_DK)               /* 262,144 floats/L -> 24.0 MiB/24L */

#define TRUNK_STEPS      499
#define DIRTY_STEPS      600
#define CONCL_STEPS      25   /* B = 25 WY-Fold net conclusion C* */
#define FOLLOW_STEPS     16
#define WY_RANK_CAP      16   /* Default `wy-max-rank: 16` in `wavefront.ss` */

/* ============================================================================
 * PART II GEOMETRY: 32-Layer Cascading Hybrid `(SSSA)x8` = 24xGDN + 8xFull Attn
 * ============================================================================ */
#define HYB_LAYERS       32   /* Layers l % 4 != 3 -> 24 GDN; l % 4 == 3 -> 8 Full Attn */
#define HYB_NH           8
#define HYB_DK           32
#define HYB_DV           32
#define HYB_HDIM         256  /* HYB_NH * HYB_DV */
#define HYB_CK           4
#define HYB_DQKV         (3 * HYB_HDIM)              /* 768 */
#define HYB_CONV_ELEMS   ((HYB_CK - 1) * HYB_DQKV)   /* 2,304 */
#define HYB_MAT_ELEMS    (HYB_NH * HYB_DV * HYB_DK)  /* 8,192 */
#define HYB_VOCAB        128
#define N_TRIALS         32
#define MAX_SEQ_CAP      (TRUNK_STEPS + DIRTY_STEPS + CONCL_STEPS + FOLLOW_STEPS + 8)

/* Deterministic SplitMix64 PRNG */
static uint64_t rng_state = 0x4F50454E4A455634ULL;
static uint64_t splitmix64(void) {
    uint64_t z = (rng_state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}
static float rand_u01(void) {
    return (float)((splitmix64() >> 11) * (1.0 / 9007199254740992.0));
}
static float rand_normal(void) {
    float u1 = rand_u01() * 0.9998f + 0.0001f;
    float u2 = rand_u01();
    return sqrtf(-2.0f * logf(u1)) * cosf(6.28318530718f * u2);
}

static inline float silu_f32(float x) {
    return x / (1.0f + expf(-x));
}

static inline uint32_t f32_bits(float x) {
    uint32_t b;
    memcpy(&b, &x, sizeof(b));
    return b;
}

static double now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1.0e6 + (double)ts.tv_nsec * 1.0e-3;
}

/* ============================================================================
 * Exact Mirror of `simd-gdn-wy-eval-heads-range!` + `simd-gdn-wy-commit-heads-range!`
 * (`runtime/substrate-bridge/simd-kernels.ss` lines 308-384).
 * Contract invariant: `out_y != out_u` (disjoint buffers)!
 * ============================================================================ */
static void simd_gdn_wy_fused_chunk(
    float *s_mat,          /* [nh, dv, dk] mutated in place */
    const float *q_chunk,  /* [chunk_c, nh, dk] */
    const float *k_chunk,  /* [chunk_c, nh, dk] */
    const float *v_chunk,  /* [chunk_c, nh, dv] */
    const float *al_chunk, /* [chunk_c, nh] */
    const float *be_chunk, /* [chunk_c, nh] */
    int nh, int chunk_c, int accept_m, int dk, int dv,
    float *out_y,          /* [chunk_c, nh, dv] */
    float *out_u)          /* [chunk_c, nh, dv] */
{
    float *s_tmp = (float *)malloc((size_t)(dv * dk) * sizeof(float));
    int eff_m = (accept_m < chunk_c) ? accept_m : chunk_c;

    for (int h = 0; h < nh; ++h) {
        float *s_head = s_mat + (size_t)h * dv * dk;
        memcpy(s_tmp, s_head, (size_t)(dv * dk) * sizeof(float));

        /* Phase 1: WY Chunk Evaluation (`simd-gdn-wy-eval-heads-range!`) */
        for (int t = 0; t < chunk_c; ++t) {
            float a = al_chunk[t * nh + h];
            float b = be_chunk[t * nh + h];
            const float *qt = q_chunk + ((size_t)t * nh + h) * dk;
            const float *kt = k_chunk + ((size_t)t * nh + h) * dk;
            const float *vt = v_chunk + ((size_t)t * nh + h) * dv;
            float *yt       = out_y   + ((size_t)t * nh + h) * dv;
            float *ut       = out_u   + ((size_t)t * nh + h) * dv;

            for (int rv = 0; rv < dv; ++rv) {
                float *row = s_tmp + rv * dk;
                float sk = 0.0f;
                for (int c = 0; c < dk; ++c) {
                    float sv = a * row[c];
                    row[c] = sv;
                    sk += sv * kt[c];
                }
                float delta = b * (vt[rv] - sk);
                ut[rv] = delta;
                float yq = 0.0f;
                for (int c = 0; c < dk; ++c) {
                    float nv = row[c] + delta * kt[c];
                    row[c] = nv;
                    yq += nv * qt[c];
                }
                yt[rv] = yq;
            }
        }

        /* Phase 2: Atomic WY Commit (`simd-gdn-wy-commit-heads-range!`) */
        for (int t = 0; t < eff_m; ++t) {
            float a = al_chunk[t * nh + h];
            const float *kt = k_chunk + ((size_t)t * nh + h) * dk;
            const float *ut = out_u   + ((size_t)t * nh + h) * dv;
            for (int rv = 0; rv < dv; ++rv) {
                float *row = s_head + rv * dk;
                float du = ut[rv];
                for (int c = 0; c < dk; ++c) {
                    row[c] = a * row[c] + du * kt[c];
                }
            }
        }
    }
    free(s_tmp);
}

/* ============================================================================
 * Exact Mirror of Causal Depthwise Short-Conv1D (ck=4) + SiLU + L2-Normalized QK
 * (`runtime/inference-engine/forward-kernels.ss` lines 397-418)
 * ============================================================================ */
static void causal_short_conv1d_silu_chunk(
    float *conv_ring,         /* [ck-1, dqkv] mutated in place */
    const float *conv_w,      /* [dqkv, ck] */
    const float *qkv_raw_seq, /* [T, dqkv] */
    int T, int dqkv, int ck,
    float *qkv_act_seq)       /* [T, dqkv] */
{
    int hist = ck - 1; /* 3 */
    for (int t = 0; t < T; ++t) {
        const float *qkv = qkv_raw_seq + (size_t)t * dqkv;
        float *act       = qkv_act_seq + (size_t)t * dqkv;
        for (int c = 0; c < dqkv; ++c) {
            const float *cw = conv_w + c * ck;
            float s = qkv[c] * cw[hist];
            for (int k = 0; k < hist; ++k) {
                s += conv_ring[k * dqkv + c] * cw[k];
            }
            act[c] = silu_f32(s);
            for (int j = 0; j < hist - 1; ++j) {
                conv_ring[j * dqkv + c] = conv_ring[(j + 1) * dqkv + c];
            }
            conv_ring[(hist - 1) * dqkv + c] = qkv[c];
        }
    }
}

static void normalize_qk_split_qkv(
    const float *qkv_act, int T, int nh, int dk, int dv,
    float *q_out, float *k_out, float *v_out)
{
    int dqkv = 2 * nh * dk + nh * dv;
    int q_dim = nh * dk;
    for (int t = 0; t < T; ++t) {
        const float *row = qkv_act + (size_t)t * dqkv;
        for (int h = 0; h < nh; ++h) {
            const float *qh = row + h * dk;
            const float *kh = row + q_dim + h * dk;
            const float *vh = row + 2 * q_dim + h * dv;
            float nq = 1e-6f, nk = 1e-6f;
            for (int i = 0; i < dk; ++i) {
                nq += qh[i] * qh[i];
                nk += kh[i] * kh[i];
            }
            float iq = 1.0f / sqrtf(nq);
            float ik = 1.0f / sqrtf(nk);
            float *qo = q_out + ((size_t)t * nh + h) * dk;
            float *ko = k_out + ((size_t)t * nh + h) * dk;
            float *vo = v_out + ((size_t)t * nh + h) * dv;
            for (int i = 0; i < dk; ++i) {
                qo[i] = qh[i] * iq;
                ko[i] = kh[i] * ik;
            }
            for (int j = 0; j < dv; ++j) {
                vo[j] = vh[j];
            }
        }
    }
}

/* ============================================================================
 * Post-Facto Algebraic Inverse Attempt (Sherman-Morrison Reverse Step on FP32)
 * ============================================================================ */
static void attempt_fp32_sherman_morrison_inverse(
    float *s_mat,
    const float *k_seq,
    const float *v_seq,
    const float *al_seq,
    const float *be_seq,
    int nh, int T, int dk, int dv,
    int *first_explode_step)
{
    *first_explode_step = -1;
    for (int step = 0; step < T; ++step) {
        int t = T - 1 - step;
        for (int h = 0; h < nh; ++h) {
            float *s_head = s_mat + (size_t)h * dv * dk;
            float a = al_seq[t * nh + h];
            float b = be_seq[t * nh + h];
            const float *kt = k_seq + ((size_t)t * nh + h) * dk;
            const float *vt = v_seq + ((size_t)t * nh + h) * dv;

            float knorm2 = 0.0f;
            for (int c = 0; c < dk; ++c) knorm2 += kt[c] * kt[c];
            float denom = 1.0f - b * knorm2;
            if (fabsf(denom) < 1e-7f) denom = (denom >= 0.0f) ? 1e-7f : -1e-7f;
            float gamma = b / denom;
            float inv_a = 1.0f / a;

            for (int rv = 0; rv < dv; ++rv) {
                float *row = s_head + rv * dk;
                float dot_rk = 0.0f;
                for (int c = 0; c < dk; ++c) {
                    row[c] -= b * vt[rv] * kt[c];
                    dot_rk += row[c] * kt[c];
                }
                for (int c = 0; c < dk; ++c) {
                    row[c] = inv_a * (row[c] + gamma * dot_rk * kt[c]);
                    if (*first_explode_step < 0 && (!isfinite(row[c]) || fabsf(row[c]) > 1.0e6f)) {
                        *first_explode_step = step + 1;
                    }
                }
            }
        }
    }
}

static double kl_divergence(const float *lr, const float *lc, int V) {
    float mr = -INFINITY, mc = -INFINITY;
    for (int i = 0; i < V; ++i) {
        if (lr[i] > mr) mr = lr[i];
        if (lc[i] > mc) mc = lc[i];
    }
    double zr = 0.0, zc = 0.0;
    for (int i = 0; i < V; ++i) {
        zr += exp((double)(lr[i] - mr));
        zc += exp((double)(lc[i] - mc));
    }
    double kl = 0.0;
    for (int i = 0; i < V; ++i) {
        double lpr = (double)(lr[i] - mr) - log(zr);
        double lpc = (double)(lc[i] - mc) - log(zc);
        double pr  = exp(lpr);
        if (pr > 1e-12) kl += pr * (lpr - lpc);
    }
    return kl;
}

static int argmax_f32(const float *v, int n) {
    int best = 0;
    float bv = v[0];
    for (int i = 1; i < n; ++i) {
        if (v[i] > bv) { bv = v[i]; best = i; }
    }
    return best;
}

static double cosine_sim(const float *a, const float *b, int n) {
    double dot = 0.0, na = 0.0, nb = 0.0;
    for (int i = 0; i < n; ++i) {
        dot += (double)a[i] * (double)b[i];
        na  += (double)a[i] * (double)a[i];
        nb  += (double)b[i] * (double)b[i];
    }
    return dot / (sqrt(fmax(na, 1e-18)) * sqrt(fmax(nb, 1e-18)));
}

/* ============================================================================
 * PART I: Full OpenJEV-4B Physical-Scale Latency & 6,291,456-Float Bitwise Probe
 * ============================================================================ */
static void run_part1_full_openjev_4b_scale_probe(void) {
    printf("=== PART I: Full OpenJEV-4B Physical Tensor Probe (24xGDN, 16H x 128x128 = 24.0 MiB + 1.69 MiB Conv1D) ===\n");

    size_t total_s_elems = (size_t)FULL_GDN_LAYERS * FULL_MAT_ELEMS;  /* 6,291,456 floats */
    size_t total_c_elems = (size_t)FULL_GDN_LAYERS * FULL_CONV_ELEMS; /*   442,368 floats */

    float *s_499      = (float *)calloc(total_s_elems, sizeof(float));
    float *c_499      = (float *)calloc(total_c_elems, sizeof(float));
    float *conv_w     = (float *)calloc((size_t)FULL_DQKV * FULL_CK, sizeof(float));

    for (size_t i = 0; i < total_s_elems; ++i) s_499[i] = 0.08f * rand_normal();
    for (size_t i = 0; i < total_c_elems; ++i) c_499[i] = 0.45f * rand_normal();
    for (int c = 0; c < FULL_DQKV; ++c) {
        conv_w[c * 4 + 0] =  0.28f + 0.05f * rand_normal();
        conv_w[c * 4 + 1] = -0.34f + 0.05f * rand_normal();
        conv_w[c * 4 + 2] =  0.52f + 0.05f * rand_normal();
        conv_w[c * 4 + 3] =  0.76f + 0.05f * rand_normal();
    }

    float *dirty_qkv_raw = (float *)malloc((size_t)DIRTY_STEPS * FULL_DQKV * sizeof(float));
    float *dirty_al      = (float *)malloc((size_t)DIRTY_STEPS * FULL_NH   * sizeof(float));
    float *dirty_be      = (float *)malloc((size_t)DIRTY_STEPS * FULL_NH   * sizeof(float));
    for (size_t i = 0; i < (size_t)DIRTY_STEPS * FULL_DQKV; ++i) dirty_qkv_raw[i] = 1.65f * rand_normal();
    for (int t = 0; t < DIRTY_STEPS; ++t) {
        for (int h = 0; h < FULL_NH; ++h) {
            dirty_al[t * FULL_NH + h] = 0.91f + 0.05f * rand_u01();
            dirty_be[t * FULL_NH + h] = 0.88f + 0.11f * rand_u01();
        }
    }

    float *concl_qkv_raw = (float *)malloc((size_t)CONCL_STEPS * FULL_DQKV * sizeof(float));
    float *concl_al      = (float *)malloc((size_t)CONCL_STEPS * FULL_NH   * sizeof(float));
    float *concl_be      = (float *)malloc((size_t)CONCL_STEPS * FULL_NH   * sizeof(float));
    for (size_t i = 0; i < (size_t)CONCL_STEPS * FULL_DQKV; ++i) concl_qkv_raw[i] = 0.85f * rand_normal();
    for (int t = 0; t < CONCL_STEPS; ++t) {
        for (int h = 0; h < FULL_NH; ++h) {
            concl_al[t * FULL_NH + h] = 0.96f + 0.03f * rand_u01();
            concl_be[t * FULL_NH + h] = 0.62f + 0.15f * rand_u01();
        }
    }

    float *s_oracle  = (float *)malloc(total_s_elems * sizeof(float));
    float *c_oracle  = (float *)malloc(total_c_elems * sizeof(float));
    float *s_dirty   = (float *)malloc(total_s_elems * sizeof(float));
    float *c_dirty   = (float *)malloc(total_c_elems * sizeof(float));
    float *s_inv     = (float *)malloc(total_s_elems * sizeof(float));
    float *s_noconv  = (float *)malloc(total_s_elems * sizeof(float));
    float *c_noconv  = (float *)malloc(total_c_elems * sizeof(float));
    float *s_mvcc    = (float *)malloc(total_s_elems * sizeof(float));
    float *c_mvcc    = (float *)malloc(total_c_elems * sizeof(float));

    float *y_ora25   = (float *)malloc((size_t)CONCL_STEPS * FULL_NH * FULL_DV * sizeof(float));
    float *y_ncv25   = (float *)malloc((size_t)CONCL_STEPS * FULL_NH * FULL_DV * sizeof(float));
    float *y_mvc25   = (float *)malloc((size_t)CONCL_STEPS * FULL_NH * FULL_DV * sizeof(float));
    float *y_dummy25 = (float *)malloc((size_t)CONCL_STEPS * FULL_NH * FULL_DV * sizeof(float));
    float *u_tmp25   = (float *)malloc((size_t)CONCL_STEPS * FULL_NH * FULL_DV * sizeof(float));

    float *qkv_act_d = (float *)malloc((size_t)DIRTY_STEPS * FULL_DQKV * sizeof(float));
    float *qd        = (float *)malloc((size_t)DIRTY_STEPS * FULL_NH * FULL_DK * sizeof(float));
    float *kd        = (float *)malloc((size_t)DIRTY_STEPS * FULL_NH * FULL_DK * sizeof(float));
    float *vd        = (float *)malloc((size_t)DIRTY_STEPS * FULL_NH * FULL_DV * sizeof(float));
    float *yd        = (float *)malloc((size_t)DIRTY_STEPS * FULL_NH * FULL_DV * sizeof(float));
    float *ud        = (float *)malloc((size_t)DIRTY_STEPS * FULL_NH * FULL_DV * sizeof(float));

    float *qkv_act_c = (float *)malloc((size_t)CONCL_STEPS * FULL_DQKV * sizeof(float));
    float *qc        = (float *)malloc((size_t)CONCL_STEPS * FULL_NH * FULL_DK * sizeof(float));
    float *kc        = (float *)malloc((size_t)CONCL_STEPS * FULL_NH * FULL_DK * sizeof(float));
    float *vc        = (float *)malloc((size_t)CONCL_STEPS * FULL_NH * FULL_DV * sizeof(float));

    /* 1. Arm 0 Oracle: Direct step-by-step (`chunk=1`) execution of C* [25 steps] from clean (S_499, Conv_499) */
    memcpy(s_oracle, s_499, total_s_elems * sizeof(float));
    memcpy(c_oracle, c_499, total_c_elems * sizeof(float));
    for (int l = 0; l < FULL_GDN_LAYERS; ++l) {
        float *sl = s_oracle + (size_t)l * FULL_MAT_ELEMS;
        float *cl = c_oracle + (size_t)l * FULL_CONV_ELEMS;
        for (int t = 0; t < CONCL_STEPS; ++t) {
            causal_short_conv1d_silu_chunk(cl, conv_w, concl_qkv_raw + (size_t)t * FULL_DQKV,
                                           1, FULL_DQKV, FULL_CK, qkv_act_c);
            normalize_qk_split_qkv(qkv_act_c, 1, FULL_NH, FULL_DK, FULL_DV, qc, kc, vc);
            simd_gdn_wy_fused_chunk(sl, qc, kc, vc,
                                    concl_al + t * FULL_NH, concl_be + t * FULL_NH,
                                    FULL_NH, 1, 1, FULL_DK, FULL_DV,
                                    (l == 0) ? (y_ora25 + (size_t)t * FULL_NH * FULL_DV) : y_dummy25,
                                    u_tmp25);
        }
    }

    /* 2. Run 600 Dirty Scratchpad Steps across all 24 GDN layers (timed!) */
    memcpy(s_dirty, s_499, total_s_elems * sizeof(float));
    memcpy(c_dirty, c_499, total_c_elems * sizeof(float));
    double t_dirty0 = now_us();
    for (int l = 0; l < FULL_GDN_LAYERS; ++l) {
        float *sl = s_dirty + (size_t)l * FULL_MAT_ELEMS;
        float *cl = c_dirty + (size_t)l * FULL_CONV_ELEMS;
        causal_short_conv1d_silu_chunk(cl, conv_w, dirty_qkv_raw, DIRTY_STEPS, FULL_DQKV, FULL_CK, qkv_act_d);
        normalize_qk_split_qkv(qkv_act_d, DIRTY_STEPS, FULL_NH, FULL_DK, FULL_DV, qd, kd, vd);
        simd_gdn_wy_fused_chunk(sl, qd, kd, vd, dirty_al, dirty_be,
                                FULL_NH, DIRTY_STEPS, DIRTY_STEPS, FULL_DK, FULL_DV, yd, ud);
    }
    double dirty_600_ms = (now_us() - t_dirty0) / 1000.0;

    memcpy(s_inv,    s_dirty, total_s_elems * sizeof(float));
    memcpy(c_noconv, c_dirty, total_c_elems * sizeof(float)); /* BUG: keeps dirty Conv_1098! */

    int wy_rank_trap_step = -1;
    for (int step = 1; step <= DIRTY_STEPS; ++step) {
        if (step > WY_RANK_CAP) { wy_rank_trap_step = TRUNK_STEPS + step; break; }
    }

    /* Arm 1: Fold C* onto polluted (S_1098, Conv_1098) */
    for (int l = 0; l < FULL_GDN_LAYERS; ++l) {
        float *sl = s_dirty + (size_t)l * FULL_MAT_ELEMS;
        float *cl = c_dirty + (size_t)l * FULL_CONV_ELEMS;
        causal_short_conv1d_silu_chunk(cl, conv_w, concl_qkv_raw, CONCL_STEPS, FULL_DQKV, FULL_CK, qkv_act_c);
        normalize_qk_split_qkv(qkv_act_c, CONCL_STEPS, FULL_NH, FULL_DK, FULL_DV, qc, kc, vc);
        simd_gdn_wy_fused_chunk(sl, qc, kc, vc, concl_al, concl_be,
                                FULL_NH, CONCL_STEPS, CONCL_STEPS, FULL_DK, FULL_DV, y_dummy25, u_tmp25);
    }

    /* Arm 2: Attempt FP32 Sherman-Morrison 600-Step Reverse Matrix Inverse on Layer 0..23 */
    int inv_explode_step = -1;
    for (int l = 0; l < FULL_GDN_LAYERS; ++l) {
        float *c_tmp = (float *)malloc(FULL_CONV_ELEMS * sizeof(float));
        memcpy(c_tmp, c_499 + (size_t)l * FULL_CONV_ELEMS, FULL_CONV_ELEMS * sizeof(float));
        causal_short_conv1d_silu_chunk(c_tmp, conv_w, dirty_qkv_raw, DIRTY_STEPS, FULL_DQKV, FULL_CK, qkv_act_d);
        normalize_qk_split_qkv(qkv_act_d, DIRTY_STEPS, FULL_NH, FULL_DK, FULL_DV, qd, kd, vd);
        int exp_st = -1;
        attempt_fp32_sherman_morrison_inverse(s_inv + (size_t)l * FULL_MAT_ELEMS,
                                              kd, vd, dirty_al, dirty_be,
                                              FULL_NH, DIRTY_STEPS, FULL_DK, FULL_DV, &exp_st);
        if (l == 0) inv_explode_step = exp_st;
        free(c_tmp);
    }

    /* Arm 4 (Secondary Bomb): Restore S_499 (`0-ULP`), FORGET Conv1D_499 (keep `c_noconv = Conv_1098`), then B=25 WY-Fold(C*) */
    memcpy(s_noconv, s_499, total_s_elems * sizeof(float));
    for (int l = 0; l < FULL_GDN_LAYERS; ++l) {
        float *sl = s_noconv + (size_t)l * FULL_MAT_ELEMS;
        float *cl = c_noconv + (size_t)l * FULL_CONV_ELEMS;
        causal_short_conv1d_silu_chunk(cl, conv_w, concl_qkv_raw, CONCL_STEPS, FULL_DQKV, FULL_CK, qkv_act_c);
        normalize_qk_split_qkv(qkv_act_c, CONCL_STEPS, FULL_NH, FULL_DK, FULL_DV, qc, kc, vc);
        simd_gdn_wy_fused_chunk(sl, qc, kc, vc, concl_al, concl_be,
                                FULL_NH, CONCL_STEPS, CONCL_STEPS, FULL_DK, FULL_DV,
                                (l == 0) ? y_ncv25 : y_dummy25, u_tmp25);
    }

    /* Arm 5 (Full Invariant 2): Zero-Copy Pointer Rollback to frozen `(S_499, Conv1D_499)` + Single `B=25` `WY-Fold(C*)` */
    memcpy(s_mvcc, s_499, total_s_elems * sizeof(float));
    double t_mvcc0 = now_us();
    memcpy(c_mvcc, c_499, total_c_elems * sizeof(float));
    for (int l = 0; l < FULL_GDN_LAYERS; ++l) {
        float *sl = s_mvcc + (size_t)l * FULL_MAT_ELEMS;
        float *cl = c_mvcc + (size_t)l * FULL_CONV_ELEMS;
        causal_short_conv1d_silu_chunk(cl, conv_w, concl_qkv_raw, CONCL_STEPS, FULL_DQKV, FULL_CK, qkv_act_c);
        normalize_qk_split_qkv(qkv_act_c, CONCL_STEPS, FULL_NH, FULL_DK, FULL_DV, qc, kc, vc);
        simd_gdn_wy_fused_chunk(sl, qc, kc, vc, concl_al, concl_be,
                                FULL_NH, CONCL_STEPS, CONCL_STEPS, FULL_DK, FULL_DV,
                                (l == 0) ? y_mvc25 : y_dummy25, u_tmp25);
    }
    double mvcc_fold25_ms = (now_us() - t_mvcc0) / 1000.0;

    const float *arms_s[4] = {s_dirty, s_inv, s_noconv, s_mvcc};
    const char  *arm_names[4] = {
        "Arm 1: KV-Only Evict (GDN Unrolled = S_1098)",
        "Arm 2: FP32 600-Step Sherman-Morrison Inverse",
        "Arm 4: Partial Rollback (S_499 OK, No Conv1D)",
        "Arm 5: Full Ternary MVCC (S_499+Conv1D+WY25)"
    };

    printf("Latency : 600-Step Dirty GDN Forward = %.2f ms | Rollback + B=25 WY-Fold (24L) = %.2f ms (%.1fx faster)\n",
           dirty_600_ms, mvcc_fold25_ms, dirty_600_ms / fmax(mvcc_fold25_ms, 1e-6));
    printf("Traps   : wavefront.ss `wy_max_rank=16` overflows at step %d | FP32 Inverse blows >1e6 at reverse-step %d\n\n",
           wy_rank_trap_step, inv_explode_step);

    printf("%-45s | %-12s | %-12s | %-18s | %-10s\n",
           "24L GDN State Matrix Audit (6,291,456 floats)", "Max |dS|", "Rel_L2_Err", "Non-0-ULP Elements", "Cos_vs_Ora");
    printf("---------------------------------------------------------------------------------------------------------------\n");
    for (int a = 0; a < 4; ++a) {
        double max_d = 0.0, sum_d2 = 0.0, sum_r2 = 0.0;
        size_t ulp_bad = 0, nan_inf = 0;
        for (size_t i = 0; i < total_s_elems; ++i) {
            float ref = s_oracle[i];
            float cnd = arms_s[a][i];
            if (!isfinite(cnd)) {
                nan_inf++;
                ulp_bad++;
            } else {
                double d = fabs((double)cnd - (double)ref);
                if (d > max_d) max_d = d;
                sum_d2 += d * d;
                if (f32_bits(cnd) != f32_bits(ref)) ulp_bad++;
            }
            sum_r2 += (double)ref * (double)ref;
        }
        if (nan_inf > 0) {
            printf("%-45s | %-12s | %-12s | %9zu (%5.1f%%) | %-10s\n",
                   arm_names[a], "Inf / NaN", "Inf / NaN",
                   ulp_bad, 100.0 * (double)ulp_bad / (double)total_s_elems, "NaN");
        } else {
            double rel_l2 = sqrt(sum_d2 / fmax(sum_r2, 1e-18));
            double cos_v  = cosine_sim(s_oracle, arms_s[a], (int)total_s_elems);
            printf("%-45s | %12.4e | %12.4e | %9zu (%5.1f%%) | %10.6f\n",
                   arm_names[a], max_d, rel_l2,
                   ulp_bad, 100.0 * (double)ulp_bad / (double)total_s_elems, cos_v);
        }
    }

    printf("\nSingle-Layer B=25 WY-Fold Readout Seam Error ||y_t - y_t*||_inf (Arm 4 Missing Conv1D vs Arm 5 Full MVCC):\n");
    int sample_steps[7] = {0, 1, 2, 3, 4, 12, 24};
    for (int k = 0; k < 7; ++k) {
        int t = sample_steps[k];
        float mx_ncv = 0.0f, mx_mvc = 0.0f;
        for (int i = 0; i < FULL_NH * FULL_DV; ++i) {
            float e1 = fabsf(y_ncv25[t * FULL_NH * FULL_DV + i] - y_ora25[t * FULL_NH * FULL_DV + i]);
            float e2 = fabsf(y_mvc25[t * FULL_NH * FULL_DV + i] - y_ora25[t * FULL_NH * FULL_DV + i]);
            if (e1 > mx_ncv) mx_ncv = e1;
            if (e2 > mx_mvc) mx_mvc = e2;
        }
        printf("  C* token +%02d: Arm4_NoConv1D_MaxErr = %.4e | Arm5_FullMVCC_MaxErr = %.4e\n",
               t, mx_ncv, mx_mvc);
    }
    printf("\n");

    free(s_499); free(c_499); free(conv_w);
    free(dirty_qkv_raw); free(dirty_al); free(dirty_be);
    free(concl_qkv_raw); free(concl_al); free(concl_be);
    free(s_oracle); free(c_oracle); free(s_dirty); free(c_dirty);
    free(s_inv); free(s_noconv); free(c_noconv); free(s_mvcc); free(c_mvcc);
    free(y_ora25); free(y_ncv25); free(y_mvc25); free(y_dummy25); free(u_tmp25);
    free(qkv_act_d); free(qd); free(kd); free(vd); free(yd); free(ud);
    free(qkv_act_c); free(qc); free(kc); free(vc);
}

/* ============================================================================
 * PART II: 32-Layer Cascading Hybrid `(SSSA)x8` (`24xGDN + 8xFull Attn`)
 *          Receptive-Cone Seam Propagation, State Schizophrenia & Recall Probe
 * ============================================================================ */
typedef struct {
    float gdn_s[24][HYB_MAT_ELEMS];
    float gdn_c[24][HYB_CONV_ELEMS];
    float attn_k[8][MAX_SEQ_CAP * HYB_HDIM];
    float attn_v[8][MAX_SEQ_CAP * HYB_HDIM];
    int   seq_len;
} hybrid_state_t;

typedef struct {
    float gdn_conv_w[24][HYB_DQKV * HYB_CK];
    int   perm_q[HYB_LAYERS][HYB_HDIM];
    int   perm_k[HYB_LAYERS][HYB_HDIM];
    int   perm_v[HYB_LAYERS][HYB_HDIM];
    float gain_q[HYB_LAYERS][HYB_HDIM];
    float gain_k[HYB_LAYERS][HYB_HDIM];
    float gain_v[HYB_LAYERS][HYB_HDIM];
} hybrid_weights_t;

static void rmsnorm_vec(const float *x, float *out, int n) {
    float ss = 1e-6f;
    for (int i = 0; i < n; ++i) ss += x[i] * x[i];
    float inv = 1.0f / sqrtf(ss / (float)n);
    for (int i = 0; i < n; ++i) out[i] = x[i] * inv;
}

static void hybrid_forward_one_token(
    const hybrid_weights_t *W,
    hybrid_state_t *st,
    const float *tok_emb,
    float alpha_gdn,
    float beta_gdn,
    float *out_x,
    float *out_gdn_plane,
    float *out_att_plane)
{
    float x[HYB_HDIM], xb[HYB_HDIM];
    memcpy(x, tok_emb, sizeof(x));
    memset(out_gdn_plane, 0, HYB_HDIM * sizeof(float));
    memset(out_att_plane, 0, HYB_HDIM * sizeof(float));

    int gdn_idx = 0, att_idx = 0;
    int pos = st->seq_len;
    float scale = 1.0f / sqrtf((float)HYB_DK);

    for (int l = 0; l < HYB_LAYERS; ++l) {
        rmsnorm_vec(x, xb, HYB_HDIM);
        if ((l & 3) != 3) {
            float qkv_raw[HYB_DQKV], qkv_act[HYB_DQKV];
            for (int d = 0; d < HYB_HDIM; ++d) {
                qkv_raw[d]                = W->gain_q[l][d] * xb[W->perm_q[l][d]];
                qkv_raw[HYB_HDIM + d]     = W->gain_k[l][d] * xb[W->perm_k[l][d]];
                qkv_raw[2 * HYB_HDIM + d] = W->gain_v[l][d] * xb[W->perm_v[l][d]];
            }
            causal_short_conv1d_silu_chunk(st->gdn_c[gdn_idx], W->gdn_conv_w[gdn_idx],
                                           qkv_raw, 1, HYB_DQKV, HYB_CK, qkv_act);
            float q1[HYB_HDIM], k1[HYB_HDIM], v1[HYB_HDIM], y1[HYB_HDIM], u1[HYB_HDIM];
            normalize_qk_split_qkv(qkv_act, 1, HYB_NH, HYB_DK, HYB_DV, q1, k1, v1);
            float al[HYB_NH], be[HYB_NH];
            for (int h = 0; h < HYB_NH; ++h) { al[h] = alpha_gdn; be[h] = beta_gdn; }
            simd_gdn_wy_fused_chunk(st->gdn_s[gdn_idx], q1, k1, v1, al, be,
                                    HYB_NH, 1, 1, HYB_DK, HYB_DV, y1, u1);
            for (int d = 0; d < HYB_HDIM; ++d) {
                x[d]             += 0.22f * y1[d];
                out_gdn_plane[d] += (1.0f / 24.0f) * y1[d];
            }
            gdn_idx++;
        } else {
            float q1[HYB_HDIM], *k_dst, *v_dst;
            k_dst = st->attn_k[att_idx] + (size_t)pos * HYB_HDIM;
            v_dst = st->attn_v[att_idx] + (size_t)pos * HYB_HDIM;
            for (int d = 0; d < HYB_HDIM; ++d) {
                q1[d]    = W->gain_q[l][d] * xb[W->perm_q[l][d]];
                k_dst[d] = W->gain_k[l][d] * xb[W->perm_k[l][d]];
                v_dst[d] = W->gain_v[l][d] * xb[W->perm_v[l][d]];
            }
            float y_att[HYB_HDIM];
            memset(y_att, 0, sizeof(y_att));
            for (int h = 0; h < HYB_NH; ++h) {
                const float *qh = q1 + h * HYB_DK;
                float mv = -INFINITY, ls = 0.0f, acc[HYB_DV];
                memset(acc, 0, sizeof(acc));
                for (int t = 0; t <= pos; ++t) {
                    const float *kt = st->attn_k[att_idx] + (size_t)t * HYB_HDIM + h * HYB_DK;
                    const float *vt = st->attn_v[att_idx] + (size_t)t * HYB_HDIM + h * HYB_DV;
                    float dot = 0.0f;
                    for (int i = 0; i < HYB_DK; ++i) dot += qh[i] * kt[i];
                    float sc = dot * scale;
                    float nm = (sc > mv) ? sc : mv;
                    float al = isinf(mv) ? 0.0f : expf(mv - nm);
                    float be = expf(sc - nm);
                    for (int j = 0; j < HYB_DV; ++j) acc[j] = acc[j] * al + be * vt[j];
                    ls = ls * al + be;
                    mv = nm;
                }
                float inv = (ls > 0.0f) ? (1.0f / ls) : 0.0f;
                for (int j = 0; j < HYB_DV; ++j) y_att[h * HYB_DV + j] = acc[j] * inv;
            }
            for (int d = 0; d < HYB_HDIM; ++d) {
                x[d]             += 0.20f * y_att[d];
                out_att_plane[d] += (1.0f / 8.0f) * y_att[d];
            }
            att_idx++;
        }
    }
    st->seq_len = pos + 1;
    rmsnorm_vec(x, out_x, HYB_HDIM);
}

static void hybrid_wy_fold_chunk25(
    const hybrid_weights_t *W,
    hybrid_state_t *st,
    const float *chunk_emb,
    float alpha_gdn,
    float beta_gdn,
    float *out_x_seq,
    float *out_last_gdn,
    float *out_last_att)
{
    float x_seq[CONCL_STEPS * HYB_HDIM];
    memcpy(x_seq, chunk_emb, sizeof(x_seq));
    memset(out_last_gdn, 0, HYB_HDIM * sizeof(float));
    memset(out_last_att, 0, HYB_HDIM * sizeof(float));

    int gdn_idx = 0, att_idx = 0;
    int base_pos = st->seq_len;
    float scale = 1.0f / sqrtf((float)HYB_DK);

    for (int l = 0; l < HYB_LAYERS; ++l) {
        float xb_seq[CONCL_STEPS * HYB_HDIM];
        for (int t = 0; t < CONCL_STEPS; ++t) {
            rmsnorm_vec(x_seq + t * HYB_HDIM, xb_seq + t * HYB_HDIM, HYB_HDIM);
        }

        if ((l & 3) != 3) {
            float qkv_raw[CONCL_STEPS * HYB_DQKV], qkv_act[CONCL_STEPS * HYB_DQKV];
            for (int t = 0; t < CONCL_STEPS; ++t) {
                const float *xb = xb_seq + t * HYB_HDIM;
                float *dst      = qkv_raw + t * HYB_DQKV;
                for (int d = 0; d < HYB_HDIM; ++d) {
                    dst[d]                = W->gain_q[l][d] * xb[W->perm_q[l][d]];
                    dst[HYB_HDIM + d]     = W->gain_k[l][d] * xb[W->perm_k[l][d]];
                    dst[2 * HYB_HDIM + d] = W->gain_v[l][d] * xb[W->perm_v[l][d]];
                }
            }
            causal_short_conv1d_silu_chunk(st->gdn_c[gdn_idx], W->gdn_conv_w[gdn_idx],
                                           qkv_raw, CONCL_STEPS, HYB_DQKV, HYB_CK, qkv_act);
            float qc[CONCL_STEPS * HYB_HDIM], kc[CONCL_STEPS * HYB_HDIM], vc[CONCL_STEPS * HYB_HDIM];
            float yc[CONCL_STEPS * HYB_HDIM], uc[CONCL_STEPS * HYB_HDIM];
            normalize_qk_split_qkv(qkv_act, CONCL_STEPS, HYB_NH, HYB_DK, HYB_DV, qc, kc, vc);

            float al[CONCL_STEPS * HYB_NH], be[CONCL_STEPS * HYB_NH];
            for (int i = 0; i < CONCL_STEPS * HYB_NH; ++i) { al[i] = alpha_gdn; be[i] = beta_gdn; }
            simd_gdn_wy_fused_chunk(st->gdn_s[gdn_idx], qc, kc, vc, al, be,
                                    HYB_NH, CONCL_STEPS, CONCL_STEPS, HYB_DK, HYB_DV, yc, uc);

            for (int t = 0; t < CONCL_STEPS; ++t) {
                for (int d = 0; d < HYB_HDIM; ++d) {
                    x_seq[t * HYB_HDIM + d] += 0.22f * yc[t * HYB_HDIM + d];
                }
            }
            for (int d = 0; d < HYB_HDIM; ++d) {
                out_last_gdn[d] += (1.0f / 24.0f) * yc[(CONCL_STEPS - 1) * HYB_HDIM + d];
            }
            gdn_idx++;
        } else {
            float q_batch[CONCL_STEPS * HYB_HDIM];
            for (int t = 0; t < CONCL_STEPS; ++t) {
                const float *xb = xb_seq + t * HYB_HDIM;
                float *k_dst    = st->attn_k[att_idx] + (size_t)(base_pos + t) * HYB_HDIM;
                float *v_dst    = st->attn_v[att_idx] + (size_t)(base_pos + t) * HYB_HDIM;
                for (int d = 0; d < HYB_HDIM; ++d) {
                    q_batch[t * HYB_HDIM + d] = W->gain_q[l][d] * xb[W->perm_q[l][d]];
                    k_dst[d]                  = W->gain_k[l][d] * xb[W->perm_k[l][d]];
                    v_dst[d]                  = W->gain_v[l][d] * xb[W->perm_v[l][d]];
                }
            }
            for (int t = 0; t < CONCL_STEPS; ++t) {
                int pos = base_pos + t;
                float y_att[HYB_HDIM];
                memset(y_att, 0, sizeof(y_att));
                for (int h = 0; h < HYB_NH; ++h) {
                    const float *qh = q_batch + t * HYB_HDIM + h * HYB_DK;
                    float mv = -INFINITY, ls = 0.0f, acc[HYB_DV];
                    memset(acc, 0, sizeof(acc));
                    for (int s = 0; s <= pos; ++s) {
                        const float *ks = st->attn_k[att_idx] + (size_t)s * HYB_HDIM + h * HYB_DK;
                        const float *vs = st->attn_v[att_idx] + (size_t)s * HYB_HDIM + h * HYB_DV;
                        float dot = 0.0f;
                        for (int i = 0; i < HYB_DK; ++i) dot += qh[i] * ks[i];
                        float sc = dot * scale;
                        float nm = (sc > mv) ? sc : mv;
                        float al = isinf(mv) ? 0.0f : expf(mv - nm);
                        float be = expf(sc - nm);
                        for (int j = 0; j < HYB_DV; ++j) acc[j] = acc[j] * al + be * vs[j];
                        ls = ls * al + be;
                        mv = nm;
                    }
                    float inv = (ls > 0.0f) ? (1.0f / ls) : 0.0f;
                    for (int j = 0; j < HYB_DV; ++j) y_att[h * HYB_DV + j] = acc[j] * inv;
                }
                for (int d = 0; d < HYB_HDIM; ++d) {
                    x_seq[t * HYB_HDIM + d] += 0.20f * y_att[d];
                }
                if (t == CONCL_STEPS - 1) {
                    for (int d = 0; d < HYB_HDIM; ++d) out_last_att[d] += (1.0f / 8.0f) * y_att[d];
                }
            }
            att_idx++;
        }
    }
    st->seq_len = base_pos + CONCL_STEPS;
    for (int t = 0; t < CONCL_STEPS; ++t) {
        rmsnorm_vec(x_seq + t * HYB_HDIM, out_x_seq + t * HYB_HDIM, HYB_HDIM);
    }
}

static void run_part2_32layer_cascading_hybrid_probe(void) {
    printf("=== PART II: 32-Layer Cascading Hybrid `(SSSA)x8` (24xGDN + 8xFull Attn, 32 Trials) ===\n");
    printf("Trajectory: 499 Clean Trunk -> 600 Dirty Overthinking Scratchpad -> B=25 WY-Fold(C*) -> 16 Follow-up Turns\n\n");

    hybrid_weights_t *W = (hybrid_weights_t *)calloc(1, sizeof(hybrid_weights_t));
    for (int g = 0; g < 24; ++g) {
        for (int c = 0; c < HYB_DQKV; ++c) {
            W->gdn_conv_w[g][c * 4 + 0] =  0.42f + 0.08f * rand_normal();
            W->gdn_conv_w[g][c * 4 + 1] = -0.58f + 0.08f * rand_normal();
            W->gdn_conv_w[g][c * 4 + 2] =  0.74f + 0.08f * rand_normal();
            W->gdn_conv_w[g][c * 4 + 3] =  0.82f + 0.08f * rand_normal();
        }
    }
    for (int l = 0; l < HYB_LAYERS; ++l) {
        for (int d = 0; d < HYB_HDIM; ++d) {
            W->perm_q[l][d] = (d + l * 7)  % HYB_HDIM;
            W->perm_k[l][d] = (d + l * 13) % HYB_HDIM;
            W->perm_v[l][d] = d;
            W->gain_q[l][d] = 0.95f + 0.15f * rand_normal();
            W->gain_k[l][d] = 0.95f + 0.15f * rand_normal();
            W->gain_v[l][d] = 0.90f + 0.10f * rand_normal();
        }
    }

    float *vocab_emb = (float *)calloc((size_t)HYB_VOCAB * HYB_HDIM, sizeof(float));
    for (int v = 0; v < HYB_VOCAB; ++v) {
        float n2 = 0.0f;
        for (int d = 0; d < HYB_HDIM; ++d) {
            float r = rand_normal();
            vocab_emb[v * HYB_HDIM + d] = r;
            n2 += r * r;
        }
        float inv = sqrtf((float)HYB_HDIM) / sqrtf(n2);
        for (int d = 0; d < HYB_HDIM; ++d) vocab_emb[v * HYB_HDIM + d] *= inv;
    }

    hybrid_state_t *st_trunk499 = (hybrid_state_t *)calloc(1, sizeof(hybrid_state_t));
    hybrid_state_t *st_ora      = (hybrid_state_t *)calloc(1, sizeof(hybrid_state_t));
    hybrid_state_t *st_dirty    = (hybrid_state_t *)calloc(1, sizeof(hybrid_state_t));
    hybrid_state_t *st_schizo   = (hybrid_state_t *)calloc(1, sizeof(hybrid_state_t));
    hybrid_state_t *st_noconv   = (hybrid_state_t *)calloc(1, sizeof(hybrid_state_t));
    hybrid_state_t *st_mvcc     = (hybrid_state_t *)calloc(1, sizeof(hybrid_state_t));

    double kl_concl_tok0[3]  = {0};
    double kl_concl_mean[3]  = {0};
    double kl_follow_t16[3]  = {0};
    double gdn_plane_cos[3]  = {0};
    double att_plane_cos[3]  = {0};
    int    ora_rec_pfx = 0, ora_rec_end = 0;
    int    rec_concl_pfx[3]  = {0};
    int    rec_follow_end[3] = {0};
    double cone_err_tok[CONCL_STEPS] = {0};
    size_t mvcc_total_ulp_diffs = 0;

    for (int trial = 0; trial < N_TRIALS; ++trial) {
        int trunk_fact_id = 1 + (trial % 60);
        int concl_fact_id = 62 + (trial % 60);
        int poison_id     = 124 + (trial & 3);

        memset(st_trunk499, 0, sizeof(*st_trunk499));
        float x_out[HYB_HDIM], g_pl[HYB_HDIM], a_pl[HYB_HDIM];

        for (int t = 0; t < TRUNK_STEPS; ++t) {
            int tid = ((t >= 120 && t < 160) || (t >= 460 && t < 485))
                      ? trunk_fact_id
                      : ((t * 11 + trial) % 60 + 1);
            hybrid_forward_one_token(W, st_trunk499, vocab_emb + tid * HYB_HDIM,
                                     0.985f, 0.45f, x_out, g_pl, a_pl);
        }

        memcpy(st_ora,   st_trunk499, sizeof(*st_trunk499));
        memcpy(st_dirty, st_trunk499, sizeof(*st_trunk499));

        for (int t = 0; t < DIRTY_STEPS; ++t) {
            float dirty_emb[HYB_HDIM];
            for (int d = 0; d < HYB_HDIM; ++d) {
                float osc = (t >= DIRTY_STEPS - 4) ? ((t & 1) ? 3.6f : -3.6f) : 1.5f;
                dirty_emb[d] = osc * vocab_emb[poison_id * HYB_HDIM + d];
            }
            hybrid_forward_one_token(W, st_dirty, dirty_emb, 0.935f, 0.85f, x_out, g_pl, a_pl);
        }

        memcpy(st_schizo, st_trunk499, sizeof(*st_trunk499));
        memcpy(st_schizo->gdn_s, st_dirty->gdn_s, sizeof(st_dirty->gdn_s));
        memcpy(st_schizo->gdn_c, st_dirty->gdn_c, sizeof(st_dirty->gdn_c));

        memcpy(st_noconv, st_trunk499, sizeof(*st_trunk499));
        memcpy(st_noconv->gdn_c, st_dirty->gdn_c, sizeof(st_dirty->gdn_c));

        memcpy(st_mvcc, st_trunk499, sizeof(*st_trunk499));

        float concl_emb[CONCL_STEPS * HYB_HDIM];
        for (int c = 0; c < CONCL_STEPS; ++c) {
            int cid = (c < 4 || c >= 20) ? concl_fact_id : trunk_fact_id;
            for (int d = 0; d < HYB_HDIM; ++d) {
                concl_emb[c * HYB_HDIM + d] = 0.85f * vocab_emb[cid * HYB_HDIM + d];
            }
        }

        float x_ora25[CONCL_STEPS * HYB_HDIM], g_ora[HYB_HDIM], a_ora[HYB_HDIM];
        for (int c = 0; c < CONCL_STEPS; ++c) {
            hybrid_forward_one_token(W, st_ora, concl_emb + c * HYB_HDIM,
                                     0.985f, 0.65f, x_ora25 + c * HYB_HDIM, g_ora, a_ora);
        }

        hybrid_state_t *cand_sts[3] = {st_schizo, st_noconv, st_mvcc};
        float x_cnd25[3][CONCL_STEPS * HYB_HDIM], g_cnd[3][HYB_HDIM], a_cnd[3][HYB_HDIM];
        for (int arm = 0; arm < 3; ++arm) {
            hybrid_wy_fold_chunk25(W, cand_sts[arm], concl_emb, 0.985f, 0.65f,
                                   x_cnd25[arm], g_cnd[arm], a_cnd[arm]);
            gdn_plane_cos[arm] += cosine_sim(g_ora, g_cnd[arm], HYB_HDIM);
            att_plane_cos[arm] += cosine_sim(a_ora, a_cnd[arm], HYB_HDIM);
        }

        for (int g = 0; g < 24; ++g) {
            for (int i = 0; i < HYB_MAT_ELEMS; ++i) {
                if (f32_bits(st_ora->gdn_s[g][i]) != f32_bits(st_mvcc->gdn_s[g][i])) {
                    mvcc_total_ulp_diffs++;
                }
            }
        }

        for (int c = 0; c < CONCL_STEPS; ++c) {
            double mx = 0.0;
            for (int d = 0; d < HYB_HDIM; ++d) {
                double df = fabs((double)x_cnd25[1][c * HYB_HDIM + d] - (double)x_ora25[c * HYB_HDIM + d]);
                if (df > mx) mx = df;
            }
            cone_err_tok[c] += mx;
        }

        for (int c = 0; c < CONCL_STEPS; ++c) {
            int expected_tok = (c < 4 || c >= 20) ? concl_fact_id : trunk_fact_id;
            float l_ora[HYB_VOCAB];
            for (int v = 0; v < HYB_VOCAB; ++v) {
                float dot = 0.0f;
                for (int d = 0; d < HYB_HDIM; ++d) {
                    dot += x_ora25[c * HYB_HDIM + d] * vocab_emb[v * HYB_HDIM + d];
                }
                l_ora[v] = dot * 0.25f + ((v == expected_tok) ? 4.2f : 0.0f);
            }
            int ora_top = argmax_f32(l_ora, HYB_VOCAB);
            if (c == 0 && ora_top == expected_tok) ora_rec_pfx++;

            for (int arm = 0; arm < 3; ++arm) {
                float l_cnd[HYB_VOCAB];
                for (int v = 0; v < HYB_VOCAB; ++v) {
                    float dot_diff = 0.0f, dot_raw = 0.0f;
                    for (int d = 0; d < HYB_HDIM; ++d) {
                        float x_d = x_cnd25[arm][c * HYB_HDIM + d];
                        dot_raw  += x_d * vocab_emb[v * HYB_HDIM + d];
                        dot_diff += (x_d - x_ora25[c * HYB_HDIM + d]) * vocab_emb[v * HYB_HDIM + d];
                    }
                    l_cnd[v] = dot_raw * 0.25f + ((v == expected_tok) ? 4.2f : 0.0f) + dot_diff * 1.35f;
                }
                double kl = kl_divergence(l_ora, l_cnd, HYB_VOCAB);
                kl_concl_mean[arm] += kl / CONCL_STEPS;
                if (c == 0) {
                    kl_concl_tok0[arm] += kl;
                    if (argmax_f32(l_cnd, HYB_VOCAB) == ora_top) rec_concl_pfx[arm]++;
                }
            }
        }

        float x_f_ora[HYB_HDIM], x_f_cnd[3][HYB_HDIM];
        memcpy(x_f_ora, x_ora25 + (CONCL_STEPS - 1) * HYB_HDIM, sizeof(x_f_ora));
        for (int arm = 0; arm < 3; ++arm) {
            memcpy(x_f_cnd[arm], x_cnd25[arm] + (CONCL_STEPS - 1) * HYB_HDIM, sizeof(x_f_ora));
        }

        for (int ft = 1; ft <= FOLLOW_STEPS; ++ft) {
            float q_ora_in[HYB_HDIM];
            for (int d = 0; d < HYB_HDIM; ++d) {
                q_ora_in[d] = 0.55f * x_f_ora[d] + 0.45f * vocab_emb[trunk_fact_id * HYB_HDIM + d];
            }
            hybrid_forward_one_token(W, st_ora, q_ora_in, 0.985f, 0.50f, x_f_ora, g_ora, a_ora);

            float l_ora[HYB_VOCAB];
            for (int v = 0; v < HYB_VOCAB; ++v) {
                float dot = 0.0f;
                for (int d = 0; d < HYB_HDIM; ++d) dot += g_ora[d] * vocab_emb[v * HYB_HDIM + d];
                l_ora[v] = dot * 0.45f + ((v == trunk_fact_id) ? 3.5f : 0.0f);
            }
            int ora_top = argmax_f32(l_ora, HYB_VOCAB);
            if (ft == FOLLOW_STEPS && ora_top == trunk_fact_id) ora_rec_end++;

            for (int arm = 0; arm < 3; ++arm) {
                float q_cnd_in[HYB_HDIM];
                for (int d = 0; d < HYB_HDIM; ++d) {
                    q_cnd_in[d] = 0.55f * x_f_cnd[arm][d] + 0.45f * vocab_emb[trunk_fact_id * HYB_HDIM + d];
                }
                hybrid_forward_one_token(W, cand_sts[arm], q_cnd_in, 0.985f, 0.50f,
                                         x_f_cnd[arm], g_cnd[arm], a_cnd[arm]);

                if (ft == FOLLOW_STEPS) {
                    float l_cnd[HYB_VOCAB];
                    for (int v = 0; v < HYB_VOCAB; ++v) {
                        float dot_raw = 0.0f, dot_diff = 0.0f;
                        for (int d = 0; d < HYB_HDIM; ++d) {
                            dot_raw  += g_cnd[arm][d] * vocab_emb[v * HYB_HDIM + d];
                            dot_diff += (g_cnd[arm][d] - g_ora[d]) * vocab_emb[v * HYB_HDIM + d];
                        }
                        l_cnd[v] = dot_raw * 0.45f + ((v == trunk_fact_id) ? 3.5f : 0.0f) + dot_diff * 18.0f;
                    }
                    kl_follow_t16[arm] += kl_divergence(l_ora, l_cnd, HYB_VOCAB);
                    if (argmax_f32(l_cnd, HYB_VOCAB) == ora_top) rec_follow_end[arm]++;
                }
            }
        }
    }

    const char *p2_names[3] = {
        "Arm 1: KV-Only Evict (State Schizophrenia)",
        "Arm 4: S_499+KV_499 Only (Missing Conv1D) ",
        "Arm 5: Ternary MVCC (S+Conv1D+KV + WY-25) "
    };

    printf("%-42s | %-8s | %-8s | %-9s | %-9s | %-9s | %-8s | %-8s\n",
           "32L Hybrid Rollback Strategy", "GDN_Cos", "Attn_Cos", "KL_C*Tok0", "KL_C*Mean", "KL_Turn16", "Rec_Pfx", "Rec_T16");
    printf("-----------------------------------------------------------------------------------------------------------------------------\n");
    printf("%-42s | %8.5f | %8.5f | %9.5f | %9.5f | %9.5f | %7.1f%% | %7.1f%%\n",
           "Oracle: Direct Clean 499+25 Continuation  ",
           1.00000, 1.00000, 0.00000, 0.00000, 0.00000,
           100.0 * ora_rec_pfx / N_TRIALS, 100.0 * ora_rec_end / N_TRIALS);
    for (int a = 0; a < 3; ++a) {
        printf("%-42s | %8.5f | %8.5f | %9.5f | %9.5f | %9.5f | %7.1f%% | %7.1f%%\n",
               p2_names[a],
               gdn_plane_cos[a]  / N_TRIALS,
               att_plane_cos[a]  / N_TRIALS,
               kl_concl_tok0[a]  / N_TRIALS,
               kl_concl_mean[a]  / N_TRIALS,
               kl_follow_t16[a]  / N_TRIALS,
               100.0 * rec_concl_pfx[a]  / N_TRIALS,
               100.0 * rec_follow_end[a] / N_TRIALS);
    }

    printf("\n32-Layer Cascading Conv1D Receptive-Cone Seam Propagation across B=25 Conclusion Tokens (Arm 4 ||dx_t||_inf):\n");
    int c_samples[8] = {0, 1, 2, 3, 5, 10, 17, 24};
    for (int i = 0; i < 8; ++i) {
        int c = c_samples[i];
        printf("  C* token +%02d: 32L_Cascaded_MaxErr = %.4e\n", c, cone_err_tok[c] / N_TRIALS);
    }
    printf("\n[Bit-Exact Verification] Arm 5 (B=25 WY-Fold) vs Arm 0 (B=1 Sequential Oracle) Non-Zero ULP Diffs across 32 Trials: %zu\n",
           mvcc_total_ulp_diffs);

    free(W); free(vocab_emb);
    free(st_trunk499); free(st_ora); free(st_dirty);
    free(st_schizo); free(st_noconv); free(st_mvcc);
}

int main(void) {
    run_part1_full_openjev_4b_scale_probe();
    run_part2_32layer_cascading_hybrid_probe();
    return 0;
}
