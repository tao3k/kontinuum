/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XX: Coalesced Multi-Actor Cold `T=1 -> T=target` Looped Self-Speculation
 * with 0-ULP Prelude+Core0 Skip (`-41.7%` verify layers: `56L` vs `96L`) and
 * Per-Request Coda-Only Backup + O(1) Sole-Owner Decoupled-SSM Move-Borrow
 * (`csrc/core/spec_frontier_looped_batch.c`, consolidated under ADR-0071 Step 1).
 *
 * Guarantees:
 *   1. ZERO extra `74.8 MiB` decoupled SSM slots for every sole-owner request
 *      (backs up ONLY Coda SSM layers `s in [core_end .. n_layers)`
 *      into zero-retention `mmap` `bc->looped_coda_ssm_buf` and advises it
 *      `MADV_FREE_REUSABLE` immediately after restore before GPU verify exits).
 *   2. Shared/non-sole-owner requests in the same batch transparently fall back
 *      to normal O(1) COW fork + `kont_hybrid_ssm_restore_coda_from_seq`.
 *   3. Fail-closed return codes: `-1` strictly before any in-place SSM mutation
 *      (caller may fall back cleanly), `-2` after any in-place mutation or commit
 *      (caller MUST terminate affected requests with `'oom`, never retry).
 *   4. Ascending in-place compaction of Prelude+Core0 `spec_ssm_ring` rows when
 *      any request halts drafting early on `eos_id` (0-ULP exact rollback).
 */

#include "kont_internal.h"
#include "kont_abi_spec_frontier.h"
#include "looped_depth.h"

#include <stdlib.h>
#include <string.h>

#define KONT_LOOPED_BATCH_MAX_REQS 32u
#define KONT_LOOPED_BATCH_MAX_W    15u

static uint32_t count_prelude_core0_ssm_slots(const kont_model_t *m) {
    const uint32_t total_slots = (m->logical_cache_slots > 0u) ? m->logical_cache_slots : m->n_layers;
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    const uint32_t core_end = m->loop_adapter ? m->loop_adapter->core_end : 0u;
    uint32_t cnt = 0u;
    if (!kinds) return 0u;
    for (uint32_t s = 0u; s < total_slots && s < core_end; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) cnt++;
    }
    return cnt;
}

