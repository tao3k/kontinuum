/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase F & ADR-0013 Stage 2 Coalesced Multi-Request 0-ULP Speculative
 * Co-Execution Engine (Quint Spec #10 `concurrent_spec_batch.qnt`,
 * Quint Spec #22 `speculative_coexec_dfa_sampling.qnt`, Lean 4 Theorems 37,
 * 72, 73, and 74).
 *
 * Packs R concurrent speculative decode requests (`sum(1 + w_r) <= max_batch`)
 * into ONE GPU/CPU forward batch while uniformly supporting:
 *   1. Byte-DFA (`kont_dfa_t`) draft pruning and exact per-row 152k masks
 *      (`M_j = dfa_mask(s_j) ∩ base_mask`) with pre-GPU fail-closed unsat.
 *   2. Deterministic SplitMix64 keyed host sampling (`temperature`, `top_p`,
 *      `top_k`, `repetition_penalty`, `seed`, `base_step + i`) with calibrated
 *      logprobs + `top_logprobs` preserving pathwise `w=W == w=0` and `B=1 == B=N`.
 *   3. Exact O(1) COW scratch fork + `fork_prefix` commit (`keep_blks`) and
 *      guaranteed zero-leak cleanup across all paths.
 */

#include "kont_internal.h"
#include "kont_dfa.h"
#include "kont_sampler.h"

#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define KONT_MAX_COALESCED_SPEC_REQS 64u
#define KONT_SPEC_WAVE_MAX_W         15u
#define KONT_SPEC_HIST_CAP           512u

static inline int bitset_allows_tok(const kont_bitset_t *bs, int32_t tid) {
    if (!bs) return 1;
    if (tid < 0 || (uint32_t)tid >= bs->vocab_size) return 0;
    uint32_t w = (uint32_t)tid >> 6u;
    if (w >= bs->n_words) return 0;
    return (int)((bs->words[w] >> ((uint32_t)tid & 63u)) & 1ULL);
}

static int adopt_committed_fork(kont_seq_t *dst_seq, kont_seq_t *scratch, uint32_t keep_blks) {
    if (keep_blks > scratch->num_blocks) keep_blks = scratch->num_blocks;
    kont_seq_t *committed = kont_seq_fork_prefix(scratch, keep_blks);
    if (!committed) return 0;
    if (committed->ssm_slot_id < 0 && scratch->ssm_slot_id >= 0 &&
        scratch->arena && scratch->arena->ssm_pool) {
        if (kont_slab_retain(scratch->arena->ssm_pool, scratch->ssm_slot_id) > 0) {
            committed->ssm_slot_id = scratch->ssm_slot_id;
        }
    }
    if (!kont_seq_adopt(dst_seq, committed)) {
        kont_seq_release_all(committed);
        return 0;
    }
    return 1;
}

