/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0071 Step 1 (Stage XXI-1): Unified Coalesced Multi-Request SpecFrontier
 * Co-Execution Adapter (`csrc/core/spec_frontier_wave.c`, replacing legacy
 * `csrc/core/spec_batch.c`).
 *
 * Delegates all COW prefix adoption, Stride-S sparse Hybrid-SSM commit,
 * coalesced 0-ULP mismatch replay, fail-closed `-1/-2` custody, and
 * unconditional post-commit ring idle advise to `csrc/core/spec_frontier.c`.
 */

#include "kont_internal.h"
#include "kont_abi_spec_frontier.h"
#include "kont_spec_policy.h"
#include "kont_dfa.h"
#include "kont_sampler.h"
#include "kont_hotpath_kernels.h"

#include <stdlib.h>
#include <string.h>

#define KONT_MAX_COALESCED_SPEC_REQS KONT_SPEC_ALLOC_MAX_REQS
#define KONT_SPEC_WAVE_MAX_W         KONT_SPEC_ALLOC_MAX_W
#define KONT_SPEC_TMP_MASK_CAP       KONT_SPEC_ALLOC_TMP_MASKS
#define KONT_SPEC_HIST_CAP           KONT_SPEC_ALLOC_HIST_CAP

static inline int bitset_allows_tok(const kont_bitset_t *bs, int32_t tid) {
    if (!bs) return 1;
    if (tid < 0 || (uint32_t)tid >= bs->vocab_size) return 0;
    uint32_t w = (uint32_t)tid >> 6u;
    return (w < bs->n_words) ? (int)((bs->words[w] >> ((uint32_t)tid & 63u)) & 1ULL) : 0;
}

struct kont_spec_wave {
    uint32_t max_reqs, max_w, count;
    kont_seq_t **seqs;
    uint32_t *cur_positions, *draft_lens;
    int32_t *cur_tokens, *draft_tokens, *hist_buf, *bias_id_buf;
    double *bias_val_buf;
    const kont_bitset_t **masks;
    kont_spec_coexec_t *coexecs;
    uint8_t *has_coexec;
    kont_bitset_t **slab_masks;
    uint32_t slab_cap, slab_vocab;
};

static kont_bitset_t *wave_acquire_tmp_mask(kont_spec_wave_t *owner,
                                            kont_bitset_t **tmp_masks,
                                            uint32_t *n_tmp_masks,
                                            uint32_t *slab_used,
                                            uint32_t vocab_size) {
    if (owner) {
        if (!kont_wave_bitset_slab_can_alloc(*slab_used, KONT_SPEC_TMP_MASK_CAP)) return NULL;
        if (owner->slab_vocab != vocab_size) {
            for (uint32_t i = 0u; i < owner->slab_cap; ++i) kont_bitset_destroy(owner->slab_masks[i]);
            free(owner->slab_masks);
            owner->slab_masks = NULL;
            owner->slab_cap = 0u;
            owner->slab_vocab = vocab_size;
        }
        if (!owner->slab_masks) {
            owner->slab_masks = (kont_bitset_t **)calloc(KONT_SPEC_TMP_MASK_CAP, sizeof(kont_bitset_t *));
            if (!owner->slab_masks) return NULL;
            owner->slab_cap = KONT_SPEC_TMP_MASK_CAP;
        }
        uint32_t slot = *slab_used;
        if (!owner->slab_masks[slot]) {
            owner->slab_masks[slot] = kont_bitset_create(vocab_size);
            if (!owner->slab_masks[slot]) return NULL;
        }
        *slab_used = slot + 1u;
        return owner->slab_masks[slot];
    }
    if (!kont_wave_bitset_slab_can_alloc(*n_tmp_masks, KONT_SPEC_TMP_MASK_CAP)) return NULL;
    kont_bitset_t *bs = kont_bitset_create(vocab_size);
    if (!bs) return NULL;
    tmp_masks[(*n_tmp_masks)++] = bs;
    return bs;
}

