/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Byte-Level Deterministic Finite Automaton (DFA) Constrained
 * Decoding Engine (Foundation A, RFC 0002).
 *
 * Compiles no platform-specific dependencies (runs identically on Linux CPU,
 * Apple Metal, NVIDIA CUDA, and Huawei Ascend NPU) and produces cached per-state
 * 152k-vocabulary `kont_bitset_t` masks for 0-ULP batch-invariant sampling.
 */

#ifndef KONT_DFA_H
#define KONT_DFA_H

#include "kont_abi.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_DFA_MAX_STATES 65536u

typedef struct kont_dfa kont_dfa_t;

/* Allocate a Byte-Level DFA with `num_states` states (bounded by `KONT_DFA_MAX_STATES`,
 * all transitions initialized to -1 = dead, all accept flags initialized to 0).
 * Returns NULL on invalid arguments, state-cap exceedance, or allocation failure. */
kont_dfa_t *kont_dfa_create(uint32_t num_states, int32_t start_state);

/* Free a DFA and every lazily-cached per-state vocabulary bitset. */
void        kont_dfa_destroy(kont_dfa_t *dfa);

uint32_t    kont_dfa_num_states(const kont_dfa_t *dfa);
int32_t     kont_dfa_start_state(const kont_dfa_t *dfa);
uint32_t    kont_dfa_cached_masks(const kont_dfa_t *dfa);
uint32_t    kont_dfa_vocab_size(const kont_dfa_t *dfa);
uint32_t    kont_dfa_cas_race_losses(const kont_dfa_t *dfa);

void        kont_dfa_set_accept(kont_dfa_t *dfa, int32_t state, int32_t is_accept);
void        kont_dfa_set_trans(kont_dfa_t *dfa, int32_t from_state,
                               uint32_t byte_val, int32_t to_state);
void        kont_dfa_set_trans_range(kont_dfa_t *dfa, int32_t from_state,
                                     uint32_t lo_byte, uint32_t hi_byte,
                                     int32_t to_state);

int32_t     kont_dfa_is_accept(const kont_dfa_t *dfa, int32_t state);

/* Return 1 iff the NUL-terminated UTF-8 byte sequence transitions cleanly from
 * `start_state` to an accepting state; returns 0 otherwise. */
int32_t     kont_dfa_match_utf8(const kont_dfa_t *dfa, const char *utf8);

/* Advance DFA state by feeding the raw UTF-8 byte sequence of `token_id`.
 * If `token_id == tok->eos_id`, returns `state` iff `accept[state] == 1`, else -1.
 * Returns -1 on any invalid transition or dead state. */
int32_t     kont_dfa_step_token(const kont_dfa_t *dfa,
                                const kont_tokenizer_t *tok,
                                int32_t state,
                                int32_t token_id);

/* Return (and lazily cache) the per-state vocabulary bitset of all tokens whose
 * byte sequences transition cleanly from `state` to a non-dead state, plus
 * `tok->eos_id` iff `accept[state] == 1`. Non-EOS special tokens are banned.
 * Ownership of the returned `kont_bitset_t*` stays with `dfa`. */
kont_bitset_t *kont_dfa_get_state_mask(kont_dfa_t *dfa,
                                       const kont_tokenizer_t *tok,
                                       uint32_t vocab_size,
                                       int32_t state);

/* ADR-0073 Plane C: Enumerate up to `max_k` legal token IDs from DFA `state`
 * (sorted strictly ascending for 0-ULP determinism). Writes up to `max_k` IDs
 * into `out_tokens` and returns total legal popcount (which may exceed `max_k`),
 * or -1 on fail-closed error (invalid state, vocab mismatch, or NULL inputs). */
int32_t     kont_dfa_state_allowed_tokens(kont_dfa_t *dfa,
                                          const kont_tokenizer_t *tok,
                                          uint32_t vocab_size,
                                          int32_t state,
                                          uint32_t max_k,
                                          int32_t *out_tokens);

/* ADR-0073 Plane A: Active Byte-DFA Deterministic Jump-Forward (0-ULP exact).
 * Starting at `state`, greedily collects up to `max_len` (clamped <= 63)
 * consecutive uniquely-forced tokens (`popcount(mask(s)) == 1`), advancing `s`
 * via `kont_dfa_step_token` after each forced non-EOS token and stopping
 * immediately if `tid == tok->eos_id` (setting `*out_hit_eos = 1`).
 * Writes forced token IDs into `out_tokens[0..k-1]`, final state into
 * `*out_end_state`, and returns `k` (`0` if `state` has out-degree != 1). */
int32_t     kont_dfa_jump_forward_forced_span(kont_dfa_t *dfa,
                                              const kont_tokenizer_t *tok,
                                              uint32_t vocab_size,
                                              int32_t state,
                                              uint32_t max_len,
                                              int32_t *out_tokens,
                                              int32_t *out_end_state,
                                              int32_t *out_hit_eos);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_DFA_H */