static int32_t spec_batch_verify_core(kont_engine_t *eng,
                                      kont_batch_ctx_t *bc,
                                      kont_seq_t **seqs,
                                      const uint32_t *cur_positions,
                                      const int32_t *cur_tokens,
                                      const int32_t *draft_tokens,
                                      const uint32_t *draft_lens,
                                      uint32_t num_reqs,
                                      uint32_t draft_stride,
                                      const kont_bitset_t **masks,
                                      const kont_spec_coexec_t *coexecs,
                                      const uint8_t *has_coexec,
                                      int32_t deterministic_gemm,
                                      int32_t collect_logits_hash,
                                      int32_t *out_accepted_tokens,
                                      uint32_t *out_accepted_counts,
                                      uint32_t *out_eff_draft_lens,
                                      uint64_t *out_logits_fnv64,
                                      double *out_chosen_logprobs,
                                      int32_t *out_top_counts,
                                      int32_t *out_top_ids,
                                      double *out_top_logprobs) {
    if (!eng || !bc || !seqs || !cur_positions || !cur_tokens ||
        !out_accepted_tokens || !out_accepted_counts ||
        num_reqs == 0u || num_reqs > KONT_MAX_COALESCED_SPEC_REQS ||
        draft_stride == UINT32_MAX) {
        return -1;
    }
    const kont_model_t *m = kont_engine_model(eng);
    if (!m || m->tokens_per_block == 0u) return -1;
    const uint32_t tpb = m->tokens_per_block;
    const uint32_t V = m->vocab_size;
    const uint32_t out_stride = draft_stride + 1u;
    const uint32_t row_cap = (draft_stride < KONT_SPEC_WAVE_MAX_W) ? draft_stride : KONT_SPEC_WAVE_MAX_W;

    kont_seq_t *scratches[KONT_MAX_COALESCED_SPEC_REQS];
    uint32_t    eff_w[KONT_MAX_COALESCED_SPEC_REQS];
    uint32_t    row_off[KONT_MAX_COALESCED_SPEC_REQS];
    uint8_t     req_unsat[KONT_MAX_COALESCED_SPEC_REQS];
    const kont_bitset_t *row_masks[KONT_MAX_COALESCED_SPEC_REQS][KONT_SPEC_WAVE_MAX_W + 1u];
    kont_bitset_t *tmp_masks[KONT_MAX_COALESCED_SPEC_REQS * (KONT_SPEC_WAVE_MAX_W + 1u)];
    uint32_t n_tmp_masks = 0u;

    memset(scratches, 0, sizeof(scratches));
    memset(eff_w, 0, sizeof(eff_w));
    memset(row_off, 0, sizeof(row_off));
    memset(req_unsat, 0, sizeof(req_unsat));
    memset(row_masks, 0, sizeof(row_masks));

    int any_dense_logits = (collect_logits_hash != 0);
    uint32_t total_rows = 0u;

    /* Pass 1: Compute per-row DFA-pruned masks, enforce pre-GPU unsat fail-closed,
     * and pack row offsets within `bc->max_batch`. */
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (!seqs[r] || cur_positions[r] >= bc->max_seq_len) goto fail;
        const kont_spec_coexec_t *cx = (coexecs && has_coexec && has_coexec[r]) ? &coexecs[r] : NULL;
        const kont_bitset_t *base_m = masks ? masks[r] : NULL;
        const int32_t *dr = draft_tokens ? (draft_tokens + (size_t)r * draft_stride) : NULL;
        if (cx && cx->use_host_sampler) any_dense_logits = 1;

        uint32_t w = (dr && draft_lens && draft_stride > 0u) ? draft_lens[r] : 0u;
        if (w > row_cap) w = row_cap;
        uint32_t max_seq_w = bc->max_seq_len - 1u - cur_positions[r];
        if (w > max_seq_w) w = max_seq_w;

        /* Resolve root mask M_0 = dfa_mask(s_0) ∩ base_mask under the unified
         * 4-state contract (ADR-0051: unconstrained | ready | unsat | mask-failed). */
        int32_t cur_s = (cx && cx->dfa) ? cx->dfa_state : -1;
        const kont_bitset_t *m0 = base_m;
        if (cx && cx->dfa) {
            /* Fail closed if active Byte-DFA lacks tokenizer, valid state, or mask lookup. */
            if (!cx->tok || cur_s < 0) goto fail;
            kont_bitset_t *dfa_bs = kont_dfa_get_state_mask(cx->dfa, cx->tok, V, cur_s);
            if (!dfa_bs) goto fail;
            if (base_m) {
                kont_bitset_t *inter = kont_bitset_create(V);
                if (!inter) goto fail;
                kont_bitset_intersect(inter, dfa_bs, base_m);
                tmp_masks[n_tmp_masks++] = inter;
                m0 = inter;
            } else {
                m0 = dfa_bs;
            }
        }
        row_masks[r][0] = m0;

        /* Fail closed BEFORE GPU dispatch if root mask allows 0 tokens (Quint Spec #22). */
        if (m0 && kont_bitset_popcount(m0) == 0u) {
            req_unsat[r] = 1u;
            eff_w[r] = 0u;
            if (out_eff_draft_lens) out_eff_draft_lens[r] = 0u;
            continue;
        }

        /* Ensure at least 1 row remains for every remaining request in this wave. */
        uint32_t reserved_for_rest = num_reqs - 1u - r;
        if (total_rows + 1u + reserved_for_rest > bc->max_batch) goto fail;
        uint32_t avail_w = bc->max_batch - total_rows - 1u - reserved_for_rest;
        if (w > avail_w) w = avail_w;

        /* Prune draft prefix against active masks, EOS, and Byte-DFA transitions (Lean Thm 73). */
        uint32_t pruned_w = 0u;
        const int32_t eos_id = cx ? cx->eos_id : -1;
        for (uint32_t j = 0u; j < w; ++j) {
            int32_t dj = dr[j];
            if (dj < 0 || (uint32_t)dj >= V) break;
            if (eos_id >= 0 && dj == eos_id) break;
            if (!bitset_allows_tok(row_masks[r][j], dj)) break;

            const kont_bitset_t *mj1 = base_m;
            if (cx && cx->dfa && cx->tok && cur_s >= 0) {
                int32_t next_s = kont_dfa_step_token(cx->dfa, cx->tok, cur_s, dj);
                if (next_s < 0) break;
                kont_bitset_t *dfa_bs = kont_dfa_get_state_mask(cx->dfa, cx->tok, V, next_s);
                /* Fail closed: prune speculative step if stepped DFA mask cannot be materialized. */
                if (!dfa_bs) break;
                if (base_m) {
                    kont_bitset_t *inter = kont_bitset_create(V);
                    if (!inter) goto fail;
                    kont_bitset_intersect(inter, dfa_bs, base_m);
                    tmp_masks[n_tmp_masks++] = inter;
                    mj1 = inter;
                } else {
                    mj1 = dfa_bs;
                }
                /* Do not dispatch a draft row whose stepped mask is empty; if dj is accepted,
                 * next wave detects popcount(M_0)==0 at root and fails closed cleanly. */
                if (mj1 && kont_bitset_popcount(mj1) == 0u) break;
                cur_s = next_s;
            }
            row_masks[r][j + 1u] = mj1;
            pruned_w = j + 1u;
        }

        eff_w[r] = pruned_w;
        if (out_eff_draft_lens) out_eff_draft_lens[r] = pruned_w;
        row_off[r] = total_rows;
        total_rows += 1u + pruned_w;
    }

    /* Pass 2: Stage O(1) COW scratch forks and push per-row masked entries into `bc`. */
    kont_batch_reset(bc);
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (req_unsat[r]) continue;
        scratches[r] = kont_seq_fork(seqs[r]);
        if (!scratches[r]) goto fail;
        if (kont_batch_push(bc, scratches[r], cur_positions[r], cur_tokens[r], row_masks[r][0]) < 0) {
            goto fail;
        }
        const int32_t *dr = draft_tokens ? (draft_tokens + (size_t)r * draft_stride) : NULL;
        for (uint32_t i = 0u; i < eff_w[r]; ++i) {
            if (kont_batch_push(bc, scratches[r], cur_positions[r] + 1u + i, dr[i],
                                row_masks[r][i + 1u]) < 0) {
                goto fail;
            }
        }
    }

    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    int any_ssm_drafts = 0;
    if (is_ssm) {
        for (uint32_t r = 0u; r < num_reqs; ++r) {
            if (!req_unsat[r] && eff_w[r] > 0u) { any_ssm_drafts = 1; break; }
        }
    }
    if (total_rows > 0u) {
        if (any_ssm_drafts) {
            if (!kont_batch_ensure_spec_ssm_ring(bc, m, total_rows)) goto fail;
            bc->spec_ssm_capture = m->ssm_decoupled_pool ? 2 : 1;
        }
        const int32_t logits_mode = any_dense_logits ? 3 : 1;
        int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, logits_mode);
        bc->spec_ssm_capture = 0;
        if (ran != (int32_t)total_rows) {
            goto fail;
        }
    }

    /* Pass 3: Independently verify (greedy or SplitMix64 keyed host sampler) and commit each
     * request's exact 0-ULP accepted prefix (Lean Theorems 37, 73, and 74). */
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        int32_t *dst_toks = out_accepted_tokens + (size_t)r * out_stride;
        if (req_unsat[r]) {
            dst_toks[0] = -1;
            out_accepted_counts[r] = 1u;
            continue;
        }
        const kont_spec_coexec_t *cx = (coexecs && has_coexec && has_coexec[r]) ? &coexecs[r] : NULL;
        const int32_t *dr = draft_tokens ? (draft_tokens + (size_t)r * draft_stride) : NULL;
        uint64_t *dst_h = (collect_logits_hash && out_logits_fnv64)
                          ? (out_logits_fnv64 + (size_t)r * out_stride)
                          : NULL;
        const int use_samp = (cx && cx->use_host_sampler != 0);
        const int want_lp = (use_samp && cx->want_logprobs != 0);
        const int32_t eos_id = cx ? cx->eos_id : -1;
        const int use_hist = (use_samp &&
                              (cx->repetition_penalty > 1.0 ||
                               cx->presence_penalty != 0.0 ||
                               cx->frequency_penalty != 0.0));
        int32_t step_hist[KONT_SPEC_HIST_CAP];

        uint32_t accepted = 0u;
        for (uint32_t i = 0u; i <= eff_w[r]; ++i) {
            uint32_t row = row_off[r] + i;
            size_t slot_flat = (size_t)r * out_stride + accepted;
            int32_t y_i = -1;

            if (use_samp) {
                const int32_t *hptr = NULL;
                uint32_t hlen = 0u;
                if (use_hist) {
                    /* Build exact newest-first history `[y_{i-1}..y_0, hist_ids[0..]]` capped at 512. */
                    uint32_t k = 0u;
                    for (uint32_t p = 0u; p < i && k < KONT_SPEC_HIST_CAP; ++p) {
                        step_hist[k++] = dst_toks[i - 1u - p];
                    }
                    if (cx->hist_ids && cx->hist_len > 0u && k < KONT_SPEC_HIST_CAP) {
                        uint32_t rem = KONT_SPEC_HIST_CAP - k;
                        uint32_t take = (cx->hist_len < rem) ? cx->hist_len : rem;
                        memcpy(step_hist + k, cx->hist_ids, (size_t)take * sizeof(int32_t));
                        k += take;
                    }
                    hptr = step_hist;
                    hlen = k;
                }
                double *lp_ptr = (want_lp && out_chosen_logprobs) ? &out_chosen_logprobs[slot_flat] : NULL;
                int32_t *tc_ptr = (want_lp && out_top_counts) ? &out_top_counts[slot_flat] : NULL;
                int32_t *tid_ptr = (want_lp && out_top_ids)
                                   ? (out_top_ids + slot_flat * KONT_SAMPLER_MAX_TOP_LOGPROBS)
                                   : NULL;
                double *tlp_ptr = (want_lp && out_top_logprobs)
                                  ? (out_top_logprobs + slot_flat * KONT_SAMPLER_MAX_TOP_LOGPROBS)
                                  : NULL;
                kont_sampler_cfg_t scfg;
                memset(&scfg, 0, sizeof(scfg));
                scfg.temperature        = cx->temperature;
                scfg.top_p              = cx->top_p;
                scfg.min_p              = cx->min_p;
                scfg.top_k              = cx->top_k;
                scfg.repetition_penalty = cx->repetition_penalty;
                scfg.presence_penalty   = cx->presence_penalty;
                scfg.frequency_penalty  = cx->frequency_penalty;
                scfg.seed               = cx->seed;
                scfg.step               = cx->base_step + i;
                scfg.top_n              = want_lp ? cx->top_n : 0;
                scfg.bias_ids           = cx->bias_ids;
                scfg.bias_vals          = cx->bias_vals;
                scfg.bias_len           = cx->bias_len;
                y_i = kont_engine_sample_batch_row_ex(
                    eng, row, row_masks[r][i], hptr, hlen, &scfg,
                    lp_ptr, tid_ptr, tlp_ptr, tc_ptr);
            } else {
                y_i = kont_batch_result_token(bc, row);
            }

            dst_toks[accepted] = y_i;
            if (dst_h) dst_h[accepted] = kont_engine_batch_logits_fnv64(eng, row);
            accepted++;

            if (y_i < 0 || (eos_id >= 0 && y_i == eos_id) ||
                i == eff_w[r] || !dr || y_i != dr[i]) {
                break;
            }
        }

        uint64_t committed_kv_toks = (uint64_t)cur_positions[r] + (uint64_t)accepted;
        uint32_t keep_blks = (uint32_t)((committed_kv_toks + (uint64_t)tpb - 1ULL) / (uint64_t)tpb);
        if (any_ssm_drafts && eff_w[r] > 0u && accepted >= 1u && accepted < 1u + eff_w[r]) {
            uint32_t win_blk = (cur_positions[r] + accepted - 1u) / tpb;
            uint32_t win_row = row_off[r] + accepted - 1u;
            if (!kont_hybrid_ssm_commit_spec_row(m, scratches[r], win_blk, bc, win_row)) {
                goto fail;
            }
        }
        if (!adopt_committed_fork(seqs[r], scratches[r], keep_blks)) {
            goto fail;
        }
        kont_seq_release_all(scratches[r]);
        scratches[r] = NULL;
        out_accepted_counts[r] = accepted;
    }

    for (uint32_t t = 0u; t < n_tmp_masks; ++t) {
        kont_bitset_destroy(tmp_masks[t]);
    }
    return (int32_t)num_reqs;

