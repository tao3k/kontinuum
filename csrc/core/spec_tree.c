/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XVIII-3 (ADR-0070): Depth-Parallel Zero-Clone Hybrid-SSM + GQA
 * Speculative Tree Verification Engine (`csrc/core/spec_tree.c`).
 */

#include "spec_tree.h"

#include <math.h>
#include <string.h>

void kont_spec_tree_init(kont_spec_tree_t *t, int32_t root_token) {
    if (!t) return;
    memset(t, 0, sizeof(*t));
    t->n_nodes          = 1u;
    t->max_depth        = 0u;
    t->parent[0]        = -1;
    t->token[0]         = root_token;
    t->depth[0]         = 0u;
    t->is_leaf[0]       = 1u;
    t->ancestor_mask[0] = 1ULL;
    t->finalized        = 0;
}

int32_t kont_spec_tree_add_node(kont_spec_tree_t *t, int32_t parent_idx, int32_t token_id) {
    if (!t || t->finalized) return -1;
    if (t->n_nodes == 0u || t->n_nodes >= KONT_SPEC_TREE_MAX_NODES) return -1;
    if (parent_idx < 0 || (uint32_t)parent_idx >= t->n_nodes) return -1;

    const uint32_t p = (uint32_t)parent_idx;
    const uint32_t new_depth = t->depth[p] + 1u;
    if (new_depth > KONT_SPEC_TREE_MAX_DEPTH) return -1;

    const uint32_t idx = t->n_nodes++;
    t->parent[idx]        = parent_idx;
    t->token[idx]         = token_id;
    t->depth[idx]         = new_depth;
    t->is_leaf[idx]       = 1u;
    t->is_leaf[p]         = 0u;
    t->ancestor_mask[idx] = t->ancestor_mask[p] | (1ULL << idx);
    if (new_depth > t->max_depth) t->max_depth = new_depth;
    return (int32_t)idx;
}

int kont_spec_tree_finalize(kont_spec_tree_t *t) {
    if (!t || t->n_nodes == 0u || t->n_nodes > KONT_SPEC_TREE_MAX_NODES) return 0;
    if (t->parent[0] != -1 || t->depth[0] != 0u) return 0;

    uint32_t counts[KONT_SPEC_TREE_MAX_DEPTH + 1u];
    memset(counts, 0, sizeof(counts));

    /* Verify strict topological causality (Lean Theorem 1) & rebuild exact masks. */
    t->ancestor_mask[0] = 1ULL;
    counts[0] = 1u;
    uint32_t max_d = 0u;
    for (uint32_t i = 1u; i < t->n_nodes; ++i) {
        int32_t p = t->parent[i];
        if (p < 0 || (uint32_t)p >= i) return 0;
        uint32_t d = t->depth[p] + 1u;
        if (d != t->depth[i] || d > KONT_SPEC_TREE_MAX_DEPTH) return 0;
        t->ancestor_mask[i] = t->ancestor_mask[p] | (1ULL << i);
        counts[d]++;
        if (d > max_d) max_d = d;
    }
    t->max_depth = max_d;

    /* Build depth-level CSR buckets (`level_off[d..d+1]`) for parallel branch sweeps. */
    uint32_t off = 0u;
    for (uint32_t d = 0u; d <= max_d; ++d) {
        t->level_off[d] = off;
        off += counts[d];
    }
    t->level_off[max_d + 1u] = off;

    uint32_t cur[KONT_SPEC_TREE_MAX_DEPTH + 1u];
    memcpy(cur, t->level_off, (size_t)(max_d + 1u) * sizeof(uint32_t));
    for (uint32_t i = 0u; i < t->n_nodes; ++i) {
        uint32_t d = t->depth[i];
        t->level_nodes[cur[d]++] = i;
    }

    /* Verify Lean Theorem 2 (Same-Depth Independence): no node at depth d has parent at depth d. */
    for (uint32_t d = 1u; d <= max_d; ++d) {
        for (uint32_t k = t->level_off[d]; k < t->level_off[d + 1u]; ++k) {
            uint32_t u = t->level_nodes[k];
            uint32_t p = (uint32_t)t->parent[u];
            if (t->depth[p] + 1u != d) return 0;
        }
    }
    t->finalized = 1;
    return 1;
}

