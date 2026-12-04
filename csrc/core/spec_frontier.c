/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0071 Step 1 (Stage XXI-1): Unified SpecFrontier Forest Verification &
 * Stride-S Sparse Hybrid-SSM Commit/Replay Engine (`csrc/core/spec_frontier.c`).
 *
 * Consolidates & replaces legacy `speculative.c`, `spec_tree.c`, and
 * `spec_tree_verify.c` into one canonical forest primitive with:
 *   - BUG A fix: zero-copy `is_tail` fast path gated on `bc->spec_ssm_seq_mutated`
 *   - BUG B fix: unconditional `kont_batch_advise_spec_ssm_ring_idle(bc, m, 0)` on exit
 *   - BUG C fix: fail-closed `-2` after any in-place borrowed or partial KV mutation
 *   - Stride-S (`S=4` default on decoupled SSM) sparse checkpointing + 0-ULP replay
 */

#include "kont_internal.h"
#include "kont_abi_spec_frontier.h"
#include "kont_spec_policy.h"
#include "looped_depth.h"
#include "spec_tree.h"
#include "qwen35_ops.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* =========================================================================
 * 1. Unified SpecFrontier Forest Construction & Causal Validation
 * ========================================================================= */

void kont_spec_frontier_init(kont_spec_frontier_t *f, uint32_t stride_s) {
    if (!f) return;
    memset(f, 0, sizeof(*f));
    f->stride_s = (stride_s >= 2u) ? stride_s : 1u;
}

int32_t kont_spec_frontier_add_node(kont_spec_frontier_t *f, int32_t parent_idx,
                                    uint32_t req_id, uint32_t pos, int32_t token_id,
                                    uint8_t entry_stage, uint8_t target_pass) {
    if (!f || f->finalized || f->n_nodes >= KONT_SPEC_FRONTIER_MAX_NODES) return -1;
    if (req_id >= KONT_SPEC_FRONTIER_MAX_REQS) return -1;
    uint32_t depth = 0u;
    uint64_t amask = 0ULL;
    const uint32_t idx = f->n_nodes;
    if (parent_idx == -1) {
        amask = (1ULL << idx);
    } else {
        if (parent_idx < 0 || (uint32_t)parent_idx >= idx) return -1;
        const uint32_t p = (uint32_t)parent_idx;
        /* Strict same-request parent edge isolation (Lean Thm 1). */
        if (f->req_id[p] != req_id) return -1;
        if (pos != f->pos[p] + 1u) return -1;
        depth = f->depth[p] + 1u;
        if (depth > KONT_SPEC_FRONTIER_MAX_DEPTH) return -1;
        if (!f->is_leaf[p]) f->is_tree = 1u;
        f->is_leaf[p] = 0u;
        amask = f->ancestor_mask[p] | (1ULL << idx);
    }
    f->token_id[idx]      = token_id;
    f->parent[idx]        = parent_idx;
    f->req_id[idx]        = req_id;
    f->pos[idx]           = pos;
    f->depth[idx]         = depth;
    f->entry_stage[idx]   = entry_stage;
    f->target_pass[idx]   = target_pass;
    f->is_leaf[idx]       = 1u;
    f->ancestor_mask[idx] = amask;
    f->n_nodes            = idx + 1u;
    if (depth > f->max_depth) f->max_depth = depth;
    if (req_id + 1u > f->n_reqs) f->n_reqs = req_id + 1u;
    return (int32_t)idx;
}

int kont_spec_frontier_finalize(kont_spec_frontier_t *f) {
    if (!f || f->n_nodes == 0u || f->n_nodes > KONT_SPEC_FRONTIER_MAX_NODES) return 0;
    uint32_t counts[KONT_SPEC_FRONTIER_MAX_DEPTH + 1u];
    memset(counts, 0, sizeof(counts));
    uint32_t max_d = 0u;
    for (uint32_t i = 0u; i < f->n_nodes; ++i) {
        int32_t p = f->parent[i];
        if (p == -1) {
            if (f->depth[i] != 0u) return 0;
            f->ancestor_mask[i] = (1ULL << i);
        } else {
            if (p < 0 || (uint32_t)p >= i) return 0;
            uint32_t pu = (uint32_t)p;
            if (f->req_id[pu] != f->req_id[i]) return 0;
            if (f->pos[i] != f->pos[pu] + 1u) return 0;
            uint32_t d = f->depth[pu] + 1u;
            if (d != f->depth[i] || d > KONT_SPEC_FRONTIER_MAX_DEPTH) return 0;
            f->ancestor_mask[i] = f->ancestor_mask[pu] | (1ULL << i);
        }
        counts[f->depth[i]]++;
        if (f->depth[i] > max_d) max_d = f->depth[i];
    }
    f->max_depth = max_d;
    uint32_t off = 0u;
    for (uint32_t d = 0u; d <= max_d; ++d) { f->level_off[d] = off; off += counts[d]; }
    f->level_off[max_d + 1u] = off;
    uint32_t cur[KONT_SPEC_FRONTIER_MAX_DEPTH + 1u];
    memcpy(cur, f->level_off, (size_t)(max_d + 1u) * sizeof(uint32_t));
    for (uint32_t i = 0u; i < f->n_nodes; ++i) f->level_nodes[cur[f->depth[i]]++] = i;
    f->finalized = 1;
    return 1;
}

