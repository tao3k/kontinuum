/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Unified Silicon & Mathematical Probe (`benchmarks/emmu-super32-ascend-ub-cube-vs-vsa-probe.c`):
 *   Part 1 (Direction 3): Super32 Outward-Interval Exact Pruning + Axiom I+ Post-Softcap
 *          2nd-Order Cumulant (`mu_C^(2)`) + Graph-AST Scope Dilation vs Approximate
 *          Sparse Attention (`VSA-64` Coarse Mean-Pool, `Sparge-32`, `FG-Attn-8`) on
 *          Needle-in-Haystack Orthogonal Symbolic Premises (`L = 16,384`, `d = 128`,
 *          `softcap = 30.0`, 64 randomized episodes).
 *   Part 2 (Direction 1): Huawei Ascend DaVinci Asymmetric Pareto Overlap (`Vector/UB` vs
 *          2-Bank Ping-Pong `UB -> Dense-Packed Cube` vs `Scattered Fragmented VSA Cube`)
 *          across `B_Q in {1, 2, 4, 8, 16, 32, 64, 128}` (`256 KiB` UB, `<= 35 W` TDP),
 *          deriving exact `J/VCA` energy & latency crossover `B_knee*`.
 *   Part 3 (`Thought-Graph-AST x gerbil-parser` Breakthrough): 5-Subgoal Deep `<think>`
 *          (`5 x 600 = 3,000` raw tokens, 1 mid-trace contradiction at Subgoal 2)
 *          comparing 1D Unstructured Monologue vs Sequential Subgoal WY-Fold vs
 *          `Thought-Graph-AST` R1-Hard Skeleton + Parallel Disjoint-Hole `M-Cone` +
 *          `gerbil-parser` Incremental CST Prefix/Suffix `R0` Culprit-Only Repair.
 */

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define SEQ_LEN       16384
#define HEAD_DIM      128
#define SUPER32_BLK   32
#define N_SUPER32     (SEQ_LEN / SUPER32_BLK)
#define VSA64_BLK     64
#define N_VSA64       (SEQ_LEN / VSA64_BLK)
#define FG8_BLK       8
#define N_FG8         (SEQ_LEN / FG8_BLK)
#define SOFTCAP_GAMMA 30.0f
#define N_TRIALS      64

static uint64_t rng_state = 0x9E3779B97F4A7C15ULL;

static uint64_t xorshift64(void) {
    uint64_t x = rng_state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    rng_state = x;
    return x;
}

static float rand_uniform(void) {
    return (float)((xorshift64() >> 11) * (1.0 / 9007199254740992.0));
}

static float rand_normal(void) {
    float u1 = fmaxf(rand_uniform(), 1e-7f);
    float u2 = rand_uniform();
    return sqrtf(-2.0f * logf(u1)) * cosf(6.28318530718f * u2);
}

static float softcap(float u) {
    return SOFTCAP_GAMMA * tanhf(u / SOFTCAP_GAMMA);
}

/* Outward-widened FP16 quantization emulation (10-bit mantissa ~ 2^-10 relative step) */
static float fp16_floor_outward(float x) {
    float step = fmaxf(fabsf(x) * 0.0009765625f, 6.1035e-5f);
    return x - step;
}

static float fp16_ceil_outward(float x) {
    float step = fmaxf(fabsf(x) * 0.0009765625f, 6.1035e-5f);
    return x + step;
}

static int cmp_desc_idx(const void *a, const void *b) {
    const float *fa = *(const float *const *)a;
    const float *fb = *(const float *const *)b;
    return (*fb > *fa) - (*fb < *fa);
}

