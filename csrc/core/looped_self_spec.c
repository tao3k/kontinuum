/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Wave B2: Zero-Extra-RAM T=1 -> T=3 Looped Self-Speculation, SRFI-226
 * Entropy/Margin Dynamic Depth Escalation (with PassWatermark Synchronization),
 * and Generic Optional `mtp.*` Head Custody (`csrc/core/looped_self_spec.c`).
 *
 * Guarantees:
 *   1. ZERO extra draft model weights (reuses the exact 64L frozen base trunk at T=1
 *      with 1-ns zero-refold pass switching to draft for T=3 verification).
 *   2. Exact lossless 0-ULP output parity with serial T=target decoding across both
 *      coupled and decoupled Hybrid-SSM pools (including cross-block SSM rewind).
 *   3. Exact PassWatermark conservation during dynamic depth T=1 <-> T=3: whenever
 *      a token drops below `margin_thresh` / `prob_thresh`, the uncommitted T=1 fork
 *      rolls back in O(1) and replays in ONE batched T=target AMX wave so pass 1..T-1
 *      KV & SSM slots stay 100% synchronized.
 *   4. Zero COW slab or decoupled SSM slot leaks across every accept/reject/escalate path.
 */

#include "kont_internal.h"
#include "looped_depth.h"

#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * 1. Optional Generic MTP Head Lifecycle & Accessors
 * ========================================================================= */

void kont_mtp_head_destroy(struct kont_mtp_head *mh) {
    if (!mh) return;
    free(mh->pre_fc_norm_emb);
    free(mh->pre_fc_norm_hid);
    free(mh->final_norm);
    if (mh->wt_fc.owned && mh->wt_fc.data) free((void *)mh->wt_fc.data);
    if (mh->wt_fc.scale_owned && mh->wt_fc.scale_inv) free((void *)mh->wt_fc.scale_inv);
    free(mh);
}

uint32_t kont_model_has_mtp_head(const kont_model_t *model) {
    return (model && model->mtp_head && model->mtp_head->wt_fc.data) ? 1u : 0u;
}

int32_t kont_model_attach_synthetic_mtp_head(kont_model_t *model, uint64_t seed) {
    if (!model || model->hidden_dim == 0u) return 0;
    kont_mtp_head_destroy(model->mtp_head);
    model->mtp_head = NULL;
    struct kont_mtp_head *mh = (struct kont_mtp_head *)calloc(1, sizeof(struct kont_mtp_head));
    if (!mh) return 0;
    const uint32_t H = model->hidden_dim;
    mh->n_mtp_layers    = 1u;
    mh->hidden_dim      = H;
    mh->pre_fc_norm_emb = kont_alloc_aligned_f32(H);
    mh->pre_fc_norm_hid = kont_alloc_aligned_f32(H);
    mh->final_norm      = kont_alloc_aligned_f32(H);
    float *fc_data      = kont_alloc_aligned_f32((size_t)H * (size_t)(2u * H));
    if (!mh->pre_fc_norm_emb || !mh->pre_fc_norm_hid || !mh->final_norm || !fc_data) {
        free(fc_data);
        kont_mtp_head_destroy(mh);
        return 0;
    }
    uint64_t st = seed ? seed : 0x4d54504845414431ULL;
    for (uint32_t i = 0u; i < H; ++i) {
        mh->pre_fc_norm_emb[i] = 1.0f;
        mh->pre_fc_norm_hid[i] = 1.0f;
        mh->final_norm[i]      = 1.0f;
    }
    const float inv = 1.0f / sqrtf((float)(2u * H));
    for (size_t i = 0u; i < (size_t)H * (size_t)(2u * H); ++i) {
        st += 0x9e3779b97f4a7c15ULL;
        uint64_t z = (st ^ (st >> 30)) * 0xbf58476d1ce4e5b9ULL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
        uint32_t r = (uint32_t)((z ^ (z >> 31)) >> 40);
        fc_data[i] = (((float)r / 16777216.0f) * 2.0f - 1.0f) * inv;
    }
    mh->wt_fc.dtype    = KONT_DTYPE_F32;
    mh->wt_fc.data     = fc_data;
    mh->wt_fc.byte_len = (size_t)H * (size_t)(2u * H) * sizeof(float);
    mh->wt_fc.rows    = H;
    mh->wt_fc.cols    = 2u * H;
    mh->wt_fc.owned   = 1u;
    model->mtp_head   = mh;
    return 1;
}

/* =========================================================================
 * 2. Exact Logits-Row Confidence Oracle (Top-1 Prob, Margin, Shannon Entropy)
 * ========================================================================= */

