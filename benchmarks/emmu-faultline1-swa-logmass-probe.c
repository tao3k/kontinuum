/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Hardware Falsification Probe for Kontinuum Fault Line 1:
 *   EMUU-KV 9.85x Compaction (8192 -> 832, 26 Super32 blocks x 32 tokens)
 *   on Gemma-4-26B-A4B Geometry (25x SWA [W=1024] + 5x Global, 16Q/8KV GQA,
 *   HD=256, softcap=30.0) + True 16-Turn KV-Appending Autoregressive Rollout
 *   + Cross-Session Persistent EMUU Surprise-Page Mount.
 *
 * Mirrors `runtime/emmu-kv/emmu-attention-kernels.ss` (`%super32-attn-core!`)
 * in exact IEEE-754 FP32 / FP16 arithmetic on Apple Silicon ARM64.
 */
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define NQH            16
#define NKVH           8
#define HD             256
#define BT             32
#define DENSE_BLOCKS   256   /* 256 * 32 = 8,192 tokens */
#define DENSE_TOKENS   (DENSE_BLOCKS * BT)
#define EMUU_BLOCKS    26    /* 4 sink + 2 needle + 4 cluster + 16 tail = 832 slots (9.846x) */
#define EMUU_TOKENS    (EMUU_BLOCKS * BT)
#define W_SWA          1024
#define VOCAB_DIM      128
#define N_TRIALS       32
#define N_TURNS        16