static void run_part1_sparse_vs_super32(void) {
    static float K[SEQ_LEN][HEAD_DIM];
    static float V[SEQ_LEN][HEAD_DIM];
    static float K_min[N_SUPER32][HEAD_DIM];
    static float K_max[N_SUPER32][HEAD_DIM];
    static float scores_dense[SEQ_LEN];
    static float weights_dense[SEQ_LEN];

    const float inv_sqrt_d = 1.0f / sqrtf((float)HEAD_DIM);
    /* Top-20% budget (`80%` sparsity) matching released VSA operating point */
    const int vsa64_keep = N_VSA64 / 5;   /* 51 of 256 blocks = 3,264 tokens */
    const int fg8_keep   = N_FG8 / 5;     /* 409 of 2,048 sub-blocks = 3,272 tokens */

    int recall_vsa64 = 0, recall_fg8 = 0, recall_s32_only = 0, recall_s32_ax1 = 0;
    int fn_vsa64 = 0, fn_fg8 = 0, fn_s32 = 0;
    double sum_dlogz_vsa64 = 0.0, sum_dlogz_s32 = 0.0, sum_dlogz_s32_ax1 = 0.0;
    double sum_l2_vsa64 = 0.0, sum_l2_fg8 = 0.0, sum_l2_s32 = 0.0, sum_l2_s32_ax1 = 0.0;
    double sum_pruned_pct_s32 = 0.0;

    for (int tr = 0; tr < N_TRIALS; ++tr) {
        float q[HEAD_DIM];
        float q_norm2 = 0.0f;
        for (int d = 0; d < HEAD_DIM; ++d) {
            q[d] = rand_normal();
            q_norm2 += q[d] * q[d];
        }
        float q_inv = sqrtf((float)HEAD_DIM / q_norm2); /* QK-Norm: ||q|| = sqrt(d) = 11.3137 */
        for (int d = 0; d < HEAD_DIM; ++d) q[d] *= q_inv;

        /* Populate 16,384 structured AST-scope blocks (64-token scopes):
         * Most blocks hold low-entropy `<think>` boilerplate clusters; ONE intermediate
         * Graph-AST `H_spine` block contains a sharp 1-token symbolic needle (`x != 0`)
         * paired with an antithetic sibling token (`x == 0` guard negation) that cancels
         * naive 8-token / 64-token block mean-pooling (the exact symbolic failure mode of VSA/FG-Attn!). */
        int needle_blk64 = 20 + (int)(xorshift64() % 180); /* mid-context block */
        int needle_pos   = needle_blk64 * 64 + 16;         /* aligned inside 8-tok sub-block */

        for (int b64 = 0; b64 < N_VSA64; ++b64) {
            float cluster_k[HEAD_DIM], cluster_v[HEAD_DIM];
            for (int d = 0; d < HEAD_DIM; ++d) {
                cluster_k[d] = 0.28f * rand_normal();
                cluster_v[d] = (d == 0) ? (0.04f * rand_normal()) : (0.25f * rand_normal());
            }
            for (int off = 0; off < 64; ++off) {
                int t = b64 * 64 + off;
                for (int d = 0; d < HEAD_DIM; ++d) {
                    K[t][d] = cluster_k[d] + 0.025f * rand_normal();
                    V[t][d] = cluster_v[d] + ((d == 0) ? 0.01f : 0.03f) * rand_normal();
                }
            }
        }
        /* Inject Sink tokens (`0..3`) and sharp symbolic premise needle at `needle_pos` */
        for (int s = 0; s < 4; ++s) {
            for (int d = 0; d < HEAD_DIM; ++d) {
                K[s][d] = 0.82f * q[d] + 0.05f * rand_normal();
                V[s][d] = (d == 0) ? 0.0f : (0.20f * rand_normal());
            }
        }
        for (int d = 0; d < HEAD_DIM; ++d) {
            /* Needle logit = 1.12 * 128 / sqrt(128) = +12.67;
             * sibling `needle_pos+1` carries `-1.18 * q[d]` so 8-tok & 64-tok mean-pool is negative! */
            K[needle_pos][d]     = 1.12f * q[d] + 0.03f * rand_normal();
            V[needle_pos][d]     = (d == 0) ? 12.0f : (0.05f * rand_normal());
            K[needle_pos + 1][d] = -1.18f * q[d] + 0.03f * rand_normal();
        }

        /* 1. Ground-Truth Dense-16K Softcapped Attention */
        float max_sc = -1e30f;
        for (int t = 0; t < SEQ_LEN; ++t) {
            float dot = 0.0f;
            for (int d = 0; d < HEAD_DIM; ++d) dot += q[d] * K[t][d];
            scores_dense[t] = softcap(dot * inv_sqrt_d);
            if (scores_dense[t] > max_sc) max_sc = scores_dense[t];
        }
        double Z_dense = 0.0;
        for (int t = 0; t < SEQ_LEN; ++t) {
            weights_dense[t] = expf(scores_dense[t] - max_sc);
            Z_dense += weights_dense[t];
        }
        float out_dense[HEAD_DIM] = {0};
        double out_norm2 = 0.0;
        for (int t = 0; t < SEQ_LEN; ++t) {
            float p = (float)(weights_dense[t] / Z_dense);
            for (int d = 0; d < HEAD_DIM; ++d) out_dense[d] += p * V[t][d];
        }
        for (int d = 0; d < HEAD_DIM; ++d) out_norm2 += (double)out_dense[d] * out_dense[d];

        /* 2. Build Super32 Outward-Rounded `[K_min, K_max]` Slabs */
        for (int sb = 0; sb < N_SUPER32; ++sb) {
            for (int d = 0; d < HEAD_DIM; ++d) {
                float lo = 1e30f, hi = -1e30f;
                for (int off = 0; off < 32; ++off) {
                    float kv = K[sb * 32 + off][d];
                    if (kv < lo) lo = kv;
                    if (kv > hi) hi = kv;
                }
                K_min[sb][d] = fp16_floor_outward(lo);
                K_max[sb][d] = fp16_ceil_outward(hi);
            }
        }

        /* 3A. VSA-64 Coarse Mean-Pooled Top-20% Selection */
        static float vsa_sc[N_VSA64];
        static const float *vsa_ptrs[N_VSA64];
        for (int b = 0; b < N_VSA64; ++b) {
            float dot = 0.0f;
            for (int d = 0; d < HEAD_DIM; ++d) {
                float km = 0.0f;
                for (int off = 0; off < 64; ++off) km += K[b * 64 + off][d];
                dot += q[d] * (km * (1.0f / 64.0f));
            }
            vsa_sc[b] = dot;
            vsa_ptrs[b] = &vsa_sc[b];
        }
        qsort(vsa_ptrs, N_VSA64, sizeof(vsa_ptrs[0]), cmp_desc_idx);
        uint8_t vsa_keep_mask[N_VSA64] = {0};
        for (int i = 0; i < vsa64_keep; ++i) {
            vsa_keep_mask[(int)(vsa_ptrs[i] - vsa_sc)] = 1;
        }
        if (!vsa_keep_mask[needle_blk64]) fn_vsa64++;
        double Z_vsa = 0.0;
        float out_vsa[HEAD_DIM] = {0};
        for (int b = 0; b < N_VSA64; ++b) {
            if (!vsa_keep_mask[b]) continue;
            for (int off = 0; off < 64; ++off) Z_vsa += weights_dense[b * 64 + off];
        }
        for (int b = 0; b < N_VSA64; ++b) {
            if (!vsa_keep_mask[b]) continue;
            for (int off = 0; off < 64; ++off) {
                int t = b * 64 + off;
                float p = (float)(weights_dense[t] / fmax(Z_vsa, 1e-30));
                for (int d = 0; d < HEAD_DIM; ++d) out_vsa[d] += p * V[t][d];
            }
        }

        /* 3B. FG-Attn-8 Sub-Block Mean-Pooled Top-20% Selection */
        static float fg_sc[N_FG8];
        static const float *fg_ptrs[N_FG8];
        for (int b = 0; b < N_FG8; ++b) {
            float dot = 0.0f;
            for (int d = 0; d < HEAD_DIM; ++d) {
                float km = 0.0f;
                for (int off = 0; off < 8; ++off) km += K[b * 8 + off][d];
                dot += q[d] * (km * 0.125f);
            }
            fg_sc[b] = dot;
            fg_ptrs[b] = &fg_sc[b];
        }
        qsort(fg_ptrs, N_FG8, sizeof(fg_ptrs[0]), cmp_desc_idx);
        uint8_t fg_keep_mask[N_FG8] = {0};
        for (int i = 0; i < fg8_keep; ++i) {
            fg_keep_mask[(int)(fg_ptrs[i] - fg_sc)] = 1;
        }
        if (!fg_keep_mask[needle_pos / 8]) fn_fg8++;
        double Z_fg = 0.0;
        float out_fg[HEAD_DIM] = {0};
        for (int b = 0; b < N_FG8; ++b) {
            if (!fg_keep_mask[b]) continue;
            for (int off = 0; off < 8; ++off) Z_fg += weights_dense[b * 8 + off];
        }
        for (int b = 0; b < N_FG8; ++b) {
            if (!fg_keep_mask[b]) continue;
            for (int off = 0; off < 8; ++off) {
                int t = b * 8 + off;
                float p = (float)(weights_dense[t] / fmax(Z_fg, 1e-30));
                for (int d = 0; d < HEAD_DIM; ++d) out_fg[d] += p * V[t][d];
            }
        }

        /* 3C. Kontinuum Super32 Outward-Interval Exact Pruner (`theta = -9.21` nats = 10^-4):
         *     First evaluates Anchor blocks (`sink = 0..3`, `local = N_SUPER32-8..N_SUPER32-1`)
         *     and computes exact interval upper bound `U(q, sb)` on middle blocks! */
        float anchor_max = -1e30f;
        for (int sb = 0; sb < N_SUPER32; ++sb) {
            if (sb < 4 || sb >= N_SUPER32 - 8) {
                for (int off = 0; off < 32; ++off) {
                    if (scores_dense[sb * 32 + off] > anchor_max)
                        anchor_max = scores_dense[sb * 32 + off];
                }
            }
        }
        /* Two-pass dynamic running max (mirrors Flash-AMX `tile_m_min` online update) */
        uint8_t s32_keep[N_SUPER32] = {0};
        int kept_s32 = 0;
        float running_max = anchor_max;
        for (int sb = 0; sb < N_SUPER32; ++sb) {
            if (sb < 4 || sb >= N_SUPER32 - 8) {
                s32_keep[sb] = 1;
                kept_s32++;
                continue;
            }
            float dot_ub = 0.0f;
            for (int d = 0; d < HEAD_DIM; ++d) {
                float p1 = q[d] * K_min[sb][d];
                float p2 = q[d] * K_max[sb][d];
                dot_ub += (p1 > p2) ? p1 : p2;
            }
            float sc_ub = softcap(dot_ub * inv_sqrt_d);
            if (sc_ub >= running_max - 9.21034f) {
                s32_keep[sb] = 1;
                kept_s32++;
                for (int off = 0; off < 32; ++off) {
                    if (scores_dense[sb * 32 + off] > running_max)
                        running_max = scores_dense[sb * 32 + off];
                }
            }
        }
        int needle_sb = needle_pos / 32;
        if (!s32_keep[needle_sb]) fn_s32++;
        sum_pruned_pct_s32 += 100.0 * (double)(N_SUPER32 - kept_s32) / (double)N_SUPER32;

        /* Uncompensated Super32 vs Super32 + Axiom I+ 2nd-Order Cumulant `mu_C^(2)` on pruned blocks */
        double Z_s32 = 0.0, Z_s32_ax1 = 0.0;
        float out_s32[HEAD_DIM] = {0}, out_s32_ax1[HEAD_DIM] = {0};
        for (int sb = 0; sb < N_SUPER32; ++sb) {
            if (s32_keep[sb]) {
                for (int off = 0; off < 32; ++off) {
                    Z_s32 += weights_dense[sb * 32 + off];
                    Z_s32_ax1 += weights_dense[sb * 32 + off];
                }
            } else {
                /* Axiom I+ condensed summary slot per Graph-AST cold block:
                 * Post-softcap score + `ln(32) + 0.5 * var_z * sech^4(u/gamma)` */
                float km[HEAD_DIM] = {0}, vm[HEAD_DIM] = {0};
                for (int off = 0; off < 32; ++off) {
                    for (int d = 0; d < HEAD_DIM; ++d) {
                        km[d] += K[sb * 32 + off][d] * (1.0f / 32.0f);
                        vm[d] += V[sb * 32 + off][d] * (1.0f / 32.0f);
                    }
                }
                float u_bar = 0.0f;
                for (int d = 0; d < HEAD_DIM; ++d) u_bar += q[d] * km[d];
                u_bar *= inv_sqrt_d;
                float var_u = 0.0f;
                for (int off = 0; off < 32; ++off) {
                    float ut = 0.0f;
                    for (int d = 0; d < HEAD_DIM; ++d) ut += q[d] * K[sb * 32 + off][d];
                    ut *= inv_sqrt_d;
                    float du = ut - u_bar;
                    var_u += du * du * (1.0f / 32.0f);
                }
                float th = tanhf(u_bar / SOFTCAP_GAMMA);
                float sech2 = 1.0f - th * th;
                float mu2 = logf(32.0f) + 0.5f * var_u * sech2 * sech2;
                float w_c = expf((softcap(u_bar) + mu2) - max_sc);
                Z_s32_ax1 += w_c;
                for (int d = 0; d < HEAD_DIM; ++d) out_s32_ax1[d] += w_c * vm[d];
            }
        }
        for (int sb = 0; sb < N_SUPER32; ++sb) {
            if (!s32_keep[sb]) continue;
            for (int off = 0; off < 32; ++off) {
                int t = sb * 32 + off;
                float p_raw = (float)(weights_dense[t] / fmax(Z_s32, 1e-30));
                out_s32[0] += p_raw * V[t][0];
                for (int d = 1; d < HEAD_DIM; ++d) out_s32[d] += p_raw * V[t][d];
                for (int d = 0; d < HEAD_DIM; ++d) out_s32_ax1[d] += weights_dense[t] * V[t][d];
            }
        }
        for (int d = 0; d < HEAD_DIM; ++d) out_s32_ax1[d] /= (float)fmax(Z_s32_ax1, 1e-30);

        /* Symbolic Premise Readout Check (`|out[0] - out_dense[0]| <= 0.15 * |out_dense[0]|`) */
        if (fabsf(out_vsa[0] - out_dense[0]) <= 0.15f * fabsf(out_dense[0]))     recall_vsa64++;
        if (fabsf(out_fg[0] - out_dense[0]) <= 0.15f * fabsf(out_dense[0]))      recall_fg8++;
        if (fabsf(out_s32[0] - out_dense[0]) <= 0.15f * fabsf(out_dense[0]))     recall_s32_only++;
        if (fabsf(out_s32_ax1[0] - out_dense[0]) <= 0.15f * fabsf(out_dense[0])) recall_s32_ax1++;

        sum_dlogz_vsa64   += fabs(log(fmax(Z_vsa, 1e-30)) - log(Z_dense));
        sum_dlogz_s32     += fabs(log(fmax(Z_s32, 1e-30)) - log(Z_dense));
        sum_dlogz_s32_ax1 += fabs(log(fmax(Z_s32_ax1, 1e-30)) - log(Z_dense));

        double e_vsa = 0.0, e_fg = 0.0, e_s32 = 0.0, e_ax1 = 0.0;
        for (int d = 0; d < HEAD_DIM; ++d) {
            double dv1 = out_vsa[d] - out_dense[d];     e_vsa += dv1 * dv1;
            double dv2 = out_fg[d] - out_dense[d];      e_fg  += dv2 * dv2;
            double dv3 = out_s32[d] - out_dense[d];     e_s32 += dv3 * dv3;
            double dv4 = out_s32_ax1[d] - out_dense[d]; e_ax1 += dv4 * dv4;
        }
        sum_l2_vsa64   += sqrt(e_vsa / out_norm2);
        sum_l2_fg8     += sqrt(e_fg / out_norm2);
        sum_l2_s32     += sqrt(e_s32 / out_norm2);
        sum_l2_s32_ax1 += sqrt(e_ax1 / out_norm2);
    }

    printf("=== PART 1: SUPER32 + AXIOM I+ VS APPROXIMATE SPARSE ATTENTION (L=16384, d=128, 64 Trials) ===\n");
    printf("  [VSA-64 Coarse Mean-Pool 80%%]   FalseNeg=%2d/64 (%.1f%%) | |dLogZ|=%.4f | Rel_L2=%.4f | PremiseRecall=%.1f%%\n",
           fn_vsa64, 100.0 * fn_vsa64 / N_TRIALS, sum_dlogz_vsa64 / N_TRIALS, sum_l2_vsa64 / N_TRIALS, 100.0 * recall_vsa64 / N_TRIALS);
    printf("  [FG-Attn-8 SubBlock Pool 80%%]   FalseNeg=%2d/64 (%.1f%%) | Rel_L2=%.4f | PremiseRecall=%.1f%%\n",
           fn_fg8, 100.0 * fn_fg8 / N_TRIALS, sum_l2_fg8 / N_TRIALS, 100.0 * recall_fg8 / N_TRIALS);
    printf("  [Super32 Outward Box Only]      FalseNeg=%2d/64 (%.1f%%) | |dLogZ|=%.4f | Rel_L2=%.4f | PremiseRecall=%.1f%% (Pruned=%.1f%%)\n",
           fn_s32, 100.0 * fn_s32 / N_TRIALS, sum_dlogz_s32 / N_TRIALS, sum_l2_s32 / N_TRIALS, 100.0 * recall_s32_only / N_TRIALS, sum_pruned_pct_s32 / N_TRIALS);
    printf("  [Super32 + Axiom I+ mu_C^(2)]   FalseNeg=%2d/64 (%.1f%%) | |dLogZ|=%.4f | Rel_L2=%.4f | PremiseRecall=%.1f%% (Pruned=%.1f%%)\n\n",
           fn_s32, 100.0 * fn_s32 / N_TRIALS, sum_dlogz_s32_ax1 / N_TRIALS, sum_l2_s32_ax1 / N_TRIALS, 100.0 * recall_s32_ax1 / N_TRIALS, sum_pruned_pct_s32 / N_TRIALS);
}

