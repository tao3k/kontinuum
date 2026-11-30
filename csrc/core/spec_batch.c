/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase F Coalesced Multi-Request 0-ULP Speculative Verification Engine
 * (ADR-0008 Phase F, Quint Spec #10 `concurrent_spec_batch.qnt`,
 * Lean 4 Theorem 37 `coalesced_multi_req_spec_verify_equivalence`).
 *
 * Packs R concurrent speculative decode requests (`sum(1 + w_r) <= max_batch`)
 * into ONE GPU forward batch so:
 *   1. Model weights are streamed ONCE across all R concurrent agents.
 *   2. E1 Lineage-Coalesced FlashGQA (`cow4`/`cow8`) automatically amortizes
 *      shared repo-spine KV reads across all R agents simultaneously.
 *   3. Each request receives its own O(1) COW scratch fork, exact independent
 *      greedy accept/reject prefix commit (`keep_blks`), exact per-token
 *      `logits_fnv64`, and guaranteed zero-leak rollback on OOM/error.
 */

#include "kont_internal.h"

#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define KONT_MAX_COALESCED_SPEC_REQS 64u

static int adopt_committed_fork(kont_seq_t *dst_seq, kont_seq_t *scratch, uint32_t keep_blks) {
    if (keep_blks > scratch->num_blocks) keep_blks = scratch->num_blocks;
    kont_seq_t *committed = kont_seq_fork_prefix(scratch, keep_blks);
    if (!committed) return 0;

    for (uint32_t b = 0u; b < dst_seq->num_blocks; ++b) {
        if (dst_seq->block_ids[b] >= 0) {
            kont_slab_release(dst_seq->arena, dst_seq->block_ids[b]);
        }
    }
    if (committed->num_blocks > dst_seq->max_blocks) {
        int32_t *nb = (int32_t *)realloc(dst_seq->block_ids,
                                         (size_t)committed->num_blocks * sizeof(int32_t));
        if (!nb) {
            dst_seq->num_blocks = 0u;
            kont_seq_release_all(committed);
            return 0;
        }
        dst_seq->block_ids = nb;
        dst_seq->max_blocks = committed->num_blocks;
    }
    memcpy(dst_seq->block_ids, committed->block_ids,
           (size_t)committed->num_blocks * sizeof(int32_t));
    dst_seq->num_blocks = committed->num_blocks;
    committed->num_blocks = 0u;
    kont_seq_release_all(committed);
    return 1;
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
    if (!eng || !bc || !seqs || !cur_positions || !cur_tokens ||
        !out_accepted_tokens || !out_accepted_counts ||
        num_reqs == 0u || num_reqs > KONT_MAX_COALESCED_SPEC_REQS) {
        return -1;
    }
    const kont_model_t *m = kont_engine_model(eng);
    if (!m || m->tokens_per_block == 0u) return -1;
    const uint32_t tpb = m->tokens_per_block;
    const uint32_t out_stride = draft_stride + 1u;

    kont_seq_t *scratches[KONT_MAX_COALESCED_SPEC_REQS];
    uint32_t    eff_w[KONT_MAX_COALESCED_SPEC_REQS];
    uint32_t    row_off[KONT_MAX_COALESCED_SPEC_REQS];
    memset(scratches, 0, sizeof(scratches));

    uint32_t total_rows = 0u;
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (!seqs[r] || cur_positions[r] >= bc->max_seq_len) goto fail;
        uint32_t w = (draft_tokens && draft_lens && draft_stride > 0u) ? draft_lens[r] : 0u;
        if (w > draft_stride) w = draft_stride;
        uint32_t max_seq_w = bc->max_seq_len - 1u - cur_positions[r];
        if (w > max_seq_w) w = max_seq_w;
        /* Ensure at least 1 row remains for every request in this wave. */
        uint32_t reserved_for_rest = num_reqs - 1u - r;
        if (total_rows + 1u + reserved_for_rest > bc->max_batch) goto fail;
        uint32_t avail_w = bc->max_batch - total_rows - 1u - reserved_for_rest;
        if (w > avail_w) w = avail_w;
        eff_w[r] = w;
        row_off[r] = total_rows;
        total_rows += 1u + w;
    }

    kont_batch_reset(bc);
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        scratches[r] = kont_seq_fork(seqs[r]);
        if (!scratches[r]) goto fail;
        const kont_bitset_t *mr = masks ? masks[r] : NULL;
        if (kont_batch_push(bc, scratches[r], cur_positions[r], cur_tokens[r], mr) < 0) {
            goto fail;
        }
        const int32_t *dr = draft_tokens ? (draft_tokens + (size_t)r * draft_stride) : NULL;
        for (uint32_t i = 0u; i < eff_w[r]; ++i) {
            if (kont_batch_push(bc, scratches[r], cur_positions[r] + 1u + i, dr[i], mr) < 0) {
                goto fail;
            }
        }
    }

    if (kont_engine_batch_exec(eng, bc, deterministic_gemm, 1) != (int32_t)total_rows) {
        goto fail;
    }

    /* Independently verify and commit each request's exact 0-ULP accepted prefix. */
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        const int32_t *dr = draft_tokens ? (draft_tokens + (size_t)r * draft_stride) : NULL;
        int32_t *dst_toks = out_accepted_tokens + (size_t)r * out_stride;
        uint64_t *dst_h   = (collect_logits_hash && out_logits_fnv64)
                            ? (out_logits_fnv64 + (size_t)r * out_stride)
                            : NULL;
        uint32_t accepted = 0u;
        for (uint32_t i = 0u; i <= eff_w[r]; ++i) {
            uint32_t row = row_off[r] + i;
            int32_t y_i = kont_batch_result_token(bc, row);
            dst_toks[accepted] = y_i;
            if (dst_h) dst_h[accepted] = kont_engine_batch_logits_fnv64(eng, row);
            accepted++;
            if (i == eff_w[r] || !dr || y_i != dr[i]) {
                break;
            }
        }
        uint32_t committed_kv_toks = cur_positions[r] + accepted;
        uint32_t keep_blks = (committed_kv_toks + tpb - 1u) / tpb;
        if (!adopt_committed_fork(seqs[r], scratches[r], keep_blks)) {
            goto fail;
        }
        kont_seq_release_all(scratches[r]);
        scratches[r] = NULL;
        out_accepted_counts[r] = accepted;
    }

    return (int32_t)num_reqs;