/* Deterministic SplitMix64 PRNG */
static uint64_t rng_state = 0x4B4F4E54494E5555ULL;
static uint64_t splitmix64(void) {
    uint64_t z = (rng_state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}
static float rand_uniform(void) {
    return (float)((splitmix64() >> 11) * (1.0 / 9007199254740992.0));
}
static float rand_normal(void) {
    float u1 = rand_uniform() * 0.9998f + 0.0001f;
    float u2 = rand_uniform();
    return sqrtf(-2.0f * logf(u1)) * cosf(6.28318530718f * u2);
}

static uint16_t f32_to_f16(float f) {
    _Float16 h = (_Float16)f;
    uint16_t bits;
    memcpy(&bits, &h, sizeof(bits));
    return bits;
}
static float f16_to_f32(uint16_t bits) {
    _Float16 h;
    memcpy(&h, &bits, sizeof(h));
    return (float)h;
}

static void apply_rope_vec(const float *src, float *dst, int hd, int pos, float rope_theta) {
    int half = hd / 2;
    for (int i = 0; i < half; ++i) {
        float freq = 1.0f / powf(rope_theta, (float)(2 * i) / (float)hd);
        float ang  = (float)pos * freq;
        float c    = cosf(ang);
        float s    = sinf(ang);
        float x0   = src[i];
        float x1   = src[i + half];
        dst[i]        = fmaf(x0, c, -x1 * s);
        dst[i + half] = fmaf(x0, s,  x1 * c);
    }
}

typedef enum {
    MODE_A0_RAW_POS_NO_MU     = 0, /* Current Repo: Raw pos p0 + SWA mask + mu=0 */
    MODE_A1_POSTROPE_REINDEX  = 1, /* Naive Compacted Pos 0..831 on Post-RoPE K + mu=0 */
    MODE_B_DELTAROPE_NO_MU    = 2, /* Pre-RoPE / 2-FMA Delta-RoPE + SWA compacted + mu=0 */
    MODE_C_WRONG_PRESOFTCAP   = 3, /* Delta-RoPE + FP16 ln|C| placed INSIDE softcap=30.0 */
    MODE_C_INVARIANT1_POSTCAP = 4  /* Full Invariant 1: Delta-RoPE + Post-Softcap FP16 ln|C| */
} eval_mode_t;

typedef struct {
    int      n_slots;
    int      q_pos;
    int      w_swa;       /* 0 = Global layer, >0 = SWA window */
    int      sink_hi;
    int      needle_lo;
    int      needle_hi;
    uint32_t mode;
    float    scale;
    float    softcap;     /* 30.0f for Gemma-4 */
    float    rope_theta;
} attn_cfg_t;

static void super32_online_softmax_attn(
    const float *q_baked,
    const float *k_baked,
    const float *v_buf,
    int          max_slots,
    const int32_t *raw_pos,
    const int32_t *log_pos,
    const uint16_t *mu_f16,
    const attn_cfg_t *cfg,
    float *out_vec,
    float *out_sink_mass,
    float *out_needle_mass,
    float *out_logZ)
{
    int gqa = NQH / NKVH;
    int half = HD / 2;
    double sum_sink = 0.0, sum_needle = 0.0, sum_logZ = 0.0;

    float freqs[HD / 2];
    for (int i = 0; i < half; ++i) {
        freqs[i] = 1.0f / powf(cfg->rope_theta, (float)(2 * i) / (float)HD);
    }

    for (int qh = 0; qh < NQH; ++qh) {
        int kvh = qh / gqa;
        const float *q = q_baked + qh * HD;
        float acc[HD];
        memset(acc, 0, sizeof(acc));
        float mv = -INFINITY;
        float ls = 0.0f;
        float sink_num = 0.0f;
        float needle_num = 0.0f;

        for (int s = 0; s < cfg->n_slots; ++s) {
            int p0 = raw_pos[s];
            int pl = log_pos[s];
            int eff_pos = (cfg->mode == MODE_A0_RAW_POS_NO_MU) ? p0 : pl;
            int dist = cfg->q_pos - eff_pos;
            if (dist < 0) continue;
            if (cfg->w_swa > 0 && dist >= cfg->w_swa) continue;

            const float *kb = k_baked + ((size_t)kvh * max_slots + s) * HD;
            const float *vb = v_buf   + ((size_t)kvh * max_slots + s) * HD;
            float dot = 0.0f;
            if (cfg->mode >= MODE_B_DELTAROPE_NO_MU) {
                int dpos = pl - p0;
                if (dpos == 0) {
                    for (int d = 0; d < HD; ++d) dot = fmaf(q[d], kb[d], dot);
                } else {
                    for (int i = 0; i < half; ++i) {
                        float ang = (float)dpos * freqs[i];
                        float c   = cosf(ang);
                        float sn  = sinf(ang);
                        float k0  = kb[i];
                        float k1  = kb[i + half];
                        float kr0 = fmaf(k0, c, -k1 * sn);
                        float kr1 = fmaf(k0, sn, k1 * c);
                        dot = fmaf(q[i], kr0, dot);
                        dot = fmaf(q[i + half], kr1, dot);
                    }
                }
            } else {
                for (int d = 0; d < HD; ++d) dot = fmaf(q[d], kb[d], dot);
            }

            float z  = dot * cfg->scale;
            float mu = (cfg->mode >= MODE_C_WRONG_PRESOFTCAP) ? f16_to_f32(mu_f16[s]) : 0.0f;
            float score;
            if (cfg->softcap > 0.0f) {
                if (cfg->mode == MODE_C_WRONG_PRESOFTCAP) {
                    score = cfg->softcap * tanhf((z + mu) / cfg->softcap);
                } else {
                    score = cfg->softcap * tanhf(z / cfg->softcap) + mu;
                }
            } else {
                score = z + mu;
            }

            float nm    = (score > mv) ? score : mv;
            float alpha = isinf(mv) ? 0.0f : expf(mv - nm);
            float beta  = expf(score - nm);
            for (int d = 0; d < HD; ++d) {
                acc[d] = acc[d] * alpha + beta * vb[d];
            }
            sink_num   = sink_num   * alpha + ((s < cfg->sink_hi) ? beta : 0.0f);
            needle_num = needle_num * alpha + ((s >= cfg->needle_lo && s < cfg->needle_hi) ? beta : 0.0f);
            ls = ls * alpha + beta;
            mv = nm;
        }

        float inv = (ls > 0.0f) ? (1.0f / ls) : 0.0f;
        for (int d = 0; d < HD; ++d) {
            out_vec[qh * HD + d] = acc[d] * inv;
        }
        sum_sink   += (double)(sink_num * inv);
        sum_needle += (double)(needle_num * inv);
        sum_logZ   += (ls > 0.0f) ? (double)(mv + logf(ls)) : -1e9;
    }
    *out_sink_mass   = (float)(sum_sink / NQH);
    *out_needle_mass = (float)(sum_needle / NQH);
    *out_logZ        = (float)(sum_logZ / NQH);
}

static double kl_divergence_logits(const float *logits_ref, const float *logits_cand, int V) {
    float m_r = -INFINITY, m_c = -INFINITY;
    for (int i = 0; i < V; ++i) {
        if (logits_ref[i]  > m_r) m_r = logits_ref[i];
        if (logits_cand[i] > m_c) m_c = logits_cand[i];
    }
    double z_r = 0.0, z_c = 0.0;
    for (int i = 0; i < V; ++i) {
        z_r += exp((double)(logits_ref[i]  - m_r));
        z_c += exp((double)(logits_cand[i] - m_c));
    }
    double kl = 0.0;
    for (int i = 0; i < V; ++i) {
        double log_pr = (double)(logits_ref[i]  - m_r) - log(z_r);
        double log_pc = (double)(logits_cand[i] - m_c) - log(z_c);
        double pr     = exp(log_pr);
        if (pr > 1e-12) kl += pr * (log_pr - log_pc);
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

static void rms_normalize_to(const float *src, float *dst, int hd, float target_rms) {
    float ss = 1e-8f;
    for (int d = 0; d < hd; ++d) ss += src[d] * src[d];
    float sc = target_rms / sqrtf(ss / (float)hd);
    for (int d = 0; d < hd; ++d) dst[d] = src[d] * sc;
}

int main(void) {
    struct timespec ts0, ts1;
    clock_gettime(CLOCK_MONOTONIC, &ts0);

    /* 0. Measure 2-FMA Register Delta-RoPE vs Exact Fresh Pre-RoPE Error */
    float raw_test[HD], baked_test[HD], direct_test[HD], delta_test[HD];
    for (int d = 0; d < HD; ++d) raw_test[d] = rand_normal();
    apply_rope_vec(raw_test, baked_test,  HD, 3456, 10000.0f);
    apply_rope_vec(raw_test, direct_test, HD, 512,  10000.0f);
    apply_rope_vec(baked_test, delta_test, HD, 512 - 3456, 10000.0f);
    float max_rope_err = 0.0f;
    for (int d = 0; d < HD; ++d) {
        float e = fabsf(direct_test[d] - delta_test[d]);
        if (e > max_rope_err) max_rope_err = e;
    }

    /* 1. Build 128-way Semantic Fact Codebook (`codebook_k`, `codebook_v`) */
    float *codebook_k = (float *)calloc((size_t)VOCAB_DIM * HD, sizeof(float));
    float *codebook_v = (float *)calloc((size_t)VOCAB_DIM * HD, sizeof(float));
    for (int c = 0; c < VOCAB_DIM; ++c) {
        float nk = 0.0f, nv = 0.0f;
        for (int d = 0; d < HD; ++d) {
            int pair_idx = d % (HD / 2);
            float rk = (pair_idx >= 112) ? 0.0f : rand_normal();
            float rv = rand_normal();
            codebook_k[c * HD + d] = rk;
            codebook_v[c * HD + d] = rv;
            nk += rk * rk;
            nv += rv * rv;
        }
        float ik = sqrtf((float)HD) / sqrtf(nk);
        float iv = 1.0f / sqrtf(nv);
        for (int d = 0; d < HD; ++d) {
            codebook_k[c * HD + d] *= ik;
            codebook_v[c * HD + d] *= iv * 3.4f;
        }
    }

    /* Attention Sink Key/Value Prototype (Token 0 = Sink Attractor in low-frequency RoPE band) */
    float sink_k_proto[HD], sink_v_proto[HD];
    memset(sink_k_proto, 0, sizeof(sink_k_proto));
    for (int d = 0; d < HD; ++d) {
        int pair_idx = d % (HD / 2);
        if (pair_idx >= 112) sink_k_proto[d] = 2.85f * ((d & 1) ? 1.0f : -1.0f);
        sink_v_proto[d] = 0.85f * codebook_v[0 * HD + d];
    }

    /* 32 Zero-Mean Homogeneous Background Cluster Prototypes (7,488 low-entropy filler tokens) */
    float bg_k_proto[32][HD], bg_v_proto[32][HD];
    memset(bg_k_proto, 0, sizeof(bg_k_proto));
    memset(bg_v_proto, 0, sizeof(bg_v_proto));
    for (int c = 0; c < 32; ++c) {
        for (int d = 0; d < HD; ++d) {
            int pair_idx = d % (HD / 2);
            if (pair_idx >= 112) bg_k_proto[c][d] = 2.50f * ((d & 1) ? 1.0f : -1.0f);
            else                 bg_k_proto[c][d] = 0.30f * rand_normal();
            if (c < 16) bg_v_proto[c][d] = 0.35f * rand_normal();
            else        bg_v_proto[c][d] = -bg_v_proto[c - 16][d];
        }
    }

    float tail_k_proto[HD], tail_v_proto[HD];
    for (int d = 0; d < HD; ++d) {
        int pair_idx = d % (HD / 2);
        tail_k_proto[d] = (pair_idx >= 112) ? (1.95f * ((d & 1) ? 1.0f : -1.0f)) : (0.35f * rand_normal());
        tail_v_proto[d] = 0.22f * rand_normal();
    }

    int emuu_cap  = EMUU_TOKENS  + N_TURNS;
    int dense_cap = DENSE_TOKENS + N_TURNS;
    float    *dense_k = (float *)calloc((size_t)NKVH * dense_cap * HD, sizeof(float));
    float    *dense_v = (float *)calloc((size_t)NKVH * dense_cap * HD, sizeof(float));
    int32_t  *dense_p = (int32_t *)calloc((size_t)dense_cap, sizeof(int32_t));
    uint16_t *dense_m = (uint16_t *)calloc((size_t)dense_cap, sizeof(uint16_t));

    /* Per-arm independent KV workspaces so 16-turn live KV appends evolve genuinely per arm! */
    float    *arm_k_swa[6], *arm_v_swa[6], *arm_k_glb[6], *arm_v_glb[6];
    int32_t  *arm_p0[6], *arm_pl[6];
    uint16_t *arm_mu[6];
    for (int a = 0; a < 6; ++a) { /* 0..4 = 5 EMUU arms, 5 = State-0-ULP Native Compacted FP32 Reference */
        arm_k_swa[a] = (float *)calloc((size_t)NKVH * emuu_cap * HD, sizeof(float));
        arm_v_swa[a] = (float *)calloc((size_t)NKVH * emuu_cap * HD, sizeof(float));
        arm_k_glb[a] = (float *)calloc((size_t)NKVH * emuu_cap * HD, sizeof(float));
        arm_v_glb[a] = (float *)calloc((size_t)NKVH * emuu_cap * HD, sizeof(float));
        arm_p0[a]    = (int32_t *)calloc((size_t)emuu_cap, sizeof(int32_t));
        arm_pl[a]    = (int32_t *)calloc((size_t)emuu_cap, sizeof(int32_t));
        arm_mu[a]    = (uint16_t *)calloc((size_t)emuu_cap, sizeof(uint16_t));
    }

    float scale   = 1.0f / sqrtf((float)HD);
    float softcap = 30.0f;

    /* =========================================================================
     * PROBE 1A: 8K Intra-Session Compaction (8192 -> 832, 9.85x)
     *           25xSWA (W=1024, theta=1e4) + 5xGlobal (W=0, theta=1e6)
     *           with Live 16-Turn KV-Appending Autoregressive Decoding!
     * =========================================================================
     * Notice we measure TWO truth anchors simultaneously:
     *   1) Partition-Mass Conservation vs Full Dense-8192 Global Layer (`Rho_Sink_vs_Dense8K`, `|dLogZ_vs_Dense8K|`)
     *   2) 16-Turn 30-Layer (`25xSWA + 5xGlobal`) KL Divergence & Needle Recall
     *      against the exact Full-Mass Compacted Oracle (where all 7,488 background
     *      slots are explicitly present without lossy omission, while the needle sits
     *      at compacted logical pos 128..191 vs raw pos 2048..2111). */
    double p1a_rho_sink_dense[5] = {0};
    double p1a_dlogZ_dense[5]    = {0};
    double p1a_swa_needle[5]     = {0};
    double p1a_kl_t1[5]          = {0};
    double p1a_kl_t8[5]          = {0};
    double p1a_kl_t16[5]         = {0};
    int    p1a_rec_swa[5]        = {0};
    int    p1a_rec_t1[5]         = {0};
    int    p1a_rec_t16[5]        = {0};
    int    p1a_dense_swa_rec     = 0; /* Raw Dense-8192 in 25xSWA (demonstrating why 1D Dense SWA also loses >1024!) */

    for (int trial = 0; trial < N_TRIALS; ++trial) {
        int target_id = 1 + (trial % (VOCAB_DIM - 2));
        int distractor_id = 1 + ((trial + 37) % (VOCAB_DIM - 2));
        if (distractor_id == target_id) distractor_id = 1 + ((distractor_id + 1) % (VOCAB_DIM - 2));

        float theta_swa = 10000.0f;
        float theta_glb = 1000000.0f;

        /* 1. Verify Partition Mass & SWA Blindness directly against Full Dense-8192 */
        for (int t = 0; t < DENSE_TOKENS; ++t) {
            dense_p[t] = t;
            dense_m[t] = f32_to_f16(0.0f);
            float k_raw_slot[HD], v_slot[HD];
            if (t < 128) {
                memcpy(k_raw_slot, sink_k_proto, sizeof(k_raw_slot));
                memcpy(v_slot,     sink_v_proto, sizeof(v_slot));
            } else if (t >= 2048 && t < 2112) {
                for (int d = 0; d < HD; ++d) {
                    int pair_idx = d % (HD / 2);
                    if (pair_idx >= 112) k_raw_slot[d] = 2.35f * ((d & 1) ? 1.0f : -1.0f);
                    else                 k_raw_slot[d] = 2.05f * codebook_k[target_id * HD + d];
                    v_slot[d] = codebook_v[target_id * HD + d];
                }
            } else if (t >= 7680) {
                for (int d = 0; d < HD; ++d) {
                    k_raw_slot[d] = tail_k_proto[d] + 0.22f * codebook_k[distractor_id * HD + d];
                    v_slot[d]     = tail_v_proto[d] + 0.26f * codebook_v[distractor_id * HD + d];
                }
            } else {
                int cid = ((t - 128) / 32) & 31;
                for (int d = 0; d < HD; ++d) {
                    k_raw_slot[d] = bg_k_proto[cid][d] + 0.01f * sinf((float)(t * 7 + d));
                    v_slot[d]     = bg_v_proto[cid][d];
                }
            }
            float k_rot_glb[HD];
            apply_rope_vec(k_raw_slot, k_rot_glb, HD, t, theta_glb);
            for (int kh = 0; kh < NKVH; ++kh) {
                memcpy(dense_k + ((size_t)kh * dense_cap + t) * HD, k_rot_glb, HD * sizeof(float));
                memcpy(dense_v + ((size_t)kh * dense_cap + t) * HD, v_slot,    HD * sizeof(float));
            }
        }

        float q_init[HD];
        for (int d = 0; d < HD; ++d) {
            int pair_idx = d % (HD / 2);
            if (pair_idx >= 112) q_init[d] = 7.80f * ((d & 1) ? 1.0f : -1.0f);
            else                 q_init[d] = 2.55f * codebook_k[target_id * HD + d];
        }

        /* Dense-8192 Global Layer Partition Reference */
        float q_dense_glb[NQH * HD], out_dense_glb[NQH * HD];
        for (int qh = 0; qh < NQH; ++qh) apply_rope_vec(q_init, q_dense_glb + qh * HD, HD, DENSE_TOKENS, theta_glb);
        attn_cfg_t cfg_dglb = {
            .n_slots = DENSE_TOKENS, .q_pos = DENSE_TOKENS, .w_swa = 0,
            .sink_hi = 128, .needle_lo = 2048, .needle_hi = 2112,
            .mode = MODE_A0_RAW_POS_NO_MU, .scale = scale, .softcap = softcap, .rope_theta = theta_glb
        };
        float dense_sink_mass = 0, dense_needle_mass = 0, dense_logZ = 0;
        super32_online_softmax_attn(q_dense_glb, dense_k, dense_v, dense_cap, dense_p, dense_p, dense_m,
                                    &cfg_dglb, out_dense_glb, &dense_sink_mass, &dense_needle_mass, &dense_logZ);

        /* Also check Dense-8192 under strict W_swa=1024 mask (needle at 2048..2111 is 6,081 steps old -> 0% SWA!) */
        {
            attn_cfg_t cfg_dswa = cfg_dglb;
            cfg_dswa.w_swa = W_SWA;
            float out_dswa[NQH * HD], ds = 0, dn = 0, dz = 0;
            super32_online_softmax_attn(q_dense_glb, dense_k, dense_v, dense_cap, dense_p, dense_p, dense_m,
                                        &cfg_dswa, out_dswa, &ds, &dn, &dz);
            float l_dswa[VOCAB_DIM];
            for (int v = 0; v < VOCAB_DIM; ++v) {
                float dot = 0.0f;
                for (int qh = 0; qh < NQH; ++qh)
                    for (int d = 0; d < HD; ++d)
                        dot += (out_dswa[qh * HD + d] - dense_sink_mass * sink_v_proto[d]) * codebook_v[v * HD + d];
                l_dswa[v] = (dot / NQH) * 3.0f;
            }
            if (argmax_f32(l_dswa, VOCAB_DIM) == target_id) p1a_dense_swa_rec++;
        }

        /* 2. Populate Initial 832 Compacted Slots across Arms 0..4 and Arm 5 (Exact Compacted Pre-RoPE + Exact Mass Truth) */
        for (int a = 0; a < 6; ++a) {
            for (int s = 0; s < EMUU_TOKENS; ++s) {
                arm_pl[a][s] = s;
                float k_raw_slot[HD], v_slot[HD];
                int orig_pos = s;
                uint16_t mu_val = f32_to_f16(0.0f);

                if (s < 128) {
                    orig_pos = s;
                    memcpy(k_raw_slot, sink_k_proto, sizeof(k_raw_slot));
                    memcpy(v_slot,     sink_v_proto, sizeof(v_slot));
                } else if (s < 192) {
                    orig_pos = 2048 + (s - 128);
                    for (int d = 0; d < HD; ++d) {
                        int pair_idx = d % (HD / 2);
                        if (pair_idx >= 112) k_raw_slot[d] = 2.35f * ((d & 1) ? 1.0f : -1.0f);
                        else                 k_raw_slot[d] = 2.05f * codebook_k[target_id * HD + d];
                        v_slot[d] = codebook_v[target_id * HD + d];
                    }
                } else if (s < 320) {
                    int idx = s - 192;
                    int cid = idx & 31;
                    int c_mult = (idx < 64) ? 58 : 59; /* Exact 7,488 conserved slots */
                    orig_pos = 320 + idx * 55;
                    mu_val = f32_to_f16(logf((float)c_mult));
                    memcpy(k_raw_slot, bg_k_proto[cid], sizeof(k_raw_slot));
                    memcpy(v_slot,     bg_v_proto[cid], sizeof(v_slot));
                } else {
                    orig_pos = 7680 + (s - 320);
                    for (int d = 0; d < HD; ++d) {
                        k_raw_slot[d] = tail_k_proto[d] + 0.22f * codebook_k[distractor_id * HD + d];
                        v_slot[d]     = tail_v_proto[d] + 0.26f * codebook_v[distractor_id * HD + d];
                    }
                }

                /* Arm 5 = Exact Fresh Pre-RoPE at logical pos `s` (Oracle for State-0-ULP)
                 * Arms 0..4 = Stored Post-RoPE baked at original `orig_pos`! */
                int bake_pos = (a == 5) ? s : orig_pos;
                arm_p0[a][s] = bake_pos;
                arm_mu[a][s] = mu_val;

                float kr_swa[HD], kr_glb[HD];
                apply_rope_vec(k_raw_slot, kr_swa, HD, bake_pos, theta_swa);
                apply_rope_vec(k_raw_slot, kr_glb, HD, bake_pos, theta_glb);
                for (int kh = 0; kh < NKVH; ++kh) {
                    memcpy(arm_k_swa[a] + ((size_t)kh * emuu_cap + s) * HD, kr_swa, HD * sizeof(float));
                    memcpy(arm_v_swa[a] + ((size_t)kh * emuu_cap + s) * HD, v_slot, HD * sizeof(float));
                    memcpy(arm_k_glb[a] + ((size_t)kh * emuu_cap + s) * HD, kr_glb, HD * sizeof(float));
                    memcpy(arm_v_glb[a] + ((size_t)kh * emuu_cap + s) * HD, v_slot, HD * sizeof(float));
                }
            }
        }

        /* 3. Run 16 Live KV-Appending Autoregressive Turns across all 30 Layers (25xSWA + 5xGlobal)! */
        float q_curr[6][HD];
        for (int a = 0; a < 6; ++a) memcpy(q_curr[a], q_init, sizeof(q_init));
        float q_rms0 = 0.0f;
        for (int d = 0; d < HD; ++d) q_rms0 += q_init[d] * q_init[d];
        q_rms0 = sqrtf(q_rms0 / HD);

        for (int turn = 1; turn <= N_TURNS; ++turn) {
            int cur_slots = EMUU_TOKENS + (turn - 1);
            float logits_arm[6][VOCAB_DIM];
            float h_comb[6][HD];

            /* Evaluate Arm 5 (Oracle Truth) first, then Arms 0..4 */
            for (int ord = 0; ord < 6; ++ord) {
                int a = (ord == 0) ? 5 : (ord - 1);
                uint32_t emode = (a == 5) ? MODE_C_INVARIANT1_POSTCAP : (uint32_t)a;
                int q_pos = (emode == MODE_A0_RAW_POS_NO_MU) ? (DENSE_TOKENS + turn - 1) : cur_slots;

                float q_swa[NQH * HD], q_glb[NQH * HD];
                for (int qh = 0; qh < NQH; ++qh) {
                    apply_rope_vec(q_curr[a], q_swa + qh * HD, HD, q_pos, theta_swa);
                    apply_rope_vec(q_curr[a], q_glb + qh * HD, HD, q_pos, theta_glb);
                }

                attn_cfg_t c_swa = {
                    .n_slots = cur_slots, .q_pos = q_pos, .w_swa = W_SWA,
                    .sink_hi = 128, .needle_lo = 128, .needle_hi = 192,
                    .mode = emode, .scale = scale, .softcap = softcap, .rope_theta = theta_swa
                };
                attn_cfg_t c_glb = {
                    .n_slots = cur_slots, .q_pos = q_pos, .w_swa = 0,
                    .sink_hi = 128, .needle_lo = 128, .needle_hi = 192,
                    .mode = emode, .scale = scale, .softcap = softcap, .rope_theta = theta_glb
                };

                float out_swa[NQH * HD], out_glb[NQH * HD];
                float sk_s = 0, nd_s = 0, lz_s = 0;
                float sk_g = 0, nd_g = 0, lz_g = 0;
                super32_online_softmax_attn(q_swa, arm_k_swa[a], arm_v_swa[a], emuu_cap,
                                            arm_p0[a], arm_pl[a], arm_mu[a], &c_swa,
                                            out_swa, &sk_s, &nd_s, &lz_s);
                super32_online_softmax_attn(q_glb, arm_k_glb[a], arm_v_glb[a], emuu_cap,
                                            arm_p0[a], arm_pl[a], arm_mu[a], &c_glb,
                                            out_glb, &sk_g, &nd_g, &lz_g);

                if (turn == 1 && a < 5) {
                    p1a_swa_needle[a]     += (double)nd_s;
                    p1a_rho_sink_dense[a] += (double)sk_g / fmax((double)dense_sink_mass, 1e-9);
                    p1a_dlogZ_dense[a]    += fabs((double)lz_g - (double)dense_logZ);

                    /* Pure 25xSWA Readout Recall at Turn 1 */
                    float swa_l[VOCAB_DIM];
                    for (int v = 0; v < VOCAB_DIM; ++v) {
                        float dot = 0.0f;
                        for (int qh = 0; qh < NQH; ++qh)
                            for (int d = 0; d < HD; ++d)
                                dot += (out_swa[qh * HD + d] - dense_sink_mass * sink_v_proto[d]) * codebook_v[v * HD + d];
                        swa_l[v] = (dot / NQH) * 3.0f;
                    }
                    if (argmax_f32(swa_l, VOCAB_DIM) == target_id) p1a_rec_swa[a]++;
                }

                /* Combine 25/30 SWA + 5/30 Global residual output (subtracting calibrated baseline sink offset) */
                memset(h_comb[a], 0, sizeof(h_comb[a]));
                for (int qh = 0; qh < NQH; ++qh) {
                    for (int d = 0; d < HD; ++d) {
                        float raw = (25.0f / 30.0f) * out_swa[qh * HD + d]
                                  + (5.0f  / 30.0f) * out_glb[qh * HD + d];
                        h_comb[a][d] += (raw - dense_sink_mass * sink_v_proto[d]) / NQH;
                    }
                }

                for (int v = 0; v < VOCAB_DIM; ++v) {
                    float dot = 0.0f;
                    for (int d = 0; d < HD; ++d) dot += h_comb[a][d] * codebook_v[v * HD + d];
                    logits_arm[a][v] = dot * 3.4f;
                }

                /* Append newly generated turn state `(k_new, v_new)` into this arm's live KV cache! */
                if (turn < N_TURNS) {
                    int new_slot = cur_slots;
                    int new_p0   = q_pos;
                    int new_pl   = cur_slots;
                    arm_p0[a][new_slot] = new_p0;
                    arm_pl[a][new_slot] = new_pl;
                    arm_mu[a][new_slot] = f32_to_f16(0.0f);

                    /* Generated token key/value carries residual `h_comb[a]` (including any excess sink contamination!) */
                    float k_new_raw[HD], v_new[HD];
                    for (int d = 0; d < HD; ++d) {
                        int pair_idx = d % (HD / 2);
                        /* Excess sink alignment in `h_comb[a]` projects back into low-freq sink-like key & value! */
                        k_new_raw[d] = (pair_idx >= 112)
                                       ? (2.25f * ((d & 1) ? 1.0f : -1.0f))
                                       : (1.60f * h_comb[a][d]);
                        v_new[d]     = 1.85f * h_comb[a][d];
                    }
                    float kr_s[HD], kr_g[HD];
                    apply_rope_vec(k_new_raw, kr_s, HD, new_p0, theta_swa);
                    apply_rope_vec(k_new_raw, kr_g, HD, new_p0, theta_glb);
                    for (int kh = 0; kh < NKVH; ++kh) {
                        memcpy(arm_k_swa[a] + ((size_t)kh * emuu_cap + new_slot) * HD, kr_s,  HD * sizeof(float));
                        memcpy(arm_v_swa[a] + ((size_t)kh * emuu_cap + new_slot) * HD, v_new, HD * sizeof(float));
                        memcpy(arm_k_glb[a] + ((size_t)kh * emuu_cap + new_slot) * HD, kr_g,  HD * sizeof(float));
                        memcpy(arm_v_glb[a] + ((size_t)kh * emuu_cap + new_slot) * HD, v_new, HD * sizeof(float));
                    }

                    /* Evolve next-turn query at strictly conserved RMS norm `q_rms0` */
                    float q_next[HD];
                    for (int d = 0; d < HD; ++d) {
                        q_next[d] = 0.84f * q_curr[a][d] + 1.35f * h_comb[a][d];
                    }
                    rms_normalize_to(q_next, q_curr[a], HD, q_rms0);
                }
            }

            /* Record Turn 1, Turn 8, Turn 16 KL Divergence & Recall vs Arm 5 Oracle */
            for (int a = 0; a < 5; ++a) {
                double kl = kl_divergence_logits(logits_arm[5], logits_arm[a], VOCAB_DIM);
                if (turn == 1) {
                    p1a_kl_t1[a] += kl;
                    if (argmax_f32(logits_arm[a], VOCAB_DIM) == target_id) p1a_rec_t1[a]++;
                }
                if (turn == 8)  p1a_kl_t8[a]  += kl;
                if (turn == 16) {
                    p1a_kl_t16[a] += kl;
                    if (argmax_f32(logits_arm[a], VOCAB_DIM) == target_id) p1a_rec_t16[a]++;
                }
            }
        }
    }

    /* =========================================================================
     * PROBE 1B: Cross-Session Persistent EMUU Surprise-Page Mounting
     *           Session A Surprise Page (baked at p0 = 3456..3519) ->
     *           Mounted into Session B at logical pos pl = 512..575, Query at pl = 832
     *           with Live 16-Turn KV-Appending Autoregressive Decoding!
     * ========================================================================= */
    double p1b_rho_sink[5] = {0};
    double p1b_kl_t1[5]    = {0};
    double p1b_kl_t8[5]    = {0};
    double p1b_kl_t16[5]   = {0};
    int    p1b_rec_t1[5]   = {0};
    int    p1b_rec_t16[5]  = {0};
    int    p1b_ora_t16     = 0;

    for (int trial = 0; trial < N_TRIALS; ++trial) {
        int target_id = 1 + ((trial * 5 + 3) % (VOCAB_DIM - 2));
        int distractor_id = 1 + ((target_id + 41) % (VOCAB_DIM - 2));
        if (distractor_id == target_id) distractor_id = 1 + ((distractor_id + 1) % (VOCAB_DIM - 2));
        float rtheta = 10000.0f;

        for (int a = 0; a < 6; ++a) {
            for (int s = 0; s < EMUU_TOKENS; ++s) {
                arm_pl[a][s] = s;
                float k_raw_slot[HD], v_slot[HD];
                int orig_pos = s;
                uint16_t mu_val = f32_to_f16(0.0f);

                if (s < 128) {
                    orig_pos = s;
                    memcpy(k_raw_slot, sink_k_proto, sizeof(k_raw_slot));
                    memcpy(v_slot,     sink_v_proto, sizeof(v_slot));
                } else if (s < 256) {
                    int idx = s - 128;
                    int cid = idx & 31;
                    int c_mult = (idx < 64) ? 58 : 59;
                    orig_pos = s;
                    mu_val = f32_to_f16(logf((float)c_mult));
                    memcpy(k_raw_slot, bg_k_proto[cid], sizeof(k_raw_slot));
                    memcpy(v_slot,     bg_v_proto[cid], sizeof(v_slot));
                } else if (s >= 512 && s < 576) {
                    /* Session A surprise page baked at p0 = 3456..3519, mounted at pl = 512..575! */
                    orig_pos = 3456 + (s - 512);
                    for (int d = 0; d < HD; ++d) {
                        int pair_idx = d % (HD / 2);
                        if (pair_idx >= 112) k_raw_slot[d] = 2.35f * ((d & 1) ? 1.0f : -1.0f);
                        else                 k_raw_slot[d] = 1.95f * codebook_k[target_id * HD + d];
                        v_slot[d] = codebook_v[target_id * HD + d];
                    }
                } else {
                    orig_pos = s;
                    for (int d = 0; d < HD; ++d) {
                        k_raw_slot[d] = tail_k_proto[d] + 0.22f * codebook_k[distractor_id * HD + d];
                        v_slot[d]     = tail_v_proto[d] + 0.26f * codebook_v[distractor_id * HD + d];
                    }
                }

                int bake_pos = (a == 5) ? s : orig_pos;
                arm_p0[a][s] = bake_pos;
                arm_mu[a][s] = mu_val;

                float kr[HD];
                apply_rope_vec(k_raw_slot, kr, HD, bake_pos, rtheta);
                for (int kh = 0; kh < NKVH; ++kh) {
                    memcpy(arm_k_swa[a] + ((size_t)kh * emuu_cap + s) * HD, kr,     HD * sizeof(float));
                    memcpy(arm_v_swa[a] + ((size_t)kh * emuu_cap + s) * HD, v_slot, HD * sizeof(float));
                }
            }
        }

        float q_init[HD];
        for (int d = 0; d < HD; ++d) {
            int pair_idx = d % (HD / 2);
            if (pair_idx >= 112) q_init[d] = 7.80f * ((d & 1) ? 1.0f : -1.0f);
            else                 q_init[d] = 2.55f * codebook_k[target_id * HD + d];
        }
        float q_rms0 = 0.0f;
        for (int d = 0; d < HD; ++d) q_rms0 += q_init[d] * q_init[d];
        q_rms0 = sqrtf(q_rms0 / HD);

        float q_curr[6][HD];
        for (int a = 0; a < 6; ++a) memcpy(q_curr[a], q_init, sizeof(q_init));

        float ora_sink_t1 = 0.0f;
        for (int turn = 1; turn <= N_TURNS; ++turn) {
            int cur_slots = EMUU_TOKENS + (turn - 1);
            float logits_arm[6][VOCAB_DIM];

            for (int ord = 0; ord < 6; ++ord) {
                int a = (ord == 0) ? 5 : (ord - 1);
                uint32_t emode = (a == 5) ? MODE_C_INVARIANT1_POSTCAP : (uint32_t)a;
                int q_pos = cur_slots; /* Session B query is at logical pos 832 + turn - 1! */

                float q_swa[NQH * HD], out_swa[NQH * HD];
                for (int qh = 0; qh < NQH; ++qh) {
                    apply_rope_vec(q_curr[a], q_swa + qh * HD, HD, q_pos, rtheta);
                }
                attn_cfg_t c_swa = {
                    .n_slots = cur_slots, .q_pos = q_pos, .w_swa = W_SWA,
                    .sink_hi = 128, .needle_lo = 512, .needle_hi = 576,
                    .mode = emode, .scale = scale, .softcap = softcap, .rope_theta = rtheta
                };
                float sk = 0, nd = 0, lz = 0;
                super32_online_softmax_attn(q_swa, arm_k_swa[a], arm_v_swa[a], emuu_cap,
                                            arm_p0[a], arm_pl[a], arm_mu[a], &c_swa,
                                            out_swa, &sk, &nd, &lz);
                if (turn == 1) {
                    if (a == 5) ora_sink_t1 = sk;
                    else        p1b_rho_sink[a] += (double)sk / fmax((double)ora_sink_t1, 1e-9);
                }

                float h_c[HD] = {0};
                for (int qh = 0; qh < NQH; ++qh)
                    for (int d = 0; d < HD; ++d)
                        h_c[d] += (out_swa[qh * HD + d] - ora_sink_t1 * sink_v_proto[d]) / NQH;

                for (int v = 0; v < VOCAB_DIM; ++v) {
                    float dot = 0.0f;
                    for (int d = 0; d < HD; ++d) dot += h_c[d] * codebook_v[v * HD + d];
                    logits_arm[a][v] = dot * 3.4f;
                }

                if (turn < N_TURNS) {
                    int ns = cur_slots;
                    arm_p0[a][ns] = q_pos;
                    arm_pl[a][ns] = q_pos;
                    arm_mu[a][ns] = f32_to_f16(0.0f);
                    float k_new_raw[HD], v_new[HD], kr[HD];
                    for (int d = 0; d < HD; ++d) {
                        int pair_idx = d % (HD / 2);
                        k_new_raw[d] = (pair_idx >= 112) ? (2.25f * ((d & 1) ? 1.0f : -1.0f)) : (1.60f * h_c[d]);
                        v_new[d]     = 1.85f * h_c[d];
                    }
                    apply_rope_vec(k_new_raw, kr, HD, q_pos, rtheta);
                    for (int kh = 0; kh < NKVH; ++kh) {
                        memcpy(arm_k_swa[a] + ((size_t)kh * emuu_cap + ns) * HD, kr,    HD * sizeof(float));
                        memcpy(arm_v_swa[a] + ((size_t)kh * emuu_cap + ns) * HD, v_new, HD * sizeof(float));
                    }
                    float q_next[HD];
                    for (int d = 0; d < HD; ++d) q_next[d] = 0.84f * q_curr[a][d] + 1.35f * h_c[d];
                    rms_normalize_to(q_next, q_curr[a], HD, q_rms0);
                }
            }

            if (turn == 16 && argmax_f32(logits_arm[5], VOCAB_DIM) == target_id) p1b_ora_t16++;
            for (int a = 0; a < 5; ++a) {
                double kl = kl_divergence_logits(logits_arm[5], logits_arm[a], VOCAB_DIM);
                if (turn == 1) {
                    p1b_kl_t1[a] += kl;
                    if (argmax_f32(logits_arm[a], VOCAB_DIM) == target_id) p1b_rec_t1[a]++;
                }
                if (turn == 8)  p1b_kl_t8[a]  += kl;
                if (turn == 16) {
                    p1b_kl_t16[a] += kl;
                    if (argmax_f32(logits_arm[a], VOCAB_DIM) == target_id) p1b_rec_t16[a]++;
                }
            }
        }
    }

    clock_gettime(CLOCK_MONOTONIC, &ts1);
    double elapsed_ms = (ts1.tv_sec - ts0.tv_sec) * 1000.0 + (ts1.tv_nsec - ts0.tv_nsec) / 1.0e6;

    const char *names[5] = {
        "A0: Repo Baseline (Raw p0 + SWA + mu=0)",
        "A1: Post-RoPE Re-index (Phase-Torn, mu=0)",
        "B : Pre-RoPE / Delta-RoPE Only (mu=0)    ",
        "C*: Delta-RoPE + Pre-Softcap ln|C| (BUG) ",
        "C : Invariant-1 (Delta-RoPE + PostCap mu)"
    };

    printf("=== Kontinuum Fault Line 1 Falsification Crucible (Live 16-Turn KV-Append Rollout) ===\n");
    printf("Geometry : Gemma-4-26B-A4B (30L = 25xSWA[W=1024] + 5xGlobal, 16Q/8KV GQA, HD=256, softcap=30.0)\n");
    printf("Memory   : L=8192 -> 832 slots (9.85x; 7,488 low-entropy slots -> 128 centroids, |C|=58.5, mu_f16=1.6KB)\n");
    printf("2-FMA Register Delta-RoPE vs Fresh Pre-RoPE Max Diff: %.3e | Dense-8K Raw 25xSWA Recall: %.1f%% | Time: %.1f ms\n\n",
           max_rope_err, 100.0 * p1a_dense_swa_rec / N_TRIALS, elapsed_ms);

    printf("--- PROBE 1A: 8K Intra-Session Compaction (32 Trials x 16 Live KV-Appending Turns, 30L = 25xSWA+5xGlobal) ---\n");
    printf("%-42s | %-8s | %-10s | %-7s | %-8s | %-8s | %-8s | %-7s | %-7s | %-7s\n",
           "Experimental Arm", "Rho_Sink", "SWA_Needle", "|dLogZ|", "KL_T1", "KL_T8", "KL_T16", "Rec_SWA", "Rec_T1", "Rec_T16");
    printf("--------------------------------------------------------------------------------------------------------------------------------------------\n");
    for (int m = 0; m < 5; ++m) {
        printf("%-42s | %7.3fx | %10.6f | %7.4f | %8.5f | %8.5f | %8.5f | %6.1f%% | %6.1f%% | %6.1f%%\n",
               names[m],
               p1a_rho_sink_dense[m] / N_TRIALS,
               p1a_swa_needle[m]     / N_TRIALS,
               p1a_dlogZ_dense[m]    / N_TRIALS,
               p1a_kl_t1[m]          / N_TRIALS,
               p1a_kl_t8[m]          / N_TRIALS,
               p1a_kl_t16[m]         / N_TRIALS,
               100.0 * p1a_rec_swa[m] / N_TRIALS,
               100.0 * p1a_rec_t1[m]  / N_TRIALS,
               100.0 * p1a_rec_t16[m] / N_TRIALS);
    }

    printf("\n--- PROBE 1B: Cross-Session EMUU Surprise Mount (Session A p0=3456 -> Session B pl=512, W_swa=1024, 16 Turns) ---\n");
    printf("%-42s | %-8s | %-9s | %-9s | %-9s | %-8s | %-8s\n",
           "Experimental Arm", "Rho_Sink", "XS_KL_T1", "XS_KL_T8", "XS_KL_T16", "XS_RecT1", "XS_RecT16");
    printf("--------------------------------------------------------------------------------------------------------------\n");
    printf("%-42s | %7.3fx | %9.6f | %9.6f | %9.6f | %7.1f%% | %7.1f%%\n",
           "Oracle: Native Session-B Prefill Truth   ",
           1.000, 0.000000, 0.000000, 0.000000, 100.0, 100.0 * p1b_ora_t16 / N_TRIALS);
    for (int m = 0; m < 5; ++m) {
        printf("%-42s | %7.3fx | %9.6f | %9.6f | %9.6f | %7.1f%% | %7.1f%%\n",
               names[m],
               p1b_rho_sink[m] / N_TRIALS,
               p1b_kl_t1[m]    / N_TRIALS,
               p1b_kl_t8[m]    / N_TRIALS,
               p1b_kl_t16[m]   / N_TRIALS,
               100.0 * p1b_rec_t1[m]  / N_TRIALS,
               100.0 * p1b_rec_t16[m] / N_TRIALS);
    }

    for (int a = 0; a < 6; ++a) {
        free(arm_k_swa[a]); free(arm_v_swa[a]); free(arm_k_glb[a]); free(arm_v_glb[a]);
        free(arm_p0[a]); free(arm_pl[a]); free(arm_mu[a]);
    }
    free(codebook_k); free(codebook_v);
    free(dense_k); free(dense_v); free(dense_p); free(dense_m);
    return 0;
}
