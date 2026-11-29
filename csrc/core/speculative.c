/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Graph-Guided Prompt/DAG N-Gram Speculative Draft Proposer & Single-Pass
 * 0-ULP Batched COW Tree Verification Engine (ADR-0006 Step C & ADR-0008 M3).
 *
 * Formally backed by Lean 4 Theorems 18 (`speculative_cow_verify_equivalence`)
 * and 26 (`speculative_cow_tree_accept_reject_conservation`), plus Quint Spec #7
 * (`smp_speculative_cow_pipeline.qnt`).
 *
 * Guarantees:
 *   1. ZERO separate draft model weights or VRAM overhead.
 *   2. Exact bit-for-bit (`memcmp == 0`) 0-ULP output identity with serial B=1
 *      greedy decoding across arbitrary draft lengths and block boundaries.
 *   3. Exact O(1) COW slab conservation (`kont_seq_fork` + `kont_seq_fork_prefix`),
 *      releasing every rejected speculative tail slab back to refcount 0.
 */

#include "kont_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * 1. Zero-Allocation Graph/Prompt N-Gram Suffix Matcher (< 5 us CPU)
 * ========================================================================= */

int32_t kont_spec_propose_ngram(const int32_t *history, uint32_t hist_len,
                                uint32_t max_k, uint32_t min_ngram,
                                int32_t *out_drafts) {
    if (!history || !out_drafts || max_k == 0u || hist_len < 4u) return 0;
    if (min_ngram < 2u) min_ngram = 2u;
    uint32_t max_n = (hist_len > 7u) ? 6u : (hist_len - 2u);
    if (max_n < min_ngram) return 0;

    /* Search longest suffix n-gram first, scanning backwards from most recent
     * occurrence (Agent-Core C4 DAG recency bias: latest tool/schema nodes first). */
    for (uint32_t n = max_n; n >= min_ngram; --n) {
        const int32_t *pat = history + (hist_len - n);
        uint32_t limit = hist_len - n;
        for (int64_t pos = (int64_t)limit - 1; pos >= 0; --pos) {
            if (history[pos] != pat[0]) continue;
            if (history[pos + (int64_t)(n - 1u)] != pat[n - 1u]) continue;
            if (memcmp(history + pos, pat, (size_t)n * sizeof(int32_t)) == 0) {
                uint32_t start = (uint32_t)pos + n;
                uint32_t avail = hist_len - start;
                if (avail == 0u) continue;
                uint32_t take = (avail < max_k) ? avail : max_k;
                memcpy(out_drafts, history + start, (size_t)take * sizeof(int32_t));
                return (int32_t)take;
            }
        }
    }
    return 0;
}

/* =========================================================================
 * 2. Single-Pass Batched 0-ULP Speculative COW Verification (Lean Thms 18 & 26)
 * ========================================================================= */

