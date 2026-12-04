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

#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* =========================================================================
 * 1. Zero-Allocation Graph/Prompt N-Gram Suffix Matcher (< 5 us CPU)
 * ========================================================================= */

int32_t kont_spec_propose_ngram(const int32_t *history, uint32_t hist_len,
                                uint32_t max_w, uint32_t min_ngram,
                                int32_t *out_drafts) {
    if (!history || !out_drafts || max_w == 0u || hist_len < 4u) return 0;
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
                uint32_t take = (avail < max_w) ? avail : max_w;
                memcpy(out_drafts, history + start, (size_t)take * sizeof(int32_t));
                return (int32_t)take;
            }
        }
    }
    return 0;
}

/* Multi-branch candidate proposer (Quint Spec #8 `invUniqueOracleWinner`):
 * extracts up to `max_branches` (<= 4) candidate continuations whose leading
 * tokens are pairwise distinct so at most ONE branch matches the unique greedy
 * oracle `y_0`, enabling parallel verification across competing JSON/tool branches. */
int32_t kont_spec_propose_tree_branches(const int32_t *history, uint32_t hist_len,
                                        uint32_t max_w, uint32_t min_ngram,
                                        uint32_t max_branches,
                                        int32_t *out_branch_tokens,
                                        uint32_t *out_branch_lens) {
    if (!history || !out_branch_tokens || !out_branch_lens || max_w == 0u || max_branches == 0u || hist_len < 4u) {
        return 0;
    }
    if (max_branches > 4u) max_branches = 4u;
    if (min_ngram < 2u) min_ngram = 2u;
    uint32_t max_n = (hist_len > 7u) ? 6u : (hist_len - 2u);
    if (max_n < min_ngram) return 0;

    uint32_t found = 0u;
    int32_t seen_first[4];
    for (uint32_t n = max_n; n >= min_ngram && found < max_branches; --n) {
        const int32_t *pat = history + (hist_len - n);
        uint32_t limit = hist_len - n;
        for (int64_t pos = (int64_t)limit - 1; pos >= 0 && found < max_branches; --pos) {
            if (history[pos] != pat[0]) continue;
            if (history[pos + (int64_t)(n - 1u)] != pat[n - 1u]) continue;
            if (memcmp(history + pos, pat, (size_t)n * sizeof(int32_t)) == 0) {
                uint32_t start = (uint32_t)pos + n;
                uint32_t avail = hist_len - start;
                if (avail == 0u) continue;
                int32_t lead = history[start];
                int dup = 0;
                for (uint32_t k = 0u; k < found; ++k) {
                    if (seen_first[k] == lead) { dup = 1; break; }
                }
                if (dup) continue;
                uint32_t take = (avail < max_w) ? avail : max_w;
                seen_first[found] = lead;
                out_branch_lens[found] = take;
                memcpy(out_branch_tokens + (size_t)found * max_w,
                       history + start, (size_t)take * sizeof(int32_t));
                found++;
            }
        }
    }
    return (int32_t)found;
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
    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    int borrowed_ssm = (is_ssm && m->ssm_decoupled_pool)
        ? kont_seq_take_sole_ssm_slot(scratch, seq) : 0;

    kont_batch_reset(bc);
    if (kont_batch_push(bc, scratch, cur_pos, cur_tok, mask) < 0) {
        if (borrowed_ssm) (void)kont_seq_restore_ssm_slot(seq, scratch);
        kont_seq_release_all(scratch);
        return -1;
    }
    for (uint32_t i = 0u; i < draft_len; ++i) {
        if (kont_batch_push(bc, scratch, cur_pos + 1u + i, drafts[i], mask) < 0) {
            if (borrowed_ssm) (void)kont_seq_restore_ssm_slot(seq, scratch);
            kont_seq_release_all(scratch);
            return -1;
        }
    }

    uint32_t total_b = 1u + draft_len;
    if (is_ssm) {
        if (!kont_batch_ensure_spec_ssm_ring(bc, m, total_b)) {
            if (borrowed_ssm) (void)kont_seq_restore_ssm_slot(seq, scratch);
            kont_seq_release_all(scratch);
            return -1;
        }
        bc->spec_ssm_capture = m->ssm_decoupled_pool ? 2 : 1;
    }
    int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
    bc->spec_ssm_capture = 0;
    if (ran != (int32_t)total_b) {
        if (borrowed_ssm) (void)kont_seq_restore_ssm_slot(seq, scratch);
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
     * For Hybrid Gated DeltaNet SSM (ADR-0026, Lean Thm 120), restore exact
     * step-ring SSM snapshot `ring[accepted - 1]` into `win_blk = keep_blks - 1`
     * whenever any draft was rejected (`accepted < 1 + draft_len`). */
    uint32_t committed_kv_toks = cur_pos + accepted;
    uint32_t keep_blks = (committed_kv_toks + tpb - 1u) / tpb;
    if (keep_blks > scratch->num_blocks) keep_blks = scratch->num_blocks;
    if (is_ssm && accepted >= 1u && accepted < total_b) {
        uint32_t win_blk = (cur_pos + accepted - 1u) / tpb;
        if (!kont_hybrid_ssm_commit_spec_row(m, scratch, win_blk, bc, accepted - 1u)) {
            if (m->ssm_decoupled_pool) (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
            if (borrowed_ssm) (void)kont_seq_restore_ssm_slot(seq, scratch);
            kont_seq_release_all(scratch);
            return -1;
        }
    }
    if (is_ssm && m->ssm_decoupled_pool) {
        (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
    }

    /* Replace `seq`'s block list with retained prefix of `scratch` (O(1) segment transfer). */
    kont_seq_t *committed = kont_seq_fork_prefix(scratch, keep_blks);
    if (m->ssm_decoupled_pool && committed && committed->ssm_slot_id < 0 &&
        scratch->ssm_slot_id >= 0 && scratch->arena && scratch->arena->ssm_pool) {
        if (borrowed_ssm) {
            (void)kont_seq_restore_ssm_slot(committed, scratch);
        } else if (kont_slab_retain(scratch->arena->ssm_pool, scratch->ssm_slot_id) > 0) {
            committed->ssm_slot_id = scratch->ssm_slot_id;
        }
    }
    if (!committed) {
        if (borrowed_ssm) (void)kont_seq_restore_ssm_slot(seq, scratch);
        kont_seq_release_all(scratch);
        return -1;
    }
    kont_seq_release_all(scratch);
    if (!kont_seq_adopt(seq, committed)) {
        kont_seq_release_all(committed);
        return -1;
    }

    return (int32_t)accepted;
}

static int commit_winning_fork(kont_seq_t *dst_seq, kont_seq_t *winner, uint32_t keep_blks) {
    if (keep_blks > winner->num_blocks) keep_blks = winner->num_blocks;
    kont_seq_t *committed = kont_seq_fork_prefix(winner, keep_blks);
    if (!committed) return 0;
    if (committed->ssm_slot_id < 0 && winner->ssm_slot_id >= 0 &&
        winner->arena && winner->arena->ssm_pool) {
        if (kont_slab_retain(winner->arena->ssm_pool, winner->ssm_slot_id) > 0) {
            committed->ssm_slot_id = winner->ssm_slot_id;
        }
    }
    if (!kont_seq_adopt(dst_seq, committed)) {
        kont_seq_release_all(committed);
        return 0;
    }
    return 1;
}

/* =========================================================================
 * 2b. Multi-Branch COW Speculative Tree + 152k Bitset Co-Verifier
 *     (Quint Spec #8 & Lean Theorems 29-30)
 * ========================================================================= */

int32_t kont_engine_spec_tree_verify_step(kont_engine_t *eng,
                                          kont_batch_ctx_t *bc,
                                          kont_seq_t *seq,
                                          uint32_t cur_pos,
                                          int32_t cur_tok,
                                          const int32_t *branch_tokens,
                                          const uint32_t *branch_lens,
                                          uint32_t num_branches,
                                          uint32_t branch_stride,
                                          const kont_bitset_t *mask,
                                          int32_t deterministic_gemm,
                                          int32_t collect_logits_hash,
                                          int32_t *out_accepted_tokens,
                                          int32_t *out_winning_branch,
                                          uint64_t *out_logits_fnv64) {
    if (!eng || !bc || !seq || !out_accepted_tokens) return -1;
    if (out_winning_branch) *out_winning_branch = -1;
    const kont_model_t *m = kont_engine_model(eng);
    if (!m || m->tokens_per_block == 0u || cur_pos >= bc->max_seq_len) return -1;
    uint32_t tpb = m->tokens_per_block;

    if (!branch_tokens || !branch_lens || branch_stride == 0u) num_branches = 0u;
    if (num_branches > 4u) num_branches = 4u;

    /* Clamp branch lengths cleanly to sequence ceiling and batch budget. */
    uint32_t eff_lens[4] = {0u, 0u, 0u, 0u};
    uint32_t active_branches = 0u;
    uint32_t total_rows = 0u;
    uint32_t max_len_seq = (bc->max_seq_len > cur_pos + 1u) ? (bc->max_seq_len - 1u - cur_pos) : 0u;
    for (uint32_t b = 0u; b < num_branches; ++b) {
        uint32_t bl = branch_lens[b];
        if (bl > branch_stride) bl = branch_stride;
        if (bl > max_len_seq) bl = max_len_seq;
        if (bl == 0u) continue;
        if (total_rows + 1u + bl > bc->max_batch) {
            if (total_rows + 2u <= bc->max_batch) {
                bl = bc->max_batch - total_rows - 1u;
            } else {
                break;
            }
        }
        eff_lens[active_branches] = bl;
        total_rows += 1u + bl;
        active_branches++;
    }

    /* Fast path: zero candidate branches -> standard B=1 masked/unmasked step. */
    if (active_branches == 0u) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, seq, cur_pos, cur_tok, mask) < 0) return -1;
        if (kont_engine_batch_exec(eng, bc, deterministic_gemm, 1) != 1) return -1;
        out_accepted_tokens[0] = kont_batch_result_token(bc, 0u);
        if (collect_logits_hash && out_logits_fnv64) {
            out_logits_fnv64[0] = kont_engine_batch_logits_fnv64(eng, 0u);
        }
        return 1;
    }

    /* Fork `active_branches` O(1) COW sequences sharing all historical prefix slabs,
     * while each branch gets its own private writable tail slab (Quint Spec #8). */
    kont_seq_t *forks[4] = {NULL, NULL, NULL, NULL};
    uint32_t root_rows[4] = {0u, 0u, 0u, 0u};
    const int32_t *b_ptrs[4] = {NULL, NULL, NULL, NULL};

    uint32_t bi = 0u;
    for (uint32_t orig = 0u; orig < num_branches && bi < active_branches; ++orig) {
        uint32_t bl = branch_lens[orig];
        if (bl > branch_stride) bl = branch_stride;
        if (bl > max_len_seq) bl = max_len_seq;
        if (bl == 0u) continue;
        b_ptrs[bi] = branch_tokens + (size_t)orig * branch_stride;
        forks[bi] = kont_seq_fork(seq);
        if (!forks[bi]) {
            for (uint32_t j = 0u; j < bi; ++j) kont_seq_release_all(forks[j]);
            return -1;
        }
        bi++;
    }

    kont_batch_reset(bc);
    for (uint32_t b = 0u; b < active_branches; ++b) {
        int32_t ridx = kont_batch_push(bc, forks[b], cur_pos, cur_tok, mask);
        if (ridx < 0) {
            for (uint32_t j = 0u; j < active_branches; ++j) kont_seq_release_all(forks[j]);
            return -1;
        }
        root_rows[b] = (uint32_t)ridx;
        for (uint32_t j = 0u; j < eff_lens[b]; ++j) {
            if (kont_batch_push(bc, forks[b], cur_pos + 1u + j, b_ptrs[b][j], mask) < 0) {
                for (uint32_t k = 0u; k < active_branches; ++k) kont_seq_release_all(forks[k]);
                return -1;
            }
        }
    }

    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    if (is_ssm) {
        if (!kont_batch_ensure_spec_ssm_ring(bc, m, total_rows)) {
            for (uint32_t j = 0u; j < active_branches; ++j) kont_seq_release_all(forks[j]);
            return -1;
        }
        bc->spec_ssm_capture = 1;
    }
    int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
    bc->spec_ssm_capture = 0;
    if (ran != (int32_t)total_rows) {
        for (uint32_t j = 0u; j < active_branches; ++j) kont_seq_release_all(forks[j]);
        return -1;
    }

    /* Unique oracle verification (Lean Theorem 29): evaluate y_0 from branch 0's root row
     * and pick the unique branch (if any) whose leading token equals y_0. */
    int32_t y0 = kont_batch_result_token(bc, root_rows[0]);
    out_accepted_tokens[0] = y0;
    if (collect_logits_hash && out_logits_fnv64) {
        out_logits_fnv64[0] = kont_engine_batch_logits_fnv64(eng, root_rows[0]);
    }
    uint32_t accepted = 1u;
    int32_t win = -1;
    for (uint32_t b = 0u; b < active_branches; ++b) {
        if (b_ptrs[b][0] == y0) {
            win = (int32_t)b;
            break;
        }
    }

    if (win >= 0) {
        uint32_t wb = (uint32_t)win;
        uint32_t wlen = eff_lens[wb];
        for (uint32_t j = 0u; j < wlen; ++j) {
            uint32_t row = root_rows[wb] + 1u + j;
            int32_t yj = kont_batch_result_token(bc, row);
            if (collect_logits_hash && out_logits_fnv64) {
                out_logits_fnv64[accepted] = kont_engine_batch_logits_fnv64(eng, row);
            }
            out_accepted_tokens[accepted++] = yj;
            if (j + 1u == wlen || yj != b_ptrs[wb][j + 1u]) {
                break;
            }
        }
        if (out_winning_branch) *out_winning_branch = win;
    }

    /* Commit ONLY the winning fork (or branch 0's root KV on 0-match) and prune ALL
     * losing siblings in O(1) (Quint Spec #8 & Lean Theorem 30; ADR-0026 Lean Thm 121). */
    uint32_t commit_idx = (win >= 0) ? (uint32_t)win : 0u;
    kont_seq_t *commit_src = forks[commit_idx];
    uint32_t committed_kv_toks = cur_pos + accepted;
    uint32_t keep_blks = (committed_kv_toks + tpb - 1u) / tpb;
    int committed_ok = 1;
    if (is_ssm && accepted >= 1u && (win < 0 || accepted < 1u + eff_lens[commit_idx])) {
        uint32_t win_blk = (cur_pos + accepted - 1u) / tpb;
        uint32_t win_row = (win >= 0) ? (root_rows[commit_idx] + accepted - 1u) : root_rows[0];
        committed_ok = kont_hybrid_ssm_commit_spec_row(m, commit_src, win_blk, bc, win_row);
    }
    if (committed_ok) {
        committed_ok = commit_winning_fork(seq, commit_src, keep_blks);
    }
    for (uint32_t j = 0u; j < active_branches; ++j) {
        kont_seq_release_all(forks[j]);
    }
    return committed_ok ? (int32_t)accepted : -1;
}