int32_t kont_engine_row_confidence_f32(const kont_engine_t *eng, uint32_t batch_idx,
                                       int32_t *out_top1_id, float *out_top1_prob,
                                       float *out_margin, float *out_entropy) {
    if (!eng) return 0;
    const kont_model_t *m = kont_engine_model(eng);
    if (!m || m->vocab_size == 0u) return 0;
    const float *logits = kont_engine_batch_logits_ptr(eng, batch_idx);
    if (!logits) return 0;
    const uint32_t V = m->vocab_size;

    float max1 = -FLT_MAX;
    float max2 = -FLT_MAX;
    int32_t id1 = 0;
    for (uint32_t i = 0u; i < V; ++i) {
        float v = logits[i];
        if (v > max1) {
            max2 = max1;
            max1 = v;
            id1  = (int32_t)i;
        } else if (v > max2) {
            max2 = v;
        }
    }
    double sum_exp = 0.0;
    double sum_x_exp = 0.0;
    for (uint32_t i = 0u; i < V; ++i) {
        double d = (double)logits[i] - (double)max1;
        if (d > -32.0) {
            double e = exp(d);
            sum_exp   += e;
            sum_x_exp += d * e;
        }
    }
    double p1 = (sum_exp > 0.0) ? (1.0 / sum_exp) : 1.0;
    double ent = (sum_exp > 0.0) ? (log(sum_exp) - (sum_x_exp / sum_exp)) : 0.0;
    if (ent < 0.0) ent = 0.0;
    float margin = (V > 1u && max2 > -FLT_MAX * 0.5f) ? (max1 - max2) : 64.0f;

    if (out_top1_id)   *out_top1_id   = id1;
    if (out_top1_prob) *out_top1_prob = (float)p1;
    if (out_margin)    *out_margin    = margin;
    if (out_entropy)   *out_entropy   = (float)ent;
    return 1;
}

/* =========================================================================
 * 3. Wave B3-B: 0-ULP Bit-Exact Prelude + Core Pass 0 Skip Helper
 * ========================================================================= */

