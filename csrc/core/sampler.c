/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Deterministic Multi-Mode Sampler & Calibrated Logprobs Engine
 * (Phase 1 + ADR-0018: `presence_penalty`, `frequency_penalty`, `min_p`,
 * sparse `logit_bias`, and deterministic `kont_sampler_choice_seed`).
 */

#include "kont_internal.h"
#include "kont_sampler.h"
#include "kont_hotpath_kernels.h"

#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#if defined(__aarch64__) && !defined(__CPROVER__)
#include <arm_neon.h>
#endif

typedef struct {
    double  val;
    int32_t id;
} kont_cand_t;

typedef struct {
    int32_t  id;
    uint32_t count;
} kont_hist_cnt_t;

typedef struct {
    int32_t id;
    double  bias;
} kont_bias_entry_t;

static inline uint64_t splitmix64_mix(uint64_t z) {
    z += 0x9e3779b97f4a7c15ULL;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

double kont_sampler_uniform(uint64_t seed, uint32_t step) {
    /* SplitMix64 mixing keyed solely by (seed, step) -> 53-bit IEEE-754 double in [0, 1). */
    uint64_t z = seed ^ ((uint64_t)step * 0x9e3779b97f4a7c15ULL) ^ 0x517cc1b727220a95ULL;
    z = splitmix64_mix(z);
    return (double)(z >> 11) * (1.0 / 9007199254740992.0); /* 2^-53 */
}

uint64_t kont_sampler_choice_seed(uint64_t base_seed, uint32_t choice_index) {
    if (choice_index == 0u) return base_seed;
    /* Bijective salt keyed by choice_index guarantees distinct sub-seeds and != base_seed. */
    uint64_t salt = splitmix64_mix((uint64_t)choice_index * 0x9e3779b97f4a7c15ULL);
    if (salt == 0ULL) salt = 1ULL;
    return base_seed ^ salt;
}

static int cmp_cand_desc(const void *pa, const void *pb) {
    const kont_cand_t *a = (const kont_cand_t *)pa;
    const kont_cand_t *b = (const kont_cand_t *)pb;
    if (a->val > b->val) return -1;
    if (a->val < b->val) return 1;
    /* Strict deterministic tie-break by ascending token_id. */
    if (a->id < b->id) return -1;
    if (a->id > b->id) return 1;
    return 0;
}

static int cmp_i32_asc(const void *pa, const void *pb) {
    int32_t a = *(const int32_t *)pa;
    int32_t b = *(const int32_t *)pb;
    return (a < b) ? -1 : ((a > b) ? 1 : 0);
}

static int cmp_bias_asc(const void *pa, const void *pb) {
    const kont_bias_entry_t *a = (const kont_bias_entry_t *)pa;
    const kont_bias_entry_t *b = (const kont_bias_entry_t *)pb;
    return (a->id < b->id) ? -1 : ((a->id > b->id) ? 1 : 0);
}

static inline uint32_t sorted_lookup_count(const kont_hist_cnt_t *arr, uint32_t n, int32_t x) {
    uint32_t lo = 0u, hi = n;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1u);
        int32_t v = arr[mid].id;
        if (v == x) return arr[mid].count;
        if (v < x) lo = mid + 1u;
        else hi = mid;
    }
    return 0u;
}

static inline double sorted_lookup_bias(const kont_bias_entry_t *arr, uint32_t n, int32_t x) {
    uint32_t lo = 0u, hi = n;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1u);
        int32_t v = arr[mid].id;
        if (v == x) return arr[mid].bias;
        if (v < x) lo = mid + 1u;
        else hi = mid;
    }
    return 0.0;
}

static inline double apply_rep_pen(double logit, double pen) {
    if (pen <= 1.0) return logit;
    return (logit > 0.0) ? (logit / pen) : (logit * pen);
}

