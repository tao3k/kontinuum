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

/* =========================================================================
 * Automated 0-ULP C Conformance Oracle (4 Agents x 2 Repo Spines, Mixed Outcomes)
 * ========================================================================= */

int32_t kont_verify_coalesced_spec_batch_parity(const char *backend_name, int32_t dtype_int) {
    if (!backend_name || !kont_backend_available(backend_name)) return 0;
    kont_dtype_t dt = (kont_dtype_t)dtype_int;
    if (dt < KONT_DTYPE_F32 || dt >= KONT_DTYPE_COUNT) return 0;

    const uint32_t V = 64u;
    kont_model_t *m = kont_build_spec_test_model(dt, V, 0xF00DCAFE12345678ULL);
    if (!m) return 0;

    uint32_t bsz = kont_model_kv_block_bytes(m);
    kont_arena_t *arena = kont_arena_create(256u, bsz);
    kont_engine_t *eng = kont_engine_create(backend_name, m, arena, 32u, 128u);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 32u, 128u);
    if (!arena || !eng || !bc) {
        kont_batch_ctx_destroy(bc); kont_engine_destroy(eng);
        kont_arena_destroy(arena); kont_model_destroy(m);
        return 0;
    }

    int32_t ok = 1;
    /* Build 2 distinct shared repo spines (10 tokens each -> crosses 4-token block boundaries!) */
    kont_seq_t *spine_a = kont_seq_create(arena, 16u);
    kont_seq_t *spine_b = kont_seq_create(arena, 16u);
    const uint32_t plen = 10u;
    kont_batch_reset(bc);
    for (uint32_t p = 0u; p < plen; ++p) {
        kont_batch_push(bc, spine_a, p, (int32_t)((p * 7u + 3u) % V), NULL);
    }
    if (kont_engine_batch_exec(eng, bc, 1, 0) != (int32_t)plen) ok = 0;

    kont_batch_reset(bc);
    for (uint32_t p = 0u; p < plen; ++p) {
        kont_batch_push(bc, spine_b, p, (int32_t)((p * 11u + 17u) % V), NULL);
    }
    if (ok && kont_engine_batch_exec(eng, bc, 1, 0) != (int32_t)plen) ok = 0;

    /* 4 agents: Agents 0,1 share Spine A; Agents 2,3 share Spine B. */
    kont_seq_t *ref_seq[4] = {NULL, NULL, NULL, NULL};
    kont_seq_t *coa_seq[4] = {NULL, NULL, NULL, NULL};
    int32_t cur_toks[4] = { 5, 19, 41, 57 };
    uint32_t cur_pos[4] = { plen, plen, plen, plen };
    int32_t ref_toks[4][5];
    uint64_t ref_hashes[4][5];
    memset(ref_toks, 0, sizeof(ref_toks));
    memset(ref_hashes, 0, sizeof(ref_hashes));

    for (uint32_t r = 0u; r < 4u && ok; ++r) {
        kont_seq_t *sp = (r < 2u) ? spine_a : spine_b;
        ref_seq[r] = kont_seq_fork(sp);
        coa_seq[r] = kont_seq_fork(sp);
        if (!ref_seq[r] || !coa_seq[r]) { ok = 0; break; }

        /* Ground truth serial B=1 for 5 decode steps (covers up to w=3 -> 4 accepted + 1 follow-up). */
        int32_t tok = cur_toks[r];
        for (uint32_t s = 0u; s < 5u; ++s) {
            kont_batch_reset(bc);
            kont_batch_push(bc, ref_seq[r], plen + s, tok, NULL);
            if (kont_engine_batch_exec(eng, bc, 1, 1) != 1) { ok = 0; break; }
            ref_toks[r][s]   = kont_batch_result_token(bc, 0u);
            ref_hashes[r][s] = kont_engine_batch_logits_fnv64(eng, 0u);
            tok = ref_toks[r][s];
        }
    }

    /* Construct mixed speculative outcomes across the 4 concurrent agents:
     *   Agent 0 (Spine A): w=3, ALL 3 drafts match -> expected accepted = 4
     *   Agent 1 (Spine A): w=3, draft 0 matches, draft 1 wrong -> expected accepted = 2
     *   Agent 2 (Spine B): w=3, draft 0 wrong -> expected accepted = 1
     *   Agent 3 (Spine B): w=0 (unspeculated) -> expected accepted = 1 */
    const uint32_t stride = 3u;
    int32_t drafts[4 * 3];
    uint32_t dlens[4] = { 3u, 3u, 3u, 0u };
    uint32_t exp_acc[4] = { 4u, 2u, 1u, 1u };
    memset(drafts, 0, sizeof(drafts));
    if (ok) {
        drafts[0 * stride + 0] = ref_toks[0][0];
        drafts[0 * stride + 1] = ref_toks[0][1];
        drafts[0 * stride + 2] = ref_toks[0][2];

        drafts[1 * stride + 0] = ref_toks[1][0];
        drafts[1 * stride + 1] = (ref_toks[1][1] + 1) % (int32_t)V;
        drafts[1 * stride + 2] = ref_toks[1][2];

        drafts[2 * stride + 0] = (ref_toks[2][0] + 1) % (int32_t)V;
        drafts[2 * stride + 1] = ref_toks[2][1];
        drafts[2 * stride + 2] = ref_toks[2][2];

        kont_spec_wave_t *wave = kont_spec_wave_create(4u, stride);
        int32_t out_toks[4 * 4];
        uint32_t out_cnts[4];
        uint64_t out_h[4 * 4];
        if (!wave) {
            ok = 0;
        } else {
            for (uint32_t r = 0u; r < 4u; ++r) {
                if (kont_spec_wave_push(wave, coa_seq[r], cur_pos[r], cur_toks[r],
                                        drafts + r * stride, dlens[r], NULL) < 0) ok = 0;
            }
            if (ok && kont_spec_wave_exec(wave, eng, bc, 1, 1, out_toks, out_cnts, out_h) != 4) ok = 0;
            kont_spec_wave_destroy(wave);
        }

        /* Verify exact accepted counts, exact output tokens, exact logits FNV64, AND exact
         * post-commit KV continuity on the subsequent decode step for every agent! */
        for (uint32_t r = 0u; r < 4u && ok; ++r) {
            if (out_cnts[r] != exp_acc[r]) { ok = 0; break; }
            for (uint32_t i = 0u; i < out_cnts[r]; ++i) {
                if (out_toks[r * (stride + 1u) + i] != ref_toks[r][i] ||
                    out_h[r * (stride + 1u) + i] != ref_hashes[r][i]) {
                    ok = 0;
                    break;
                }
            }
            if (!ok) break;
            /* Subsequent step checks that COW prefix commit preserved exact KV state! */
            uint32_t next_s = out_cnts[r];
            int32_t next_in = out_toks[r * (stride + 1u) + (next_s - 1u)];
            kont_batch_reset(bc);
            kont_batch_push(bc, coa_seq[r], plen + next_s, next_in, NULL);
            if (kont_engine_batch_exec(eng, bc, 1, 1) != 1 ||
                kont_batch_result_token(bc, 0u) != ref_toks[r][next_s] ||
                kont_engine_batch_logits_fnv64(eng, 0u) != ref_hashes[r][next_s]) {
                ok = 0;
                break;
            }
        }
    }

    for (uint32_t r = 0u; r < 4u; ++r) {
        if (ref_seq[r]) kont_seq_release_all(ref_seq[r]);
        if (coa_seq[r]) kont_seq_release_all(coa_seq[r]);
    }
    if (spine_a) kont_seq_release_all(spine_a);
    if (spine_b) kont_seq_release_all(spine_b);
    if (ok && kont_arena_live_blocks(arena) != 0u) ok = 0;

    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}