typedef struct {
    kont_engine_t            *eng;
    kont_batch_ctx_t         *bc;
    const int32_t            *draft_tokens;
    uint32_t                  draft_stride;
    uint32_t                  out_stride;
    const kont_spec_coexec_t *coexecs;
    const uint8_t            *has_coexec;
    int32_t                   collect_logits_hash;
    const uint8_t            *req_unsat;
    const uint32_t           *eff_w;
    const uint32_t           *row_off;
    const kont_bitset_t     *(*row_masks)[KONT_SPEC_WAVE_MAX_W + 1u];
    int32_t                  *out_accepted_tokens;
    uint32_t                 *out_accepted_counts;
    uint64_t                 *out_logits_fnv64;
    double                   *out_chosen_logprobs;
    int32_t                  *out_top_counts;
    int32_t                  *out_top_ids;
    double                   *out_top_logprobs;
    uint32_t                 *accepted_arr;
} wave_pass3_ctx_t;

static void wave_pass3_sample_range(const wave_pass3_ctx_t *p, uint32_t r_lo, uint32_t r_hi) {
    for (uint32_t r = r_lo; r < r_hi; ++r) {
        int32_t *dst_toks = p->out_accepted_tokens + (size_t)r * p->out_stride;
        if (p->req_unsat[r]) {
            dst_toks[0] = -1;
            p->out_accepted_counts[r] = 1u;
            p->accepted_arr[r] = 0u;
            continue;
        }
        const kont_spec_coexec_t *cx = (p->coexecs && p->has_coexec && p->has_coexec[r]) ? &p->coexecs[r] : NULL;
        const int32_t *dr = p->draft_tokens ? (p->draft_tokens + (size_t)r * p->draft_stride) : NULL;
        uint64_t *dst_h = (p->collect_logits_hash && p->out_logits_fnv64)
            ? (p->out_logits_fnv64 + (size_t)r * p->out_stride) : NULL;
        const int use_samp = (cx && cx->use_host_sampler != 0);
        const int want_lp = (use_samp && cx->want_logprobs != 0);
        const int32_t eos_id = cx ? cx->eos_id : -1;
        const int use_hist = (use_samp && (cx->repetition_penalty > 1.0 ||
                              cx->presence_penalty != 0.0 || cx->frequency_penalty != 0.0));
        int32_t step_hist[KONT_SPEC_WAVE_MAX_W + KONT_SPEC_HIST_CAP];
        const uint32_t hist_base_off = p->eff_w[r];
        uint32_t base_hlen = 0u;
        if (use_hist && cx->hist_ids && cx->hist_len > 0u) {
            base_hlen = (cx->hist_len < KONT_SPEC_HIST_CAP) ? cx->hist_len : KONT_SPEC_HIST_CAP;
            memcpy(step_hist + hist_base_off, cx->hist_ids, (size_t)base_hlen * sizeof(int32_t));
        }
        uint32_t accepted = 0u;
        for (uint32_t i = 0u; i <= p->eff_w[r]; ++i) {
            uint32_t row = p->row_off[r] + i;
            size_t slot_flat = (size_t)r * p->out_stride + accepted;
            int32_t y_i = -1;
            if (use_samp) {
                const int32_t *hptr = NULL; uint32_t hlen = 0u;
                if (use_hist) {
                    uint32_t soff = kont_wave_step_hist_start(hist_base_off, i);
                    if (i > 0u) step_hist[soff] = dst_toks[i - 1u];
                    hptr = step_hist + soff;
                    hlen = kont_wave_step_hist_len(i, base_hlen, KONT_SPEC_HIST_CAP);
                }
                kont_sampler_cfg_t scfg;
                memset(&scfg, 0, sizeof(scfg));
                scfg.temperature = cx->temperature; scfg.top_p = cx->top_p; scfg.min_p = cx->min_p;
                scfg.top_k = cx->top_k; scfg.repetition_penalty = cx->repetition_penalty;
                scfg.presence_penalty = cx->presence_penalty; scfg.frequency_penalty = cx->frequency_penalty;
                scfg.seed = cx->seed; scfg.step = cx->base_step + i; scfg.top_n = want_lp ? cx->top_n : 0;
                scfg.bias_ids = cx->bias_ids; scfg.bias_vals = cx->bias_vals; scfg.bias_len = cx->bias_len;
                y_i = kont_engine_sample_batch_row_ex(
                    p->eng, row, p->row_masks[r][i], hptr, hlen, &scfg,
                    (want_lp && p->out_chosen_logprobs) ? &p->out_chosen_logprobs[slot_flat] : NULL,
                    (want_lp && p->out_top_ids) ? (p->out_top_ids + slot_flat * KONT_SAMPLER_MAX_TOP_LOGPROBS) : NULL,
                    (want_lp && p->out_top_logprobs) ? (p->out_top_logprobs + slot_flat * KONT_SAMPLER_MAX_TOP_LOGPROBS) : NULL,
                    (want_lp && p->out_top_counts) ? &p->out_top_counts[slot_flat] : NULL);
            } else {
                y_i = kont_batch_result_token(p->bc, row);
            }
            dst_toks[accepted] = y_i;
            if (dst_h) dst_h[accepted] = kont_engine_batch_logits_fnv64(p->eng, row);
            accepted++;
            if (y_i < 0 || (eos_id >= 0 && y_i == eos_id) || i == p->eff_w[r] || !dr || y_i != dr[i]) break;
        }
        p->accepted_arr[r] = accepted;
    }
}