fail:
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (scratches[r]) {
            kont_seq_release_all(scratches[r]);
            scratches[r] = NULL;
        }
    }
    for (uint32_t t = 0u; t < n_tmp_masks; ++t) {
        kont_bitset_destroy(tmp_masks[t]);
    }
    return -1;
}

int32_t kont_engine_spec_batch_verify_step(kont_engine_t *eng,
                                           kont_batch_ctx_t *bc,
                                           kont_seq_t **seqs,
                                           const uint32_t *cur_positions,
                                           const int32_t *cur_tokens,
                                           const int32_t *draft_tokens,
                                           const uint32_t *draft_lens,
                                           uint32_t num_reqs,
                                           uint32_t draft_stride,
                                           const kont_bitset_t **masks,
                                           int32_t deterministic_gemm,
                                           int32_t collect_logits_hash,
                                           int32_t *out_accepted_tokens,
                                           uint32_t *out_accepted_counts,
                                           uint64_t *out_logits_fnv64) {
    return spec_batch_verify_core(
        eng, bc, seqs, cur_positions, cur_tokens, draft_tokens, draft_lens,
        num_reqs, draft_stride, masks, NULL, NULL,
        deterministic_gemm, collect_logits_hash,
        out_accepted_tokens, out_accepted_counts, NULL, out_logits_fnv64,
        NULL, NULL, NULL, NULL);
}