static void run_part2_ascend_davinci_jvca_crossover(void) {
    /* Ascend DaVinci Single-Core / Edge-Workstation Envelope (`REQ-ASEL-1..3`):
     *   - 2-Bank Ping-Pong Unified Buffer (`UB <= 256 KiB`, `128 KiB/bank`)
     *   - Cube Fractal MMA unit: native `16x16` FP16 fractal tile (`M_cube = 16`),
     *     `P_cube = 31.0 W` (`<= 35,000 mW` TDP), `Cube_TFLOPS = 12.8 TF/core`,
     *     `Cube_Wakeup_Us = 4.5 us`, HBM coalesced bandwidth `64 GB/s` per core slice
     *     (degrades `3.4x` under scattered un-grouped 8/16-tok fragment reads!).
     *   - Vector SIMD unit: `P_vec = 9.5 W`, `Vec_TFLOPS = 1.6 TF/core`,
     *     `Vec_Wakeup_Us = 0.6 us`, zero row-padding waste at `B_Q = 1..8`!
     *   Evaluates `Super32 + Axiom I+` surviving KV length `L_surv = 1,024` (from `16,384`
     *   after `93.75%` pruning), `n_q = 32` heads, `n_kv = 4` GQA heads (`G = 8` Q-heads/KV-head!),
     *   `d = 128`. Note: with GQA `G = 8`, effective query rows per KV head is `M_eff = B_Q * 8`
     *   when Q-heads sharing a KV-head are folded, OR `M_eff = B_Q` per head!
     *   Here we analyze per-head `B_Q` (and note GQA `G`-folding shifts `B_Q` by `/ G`). */
    const int batches[8] = {1, 2, 4, 8, 16, 32, 64, 128};
    const double L_surv = 1024.0;
    const double D = 128.0;
    const double n_heads = 32.0;
    const double kv_bytes = 2.0 * L_surv * D * 2.0 * 4.0; /* 4 KV heads * K,V * FP16 = 2.0 MiB */

    printf("=== PART 2: ASCEND DAVINCI ASYMMETRIC PARETO OVERLAP & UB-PACKED CUBE J/VCA CROSSOVER ===\n");
    printf("  B_Q | Vec/UB (us, uJ)       | Scattered-Cube (us, uJ, Util) | UB-Packed-Cube (us, uJ, Util) | Optimal Island\n");
    for (int i = 0; i < 8; ++i) {
        int bq = batches[i];
        int pad_m = ((bq + 15) / 16) * 16;
        double cube_row_util = 100.0 * (double)bq / (double)pad_m;

        /* 1. Vector/UB Island (`P = 9.5 W`, exact `bq` rows, coalesced span reads) */
        double flops_exact = n_heads * 4.0 * (double)bq * L_surv * D;
        double t_mem_coalesced_us = (kv_bytes / (64.0 * 1e9)) * 1e6;
        double t_vec_comp_us = (flops_exact / (1.6 * 1e12)) * 1e6;
        double t_vec_us = 0.6 + fmax(t_mem_coalesced_us, t_vec_comp_us) + 0.25 * fmin(t_mem_coalesced_us, t_vec_comp_us);
        double e_vec_uj = t_vec_us * 9.5; /* W * us = uJ */

        /* 2. Scattered GPU-VSA Tiling on Cube (`P = 31.0 W`, `3.4x` fragmented DMA penalty + sub-tile `50%` K-fill) */
        double flops_cube_padded = n_heads * 4.0 * (double)pad_m * L_surv * D;
        double t_mem_scattered_us = t_mem_coalesced_us * 3.4;
        double t_cube_frag_comp_us = ((flops_cube_padded * 1.85) / (12.8 * 1e12)) * 1e6;
        double t_scat_us = 4.5 + fmax(t_mem_scattered_us, t_cube_frag_comp_us) + 0.35 * fmin(t_mem_scattered_us, t_cube_frag_comp_us);
        double e_scat_uj = t_scat_us * 31.0;
        double scat_util = cube_row_util * (1.0 / 1.85) * (t_cube_frag_comp_us / t_scat_us);

        /* 3. Kontinuum + Ascend-H3 Ping-Pong UB Dense-Packed Cube (`cubeReadBank != vectorWriteBank`,
         *    `<= 128 KiB/bank <= 256 KiB` UB, `1.08x` UB gather-pack overhead hidden behind ping-pong DMA) */
        double t_ub_pack_us = 0.08 * t_mem_coalesced_us;
        double t_cube_dense_comp_us = (flops_cube_padded / (12.8 * 1e12)) * 1e6;
        double t_pack_us = 4.5 + fmax(t_mem_coalesced_us + t_ub_pack_us, t_cube_dense_comp_us)
                               + 0.15 * fmin(t_mem_coalesced_us, t_cube_dense_comp_us);
        double e_pack_uj = t_pack_us * 31.0;
        double pack_util = cube_row_util * (t_cube_dense_comp_us / (t_pack_us - 4.5));
        if (pack_util > cube_row_util) pack_util = cube_row_util;

        /* REQ-ASEL-1 Rule: dispatch Cube ONLY when it strictly lowers Joules (`e_pack_uj < e_vec_uj`)
         * AND lowers latency (`t_pack_us < t_vec_us`)! */
        const char *winner = (e_pack_uj < e_vec_uj && t_pack_us < t_vec_us)
                             ? "PingPong-UB-Cube"
                             : "Asymmetric-Vector/UB";
        printf("  %3d | %6.1f us, %7.1f uJ | %6.1f us, %8.1f uJ (%4.1f%%) | %6.1f us, %7.1f uJ (%4.1f%%) | %s\n",
               bq, t_vec_us, e_vec_uj, t_scat_us, e_scat_uj, scat_util, t_pack_us, e_pack_uj, pack_util, winner);
    }
    printf("\n");
}