static void wave_pass3_pool_task(void *arg, uint32_t tid, uint32_t task_lo, uint32_t task_hi) {
    (void)tid;
    wave_pass3_sample_range((const wave_pass3_ctx_t *)arg, task_lo, task_hi);
}

static int32_t spec_frontier_wave_verify_core(kont_spec_wave_t *slab_owner,
                                              kont_engine_t *eng, kont_batch_ctx_t *bc,
                                              kont_seq_t **seqs, const uint32_t *cur_positions,
                                              const int32_t *cur_tokens, const int32_t *draft_tokens,
                                              const uint32_t *draft_lens, uint32_t num_reqs,
                                              uint32_t draft_stride, const kont_bitset_t **masks,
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
        draft_stride == UINT32_MAX) return -1;
    const kont_model_t *m = kont_engine_model(eng);
    if (!m || m->tokens_per_block == 0u) return -1;
    const uint32_t tpb = m->tokens_per_block, V = m->vocab_size;
    const uint32_t out_stride = draft_stride + 1u;
    kont_spec_policy_t sp;
    kont_spec_policy_active(&sp);
    const uint32_t eff_cap = (sp.max_w < KONT_SPEC_WAVE_MAX_W) ? sp.max_w : KONT_SPEC_WAVE_MAX_W;
    const uint32_t row_cap = (draft_stride < eff_cap) ? draft_stride : eff_cap;
    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    const int dec = (m->ssm_decoupled_pool != 0u);

    kont_seq_t *scratches[KONT_MAX_COALESCED_SPEC_REQS];
    uint8_t  borrowed_ssm[KONT_MAX_COALESCED_SPEC_REQS];
    uint32_t eff_w[KONT_MAX_COALESCED_SPEC_REQS];
    uint32_t row_off[KONT_MAX_COALESCED_SPEC_REQS];
    uint32_t ckpt_base[KONT_MAX_COALESCED_SPEC_REQS];
    uint8_t  req_unsat[KONT_MAX_COALESCED_SPEC_REQS];
    const kont_bitset_t *row_masks[KONT_MAX_COALESCED_SPEC_REQS][KONT_SPEC_WAVE_MAX_W + 1u];
    kont_bitset_t *tmp_masks[KONT_SPEC_TMP_MASK_CAP];
    kont_spec_frontier_replay_t replays[KONT_MAX_COALESCED_SPEC_REQS];
    uint32_t n_tmp_masks = 0u, slab_used = 0u, n_replays = 0u;
    int any_committed = 0, any_ssm_drafts = 0;

    memset(scratches, 0, sizeof(scratches));
    memset(borrowed_ssm, 0, sizeof(borrowed_ssm));
    memset(eff_w, 0, sizeof(eff_w));
    memset(row_off, 0, sizeof(row_off));
    memset(ckpt_base, 0, sizeof(ckpt_base));
    memset(req_unsat, 0, sizeof(req_unsat));
    memset(row_masks, 0, sizeof(row_masks));

    int any_dense_logits = (collect_logits_hash != 0);
    uint32_t total_rows = 0u, n_host_samp_reqs = 0u, total_samp_rows = 0u;

    /* Pass 1: Unified 4-state Byte-DFA mask resolution & draft pruning (ADR-0051). */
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

        int32_t cur_s = (cx && cx->dfa) ? cx->dfa_state : -1;
        const kont_bitset_t *m0 = base_m;
        int32_t m0_nonempty = 1;
        if (cx && cx->dfa) {
            if (!cx->tok || cur_s < 0) goto fail;
            kont_bitset_t *dfa_bs = kont_dfa_get_state_mask(cx->dfa, cx->tok, V, cur_s);
            if (!dfa_bs) goto fail;
            if (base_m) {
                kont_bitset_t *inter = wave_acquire_tmp_mask(slab_owner, tmp_masks, &n_tmp_masks, &slab_used, V);
                if (!inter) goto fail;
                m0_nonempty = kont_bitset_intersect_nonempty(inter, dfa_bs, base_m);
                m0 = inter;
            } else {
                m0 = dfa_bs;
                m0_nonempty = kont_bitset_has_any(m0);
            }
        } else if (m0) {
            m0_nonempty = kont_bitset_has_any(m0);
        }
        row_masks[r][0] = m0;
        if (m0 && !m0_nonempty) {
            req_unsat[r] = 1u;
            if (out_eff_draft_lens) out_eff_draft_lens[r] = 0u;
            continue;
        }
        uint32_t reserved = num_reqs - 1u - r;
        if (total_rows + 1u + reserved > bc->max_batch) goto fail;
        uint32_t avail_w = bc->max_batch - total_rows - 1u - reserved;
        if (w > avail_w) w = avail_w;

        uint32_t pruned_w = 0u;
        const int32_t eos_id = cx ? cx->eos_id : -1;
        for (uint32_t j = 0u; j < w; ++j) {
            int32_t dj = dr[j];
            if (dj < 0 || (uint32_t)dj >= V || (eos_id >= 0 && dj == eos_id)) break;
            if (!bitset_allows_tok(row_masks[r][j], dj)) break;
            const kont_bitset_t *mj1 = base_m;
            if (cx && cx->dfa && cx->tok && cur_s >= 0) {
                int32_t next_s = kont_dfa_step_token(cx->dfa, cx->tok, cur_s, dj);
                if (next_s < 0) break;
                kont_bitset_t *dfa_bs = kont_dfa_get_state_mask(cx->dfa, cx->tok, V, next_s);
                if (!dfa_bs) break;
                int32_t mj1_nonempty = 1;
                if (base_m) {
                    kont_bitset_t *inter = wave_acquire_tmp_mask(slab_owner, tmp_masks, &n_tmp_masks, &slab_used, V);
                    if (!inter) goto fail;
                    mj1_nonempty = kont_bitset_intersect_nonempty(inter, dfa_bs, base_m);
                    mj1 = inter;
                } else {
                    mj1 = dfa_bs;
                    mj1_nonempty = kont_bitset_has_any(mj1);
                }
                if (!mj1_nonempty) break;
                cur_s = next_s;
            }
            row_masks[r][j + 1u] = mj1;
            pruned_w = j + 1u;
        }
        eff_w[r] = pruned_w;
        if (out_eff_draft_lens) out_eff_draft_lens[r] = pruned_w;
        row_off[r] = total_rows;
        total_rows += 1u + pruned_w;
        if (cx && cx->use_host_sampler) {
            n_host_samp_reqs++;
            total_samp_rows += 1u + pruned_w;
        }
        if (is_ssm && pruned_w > 0u) any_ssm_drafts = 1;
    }

    /* Pass 2: Stage O(1) COW forks & Profile-Driven Adaptive Stride-S sparse SSM checkpoints
     * (ADR-0072 Lean Thm 9: reads stride_low / stride_high / stride_thresh from `kont_spec_policy_t`). */
    uint32_t max_chain_len = 0u;
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (!req_unsat[r] && (1u + eff_w[r]) > max_chain_len) max_chain_len = 1u + eff_w[r];
    }
    const uint32_t stride = (any_ssm_drafts && dec)
        ? ((max_chain_len > sp.ssm_stride_thresh) ? sp.ssm_stride_high : sp.ssm_stride_low) : 1u;
    const int tail_skip = (any_ssm_drafts && dec) ? 1 : 0;
    uint32_t total_ckpts = 0u;
    kont_batch_reset(bc);
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (req_unsat[r]) continue;
        scratches[r] = kont_seq_fork(seqs[r]);
        if (!scratches[r]) goto fail;
        if (is_ssm && dec && kont_seq_take_sole_ssm_slot(scratches[r], seqs[r])) {
            borrowed_ssm[r] = 1u;
        }
        ckpt_base[r] = total_ckpts;
        if (stride >= 2u) total_ckpts += kont_ssm_chain_n_ckpt(1u + eff_w[r], stride, tail_skip);
        if (kont_batch_push(bc, scratches[r], cur_positions[r], cur_tokens[r], row_masks[r][0]) < 0) goto fail;
        const int32_t *dr = draft_tokens ? (draft_tokens + (size_t)r * draft_stride) : NULL;
        for (uint32_t i = 0u; i < eff_w[r]; ++i) {
            if (kont_batch_push(bc, scratches[r], cur_positions[r] + 1u + i, dr[i], row_masks[r][i + 1u]) < 0) {
                goto fail;
            }
        }
    }

    if (total_rows > 0u) {
        if (any_ssm_drafts) {
            uint32_t need_slots = (stride >= 2u) ? total_ckpts : total_rows;
            if (need_slots > 0u && !kont_batch_ensure_spec_ssm_ring(bc, m, need_slots)) goto fail;
            bc->spec_ssm_capture = (need_slots > 0u)
                ? kont_ssm_pack_capture(tail_skip ? 2 : 1, stride) : 0;
        }
        int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, any_dense_logits ? 3 : 1);
        bc->spec_ssm_capture = 0;
        if (ran != (int32_t)total_rows) goto fail;
    }

    /* Pass 3A: Disjoint parallel multi-request host sampling/verification (ADR-0084). */
    uint32_t accepted_arr[KONT_MAX_COALESCED_SPEC_REQS];
    memset(accepted_arr, 0, sizeof(accepted_arr));
    wave_pass3_ctx_t p3 = {
        eng, bc, draft_tokens, draft_stride, out_stride, coexecs, has_coexec,
        collect_logits_hash, req_unsat, eff_w, row_off, row_masks,
        out_accepted_tokens, out_accepted_counts, out_logits_fnv64,
        out_chosen_logprobs, out_top_counts, out_top_ids, out_top_logprobs,
        accepted_arr
    };
    const uint64_t p3_work_ops = (uint64_t)total_samp_rows * (uint64_t)V;
    if (kont_pass3_should_parallel(n_host_samp_reqs, p3_work_ops, 65536ULL)) {
        kont_cpu_pool_parallel_for_tasks_ex(wave_pass3_pool_task, &p3, num_reqs,
                                            p3_work_ops, 65536ULL, 0u, 0);
    } else {
        wave_pass3_sample_range(&p3, 0u, num_reqs);
    }

    /* Pass 3B: Sequential O(1) COW prefix adoption & sparse anchor SSM replay staging. */
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (req_unsat[r]) continue;
        const int32_t *dr = draft_tokens ? (draft_tokens + (size_t)r * draft_stride) : NULL;
        const uint32_t accepted = accepted_arr[r];

        uint64_t ctoks = (uint64_t)cur_positions[r] + (uint64_t)accepted;
        uint32_t keep_blks = (uint32_t)((ctoks + (uint64_t)tpb - 1ULL) / (uint64_t)tpb);
        kont_spec_frontier_replay_t rep;
        memset(&rep, 0, sizeof(rep));
        if (any_ssm_drafts && eff_w[r] > 0u && accepted >= 1u && accepted < 1u + eff_w[r]) {
            if (!kont_spec_frontier_commit_chain_ssm_sparse(
                    m, scratches[r], cur_positions[r], bc, row_off[r], 1u + eff_w[r],
                    accepted, ckpt_base[r], stride, tail_skip, dr, &rep)) goto fail;
        }
        if (!kont_spec_frontier_adopt_fork(seqs[r], scratches[r], keep_blks, (int)borrowed_ssm[r])) goto fail;
        borrowed_ssm[r] = 0u;
        any_committed = 1;
        kont_seq_release_all(scratches[r]);
        scratches[r] = NULL;
        if (rep.count > 0u) {
            rep.seq = seqs[r];
            replays[n_replays++] = rep;
        }
        out_accepted_counts[r] = accepted;
    }

    if (any_ssm_drafts) (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
    if (n_replays > 0u && !kont_spec_frontier_exec_replay(eng, bc, replays, n_replays, deterministic_gemm)) {
        goto fail;
    }
    for (uint32_t t = 0u; t < n_tmp_masks; ++t) kont_bitset_destroy(tmp_masks[t]);
    return (int32_t)num_reqs;

fail:
    bc->spec_ssm_capture = 0;
    if (any_ssm_drafts) (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (scratches[r]) {
            if (borrowed_ssm[r]) {
                (void)kont_seq_restore_ssm_slot(seqs[r], scratches[r]);
                borrowed_ssm[r] = 0u;
            }
            kont_seq_release_all(scratches[r]); scratches[r] = NULL;
        }
    }
    for (uint32_t t = 0u; t < n_tmp_masks; ++t) kont_bitset_destroy(tmp_masks[t]);
    return any_committed ? -2 : -1;
}