/* =========================================================================
 * Reusable C Staging Wave for Zero-Allocation Scheme FFI Calls
 * ========================================================================= */

struct kont_spec_wave {
    uint32_t              max_reqs;
    uint32_t              max_w;
    uint32_t              count;
    kont_seq_t          **seqs;
    uint32_t             *cur_positions;
    int32_t              *cur_tokens;
    int32_t              *draft_tokens;
    uint32_t             *draft_lens;
    const kont_bitset_t **masks;
    kont_spec_coexec_t   *coexecs;
    uint8_t              *has_coexec;
    int32_t              *hist_buf;     /* lazy [max_reqs * KONT_SPEC_HIST_CAP] */
    int32_t              *bias_id_buf;  /* lazy [max_reqs * KONT_SAMPLER_MAX_LOGIT_BIAS] */
    double               *bias_val_buf; /* lazy [max_reqs * KONT_SAMPLER_MAX_LOGIT_BIAS] */
};

kont_spec_wave_t *kont_spec_wave_create(uint32_t max_reqs, uint32_t max_w) {
    if (max_reqs == 0u) max_reqs = 16u;
    if (max_reqs > KONT_MAX_COALESCED_SPEC_REQS) max_reqs = KONT_MAX_COALESCED_SPEC_REQS;
    if (max_w == 0u) max_w = 1u;
    if (max_w > KONT_SPEC_WAVE_MAX_W) max_w = KONT_SPEC_WAVE_MAX_W;
    kont_spec_wave_t *w = (kont_spec_wave_t *)calloc(1, sizeof(kont_spec_wave_t));
    if (!w) return NULL;
    w->max_reqs      = max_reqs;
    w->max_w         = max_w;
    w->seqs          = (kont_seq_t **)calloc(max_reqs, sizeof(kont_seq_t *));
    w->cur_positions = (uint32_t *)calloc(max_reqs, sizeof(uint32_t));
    w->cur_tokens    = (int32_t *)calloc(max_reqs, sizeof(int32_t));
    w->draft_tokens  = (int32_t *)calloc((size_t)max_reqs * max_w, sizeof(int32_t));
    w->draft_lens    = (uint32_t *)calloc(max_reqs, sizeof(uint32_t));
    w->masks         = (const kont_bitset_t **)calloc(max_reqs, sizeof(const kont_bitset_t *));
    w->coexecs       = (kont_spec_coexec_t *)calloc(max_reqs, sizeof(kont_spec_coexec_t));
    w->has_coexec    = (uint8_t *)calloc(max_reqs, sizeof(uint8_t));
    if (!w->seqs || !w->cur_positions || !w->cur_tokens ||
        !w->draft_tokens || !w->draft_lens || !w->masks ||
        !w->coexecs || !w->has_coexec) {
        kont_spec_wave_destroy(w);
        return NULL;
    }
    return w;
}