/* =========================================================================
 * 3. Automated 0-ULP Bit-Exact Speculative COW Verification Conformance Oracle
 * ========================================================================= */

static uint8_t *pack_q4_soa_from_f32(const float *src, uint32_t rows, uint32_t cols) {
    if (!src || (cols & 31u) != 0u) return NULL;
    size_t qs_off = kont_q4_qs_bytes(rows, cols);
    uint8_t *buf = kont_alloc_aligned_u8(kont_q4_matrix_bytes(rows, cols));
    if (!buf) return NULL;
    uint8_t  *qs = buf;
    uint16_t *sc = (uint16_t *)(buf + qs_off);
    uint32_t nb = cols / 32u;
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t b = 0u; b < nb; ++b) {
            const float *p = src + (size_t)r * cols + (size_t)b * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float v = (p[i] < 0.0f) ? -p[i] : p[i];
                if (v > amax) amax = v;
            }
            float d = (amax > 0.0f) ? (amax / 7.0f) : 0.0f;
            float inv = (d > 0.0f) ? (1.0f / d) : 0.0f;
            size_t bi = (size_t)r * nb + b;
            sc[bi] = kont_pack_f16(d);
            uint8_t *qdst = qs + bi * 16u;
            for (uint32_t i = 0u; i < 16u; ++i) {
                int q0 = (int)(p[i * 2u + 0u] * inv + 8.5f);
                int q1 = (int)(p[i * 2u + 1u] * inv + 8.5f);
                if (q0 < 0) q0 = 0; else if (q0 > 15) q0 = 15;
                if (q1 < 0) q1 = 0; else if (q1 > 15) q1 = 15;
                qdst[i] = (uint8_t)((q0 & 0xF) | ((q1 & 0xF) << 4));
            }
        }
    }
    return buf;
}