int32_t kont_engine_spec_batch_verify_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                           kont_seq_t **seqs, const uint32_t *cur_positions,
                                           const int32_t *cur_tokens, const int32_t *draft_tokens,
                                           const uint32_t *draft_lens, uint32_t num_reqs,
                                           uint32_t draft_stride, const kont_bitset_t **masks,
                                           int32_t deterministic_gemm, int32_t collect_logits_hash,
                                           int32_t *out_accepted_tokens,
                                           uint32_t *out_accepted_counts,
                                           uint64_t *out_logits_fnv64) {
    return spec_frontier_wave_verify_core(NULL, eng, bc, seqs, cur_positions, cur_tokens, draft_tokens,
        draft_lens, num_reqs, draft_stride, masks, NULL, NULL, deterministic_gemm, collect_logits_hash,
        out_accepted_tokens, out_accepted_counts, NULL, out_logits_fnv64, NULL, NULL, NULL, NULL);
}

kont_spec_wave_t *kont_spec_wave_create(uint32_t max_reqs, uint32_t max_w) {
    if (max_reqs == 0u) max_reqs = 16u;
    if (max_reqs > KONT_MAX_COALESCED_SPEC_REQS) max_reqs = KONT_MAX_COALESCED_SPEC_REQS;
    if (max_w == 0u) max_w = 1u;
    if (max_w > KONT_SPEC_WAVE_MAX_W) max_w = KONT_SPEC_WAVE_MAX_W;
    kont_spec_wave_t *w = (kont_spec_wave_t *)calloc(1, sizeof(*w));
    if (!w) return NULL;
    w->max_reqs = max_reqs; w->max_w = max_w;
    w->seqs = (kont_seq_t **)calloc(max_reqs, sizeof(kont_seq_t *));
    w->cur_positions = (uint32_t *)calloc(max_reqs, sizeof(uint32_t));
    w->cur_tokens = (int32_t *)calloc(max_reqs, sizeof(int32_t));
    w->draft_tokens = (int32_t *)calloc((size_t)max_reqs * max_w, sizeof(int32_t));
    w->draft_lens = (uint32_t *)calloc(max_reqs, sizeof(uint32_t));
    w->masks = (const kont_bitset_t **)calloc(max_reqs, sizeof(const kont_bitset_t *));
    w->coexecs = (kont_spec_coexec_t *)calloc(max_reqs, sizeof(kont_spec_coexec_t));
    w->has_coexec = (uint8_t *)calloc(max_reqs, sizeof(uint8_t));
    if (!w->seqs || !w->cur_positions || !w->cur_tokens || !w->draft_tokens ||
        !w->draft_lens || !w->masks || !w->coexecs || !w->has_coexec) {
        kont_spec_wave_destroy(w);
        return NULL;
    }
    return w;
}