static inline double adjust_active_logit(
    double raw_logit,
    int32_t tok_id,
    const kont_bias_entry_t *bias_arr, uint32_t bias_len,
    const kont_hist_cnt_t *hist_arr, uint32_t hist_len,
    double rep_pen, double freq_pen, double pres_pen) {
    double lv = raw_logit;
    if (bias_len > 0u) {
        lv += sorted_lookup_bias(bias_arr, bias_len, tok_id);
    }
    if (hist_len > 0u) {
        uint32_t c = sorted_lookup_count(hist_arr, hist_len, tok_id);
        if (c > 0u) {
            if (rep_pen > 1.0) lv = apply_rep_pen(lv, rep_pen);
            if (freq_pen != 0.0) lv -= freq_pen * (double)c;
            if (pres_pen != 0.0) lv -= pres_pen;
        }
    }
    return lv;
}

/* Insert `(val, id)` into a small descending top-K array of capacity `cap`. */
static inline void topk_insert(kont_cand_t *arr, uint32_t *cnt, uint32_t cap,
                               double val, int32_t id) {
    uint32_t n = *cnt;
    if (cap == 0u) return;
    if (n == cap) {
        const kont_cand_t *last = &arr[n - 1u];
        if (val < last->val || (val == last->val && id > last->id)) return;
    } else {
        n++;
        *cnt = n;
    }
    uint32_t pos = n - 1u;
    while (pos > 0u) {
        const kont_cand_t *prev = &arr[pos - 1u];
        if (val > prev->val || (val == prev->val && id < prev->id)) {
            arr[pos] = *prev;
            pos--;
        } else {
            break;
        }
    }
    arr[pos].val = val;
    arr[pos].id = id;
}

#if defined(__aarch64__) && !defined(__CPROVER__)
/* M13: Exact 0-ULP 16-wide ARM64 NEON finite block-skip argmax (Pass 1 fast path).
 * Skips any 16-lane block ONLY when all 16 lanes are IEEE-754 finite, a finite
 * `best_tok >= 0` already exists, and `vmaxvq_f32(m16) <= best_f32` (preserving
 * strict `>` and smallest-token-ID tie-breaking bit-for-bit!). */
static inline void sampler_neon_pass1_fast(const float *logits, uint32_t vocab_size,
                                           double *out_max_adj, int32_t *out_best_tok,
                                           uint32_t *out_allowed_cnt) {
    const uint32x4_t exp_mask = vdupq_n_u32(0x7F800000u);
    double max_adj = -DBL_MAX;
    float  best_f32 = -FLT_MAX;
    int32_t best_tok = -1;
    uint32_t allowed = 0u;
    uint32_t v = 0u;
    for (; v + 16u <= vocab_size; v += 16u) {
        float32x4_t a0 = vld1q_f32(logits + v);
        float32x4_t a1 = vld1q_f32(logits + v + 4u);
        float32x4_t a2 = vld1q_f32(logits + v + 8u);
        float32x4_t a3 = vld1q_f32(logits + v + 12u);
        uint32x4_t f0 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a0), exp_mask), exp_mask);
        uint32x4_t f1 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a1), exp_mask), exp_mask);
        uint32x4_t f2 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a2), exp_mask), exp_mask);
        uint32x4_t f3 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a3), exp_mask), exp_mask);
        uint32x4_t fall = vandq_u32(vandq_u32(f0, f1), vandq_u32(f2, f3));
        int32_t all_fin = (vminvq_u32(fall) == 0xFFFFFFFFu) ? 1 : 0;
        if (all_fin) {
            float32x4_t m01 = vmaxq_f32(a0, a1);
            float32x4_t m23 = vmaxq_f32(a2, a3);
            float bmax = vmaxvq_f32(vmaxq_f32(m01, m23));
            if (kont_m13_can_skip_argmax_block(1, (best_tok >= 0) ? 1 : 0, (bmax > best_f32) ? 1 : 0)) {
                allowed += 16u;
                continue;
            }
        }
        for (uint32_t j = 0u; j < 16u; ++j) {
            float fv = logits[v + j];
            if (!isfinite(fv)) continue;
            double lv = (double)fv;
            allowed++;
            if (kont_m13_should_replace_best((best_tok >= 0) ? 1 : 0, (lv > max_adj) ? 1 : 0)) {
                max_adj = lv;
                best_f32 = fv;
                best_tok = (int32_t)(v + j);
            }
        }
    }
    for (; v < vocab_size; ++v) {
        float fv = logits[v];
        if (!isfinite(fv)) continue;
        double lv = (double)fv;
        allowed++;
        if (kont_m13_should_replace_best((best_tok >= 0) ? 1 : 0, (lv > max_adj) ? 1 : 0)) {
            max_adj = lv;
            best_tok = (int32_t)v;
        }
    }
    *out_max_adj = max_adj;
    *out_best_tok = best_tok;
    *out_allowed_cnt = allowed;
}
#endif