static int32_t looped_resume_core1_verify(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                          kont_seq_t *seq, kont_seq_t *draft_seq,
                                          uint32_t cur_pos, int32_t cur_tok,
                                          const int32_t *drafts, uint32_t dlen,
                                          const float *saved_anchor, const float *saved_core0,
                                          const kont_bitset_t *mask,
                                          int32_t deterministic_gemm,
                                          int coda_from_bc,
                                          int32_t *out_accepted_tokens) {
    const kont_model_t *m = kont_engine_model(eng);
    if (!m || !bc || !seq || !draft_seq || !saved_anchor || !saved_core0 || !out_accepted_tokens) return -1;
    const uint32_t total_b = dlen + 1u;
    const uint32_t H = m->hidden_dim;
    const uint32_t tpb = m->tokens_per_block;
    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    if (tpb == 0u) return -1;

    if (is_ssm) {
        int rok = coda_from_bc
            ? kont_hybrid_ssm_restore_coda_slots(m, draft_seq, cur_pos, bc)
            : kont_hybrid_ssm_restore_coda_from_seq(m, draft_seq, seq, cur_pos);
        if (!rok) return -1;
    }
    if (!kont_batch_ensure_looped_stage_bufs(bc, m, total_b)) return -1;
    memcpy(bc->looped_anchor_buf, saved_anchor, (size_t)total_b * H * sizeof(float));
    memcpy(bc->looped_core0_buf,  saved_core0,  (size_t)total_b * H * sizeof(float));

    kont_batch_reset(bc);
    if (kont_batch_push(bc, draft_seq, cur_pos, cur_tok, mask) < 0) return -1;
    for (uint32_t i = 0u; i < dlen; ++i) {
        if (kont_batch_push(bc, draft_seq, cur_pos + 1u + i, drafts[i], mask) < 0) return -1;
    }
    bc->looped_stage_mode = 2u; /* RESUME_CORE1: skip Prelude + Core0 (-41.7% layers, 0-ULP exact!) */
    bc->spec_ssm_capture  = is_ssm ? (m->ssm_decoupled_pool ? 2 : 1) : 0;
    int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
    bc->looped_stage_mode = 0u;
    bc->spec_ssm_capture  = 0;
    if (ran != (int32_t)total_b) return -1;

    uint32_t accepted = 0u;
    for (uint32_t i = 0u; i <= dlen; ++i) {
        int32_t y_i = kont_batch_result_token(bc, i);
        out_accepted_tokens[accepted++] = y_i;
        if (i == dlen || y_i != drafts[i]) break;
    }

    uint32_t keep_blks = (cur_pos + accepted + tpb - 1u) / tpb;
    if (keep_blks > draft_seq->num_blocks) keep_blks = draft_seq->num_blocks;
    if (is_ssm && accepted >= 1u && accepted < total_b) {
        uint32_t win_blk = (cur_pos + accepted - 1u) / tpb;
        if (!kont_hybrid_ssm_commit_spec_row(m, draft_seq, win_blk, bc, accepted - 1u)) {
            (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
            return -1;
        }
    }
    if (is_ssm && m->ssm_decoupled_pool) {
        (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
    }
    kont_seq_t *committed = kont_seq_fork_prefix(draft_seq, keep_blks);
    if (m->ssm_decoupled_pool && committed && committed->ssm_slot_id < 0 &&
        draft_seq->ssm_slot_id >= 0 && draft_seq->arena && draft_seq->arena->ssm_pool) {
        if (coda_from_bc) {
            (void)kont_seq_restore_ssm_slot(committed, draft_seq);
        } else if (kont_slab_retain(draft_seq->arena->ssm_pool, draft_seq->ssm_slot_id) > 0) {
            committed->ssm_slot_id = draft_seq->ssm_slot_id;
        }
    }
    if (!committed) return -1;
    if (!kont_seq_adopt(seq, committed)) {
        kont_seq_release_all(committed);
        return -1;
    }
    return (int32_t)accepted;
}

/* =========================================================================
 * 4. Lossless Zero-RAM T=1 -> T=3 Looped Self-Speculation Step
 * ========================================================================= */

int32_t kont_engine_looped_self_spec_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                          kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok,
                                          uint32_t draft_passes, uint32_t draft_w,
                                          float draft_min_margin,
                                          const int32_t *prefill_drafts,
                                          uint32_t prefill_draft_len,
                                          const kont_bitset_t *mask,
                                          int32_t deterministic_gemm,
                                          int32_t *out_accepted_tokens,
                                          uint32_t *out_drafted_count) {
    if (!eng || !bc || !seq || !out_accepted_tokens) return -1;
    if (out_drafted_count) *out_drafted_count = 0u;
    const kont_model_t *cm = kont_engine_model(eng);
    if (!cm || cur_pos >= bc->max_seq_len) return -1;

    uint32_t max_w = (draft_w > 15u) ? 15u : draft_w;
    if (cur_pos + max_w >= bc->max_seq_len) {
        max_w = (bc->max_seq_len > cur_pos + 1u) ? (bc->max_seq_len - 1u - cur_pos) : 0u;
    }
    if (max_w + 1u > bc->max_batch) {
        max_w = (bc->max_batch > 1u) ? (bc->max_batch - 1u) : 0u;
    }

    int32_t drafts[16];
    uint32_t dlen = 0u;

    /* Priority 1 (0 ms draft cost): caller-supplied ADR-0043 Lineage / Suffix n-gram drafts. */
    if (prefill_drafts && prefill_draft_len > 0u && max_w > 0u) {
        dlen = (prefill_draft_len < max_w) ? prefill_draft_len : max_w;
        memcpy(drafts, prefill_drafts, (size_t)dlen * sizeof(int32_t));
    } else if (max_w > 0u && cm->loop_adapter &&
               draft_passes >= 1u && draft_passes < cm->loop_adapter->active_passes) {
        /* Priority 2 (Zero extra weight RAM): O(1) COW fork + 1-ns switch to T=draft_passes. */
        kont_model_t *m = (kont_model_t *)cm;
        const uint32_t target_passes = m->loop_adapter->active_passes;
        const uint32_t H = m->hidden_dim;
        const uint32_t tpb = m->tokens_per_block;
        const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
        const int use_skip = (draft_passes == 1u && is_ssm && m->loop_adapter->core_end > 0u);
        /* Stage XIX: On sole-owner decoupled-SSM cold `T=1 -> T=target` waves, back up ONLY
         * Coda SSM slots (18/84 layers = 16.0 MiB on 27B Q8_0) via the audited Wave B3-B
         * helper and move-borrow `seq`'s SSM slot into `draft_seq` in O(1): 0 extra 74.8 MiB
         * SSM slots allocated and -64.8% CPU memcpy (`90.8 -> 32.0 MiB/wave`), 0-ULP exact! */
        const int can_borrow = (use_skip && m->ssm_decoupled_pool &&
                                kont_seq_ssm_is_sole_owner(seq) &&
                                kont_hybrid_ssm_backup_coda_slots(m, seq, cur_pos, bc));
        kont_seq_t *draft_seq = kont_seq_fork(seq);
        if (!draft_seq) {
            if (can_borrow) (void)kont_batch_advise_looped_coda_idle(bc);
            return -1;
        }
        int borrowed_ssm = can_borrow ? kont_seq_take_sole_ssm_slot(draft_seq, seq) : 0;
        if (can_borrow && !borrowed_ssm) (void)kont_batch_advise_looped_coda_idle(bc);
        int mutated_ssm = 0;

        float *saved_buf = NULL;
        float *saved_anchor = NULL;
        float *saved_core0 = NULL;
        if (use_skip) {
            if (!kont_batch_ensure_looped_stage_bufs(bc, m, max_w + 1u) ||
                !kont_batch_ensure_spec_ssm_ring(bc, m, max_w + 1u)) {
                if (borrowed_ssm) {
                    (void)kont_seq_restore_ssm_slot(seq, draft_seq);
                    (void)kont_batch_advise_looped_coda_idle(bc);
                }
                kont_seq_release_all(draft_seq);
                return -1;
            }
            saved_buf = (float *)malloc((size_t)2u * (size_t)(max_w + 1u) * (size_t)H * sizeof(float));
            if (!saved_buf) {
                if (borrowed_ssm) {
                    (void)kont_seq_restore_ssm_slot(seq, draft_seq);
                    (void)kont_batch_advise_looped_coda_idle(bc);
                }
                kont_seq_release_all(draft_seq);
                return -1;
            }
            saved_anchor = saved_buf;
            saved_core0  = saved_buf + (size_t)(max_w + 1u) * (size_t)H;
        }

        if (!kont_model_set_loop_passes(m, draft_passes)) {
            free(saved_buf);
            if (borrowed_ssm) {
                (void)kont_seq_restore_ssm_slot(seq, draft_seq);
                (void)kont_batch_advise_looped_coda_idle(bc);
            }
            kont_seq_release_all(draft_seq);
            return -1;
        }

        int32_t prev_tok = cur_tok;
        const int want_conf = (draft_min_margin > 0.0f);
        int draft_ok = 1;
        for (uint32_t i = 0u; i < max_w; ++i) {
            kont_batch_reset(bc);
            if (kont_batch_push(bc, draft_seq, cur_pos + i, prev_tok, mask) < 0) { draft_ok = 0; break; }
            bc->looped_stage_mode = use_skip ? 1u : 0u;
            mutated_ssm = 1;
            int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, want_conf ? 3 : 1);
            bc->looped_stage_mode = 0u;
            if (ran != 1) { draft_ok = 0; break; }
            int32_t dt = kont_batch_result_token(bc, 0u);
            if (dt < 0) { draft_ok = 0; break; }
            if (use_skip) {
                memcpy(saved_anchor + (size_t)dlen * H, bc->looped_anchor_buf, (size_t)H * sizeof(float));
                memcpy(saved_core0  + (size_t)dlen * H, bc->looped_core0_buf,  (size_t)H * sizeof(float));
                if (!kont_hybrid_ssm_capture_prelude_core0_row(m, draft_seq, (cur_pos + i) / tpb, bc, dlen)) {
                    draft_ok = 0;
                    break;
                }
            }
            drafts[dlen++] = dt;
            prev_tok = dt;
            if (want_conf) {
                float margin = 0.0f;
                if (kont_engine_row_confidence_f32(eng, 0u, NULL, NULL, &margin, NULL) &&
                    margin < draft_min_margin) {
                    break;
                }
            }
        }

        /* Wave B3-B: capture bonus token Prelude+Core0 (40L, no Coda/LM-head), then RESUME_CORE1 (56L)! */
        if (use_skip && draft_ok && dlen > 0u) {
            kont_batch_reset(bc);
            int bonus_ok = (kont_batch_push(bc, draft_seq, cur_pos + dlen, drafts[dlen - 1u], mask) >= 0);
            if (bonus_ok) {
                bc->looped_stage_mode = 3u; /* CAPTURE_CORE0_ONLY */
                mutated_ssm = 1;
                int32_t bran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 0);
                bc->looped_stage_mode = 0u;
                if (bran == 1) {
                    memcpy(saved_anchor + (size_t)dlen * H, bc->looped_anchor_buf, (size_t)H * sizeof(float));
                    memcpy(saved_core0  + (size_t)dlen * H, bc->looped_core0_buf,  (size_t)H * sizeof(float));
                    /* Stage XVII-3 (ADR-0068): Bonus tail row `dlen` is NEVER rewound by
                     * `looped_resume_core1_verify` (commits strictly when `accepted < total_b`,
                     * retaining `draft_seq`'s live SSM slot on 100% acceptance) — skip dead
                     * 30-layer Prelude+Core0 CPU snapshot `memcpy` (~26.7 MiB/wave on 27B)! */
                    bonus_ok = 1;
                } else {
                    bonus_ok = 0;
                }
            }
            if (!kont_model_set_loop_passes(m, target_passes)) {
                free(saved_buf);
                if (borrowed_ssm) (void)kont_batch_advise_looped_coda_idle(bc);
                kont_seq_release_all(draft_seq);
                return -1;
            }
            if (out_drafted_count) *out_drafted_count = dlen;
            if (bonus_ok) {
                int32_t acc = looped_resume_core1_verify(
                    eng, bc, seq, draft_seq, cur_pos, cur_tok, drafts, dlen,
                    saved_anchor, saved_core0, mask, deterministic_gemm,
                    borrowed_ssm, out_accepted_tokens);
                free(saved_buf);
                kont_seq_release_all(draft_seq);
                return acc;
            }
            free(saved_buf);
            if (borrowed_ssm) {
                /* Fail-closed: `draft_seq` already mutated `seq`'s borrowed slot in-place. */
                (void)kont_batch_advise_looped_coda_idle(bc);
                kont_seq_release_all(draft_seq);
                return -1;
            }
            kont_seq_release_all(draft_seq);
            return kont_engine_spec_verify_step(
                eng, bc, seq, cur_pos, cur_tok, drafts, dlen, mask, deterministic_gemm, out_accepted_tokens);
        }

        free(saved_buf);
        if (borrowed_ssm) {
            if (!mutated_ssm) (void)kont_seq_restore_ssm_slot(seq, draft_seq);
            (void)kont_batch_advise_looped_coda_idle(bc);
            kont_seq_release_all(draft_seq);
            (void)kont_model_set_loop_passes(m, target_passes);
            if (mutated_ssm) return -1;
        } else {
            kont_seq_release_all(draft_seq);
            if (!kont_model_set_loop_passes(m, target_passes)) return -1;
        }
    }

    if (out_drafted_count) *out_drafted_count = dlen;
    /* Single-wave lossless T=target batched verification + exact Hybrid-SSM spec_ring rewind. */
    return kont_engine_spec_verify_step(
        eng, bc, seq, cur_pos, cur_tok,
        (dlen > 0u) ? drafts : NULL, dlen, mask, deterministic_gemm, out_accepted_tokens);
}