/* =========================================================================
 * 2. Canonical O(1) COW Prefix Adopt & Sparse SSM Commit / Coalesced Replay
 * ========================================================================= */

int kont_spec_frontier_adopt_fork(kont_seq_t *dst_seq, kont_seq_t *scratch,
                                  uint32_t keep_blks, int borrowed_ssm) {
    if (!dst_seq || !scratch) return 0;
    if (keep_blks > scratch->num_blocks) keep_blks = scratch->num_blocks;
    kont_seq_t *committed = kont_seq_fork_prefix(scratch, keep_blks);
    if (!committed) return 0;
    if (committed->ssm_slot_id < 0 && scratch->ssm_slot_id >= 0 &&
        scratch->arena && scratch->arena->ssm_pool) {
        if (borrowed_ssm) {
            (void)kont_seq_restore_ssm_slot(committed, scratch);
        } else if (kont_slab_retain(scratch->arena->ssm_pool, scratch->ssm_slot_id) > 0) {
            committed->ssm_slot_id = scratch->ssm_slot_id;
        }
    }
    if (!kont_seq_adopt(dst_seq, committed)) {
        kont_seq_release_all(committed);
        return 0;
    }
    return 1;
}

int kont_spec_frontier_commit_chain_ssm_sparse(const kont_model_t *m,
                                               kont_seq_t *scratch,
                                               uint32_t cur_pos,
                                               const kont_batch_ctx_t *bc,
                                               uint32_t row_off,
                                               uint32_t chain_len,
                                               uint32_t accepted,
                                               uint32_t ckpt_base,
                                               uint32_t stride,
                                               int tail_skip,
                                               const int32_t *drafts,
                                               kont_spec_frontier_replay_t *out_replay) {
    if (out_replay) memset(out_replay, 0, sizeof(*out_replay));
    if (!m || !scratch || !bc || m->tokens_per_block == 0u) return 0;
    if (m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || m->ssm_n_layers == 0u) return 1;
    if (accepted == 0u || accepted > chain_len) return 0;

    const uint32_t k = accepted - 1u;
    /* Full acceptance with in-place sole-owner mutation keeps live SSM slot directly. */
    if (tail_skip && bc->spec_ssm_seq_mutated != 0u && accepted == chain_len) {
        return 1;
    }
    const uint32_t tpb = m->tokens_per_block;
    if (stride <= 1u) {
        if (accepted == chain_len && m->ssm_decoupled_pool && bc->spec_ssm_seq_mutated != 0u) {
            return 1;
        }
        uint32_t win_blk = (cur_pos + k) / tpb;
        return kont_hybrid_ssm_commit_ring_slot(m, scratch, win_blk, bc, row_off + k, 1, row_off + k) != 0;
    }

    const uint32_t q      = k / stride;
    const uint32_t anchor = q * stride;
    const uint32_t replay = k - anchor;
    const uint32_t rslot  = ckpt_base + q;
    const uint32_t ablk   = (cur_pos + anchor) / tpb;
    if (!kont_hybrid_ssm_commit_ring_slot(m, scratch, ablk, bc, rslot, 0, row_off + anchor)) {
        return 0;
    }
    if (replay > 0u) {
        if (!drafts || !out_replay) return 0;
        out_replay->seq       = scratch;
        out_replay->start_pos = cur_pos + anchor + 1u;
        out_replay->tokens    = drafts + anchor; /* draft[j] sits at cur_pos + 1 + j */
        out_replay->count     = replay;
    }
    return 1;
}

int kont_spec_frontier_exec_replay(kont_engine_t *eng,
                                   kont_batch_ctx_t *bc,
                                   const kont_spec_frontier_replay_t *items,
                                   uint32_t n_items,
                                   int32_t deterministic_gemm) {
    if (n_items == 0u) return 1;
    if (!eng || !bc || !items) return 0;
    uint32_t idx = 0u;
    while (idx < n_items) {
        kont_batch_reset(bc);
        uint32_t pushed = 0u;
        while (idx < n_items) {
            const kont_spec_frontier_replay_t *it = &items[idx];
            if (it->count == 0u) { idx++; continue; }
            if (!it->seq || !it->tokens || it->count > bc->max_batch) return 0;
            if (pushed + it->count > bc->max_batch) break;
            for (uint32_t j = 0u; j < it->count; ++j) {
                if (kont_batch_push(bc, it->seq, it->start_pos + j, it->tokens[j], NULL) < 0) {
                    return 0;
                }
            }
            pushed += it->count;
            idx++;
        }
        if (pushed == 0u) break;
        const uint8_t prev_stage = bc->looped_stage_mode;
        bc->looped_stage_mode = 0u;
        bc->spec_ssm_capture  = 0;
        int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 0);
        bc->looped_stage_mode = prev_stage;
        if (ran != (int32_t)pushed) return 0;
    }
    return 1;
}

/* =========================================================================
 * 3. Spec-Tree Topology (Single-Request Specialization of SpecFrontier)
 * ========================================================================= */