void kont_spec_wave_destroy(kont_spec_wave_t *wave) {
    if (!wave) return;
    free(wave->seqs);
    free(wave->cur_positions);
    free(wave->cur_tokens);
    free(wave->draft_tokens);
    free(wave->draft_lens);
    free(wave->masks);
    free(wave->coexecs);
    free(wave->has_coexec);
    free(wave->hist_buf);
    free(wave->bias_id_buf);
    free(wave->bias_val_buf);
    free(wave);
}

void kont_spec_wave_reset(kont_spec_wave_t *wave) {
    if (wave) wave->count = 0u;
}

int32_t kont_spec_wave_push_coexec(kont_spec_wave_t *wave,
                                   kont_seq_t *seq,
                                   uint32_t cur_pos,
                                   int32_t cur_tok,
                                   const int32_t *drafts,
                                   uint32_t draft_len,
                                   const kont_bitset_t *mask,
                                   const kont_spec_coexec_t *coexec) {
    if (!wave || !seq || wave->count >= wave->max_reqs) return -1;
    uint32_t idx = wave->count;
    if (!drafts) draft_len = 0u;
    if (draft_len > wave->max_w) draft_len = wave->max_w;
    wave->seqs[idx]          = seq;
    wave->cur_positions[idx] = cur_pos;
    wave->cur_tokens[idx]    = cur_tok;
    wave->draft_lens[idx]    = draft_len;
    wave->masks[idx]         = mask;
    if (draft_len > 0u) {
        memcpy(wave->draft_tokens + (size_t)idx * wave->max_w,
               drafts, (size_t)draft_len * sizeof(int32_t));
    }
    if (coexec) {
        wave->coexecs[idx] = *coexec;
        wave->coexecs[idx].hist_ids  = NULL;
        wave->coexecs[idx].hist_len  = 0u;
        wave->coexecs[idx].bias_ids  = NULL;
        wave->coexecs[idx].bias_vals = NULL;
        wave->coexecs[idx].bias_len  = 0u;
        if (coexec->hist_ids && coexec->hist_len > 0u &&
            (coexec->repetition_penalty > 1.0 ||
             coexec->presence_penalty != 0.0 ||
             coexec->frequency_penalty != 0.0)) {
            if (!wave->hist_buf) {
                wave->hist_buf = (int32_t *)malloc(
                    (size_t)wave->max_reqs * KONT_SPEC_HIST_CAP * sizeof(int32_t));
            }
            /* Fail closed under Audit0ULP: never silently drop history penalties on OOM. */
            if (!wave->hist_buf) return -1;
            uint32_t take = (coexec->hist_len < KONT_SPEC_HIST_CAP)
                            ? coexec->hist_len
                            : KONT_SPEC_HIST_CAP;
            int32_t *dst = wave->hist_buf + (size_t)idx * KONT_SPEC_HIST_CAP;
            memcpy(dst, coexec->hist_ids, (size_t)take * sizeof(int32_t));
            wave->coexecs[idx].hist_ids = dst;
            wave->coexecs[idx].hist_len = take;
        }
        if (coexec->bias_ids && coexec->bias_vals && coexec->bias_len > 0u) {
            if (!wave->bias_id_buf) {
                wave->bias_id_buf = (int32_t *)malloc(
                    (size_t)wave->max_reqs * KONT_SAMPLER_MAX_LOGIT_BIAS * sizeof(int32_t));
            }
            if (!wave->bias_val_buf) {
                wave->bias_val_buf = (double *)malloc(
                    (size_t)wave->max_reqs * KONT_SAMPLER_MAX_LOGIT_BIAS * sizeof(double));
            }
            /* Fail closed under Audit0ULP: never silently drop logit_bias on OOM. */
            if (!wave->bias_id_buf || !wave->bias_val_buf) return -1;
            uint32_t blen = (coexec->bias_len < KONT_SAMPLER_MAX_LOGIT_BIAS)
                            ? coexec->bias_len
                            : KONT_SAMPLER_MAX_LOGIT_BIAS;
            int32_t *bd = wave->bias_id_buf + (size_t)idx * KONT_SAMPLER_MAX_LOGIT_BIAS;
            double  *bv = wave->bias_val_buf + (size_t)idx * KONT_SAMPLER_MAX_LOGIT_BIAS;
            memcpy(bd, coexec->bias_ids, (size_t)blen * sizeof(int32_t));
            memcpy(bv, coexec->bias_vals, (size_t)blen * sizeof(double));
            wave->coexecs[idx].bias_ids  = bd;
            wave->coexecs[idx].bias_vals = bv;
            wave->coexecs[idx].bias_len  = blen;
        }
        wave->has_coexec[idx] = 1u;
    } else {
        wave->has_coexec[idx] = 0u;
    }
    wave->count = idx + 1u;
    return (int32_t)idx;
}