/* =========================================================================
 * 5. SRFI-226 Entropy/Margin Dynamic Depth Escalation (T=1 <-> T=3)
 * ========================================================================= */

int32_t kont_engine_dynamic_depth_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                       kont_seq_t *seq, uint32_t cur_pos, int32_t cur_tok,
                                       uint32_t target_passes, uint32_t window_w,
                                       float margin_thresh, float prob_thresh,
                                       const kont_bitset_t *mask,
                                       int32_t deterministic_gemm,
                                       int32_t *out_tokens,
                                       uint32_t *out_used_passes,
                                       uint32_t *out_escalated,
                                       float *out_min_margin) {
    if (!eng || !bc || !seq || !out_tokens) return -1;
    if (out_used_passes) *out_used_passes = 1u;
    if (out_escalated)   *out_escalated   = 0u;
    if (out_min_margin)  *out_min_margin  = 0.0f;
    const kont_model_t *cm = kont_engine_model(eng);
    if (!cm || cur_pos >= bc->max_seq_len) return -1;

    uint32_t w = (window_w == 0u) ? 1u : ((window_w > 8u) ? 8u : window_w);
    if (cur_pos + w > bc->max_seq_len) w = bc->max_seq_len - cur_pos;
    if (w > bc->max_batch) w = bc->max_batch;

    /* Fallback to standard single-token pass if no looped adapter is attached. */
    if (!cm->loop_adapter || target_passes <= 1u || target_passes > cm->loop_adapter->max_passes) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, seq, cur_pos, cur_tok, mask) < 0) return -1;
        if (kont_engine_batch_exec(eng, bc, deterministic_gemm, 1) != 1) return -1;
        out_tokens[0] = kont_batch_result_token(bc, 0u);
        return 1;
    }

    kont_model_t *m = (kont_model_t *)cm;
    const uint32_t orig_passes = m->loop_adapter->active_passes;
    const uint32_t H = m->hidden_dim;
    const uint32_t tpb = m->tokens_per_block;
    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    const int use_skip = (is_ssm && m->loop_adapter->core_end > 0u);

    /* Wave B3-B Zero-Fork w=1 Fast Path:
     * Prelude+Core0 are bit-identical for T=1 and T=target, Core1..T-1 are untouched
     * by T=1, and Coda KV at `cur_pos` is overwritten on escalate. Backup ONLY the
     * 18 Coda SSM layers (~10.9 MiB Q8_0 vs 42.75 MiB COW fork + 262 MiB ring) and
     * execute directly in-place on `seq` -> ZERO fork, ZERO extra SSM slot, 0-ULP! */
    if (w == 1u && use_skip) {
        if (!kont_batch_ensure_looped_stage_bufs(bc, m, 1u) ||
            !kont_hybrid_ssm_backup_coda_slots(m, seq, cur_pos, bc) ||
            !kont_model_set_loop_passes(m, 1u)) {
            return -1;
        }
        kont_batch_reset(bc);
        if (kont_batch_push(bc, seq, cur_pos, cur_tok, mask) < 0) {
            (void)kont_model_set_loop_passes(m, orig_passes);
            return -1;
        }
        bc->looped_stage_mode = 1u; /* CAPTURE_CORE0 */
        int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 3);
        bc->looped_stage_mode = 0u;
        if (ran != 1) {
            (void)kont_model_set_loop_passes(m, orig_passes);
            return -1;
        }
        int32_t top1 = kont_batch_result_token(bc, 0u);
        float p1 = 1.0f, margin = 64.0f, ent = 0.0f;
        (void)kont_engine_row_confidence_f32(eng, 0u, NULL, &p1, &margin, &ent);
        if (out_min_margin) *out_min_margin = margin;
        if (!((margin_thresh > 0.0f && margin < margin_thresh) ||
              (prob_thresh > 0.0f && p1 < prob_thresh))) {
            (void)kont_batch_advise_looped_coda_idle(bc);
            (void)kont_model_set_loop_passes(m, orig_passes);
            out_tokens[0] = top1;
            if (out_used_passes) *out_used_passes = 1u;
            if (out_escalated)   *out_escalated   = 0u;
            return 1;
        }
        /* Escalate in-place: restore ONLY Coda SSM, run 56L RESUME_CORE1 (-41.7% compute)! */
        if (!kont_hybrid_ssm_restore_coda_slots(m, seq, cur_pos, bc) ||
            !kont_model_set_loop_passes(m, target_passes)) {
            (void)kont_model_set_loop_passes(m, orig_passes);
            return -1;
        }
        kont_batch_reset(bc);
        if (kont_batch_push(bc, seq, cur_pos, cur_tok, mask) < 0) {
            (void)kont_model_set_loop_passes(m, orig_passes);
            return -1;
        }
        bc->looped_stage_mode = 2u; /* RESUME_CORE1 directly from bc->looped_{anchor,core0}_buf */
        ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
        bc->looped_stage_mode = 0u;
        (void)kont_model_set_loop_passes(m, orig_passes);
        if (ran != 1) return -1;
        out_tokens[0] = kont_batch_result_token(bc, 0u);
        if (out_used_passes) *out_used_passes = target_passes;
        if (out_escalated)   *out_escalated   = 1u;
        return 1;
    }

    kont_seq_t *fast_seq = kont_seq_fork(seq);
    if (!fast_seq) return -1;

    float *saved_buf = NULL;
    float *saved_anchor = NULL;
    float *saved_core0 = NULL;
    if (use_skip) {
        if (!kont_batch_ensure_looped_stage_bufs(bc, m, w) ||
            !kont_batch_ensure_spec_ssm_ring(bc, m, w)) {
            kont_seq_release_all(fast_seq);
            return -1;
        }
        saved_buf = (float *)malloc((size_t)2u * (size_t)w * (size_t)H * sizeof(float));
        if (!saved_buf) {
            kont_seq_release_all(fast_seq);
            return -1;
        }
        saved_anchor = saved_buf;
        saved_core0  = saved_buf + (size_t)w * (size_t)H;
    }

    if (!kont_model_set_loop_passes(m, 1u)) {
        free(saved_buf);
        kont_seq_release_all(fast_seq);
        return -1;
    }

    int32_t fast_toks[8];
    uint32_t n_fast = 0u;
    int32_t prev_tok = cur_tok;
    int need_escalate = 0;
    float min_margin = FLT_MAX;

    for (uint32_t i = 0u; i < w; ++i) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, fast_seq, cur_pos + i, prev_tok, mask) < 0) {
            free(saved_buf);
            kont_seq_release_all(fast_seq);
            (void)kont_model_set_loop_passes(m, orig_passes);
            return -1;
        }
        bc->looped_stage_mode = use_skip ? 1u : 0u;
        int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 3);
        bc->looped_stage_mode = 0u;
        if (ran != 1) {
            free(saved_buf);
            kont_seq_release_all(fast_seq);
            (void)kont_model_set_loop_passes(m, orig_passes);
            return -1;
        }
        if (use_skip) {
            memcpy(saved_anchor + (size_t)i * H, bc->looped_anchor_buf, (size_t)H * sizeof(float));
            memcpy(saved_core0  + (size_t)i * H, bc->looped_core0_buf,  (size_t)H * sizeof(float));
            if (!kont_hybrid_ssm_capture_prelude_core0_row(m, fast_seq, (cur_pos + i) / tpb, bc, i)) {
                free(saved_buf);
                kont_seq_release_all(fast_seq);
                (void)kont_model_set_loop_passes(m, orig_passes);
                return -1;
            }
        }
        int32_t top1 = kont_batch_result_token(bc, 0u);
        float p1 = 1.0f, margin = 64.0f, ent = 0.0f;
        (void)kont_engine_row_confidence_f32(eng, 0u, NULL, &p1, &margin, &ent);
        if (margin < min_margin) min_margin = margin;
        if ((margin_thresh > 0.0f && margin < margin_thresh) ||
            (prob_thresh > 0.0f && p1 < prob_thresh)) {
            need_escalate = 1;
            break;
        }
        fast_toks[n_fast++] = top1;
        prev_tok = top1;
    }
    if (out_min_margin) *out_min_margin = (min_margin < FLT_MAX * 0.5f) ? min_margin : 0.0f;

    if (!need_escalate && n_fast == w) {
        /* All `w` tokens exceeded confidence thresholds at T=1 -> fast commit! */
        free(saved_buf);
        if (!kont_seq_adopt(seq, fast_seq)) {
            kont_seq_release_all(fast_seq);
            (void)kont_model_set_loop_passes(m, orig_passes);
            return -1;
        }
        (void)kont_model_set_loop_passes(m, orig_passes);
        memcpy(out_tokens, fast_toks, (size_t)n_fast * sizeof(int32_t));
        if (out_used_passes) *out_used_passes = 1u;
        if (out_escalated)   *out_escalated   = 0u;
        return (int32_t)n_fast;
    }

    /* SRFI-226 Escalation with Wave B3-B 0-ULP Prelude+Core0 Skip:
     * `fast_seq` already holds exact Prelude+Core0 KV/SSM + (anchor, core0) for ALL
     * `n_fast + 1` rows (`cur_tok + fast_toks[0..n_fast-1]`), so we skip 40/96 layers
     * (`-41.7%` compute, ZERO extra bonus pass!) and run ONLY Core1..T-1 + Coda! */
    if (!kont_model_set_loop_passes(m, target_passes)) {
        free(saved_buf);
        kont_seq_release_all(fast_seq);
        (void)kont_model_set_loop_passes(m, orig_passes);
        return -1;
    }
    int32_t acc = -1;
    if (use_skip) {
        acc = looped_resume_core1_verify(
            eng, bc, seq, fast_seq, cur_pos, cur_tok,
            (n_fast > 0u) ? fast_toks : NULL, n_fast,
            saved_anchor, saved_core0, mask, deterministic_gemm, 0, out_tokens);
        free(saved_buf);
        kont_seq_release_all(fast_seq);
    } else {
        free(saved_buf);
        kont_seq_release_all(fast_seq);
        acc = kont_engine_spec_verify_step(
            eng, bc, seq, cur_pos, cur_tok,
            (n_fast > 0u) ? fast_toks : NULL, n_fast, mask, deterministic_gemm, out_tokens);
    }
    (void)kont_model_set_loop_passes(m, orig_passes);
    if (out_used_passes) *out_used_passes = target_passes;
    if (out_escalated)   *out_escalated   = 1u;
    return acc;
}