/* Phase J2 Conformance Oracle (Lean Thm 49):
 * Verifies that multi-sequence coalesced prefill (`B=15` across 3 sequences sharing a
 * 16-token COW prefix + private suffixes of lengths 5, 7, 3) with `compute_logits = 2`
 * and `want_logits = 1` ONLY on the 3 final rows {4, 11, 14} matches independent serial
 * `B=1` decoding token-for-token AND raw FP32 logits FNV64 bit-for-bit, with 0 leaks. */
int32_t kont_verify_selective_logits_0ulp(const char *backend_name) {
    if (!backend_name) return 0;
    kont_model_t *m = kont_model_create(2u, 64u, 4u, 2u, 128u, 128u, 16u, 202611u);
    if (!m) return 0;
    kont_arena_t *arena = kont_arena_create(64u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng = arena ? kont_engine_create(backend_name, m, arena, 32u, 64u) : NULL;
    kont_batch_ctx_t *bc = eng ? kont_batch_ctx_create(m, 32u, 64u) : NULL;
    if (!arena || !eng || !bc) {
        kont_batch_ctx_destroy(bc); kont_engine_destroy(eng); kont_arena_destroy(arena); kont_model_destroy(m);
        return 0;
    }

    int32_t ok = 1;
    const uint32_t plen = 16u;
    const uint32_t slens[3] = {5u, 7u, 3u};
    const int32_t sufs[3][7] = {
        {19, 23, 29, 31, 37,  0,  0},
        {41, 43, 47, 53, 59, 61, 67},
        {71, 73, 79,  0,  0,  0,  0}
    };
    kont_seq_t *spine = kont_seq_create(arena, 8u);
    kont_seq_t *ref_seq[3] = {NULL, NULL, NULL};
    kont_seq_t *coa_seq[3] = {NULL, NULL, NULL};
    int32_t ref_tok[3] = {-1, -1, -1};
    uint64_t ref_h[3] = {0ULL, 0ULL, 0ULL};

    if (!spine) { ok = 0; }
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t p = 0u; p < plen; ++p)
            kont_batch_push_ex(bc, spine, p, (int32_t)(3u + (p * 5u) % 90u), NULL, 0);
        if (kont_engine_batch_exec(eng, bc, 1, 0) != (int32_t)plen) ok = 0;
    }
    for (uint32_t r = 0u; r < 3u && ok; ++r) {
        ref_seq[r] = kont_seq_fork(spine);
        coa_seq[r] = kont_seq_fork(spine);
        if (!ref_seq[r] || !coa_seq[r]) { ok = 0; break; }
        for (uint32_t i = 0u; i < slens[r] && ok; ++i) {
            int last = (i + 1u == slens[r]) ? 1 : 0;
            kont_batch_reset(bc);
            kont_batch_push_ex(bc, ref_seq[r], plen + i, sufs[r][i], NULL, last);
            if (kont_engine_batch_exec(eng, bc, 1, last) != 1) { ok = 0; break; }
            if (last) {
                ref_tok[r] = kont_batch_result_token(bc, 0u);
                ref_h[r]   = kont_engine_batch_logits_fnv64(eng, 0u);
            }
        }
    }
    if (ok) {
        kont_batch_reset(bc);
        uint32_t fin_row[3] = {0u, 0u, 0u};
        for (uint32_t r = 0u; r < 3u; ++r) {
            for (uint32_t i = 0u; i < slens[r]; ++i) {
                int last = (i + 1u == slens[r]) ? 1 : 0;
                int32_t idx = kont_batch_push_ex(bc, coa_seq[r], plen + i, sufs[r][i], NULL, last);
                if (idx < 0) { ok = 0; break; }
                if (last) fin_row[r] = (uint32_t)idx;
            }
        }
        if (ok && kont_engine_batch_exec(eng, bc, 1, 2) != 15) ok = 0;
        for (uint32_t r = 0u; r < 3u && ok; ++r) {
            if (kont_batch_result_token(bc, fin_row[r]) != ref_tok[r] ||
                kont_engine_batch_logits_fnv64(eng, fin_row[r]) != ref_h[r]) {
                ok = 0;
            }
        }
        if (ok && kont_batch_result_token(bc, 0u) != -1) ok = 0;
        /* Verify KV continuity after selective-logits coalesced prefill on step plen + slens[r]. */
        for (uint32_t r = 0u; r < 3u && ok; ++r) {
            kont_batch_reset(bc);
            kont_batch_push(bc, ref_seq[r], plen + slens[r], ref_tok[r], NULL);
            if (kont_engine_batch_exec(eng, bc, 1, 1) != 1) { ok = 0; break; }
            int32_t nt_ref = kont_batch_result_token(bc, 0u);
            uint64_t nh_ref = kont_engine_batch_logits_fnv64(eng, 0u);
            kont_batch_reset(bc);
            kont_batch_push(bc, coa_seq[r], plen + slens[r], ref_tok[r], NULL);
            if (kont_engine_batch_exec(eng, bc, 1, 1) != 1 ||
                kont_batch_result_token(bc, 0u) != nt_ref ||
                kont_engine_batch_logits_fnv64(eng, 0u) != nh_ref) {
                ok = 0;
            }
        }
    }
    for (uint32_t r = 0u; r < 3u; ++r) {
        if (ref_seq[r]) kont_seq_release_all(ref_seq[r]);
        if (coa_seq[r]) kont_seq_release_all(coa_seq[r]);
    }
    if (spine) kont_seq_release_all(spine);
    if (ok && kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}