int32_t kont_sample_logits_ex(
    const float              *logits,
    uint32_t                  vocab_size,
    const kont_bitset_t      *mask,
    const int32_t            *hist_ids,
    uint32_t                  hist_len,
    const kont_sampler_cfg_t *cfg,
    double                   *out_chosen_logprob,
    int32_t                  *out_top_ids,
    double                   *out_top_logprobs,
    int32_t                  *out_top_count) {
    if (out_top_count) *out_top_count = 0;
    if (out_chosen_logprob) *out_chosen_logprob = 0.0;
    if (!logits || vocab_size == 0u || !cfg) return -1;

    double temperature        = cfg->temperature;
    double top_p              = cfg->top_p;
    double min_p              = cfg->min_p;
    int32_t top_k             = cfg->top_k;
    double repetition_penalty = cfg->repetition_penalty;
    double presence_penalty   = cfg->presence_penalty;
    double frequency_penalty  = cfg->frequency_penalty;
    uint64_t seed             = cfg->seed;
    uint32_t step             = cfg->step;
    int32_t top_n             = cfg->top_n;

    if (top_n < 0) top_n = 0;
    if (top_n > KONT_SAMPLER_MAX_TOP_LOGPROBS) top_n = KONT_SAMPLER_MAX_TOP_LOGPROBS;
    const int need_logprobs = (out_chosen_logprob != NULL) || (top_n > 0);
    const int do_stochastic = (temperature > 0.0);
    const double inv_temp = do_stochastic ? (1.0 / temperature) : 1.0;
    if (top_p <= 0.0 || top_p > 1.0) top_p = 1.0;
    if (min_p < 0.0) min_p = 0.0;
    if (min_p > 1.0) min_p = 1.0;

    /* Prepare sorted sparse logit_bias table (<= 64 entries, last-write-wins on duplicate IDs). */
    kont_bias_entry_t bias_arr[KONT_SAMPLER_MAX_LOGIT_BIAS];
    uint32_t bias_len = 0u;
    if (cfg->bias_ids && cfg->bias_vals && cfg->bias_len > 0u) {
        uint32_t n_in = cfg->bias_len;
        if (n_in > KONT_SAMPLER_MAX_LOGIT_BIAS) n_in = KONT_SAMPLER_MAX_LOGIT_BIAS;
        for (uint32_t i = 0u; i < n_in; ++i) {
            int32_t tid = cfg->bias_ids[i];
            if (tid >= 0 && (uint32_t)tid < vocab_size) {
                double bv = cfg->bias_vals[i];
                if (bv < -100.0) bv = -100.0;
                if (bv > 100.0)  bv = 100.0;
                bias_arr[bias_len].id = tid;
                bias_arr[bias_len].bias = bv;
                bias_len++;
            }
        }
        if (bias_len > 1u) {
            qsort(bias_arr, bias_len, sizeof(kont_bias_entry_t), cmp_bias_asc);
            uint32_t w = 0u;
            for (uint32_t i = 0u; i < bias_len; ++i) {
                if (w > 0u && bias_arr[i].id == bias_arr[w - 1u].id) {
                    bias_arr[w - 1u].bias = bias_arr[i].bias;
                } else {
                    bias_arr[w++] = bias_arr[i];
                }
            }
            bias_len = w;
        }
    }

    /* Deduplicate history token IDs with exact multiplicity counts for O(log H) penalties. */
    int32_t stack_sorted[512];
    kont_hist_cnt_t stack_hist[512];
    kont_hist_cnt_t *hist_cnts = NULL;
    uint32_t hist_cnt_len = 0u;
    const int use_hist = ((repetition_penalty > 1.0 || presence_penalty != 0.0 || frequency_penalty != 0.0) &&
                          hist_ids && hist_len > 0u);
    if (use_hist) {
        int32_t *tmp = (hist_len <= 512u) ? stack_sorted : (int32_t *)malloc((size_t)hist_len * sizeof(int32_t));
        hist_cnts = (hist_len <= 512u) ? stack_hist : (kont_hist_cnt_t *)malloc((size_t)hist_len * sizeof(kont_hist_cnt_t));
        if (tmp && hist_cnts) {
            memcpy(tmp, hist_ids, (size_t)hist_len * sizeof(int32_t));
            qsort(tmp, hist_len, sizeof(int32_t), cmp_i32_asc);
            uint32_t w = 0u;
            for (uint32_t i = 0u; i < hist_len; ++i) {
                if (w > 0u && tmp[i] == hist_cnts[w - 1u].id) {
                    hist_cnts[w - 1u].count++;
                } else {
                    hist_cnts[w].id = tmp[i];
                    hist_cnts[w].count = 1u;
                    w++;
                }
            }
            hist_cnt_len = w;
        }
        if (tmp && tmp != stack_sorted) free(tmp);
    }

    /* Pass 1: find exact max adjusted logit, greedy winner, and top-N raw logprob candidates. */
    double max_adj = -DBL_MAX;
    int32_t best_tok = -1;
    uint32_t allowed_cnt = 0u;
    kont_cand_t top_arr[KONT_SAMPLER_MAX_TOP_LOGPROBS];
    uint32_t top_cnt = 0u;

    if (!mask) {
#if defined(__aarch64__) && !defined(__CPROVER__)
        if (bias_len == 0u && hist_cnt_len == 0u && top_n == 0) {
            sampler_neon_pass1_fast(logits, vocab_size, &max_adj, &best_tok, &allowed_cnt);
        } else
#endif
        for (uint32_t v = 0u; v < vocab_size; ++v) {
            double lv = adjust_active_logit(
                (double)logits[v], (int32_t)v,
                bias_arr, bias_len, hist_cnts, hist_cnt_len,
                repetition_penalty, frequency_penalty, presence_penalty);
            if (!isfinite(lv)) continue;
            allowed_cnt++;
            if (best_tok < 0 || lv > max_adj) {
                max_adj = lv;
                best_tok = (int32_t)v;
            }
            if (top_n > 0) topk_insert(top_arr, &top_cnt, (uint32_t)top_n, lv, (int32_t)v);
        }
    } else {
        for (uint32_t w = 0u; w < mask->n_words; ++w) {
            uint64_t bits = mask->words[w];
            uint32_t base = w << 6u;
            while (bits != 0ULL) {
                uint32_t tz = (uint32_t)__builtin_ctzll(bits);
                uint32_t v = base + tz;
                bits &= (bits - 1ULL);
                if (v >= vocab_size) continue;
                double lv = adjust_active_logit(
                    (double)logits[v], (int32_t)v,
                    bias_arr, bias_len, hist_cnts, hist_cnt_len,
                    repetition_penalty, frequency_penalty, presence_penalty);
                if (!isfinite(lv)) continue;
                allowed_cnt++;
                if (best_tok < 0 || lv > max_adj) {
                    max_adj = lv;
                    best_tok = (int32_t)v;
                }
                if (top_n > 0) topk_insert(top_arr, &top_cnt, (uint32_t)top_n, lv, (int32_t)v);
            }
        }
    }

    if (allowed_cnt == 0u || best_tok < 0) {
        if (hist_cnts && hist_cnts != stack_hist) free(hist_cnts);
        return -1;
    }

    /* Pass 2: compute exact calibrated log-sum-exp for logprobs (if requested). */
    double lse_raw = 0.0;
    if (need_logprobs) {
        double sum_exp = 0.0;
        if (!mask) {
            for (uint32_t v = 0u; v < vocab_size; ++v) {
                double lv = adjust_active_logit(
                    (double)logits[v], (int32_t)v,
                    bias_arr, bias_len, hist_cnts, hist_cnt_len,
                    repetition_penalty, frequency_penalty, presence_penalty);
                if (!isfinite(lv)) continue;
                sum_exp += exp(lv - max_adj);
            }
        } else {
            for (uint32_t w = 0u; w < mask->n_words; ++w) {
                uint64_t bits = mask->words[w];
                uint32_t base = w << 6u;
                while (bits != 0ULL) {
                    uint32_t tz = (uint32_t)__builtin_ctzll(bits);
                    uint32_t v = base + tz;
                    bits &= (bits - 1ULL);
                    if (v >= vocab_size) continue;
                    double lv = adjust_active_logit(
                        (double)logits[v], (int32_t)v,
                        bias_arr, bias_len, hist_cnts, hist_cnt_len,
                        repetition_penalty, frequency_penalty, presence_penalty);
                    if (!isfinite(lv)) continue;
                    sum_exp += exp(lv - max_adj);
                }
            }
        }
        lse_raw = max_adj + log(sum_exp > 0.0 ? sum_exp : 1.0);
    }

    int32_t chosen_tok = best_tok;
    double chosen_adj = max_adj;

    if (do_stochastic && allowed_cnt > 1u) {
        /* Exact log-space min_p cutoff: p(v) >= min_p * p_max <=> sv >= max_scaled + ln(min_p). */
        const double max_scaled = max_adj * inv_temp;
        double thresh = max_scaled - 24.0;
        if (min_p > 0.0) {
            double mp_thresh = (min_p >= 1.0) ? max_scaled : (max_scaled + log(min_p));
            if (mp_thresh > thresh) thresh = mp_thresh;
        }
        uint32_t cap = 256u;
        kont_cand_t stack_cands[256];
        kont_cand_t *cands = stack_cands;
        uint32_t n_cands = 0u;
        int oom = 0;

        #define PUSH_CAND(VAL, ID) do {                                         \
            if (n_cands >= cap) {                                               \
                uint32_t ncap = cap * 2u;                                       \
                kont_cand_t *nb = (kont_cand_t *)malloc((size_t)ncap * sizeof(kont_cand_t)); \
                if (!nb) { oom = 1; break; }                                    \
                memcpy(nb, cands, (size_t)n_cands * sizeof(kont_cand_t));       \
                if (cands != stack_cands) free(cands);                          \
                cands = nb;                                                     \
                cap = ncap;                                                     \
            }                                                                   \
            cands[n_cands].val = (VAL);                                         \
            cands[n_cands].id = (ID);                                           \
            n_cands++;                                                          \
        } while (0)

        if (!mask) {
#if defined(__aarch64__) && !defined(__CPROVER__)
            if (bias_len == 0u && hist_cnt_len == 0u) {
                const uint32x4_t exp_mask = vdupq_n_u32(0x7F800000u);
                const float f_thresh = nextafterf((float)(thresh * temperature), -INFINITY);
                uint32_t v = 0u;
                for (; v + 16u <= vocab_size && !oom; v += 16u) {
                    float32x4_t a0 = vld1q_f32(logits + v);
                    float32x4_t a1 = vld1q_f32(logits + v + 4u);
                    float32x4_t a2 = vld1q_f32(logits + v + 8u);
                    float32x4_t a3 = vld1q_f32(logits + v + 12u);
                    uint32x4_t f0 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a0), exp_mask), exp_mask);
                    uint32x4_t f1 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a1), exp_mask), exp_mask);
                    uint32x4_t f2 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a2), exp_mask), exp_mask);
                    uint32x4_t f3 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a3), exp_mask), exp_mask);
                    int32_t all_fin = (vminvq_u32(vandq_u32(vandq_u32(f0, f1), vandq_u32(f2, f3))) == 0xFFFFFFFFu) ? 1 : 0;
                    if (all_fin) {
                        float bmax = vmaxvq_f32(vmaxq_f32(vmaxq_f32(a0, a1), vmaxq_f32(a2, a3)));
                        if (kont_m13_can_skip_thresh_block(1, (bmax < f_thresh) ? 1 : 0)) {
                            continue;
                        }
                    }
                    for (uint32_t j = 0u; j < 16u && !oom; ++j) {
                        double lv = (double)logits[v + j];
                        if (!isfinite(lv)) continue;
                        double sv = lv * inv_temp;
                        if (sv >= thresh) PUSH_CAND(sv, (int32_t)(v + j));
                    }
                }
                for (; v < vocab_size && !oom; ++v) {
                    double lv = (double)logits[v];
                    if (!isfinite(lv)) continue;
                    double sv = lv * inv_temp;
                    if (sv >= thresh) PUSH_CAND(sv, (int32_t)v);
                }
            } else
