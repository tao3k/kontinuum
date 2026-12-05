/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Deterministic Multi-Mode Sampler & Calibrated Logprobs Engine
 * (Phase 1 + ADR-0018 — 0-ULP Batch-Invariant across CPU, Metal, CUDA, ROCm,
 * Vulkan, and Ascend).
 *
 * Guarantees:
 *   1. Exact batch invariance (`B=1 == B=N`): output token and logprobs depend
 *      ONLY on `(logits[0..V-1], mask, hist_ids, sampling_cfg, seed, step)`
 *      with strictly ascending `token_id` reduction & tie-breaking order.
 *   2. Byte-DFA / `ban_substr` mask dominance (ADR-0018 Lean Theorem 89):
 *      forbidden tokens (`mask[v] == 0`) are never evaluated even with
 *      `logit_bias[v] = +100.0`.
 *   3. Exact calibrated log-softmax (`logprob <= 0.0`, `sum exp(logprob) == 1.0`)
 *      over the active masked vocabulary (`DFA ∩ ban_substr ∩ repair`).
 *   4. Deterministic choice sub-seed bijection (`choice_index == 0` preserves
 *      `base_seed` identically; distinct `k1 != k2` derive distinct seeds).
 */

#ifndef KONT_SAMPLER_H
#define KONT_SAMPLER_H

#include "kont_abi.h"
#include "kont_backend.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SAMPLER_MAX_TOP_LOGPROBS 20
#define KONT_SAMPLER_MAX_LOGIT_BIAS   64

/* Complete OpenAI deterministic sampling configuration (ADR-0018). */
typedef struct {
    double         temperature;
    double         top_p;
    double         min_p;
    int32_t        top_k;
    double         repetition_penalty;
    double         presence_penalty;
    double         frequency_penalty;
    uint64_t       seed;
    uint32_t       step;
    int32_t        top_n;
    const int32_t *bias_ids;
    const double  *bias_vals;
    uint32_t       bias_len;
} kont_sampler_cfg_t;

/* Deterministic SplitMix64 uniform u in [0, 1) keyed solely by (seed, step). */
double   kont_sampler_uniform(uint64_t seed, uint32_t step);

/* Deterministic sub-seed derivation for OpenAI multi-choice `n > 1`:
 * choice_index == 0 returns base_seed unchanged (bit-exact n=1 compatibility). */
uint64_t kont_sampler_choice_seed(uint64_t base_seed, uint32_t choice_index);

/* Full OpenAI deterministic sampler (`presence_penalty`, `frequency_penalty`,
 * `min_p`, sparse `logit_bias`, `repetition_penalty`, `top_k`, `top_p`,
 * calibrated `logprobs` + `top_logprobs`). Returns token id or -1 if unsat. */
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
    int32_t                  *out_top_count);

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
    int32_t                  *out_top_count);

/* Backward-compatible legacy wrappers delegating directly to `*_ex`. */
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
    int32_t             *out_top_count);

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
    int32_t             *out_top_count);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SAMPLER_H */
