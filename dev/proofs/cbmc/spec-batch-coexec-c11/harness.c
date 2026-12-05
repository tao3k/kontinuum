/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --pointer-check
 * CBMC_MUTANTS: MUTANT_STALE_NULL_DRAFTS MUTANT_DFA_NULL_MASK_FALLBACK MUTANT_DROP_OOM_COEXEC MUTANT_SKIP_TMP_MASK_CLEANUP
 *
 * CBMC Harness #20: Bit-accurate C11 verification of `csrc/core/spec_batch.c`
 * coalesced speculative batch staging (`kont_spec_wave_push_coexec`) and
 * Pass 1/2/3 verification (`spec_batch_verify_core`) invariants (ADR-0046):
 *   1. NULL-drafts sanitization: `drafts == NULL` MUST clamp `draft_len = 0`
 *      so reused wave buffers never speculate on stale cross-request tokens.
 *   2. Fail-closed active Byte-DFA mask lookup: NULL `dfa_bs` at root MUST
 *      fail closed (never silently fall back to unconstrained `base_m`).
 *   3. Fail-closed Audit0ULP OOM on `hist_buf` / `bias_buf` staging: OOM MUST
 *      return `-1` without advancing `wave->count` or dropping penalties.
 *   4. Bounded row packing (`total_rows <= max_batch`, `reserved_for_rest`),
 *      64-bit overflow-free `keep_blks`, and zero-leak cleanup of `scratches`
 *      and `tmp_masks` across both success and `goto fail` paths.
 *
 * Negative-control mutants (every one MUST fail CBMC):
 *   -DMUTANT_STALE_NULL_DRAFTS      : omit `if (!drafts) draft_len = 0u`
 *   -DMUTANT_DFA_NULL_MASK_FALLBACK : allow NULL `dfa_bs` to fall back to `base_m`
 *   -DMUTANT_DROP_OOM_COEXEC        : silently ignore `hist_buf` OOM
 *   -DMUTANT_SKIP_TMP_MASK_CLEANUP  : omit `tmp_masks` cleanup on `goto fail`
 */

#include <assert.h>
#include <stdint.h>
#include <stddef.h>

extern uint32_t nondet_u32(void);
extern int32_t  nondet_s32(void);
extern _Bool    nondet_bool(void);
extern void __CPROVER_assume(_Bool cond);

#define MAX_REQS  3u
#define MAX_W     3u
#define MAX_TMPS  (MAX_REQS * (MAX_W + 1u))

typedef struct {
    uint32_t max_reqs;
    uint32_t max_w;
    uint32_t count;
    uint32_t cur_positions[MAX_REQS];
    uint32_t draft_lens[MAX_REQS];
    int32_t  draft_tokens[MAX_REQS * MAX_W];
    _Bool    has_hist[MAX_REQS];
    _Bool    hist_alloc_ok;
} model_wave_t;

static int32_t wave_push_coexec(model_wave_t *w,
                                uint32_t cur_pos,
                                const int32_t *drafts,
                                uint32_t draft_len,
                                _Bool want_hist,
                                _Bool hist_malloc_succeeds) {
    if (!w || w->count >= w->max_reqs) return -1;
    uint32_t idx = w->count;
#ifndef MUTANT_STALE_NULL_DRAFTS
    if (!drafts) draft_len = 0u;
#endif
    if (draft_len > w->max_w) draft_len = w->max_w;
    w->cur_positions[idx] = cur_pos;
    w->draft_lens[idx]    = draft_len;
    if (draft_len > 0u && drafts) {
        for (uint32_t j = 0u; j < draft_len; ++j) {
            w->draft_tokens[idx * w->max_w + j] = drafts[j];
        }
    }
    w->has_hist[idx] = 0;
    if (want_hist) {
        if (!w->hist_alloc_ok) {
            w->hist_alloc_ok = hist_malloc_succeeds;
        }
        if (!w->hist_alloc_ok) {
#ifndef MUTANT_DROP_OOM_COEXEC
            return -1;
#endif
        } else {
            w->has_hist[idx] = 1;
        }
    }
    w->count = idx + 1u;
    return (int32_t)idx;
}