int32_t kont_engine_looped_self_spec_batch_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                                uint32_t n_reqs, kont_seq_t *const *seqs,
                                                const uint32_t *cur_pos, const int32_t *cur_tok,
                                                const int32_t *max_w, uint32_t draft_passes,
                                                int32_t eos_id, int32_t deterministic_gemm,
                                                uint32_t out_stride, int32_t *out_tokens,
                                                uint32_t *out_counts, uint32_t *out_drafted) {
    if (!eng || !bc || !seqs || !cur_pos || !cur_tok || !max_w || !out_tokens || !out_counts) {
        return -1;
    }
    if (n_reqs == 0u || n_reqs > KONT_LOOPED_BATCH_MAX_REQS) return -1;
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        out_counts[r] = 0u;
        if (out_drafted) out_drafted[r] = 0u;
    }

    const kont_model_t *cm = kont_engine_model(eng);
    if (!cm || !cm->loop_adapter || draft_passes != 1u ||
        draft_passes >= cm->loop_adapter->active_passes ||
        cm->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT ||
        cm->loop_adapter->core_end == 0u || cm->tokens_per_block == 0u ||
        cm->hidden_dim == 0u) {
        return -1;
    }

    uint32_t eff_w[KONT_LOOPED_BATCH_MAX_REQS];
    uint32_t max_off[KONT_LOOPED_BATCH_MAX_REQS];
    uint32_t global_w = 0u;
    uint32_t total_max_rows = 0u;
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        if (!seqs[r] || !seqs[r]->arena || cur_pos[r] >= bc->max_seq_len || max_w[r] <= 0) {
            return -1;
        }
        for (uint32_t p = 0u; p < r; ++p) {
            if (seqs[p] == seqs[r]) return -1;
        }
        uint32_t w = (uint32_t)max_w[r];
        if (w > KONT_LOOPED_BATCH_MAX_W) w = KONT_LOOPED_BATCH_MAX_W;
        if (cur_pos[r] + w >= bc->max_seq_len) {
            w = (bc->max_seq_len > cur_pos[r] + 1u) ? (bc->max_seq_len - 1u - cur_pos[r]) : 0u;
        }
        if (w == 0u) return -1;
        eff_w[r] = w;
        max_off[r] = total_max_rows;
        total_max_rows += (1u + w);
        if (w > global_w) global_w = w;
    }
    if (total_max_rows > bc->max_batch || out_stride < global_w + 1u) return -1;

    kont_model_t *m = (kont_model_t *)cm;
    const uint32_t target_passes = m->loop_adapter->active_passes;
    const uint32_t H = m->hidden_dim;
    const uint32_t tpb = m->tokens_per_block;
    const int decoupled = (m->ssm_decoupled_pool != 0u);

    uint32_t n_sole = 0u;
    int is_sole[KONT_LOOPED_BATCH_MAX_REQS];
    uint32_t coda_slot[KONT_LOOPED_BATCH_MAX_REQS];
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        is_sole[r] = (decoupled && kont_seq_ssm_is_sole_owner(seqs[r])) ? 1 : 0;
        coda_slot[r] = is_sole[r] ? n_sole++ : 0u;
    }

    kont_seq_t *draft_seqs[KONT_LOOPED_BATCH_MAX_REQS];
    int borrowed[KONT_LOOPED_BATCH_MAX_REQS];
    memset(draft_seqs, 0, sizeof(draft_seqs));
    memset(borrowed, 0, sizeof(borrowed));

    float *saved_buf = NULL;
    float *saved_anchor = NULL;
    float *saved_core0 = NULL;
    int backed_up_any = 0;
    int switched = 0;
    int mutated_ssm = 0;
    int any_committed = 0;

    if (!kont_batch_ensure_looped_stage_bufs(bc, m, total_max_rows) ||
        !kont_batch_ensure_spec_ssm_ring(bc, m, total_max_rows)) {
        goto fail;
    }
    saved_buf = (float *)malloc((size_t)2u * (size_t)total_max_rows * (size_t)H * sizeof(float));
    if (!saved_buf) goto fail;
    saved_anchor = saved_buf;
    saved_core0  = saved_buf + (size_t)total_max_rows * (size_t)H;

    for (uint32_t r = 0u; r < n_reqs; ++r) {
        int backed = 0;
        if (is_sole[r]) {
            if (kont_hybrid_ssm_backup_coda_slot_at(m, seqs[r], cur_pos[r], bc, coda_slot[r], n_sole)) {
                backed = 1;
                backed_up_any = 1;
            }
        }
        draft_seqs[r] = kont_seq_fork(seqs[r]);
        if (!draft_seqs[r]) goto fail;
        if (backed) {
            borrowed[r] = kont_seq_take_sole_ssm_slot(draft_seqs[r], seqs[r]) ? 1 : 0;
        }
    }

    if (!kont_model_set_loop_passes(m, draft_passes)) goto fail;
    switched = 1;

    int32_t drafts[KONT_LOOPED_BATCH_MAX_REQS][KONT_LOOPED_BATCH_MAX_W];
    uint32_t dlen[KONT_LOOPED_BATCH_MAX_REQS];
    int32_t prev_tok[KONT_LOOPED_BATCH_MAX_REQS];
    int alive[KONT_LOOPED_BATCH_MAX_REQS];
    int need_bonus[KONT_LOOPED_BATCH_MAX_REQS];
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        dlen[r] = 0u;
        prev_tok[r] = cur_tok[r];
        alive[r] = 1;
        need_bonus[r] = 0;
    }

    /* Phase 1: Coalesced B <= K T=1 draft steps with CAPTURE_CORE0 (lstage=1). */
    for (uint32_t step = 0u; step < global_w; ++step) {
        uint32_t slot_to_req[KONT_LOOPED_BATCH_MAX_REQS];
        uint32_t n_pushed = 0u;
        kont_batch_reset(bc);
        for (uint32_t r = 0u; r < n_reqs; ++r) {
            if (alive[r] && step < eff_w[r]) {
                if (kont_batch_push(bc, draft_seqs[r], cur_pos[r] + step, prev_tok[r], NULL) < 0) {
                    goto fail;
                }
                slot_to_req[n_pushed++] = r;
            }
        }
        if (n_pushed == 0u) break;
        bc->looped_stage_mode = 1u; /* CAPTURE_CORE0 */
        mutated_ssm = 1;
        int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
        bc->looped_stage_mode = 0u;
        if (ran != (int32_t)n_pushed) goto fail;

        for (uint32_t sl = 0u; sl < n_pushed; ++sl) {
            uint32_t r = slot_to_req[sl];
            uint32_t r_idx = max_off[r] + step;
            memcpy(saved_anchor + (size_t)r_idx * H,
                   bc->looped_anchor_buf + (size_t)sl * H, (size_t)H * sizeof(float));
            memcpy(saved_core0 + (size_t)r_idx * H,
                   bc->looped_core0_buf + (size_t)sl * H, (size_t)H * sizeof(float));
            int32_t dt = kont_batch_result_token(bc, sl);
            if (dt < 0) goto fail;
            if (eos_id >= 0 && dt == eos_id) {
                /* Row `step` is already the terminal bonus row for `r`; no ring snapshot needed. */
                alive[r] = 0;
                need_bonus[r] = 0;
            } else {
                if (!kont_hybrid_ssm_capture_prelude_core0_row(
                        m, draft_seqs[r], (cur_pos[r] + step) / tpb, bc, r_idx)) {
                    goto fail;
                }
                drafts[r][dlen[r]++] = dt;
                prev_tok[r] = dt;
                if (dlen[r] == eff_w[r]) {
                    alive[r] = 0;
                    need_bonus[r] = 1;
                }
            }
        }
    }

    /* Phase 1.5: ONE batched CAPTURE_CORE0_ONLY (lstage=3, 40L, no logits) for bonus rows. */
    {
        uint32_t slot_to_req[KONT_LOOPED_BATCH_MAX_REQS];
        uint32_t n_bonus = 0u;
        kont_batch_reset(bc);
        for (uint32_t r = 0u; r < n_reqs; ++r) {
            if (need_bonus[r] && dlen[r] > 0u) {
                if (kont_batch_push(bc, draft_seqs[r], cur_pos[r] + dlen[r],
                                    drafts[r][dlen[r] - 1u], NULL) < 0) {
                    goto fail;
                }
                slot_to_req[n_bonus++] = r;
            }
        }
        if (n_bonus > 0u) {
            bc->looped_stage_mode = 3u; /* CAPTURE_CORE0_ONLY */
            mutated_ssm = 1;
            int32_t bran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 0);
            bc->looped_stage_mode = 0u;
            if (bran != (int32_t)n_bonus) goto fail;
            for (uint32_t sl = 0u; sl < n_bonus; ++sl) {
                uint32_t r = slot_to_req[sl];
                uint32_t r_idx = max_off[r] + dlen[r];
                memcpy(saved_anchor + (size_t)r_idx * H,
                       bc->looped_anchor_buf + (size_t)sl * H, (size_t)H * sizeof(float));
                memcpy(saved_core0 + (size_t)r_idx * H,
                       bc->looped_core0_buf + (size_t)sl * H, (size_t)H * sizeof(float));
                /* Bonus tail row `dlen[r]` is never rewound (live SSM slot kept on 100% accept). */
            }
        }
    }

    if (!kont_model_set_loop_passes(m, target_passes)) goto fail;
    switched = 0;

    /* Restore ONLY Coda SSM slots, then immediately advise mmap backup pages reusable. */
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        int rok = borrowed[r]
            ? kont_hybrid_ssm_restore_coda_slot_at(m, draft_seqs[r], cur_pos[r], bc, coda_slot[r])
            : kont_hybrid_ssm_restore_coda_from_seq(m, draft_seqs[r], seqs[r], cur_pos[r]);
        if (!rok) goto fail;
    }
    if (backed_up_any) {
        (void)kont_batch_advise_looped_coda_idle(bc);
        backed_up_any = 0;
    }

    /* Pack contiguous causal chains & compact Prelude+Core0 ring rows if any req hit EOS early. */
    uint32_t packed_off[KONT_LOOPED_BATCH_MAX_REQS];
    uint32_t total_b = 0u;
    const size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    const size_t row_b = (size_t)m->ssm_n_layers * ssm_layer_b;
    const size_t pre_bytes = (size_t)count_prelude_core0_ssm_slots(m) * ssm_layer_b;

    kont_batch_reset(bc);
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        uint32_t rows_r = 1u + dlen[r];
        packed_off[r] = total_b;
        if (packed_off[r] < max_off[r] && dlen[r] > 0u && pre_bytes > 0u && bc->spec_ssm_ring) {
            for (uint32_t i = 0u; i < dlen[r]; ++i) {
                memmove(bc->spec_ssm_ring + (size_t)(packed_off[r] + i) * row_b,
                        bc->spec_ssm_ring + (size_t)(max_off[r] + i) * row_b,
                        pre_bytes);
            }
        }
        memcpy(bc->looped_anchor_buf + (size_t)packed_off[r] * H,
               saved_anchor + (size_t)max_off[r] * H,
               (size_t)rows_r * H * sizeof(float));
        memcpy(bc->looped_core0_buf + (size_t)packed_off[r] * H,
               saved_core0 + (size_t)max_off[r] * H,
               (size_t)rows_r * H * sizeof(float));
        if (kont_batch_push(bc, draft_seqs[r], cur_pos[r], cur_tok[r], NULL) < 0) goto fail;
        for (uint32_t i = 0u; i < dlen[r]; ++i) {
            if (kont_batch_push(bc, draft_seqs[r], cur_pos[r] + 1u + i, drafts[r][i], NULL) < 0) {
                goto fail;
            }
        }
        total_b += rows_r;
    }

    /* Phase 2: ONE coalesced RESUME_CORE1 pass (lstage=2, 56L vs 96L = -41.7% compute!). */
    bc->looped_stage_mode = 2u;
    bc->spec_ssm_capture  = decoupled ? 2 : 1;
    int32_t vran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
    bc->looped_stage_mode = 0u;
    bc->spec_ssm_capture  = 0;
    if (vran != (int32_t)total_b) goto fail;

    /* Phase 3: Exact greedy verification, Hybrid-SSM spec_ring rewind & O(1) commit. */
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        uint32_t dl = dlen[r];
        uint32_t rows_r = dl + 1u;
        uint32_t accepted = 0u;
        int32_t *dst_tok = out_tokens + (size_t)r * (size_t)out_stride;
        for (uint32_t i = 0u; i <= dl; ++i) {
            int32_t y_i = kont_batch_result_token(bc, packed_off[r] + i);
            dst_tok[accepted++] = y_i;
            if (i == dl || y_i != drafts[r][i]) break;
        }
        out_counts[r] = accepted;
        if (out_drafted) out_drafted[r] = dl;

        uint32_t keep_blks = (cur_pos[r] + accepted + tpb - 1u) / tpb;
        if (keep_blks > draft_seqs[r]->num_blocks) keep_blks = draft_seqs[r]->num_blocks;
        if (accepted >= 1u && accepted < rows_r) {
            uint32_t win_blk = (cur_pos[r] + accepted - 1u) / tpb;
            if (!kont_hybrid_ssm_commit_spec_row(m, draft_seqs[r], win_blk, bc,
                                                 packed_off[r] + accepted - 1u)) {
                goto fail;
            }
        }
        if (!kont_spec_frontier_adopt_fork(seqs[r], draft_seqs[r], keep_blks, borrowed[r])) goto fail;
        borrowed[r] = 0;
        any_committed = 1;
        kont_seq_release_all(draft_seqs[r]);
        draft_seqs[r] = NULL;
    }

    free(saved_buf);
    (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
    return (int32_t)total_b;

fail:
    bc->looped_stage_mode = 0u;
    bc->spec_ssm_capture  = 0;
    free(saved_buf);
    if (switched) (void)kont_model_set_loop_passes(m, target_passes);
    int any_borrowed_mutated = 0;
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        if (borrowed[r]) {
            if (!mutated_ssm && draft_seqs[r]) {
                (void)kont_seq_restore_ssm_slot(seqs[r], draft_seqs[r]);
            } else if (mutated_ssm) {
                any_borrowed_mutated = 1;
            }
        }
        if (draft_seqs[r]) {
            kont_seq_release_all(draft_seqs[r]);
            draft_seqs[r] = NULL;
        }
    }
    if (backed_up_any) (void)kont_batch_advise_looped_coda_idle(bc);
    (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
    return (any_borrowed_mutated || any_committed) ? -2 : -1;
}