int32_t kont_spec_wave_push(kont_spec_wave_t *wave,
                            kont_seq_t *seq,
                            uint32_t cur_pos,
                            int32_t cur_tok,
                            const int32_t *drafts,
                            uint32_t draft_len,
                            const kont_bitset_t *mask) {
    return kont_spec_wave_push_coexec(wave, seq, cur_pos, cur_tok, drafts, draft_len, mask, NULL);
}

int32_t kont_spec_wave_exec(kont_spec_wave_t *wave,
                            kont_engine_t *eng,
                            kont_batch_ctx_t *bc,
                            int32_t deterministic_gemm,
                            int32_t collect_logits_hash,
                            int32_t *out_accepted_tokens,
                            uint32_t *out_accepted_counts,
                            uint64_t *out_logits_fnv64) {
    if (!wave || wave->count == 0u) return 0;
    return spec_batch_verify_core(
        eng, bc,
        wave->seqs, wave->cur_positions, wave->cur_tokens,
        wave->draft_tokens, wave->draft_lens,
        wave->count, wave->max_w, wave->masks,
        wave->coexecs, wave->has_coexec,
        deterministic_gemm, collect_logits_hash,
        out_accepted_tokens, out_accepted_counts, NULL, out_logits_fnv64,
        NULL, NULL, NULL, NULL);
}

int32_t kont_spec_wave_exec_ex(kont_spec_wave_t *wave,
                               kont_engine_t *eng,
                               kont_batch_ctx_t *bc,
                               int32_t deterministic_gemm,
                               int32_t collect_logits_hash,
                               int32_t *out_accepted_tokens,
                               uint32_t *out_accepted_counts,
                               uint32_t *out_eff_draft_lens,
                               uint64_t *out_logits_fnv64,
                               double *out_chosen_logprobs,
                               int32_t *out_top_counts,
                               int32_t *out_top_ids,
                               double *out_top_logprobs) {
    if (!wave || wave->count == 0u) return 0;
    return spec_batch_verify_core(
        eng, bc,
        wave->seqs, wave->cur_positions, wave->cur_tokens,
        wave->draft_tokens, wave->draft_lens,
        wave->count, wave->max_w, wave->masks,
        wave->coexecs, wave->has_coexec,
        deterministic_gemm, collect_logits_hash,
        out_accepted_tokens, out_accepted_counts, out_eff_draft_lens, out_logits_fnv64,
        out_chosen_logprobs, out_top_counts, out_top_ids, out_top_logprobs);
}
