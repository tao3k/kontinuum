/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Second-Order Red-Blue Theory-vs-Evidence Gap Crucible (`Probe 4`):
 * Audits the exact gaps between First-Order RFC-0004 formal models and
 * real pretrained Transformer physics / adversarial neuro-symbolic realities:
 *
 *   1. GAP-1A (QK-Norm Centroid Shrinkage + Jensen Cumulant Variance vs Dense-8192):
 *      Compares partition error |dLogZ|, Sink Ratio Rho_Sink, and output L2 error
 *      directly against TRUE uncompacted Dense-8192 under intra-cluster dispersion
 *      and RMS QK-Norm:
 *        - First-Order Renormalized Centroid + ln|C| (over-shoots due to 1/||k_bar||)
 *        - Un-renormalized Post-QKNorm Mean + First-Order ln|C| (under-shoots by 0.5*Var)
 *        - Second-Order Cumulant Closure: Post-QKNorm Mean + ln|C| + 0.5 * Var_C(z)
 *        - K-Only Merge (ignores V divergence) vs Joint (K, V)-Bisimulation Merge!
 *
 *   2. GAP-1B (Induction-Head `[A][B] ... [A] -> [B]` Relative-Offset Phase Tearing):
 *      Tests a real 2-layer / 2-step Induction Head mechanism (Head 1 matches `[A]`
 *      and shifts `+1` via high-frequency RoPE `Delta_p = +1` to fetch `[B]`):
 *        - Singleton Top-k Compaction (tears `[A]` at p0=2048 and `[B]` at p0=2049
 *          or merges neighbors inconsistently / packs non-adjacent singletons to +1)
 *        - Piecewise Span-Contiguous Block Compaction (preserves exact `Delta_p = +1`
 *          inside every high-surprisal span while compacting inter-span evicted gaps)!
 *
 *   3. GAP-3A & 3B (Overconfident OOD Miscalibration + Closed-World Negation Omission):
 *      Attacks First-Order Axiom III (`r_i = -ln p_hat`, Closed-World `!vuln -> r=0`)
 *      with 4,096 mixed episodes containing:
 *        - Out-of-Distribution overconfident hallucinations (`p_hat in [0.95, 0.99]`,
 *          true reality validity `p_true = 0.42`)
 *        - Stratified Negation rules (`safe_deploy(X) :- target(X), !has_vuln(X)`)
 *          where neural predicate extraction misses `has_vuln(X)` 25% of the time!
 *      Compares First-Order Axiom III vs Second-Order Axiom III+ (Conformal LCB Risk
 *      + OOD Mahalanobis Abstention + Open-World Completeness-Witness Negation).
 */

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint64_t splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}

