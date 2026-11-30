/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Deterministic Multi-Mode Sampler & Calibrated Logprobs Engine.
 */

#include "kont_sampler.h"
#include "kont_internal.h"

#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    double  val;
    int32_t id;
} kont_cand_t;

double kont_sampler_uniform(uint64_t seed, uint32_t step) {
    /* SplitMix64 mixing keyed solely by (seed, step) -> 53-bit IEEE-754 double in [0, 1). */
    uint64_t z = seed ^ ((uint64_t)step * 0x9e3779b97f4a7c15ULL) ^ 0x517cc1b727220a95ULL;
    z += 0x9e3779b97f4a7c15ULL;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    z = z ^ (z >> 31);
    return (double)(z >> 11) * (1.0 / 9007199254740992.0); /* 2^-53 */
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

static inline int sorted_contains_i32(const int32_t *arr, uint32_t n, int32_t x) {
    uint32_t lo = 0u, hi = n;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1u);
        int32_t v = arr[mid];
        if (v == x) return 1;
        if (v < x) lo = mid + 1u;
        else hi = mid;
    }
    return 0;
}

static inline double apply_rep_pen(double logit, double pen) {
    if (pen <= 1.0) return logit;
    return (logit > 0.0) ? (logit / pen) : (logit * pen);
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
    if (out_top_count) *out_top_count = 0;
    if (out_chosen_logprob) *out_chosen_logprob = 0.0;
    if (!logits || vocab_size == 0u) return -1;

    if (top_n < 0) top_n = 0;
    if (top_n > KONT_SAMPLER_MAX_TOP_LOGPROBS) top_n = KONT_SAMPLER_MAX_TOP_LOGPROBS;
    const int need_logprobs = (out_chosen_logprob != NULL) || (top_n > 0);
    const int do_stochastic = (temperature > 0.0);
    const double inv_temp = do_stochastic ? (1.0 / temperature) : 1.0;
    if (top_p <= 0.0 || top_p > 1.0) top_p = 1.0;

    /* Deduplicate history token IDs for O(log H) repetition_penalty lookup. */
    int32_t stack_hist[512];
    int32_t *uniq_hist = NULL;
    uint32_t uniq_len = 0u;
    const int use_pen = (repetition_penalty > 1.0 && hist_ids && hist_len > 0u);
    if (use_pen) {
        uniq_hist = (hist_len <= 512u) ? stack_hist : (int32_t *)malloc((size_t)hist_len * sizeof(int32_t));
        if (uniq_hist) {
            memcpy(uniq_hist, hist_ids, (size_t)hist_len * sizeof(int32_t));
            qsort(uniq_hist, hist_len, sizeof(int32_t), cmp_i32_asc);
            uint32_t w = 0u;
            for (uint32_t i = 0u; i < hist_len; ++i) {
                if (w == 0u || uniq_hist[i] != uniq_hist[w - 1u]) {
                    uniq_hist[w++] = uniq_hist[i];
                }
            }
            uniq_len = w;
        }
    }

    /* Pass 1: find exact max adjusted logit, greedy winner, and top-N raw logprob candidates. */
    double max_adj = -DBL_MAX;
    int32_t best_tok = -1;
    uint32_t allowed_cnt = 0u;
    kont_cand_t top_arr[KONT_SAMPLER_MAX_TOP_LOGPROBS];
    uint32_t top_cnt = 0u;

    if (!mask) {
        for (uint32_t v = 0u; v < vocab_size; ++v) {
            double lv = (double)logits[v];
            if (uniq_len > 0u && sorted_contains_i32(uniq_hist, uniq_len, (int32_t)v)) {
                lv = apply_rep_pen(lv, repetition_penalty);
            }
            allowed_cnt++;
            if (lv > max_adj) {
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
                double lv = (double)logits[v];
                if (uniq_len > 0u && sorted_contains_i32(uniq_hist, uniq_len, (int32_t)v)) {
                    lv = apply_rep_pen(lv, repetition_penalty);
                }
                allowed_cnt++;
                if (lv > max_adj) {
                    max_adj = lv;
                    best_tok = (int32_t)v;
                }
                if (top_n > 0) topk_insert(top_arr, &top_cnt, (uint32_t)top_n, lv, (int32_t)v);
            }
        }
    }

    if (allowed_cnt == 0u || best_tok < 0) {
        if (uniq_hist && uniq_hist != stack_hist) free(uniq_hist);
        return -1;
    }

    /* Pass 2: compute exact calibrated log-sum-exp for logprobs (if requested)
     * and collect stochastic candidates (if temperature > 0.0). */
    double lse_raw = 0.0;
    if (need_logprobs) {
        double sum_exp = 0.0;
        if (!mask) {
            for (uint32_t v = 0u; v < vocab_size; ++v) {
                double lv = (double)logits[v];
                if (uniq_len > 0u && sorted_contains_i32(uniq_hist, uniq_len, (int32_t)v)) {
                    lv = apply_rep_pen(lv, repetition_penalty);
                }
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
                    double lv = (double)logits[v];
                    if (uniq_len > 0u && sorted_contains_i32(uniq_hist, uniq_len, (int32_t)v)) {
                        lv = apply_rep_pen(lv, repetition_penalty);
                    }
                    sum_exp += exp(lv - max_adj);
                }
            }
        }
        lse_raw = max_adj + log(sum_exp > 0.0 ? sum_exp : 1.0);
    }

    int32_t chosen_tok = best_tok;
    double chosen_adj = max_adj;

    if (do_stochastic && allowed_cnt > 1u) {
        /* Threshold cutoff at max_scaled - 24.0 (exp(-24) < 3.8e-11) keeps candidate
         * arrays tiny while preserving exact nucleus probabilities to double precision. */
        const double max_scaled = max_adj * inv_temp;
        const double thresh = max_scaled - 24.0;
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
            for (uint32_t v = 0u; v < vocab_size && !oom; ++v) {
                double lv = (double)logits[v];
                if (uniq_len > 0u && sorted_contains_i32(uniq_hist, uniq_len, (int32_t)v)) {
                    lv = apply_rep_pen(lv, repetition_penalty);
                }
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
                    double lv = (double)logits[v];
                    if (uniq_len > 0u && sorted_contains_i32(uniq_hist, uniq_len, (int32_t)v)) {
                        lv = apply_rep_pen(lv, repetition_penalty);
                    }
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
                chosen_adj = (double)logits[chosen_tok];
                if (uniq_len > 0u && sorted_contains_i32(uniq_hist, uniq_len, chosen_tok)) {
                    chosen_adj = apply_rep_pen(chosen_adj, repetition_penalty);
                }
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

    if (uniq_hist && uniq_hist != stack_hist) free(uniq_hist);
    return chosen_tok;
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
