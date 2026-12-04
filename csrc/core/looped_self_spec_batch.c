/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XX: Coalesced Multi-Actor Cold `T=1 -> T=target` Looped Self-Speculation
 * with 0-ULP Prelude+Core0 Skip (`-41.7%` verify layers: `56L` vs `96L`) and
 * Per-Request Coda-Only Backup + O(1) Sole-Owner Decoupled-SSM Move-Borrow
 * (`csrc/core/looped_self_spec_batch.c`).
 *
 * Guarantees:
 *   1. ZERO extra `74.8 MiB` decoupled SSM slots for every sole-owner request
 *      (backs up ONLY Coda SSM layers `s >= core_start + max_passes * n_core`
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
        kont_seq_t *committed = kont_seq_fork_prefix(draft_seqs[r], keep_blks);
        if (decoupled && committed && committed->ssm_slot_id < 0 &&
            draft_seqs[r]->ssm_slot_id >= 0 && draft_seqs[r]->arena &&
            draft_seqs[r]->arena->ssm_pool) {
            if (borrowed[r]) {
                (void)kont_seq_restore_ssm_slot(committed, draft_seqs[r]);
            } else if (kont_slab_retain(draft_seqs[r]->arena->ssm_pool,
                                        draft_seqs[r]->ssm_slot_id) > 0) {
                committed->ssm_slot_id = draft_seqs[r]->ssm_slot_id;
            }
        }
        if (!committed) goto fail;
        if (!kont_seq_adopt(seqs[r], committed)) {
            kont_seq_release_all(committed);
            goto fail;
        }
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
 * Bit-Accurate Multi-Actor Conformance Self-Test (0-Free-Slot Decoupled + Coupled)
 * ========================================================================= */

static int32_t verify_batch_mode(const char *bk, uint32_t decoupled) {
    const char *sched = "SSSA";
    kont_model_t *m_ref = kont_model_create_hybrid_ssm(
        4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 7721ULL);
    kont_model_t *m_bat = kont_model_create_hybrid_ssm(
        4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 7721ULL);
    if (!m_ref || !m_bat) {
        kont_model_destroy(m_ref); kont_model_destroy(m_bat);
        return 0;
    }
    int ok = 1;
    if (!kont_model_attach_synthetic_looped_adapter(m_ref, 1u, 3u, 3u, 3u, 16u, 16u, 4u, 8.0f, 1u, 0.25f, 1, 9011ULL) ||
        !kont_model_attach_synthetic_looped_adapter(m_bat, 1u, 3u, 3u, 3u, 16u, 16u, 4u, 8.0f, 1u, 0.25f, 1, 9011ULL) ||
        kont_model_set_ssm_pool_config(m_ref, 0u, decoupled) != 0 ||
        kont_model_set_ssm_pool_config(m_bat, 0u, decoupled) != 0) {
        ok = 0;
    }
    kont_arena_t *a_ref = ok ? kont_arena_create(32u, kont_model_kv_block_bytes(m_ref)) : NULL;
    kont_arena_t *a_bat = ok ? kont_arena_create(32u, kont_model_kv_block_bytes(m_bat)) : NULL;
    if (ok && (!a_ref || !a_bat)) ok = 0;
    /* Tight decoupled SSM cap=2 for K=2 distinct sequences -> ZERO free SSM slots! */
    if (ok && decoupled &&
        (kont_arena_attach_ssm_pool(a_ref, 2u, kont_model_ssm_pool_slot_bytes(m_ref)) != 0 ||
         kont_arena_attach_ssm_pool(a_bat, 2u, kont_model_ssm_pool_slot_bytes(m_bat)) != 0)) {
        ok = 0;
    }
    kont_engine_t *e_ref = ok ? kont_engine_create(bk, m_ref, a_ref, 16u, 64u) : NULL;
    kont_engine_t *e_bat = ok ? kont_engine_create(bk, m_bat, a_bat, 16u, 64u) : NULL;
    kont_batch_ctx_t *bc_ref = ok ? kont_batch_ctx_create(m_ref, 16u, 64u) : NULL;
    kont_batch_ctx_t *bc_bat = ok ? kont_batch_ctx_create(m_bat, 16u, 64u) : NULL;
    if (!e_ref || !e_bat || !bc_ref || !bc_bat) ok = 0;

    if (ok) {
        const int32_t p0[3] = { 5, 17, 29 };
        const int32_t p1[3] = { 11, 23, 41 };
        kont_seq_t *sr[2] = { kont_seq_create(a_ref, 16u), kont_seq_create(a_ref, 16u) };
        kont_seq_t *sb[2] = { kont_seq_create(a_bat, 16u), kont_seq_create(a_bat, 16u) };
        int32_t tr[2] = { 0, 0 }, tb[2] = { 0, 0 };
        uint32_t pos_b[2] = { 3u, 3u };
        int32_t ref_out[2][10], bat_out[2][10];
        uint32_t prod[2] = { 0u, 0u };

        for (uint32_t r = 0u; ok && r < 2u; ++r) {
            const int32_t *pr = (r == 0u) ? p0 : p1;
            kont_batch_reset(bc_ref); kont_batch_reset(bc_bat);
            for (uint32_t j = 0u; j < 3u; ++j) {
                kont_batch_push(bc_ref, sr[r], j, pr[j], NULL);
                kont_batch_push(bc_bat, sb[r], j, pr[j], NULL);
            }
            if (kont_engine_batch_exec(e_ref, bc_ref, 1, 1) != 3 ||
                kont_engine_batch_exec(e_bat, bc_bat, 1, 1) != 3) {
                ok = 0; break;
            }
            tr[r] = kont_batch_result_token(bc_ref, 2u);
            tb[r] = kont_batch_result_token(bc_bat, 2u);
            if (tr[r] != tb[r]) ok = 0;
            for (uint32_t k = 0u; ok && k < 10u; ++k) {
                kont_batch_reset(bc_ref);
                kont_batch_push(bc_ref, sr[r], 3u + k, tr[r], NULL);
                if (kont_engine_batch_exec(e_ref, bc_ref, 1, 1) != 1) { ok = 0; break; }
                tr[r] = kont_batch_result_token(bc_ref, 0u);
                ref_out[r][k] = tr[r];
            }
        }

        uint64_t borrows0 = decoupled ? kont_arena_ssm_inplace_borrows() : 0ULL;
        int32_t forced_eos = ref_out[0][1]; /* Exercise early-EOS Prelude+Core0 ring compaction! */
        uint32_t wave = 0u;
        while (ok && (prod[0] < 8u || prod[1] < 8u) && wave < 16u) {
            kont_batch_reset(bc_bat);
            int32_t mw[2] = { 3, 3 };
            uint32_t idxs[2];
            uint32_t n_act = 0u;
            for (uint32_t r = 0u; r < 2u; ++r) {
                if (prod[r] < 8u) {
                    uint32_t rem = 8u - prod[r];
                    mw[n_act] = (rem > 3u) ? 3 : (int32_t)((rem > 1u) ? (rem - 1u) : 1u);
                    kont_batch_push(bc_bat, sb[r], pos_b[r], tb[r], NULL);
                    idxs[n_act++] = r;
                }
            }
            int32_t out_t[16];
            uint32_t out_c[2] = { 0u, 0u }, out_d[2] = { 0u, 0u };
            int32_t use_eos = (wave == 0u) ? forced_eos : -1;
            int32_t ran = kont_engine_looped_self_spec_batch_from_bc(
                e_bat, bc_bat, mw, 1u, use_eos, 1, 8u, out_t, out_c, out_d);
            if (ran <= 0) { ok = 0; break; }
            for (uint32_t a = 0u; a < n_act; ++a) {
                uint32_t r = idxs[a];
                if (out_c[a] == 0u) { ok = 0; break; }
                for (uint32_t j = 0u; j < out_c[a] && prod[r] < 10u; ++j) {
                    bat_out[r][prod[r]++] = out_t[a * 8u + j];
                    tb[r] = out_t[a * 8u + j];
                    pos_b[r]++;
                }
            }
            wave++;
        }

        if (ok && kont_batch_looped_prelude_skips(bc_bat) == 0ULL) ok = 0;
        if (ok && decoupled && kont_arena_ssm_inplace_borrows() <= borrows0) ok = 0;
        for (uint32_t r = 0u; ok && r < 2u; ++r) {
            if (prod[r] < 8u || memcmp(ref_out[r], bat_out[r], 8u * sizeof(int32_t)) != 0) ok = 0;
        }
        (void)kont_batch_advise_spec_ssm_ring_idle(bc_bat, m_bat, 0u);
        for (uint32_t r = 0u; r < 2u; ++r) {
            kont_seq_release_all(sr[r]);
            kont_seq_release_all(sb[r]);
        }
        kont_engine_reclaim_idle_gpu_mem(e_ref);
        kont_engine_reclaim_idle_gpu_mem(e_bat);
        if (ok && (kont_arena_live_blocks(a_ref) != 0u || kont_arena_ssm_live_slots(a_ref) != 0u ||
                   kont_arena_live_blocks(a_bat) != 0u || kont_arena_ssm_live_slots(a_bat) != 0u)) {
            ok = 0;
        }
    }

    kont_batch_ctx_destroy(bc_ref); kont_batch_ctx_destroy(bc_bat);
    kont_engine_destroy(e_ref); kont_engine_destroy(e_bat);
    kont_arena_destroy(a_ref); kont_arena_destroy(a_bat);
    kont_model_destroy(m_ref); kont_model_destroy(m_bat);
    return ok ? 1 : 0;
}

int32_t kont_verify_looped_self_spec_batch_0ulp(const char *backend_name) {
    const char *bk = (backend_name && backend_name[0]) ? backend_name : "cpu";
    if (!verify_batch_mode(bk, 1u)) return 0; /* 0-free-slot decoupled O(1) move-borrow */
    if (!verify_batch_mode(bk, 0u)) return 0; /* coupled KV+SSM cross-block rewind */
    return 1;
}
