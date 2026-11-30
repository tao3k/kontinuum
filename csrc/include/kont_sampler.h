/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Deterministic Multi-Mode Sampler & Calibrated Logprobs Engine
 * (Phase 1 — 0-ULP Batch-Invariant across CPU, Metal, CUDA, ROCm, Vulkan, Ascend).
 *
 * Guarantees:
 *   1. Exact batch invariance (`B=1 == B=N`): output token and logprobs depend
 *      ONLY on `(logits[0..V-1], mask, hist_ids, sampling_params, seed, step)`
 *      with strictly ascending `token_id` reduction & tie-breaking order.
 *   2. Zero platform dependencies; reads any backend's 0-ULP FP32 logits row
 *      through `kont_engine_batch_logits_ptr`.
 *   3. Exact calibrated log-softmax (`logprob <= 0.0`, `sum exp(logprob) == 1.0`)
 *      over the active masked vocabulary (`DFA ∩ ban_substr ∩ repair`).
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

/* Deterministic SplitMix64 uniform u in [0, 1) keyed solely by (seed, step). */
double  kont_sampler_uniform(uint64_t seed, uint32_t step);

/* Sample one token and optionally compute calibrated logprobs + top-N logprobs
 * directly from a raw FP32 logits array `logits[0..vocab_size-1]`.
 * Returns sampled token id in [0..vocab_size-1], or -1 if `mask` allows 0 tokens. */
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

/* Backend-portable wrapper reading `batch_idx` logits from `eng` after `await_ticket`. */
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