/* Models Pass 1/2/3 of `spec_batch_verify_core` (csrc/core/spec_batch.c). */
static int32_t verify_core_model(const model_wave_t *w,
                                 uint32_t max_batch,
                                 uint32_t max_seq_len,
                                 uint32_t tpb,
                                 const _Bool *dfa_active,
                                 const _Bool *dfa_mask_ok,
                                 const _Bool *root_unsat,
                                 const _Bool *has_base_mask,
                                 int32_t *out_live_scratches,
                                 int32_t *out_live_tmp_masks,
                                 uint32_t *out_total_rows,
                                 _Bool *out_dfa_enforced) {
    uint32_t num_reqs = w->count;
    if (num_reqs == 0u || num_reqs > MAX_REQS || tpb == 0u) return -1;

    uint32_t eff_w[MAX_REQS] = {0};
    _Bool    req_unsat[MAX_REQS] = {0};
    _Bool    scratch_live[MAX_REQS] = {0};
    int32_t  live_scratches = 0;
    int32_t  live_tmp_masks = 0;
    uint32_t total_rows = 0u;

    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (w->cur_positions[r] >= max_seq_len) goto fail;

        _Bool enforced = !dfa_active[r];
        if (dfa_active[r]) {
            if (!dfa_mask_ok[r]) {
#ifndef MUTANT_DFA_NULL_MASK_FALLBACK
                goto fail;
#endif
            } else {
                enforced = 1;
                if (has_base_mask[r]) {
                    assert((uint32_t)live_tmp_masks < MAX_TMPS);
                    live_tmp_masks++;
                }
            }
        }
        out_dfa_enforced[r] = enforced;

        if (root_unsat[r]) {
            req_unsat[r] = 1;
            eff_w[r] = 0u;
            continue;
        }

        uint32_t reserved_for_rest = num_reqs - 1u - r;
        if (total_rows + 1u + reserved_for_rest > max_batch) goto fail;
        uint32_t avail_w = max_batch - total_rows - 1u - reserved_for_rest;
        uint32_t max_seq_w = max_seq_len - 1u - w->cur_positions[r];
        uint32_t w_r = w->draft_lens[r];
        if (w_r > w->max_w) w_r = w->max_w;
        if (w_r > max_seq_w) w_r = max_seq_w;
        if (w_r > avail_w) w_r = avail_w;

        eff_w[r] = w_r;
        total_rows += 1u + w_r;
    }

    assert(total_rows <= max_batch);

    /* Pass 2: Stage COW scratches. */
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (req_unsat[r]) continue;
        scratch_live[r] = 1;
        live_scratches++;
    }

    /* Pass 3: Commit exact keep_blks with 64-bit safe arithmetic & release scratches. */
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (req_unsat[r]) continue;
        uint32_t accepted = 1u + (eff_w[r] > 0u ? (nondet_u32() % (eff_w[r] + 1u)) : 0u);
        assert(accepted >= 1u && accepted <= 1u + eff_w[r]);
        uint64_t committed = (uint64_t)w->cur_positions[r] + (uint64_t)accepted;
        uint64_t keep_blks = (committed + (uint64_t)tpb - 1ULL) / (uint64_t)tpb;
        assert(keep_blks >= 1ULL);
        assert(keep_blks * (uint64_t)tpb >= committed);
        assert((keep_blks - 1ULL) * (uint64_t)tpb < committed);
        scratch_live[r] = 0;
        live_scratches--;
    }

    live_tmp_masks = 0;
    *out_live_scratches = live_scratches;
    *out_live_tmp_masks = live_tmp_masks;
    *out_total_rows = total_rows;
    return (int32_t)num_reqs;

fail:
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (scratch_live[r]) {
            scratch_live[r] = 0;
            live_scratches--;
        }
    }
#ifndef MUTANT_SKIP_TMP_MASK_CLEANUP
    live_tmp_masks = 0;
#endif
    *out_live_scratches = live_scratches;
    *out_live_tmp_masks = live_tmp_masks;
    *out_total_rows = total_rows;
    return -1;
}

int main(void) {
    /* 1. Stale cross-request draft protection when wave is reset and NULL drafts pushed. */
    model_wave_t w = { .max_reqs = MAX_REQS, .max_w = MAX_W, .count = 0u, .hist_alloc_ok = 0 };
    int32_t prev_drafts[MAX_W] = { 77, 88, 99 };
    assert(wave_push_coexec(&w, 10u, prev_drafts, 3u, 0, 1) == 0);
    /* Reset wave (count=0, draft_tokens intentionally retains stale 77,88,99!). */
    w.count = 0u;

    /* Push request 0 with drafts == NULL and non-zero draft_len: MUST clamp to 0! */
    uint32_t bad_len = nondet_u32();
    __CPROVER_assume(bad_len >= 1u && bad_len <= 8u);
    assert(wave_push_coexec(&w, 5u, NULL, bad_len, 0, 1) == 0);
    assert(w.draft_lens[0] == 0u);

    /* 2. Fail-closed Audit0ULP OOM on hist_buf staging. */
    uint32_t count_before = w.count;
    int32_t oom_rc = wave_push_coexec(&w, 6u, prev_drafts, 2u, 1, 0);
    assert(oom_rc == -1);
    assert(w.count == count_before);

    /* Push valid request 1 with history alloc succeeding. */
    assert(wave_push_coexec(&w, 6u, prev_drafts, 2u, 1, 1) == 1);
    assert(w.has_hist[1] == 1);

    /* 3. Verify Pass 1/2/3 across nondeterministic DFA failure, UNSAT, and batch capacity. */
    uint32_t max_batch = nondet_u32();
    uint32_t max_seq_len = nondet_u32();
    uint32_t tpb = nondet_u32();
    __CPROVER_assume(max_batch >= 1u && max_batch <= 8u);
    __CPROVER_assume(max_seq_len >= 16u && max_seq_len <= 1024u);
    __CPROVER_assume(tpb == 16u || tpb == 32u);

    _Bool dfa_active[MAX_REQS]    = { nondet_bool(), nondet_bool(), 0 };
    _Bool dfa_mask_ok[MAX_REQS]   = { nondet_bool(), nondet_bool(), 1 };
    _Bool root_unsat[MAX_REQS]    = { nondet_bool(), nondet_bool(), 0 };
    _Bool has_base_mask[MAX_REQS] = { 1, 1, 0 };
    _Bool dfa_enforced[MAX_REQS]  = { 0, 0, 0 };
    int32_t live_scratches = -1;
    int32_t live_tmp_masks = -1;
    uint32_t total_rows = 0u;

    int32_t rc = verify_core_model(&w, max_batch, max_seq_len, tpb,
                                   dfa_active, dfa_mask_ok, root_unsat, has_base_mask,
                                   &live_scratches, &live_tmp_masks, &total_rows, dfa_enforced);
    /* Zero resource leaks on BOTH success and fail-closed paths! */
    assert(live_scratches == 0);
    assert(live_tmp_masks == 0);
    if (rc >= 0) {
        assert(total_rows <= max_batch);
        /* Every active Byte-DFA request MUST have been enforced (no silent bypass). */
        for (uint32_t r = 0u; r < w.count; ++r) {
            if (dfa_active[r]) {
                assert(dfa_mask_ok[r] == 1);
                assert(dfa_enforced[r] == 1);
            }
        }
    }
    return 0;
}