kont_model_t *kont_build_spec_test_model(kont_dtype_t dt, uint32_t vocab_size, uint64_t seed) {
    if (dt == KONT_DTYPE_F32) {
        return kont_model_create(2u, 64u, 4u, 2u, 128u, vocab_size, 4u, seed);
    }
    kont_model_t *base = kont_model_create(2u, 256u, 4u, 2u, 256u, vocab_size, 4u, seed);
    if (!base) return NULL;
    if (dt == KONT_DTYPE_Q4_0) {
        kont_model_t *qm = kont_alloc_empty_model(2u, 256u, 4u, 2u, 256u, vocab_size, 4u);
        if (!qm) { kont_model_destroy(base); return NULL; }
        qm->weight_dtype = (uint32_t)KONT_DTYPE_Q4_0;
        qm->rms_eps = base->rms_eps;
        qm->rope_theta = base->rope_theta;
        qm->rms_final = kont_alloc_aligned_f32(256u);
        if (qm->rms_final) memcpy(qm->rms_final, base->rms_final, 256u * sizeof(float));
        qm->tok_embed_q4 = pack_q4_soa_from_f32(base->tok_embed, vocab_size, 256u);
        qm->lm_head_q4   = pack_q4_soa_from_f32(base->lm_head,   vocab_size, 256u);
        int ok = (qm->rms_final && qm->tok_embed_q4 && qm->lm_head_q4);
        for (uint32_t l = 0u; ok && l < 2u; ++l) {
            kont_layer_weights_t *sl = &base->layers[l];
            kont_layer_weights_t *dl = &qm->layers[l];
            dl->rms_att = kont_alloc_aligned_f32(256u);
            dl->rms_ffn = kont_alloc_aligned_f32(256u);
            if (dl->rms_att) memcpy(dl->rms_att, sl->rms_att, 256u * sizeof(float));
            if (dl->rms_ffn) memcpy(dl->rms_ffn, sl->rms_ffn, 256u * sizeof(float));
            dl->wq_q4     = pack_q4_soa_from_f32(sl->wq,     256u, 256u);
            dl->wk_q4     = pack_q4_soa_from_f32(sl->wk,     128u, 256u);
            dl->wv_q4     = pack_q4_soa_from_f32(sl->wv,     128u, 256u);
            dl->wo_q4     = pack_q4_soa_from_f32(sl->wo,     256u, 256u);
            dl->w_gate_q4 = pack_q4_soa_from_f32(sl->w_gate, 256u, 256u);
            dl->w_up_q4   = pack_q4_soa_from_f32(sl->w_up,   256u, 256u);
            dl->w_down_q4 = pack_q4_soa_from_f32(sl->w_down, 256u, 256u);
            if (!dl->rms_att || !dl->rms_ffn || !dl->wq_q4 || !dl->wk_q4 || !dl->wv_q4 ||
                !dl->wo_q4 || !dl->w_gate_q4 || !dl->w_up_q4 || !dl->w_down_q4) ok = 0;
        }
        kont_model_destroy(base);
        if (!ok) { kont_model_destroy(qm); return NULL; }
        return qm;
    }
    static _Atomic uint64_t s_spec_tmp_seq = 0u;
    uint64_t seq = atomic_fetch_add_explicit(&s_spec_tmp_seq, 1u, memory_order_relaxed);
    char tmp[160];
    snprintf(tmp, sizeof(tmp), "/tmp/kont-spec-parity-%ld-%llu.gguf",
             (long)getpid(), (unsigned long long)seq);
    int saved = kont_model_save_gguf(base, tmp, dt);
    kont_model_destroy(base);
    if (!saved) return NULL;
    kont_model_t *m = kont_model_load(tmp, "gguf", kont_dtype_name(dt), 4u);
    remove(tmp);
    return m;
}