/* Phase K2 Conformance Oracle (Quint Spec #15 & Lean Theorem 51):
 * Submits Slot 0 (selective final-token prefill `compute_logits = 2`) and
 * Slot 1 (decode `compute_logits = 1`) back-to-back asynchronously on the same
 * engine, awaits Slot 0 first and reads its 0-ULP logits hash WHILE Slot 1 is
 * still in-flight/unretired on GPU, then awaits Slot 1 and verifies its 0-ULP
 * logits hash against independent solo execution, with exact 0 leaked slabs. */
int32_t kont_verify_dual_slot_logits_overlap_0ulp(const char *backend_name) {
    kont_backend_id_t bid = kont_backend_parse(backend_name);
    if (bid == KONT_BACKEND_AUTO) bid = KONT_BACKEND_CPU;
    if (!kont_backend_available(kont_backend_name_of(bid))) return 0;

    kont_model_t *m = kont_model_create(4u, 64u, 4u, 2u, 128u, 256u, 16u, 202612u);
    if (!m) return 0;
    kont_arena_t *arena = kont_arena_create(64u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng = arena ? kont_engine_create(kont_backend_name_of(bid), m, arena, 32u, 64u) : NULL;
    kont_batch_ctx_t *bc_pf  = eng ? kont_batch_ctx_create(m, 32u, 64u) : NULL;
    kont_batch_ctx_t *bc_dec = bc_pf ? kont_batch_ctx_create(m, 32u, 64u) : NULL;
    if (!arena || !eng || !bc_pf || !bc_dec) {
        if (bc_dec) kont_batch_ctx_destroy(bc_dec);
        if (bc_pf) kont_batch_ctx_destroy(bc_pf);
        if (eng) kont_engine_destroy(eng);
        if (arena) kont_arena_destroy(arena);
        kont_model_destroy(m);
        return 0;
    }

    int32_t ok = 1;
    const int32_t tok_a[6] = {11, 17, 23, 29, 31, 37};
    const int32_t tok_b[4] = {41, 43, 47, 53};
    kont_seq_t *ref_a = kont_seq_create(arena, 4u);
    kont_seq_t *ref_b = kont_seq_create(arena, 4u);
    kont_seq_t *ovl_a = kont_seq_create(arena, 4u);
    kont_seq_t *ovl_b = kont_seq_create(arena, 4u);
    int32_t ref_tok_a = -1, ref_tok_b = -1;
    uint64_t ref_h_a = 0ULL, ref_h_b = 0ULL;

    if (!ref_a || !ref_b || !ovl_a || !ovl_b) ok = 0;
    /* 1. Solo uncached reference for Seq A (pos 0..5) and Seq B (pos 0..3). */
    for (uint32_t i = 0u; i < 6u && ok; ++i) {
        int last = (i == 5u) ? 1 : 0;
        kont_batch_reset(bc_pf);
        kont_batch_push_ex(bc_pf, ref_a, i, tok_a[i], NULL, last);
        if (kont_engine_batch_exec(eng, bc_pf, 1, last) != 1) { ok = 0; break; }
        if (last) {
            ref_tok_a = kont_batch_result_token(bc_pf, 0u);
            ref_h_a   = kont_engine_batch_logits_fnv64(eng, 0u);
        }
    }
    for (uint32_t i = 0u; i < 4u && ok; ++i) {
        int last = (i == 3u) ? 1 : 0;
        kont_batch_reset(bc_dec);
        kont_batch_push_ex(bc_dec, ref_b, i, tok_b[i], NULL, last);
        if (kont_engine_batch_exec(eng, bc_dec, 1, last) != 1) { ok = 0; break; }
        if (last) {
            ref_tok_b = kont_batch_result_token(bc_dec, 0u);
            ref_h_b   = kont_engine_batch_logits_fnv64(eng, 0u);
        }
    }
    /* 2. Prefill ovl_b[0..2] first, then overlap Slot 0 (ovl_a[0..5], compute_logits=2)
     *    with Slot 1 (ovl_b[3], compute_logits=1) back-to-back asynchronously! */
    if (ok) {
        kont_batch_reset(bc_dec);
        for (uint32_t i = 0u; i < 3u; ++i) kont_batch_push_ex(bc_dec, ovl_b, i, tok_b[i], NULL, 0);
        if (kont_engine_batch_exec(eng, bc_dec, 1, 0) != 3) ok = 0;
    }
    if (ok) {
        kont_batch_reset(bc_pf);
        for (uint32_t i = 0u; i < 6u; ++i) kont_batch_push_ex(bc_pf, ovl_a, i, tok_a[i], NULL, (i == 5u) ? 1 : 0);
        kont_batch_reset(bc_dec);
        kont_batch_push_ex(bc_dec, ovl_b, 3u, tok_b[3], NULL, 1);

        const int async_dual = (kont_engine_supports_async_pipeline(eng) == 1);
        kont_exec_ticket_t t0 = kont_engine_submit_ticket(eng, bc_pf, 1, 2);
        kont_exec_ticket_t t1 = {0};
        if (t0.slot_id < 0) ok = 0;
        if (ok && async_dual) {
            /* Dual-slot async backend (Metal/CUDA): submit Slot 1 BEFORE awaiting Slot 0! */
            t1 = kont_engine_submit_ticket(eng, bc_dec, 1, 1);
            if (t1.slot_id < 0 || t0.slot_id == t1.slot_id) ok = 0;
        }
        /* Retire Slot 0 FIRST and hash its selective logits WHILE Slot 1 is active/unretired! */
        if (ok && kont_engine_await_ticket(eng, t0, bc_pf) != 6) ok = 0;
        if (ok && (kont_batch_result_token(bc_pf, 5u) != ref_tok_a ||
                   kont_engine_batch_logits_fnv64(eng, 5u) != ref_h_a ||
                   kont_batch_result_token(bc_pf, 0u) != -1)) {
            ok = 0;
        }
        if (ok && !async_dual) {
            /* Single-slot synchronous backend (CPU): submit Slot 1 after retiring Slot 0. */
            t1 = kont_engine_submit_ticket(eng, bc_dec, 1, 1);
            if (t1.slot_id < 0) ok = 0;
        }
        /* Retire Slot 1 SECOND and verify its decode logits hash bit-for-bit! */
        if (ok && kont_engine_await_ticket(eng, t1, bc_dec) != 1) ok = 0;
        if (ok && (kont_batch_result_token(bc_dec, 0u) != ref_tok_b ||
                   kont_engine_batch_logits_fnv64(eng, 0u) != ref_h_b)) {
            ok = 0;
        }
    }

    if (ref_a) kont_seq_release_all(ref_a);
    if (ref_b) kont_seq_release_all(ref_b);
    if (ovl_a) kont_seq_release_all(ovl_a);
    if (ovl_b) kont_seq_release_all(ovl_b);
    if (ok && kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_batch_ctx_destroy(bc_dec);
    kont_batch_ctx_destroy(bc_pf);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}

/* Phase L1+L2 Conformance Oracle (Quint Spec #16 & Lean Theorem 56):
 *   1. Confirms `kont_batch_ctx_create` allocates ZERO CPU scratch (`X == NULL`, `logits == NULL`).
 *   2. Verifies 0-ULP final-token logits FNV-64 hash & output-token bit equality across
 *      fixed `[16, 16, 16]` vs adaptive mixed `[24, 8, 12, 4]` chunk partitions (`compute_logits=2`).
 *   3. Confirms Metal retains `X == NULL && logits == NULL` after execution while CPU
 *      lazily materializes scratch, with exact `arena_live_blocks == 0`. */
int32_t kont_verify_adaptive_chunk_0ulp_and_lazy_scratch(const char *backend_name) {
    kont_backend_id_t bid = kont_backend_parse(backend_name);
    if (bid == KONT_BACKEND_AUTO) bid = KONT_BACKEND_CPU;
    if (!kont_backend_available(kont_backend_name_of(bid))) return 0;

    kont_model_t *m = kont_model_create(4u, 64u, 4u, 2u, 128u, 256u, 16u, 202613u);
    if (!m) return 0;
    kont_arena_t *arena = kont_arena_create(64u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng = arena ? kont_engine_create(kont_backend_name_of(bid), m, arena, 64u, 128u) : NULL;
    kont_batch_ctx_t *bc = eng ? kont_batch_ctx_create(m, 64u, 128u) : NULL;
    if (!arena || !eng || !bc) {
        if (bc) kont_batch_ctx_destroy(bc);
        if (eng) kont_engine_destroy(eng);
        if (arena) kont_arena_destroy(arena);
        kont_model_destroy(m);
        return 0;
    }

    int32_t ok = (bc->X == NULL && bc->logits == NULL) ? 1 : 0;
    const uint32_t L = 48u;
    const uint32_t fixed_chunks[3] = {16u, 16u, 16u};
    const uint32_t adapt_chunks[4] = {24u, 8u, 12u, 4u};
    kont_seq_t *s_ref = kont_seq_create(arena, 8u);
    kont_seq_t *s_adp = kont_seq_create(arena, 8u);
    int32_t ref_tok = -1, adp_tok = -1;
    uint64_t ref_h = 0ULL, adp_h = 0ULL;
    if (!s_ref || !s_adp) ok = 0;

    uint32_t pos = 0u;
    for (uint32_t c = 0u; c < 3u && ok; ++c) {
        uint32_t cnt = fixed_chunks[c];
        int last_wave = (pos + cnt == L) ? 1 : 0;
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < cnt; ++i) {
            int want = (last_wave && i + 1u == cnt) ? 1 : 0;
            kont_batch_push_ex(bc, s_ref, pos + i, (int32_t)(7u + ((pos + i) * 13u) % 240u), NULL, want);
        }
        if (kont_engine_batch_exec(eng, bc, 1, last_wave ? 2 : 0) != (int32_t)cnt) { ok = 0; break; }
        if (last_wave) {
            ref_tok = kont_batch_result_token(bc, cnt - 1u);
            ref_h   = kont_engine_batch_logits_fnv64(eng, cnt - 1u);
        }
        pos += cnt;
    }
    pos = 0u;
    for (uint32_t c = 0u; c < 4u && ok; ++c) {
        uint32_t cnt = adapt_chunks[c];
        int last_wave = (pos + cnt == L) ? 1 : 0;
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < cnt; ++i) {
            int want = (last_wave && i + 1u == cnt) ? 1 : 0;
            kont_batch_push_ex(bc, s_adp, pos + i, (int32_t)(7u + ((pos + i) * 13u) % 240u), NULL, want);
        }
        if (kont_engine_batch_exec(eng, bc, 1, last_wave ? 2 : 0) != (int32_t)cnt) { ok = 0; break; }
        if (last_wave) {
            adp_tok = kont_batch_result_token(bc, cnt - 1u);
            adp_h   = kont_engine_batch_logits_fnv64(eng, cnt - 1u);
        }
        pos += cnt;
    }
    if (ok && (adp_tok != ref_tok || adp_h != ref_h || adp_tok < 0)) ok = 0;
    if (ok) {
        if (bid == KONT_BACKEND_CPU) {
            if (!bc->X || !bc->logits) ok = 0;
        } else {
            if (bc->X != NULL || bc->logits != NULL) ok = 0;
        }
    }
    if (s_ref) kont_seq_release_all(s_ref);
    if (s_adp) kont_seq_release_all(s_adp);
    if (ok && kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}

/* Phase M1 Conformance Oracle (Quint Spec #17 & Lean Theorem 57):
 *   1. Tight HBM arena (`arena_blocks = 8`) prefills Session A (32 tok = 2 slabs)
 *      and computes exact reference next-token + FP32 logits FNV-64 after a 16-tok suffix.
 *   2. Offloads Session A to Host DRAM (`kont_seq_offload_to_dram`), verifies HBM drops
 *      to 0 & DRAM rises to 2, then fills ALL 8 HBM slabs with Session C (128 tok = 8 slabs),
 *      physically overwriting every recycled slab slot in `arena->slab_mem`.
 *   3. Releases Session C, restores Session A from DRAM (`kont_seq_restore_from_dram`),
 *      destroys `off_A`, runs the exact same 16-tok suffix, and proves bit-exact 0-ULP
 *      token + FP32 logits FNV-64 parity and `hbm_live == 0 && dram_live == 0` on drain. */
int32_t kont_verify_two_tier_offload_0ulp(const char *backend_name) {
    kont_backend_id_t bid = kont_backend_parse(backend_name);
    if (bid == KONT_BACKEND_AUTO) bid = KONT_BACKEND_CPU;
    if (!kont_backend_available(kont_backend_name_of(bid))) return 0;

    kont_model_t *m = kont_model_create(4u, 64u, 4u, 2u, 128u, 256u, 16u, 202617u);
    if (!m) return 0;
    kont_arena_t *arena = kont_arena_create(8u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng = arena ? kont_engine_create(kont_backend_name_of(bid), m, arena, 32u, 128u) : NULL;
    kont_batch_ctx_t *bc = eng ? kont_batch_ctx_create(m, 32u, 128u) : NULL;
    if (!arena || !eng || !bc) {
        if (bc) kont_batch_ctx_destroy(bc);
        if (eng) kont_engine_destroy(eng);
        if (arena) kont_arena_destroy(arena);
        kont_model_destroy(m);
        return 0;
    }

    int32_t ok = 1;
    kont_seq_t *s_ref = kont_seq_create(arena, 8u);
    kont_seq_t *s_a = kont_seq_create(arena, 8u);
    kont_offload_seq_t *off_a = NULL;
    int32_t ref_tok = -1, res_tok = -1;
    uint64_t ref_h = 0ULL, res_h = 0ULL;
    if (!s_ref || !s_a) ok = 0;

    /* 1. Compute reference full 48-token (32 prefix + 16 suffix) output & logits hash. */
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 32u; ++i)
            kont_batch_push_ex(bc, s_ref, i, (int32_t)(11u + (i * 17u) % 230u), NULL, 0);
        if (kont_engine_batch_exec(eng, bc, 1, 0) != 32) ok = 0;
    }
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 16u; ++i)
            kont_batch_push_ex(bc, s_ref, 32u + i, (int32_t)(5u + (i * 23u) % 230u), NULL, i == 15u ? 1 : 0);
        if (kont_engine_batch_exec(eng, bc, 1, 2) != 16) ok = 0;
        else {
            ref_tok = kont_batch_result_token(bc, 15u);
            ref_h   = kont_engine_batch_logits_fnv64(eng, 15u);
        }
    }
    if (s_ref) { kont_seq_release_all(s_ref); s_ref = NULL; }

    /* 2. Prefill Session A's 32-token prefix, then offload to Host DRAM. */
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 32u; ++i)
            kont_batch_push_ex(bc, s_a, i, (int32_t)(11u + (i * 17u) % 230u), NULL, 0);
        if (kont_engine_batch_exec(eng, bc, 1, 0) != 32) ok = 0;
    }
    if (ok) {
        off_a = kont_seq_offload_to_dram(s_a);
        s_a = NULL; /* consumed & released by kont_seq_offload_to_dram */
        if (!off_a || kont_arena_live_blocks(arena) != 0u ||
            kont_arena_dram_live_blocks(arena) != 2u ||
            kont_arena_offloaded_blocks(arena) != 2ULL) ok = 0;
    }

    /* 3. Adversarially overwrite ALL 8 physical HBM slabs with Session C (128 tokens). */
    if (ok) {
        kont_seq_t *s_c = kont_seq_create(arena, 8u);
        if (!s_c) ok = 0;
        for (uint32_t blk = 0u; blk < 4u && ok; ++blk) {
            kont_batch_reset(bc);
            for (uint32_t i = 0u; i < 32u; ++i)
                kont_batch_push_ex(bc, s_c, blk * 32u + i, (int32_t)(101u + ((blk * 32u + i) * 7u) % 140u), NULL, 0);
            if (kont_engine_batch_exec(eng, bc, 1, 0) != 32) ok = 0;
        }
        if (ok && kont_arena_live_blocks(arena) != 8u) ok = 0;
        if (s_c) kont_seq_release_all(s_c);
    }

    /* 4. Restore Session A from Host DRAM, destroy DRAM buffer, run 16-tok suffix -> 0-ULP! */
    if (ok) {
        s_a = kont_seq_restore_from_dram(arena, off_a, 8u);
        kont_offload_seq_destroy(off_a);
        off_a = NULL;
        if (!s_a || kont_arena_dram_live_blocks(arena) != 0u ||
            kont_arena_restored_blocks(arena) != 2ULL) ok = 0;
    }
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 16u; ++i)
            kont_batch_push_ex(bc, s_a, 32u + i, (int32_t)(5u + (i * 23u) % 230u), NULL, i == 15u ? 1 : 0);
        if (kont_engine_batch_exec(eng, bc, 1, 2) != 16) ok = 0;
        else {
            res_tok = kont_batch_result_token(bc, 15u);
            res_h   = kont_engine_batch_logits_fnv64(eng, 15u);
        }
    }
    if (ok && (res_tok != ref_tok || res_h != ref_h || res_tok < 0)) ok = 0;

    if (s_a) kont_seq_release_all(s_a);
    if (off_a) kont_offload_seq_destroy(off_a);
    if (ok && (kont_arena_live_blocks(arena) != 0u || kont_arena_dram_live_blocks(arena) != 0u)) ok = 0;
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}