void kont_spec_tree_init(kont_spec_tree_t *t, int32_t root_token) {
    if (!t) return;
    memset(t, 0, sizeof(*t));
    t->n_nodes = 1u;
    t->parent[0] = -1;
    t->token[0] = root_token;
    t->is_leaf[0] = 1u;
    t->ancestor_mask[0] = 1ULL;
}

int32_t kont_spec_tree_add_node(kont_spec_tree_t *t, int32_t parent_idx, int32_t token_id) {
    if (!t || t->finalized || t->n_nodes == 0u || t->n_nodes >= KONT_SPEC_TREE_MAX_NODES) return -1;
    if (parent_idx < 0 || (uint32_t)parent_idx >= t->n_nodes) return -1;
    const uint32_t p = (uint32_t)parent_idx;
    const uint32_t nd = t->depth[p] + 1u;
    if (nd > KONT_SPEC_TREE_MAX_DEPTH) return -1;
    const uint32_t idx = t->n_nodes++;
    t->parent[idx] = parent_idx;
    t->token[idx] = token_id;
    t->depth[idx] = nd;
    t->is_leaf[idx] = 1u;
    t->is_leaf[p] = 0u;
    t->ancestor_mask[idx] = t->ancestor_mask[p] | (1ULL << idx);
    if (nd > t->max_depth) t->max_depth = nd;
    return (int32_t)idx;
}

int kont_spec_tree_finalize(kont_spec_tree_t *t) {
    if (!t || t->n_nodes == 0u || t->n_nodes > KONT_SPEC_TREE_MAX_NODES) return 0;
    if (t->parent[0] != -1 || t->depth[0] != 0u) return 0;
    kont_spec_frontier_t f;
    kont_spec_frontier_init(&f, 1u);
    if (kont_spec_frontier_add_node(&f, -1, 0u, 0u, t->token[0], 0u, 1u) != 0) return 0;
    for (uint32_t i = 1u; i < t->n_nodes; ++i) {
        int32_t p = t->parent[i];
        if (p < 0 || (uint32_t)p >= i) return 0;
        if (kont_spec_frontier_add_node(&f, p, 0u, t->depth[p] + 1u, t->token[i], 0u, 1u) != (int32_t)i) {
            return 0;
        }
        if (f.depth[i] != t->depth[i]) return 0;
    }
    if (!kont_spec_frontier_finalize(&f)) return 0;
    t->max_depth = f.max_depth;
    memcpy(t->ancestor_mask, f.ancestor_mask, (size_t)t->n_nodes * sizeof(uint64_t));
    memcpy(t->level_off, f.level_off, (size_t)(t->max_depth + 2u) * sizeof(uint32_t));
    memcpy(t->level_nodes, f.level_nodes, (size_t)t->n_nodes * sizeof(uint32_t));
    t->finalized = 1;
    return 1;
}

int kont_spec_tree_eval_ssm_depth_parallel(const kont_spec_tree_t *t, uint32_t state_dim,
                                           const float *live_init_state, const float *node_decay,
                                           const float *node_k, const float *node_v,
                                           const float *node_q, float *ssm_ring, float *node_out) {
    if (!t || !t->finalized || state_dim == 0u || !live_init_state || !node_decay ||
        !node_k || !node_v || !node_q || !ssm_ring || !node_out) return 0;
    const size_t mat_elems = (size_t)state_dim * (size_t)state_dim;
    for (uint32_t d = 0u; d <= t->max_depth; ++d) {
        for (uint32_t idx = t->level_off[d]; idx < t->level_off[d + 1u]; ++idx) {
            const uint32_t u = t->level_nodes[idx];
            const int32_t  p = t->parent[u];
            const float *src_s = (p < 0) ? live_init_state : (ssm_ring + (size_t)p * mat_elems);
            float       *dst_s = ssm_ring + (size_t)u * mat_elems;
            const float  g     = node_decay[u];
            const float *ku = node_k + (size_t)u * state_dim;
            const float *vu = node_v + (size_t)u * state_dim;
            const float *qu = node_q + (size_t)u * state_dim;
            float       *ou = node_out + (size_t)u * state_dim;
            for (uint32_t r = 0u; r < state_dim; ++r) {
                const float *srow = src_s + (size_t)r * state_dim;
                float       *drow = dst_s + (size_t)r * state_dim;
                const float  vr   = vu[r];
                float acc = 0.0f;
                for (uint32_t c = 0u; c < state_dim; ++c) {
                    float val = fmaf(vr, ku[c], g * srow[c]);
                    drow[c] = val;
                    acc = fmaf(val, qu[c], acc);
                }
                ou[r] = acc;
            }
        }
    }
    return 1;
}