int32_t kont_verify_speculative_cow_parity(const char *backend_name, int32_t dtype_int) {
    if (!backend_name || backend_name[0] == '\0') backend_name = "auto";
    kont_model_t *m = kont_build_spec_test_model((kont_dtype_t)dtype_int, 64u, 7777ULL);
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

/* =========================================================================
 * 4. Multi-Branch COW Tree + Active Bitset + Bitwise Logits FNV64 Oracle
 *    (Quint Spec #8 & Lean Theorems 29-30)
 * ========================================================================= */

int32_t kont_verify_speculative_tree_cow_parity(const char *backend_name, int32_t dtype_int) {
    if (!backend_name || backend_name[0] == '\0') backend_name = "auto";
    /* Use vocab_size = 2560 with `id % 8 != 0` allowed (popcount = 2240 > 2048)
     * so Metal exercises the full dense 0-ULP vec4/b4 LM-Head + 152k-style GPU
     * bitset argmax AND writes real non-zero FP32 logits for bitwise FNV64 comparison! */
    kont_model_t *m = kont_build_spec_test_model((kont_dtype_t)dtype_int, 2560u, 9001ULL);
    if (!m) return 0;

    uint32_t bsz = kont_model_kv_block_bytes(m);
    kont_arena_t *arena = kont_arena_create(192u, bsz);
    kont_engine_t *eng = kont_engine_create(backend_name, m, arena, 32u, 64u);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 32u, 64u);
    kont_bitset_t *mask = kont_bitset_create(m->vocab_size);
    if (!arena || !eng || !bc || !mask) {
        kont_bitset_destroy(mask);
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(eng);
        kont_arena_destroy(arena);
        kont_model_destroy(m);
        return 0;
    }
    kont_bitset_set_all(mask);
    for (uint32_t v = 0u; v < m->vocab_size; v += 8u) kont_bitset_ban(mask, v);

    kont_seq_t *s_serial = kont_seq_create(arena, 32u);
    kont_seq_t *s_tree   = kont_seq_create(arena, 32u);
    int ok = (s_serial != NULL && s_tree != NULL);

    /* 1. Serial masked B=1 reference: record BOTH token IDs AND full FP32 logit FNV64 hashes! */
    int32_t  serial_toks[17];
    uint64_t serial_hashes[16];
    serial_toks[0] = 5;
    for (uint32_t p = 0u; ok && p < 16u; ++p) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s_serial, p, serial_toks[p], mask);
        if (kont_engine_batch_exec(eng, bc, 1, 1) != 1) { ok = 0; break; }
        serial_toks[p + 1u] = kont_batch_result_token(bc, 0u);
        serial_hashes[p]    = kont_engine_batch_logits_fnv64(eng, 0u);
        if ((serial_toks[p + 1u] % 8) == 0 || serial_hashes[p] == 0ULL) { ok = 0; break; }
    }

    /* 2. Multi-branch M=3 COW tree verify WITH active bitset mask:
     *    - Round 0: Branch 1 wins completely (branches 0 & 2 pruned!)
     *    - Round 1: Branch 2 wins partially (2 tokens match, 3rd mismatches!)
     *    - Round 2: ALL 3 branches miss (0-match fallback commits bonus token!) */
    int32_t tree_toks[24];
    tree_toks[0] = 5;
    uint32_t pos = 0u, round = 0u;
    while (ok && pos < 16u) {
        uint32_t w = 3u;
        if (pos + w > 15u) w = (pos < 15u) ? (15u - pos) : 0u;
        int32_t btoks[3 * 3];
        uint32_t blens[3] = {w, w, w};
        for (uint32_t b = 0u; b < 3u; ++b) {
            for (uint32_t j = 0u; j < w; ++j) {
                int32_t truth = serial_toks[pos + 1u + j];
                int32_t wrong = (truth + (int32_t)(b * 5u + 2u)) % (int32_t)m->vocab_size;
                if (round == 0u && b == 1u) {
                    btoks[b * 3u + j] = truth;
                } else if (round == 1u && b == 2u) {
                    btoks[b * 3u + j] = (j < 2u) ? truth : wrong;
                } else {
                    btoks[b * 3u + j] = wrong;
                }
            }
        }
        int32_t out_t[8];
        uint64_t out_h[8];
        int32_t win = -1;
        int32_t acc = kont_engine_spec_tree_verify_step(
            eng, bc, s_tree, pos, tree_toks[pos],
            btoks, blens, (w > 0u) ? 3u : 0u, 3u,
            mask, 1, 1, out_t, &win, out_h);
        if (acc <= 0) { ok = 0; break; }
        if (round == 0u && w == 3u && win != 1) { ok = 0; break; }
        if (round == 1u && w == 3u && win != 2) { ok = 0; break; }
        for (int32_t j = 0; j < acc && pos < 16u; ++j) {
            tree_toks[pos + 1u] = out_t[j];
            if (tree_toks[pos + 1u] != serial_toks[pos + 1u]) { ok = 0; break; }
            if (out_h[j] != serial_hashes[pos]) { ok = 0; break; }
            pos++;
        }
        round++;
    }

    kont_seq_release_all(s_serial);
    kont_seq_release_all(s_tree);
    /* Exact zero-leak verification across all pruned sibling branches (Lean Thm 30). */
    if (kont_arena_live_blocks(arena) != 0u) ok = 0;

    kont_bitset_destroy(mask);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}