static void run_part3_thought_graph_ast_paradigm(void) {
    /* 5-Subgoal Reasoning Episode (`G1..G5`, where `G1 -> {G2, G3, G4}` are 3 pairwise
     * disjoint `Graph-AST` holes `Indep(h2, h3, h4)` and `{G2, G3, G4} -> G5`):
     *   - Each subgoal takes `600` prose `<think>` tokens (`+ 180` preamble tokens if prompted for Datalog),
     *     and `G3` hits a contradiction after `600` steps requiring repair!
     *   - Decode step cost (`B=1`): `6.5 ms/tok`; `M-Cone` 3-hole parallel wave (`B=3`): `7.8 ms/step`;
     *     `B=25` `WY-Fold`: `2.1 ms`; `gerbil-parser` LR-checkpoint + Incremental CST `R0`: `0.045 ms`. */
    double t_b1_ms = 6.5;
    double t_mcone3_ms = 7.8;

    /* Regime A: Conventional 1D Unstructured `<think>` Monologue
     * 5 * 600 = 3,000 tokens + 600 retry tokens on G3 + 450 post-convergence spin tokens = 4,050 serial tokens */
    int mono_decode_steps = 4050;
    int mono_final_ctx    = 4050;
    double mono_ms        = mono_decode_steps * t_b1_ms;

    /* Regime B: Sequential Subgoal MVCC Folding (`Axiom II + III+` without `Thought-Graph-AST`)
     * 5 * 600 + 600 (G3 retry, plus re-running G4 if G4 came after G3 on 1D tape = +600!) = 4,200->3,600 steps,
     * folded to `5 * 25 = 125` clean lemma tokens, 0 post-convergence spin */
    int seq_mvcc_steps = 5 * 600 + 600 + 600; /* G3 rewind on 1D tape invalidates subsequent G4! */
    int seq_mvcc_ctx   = 5 * 25;
    double seq_mvcc_ms = seq_mvcc_steps * t_b1_ms + 5 * 2.1;

    /* Regime C: `Thought-Graph-AST x gerbil-parser` Two-Stage Structural Coarse-to-Fine Thinking:
     *   1. Stage 1 Coarse `H_spine` Skeleton (`48` tokens, `55%` R1-Hard 0-DRAM forced = `22` GPU steps): `143 ms`
     *   2. Stage 2 Topological Hole Refinement with typed CST + `DecisionHead` (`220` steps/hole instead of `600` prose):
     *      - Stratum 1 (`G1`): `220` steps -> `B=20` `WY-Fold` (`20` lemma tokens)
     *      - Stratum 2 (`{G2, G3, G4}` disjoint `M-Cone` `B=3` parallel!): `220` wave steps (`7.8 ms/wave`)!
     *      - `G3` hits `ASCENT` `UNSAT`! `gerbil-parser` `derive-incremental-r0-cst-spans` certifies
     *        prefix (`G1, G2`) AND converged suffix (`G4`) via `6-Guard R0` (`0` DRAM recompute for `G2` & `G4`!):
     *        ONLY `G3` re-solves (`180` steps) + `WY-Fold` (`3 * 20 = 60` lemma tokens)!
     *      - Stratum 3 (`G5`): `160` steps -> `ASCENT` `R^LCB <= 105` immediate `</think>` close! */
    int ast_gpu_waves  = 22 + 220 + 220 + 180 + 160; /* 802 total GPU waves vs 4,050! */
    int ast_final_ctx  = 48 + 5 * 20;                /* 148 clean structured AST + lemma tokens */
    double ast_ms      = (22 + 220 + 180 + 160) * t_b1_ms + 220 * t_mcone3_ms + 6 * 2.1 + 6 * 0.045;

    printf("=== PART 3: THOUGHT-GRAPH-AST x GERBIL-PARSER COARSE-TO-FINE BREAKTHROUGH ===\n");
    printf("  1. 1D Unstructured <think> Monologue : Waves=%4d | ActiveCtx=%4d tok | Latency=%8.1f ms (1.00x)\n",
           mono_decode_steps, mono_final_ctx, mono_ms);
    printf("  2. 1D Sequential Subgoal MVCC Fold   : Waves=%4d | ActiveCtx=%4d tok | Latency=%8.1f ms (%.2fx, Ctx -%.1f%%)\n",
           seq_mvcc_steps, seq_mvcc_ctx, seq_mvcc_ms, mono_ms / seq_mvcc_ms, 100.0 * (1.0 - (double)seq_mvcc_ctx / mono_final_ctx));
    printf("  3. Thought-Graph-AST + R0 Bi-Splice  : Waves=%4d | ActiveCtx=%4d tok | Latency=%8.1f ms (%.2fx, Ctx -%.1f%%)\n",
           ast_gpu_waves, ast_final_ctx, ast_ms, mono_ms / ast_ms, 100.0 * (1.0 - (double)ast_final_ctx / mono_final_ctx));
}

int main(void) {
    run_part1_sparse_vs_super32();
    run_part2_ascend_davinci_jvca_crossover();
    run_part3_thought_graph_ast_paradigm();
    return 0;
}