int32_t kont_engine_looped_self_spec_batch_from_bc(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                                   const int32_t *max_w, uint32_t draft_passes,
                                                   int32_t eos_id, int32_t deterministic_gemm,
                                                   uint32_t out_stride, int32_t *out_tokens,
                                                   uint32_t *out_counts, uint32_t *out_drafted) {
    if (!eng || !bc || bc->cur_batch == 0u || bc->cur_batch > KONT_LOOPED_BATCH_MAX_REQS) {
        return -1;
    }
    const uint32_t n = bc->cur_batch;
    kont_seq_t *seqs[KONT_LOOPED_BATCH_MAX_REQS];
    uint32_t cur_pos[KONT_LOOPED_BATCH_MAX_REQS];
    int32_t cur_tok[KONT_LOOPED_BATCH_MAX_REQS];
    for (uint32_t r = 0u; r < n; ++r) {
        seqs[r]    = bc->seqs[r];
        cur_pos[r] = bc->positions[r];
        cur_tok[r] = bc->in_tokens[r];
    }
    return kont_engine_looped_self_spec_batch_step(
        eng, bc, n, seqs, cur_pos, cur_tok, max_w, draft_passes, eos_id,
        deterministic_gemm, out_stride, out_tokens, out_counts, out_drafted);
}