int kont_spec_tree_extract_winning_path(const kont_spec_tree_t *t, const int32_t *target_next,
                                        kont_spec_tree_commit_t *out) {
    if (!t || !t->finalized || !target_next || !out) return 0;
    memset(out, 0, sizeof(*out));
    uint32_t lin_cur = 0u, lin_acc = 1u;
    for (;;) {
        int32_t fc = -1;
        for (uint32_t c = lin_cur + 1u; c < t->n_nodes; ++c) {
            if (t->parent[c] == (int32_t)lin_cur) { fc = (int32_t)c; break; }
        }
        if (fc < 0 || t->token[fc] != target_next[lin_cur]) break;
        lin_cur = (uint32_t)fc;
        lin_acc++;
    }
    out->linear_branch0_accepted = lin_acc;
    uint32_t cur = 0u, plen = 0u, n_tok = 0u;
    out->path_nodes[plen++] = 0u;
    for (;;) {
        const int32_t want = target_next[cur];
        int32_t mc = -1;
        for (uint32_t c = cur + 1u; c < t->n_nodes; ++c) {
            if (t->parent[c] == (int32_t)cur && t->token[c] == want) { mc = (int32_t)c; break; }
        }
        if (mc < 0) { out->committed_tokens[n_tok++] = want; break; }
        out->committed_tokens[n_tok++] = t->token[mc];
        cur = (uint32_t)mc;
        out->path_nodes[plen++] = cur;
    }
    out->winning_node = cur;
    out->path_len = plen;
    out->n_accepted = n_tok;
    return 1;
}

/* =========================================================================
 * 4. N-Gram Suffix Proposers (Lineage DraftProvider Helpers)
 * ========================================================================= */