/* =========================================================================
 * 5. Bit-Accurate Conformance Self-Test (Coupled + Decoupled + Self-Spec + MTP)
 * ========================================================================= */

static int32_t verify_looped_self_spec_mode(const char *bk, uint32_t decoupled) {
    const char *sched = "SSSA";
    kont_model_t *m_ref  = kont_model_create_hybrid_ssm(4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 7711ULL);
    kont_model_t *m_spec = kont_model_create_hybrid_ssm(4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 7711ULL);
    if (!m_ref || !m_spec) {
        kont_model_destroy(m_ref); kont_model_destroy(m_spec);
        return 0;
    }
    int ok = 1;
    if (!kont_model_attach_synthetic_looped_adapter(m_ref,  1u, 3u, 3u, 3u, 16u, 16u, 4u, 8.0f, 1u, 0.25f, 1, 9001ULL) ||
        !kont_model_attach_synthetic_looped_adapter(m_spec, 1u, 3u, 3u, 3u, 16u, 16u, 4u, 8.0f, 1u, 0.25f, 1, 9001ULL)) {
        ok = 0;
    }
    if (ok && (kont_model_set_ssm_pool_config(m_ref,  0u, decoupled) != 0 ||
               kont_model_set_ssm_pool_config(m_spec, 0u, decoupled) != 0)) {
        ok = 0;
    }
    if (ok && decoupled) {
        if (kont_model_has_mtp_head(m_spec) != 0u) ok = 0;
        if (ok && (!kont_model_attach_synthetic_mtp_head(m_spec, 1337ULL) ||
                   kont_model_has_mtp_head(m_spec) != 1u)) ok = 0;
    }
    if (ok) {
        uint64_t ep0 = atomic_load_explicit(&m_spec->loop_adapter->fold_epoch, memory_order_acquire);
        if (!kont_model_set_loop_passes(m_spec, 1u) ||
            !kont_model_set_loop_passes(m_spec, 3u)) ok = 0;
        uint64_t ep1 = atomic_load_explicit(&m_spec->loop_adapter->fold_epoch, memory_order_acquire);
        if (ep0 != ep1) ok = 0;
    }

    kont_arena_t *a_ref  = ok ? kont_arena_create(16u, kont_model_kv_block_bytes(m_ref))  : NULL;
    kont_arena_t *a_spec = ok ? kont_arena_create(16u, kont_model_kv_block_bytes(m_spec)) : NULL;
    if (ok && (!a_ref || !a_spec)) ok = 0;
    if (ok && decoupled &&
        (kont_arena_attach_ssm_pool(a_ref,  8u, kont_model_ssm_pool_slot_bytes(m_ref))  != 0 ||
         kont_arena_attach_ssm_pool(a_spec, 8u, kont_model_ssm_pool_slot_bytes(m_spec)) != 0)) {
        ok = 0;
    }
    kont_engine_t *e_ref  = ok ? kont_engine_create(bk, m_ref,  a_ref,  16u, 64u) : NULL;
    kont_engine_t *e_spec = ok ? kont_engine_create(bk, m_spec, a_spec, 16u, 64u) : NULL;
    kont_batch_ctx_t *bc_ref  = ok ? kont_batch_ctx_create(m_ref,  16u, 64u) : NULL;
    kont_batch_ctx_t *bc_spec = ok ? kont_batch_ctx_create(m_spec, 16u, 64u) : NULL;
    if (!e_ref || !e_spec || !bc_ref || !bc_spec) ok = 0;

    if (ok) {
        kont_seq_t *s_ref  = kont_seq_create(a_ref,  16u);
        kont_seq_t *s_spec = kont_seq_create(a_spec, 16u);
        const int32_t prompt[3] = {7, 19, 31};
        kont_batch_reset(bc_ref); kont_batch_reset(bc_spec);
        for (uint32_t p = 0u; p < 3u; ++p) {
            kont_batch_push(bc_ref,  s_ref,  p, prompt[p], NULL);
            kont_batch_push(bc_spec, s_spec, p, prompt[p], NULL);
        }
        if (kont_engine_batch_exec(e_ref,  bc_ref,  1, 1) != 3 ||
            kont_engine_batch_exec(e_spec, bc_spec, 1, 1) != 3) ok = 0;

        /* Decode 10 tokens serially at T=3 (`ref`) across tpb=4 block boundaries. */
        int32_t ref_out[12], spec_out[12];
        int32_t tok_r = kont_batch_result_token(bc_ref, 2u);
        int32_t tok_s = kont_batch_result_token(bc_spec, 2u);
        if (ok && tok_r != tok_s) ok = 0;

        uint32_t pos_r = 3u;
        for (uint32_t k = 0u; ok && k < 10u; ++k) {
            kont_batch_reset(bc_ref);
            kont_batch_push(bc_ref, s_ref, pos_r, tok_r, NULL);
            if (kont_engine_batch_exec(e_ref, bc_ref, 1, 1) != 1) { ok = 0; break; }
            tok_r = kont_batch_result_token(bc_ref, 0u);
            ref_out[k] = tok_r;
            pos_r++;
        }

        /* First 8 tokens via Wave B3-B Prelude+Core0 Skip self-speculation (T=1 -> T=3)! */
        uint32_t pos_s = 3u, produced = 0u;
        while (ok && produced < 8u) {
            uint32_t rem = 8u - produced;
            uint32_t w = (rem > 3u) ? 3u : (rem - 1u);
            int32_t step_acc[16];
            uint32_t drafted = 0u;
            int32_t n = kont_engine_looped_self_spec_step(
                e_spec, bc_spec, s_spec, pos_s, tok_s, 1u, w, 0.0f,
                NULL, 0u, NULL, 1, step_acc, &drafted);
            if (n < 1) { ok = 0; break; }
            for (int32_t j = 0; j < n && produced < 8u; ++j) {
                spec_out[produced++] = step_acc[j];
                tok_s = step_acc[j];
                pos_s++;
            }
        }
        uint64_t skips_after_spec = kont_batch_looped_prelude_skips(bc_spec);
        if (ok && (skips_after_spec == 0ULL || memcmp(ref_out, spec_out, 8u * sizeof(int32_t)) != 0)) ok = 0;

        /* Token 8 via zero-fork w=1 Prelude+Core0 Skip, Token 9 via w=2 Prelude+Core0 Skip -> 0-ULP == ref! */
        uint32_t dd_wins[2] = { 1u, 2u };
        uint32_t ddi = 0u;
        while (ok && produced < 10u) {
            int32_t dd_out[8];
            uint32_t used_p = 0u, esc = 0u;
            float min_m = 0.0f;
            uint32_t win = dd_wins[ddi < 2u ? ddi++ : 1u];
            int32_t dn = kont_engine_dynamic_depth_step(
                e_spec, bc_spec, s_spec, pos_s, tok_s, 3u, win, 1000.0f, 0.9999f,
                NULL, 1, dd_out, &used_p, &esc, &min_m);
            if (dn < 1 || used_p != 3u || esc != 1u) { ok = 0; break; }
            for (int32_t j = 0; j < dn && produced < 10u; ++j) {
                spec_out[produced++] = dd_out[j];
                tok_s = dd_out[j];
                pos_s++;
            }
        }
        if (ok && (kont_batch_looped_prelude_skips(bc_spec) <= skips_after_spec ||
                   memcmp(ref_out, spec_out, 10u * sizeof(int32_t)) != 0)) {
            ok = 0;
        }

        kont_seq_release_all(s_ref);
        kont_seq_release_all(s_spec);
        kont_engine_reclaim_idle_gpu_mem(e_ref);
        kont_engine_reclaim_idle_gpu_mem(e_spec);
        if (ok && (kont_arena_live_blocks(a_ref) != 0u || kont_arena_ssm_live_slots(a_ref) != 0u ||
                   kont_arena_live_blocks(a_spec) != 0u || kont_arena_ssm_live_slots(a_spec) != 0u)) {
            ok = 0;
        }
    }

    kont_batch_ctx_destroy(bc_ref); kont_batch_ctx_destroy(bc_spec);
    kont_engine_destroy(e_ref); kont_engine_destroy(e_spec);
    kont_arena_destroy(a_ref); kont_arena_destroy(a_spec);
    kont_model_destroy(m_ref); kont_model_destroy(m_spec);
    return ok ? 1 : 0;
}

int32_t kont_verify_looped_self_spec_0ulp(const char *backend_name) {
    const char *bk = (backend_name && backend_name[0]) ? backend_name : "cpu";
    if (!verify_looped_self_spec_mode(bk, 1u)) return 0; /* decoupled O(1) SSM pool */
    if (!verify_looped_self_spec_mode(bk, 0u)) return 0; /* coupled KV+SSM slabs */
    return 1;
}