typedef struct {
    kont_seq_t               *dst_seq;
    const kont_offload_seq_t *off;
    int32_t                   rc;
} kont_async_pf_arg_t;

static void *kont_async_pf_worker(void *arg) {
    kont_async_pf_arg_t *a = (kont_async_pf_arg_t *)arg;
    a->rc = kont_seq_copy_dram_into_reserved(a->dst_seq, a->off);
    return NULL;
}

/* Phase N2 Conformance Oracle (Quint Spec #18 & Lean Theorems 61--62):
 *   1. Offloads Session A (32 tok = 2 slabs) to Host DRAM, overwrites recycled HBM slabs.
 *   2. Reserves 2 disjoint HBM slabs via `kont_seq_reserve_for_restore` and launches a real
 *      POSIX pthread executing `kont_seq_copy_dram_into_reserved` CONCURRENTLY while the
 *      main thread executes Session B (48 tok = 3 slabs) on `backend_name` (CPU or Metal!).
 *   3. Joins the copy thread, verifies strict slab disjointness (`reserved ∩ active_B == ∅`),
 *      destroys `off_a`, runs Session A's 16-tok suffix, and proves bit-exact 0-ULP token &
 *      FP32 logits FNV-64 parity for BOTH Session A and Session B with `0` HBM/DRAM leaks. */