int32_t kont_spec_propose_ngram(const int32_t *history, uint32_t hist_len,
                                uint32_t max_w, uint32_t min_ngram, int32_t *out_drafts) {
    if (!history || !out_drafts || max_w == 0u || hist_len < 4u) return 0;
    kont_spec_policy_t sp;
    kont_spec_policy_active(&sp);
    if (min_ngram < sp.min_ngram) min_ngram = sp.min_ngram;
    uint32_t max_n = (hist_len > sp.max_ngram + 1u) ? sp.max_ngram : (hist_len - 2u);
    if (max_n < min_ngram) return 0;
    for (uint32_t n = max_n; n >= min_ngram; --n) {
        const int32_t *pat = history + (hist_len - n);
        uint32_t limit = hist_len - n;
        for (int64_t pos = (int64_t)limit - 1; pos >= 0; --pos) {
            if (history[pos] != pat[0] || history[pos + (int64_t)(n - 1u)] != pat[n - 1u]) continue;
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

int32_t kont_spec_propose_tree_branches(const int32_t *history, uint32_t hist_len,
                                        uint32_t max_w, uint32_t min_ngram, uint32_t max_branches,
                                        int32_t *out_branch_tokens, uint32_t *out_branch_lens) {
    if (!history || !out_branch_tokens || !out_branch_lens ||
        max_w == 0u || max_branches == 0u || hist_len < 4u) return 0;
    if (max_branches > 4u) max_branches = 4u;
    kont_spec_policy_t sp;
    kont_spec_policy_active(&sp);
    if (min_ngram < sp.min_ngram) min_ngram = sp.min_ngram;
    uint32_t max_n = (hist_len > sp.max_ngram + 1u) ? sp.max_ngram : (hist_len - 2u);
    if (max_n < min_ngram) return 0;
    uint32_t found = 0u;
    int32_t seen[4];
    for (uint32_t n = max_n; n >= min_ngram && found < max_branches; --n) {
        const int32_t *pat = history + (hist_len - n);
        uint32_t limit = hist_len - n;
        for (int64_t pos = (int64_t)limit - 1; pos >= 0 && found < max_branches; --pos) {
            if (history[pos] != pat[0] || history[pos + (int64_t)(n - 1u)] != pat[n - 1u]) continue;
            if (memcmp(history + pos, pat, (size_t)n * sizeof(int32_t)) == 0) {
                uint32_t start = (uint32_t)pos + n;
                uint32_t avail = hist_len - start;
                if (avail == 0u) continue;
                int32_t lead = history[start];
                int dup = 0;
                for (uint32_t k = 0u; k < found; ++k) if (seen[k] == lead) { dup = 1; break; }
                if (dup) continue;
                uint32_t take = (avail < max_w) ? avail : max_w;
                seen[found] = lead;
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
 * 5. Linear, Multi-Branch, and Parent-Indexed Zero-Clone Tree Verification
 * ========================================================================= */

int32_t kont_engine_spec_verify_step(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq,
                                     uint32_t cur_pos, int32_t cur_tok, const int32_t *drafts,
                                     uint32_t draft_len, const kont_bitset_t *mask,
                                     int32_t deterministic_gemm, int32_t *out_accepted_tokens) {
    if (!eng || !bc || !seq || !out_accepted_tokens) return -1;
    const kont_model_t *m = kont_engine_model(eng);
    if (!m || m->tokens_per_block == 0u || cur_pos >= bc->max_seq_len) return -1;
    const uint32_t tpb = m->tokens_per_block;

    if (!drafts) draft_len = 0u;
    if (draft_len + 1u > bc->max_batch) draft_len = (bc->max_batch > 1u) ? (bc->max_batch - 1u) : 0u;
    if (cur_pos + draft_len >= bc->max_seq_len) draft_len = bc->max_seq_len - 1u - cur_pos;

    if (draft_len == 0u) {
        kont_batch_reset(bc);
        if (kont_batch_push(bc, seq, cur_pos, cur_tok, mask) < 0) return -1;
        if (kont_engine_batch_exec(eng, bc, deterministic_gemm, 1) != 1) return -1;
        out_accepted_tokens[0] = kont_batch_result_token(bc, 0u);
        return 1;
    }

    kont_seq_t *scratch = kont_seq_fork(seq);
    if (!scratch) return -1;
    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    const int dec = (m->ssm_decoupled_pool != 0u);
    int borrowed_ssm = (is_ssm && dec) ? kont_seq_take_sole_ssm_slot(scratch, seq) : 0;
    int mutated = 0;

    kont_batch_reset(bc);
    if (kont_batch_push(bc, scratch, cur_pos, cur_tok, mask) < 0) goto fail;
    for (uint32_t i = 0u; i < draft_len; ++i) {
        if (kont_batch_push(bc, scratch, cur_pos + 1u + i, drafts[i], mask) < 0) goto fail;
    }

    const uint32_t total_b = 1u + draft_len;
    kont_spec_policy_t sp;
    kont_spec_policy_active(&sp);
    const uint32_t stride = (is_ssm && dec && total_b >= sp.ssm_stride_low)
        ? ((total_b > sp.ssm_stride_thresh) ? sp.ssm_stride_high : sp.ssm_stride_low) : 1u;
    const int tail_skip = (is_ssm && dec) ? 1 : 0;
    if (is_ssm) {
        uint32_t need_slots = (stride >= 2u)
            ? kont_ssm_chain_n_ckpt(total_b, stride, tail_skip) : total_b;
        if (need_slots > 0u && !kont_batch_ensure_spec_ssm_ring(bc, m, need_slots)) goto fail;
        bc->spec_ssm_capture = (need_slots > 0u)
            ? kont_ssm_pack_capture(tail_skip ? 2 : 1, stride) : 0;
    }
    mutated = borrowed_ssm;
    int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
    bc->spec_ssm_capture = 0;
    if (ran != (int32_t)total_b) goto fail;

    uint32_t accepted = 0u;
    for (uint32_t i = 0u; i <= draft_len; ++i) {
        int32_t y_i = kont_batch_result_token(bc, i);
        out_accepted_tokens[accepted++] = y_i;
        if (i == draft_len || y_i != drafts[i]) break;
    }

    uint32_t keep_blks = (cur_pos + accepted + tpb - 1u) / tpb;
    if (keep_blks > scratch->num_blocks) keep_blks = scratch->num_blocks;
    kont_spec_frontier_replay_t rep;
    memset(&rep, 0, sizeof(rep));
    if (is_ssm && accepted >= 1u && accepted < total_b) {
        if (!kont_spec_frontier_commit_chain_ssm_sparse(
                m, scratch, cur_pos, bc, 0u, total_b, accepted, 0u,
                stride, tail_skip, drafts, &rep)) goto fail;
    }
    if (is_ssm) (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
    if (rep.count > 0u && !kont_spec_frontier_exec_replay(eng, bc, &rep, 1u, deterministic_gemm)) {
        goto fail;
    }
    if (!kont_spec_frontier_adopt_fork(seq, scratch, keep_blks, borrowed_ssm)) goto fail;
    borrowed_ssm = 0;
    kont_seq_release_all(scratch);
    return (int32_t)accepted;

fail:
    bc->spec_ssm_capture = 0;
    if (is_ssm) (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
    if (borrowed_ssm && !mutated) (void)kont_seq_restore_ssm_slot(seq, scratch);
    kont_seq_release_all(scratch);
    return mutated ? -2 : -1;
}

int32_t kont_engine_spec_tree_verify_step(kont_engine_t *eng, kont_batch_ctx_t *bc, kont_seq_t *seq,
                                          uint32_t cur_pos, int32_t cur_tok,
                                          const int32_t *branch_tokens, const uint32_t *branch_lens,
                                          uint32_t num_branches, uint32_t branch_stride,
                                          const kont_bitset_t *mask, int32_t deterministic_gemm,
                                          int32_t collect_logits_hash, int32_t *out_accepted_tokens,
                                          int32_t *out_winning_branch, uint64_t *out_logits_fnv64) {
    if (!eng || !bc || !seq || !out_accepted_tokens) return -1;
    if (out_winning_branch) *out_winning_branch = -1;
    const kont_model_t *m = kont_engine_model(eng);
    if (!m || m->tokens_per_block == 0u || cur_pos >= bc->max_seq_len) return -1;
    const uint32_t tpb = m->tokens_per_block;

    if (!branch_tokens || !branch_lens || branch_stride == 0u) num_branches = 0u;
    if (num_branches > 4u) num_branches = 4u;

    uint32_t eff_lens[4] = {0u, 0u, 0u, 0u};
    const int32_t *b_ptrs[4] = {NULL, NULL, NULL, NULL};
    uint32_t active_branches = 0u, total_rows = 0u;
    uint32_t max_len_seq = (bc->max_seq_len > cur_pos + 1u) ? (bc->max_seq_len - 1u - cur_pos) : 0u;
    for (uint32_t b = 0u; b < num_branches; ++b) {
        uint32_t bl = branch_lens[b];
        if (bl > branch_stride) bl = branch_stride;
        if (bl > max_len_seq) bl = max_len_seq;
        if (bl == 0u) continue;
        if (total_rows + 1u + bl > bc->max_batch) {
            if (total_rows + 2u <= bc->max_batch) bl = bc->max_batch - total_rows - 1u;
            else break;
        }
        b_ptrs[active_branches] = branch_tokens + (size_t)b * branch_stride;
        eff_lens[active_branches++] = bl;
        total_rows += 1u + bl;
    }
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

    kont_seq_t *forks[4] = {NULL, NULL, NULL, NULL};
    uint32_t root_rows[4] = {0u, 0u, 0u, 0u};
    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    int committed_ok = 0;

    kont_batch_reset(bc);
    for (uint32_t b = 0u; b < active_branches; ++b) {
        forks[b] = kont_seq_fork(seq);
        if (!forks[b]) goto cleanup;
        int32_t ridx = kont_batch_push(bc, forks[b], cur_pos, cur_tok, mask);
        if (ridx < 0) goto cleanup;
        root_rows[b] = (uint32_t)ridx;
        for (uint32_t j = 0u; j < eff_lens[b]; ++j) {
            if (kont_batch_push(bc, forks[b], cur_pos + 1u + j, b_ptrs[b][j], mask) < 0) goto cleanup;
        }
    }
    if (is_ssm) {
        if (!kont_batch_ensure_spec_ssm_ring(bc, m, total_rows)) goto cleanup;
        bc->spec_ssm_capture = 1;
    }
    int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
    bc->spec_ssm_capture = 0;
    if (ran != (int32_t)total_rows) goto cleanup;

    int32_t y0 = kont_batch_result_token(bc, root_rows[0]);
    out_accepted_tokens[0] = y0;
    if (collect_logits_hash && out_logits_fnv64) {
        out_logits_fnv64[0] = kont_engine_batch_logits_fnv64(eng, root_rows[0]);
    }
    uint32_t accepted = 1u;
    int32_t win = -1;
    for (uint32_t b = 0u; b < active_branches; ++b) {
        if (b_ptrs[b][0] == y0) { win = (int32_t)b; break; }
    }
    if (win >= 0) {
        uint32_t wb = (uint32_t)win, wlen = eff_lens[wb];
        for (uint32_t j = 0u; j < wlen; ++j) {
            uint32_t row = root_rows[wb] + 1u + j;
            int32_t yj = kont_batch_result_token(bc, row);
            if (collect_logits_hash && out_logits_fnv64) {
                out_logits_fnv64[accepted] = kont_engine_batch_logits_fnv64(eng, row);
            }
            out_accepted_tokens[accepted++] = yj;
            if (j + 1u == wlen || yj != b_ptrs[wb][j + 1u]) break;
        }
        if (out_winning_branch) *out_winning_branch = win;
    }

    uint32_t ci = (win >= 0) ? (uint32_t)win : 0u;
    uint32_t keep_blks = (cur_pos + accepted + tpb - 1u) / tpb;
    committed_ok = 1;
    if (is_ssm && accepted >= 1u && (win < 0 || accepted < 1u + eff_lens[ci])) {
        uint32_t win_blk = (cur_pos + accepted - 1u) / tpb;
        uint32_t win_row = (win >= 0) ? (root_rows[ci] + accepted - 1u) : root_rows[0];
        committed_ok = kont_hybrid_ssm_commit_spec_row(m, forks[ci], win_blk, bc, win_row) != 0;
    }
    if (committed_ok) committed_ok = kont_spec_frontier_adopt_fork(seq, forks[ci], keep_blks, 0);

cleanup:
    bc->spec_ssm_capture = 0;
    if (is_ssm) (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
    for (uint32_t j = 0u; j < active_branches; ++j) kont_seq_release_all(forks[j]);
    return committed_ok ? (int32_t)accepted : -1;
}

static uint32_t count_gqa_cache_slots(const kont_model_t *m) {
    const uint32_t total = (m && m->logical_cache_slots > 0u) ? m->logical_cache_slots : (m ? m->n_layers : 0u);
    const uint8_t *kinds = m ? (m->slot_kinds ? m->slot_kinds : m->layer_kinds) : NULL;
    if (!kinds) return total;
    uint32_t gqa = 0u;
    for (uint32_t s = 0u; s < total; ++s) {
        if (kinds[s] != (uint8_t)KONT_LAYER_DELTANET_SSM) gqa++;
    }
    return gqa;
}

static int ensure_spec_tree_kv_buf(kont_batch_ctx_t *bc, const kont_model_t *m, uint32_t n_nodes) {
    if (!bc || !m || n_nodes == 0u) return 0;
    const uint32_t n_gqa = count_gqa_cache_slots(m);
    if (n_gqa == 0u) return 1;
    const size_t slot_b = (size_t)kont_kv_slot_bytes(m->kv_dim, kont_model_kv_dtype(m));
    const size_t need = (size_t)n_gqa * (size_t)n_nodes * slot_b;
    if (need == 0u || (bc->spec_tree_kv_buf && bc->spec_tree_kv_cap_bytes >= need)) return 1;
    long ps = sysconf(_SC_PAGESIZE);
    size_t page_sz = (ps > 0) ? (size_t)ps : 16384u;
    size_t alloc_b = (need + page_sz - 1u) & ~(page_sz - 1u);
    void *p = NULL;
    if (posix_memalign(&p, page_sz, alloc_b) != 0 || !p) return 0;
    memset(p, 0, alloc_b);
    free(bc->spec_tree_kv_buf);
    bc->spec_tree_kv_buf = (uint8_t *)p;
    bc->spec_tree_kv_cap_bytes = alloc_b;
    return 1;
}

static int commit_tree_winning_path(const kont_model_t *m, kont_batch_ctx_t *bc, kont_seq_t *seq,
                                    uint32_t cur_pos, const kont_spec_tree_commit_t *cm,
                                    uint32_t n_nodes, int *out_kv_mutated) {
    const uint32_t tpb = m->tokens_per_block;
    const uint32_t n_acc = cm->n_accepted;
    const uint32_t first_blk = cur_pos / tpb, last_blk = (cur_pos + n_acc - 1u) / tpb;
    for (uint32_t blk = first_blk; blk <= last_blk; ++blk) {
        if (kont_seq_ensure_writable_block(seq, blk) < 0) return 0;
    }
    const uint32_t total = (m->logical_cache_slots > 0u) ? m->logical_cache_slots : m->n_layers;
    const struct kont_looped_adapter *ad = m->loop_adapter;
    const uint32_t active_slots = (ad && ad->active_passes >= 1u)
        ? (m->n_layers + (ad->active_passes - 1u) * ad->n_core) : total;
    const uint32_t limit = (active_slots < total) ? active_slots : total;
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    const size_t slot_b = (size_t)kont_kv_slot_bytes(m->kv_dim, kont_model_kv_dtype(m));

    uint32_t gqa_idx = 0u;
    for (uint32_t s = 0u; s < limit; ++s) {
        if (kinds && kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) continue;
        if (bc->spec_tree_kv_buf && slot_b > 0u) {
            const uint8_t *lbase = bc->spec_tree_kv_buf + (size_t)gqa_idx * (size_t)n_nodes * slot_b;
            for (uint32_t r = 0u; r < n_acc; ++r) {
                uint32_t pos = cur_pos + r;
                int32_t bid = seq->block_ids[pos / tpb];
                if (bid < 0 || (uint32_t)bid >= seq->arena->max_blocks) return 0;
                uint8_t *dst = qwen35_hybrid_layer_slab_ptr(m, seq->arena, bid, s) + (size_t)(pos % tpb) * slot_b;
                memcpy(dst, lbase + (size_t)cm->path_nodes[r] * slot_b, slot_b);
                if (out_kv_mutated) *out_kv_mutated = 1;
            }
        }
        gqa_idx++;
    }
    /* BUG A fix: read-only tree ALWAYS copies winning ring slot (`allow_tail_fastpath = 0`). */
    if (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT && m->ssm_n_layers > 0u) {
        if (m->ssm_decoupled_pool) {
            if (!kont_hybrid_ssm_commit_ring_slot(m, seq, last_blk, bc, cm->winning_node, 0, cm->winning_node)) {
                return 0;
            }
        } else {
            for (uint32_t r = 0u; r < n_acc; ++r) {
                uint32_t pos = cur_pos + r;
                if (((pos % tpb) == (tpb - 1u)) || (r + 1u == n_acc)) {
                    if (!kont_hybrid_ssm_commit_ring_slot(m, seq, pos / tpb, bc, cm->path_nodes[r], 0, cm->path_nodes[r])) {
                        return 0;
                    }
                }
            }
        }
    }
    return 1;
}

int32_t kont_engine_spec_tree_parent_verify_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                                 kont_seq_t *seq, uint32_t cur_pos,
                                                 const int32_t *node_tokens, const int32_t *node_parents,
                                                 uint32_t n_nodes, const kont_bitset_t *mask,
                                                 int32_t deterministic_gemm, int32_t *out_accepted_tokens,
                                                 int32_t *out_winning_node,
                                                 uint32_t *out_linear_branch0_accepted) {
    if (!eng || !bc || !seq || !node_tokens || !node_parents || !out_accepted_tokens) return -1;
    if (n_nodes == 0u || n_nodes > KONT_SPEC_TREE_MAX_NODES || n_nodes > bc->max_batch) return -1;
    if (node_parents[0] != -1) return -1;
    const kont_model_t *m = kont_engine_model(eng);
    if (!m || m->tokens_per_block == 0u || cur_pos >= bc->max_seq_len) return -1;

    kont_spec_tree_t tree;
    kont_spec_tree_init(&tree, node_tokens[0]);
    for (uint32_t i = 1u; i < n_nodes; ++i) {
        if (kont_spec_tree_add_node(&tree, node_parents[i], node_tokens[i]) != (int32_t)i) return -1;
    }
    if (!kont_spec_tree_finalize(&tree) || cur_pos + tree.max_depth >= bc->max_seq_len) return -1;

    /* Stage XXI-4 (Lean Thm 3): linear-chain fast path (`parent[i]==i-1`, Stride-S=4 sparse ring). */
    if (n_nodes >= 2u && tree.max_depth == n_nodes - 1u) {
        int is_linear = 1;
        for (uint32_t i = 1u; i < n_nodes; ++i)
            if (tree.parent[i] != (int32_t)(i - 1u)) { is_linear = 0; break; }
        if (is_linear) {
            int32_t acc = kont_engine_spec_verify_step(
                eng, bc, seq, cur_pos, tree.token[0], tree.token + 1u, n_nodes - 1u,
                mask, deterministic_gemm, out_accepted_tokens);
            if (acc >= 1) {
                if (out_winning_node) *out_winning_node = acc - 1;
                if (out_linear_branch0_accepted) *out_linear_branch0_accepted = (uint32_t)acc;
            }
            return acc;
        }
    }

    const int32_t bid = kont_engine_backend_id(eng);
    /* Stage XXI-3 (BUG H root-cause closure): zero-clone depth-parallel parent-indexed
     * SSM tree natively supports F32 (all d_k/d_v on CPU+Metal) AND F16/Q8_0 (modes 1..2)
     * for d_k=d_v=128 on Metal via symmetric `ssm_d128_{load,store}_state`. Other quantized
     * shapes fail-closed to `kont_engine_spec_tree_verify_step`. */
    const int tree_ssm_mode_ok =
        (m->ssm_state_mode == 0u) ||
        (bid == (int32_t)KONT_BACKEND_METAL && m->ssm_state_mode <= 2u &&
         m->ssm_head_k_dim == 128u && m->ssm_head_v_dim == 128u);
    if (!((bid == (int32_t)KONT_BACKEND_CPU || bid == (int32_t)KONT_BACKEND_METAL) &&
          m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
          tree_ssm_mode_ok &&
          m->layer_kinds && m->layer_slab_offsets)) {
        uint8_t has_child[KONT_SPEC_TREE_MAX_NODES] = {0};
        for (uint32_t i = 1u; i < n_nodes; ++i) if (tree.parent[i] >= 0) has_child[tree.parent[i]] = 1u;
        int32_t btoks[4 * 16]; uint32_t blens[4] = {0}, leaf_ids[4] = {0}, nb = 0u;
        for (uint32_t i = 1u; i < n_nodes && nb < 4u; ++i) {
            if (has_child[i]) continue;
            uint32_t path[KONT_SPEC_TREE_MAX_NODES], plen = 0u;
            int32_t cur = (int32_t)i;
            while (cur > 0 && plen < 16u) { path[plen++] = (uint32_t)cur; cur = tree.parent[cur]; }
            if (cur != 0 || plen == 0u) continue;
            for (uint32_t k = 0u; k < plen; ++k) btoks[nb * 16u + k] = tree.token[path[plen - 1u - k]];
            blens[nb] = plen; leaf_ids[nb++] = i;
        }
        int32_t win_b = -1;
        int32_t acc = kont_engine_spec_tree_verify_step(eng, bc, seq, cur_pos, tree.token[0],
            btoks, blens, nb, 16u, mask, deterministic_gemm, 0, out_accepted_tokens, &win_b, NULL);
        if (acc < 1) return acc;
        if (out_winning_node) {
            int32_t c = (win_b < 0 || acc <= 1) ? 0 : (int32_t)leaf_ids[win_b];
            while (c > 0 && tree.depth[c] > (uint32_t)(acc - 1)) c = tree.parent[c];
            *out_winning_node = c;
        }
        if (out_linear_branch0_accepted) *out_linear_branch0_accepted = (win_b == 0) ? (uint32_t)acc : 1u;
        return acc;
    }

    if (!kont_batch_ensure_spec_ssm_ring(bc, m, n_nodes) ||
        !ensure_spec_tree_kv_buf(bc, m, n_nodes)) return -1;

    kont_batch_reset(bc);
    for (uint32_t i = 0u; i < n_nodes; ++i) {
        bc->seqs[i] = seq; bc->positions[i] = cur_pos + tree.depth[i];
        bc->in_tokens[i] = tree.token[i]; bc->masks[i] = mask; bc->want_logits[i] = 1u;
        bc->spec_tree_parent[i] = tree.parent[i]; bc->spec_tree_depth[i] = tree.depth[i];
        bc->spec_tree_ancestor_mask[i] = tree.ancestor_mask[i];
    }
    bc->cur_batch = n_nodes; bc->spec_tree_active = 1;
    bc->spec_tree_base_pos = cur_pos; bc->spec_tree_max_depth = tree.max_depth;
    bc->spec_ssm_capture = 1; bc->spec_ssm_seq_mutated = 0u;
    int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
    bc->spec_tree_active = 0; bc->spec_ssm_capture = 0;
    if (ran != (int32_t)n_nodes) {
        (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
        return -1;
    }
    kont_spec_tree_commit_t cm;
    if (!kont_spec_tree_extract_winning_path(&tree, bc->out_tokens, &cm) || cm.n_accepted == 0u) {
        (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
        return -1;
    }
    int kv_mutated = 0;
    if (!commit_tree_winning_path(m, bc, seq, cur_pos, &cm, n_nodes, &kv_mutated)) {
        (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
        return kv_mutated ? -2 : -1;
    }
    (void)kont_batch_advise_spec_ssm_ring_idle(bc, m, 0u);
    for (uint32_t i = 0u; i < cm.n_accepted; ++i) out_accepted_tokens[i] = cm.committed_tokens[i];
    if (out_winning_node) *out_winning_node = (int32_t)cm.winning_node;
    if (out_linear_branch0_accepted) *out_linear_branch0_accepted = cm.linear_branch0_accepted;
    return (int32_t)cm.n_accepted;
}