int32_t kont_engine_spec_verify_step(kont_engine_t *eng,
                                     kont_batch_ctx_t *bc,
                                     kont_seq_t *seq,
                                     uint32_t cur_pos,
                                     int32_t cur_tok,
                                     const int32_t *drafts,
                                     uint32_t draft_len,
                                     const kont_bitset_t *mask,
                                     int32_t deterministic_gemm,
                                     int32_t *out_accepted_tokens) {
    if (!eng || !bc || !seq || !out_accepted_tokens) return -1;
    const kont_model_t *m = kont_engine_model(eng);
    if (!m) return -1;
    uint32_t tpb = m->tokens_per_block;
    if (tpb == 0u) return -1;

    /* Clamp draft_len cleanly to batch capacity and sequence ceiling. */
    if (!drafts) draft_len = 0u;
    if (draft_len + 1u > bc->max_batch) {
        draft_len = (bc->max_batch > 1u) ? (bc->max_batch - 1u) : 0u;
    }
    if (cur_pos >= bc->max_seq_len) return -1;
    if (cur_pos + draft_len >= bc->max_seq_len) {
        draft_len = bc->max_seq_len - 1u - cur_pos;
    }

    /* Fast path when zero drafts proposed: standard B=1 decode step. */
    if (draft_len == 0u) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, seq, cur_pos, cur_tok, mask) < 0) return -1;
        if (kont_engine_batch_exec(eng, bc, deterministic_gemm, 1) != 1) return -1;
        out_accepted_tokens[0] = kont_batch_result_token(bc, 0u);
        return 1;
    }

    /* Stage speculative batch on a zero-copy COW fork so rejected tail blocks
     * never pollute `seq` and can be reclaimed in O(1) (Quint Spec #7). */
    kont_seq_t *scratch = kont_seq_fork(seq);
    if (!scratch) return -1;

    kont_batch_reset(bc);
    if (kont_batch_push(bc, scratch, cur_pos, cur_tok, mask) < 0) {
        kont_seq_release_all(scratch);
        return -1;
    }
    for (uint32_t i = 0u; i < draft_len; ++i) {
        if (kont_batch_push(bc, scratch, cur_pos + 1u + i, drafts[i], mask) < 0) {
            kont_seq_release_all(scratch);
            return -1;
        }
    }

    uint32_t total_b = 1u + draft_len;
    int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
    if (ran != (int32_t)total_b) {
        kont_seq_release_all(scratch);
        return -1;
    }

    /* Exact greedy 0-ULP verification loop (Lean Theorem 18 `specVerify`):
     * Always accept at least 1 token (`y_0`, the exact bonus/correction token). */
    uint32_t accepted = 0u;
    for (uint32_t i = 0u; i <= draft_len; ++i) {
        int32_t y_i = kont_batch_result_token(bc, i);
        out_accepted_tokens[accepted++] = y_i;
        if (i == draft_len || y_i != drafts[i]) {
            break;
        }
    }

    /* Retain ONLY blocks needed for positions `0 .. (cur_pos + accepted - 1)`!
     * Wait: `accepted` tokens were produced for positions `cur_pos .. cur_pos + accepted - 1`:
     *   - KV at `cur_pos` (for `cur_tok`) through `cur_pos + accepted - 1` (for `drafts[accepted - 2]`
     *     when `accepted >= 2`) are 100% exact and committed.
     *   - The final accepted token `out_accepted_tokens[accepted - 1]` will be fed as
     *     input at `cur_pos + accepted` on the next step!
     * Therefore committed KV covers `cur_pos + accepted` positions (`0 .. cur_pos + accepted - 1`),
     * requiring `keep_blks = (cur_pos + accepted + tpb - 1) / tpb` blocks! */
    uint32_t committed_kv_toks = cur_pos + accepted;
    uint32_t keep_blks = (committed_kv_toks + tpb - 1u) / tpb;
    if (keep_blks > scratch->num_blocks) keep_blks = scratch->num_blocks;

    /* Replace `seq`'s block list with retained prefix of `scratch` (atomic zero-leak transfer). */
    kont_seq_t *committed = kont_seq_fork_prefix(scratch, keep_blks);
    kont_seq_release_all(scratch);
    if (!committed) return -1;

    /* Release old slabs held by `seq` and adopt `committed`'s block_ids directly. */
    for (uint32_t b = 0u; b < seq->num_blocks; ++b) {
        if (seq->block_ids[b] >= 0) {
            kont_slab_release(seq->arena, seq->block_ids[b]);
        }
    }
    if (committed->num_blocks > seq->max_blocks) {
        int32_t *nb = (int32_t *)realloc(seq->block_ids, (size_t)committed->num_blocks * sizeof(int32_t));
        if (!nb) {
            seq->num_blocks = 0u;
            kont_seq_release_all(committed);
            return -1;
        }
        seq->block_ids = nb;
        seq->max_blocks = committed->num_blocks;
    }
    memcpy(seq->block_ids, committed->block_ids, (size_t)committed->num_blocks * sizeof(int32_t));
    seq->num_blocks = committed->num_blocks;
    /* Transfer ownership of refcounts directly from `committed` to `seq` without double-release. */
    committed->num_blocks = 0u;
    kont_seq_release_all(committed);

    return (int32_t)accepted;
}

/* =========================================================================
 * 3. Automated 0-ULP Bit-Exact Speculative COW Verification Conformance Oracle
 * ========================================================================= */