#endif
            for (uint32_t v = 0u; v < vocab_size && !oom; ++v) {
                double lv = adjust_active_logit(
                    (double)logits[v], (int32_t)v,
                    bias_arr, bias_len, hist_cnts, hist_cnt_len,
                    repetition_penalty, frequency_penalty, presence_penalty);
                if (!isfinite(lv)) continue;
                double sv = lv * inv_temp;
                if (sv >= thresh) PUSH_CAND(sv, (int32_t)v);
            }
        } else {
            for (uint32_t w = 0u; w < mask->n_words && !oom; ++w) {
                uint64_t bits = mask->words[w];
                uint32_t base = w << 6u;
                while (bits != 0ULL && !oom) {
                    uint32_t tz = (uint32_t)__builtin_ctzll(bits);
                    uint32_t v = base + tz;
                    bits &= (bits - 1ULL);
                    if (v >= vocab_size) continue;
                    double lv = adjust_active_logit(
                        (double)logits[v], (int32_t)v,
                        bias_arr, bias_len, hist_cnts, hist_cnt_len,
                        repetition_penalty, frequency_penalty, presence_penalty);
                    if (!isfinite(lv)) continue;
                    double sv = lv * inv_temp;
                    if (sv >= thresh) PUSH_CAND(sv, (int32_t)v);
                }
            }
        }
        #undef PUSH_CAND

        if (n_cands > 0u) {
            qsort(cands, n_cands, sizeof(kont_cand_t), cmp_cand_desc);
            uint32_t keep = n_cands;
            if (top_k > 0 && (uint32_t)top_k < keep) keep = (uint32_t)top_k;

            double sum_p = 0.0;
            for (uint32_t i = 0u; i < keep; ++i) {
                cands[i].val = exp(cands[i].val - max_scaled);
                sum_p += cands[i].val;
            }
            if (sum_p > 0.0) {
                if (top_p < 1.0) {
                    double cum = 0.0;
                    uint32_t nuc = 0u;
                    for (uint32_t i = 0u; i < keep; ++i) {
                        cum += cands[i].val / sum_p;
                        nuc = i + 1u;
                        if (cum >= top_p) break;
                    }
                    keep = (nuc > 0u) ? nuc : 1u;
                    sum_p = 0.0;
                    for (uint32_t i = 0u; i < keep; ++i) sum_p += cands[i].val;
                }
                double u = kont_sampler_uniform(seed, step) * sum_p;
                double acc = 0.0;
                uint32_t pick = keep - 1u;
                for (uint32_t i = 0u; i < keep; ++i) {
                    acc += cands[i].val;
                    if (u < acc) {
                        pick = i;
                        break;
                    }
                }
                chosen_tok = cands[pick].id;
                chosen_adj = adjust_active_logit(
                    (double)logits[chosen_tok], chosen_tok,
                    bias_arr, bias_len, hist_cnts, hist_cnt_len,
                    repetition_penalty, frequency_penalty, presence_penalty);
            }
        }
        if (cands != stack_cands) free(cands);
    }

    if (out_chosen_logprob) {
        double lp = chosen_adj - lse_raw;
        *out_chosen_logprob = (lp > 0.0) ? 0.0 : lp;
    }
    if (top_n > 0 && out_top_ids && out_top_logprobs) {
        for (uint32_t i = 0u; i < top_cnt; ++i) {
            out_top_ids[i] = top_arr[i].id;
            double lp = top_arr[i].val - lse_raw;
            out_top_logprobs[i] = (lp > 0.0) ? 0.0 : lp;
        }
        if (out_top_count) *out_top_count = (int32_t)top_cnt;
    }

    if (hist_cnts && hist_cnts != stack_hist) free(hist_cnts);
    return chosen_tok;
}