int kont_spec_tree_eval_ssm_depth_parallel(const kont_spec_tree_t *t,
                                           uint32_t state_dim,
                                           const float *live_init_state,
                                           const float *node_decay,
                                           const float *node_k,
                                           const float *node_v,
                                           const float *node_q,
                                           float *ssm_ring,
                                           float *node_out) {
    if (!t || !t->finalized || state_dim == 0u ||
        !live_init_state || !node_decay || !node_k || !node_v || !node_q ||
        !ssm_ring || !node_out) {
        return 0;
    }
    const size_t mat_elems = (size_t)state_dim * (size_t)state_dim;

    /* Execute in `max_depth + 1` depth-parallel levels (Lean Theorem 2 guarantees
     * every node `u` in `[level_off[d]..level_off[d+1])` reads strictly from depth `d-1`
     * and writes strictly to its own disjoint `ssm_ring[u]`, zero branch clones!). */
    for (uint32_t d = 0u; d <= t->max_depth; ++d) {
        const uint32_t beg = t->level_off[d];
        const uint32_t end = t->level_off[d + 1u];
        for (uint32_t idx = beg; idx < end; ++idx) {
            const uint32_t u = t->level_nodes[idx];
            const int32_t  p = t->parent[u];
            const float *src_s = (p < 0) ? live_init_state : (ssm_ring + (size_t)p * mat_elems);
            float       *dst_s = ssm_ring + (size_t)u * mat_elems;
            const float  g     = node_decay[u];
            const float *ku    = node_k + (size_t)u * state_dim;
            const float *vu    = node_v + (size_t)u * state_dim;
            const float *qu    = node_q + (size_t)u * state_dim;
            float       *ou    = node_out + (size_t)u * state_dim;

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

int kont_spec_tree_extract_winning_path(const kont_spec_tree_t *t,
                                        const int32_t *target_next,
                                        kont_spec_tree_commit_t *out) {
    if (!t || !t->finalized || !target_next || !out) return 0;
    memset(out, 0, sizeof(*out));

    /* 1. Compute baseline linear branch-0 acceptance (always following first child). */
    uint32_t lin_cur = 0u;
    uint32_t lin_acc = 1u;
    for (;;) {
        int32_t first_child = -1;
        for (uint32_t c = lin_cur + 1u; c < t->n_nodes; ++c) {
            if (t->parent[c] == (int32_t)lin_cur) {
                first_child = (int32_t)c;
                break;
            }
        }
        if (first_child < 0) break;
        if (t->token[first_child] == target_next[lin_cur]) {
            lin_cur = (uint32_t)first_child;
            lin_acc++;
        } else {
            break;
        }
    }
    out->linear_branch0_accepted = lin_acc;

    /* 2. Walk exact verified tree path from root 0 across ALL sibling branches! */
    uint32_t cur = 0u;
    uint32_t plen = 0u;
    uint32_t n_tok = 0u;
    out->path_nodes[plen++] = 0u;

    for (;;) {
        const int32_t want = target_next[cur];
        int32_t matched_child = -1;
        for (uint32_t c = cur + 1u; c < t->n_nodes; ++c) {
            if (t->parent[c] == (int32_t)cur && t->token[c] == want) {
                matched_child = (int32_t)c;
                break;
            }
        }
        if (matched_child < 0) {
            /* Emit bonus verified token at terminal node `cur`. */
            out->committed_tokens[n_tok++] = want;
            break;
        }
        out->committed_tokens[n_tok++] = t->token[matched_child];
        cur = (uint32_t)matched_child;
        out->path_nodes[plen++] = cur;
    }

    out->winning_node = cur;
    out->path_len     = plen;
    out->n_accepted   = n_tok;
    return 1;
}