/* =========================================================================
 * ADR-0071 Step 2 (Stage XXI-2): Coalesced Mixed-Depth T=1 <-> T=target Wave
 *   - Lean 4: `Step2DraftProviderMixedDepthMoe.lean` (Thms 3, 4, 5, 6)
 *   - Quint + Apalache: `step2-draft-provider-mixed-depth-moe` (NoError, 8 mutants)
 * ========================================================================= */
int32_t kont_engine_mixed_depth_batch_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                           uint32_t n_reqs, kont_seq_t *const *seqs,
                                           const uint32_t *cur_pos, const int32_t *cur_tok,
                                           const uint32_t *pinned_target_passes,
                                           uint32_t default_target_passes,
                                           float margin_thresh, float prob_thresh,
                                           int32_t deterministic_gemm,
                                           int32_t *out_tokens,
                                           uint32_t *out_used_passes,
                                           float *out_margins) {
    if (!eng || !bc || !seqs || !cur_pos || !cur_tok || !out_tokens) return -1;
    if (n_reqs == 0u || n_reqs > KONT_LOOPED_BATCH_MAX_REQS || n_reqs > bc->max_batch) return -1;
    const kont_model_t *cm = kont_engine_model(eng);
    if (!cm || !cm->loop_adapter || cm->hidden_dim == 0u || cm->tokens_per_block == 0u) return -1;

    kont_model_t *m = (kont_model_t *)cm;
    const uint32_t orig_passes = m->loop_adapter->active_passes;
    const uint32_t target_p = (default_target_passes > 1u) ? default_target_passes : orig_passes;
    if (target_p <= 1u || target_p > m->loop_adapter->alloc_passes) return -1;

    for (uint32_t r = 0u; r < n_reqs; ++r) {
        if (!seqs[r] || !seqs[r]->arena || cur_pos[r] >= bc->max_seq_len) return -1;
        for (uint32_t p = 0u; p < r; ++p) {
            if (seqs[p] == seqs[r]) return -1;
        }
        out_tokens[r] = -1;
        if (out_used_passes) out_used_passes[r] = 0u;
        if (out_margins)     out_margins[r]     = 0.0f;
    }

    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    const int use_skip = (is_ssm && m->loop_adapter->core_end > 0u);
    const uint32_t H = m->hidden_dim;
    int backed_up = 0;
    int switched  = 0;
    int mutated   = 0;
    float *saved_anchor = NULL;
    float *saved_core0  = NULL;
    kont_seq_t *pre_forks[KONT_LOOPED_BATCH_MAX_REQS];
    memset(pre_forks, 0, sizeof(pre_forks));

    if (use_skip) {
        if (!kont_batch_ensure_looped_stage_bufs(bc, m, n_reqs)) goto fail;
        for (uint32_t r = 0u; r < n_reqs; ++r) {
            if (!kont_hybrid_ssm_backup_coda_slot_at(m, seqs[r], cur_pos[r], bc, r, n_reqs)) {
                goto fail;
            }
            backed_up = 1;
        }
        saved_anchor = (float *)malloc((size_t)2u * (size_t)n_reqs * (size_t)H * sizeof(float));
        if (!saved_anchor) goto fail;
        saved_core0 = saved_anchor + (size_t)n_reqs * (size_t)H;
    } else {
        for (uint32_t r = 0u; r < n_reqs; ++r) {
            pre_forks[r] = kont_seq_fork(seqs[r]);
            if (!pre_forks[r]) goto fail;
        }
    }

    if (!kont_model_set_loop_passes(m, 1u)) goto fail;
    switched = 1;

    kont_batch_reset(bc);
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        if (kont_batch_push(bc, seqs[r], cur_pos[r], cur_tok[r], NULL) < 0) goto fail;
    }
    bc->looped_stage_mode = use_skip ? 1u : 0u;
    mutated = 1;
    int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 3);
    bc->looped_stage_mode = 0u;
    if (ran != (int32_t)n_reqs) goto fail;

    uint32_t hard_idx[KONT_LOOPED_BATCH_MAX_REQS];
    uint32_t n_hard = 0u;
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        int32_t top1 = kont_batch_result_token(bc, r);
        if (top1 < 0) goto fail;
        float p1 = 1.0f, margin = 64.0f, ent = 0.0f;
        (void)kont_engine_row_confidence_f32(eng, r, NULL, &p1, &margin, &ent);
        out_tokens[r] = top1;
        if (out_margins) out_margins[r] = margin;
        uint32_t pin = pinned_target_passes ? pinned_target_passes[r] : 0u;
        int is_hard = 0;
        if (pin == 1u) {
            is_hard = 0;
        } else if (pin > 1u) {
            is_hard = 1;
        } else {
            is_hard = ((margin_thresh > 0.0f && margin < margin_thresh) ||
                       (prob_thresh > 0.0f && p1 < prob_thresh)) ? 1 : 0;
        }
        if (is_hard) {
            if (use_skip) {
                memcpy(saved_anchor + (size_t)n_hard * H,
                       bc->looped_anchor_buf + (size_t)r * H, (size_t)H * sizeof(float));
                memcpy(saved_core0 + (size_t)n_hard * H,
                       bc->looped_core0_buf + (size_t)r * H, (size_t)H * sizeof(float));
            }
            hard_idx[n_hard++] = r;
        } else {
            if (out_used_passes) out_used_passes[r] = 1u;
            if (pre_forks[r]) { kont_seq_release_all(pre_forks[r]); pre_forks[r] = NULL; }
        }
    }

    if (n_hard == 0u) {
        /* All requests satisfied confidence at T=1 -> skip T=target entirely (-33.3% layers)! */
        if (backed_up) { (void)kont_batch_advise_looped_coda_idle(bc); backed_up = 0; }
        free(saved_anchor);
        (void)kont_model_set_loop_passes(m, orig_passes);
        return (int32_t)n_reqs;
    }

    /* Restore pre-step Coda SSM STRICTLY for hard rows; leave easy rows at post-T1 state. */
    if (use_skip) {
        for (uint32_t hi = 0u; hi < n_hard; ++hi) {
            uint32_t r = hard_idx[hi];
            if (!kont_hybrid_ssm_restore_coda_slot_at(m, seqs[r], cur_pos[r], bc, r)) goto fail;
        }
        (void)kont_batch_advise_looped_coda_idle(bc);
        backed_up = 0;
        memcpy(bc->looped_anchor_buf, saved_anchor, (size_t)n_hard * (size_t)H * sizeof(float));
        memcpy(bc->looped_core0_buf,  saved_core0,  (size_t)n_hard * (size_t)H * sizeof(float));
    }

    if (!kont_model_set_loop_passes(m, target_p)) goto fail;
    kont_batch_reset(bc);
    for (uint32_t hi = 0u; hi < n_hard; ++hi) {
        uint32_t r = hard_idx[hi];
        kont_seq_t *target_seq = use_skip ? seqs[r] : pre_forks[r];
        if (kont_batch_push(bc, target_seq, cur_pos[r], cur_tok[r], NULL) < 0) goto fail;
    }
    bc->looped_stage_mode = use_skip ? 2u : 0u; /* RESUME_CORE1 (-41.7% compute) */
    int32_t hran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
    bc->looped_stage_mode = 0u;
    if (hran != (int32_t)n_hard) goto fail;

    for (uint32_t hi = 0u; hi < n_hard; ++hi) {
        uint32_t r = hard_idx[hi];
        int32_t htok = kont_batch_result_token(bc, hi);
        if (htok < 0) goto fail;
        if (!use_skip && pre_forks[r]) {
            if (!kont_seq_adopt(seqs[r], pre_forks[r])) goto fail;
            pre_forks[r] = NULL;
        }
        out_tokens[r] = htok;
        if (out_used_passes) out_used_passes[r] = target_p;
    }

    free(saved_anchor);
    (void)kont_model_set_loop_passes(m, orig_passes);
    return (int32_t)n_reqs;