fail:
    for (uint32_t r = 0u; r < num_reqs; ++r) {
        if (scratches[r]) {
            kont_seq_release_all(scratches[r]);
            scratches[r] = NULL;
        }
    }
    return -1;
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
};

kont_spec_wave_t *kont_spec_wave_create(uint32_t max_reqs, uint32_t max_w) {
    if (max_reqs == 0u) max_reqs = 16u;
    if (max_reqs > KONT_MAX_COALESCED_SPEC_REQS) max_reqs = KONT_MAX_COALESCED_SPEC_REQS;
    if (max_w == 0u) max_w = 1u;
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
    if (!w->seqs || !w->cur_positions || !w->cur_tokens ||
        !w->draft_tokens || !w->draft_lens || !w->masks) {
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
    free(wave);
}

void kont_spec_wave_reset(kont_spec_wave_t *wave) {
    if (wave) wave->count = 0u;
}

int32_t kont_spec_wave_push(kont_spec_wave_t *wave,
                            kont_seq_t *seq,
                            uint32_t cur_pos,
                            int32_t cur_tok,
                            const int32_t *drafts,
                            uint32_t draft_len,
                            const kont_bitset_t *mask) {
    if (!wave || !seq || wave->count >= wave->max_reqs) return -1;
    uint32_t idx = wave->count;
    if (draft_len > wave->max_w) draft_len = wave->max_w;
    wave->seqs[idx]          = seq;
    wave->cur_positions[idx] = cur_pos;
    wave->cur_tokens[idx]    = cur_tok;
    wave->draft_lens[idx]    = draft_len;
    wave->masks[idx]         = mask;
    if (draft_len > 0u && drafts) {
        memcpy(wave->draft_tokens + (size_t)idx * wave->max_w,
               drafts, (size_t)draft_len * sizeof(int32_t));
    }
    wave->count = idx + 1u;
    return (int32_t)idx;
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
    return kont_engine_spec_batch_verify_step(
        eng, bc,
        wave->seqs, wave->cur_positions, wave->cur_tokens,
        wave->draft_tokens, wave->draft_lens,
        wave->count, wave->max_w, wave->masks,
        deterministic_gemm, collect_logits_hash,
        out_accepted_tokens, out_accepted_counts, out_logits_fnv64);
}