int32_t kont_verify_async_prefetch_0ulp(const char *backend_name) {
    kont_backend_id_t bid = kont_backend_parse(backend_name);
    if (bid == KONT_BACKEND_AUTO) bid = KONT_BACKEND_CPU;
    if (!kont_backend_available(kont_backend_name_of(bid))) return 0;

    kont_model_t *m = kont_model_create(4u, 64u, 4u, 2u, 128u, 256u, 16u, 202618u);
    if (!m) return 0;
    kont_arena_t *arena = kont_arena_create(12u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng = arena ? kont_engine_create(kont_backend_name_of(bid), m, arena, 32u, 128u) : NULL;
    kont_batch_ctx_t *bc = eng ? kont_batch_ctx_create(m, 32u, 128u) : NULL;
    if (!arena || !eng || !bc) {
        if (bc) kont_batch_ctx_destroy(bc);
        if (eng) kont_engine_destroy(eng);
        if (arena) kont_arena_destroy(arena);
        kont_model_destroy(m);
        return 0;
    }

    int32_t ok = 1;
    kont_seq_t *s_ref_a = kont_seq_create(arena, 8u);
    kont_seq_t *s_ref_b = kont_seq_create(arena, 8u);
    kont_seq_t *s_a = kont_seq_create(arena, 8u);
    kont_seq_t *s_b = kont_seq_create(arena, 8u);
    kont_offload_seq_t *off_a = NULL;
    int32_t ref_a_tok = -1, ref_b_tok = -1, got_a_tok = -1, got_b_tok = -1;
    uint64_t ref_a_h = 0ULL, ref_b_h = 0ULL, got_a_h = 0ULL, got_b_h = 0ULL;
    if (!s_ref_a || !s_ref_b || !s_a || !s_b) ok = 0;

    /* 1. Compute reference Session A (48 tok) and Session B (48 tok). */
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 32u; ++i)
            kont_batch_push_ex(bc, s_ref_a, i, (int32_t)(13u + (i * 19u) % 220u), NULL, 0);
        if (kont_engine_batch_exec(eng, bc, 1, 0) != 32) ok = 0;
    }
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 16u; ++i)
            kont_batch_push_ex(bc, s_ref_a, 32u + i, (int32_t)(9u + (i * 29u) % 220u), NULL, i == 15u ? 1 : 0);
        if (kont_engine_batch_exec(eng, bc, 1, 2) != 16) ok = 0;
        else { ref_a_tok = kont_batch_result_token(bc, 15u); ref_a_h = kont_engine_batch_logits_fnv64(eng, 15u); }
    }
    if (s_ref_a) { kont_seq_release_all(s_ref_a); s_ref_a = NULL; }

    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 32u; ++i)
            kont_batch_push_ex(bc, s_ref_b, i, (int32_t)(71u + (i * 11u) % 170u), NULL, 0);
        if (kont_engine_batch_exec(eng, bc, 1, 0) != 32) ok = 0;
    }
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 16u; ++i)
            kont_batch_push_ex(bc, s_ref_b, 32u + i, (int32_t)(83u + (i * 7u) % 160u), NULL, i == 15u ? 1 : 0);
        if (kont_engine_batch_exec(eng, bc, 1, 2) != 16) ok = 0;
        else { ref_b_tok = kont_batch_result_token(bc, 15u); ref_b_h = kont_engine_batch_logits_fnv64(eng, 15u); }
    }
    if (s_ref_b) { kont_seq_release_all(s_ref_b); s_ref_b = NULL; }

    /* 2. Prefill Session A prefix (32 tok), offload to DRAM, prefill Session B prefix (32 tok). */
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 32u; ++i)
            kont_batch_push_ex(bc, s_a, i, (int32_t)(13u + (i * 19u) % 220u), NULL, 0);
        if (kont_engine_batch_exec(eng, bc, 1, 0) != 32) ok = 0;
    }
    if (ok) {
        off_a = kont_seq_offload_to_dram(s_a);
        s_a = NULL;
        if (!off_a || kont_arena_live_blocks(arena) != 0u || kont_arena_dram_live_blocks(arena) != 2u) ok = 0;
    }
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 32u; ++i)
            kont_batch_push_ex(bc, s_b, i, (int32_t)(71u + (i * 11u) % 170u), NULL, 0);
        if (kont_engine_batch_exec(eng, bc, 1, 0) != 32) ok = 0;
    }

    /* 3. Stage 1 reserve disjoint HBM slabs + Stage 2 concurrent pthread DRAM->HBM copy
     *    OVERLAPPED with live Session B GPU/CPU execution! */
    if (ok) {
        s_a = kont_seq_reserve_for_restore(arena, off_a, 8u);
        if (!s_a) ok = 0;
    }
    if (ok) {
        for (uint32_t i = 0u; i < s_a->num_blocks && ok; ++i)
            for (uint32_t j = 0u; j < s_b->num_blocks; ++j)
                if (s_a->block_ids[i] == s_b->block_ids[j]) ok = 0;
    }
    if (ok) {
        kont_async_pf_arg_t arg = { s_a, off_a, 0 };
        pthread_t th;
        int created = (pthread_create(&th, NULL, kont_async_pf_worker, &arg) == 0);
        if (!created) {
            ok = 0;
        } else {
            kont_batch_reset(bc);
            for (uint32_t i = 0u; i < 16u; ++i)
                kont_batch_push_ex(bc, s_b, 32u + i, (int32_t)(83u + (i * 7u) % 160u), NULL, i == 15u ? 1 : 0);
            if (kont_engine_batch_exec(eng, bc, 1, 2) != 16) ok = 0;
            else { got_b_tok = kont_batch_result_token(bc, 15u); got_b_h = kont_engine_batch_logits_fnv64(eng, 15u); }
            pthread_join(th, NULL);
            if (!arg.rc) ok = 0;
        }
        kont_offload_seq_destroy(off_a);
        off_a = NULL;
    }

    /* 4. Execute Session A suffix on asynchronously prefetched HBM slabs -> 0-ULP! */
    if (ok) {
        kont_batch_reset(bc);
        for (uint32_t i = 0u; i < 16u; ++i)
            kont_batch_push_ex(bc, s_a, 32u + i, (int32_t)(9u + (i * 29u) % 220u), NULL, i == 15u ? 1 : 0);
        if (kont_engine_batch_exec(eng, bc, 1, 2) != 16) ok = 0;
        else { got_a_tok = kont_batch_result_token(bc, 15u); got_a_h = kont_engine_batch_logits_fnv64(eng, 15u); }
    }
    if (ok && (got_a_tok != ref_a_tok || got_a_h != ref_a_h || got_b_tok != ref_b_tok || got_b_h != ref_b_h)) ok = 0;

    if (s_a) kont_seq_release_all(s_a);
    if (s_b) kont_seq_release_all(s_b);
    if (off_a) kont_offload_seq_destroy(off_a);
    if (ok && (kont_arena_live_blocks(arena) != 0u || kont_arena_dram_live_blocks(arena) != 0u)) ok = 0;
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}