int32_t kont_engine_sample_batch_row_ex(
    const kont_engine_t      *eng,
    uint32_t                  batch_idx,
    const kont_bitset_t      *mask,
    const int32_t            *hist_ids,
    uint32_t                  hist_len,
    const kont_sampler_cfg_t *cfg,
    double                   *out_chosen_logprob,
    int32_t                  *out_top_ids,
    double                   *out_top_logprobs,
    int32_t                  *out_top_count) {
    if (!eng || !cfg) return -1;
    const kont_model_t *m = kont_engine_model(eng);
    if (!m) return -1;
    const float *row = kont_engine_batch_logits_ptr(eng, batch_idx);
    if (!row) return -1;
    return kont_sample_logits_ex(
        row, kont_model_vocab_size(m), mask, hist_ids, hist_len, cfg,
        out_chosen_logprob, out_top_ids, out_top_logprobs, out_top_count);
}

int32_t kont_sample_logits_f32(
    const float         *logits,
    uint32_t             vocab_size,
    const kont_bitset_t *mask,
    const int32_t       *hist_ids,
    uint32_t             hist_len,
    double               temperature,
    double               top_p,
    int32_t              top_k,
    double               repetition_penalty,
    uint64_t             seed,
    uint32_t             step,
    int32_t              top_n,
    double              *out_chosen_logprob,
    int32_t             *out_top_ids,
    double              *out_top_logprobs,
    int32_t             *out_top_count) {
    kont_sampler_cfg_t cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.temperature = temperature;
    cfg.top_p = top_p;
    cfg.min_p = 0.0;
    cfg.top_k = top_k;
    cfg.repetition_penalty = repetition_penalty;
    cfg.presence_penalty = 0.0;
    cfg.frequency_penalty = 0.0;
    cfg.seed = seed;
    cfg.step = step;
    cfg.top_n = top_n;
    return kont_sample_logits_ex(
        logits, vocab_size, mask, hist_ids, hist_len, &cfg,
        out_chosen_logprob, out_top_ids, out_top_logprobs, out_top_count);
}

int32_t kont_engine_sample_batch_row(
    const kont_engine_t *eng,
    uint32_t             batch_idx,
    const kont_bitset_t *mask,
    const int32_t       *hist_ids,
    uint32_t             hist_len,
    double               temperature,
    double               top_p,
    int32_t              top_k,
    double               repetition_penalty,
    uint64_t             seed,
    uint32_t             step,
    int32_t              top_n,
    double              *out_chosen_logprob,
    int32_t             *out_top_ids,
    double              *out_top_logprobs,
    int32_t             *out_top_count) {
    if (!eng) return -1;
    const kont_model_t *m = kont_engine_model(eng);
    if (!m) return -1;
    const float *row = kont_engine_batch_logits_ptr(eng, batch_idx);
    if (!row) return -1;
    return kont_sample_logits_f32(
        row, kont_model_vocab_size(m), mask, hist_ids, hist_len,
        temperature, top_p, top_k, repetition_penalty, seed, step, top_n,
        out_chosen_logprob, out_top_ids, out_top_logprobs, out_top_count);
}