fail:
    bc->looped_stage_mode = 0u;
    if (backed_up) (void)kont_batch_advise_looped_coda_idle(bc);
    free(saved_anchor);
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        if (pre_forks[r]) { kont_seq_release_all(pre_forks[r]); pre_forks[r] = NULL; }
    }
    if (switched) (void)kont_model_set_loop_passes(m, orig_passes);
    return mutated ? -2 : -1;
}

int32_t kont_engine_mixed_depth_batch_from_bc(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                              const uint32_t *pinned_target_passes,
                                              uint32_t default_target_passes,
                                              float margin_thresh, float prob_thresh,
                                              int32_t deterministic_gemm,
                                              int32_t *out_tokens,
                                              uint32_t *out_used_passes,
                                              float *out_margins) {
    if (!eng || !bc || bc->cur_batch == 0u || bc->cur_batch > KONT_LOOPED_BATCH_MAX_REQS) {
        return -1;
    }
    const uint32_t n = bc->cur_batch;
    kont_seq_t *seqs[KONT_LOOPED_BATCH_MAX_REQS];
    uint32_t cur_pos[KONT_LOOPED_BATCH_MAX_REQS];
    int32_t cur_tok[KONT_LOOPED_BATCH_MAX_REQS];
    for (uint32_t r = 0u; r < n; ++r) {
        seqs[r]    = bc->seqs[r];
        cur_pos[r] = bc->positions[r];
        cur_tok[r] = bc->in_tokens[r];
    }
    return kont_engine_mixed_depth_batch_step(
        eng, bc, n, seqs, cur_pos, cur_tok, pinned_target_passes,
        default_target_passes, margin_thresh, prob_thresh,
        deterministic_gemm, out_tokens, out_used_passes, out_margins);
}