int32_t kont_verify_speculative_cow_parity(const char *backend_name, int32_t dtype_int) {
    if (!backend_name || backend_name[0] == '\0') backend_name = "auto";
    kont_dtype_t dt = (kont_dtype_t)dtype_int;
    kont_model_t *m = NULL;
    if (dt == KONT_DTYPE_F32) {
        m = kont_model_create(2u, 64u, 4u, 2u, 128u, 64u, 4u, 7777ULL);
    } else {
        /* Build a tiny GGUF roundtrip model in target dtype (F16/Q4_0/BF16/etc.). */
        kont_model_t *base = kont_model_create(2u, 256u, 4u, 2u, 256u, 64u, 4u, 7777ULL);
        if (!base) return 0;
        const char *tmp = "/tmp/kont-spec-parity.gguf";
        int saved = kont_model_save_gguf(base, tmp, dt);
        kont_model_destroy(base);
        if (!saved) return 0;
        m = kont_model_load(tmp, "gguf", kont_dtype_name(dt), 4u);
        remove(tmp);
    }
    if (!m) return 0;

    uint32_t bsz = kont_model_kv_block_bytes(m);
    kont_arena_t *arena = kont_arena_create(128u, bsz);
    kont_engine_t *eng = kont_engine_create(backend_name, m, arena, 16u, 64u);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 16u, 64u);
    if (!arena || !eng || !bc) {
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(eng);
        kont_arena_destroy(arena);
        kont_model_destroy(m);
        return 0;
    }

    kont_seq_t *s_serial = kont_seq_create(arena, 32u);
    kont_seq_t *s_spec   = kont_seq_create(arena, 32u);
    int ok = (s_serial != NULL && s_spec != NULL);

    /* 1. Serial B=1 greedy reference for 16 steps across 4 KV slab boundaries (tpb=4). */
    int32_t serial_toks[17];
    serial_toks[0] = 3;
    for (uint32_t p = 0u; ok && p < 16u; ++p) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s_serial, p, serial_toks[p], NULL);
        if (kont_engine_batch_exec(eng, bc, 1, 1) != 1) { ok = 0; break; }
        serial_toks[p + 1u] = kont_batch_result_token(bc, 0u);
    }

    /* 2. Speculative COW verify with a mix of exact, partial-match, and all-wrong drafts! */
    int32_t spec_toks[24];
    spec_toks[0] = 3;
    uint32_t pos = 0u;
    uint32_t round = 0u;
    while (ok && pos < 16u) {
        int32_t drafts[4];
        uint32_t dlen = 4u;
        if (pos + dlen > 15u) dlen = (pos < 15u) ? (15u - pos) : 0u;
        if (round == 0u) {
            /* Partial match: 2 right, 3rd wrong (forces mid-window COW rollback!) */
            for (uint32_t i = 0u; i < dlen; ++i) {
                drafts[i] = (i < 2u) ? serial_toks[pos + 1u + i] : ((serial_toks[pos + 1u + i] + 7) % 64);
            }
        } else if (round == 1u) {
            /* Full 100% match across slab boundary! */
            for (uint32_t i = 0u; i < dlen; ++i) drafts[i] = serial_toks[pos + 1u + i];
        } else {
            /* Complete mismatch on first draft (must still advance by exact bonus token!) */
            for (uint32_t i = 0u; i < dlen; ++i) drafts[i] = (serial_toks[pos + 1u + i] + 13) % 64;
        }
        int32_t out[8];
        int32_t acc = kont_engine_spec_verify_step(eng, bc, s_spec, pos, spec_toks[pos],
                                                   drafts, dlen, NULL, 1, out);
        if (acc <= 0) { ok = 0; break; }
        for (int32_t j = 0; j < acc && pos < 16u; ++j) {
            spec_toks[pos + 1u] = out[j];
            if (spec_toks[pos + 1u] != serial_toks[pos + 1u]) { ok = 0; break; }
            pos++;
        }
        round++;
    }

    /* 3. Verify next-step logit FNV64 hash is bit-for-bit identical after speculative commits! */
    if (ok) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s_serial, 16u, serial_toks[16], NULL);
        kont_batch_push(bc, s_spec,   16u, spec_toks[16],   NULL);
        if (kont_engine_batch_exec(eng, bc, 1, 1) != 2 ||
            kont_engine_batch_logits_fnv64(eng, 0u) != kont_engine_batch_logits_fnv64(eng, 1u)) {
            ok = 0;
        }
    }

    kont_seq_release_all(s_serial);
    kont_seq_release_all(s_spec);
    /* Exact zero-leak verification (Lean Theorem 26 & Quint Spec #7). */
    if (kont_arena_live_blocks(arena) != 0u) ok = 0;

    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}