void kont_spec_wave_destroy(kont_spec_wave_t *w) {
    if (!w) return;
    if (w->slab_masks) {
        for (uint32_t i = 0u; i < w->slab_cap; ++i) kont_bitset_destroy(w->slab_masks[i]);
        free(w->slab_masks);
    }
    free(w->seqs); free(w->cur_positions); free(w->cur_tokens); free(w->draft_tokens);
    free(w->draft_lens); free(w->masks); free(w->coexecs); free(w->has_coexec);
    free(w->hist_buf); free(w->bias_id_buf); free(w->bias_val_buf);
    free(w);
}

void kont_spec_wave_reset(kont_spec_wave_t *w) { if (w) w->count = 0u; }

int32_t kont_spec_wave_push_coexec(kont_spec_wave_t *wave, kont_seq_t *seq, uint32_t cur_pos,
                                   int32_t cur_tok, const int32_t *drafts, uint32_t draft_len,
                                   const kont_bitset_t *mask, const kont_spec_coexec_t *coexec) {
    if (!wave || !seq || wave->count >= wave->max_reqs) return -1;
    uint32_t idx = wave->count;
    if (!drafts) draft_len = 0u;
    if (draft_len > wave->max_w) draft_len = wave->max_w;
    wave->seqs[idx] = seq; wave->cur_positions[idx] = cur_pos; wave->cur_tokens[idx] = cur_tok;
    wave->draft_lens[idx] = draft_len; wave->masks[idx] = mask;
    if (draft_len > 0u) {
        memcpy(wave->draft_tokens + (size_t)idx * wave->max_w, drafts, (size_t)draft_len * sizeof(int32_t));
    }
    if (coexec) {
        wave->coexecs[idx] = *coexec;
        wave->coexecs[idx].hist_ids = NULL; wave->coexecs[idx].hist_len = 0u;
        wave->coexecs[idx].bias_ids = NULL; wave->coexecs[idx].bias_vals = NULL; wave->coexecs[idx].bias_len = 0u;
        if (coexec->hist_ids && coexec->hist_len > 0u &&
            (coexec->repetition_penalty > 1.0 || coexec->presence_penalty != 0.0 || coexec->frequency_penalty != 0.0)) {
            if (!wave->hist_buf) wave->hist_buf = (int32_t *)malloc((size_t)wave->max_reqs * KONT_SPEC_HIST_CAP * sizeof(int32_t));
            if (!wave->hist_buf) return -1;
            uint32_t take = (coexec->hist_len < KONT_SPEC_HIST_CAP) ? coexec->hist_len : KONT_SPEC_HIST_CAP;
            int32_t *dst = wave->hist_buf + (size_t)idx * KONT_SPEC_HIST_CAP;
            memcpy(dst, coexec->hist_ids, (size_t)take * sizeof(int32_t));
            wave->coexecs[idx].hist_ids = dst; wave->coexecs[idx].hist_len = take;
        }
        if (coexec->bias_ids && coexec->bias_vals && coexec->bias_len > 0u) {
            if (!wave->bias_id_buf) wave->bias_id_buf = (int32_t *)malloc((size_t)wave->max_reqs * KONT_SAMPLER_MAX_LOGIT_BIAS * sizeof(int32_t));
            if (!wave->bias_val_buf) wave->bias_val_buf = (double *)malloc((size_t)wave->max_reqs * KONT_SAMPLER_MAX_LOGIT_BIAS * sizeof(double));
            if (!wave->bias_id_buf || !wave->bias_val_buf) return -1;
            uint32_t blen = (coexec->bias_len < KONT_SAMPLER_MAX_LOGIT_BIAS) ? coexec->bias_len : KONT_SAMPLER_MAX_LOGIT_BIAS;
            int32_t *bd = wave->bias_id_buf + (size_t)idx * KONT_SAMPLER_MAX_LOGIT_BIAS;
            double  *bv = wave->bias_val_buf + (size_t)idx * KONT_SAMPLER_MAX_LOGIT_BIAS;
            memcpy(bd, coexec->bias_ids, (size_t)blen * sizeof(int32_t));
            memcpy(bv, coexec->bias_vals, (size_t)blen * sizeof(double));
            wave->coexecs[idx].bias_ids = bd; wave->coexecs[idx].bias_vals = bv; wave->coexecs[idx].bias_len = blen;
        }
        wave->has_coexec[idx] = 1u;
    } else {
        wave->has_coexec[idx] = 0u;
    }
    wave->count = idx + 1u;
    return (int32_t)idx;
}