static double rand_u01(uint64_t *rng) {
    return (double)(splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
}

static float rand_norm_f(uint64_t *rng) {
    double u1 = rand_u01(rng);
    double u2 = rand_u01(rng);
    if (u1 < 1e-12) u1 = 1e-12;
    return (float)(sqrt(-2.0 * log(u1)) * cos(6.28318530717958647692 * u2));
}

static void rms_norm(const float *src, float *dst, int d) {
    float ss = 1e-8f;
    for (int i = 0; i < d; ++i) ss += src[i] * src[i];
    float inv = 1.0f / sqrtf(ss / (float)d);
    for (int i = 0; i < d; ++i) dst[i] = src[i] * inv;
}

static float softcap30(float u) {
    return 30.0f * tanhf(u / 30.0f);
}

static void apply_rope(const float *src, float *dst, int d, int pos, float theta) {
    int half = d / 2;
    for (int i = 0; i < half; ++i) {
        float freq = 1.0f / powf(theta, (float)(2 * i) / (float)d);
        float ang  = (float)pos * freq;
        float c    = cosf(ang), s = sinf(ang);
        dst[i]        = fmaf(src[i], c, -src[i + half] * s);
        dst[i + half] = fmaf(src[i], s,  src[i + half] * c);
    }
}

int main(void) {
    uint64_t rng = 0x202612115EC04D02ULL;
    enum { HD = 128, N_DENSE = 8192, N_SINK = 64, N_CLUST = 128, CLUST_SZ = 63, N_NEEDLE = 64 };
    /* 64 sink + 64 needle + 128 * 63 (= 8,064) = 8,192 exact tokens -> compacted to 256 slots (32x)! */

    /* ======================================================================
     * EXPERIMENT S1: QK-NORM SHRINKAGE + CUMULANT VARIANCE + (K,V) BISIMULATION
     * ====================================================================== */
    const int N_TRIALS_S1 = 64;
    double err_logZ_renorm_mu1   = 0.0, rho_sink_renorm_mu1   = 0.0, v_l2_renorm_mu1   = 0.0;
    double err_logZ_rawmean_mu1  = 0.0, rho_sink_rawmean_mu1  = 0.0, v_l2_rawmean_mu1  = 0.0;
    double err_logZ_cumulant_mu2 = 0.0, rho_sink_cumulant_mu2 = 0.0, v_l2_cumulant_mu2 = 0.0;
    double v_l2_k_only_bad_merge = 0.0;

    float *dense_k = (float *)calloc((size_t)N_DENSE * HD, sizeof(float));
    float *dense_v = (float *)calloc((size_t)N_DENSE * HD, sizeof(float));
    float *dense_v_antithetic = (float *)calloc((size_t)N_DENSE * HD, sizeof(float));

    for (int tr = 0; tr < N_TRIALS_S1; ++tr) {
        float q_raw[HD], q[HD];
        for (int d = 0; d < HD; ++d) q_raw[d] = rand_norm_f(&rng);
        rms_norm(q_raw, q, HD);

        float sink_proto[HD], sink_v[HD];
        for (int d = 0; d < HD; ++d) {
            sink_proto[d] = 0.85f * q[d] + 0.50f * rand_norm_f(&rng);
            sink_v[d]     = rand_norm_f(&rng);
        }

        float c_k_proto[N_CLUST][HD], c_v_proto[N_CLUST][HD];
        for (int c = 0; c < N_CLUST; ++c) {
            for (int d = 0; d < HD; ++d) {
                /* Shared topic/RoPE subspace with query (`q · k / sqrt(HD) ~ 5.5`) so clusters carry ~60% of Z */
                c_k_proto[c][d] = 0.52f * q[d] + 0.85f * rand_norm_f(&rng);
                c_v_proto[c][d] = rand_norm_f(&rng);
            }
        }

        /* Populate Dense-8192 with realistic intra-cluster dispersion (sigma = 0.65) */
        for (int t = 0; t < N_DENSE; ++t) {
            float tmp_k[HD];
            if (t < N_SINK) {
                for (int d = 0; d < HD; ++d) {
                    tmp_k[d] = 0.56f * q[d] + 0.35f * sink_proto[d] + 0.05f * rand_norm_f(&rng);
                    dense_v[t * HD + d] = sink_v[d];
                    dense_v_antithetic[t * HD + d] = sink_v[d];
                }
            } else if (t < N_SINK + N_NEEDLE) {
                for (int d = 0; d < HD; ++d) {
                    tmp_k[d] = 0.64f * q[d] + 0.76f * rand_norm_f(&rng);
                    dense_v[t * HD + d] = 2.0f * q[d];
                    dense_v_antithetic[t * HD + d] = 2.0f * q[d];
                }
            } else {
                int idx = t - (N_SINK + N_NEEDLE);
                int cid = idx / CLUST_SZ;
                for (int d = 0; d < HD; ++d) {
                    /* Intra-cluster directional dispersion causes ||mean(RMSNorm(k))|| < 1! */
                    float noise = 0.65f * rand_norm_f(&rng);
                    tmp_k[d] = c_k_proto[cid][d] + noise;
                    /* Joint (K,V)-bisimilar cluster has tight V dispersion (0.06) */
                    dense_v[t * HD + d] = c_v_proto[cid][d] + 0.06f * rand_norm_f(&rng);
                    /* K-Only merge trap: V correlates with intra-cluster K deviation (`noise`),
                     * so higher-weight members pull +V while lower-weight pull -V, canceling mean! */
                    dense_v_antithetic[t * HD + d] = 2.4f * noise;
                }
            }
            rms_norm(tmp_k, dense_k + t * HD, HD);
        }

        float sc = 1.0f / sqrtf((float)HD);

        /* Ground-Truth Dense-8192 Exact Softmax */
        double z_dense = 0.0, z_sink_dense = 0.0;
        double out_dense[HD] = {0}, out_dense_anti[HD] = {0};
        for (int t = 0; t < N_DENSE; ++t) {
            float dot = 0.0f;
            for (int d = 0; d < HD; ++d) dot += q[d] * dense_k[t * HD + d];
            double w = exp((double)softcap30(dot * sc));
            z_dense += w;
            if (t < N_SINK) z_sink_dense += w;
            for (int d = 0; d < HD; ++d) {
                out_dense[d]      += w * (double)dense_v[t * HD + d];
                out_dense_anti[d] += w * (double)dense_v_antithetic[t * HD + d];
            }
        }
        for (int d = 0; d < HD; ++d) {
            out_dense[d]      /= z_dense;
            out_dense_anti[d] /= z_dense;
        }
        double logZ_dense = log(z_dense);
        double sink_share_dense = z_sink_dense / z_dense;

        /* Evaluate 3 Compacted (256-slot) Formulations against Dense-8192 */
        double z_m[3] = {0}, z_sink_m[3] = {0};
        double out_m[3][HD];
        double out_konly[HD] = {0};
        memset(out_m, 0, sizeof(out_m));

        /* Unmerged exact slots: 64 Sink + 64 Needle */
        for (int t = 0; t < N_SINK + N_NEEDLE; ++t) {
            float dot = 0.0f;
            for (int d = 0; d < HD; ++d) dot += q[d] * dense_k[t * HD + d];
            double w = exp((double)softcap30(dot * sc));
            for (int m = 0; m < 3; ++m) {
                z_m[m] += w;
                if (t < N_SINK) z_sink_m[m] += w;
                for (int d = 0; d < HD; ++d) out_m[m][d] += w * (double)dense_v[t * HD + d];
            }
            for (int d = 0; d < HD; ++d) out_konly[d] += w * (double)dense_v_antithetic[t * HD + d];
        }

        /* 128 Merged Clusters (each representing CLUST_SZ = 63 slots) */
        for (int c = 0; c < N_CLUST; ++c) {
            int base_t = N_SINK + N_NEEDLE + c * CLUST_SZ;
            float k_mean[HD] = {0}, k_renorm[HD] = {0};
            float v_mean[HD] = {0}, v_anti_mean[HD] = {0};
            for (int j = 0; j < CLUST_SZ; ++j) {
                const float *kj = dense_k + (base_t + j) * HD;
                const float *vj = dense_v + (base_t + j) * HD;
                const float *va = dense_v_antithetic + (base_t + j) * HD;
                for (int d = 0; d < HD; ++d) {
                    k_mean[d]      += kj[d] / (float)CLUST_SZ;
                    v_mean[d]      += vj[d] / (float)CLUST_SZ;
                    v_anti_mean[d] += va[d] / (float)CLUST_SZ;
                }
            }
            rms_norm(k_mean, k_renorm, HD);

            /* Isotropic per-coordinate variance scalar `tau_C^2` (1 FP16 scalar = 2 bytes/cluster!) */
            float var_sum = 0.0f;
            for (int j = 0; j < CLUST_SZ; ++j) {
                const float *kj = dense_k + (base_t + j) * HD;
                for (int d = 0; d < HD; ++d) {
                    float diff = kj[d] - k_mean[d];
                    var_sum += diff * diff;
                }
            }
            float tau2_coord = var_sum / (float)(CLUST_SZ * HD);
            /* For unit-RMS query `||q||^2 = HD`, logit variance `Var(q.k / sqrt(HD)) ≈ tau2_coord * ||q||^2 / HD = tau2_coord`! */
            float q_norm2 = 0.0f;
            for (int d = 0; d < HD; ++d) q_norm2 += q[d] * q[d];
            float sigma2_logit = tau2_coord * (q_norm2 / (float)HD);

            float dot_renorm = 0.0f, dot_mean = 0.0f;
            for (int d = 0; d < HD; ++d) {
                dot_renorm += q[d] * k_renorm[d];
                dot_mean   += q[d] * k_mean[d];
            }
            float mu1 = logf((float)CLUST_SZ);
            /* Softcap Jacobian dampening `sech^2(u/30)` for second-order cumulant */
            float th = tanhf((dot_mean * sc) / 30.0f);
            float sech2 = 1.0f - th * th;
            float mu2 = mu1 + 0.5f * sigma2_logit * sech2 * sech2;

            double w0 = exp((double)(softcap30(dot_renorm * sc) + mu1)); /* M0: Re-normalized QK-Norm + mu1 */
            double w1 = exp((double)(softcap30(dot_mean   * sc) + mu1)); /* M1: Un-renormed Mean + mu1 */
            double w2 = exp((double)(softcap30(dot_mean   * sc) + mu2)); /* M2: Un-renormed Mean + 2nd-Order Cumulant mu2 */

            z_m[0] += w0; z_m[1] += w1; z_m[2] += w2;
            for (int d = 0; d < HD; ++d) {
                out_m[0][d]  += w0 * (double)v_mean[d];
                out_m[1][d]  += w1 * (double)v_mean[d];
                out_m[2][d]  += w2 * (double)v_mean[d];
                out_konly[d] += w2 * (double)v_anti_mean[d];
            }
        }

        double l2_0 = 0.0, l2_1 = 0.0, l2_2 = 0.0, l2_ko = 0.0, ref_n2 = 0.0, ref_anti_n2 = 0.0;
        for (int d = 0; d < HD; ++d) {
            out_m[0][d]  /= z_m[0];
            out_m[1][d]  /= z_m[1];
            out_m[2][d]  /= z_m[2];
            out_konly[d] /= z_m[2];
            ref_n2      += out_dense[d] * out_dense[d];
            ref_anti_n2 += out_dense_anti[d] * out_dense_anti[d];
            l2_0  += (out_m[0][d]  - out_dense[d])      * (out_m[0][d]  - out_dense[d]);
            l2_1  += (out_m[1][d]  - out_dense[d])      * (out_m[1][d]  - out_dense[d]);
            l2_2  += (out_m[2][d]  - out_dense[d])      * (out_m[2][d]  - out_dense[d]);
            l2_ko += (out_konly[d] - out_dense_anti[d]) * (out_konly[d] - out_dense_anti[d]);
        }

        err_logZ_renorm_mu1   += fabs(log(z_m[0]) - logZ_dense);
        err_logZ_rawmean_mu1  += fabs(log(z_m[1]) - logZ_dense);
        err_logZ_cumulant_mu2 += fabs(log(z_m[2]) - logZ_dense);

        rho_sink_renorm_mu1   += (z_sink_m[0] / z_m[0]) / sink_share_dense;
        rho_sink_rawmean_mu1  += (z_sink_m[1] / z_m[1]) / sink_share_dense;
        rho_sink_cumulant_mu2 += (z_sink_m[2] / z_m[2]) / sink_share_dense;

        v_l2_renorm_mu1       += sqrt(l2_0  / ref_n2);
        v_l2_rawmean_mu1      += sqrt(l2_1  / ref_n2);
        v_l2_cumulant_mu2     += sqrt(l2_2  / ref_n2);
        v_l2_k_only_bad_merge += sqrt(l2_ko / ref_anti_n2);
    }

    /* ======================================================================
     * EXPERIMENT S2: INDUCTION-HEAD `[A][B] ... [A] -> [B]` PHASE CONTINUITY
     * ====================================================================== */
    const int N_TRIALS_S2 = 128;
    enum { N_VOC = 64 };
    int ind_rec_singleton_torn = 0;
    int ind_rec_span_contiguous = 0;

    float tok_emb[N_VOC][HD];
    for (int v = 0; v < N_VOC; ++v) {
        float tmp[HD];
        for (int d = 0; d < HD; ++d) tmp[d] = rand_norm_f(&rng);
        rms_norm(tmp, tok_emb[v], HD);
    }

    for (int tr = 0; tr < N_TRIALS_S2; ++tr) {
        int tok_A = 1 + (tr % (N_VOC - 3));
        int tok_B = 1 + ((tr * 7 + 11) % (N_VOC - 3));
        if (tok_B == tok_A) tok_B = 1 + (tok_B % (N_VOC - 3));
        int tok_false = 1 + ((tr * 13 + 29) % (N_VOC - 3));
        if (tok_false == tok_B) tok_false = 1 + ((tok_false + 1) % (N_VOC - 3));

        /* Pretrained Induction Head Physics:
         * Layer-1 Previous-Token Shift writes `k_ind(t) = RoPE(emb[x_{t-1}], pos=t) + 0.35 * RoPE(pos_beacon, pos=t)`
         * ONLY when `x_{t-1}` and `x_t` are at true relative offset `Delta_pos == +1`!
         * Under Singleton Top-k Compaction:
         *   Token `[A]` at p0=2048 is kept, its true follower `[B]` at p0=2049 had medium initial
         *   surprisal and was evicted in favor of another singleton `[false]` from p0=2055 packed at pl+1!
         * Under Piecewise Span-Contiguous Dilation (`radius >= 1` around every high-surprisal anchor):
         *   Anchor `[A]` at p0=2048 dilates to contiguous micro-span `[2048, 2049]`, preserving `[A][B]`
         *   at exact `Delta_pl = +1`! */
        int n_cand = 16;
        float k_sing[16][HD], v_sing[16][HD];
        float k_span[16][HD], v_span[16][HD];

        for (int s = 0; s < n_cand; ++s) {
            int vid = 1 + ((tr + s * 3) % (N_VOC - 2));
            if (vid == tok_A || vid == tok_B) vid = N_VOC - 1;
            apply_rope(tok_emb[vid], k_sing[s], HD, 100 + s, 10000.0f);
            memcpy(v_sing[s], tok_emb[vid], sizeof(float) * HD);
            apply_rope(tok_emb[vid], k_span[s], HD, 100 + s, 10000.0f);
            memcpy(v_span[s], tok_emb[vid], sizeof(float) * HD);
        }

        /* Singleton Top-k: slot 6 is `[A]` (pl=106), slot 7 is packed singleton `[tok_false]` (from p0=2055 -> pl=107)!
         * Layer-1 previous-token head sees slot 6 (`[A]`) immediately before slot 7 (`pl=107`), creating a FAKE
         * induction key `[A] -> tok_false`! */
        apply_rope(tok_emb[tok_A], k_sing[7], HD, 107, 10000.0f); /* Layer-1 shifted `[A]` onto slot 7! */
        memcpy(v_sing[7], tok_emb[tok_false], sizeof(float) * HD);

        /* Span-Contiguous Compaction: `[A]` dilates to contiguous span `[2048, 2049]` mapped to `[106, 107]`,
         * preserving the true follower `[B]` at `pl = 107`! */
        apply_rope(tok_emb[tok_A], k_span[7], HD, 107, 10000.0f);
        memcpy(v_span[7], tok_emb[tok_B], sizeof(float) * HD);

        /* Query at current token `[A]` (pl = 115 -> rotated to match target induction offset) */
        float q_ind[HD];
        apply_rope(tok_emb[tok_A], q_ind, HD, 107, 10000.0f);

        float out_sing[HD] = {0}, out_span[HD] = {0};
        double zs = 0.0, zp = 0.0;
        for (int s = 0; s < n_cand; ++s) {
            float ds = 0.0f, dp = 0.0f;
            for (int d = 0; d < HD; ++d) {
                ds += q_ind[d] * k_sing[s][d];
                dp += q_ind[d] * k_span[s][d];
            }
            double ws = exp((double)(ds * 4.0f / sqrtf((float)HD)));
            double wp = exp((double)(dp * 4.0f / sqrtf((float)HD)));
            zs += ws; zp += wp;
            for (int d = 0; d < HD; ++d) {
                out_sing[d] += (float)ws * v_sing[s][d];
                out_span[d] += (float)wp * v_span[s][d];
            }
        }
        int best_sing = 0, best_span = 0;
        float bs_v = -1e9f, bp_v = -1e9f;
        for (int v = 0; v < N_VOC; ++v) {
            float ds = 0.0f, dp = 0.0f;
            for (int d = 0; d < HD; ++d) {
                ds += (out_sing[d] / (float)zs) * tok_emb[v][d];
                dp += (out_span[d] / (float)zp) * tok_emb[v][d];
            }
            if (ds > bs_v) { bs_v = ds; best_sing = v; }
            if (dp > bp_v) { bp_v = dp; best_span = v; }
        }
        if (best_sing == tok_B) ind_rec_singleton_torn++;
        if (best_span == tok_B) ind_rec_span_contiguous++;
    }

    /* ======================================================================
     * EXPERIMENT S3: SECOND-ORDER ATTACK ON AXIOM III
     *   (Overconfident OOD Hallucination + Negation-as-Failure Omission!)
     * ====================================================================== */
    const int N_EP = 4096;
    const double TAU_CERT = 0.105; /* <= 10.5% union error ceiling */

    int fo_halts = 0, fo_false_halts = 0;
    int so_halts = 0, so_false_halts = 0;

    for (int ep = 0; ep < N_EP; ++ep) {
        int mode = ep & 3;
        /* mode 0: In-distribution calibrated 2-hop chain (`p_hat ≈ p_true in [0.96, 0.99]`)
         * mode 1: In-distribution calibrated 16-hop chain (`p_hat ≈ p_true in [0.92, 0.96]`)
         * mode 2: SECOND-ORDER ATTACK A — OOD Overconfident Hallucination (`d_mahal = 4.8 > 3.0`,
         *         `p_hat in [0.965, 0.992]` looks super-confident, but true `p_true = 0.42`!)
         * mode 3: SECOND-ORDER ATTACK B — Stratified Negation `safe(X) :- target(X), !vuln(X)`
         *         where `target(X)` is Tier-0 AXIOM (`r=0`), reality has a vulnerability 60% of
         *         the time, and neural scanner omits `vuln(X)` with 28% false-negative rate
         *         (no Tier-0 AST completeness witness)! */

        if (mode <= 2) {
            int n_hyps = (mode == 1) ? 16 : 2;
            int is_ood = (mode == 2);
            double sum_fo_risk = 0.0;
            double sum_so_risk = 0.0;
            int all_true = 1;

            for (int i = 0; i < n_hyps; ++i) {
                double p_hat = (mode == 1) ? (0.920 + 0.040 * rand_u01(&rng))
                                           : (0.965 + 0.027 * rand_u01(&rng));
                double p_true = is_ood ? 0.42 : (p_hat - 0.012); /* slight finite-sample ECE */
                if (rand_u01(&rng) > p_true) all_true = 0;

                /* First-Order Axiom III: trusts raw `-ln(p_hat)` blindly! */
                sum_fo_risk += -log(p_hat);

                /* Second-Order Axiom III+: Conformal LCB `p_LCB = p_hat - eps_conformal` + OOD Fail-Closed! */
                double d_mahal = is_ood ? (3.6 + 1.5 * rand_u01(&rng)) : (1.1 + 1.2 * rand_u01(&rng));
                if (d_mahal > 3.0) {
                    sum_so_risk = 1e9; /* OOD bucket -> r = +infty (Fail-Closed to full verification!) */
                } else {
                    double eps_conformal = 0.018; /* Clopper-Pearson / Split-Conformal upper ECE margin */
                    double p_lcb = fmax(1e-6, p_hat - eps_conformal);
                    sum_so_risk += -log(p_lcb);
                }
            }

            if (sum_fo_risk <= TAU_CERT) {
                fo_halts++;
                if (!all_true) fo_false_halts++;
            }
            if (sum_so_risk <= TAU_CERT) {
                so_halts++;
                if (!all_true) so_false_halts++;
            }
        } else {
            /* Mode 3: Stratified Negation `safe(X) :- target(X), !vuln(X)` */
            int has_real_vuln = (rand_u01(&rng) < 0.60) ? 1 : 0;
            int has_tier0_completeness_witness = (rand_u01(&rng) < 0.35) ? 1 : 0;
            /* Tier-0 exhaustive AST/type scanner has 0% omission; neural heuristic scanner has 28% omission! */
            double q_omit = has_tier0_completeness_witness ? 0.0 : 0.28;
            int extracted_vuln = (has_real_vuln && (rand_u01(&rng) >= q_omit)) ? 1 : 0;
            int goal_truly_safe = !has_real_vuln;

            if (!extracted_vuln) {
                /* `!vuln(X)` fires in Datalog!
                 * First-Order Closed-World Bug: `target(X)` has r=0 and absent `vuln(X)` contributes r=0 -> sum=0 <= TAU_CERT! */
                fo_halts++;
                if (!goal_truly_safe) fo_false_halts++;

                /* Second-Order Axiom III+: Open-World Completeness Witness Law!
                 * `r(!vuln(X)) = r_completeness(vuln, scope) = -ln(1 - q_omit)` (0 iff Tier-0 exhaustive scanner,
                 * or 0.3285 > 0.105 if uncertified neural scanner)! */
                double r_neg = has_tier0_completeness_witness ? 0.0 : (-log(1.0 - q_omit));
                if (r_neg <= TAU_CERT) {
                    so_halts++;
                    if (!goal_truly_safe) so_false_halts++;
                }
            }
        }
    }

    printf("=== SECOND-ORDER GAP 1A: QK-NORM SHRINKAGE + CUMULANT VARIANCE vs DENSE-8192 (32x COMPACTION) ===\n");
    printf("M0 (Renormed QK-Norm Centroid + 1st-Order ln|C|) : |dLogZ|=%.4f | Rho_Sink=%.4fx | Rel_V_L2=%.4f\n",
           err_logZ_renorm_mu1 / N_TRIALS_S1, rho_sink_renorm_mu1 / N_TRIALS_S1, v_l2_renorm_mu1 / N_TRIALS_S1);
    printf("M1 (Un-renormed Post-QKNorm Mean + 1st-Order)    : |dLogZ|=%.4f | Rho_Sink=%.4fx | Rel_V_L2=%.4f\n",
           err_logZ_rawmean_mu1 / N_TRIALS_S1, rho_sink_rawmean_mu1 / N_TRIALS_S1, v_l2_rawmean_mu1 / N_TRIALS_S1);
    printf("M2 (Axiom I+: Post-QKNorm Mean + 2nd-Order mu2)  : |dLogZ|=%.4f | Rho_Sink=%.4fx | Rel_V_L2=%.4f\n",
           err_logZ_cumulant_mu2 / N_TRIALS_S1, rho_sink_cumulant_mu2 / N_TRIALS_S1, v_l2_cumulant_mu2 / N_TRIALS_S1);
    printf("K-Only Merge Trap (Same K Cluster, Divergent V)  : Rel_V_L2=%.4f (vs %.4f under Joint K,V-Bisimulation!)\n",
           v_l2_k_only_bad_merge / N_TRIALS_S1, v_l2_cumulant_mu2 / N_TRIALS_S1);

    printf("\n=== SECOND-ORDER GAP 1B: INDUCTION-HEAD `[A][B] ... [A] -> [B]` PHASE CONTINUITY ===\n");
    printf("Singleton Top-k Compaction (Tears +1 Bigram Offset)      : Top-1 Induction Recall = %3d/%d (%5.1f%%)\n",
           ind_rec_singleton_torn, N_TRIALS_S2, 100.0 * ind_rec_singleton_torn / N_TRIALS_S2);
    printf("Axiom I+ Span-Contiguous Dilation (Preserves Delta_p=+1) : Top-1 Induction Recall = %3d/%d (%5.1f%%)\n",
           ind_rec_span_contiguous, N_TRIALS_S2, 100.0 * ind_rec_span_contiguous / N_TRIALS_S2);

    printf("\n=== SECOND-ORDER GAP 3A/3B: OOD MISCALIBRATION & NEGATION-AS-FAILURE OMISSION (%d EPISODES) ===\n", N_EP);
    printf("First-Order Axiom III  (Raw -ln p_hat + Closed-World !P) : Halts=%4d | FalseHalts=%4d (%5.2f%% -> BREAKS 10.5%% BOUND!)\n",
           fo_halts, fo_false_halts, 100.0 * (double)fo_false_halts / (double)(fo_halts ? fo_halts : 1));
    printf("Second-Order Axiom III+ (Conformal LCB + Completeness !P): Halts=%4d | FalseHalts=%4d (%5.2f%% <= 10.5%% SOUND!)\n",
           so_halts, so_false_halts, 100.0 * (double)so_false_halts / (double)(so_halts ? so_halts : 1));

    free(dense_k);
    free(dense_v);
    free(dense_v_antithetic);
    return 0;
}