int32_t kont_spec_wave_push(kont_spec_wave_t *w, kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok,
                            const int32_t *drafts, uint32_t draft_len, const kont_bitset_t *mask) {
    return kont_spec_wave_push_coexec(w, seq, cur_pos, cur_tok, drafts, draft_len, mask, NULL);
}

int32_t kont_spec_wave_exec(kont_spec_wave_t *w, kont_engine_t *eng, kont_batch_ctx_t *bc,
                            int32_t deterministic_gemm, int32_t collect_logits_hash,
                            int32_t *out_accepted_tokens, uint32_t *out_accepted_counts,
                            uint64_t *out_logits_fnv64) {
    if (!w || w->count == 0u) return 0;
    return spec_frontier_wave_verify_core(w, eng, bc, w->seqs, w->cur_positions, w->cur_tokens,
        w->draft_tokens, w->draft_lens, w->count, w->max_w, w->masks, w->coexecs, w->has_coexec,
        deterministic_gemm, collect_logits_hash, out_accepted_tokens, out_accepted_counts,
        NULL, out_logits_fnv64, NULL, NULL, NULL, NULL);
}

int32_t kont_spec_wave_exec_ex(kont_spec_wave_t *w, kont_engine_t *eng, kont_batch_ctx_t *bc,
                               int32_t deterministic_gemm, int32_t collect_logits_hash,
                               int32_t *out_accepted_tokens, uint32_t *out_accepted_counts,
                               uint32_t *out_eff_draft_lens, uint64_t *out_logits_fnv64,
                               double *out_chosen_logprobs, int32_t *out_top_counts,
                               int32_t *out_top_ids, double *out_top_logprobs) {
    if (!w || w->count == 0u) return 0;
    return spec_frontier_wave_verify_core(w, eng, bc, w->seqs, w->cur_positions, w->cur_tokens,
        w->draft_tokens, w->draft_lens, w->count, w->max_w, w->masks, w->coexecs, w->has_coexec,
        deterministic_gemm, collect_logits_hash, out_accepted_tokens, out_accepted_counts,
        out_eff_draft_lens, out_logits_fnv64, out_chosen_logprobs, out_top_counts,
        out_top_ids, out_top_logprobs);
}
