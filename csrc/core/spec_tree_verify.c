/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XIX-1B (ADR-0070): Depth-Parallel Zero-Clone Parent-Indexed Speculative
 * Tree Verification & Exact 0-ULP Winning-Path Commit (`csrc/core/spec_tree_verify.c`).
 *
 * Formal grounding:
 *   - Lean 4: `dev/proofs/lean/TreeSpecHybridSsmSafety.lean` (5/5 theorems)
 *   - Quint Apalache: `dev/proofs/quint/tree-spec-hybrid-ssm/` (NoError + 5 mutants)
 */

#include "kont_internal.h"
#include "looped_depth.h"
#include "spec_tree.h"
#include "qwen35_ops.h"

#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static uint32_t count_gqa_cache_slots(const kont_model_t *m) {
    if (!m) return 0u;
    const uint32_t total = (m->logical_cache_slots > 0u) ? m->logical_cache_slots : m->n_layers;
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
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
    const uint32_t kv_dt = kont_model_kv_dtype(m);
    const size_t slot_b = (size_t)kont_kv_slot_bytes(m->kv_dim, kv_dt);
    const size_t need = (size_t)n_gqa * (size_t)n_nodes * slot_b;
    if (need == 0u) return 1;
    if (bc->spec_tree_kv_buf && bc->spec_tree_kv_cap_bytes >= need) return 1;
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

/* Commit ONLY the winning path `path[0..n_acc-1]` into `seq`:
 *   1. Allocate/COW-ensure `seq`'s KV blocks up to `cur_pos + n_acc - 1`.
 *   2. Copy ONLY the winning path's `n_acc` encoded KV slots from `bc->spec_tree_kv_buf`
 *      into `seq->arena` across all GQA cache slots (zero wasted blocks on losing branches!).
 *   3. Commit ONLY the winning SSM ring slot(s) (`path[n_acc - 1]` for decoupled SSM,
 *      plus block-boundary snapshots for coupled SSM to uphold Lean Thm 116). */
static int commit_hybrid_ssm_tree_winning_path(const kont_model_t *m,
                                               kont_batch_ctx_t *bc,
                                               kont_seq_t *seq,
                                               uint32_t cur_pos,
                                               const kont_spec_tree_commit_t *cm,
                                               uint32_t n_nodes) {
    if (!m || !bc || !seq || !seq->arena || !cm || cm->n_accepted == 0u) return 0;
    const uint32_t tpb = m->tokens_per_block;
    if (tpb == 0u) return 0;
    const uint32_t n_acc = cm->n_accepted;
    const uint32_t last_pos = cur_pos + n_acc - 1u;

    /* Ensure every target block touched by `cur_pos .. last_pos` is allocated & COW-writable. */
    const uint32_t first_blk = cur_pos / tpb;
    const uint32_t last_blk  = last_pos / tpb;
    for (uint32_t blk = first_blk; blk <= last_blk; ++blk) {
        if (kont_seq_ensure_writable_block(seq, blk) < 0) return 0;
    }

    /* 1. Copy winning path GQA KV slots directly from `bc->spec_tree_kv_buf`. */
    const uint32_t total_slots = (m->logical_cache_slots > 0u) ? m->logical_cache_slots : m->n_layers;
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    const uint32_t kv_dt = kont_model_kv_dtype(m);
    const size_t slot_b = (size_t)kont_kv_slot_bytes(m->kv_dim, kv_dt);
    const struct kont_looped_adapter *ad = m->loop_adapter;
    const uint32_t skip_lo = (ad && ad->active_passes < ad->max_passes)
        ? (ad->core_start + ad->active_passes * ad->n_core) : total_slots;
    const uint32_t skip_hi = (ad && ad->active_passes < ad->max_passes)
        ? (ad->core_start + ad->max_passes * ad->n_core) : total_slots;

    uint32_t gqa_idx = 0u;
    for (uint32_t s = 0u; s < total_slots; ++s) {
        if (kinds && kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) continue;
        if ((s < skip_lo || s >= skip_hi) && bc->spec_tree_kv_buf && slot_b > 0u) {
            const uint8_t *layer_base = bc->spec_tree_kv_buf + (size_t)gqa_idx * (size_t)n_nodes * slot_b;
            for (uint32_t r = 0u; r < n_acc; ++r) {
                uint32_t pos = cur_pos + r;
                uint32_t blk = pos / tpb;
                uint32_t sl  = pos % tpb;
                int32_t  bid = seq->block_ids[blk];
                if (bid < 0 || (uint32_t)bid >= seq->arena->max_blocks) return 0;
                uint8_t *dst = qwen35_hybrid_layer_slab_ptr(m, seq->arena, bid, s) + (size_t)sl * slot_b;
                const uint8_t *src = layer_base + (size_t)cm->path_nodes[r] * slot_b;
                memcpy(dst, src, slot_b);
            }
        }
        gqa_idx++;
    }

    /* 2. Commit ONLY the winning SSM snapshot(s) (ZERO 64 MiB branch clones!). */
    if (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT && m->ssm_n_layers > 0u) {
        if (m->ssm_decoupled_pool) {
            if (!kont_hybrid_ssm_commit_spec_row(m, seq, last_blk, bc, cm->winning_node)) return 0;
        } else {
            for (uint32_t r = 0u; r < n_acc; ++r) {
                uint32_t pos = cur_pos + r;
                if (((pos % tpb) == (tpb - 1u)) || (r + 1u == n_acc)) {
                    if (!kont_hybrid_ssm_commit_spec_row(m, seq, pos / tpb, bc, cm->path_nodes[r])) {
                        return 0;
                    }
                }
            }
        }
    }
    return 1;
}

/* Fallback for backends that do not yet implement native parent-indexed tree
 * execution: extract up to 4 root-to-leaf branches and delegate to the unified
 * multi-branch verifier (`kont_engine_spec_tree_verify_step`). */
static int32_t fallback_branch_tree_verify(kont_engine_t *eng,
                                           kont_batch_ctx_t *bc,
                                           kont_seq_t *seq,
                                           uint32_t cur_pos,
                                           const kont_spec_tree_t *tree,
                                           const kont_bitset_t *mask,
                                           int32_t deterministic_gemm,
                                           int32_t *out_accepted_tokens,
                                           int32_t *out_winning_node,
                                           uint32_t *out_linear_branch0_accepted) {
    uint8_t has_child[KONT_SPEC_TREE_MAX_NODES];
    memset(has_child, 0, sizeof(has_child));
    for (uint32_t i = 1u; i < tree->n_nodes; ++i) {
        if (tree->parent[i] >= 0) has_child[tree->parent[i]] = 1u;
    }
    int32_t  btoks[4 * 16];
    uint32_t blens[4] = { 0u, 0u, 0u, 0u };
    uint32_t leaf_ids[4] = { 0u, 0u, 0u, 0u };
    uint32_t nb = 0u;
    for (uint32_t i = 1u; i < tree->n_nodes && nb < 4u; ++i) {
        if (has_child[i]) continue;
        uint32_t path[KONT_SPEC_TREE_MAX_NODES];
        uint32_t plen = 0u;
        int32_t cur = (int32_t)i;
        while (cur > 0 && plen < 16u) {
            path[plen++] = (uint32_t)cur;
            cur = tree->parent[cur];
        }
        if (cur != 0 || plen == 0u) continue;
        for (uint32_t k = 0u; k < plen; ++k) {
            btoks[nb * 16u + k] = tree->token[path[plen - 1u - k]];
        }
        blens[nb] = plen;
        leaf_ids[nb] = i;
        nb++;
    }
    int32_t win_b = -1;
    int32_t acc = kont_engine_spec_tree_verify_step(
        eng, bc, seq, cur_pos, tree->token[0],
        btoks, blens, nb, 16u, mask, deterministic_gemm, 0,
        out_accepted_tokens, &win_b, NULL);
    if (acc < 1) return acc;
    if (out_winning_node) {
        if (win_b < 0 || acc <= 1) {
            *out_winning_node = 0;
        } else {
            int32_t cur = (int32_t)leaf_ids[win_b];
            while (cur > 0 && tree->depth[cur] > (uint32_t)(acc - 1)) cur = tree->parent[cur];
            *out_winning_node = cur;
        }
    }
    if (out_linear_branch0_accepted) {
        *out_linear_branch0_accepted = (win_b == 0) ? (uint32_t)acc : 1u;
    }
    return acc;
}

int32_t kont_engine_spec_tree_parent_verify_step(kont_engine_t *eng,
                                                 kont_batch_ctx_t *bc,
                                                 kont_seq_t *seq,
                                                 uint32_t cur_pos,
                                                 const int32_t *node_tokens,
                                                 const int32_t *node_parents,
                                                 uint32_t n_nodes,
                                                 const kont_bitset_t *mask,
                                                 int32_t deterministic_gemm,
                                                 int32_t *out_accepted_tokens,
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
        if (kont_spec_tree_add_node(&tree, node_parents[i], node_tokens[i]) != (int32_t)i) {
            return -1;
        }
    }
    if (!kont_spec_tree_finalize(&tree)) return -1;
    if (cur_pos + tree.max_depth >= bc->max_seq_len) return -1;

    /* Native Zero-Clone Depth-Parallel Parent-Indexed Hybrid-SSM path on CPU & Metal GPU */
    const int32_t bid = kont_engine_backend_id(eng);
    const int is_native_hybrid_ssm =
        ((bid == (int32_t)KONT_BACKEND_CPU || bid == (int32_t)KONT_BACKEND_METAL) &&
         m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
         m->layer_kinds != NULL && m->layer_slab_offsets != NULL);
    if (!is_native_hybrid_ssm) {
        return fallback_branch_tree_verify(eng, bc, seq, cur_pos, &tree, mask, deterministic_gemm,
                                           out_accepted_tokens, out_winning_node,
                                           out_linear_branch0_accepted);
    }

    if (!kont_batch_ensure_spec_ssm_ring(bc, m, n_nodes) ||
        !ensure_spec_tree_kv_buf(bc, m, n_nodes)) {
        return -1;
    }

    /* Push all `n_nodes` sharing READ-ONLY `seq` (ZERO `kont_seq_fork`, ZERO 64 MiB clones!). */
    kont_batch_reset(bc);
    for (uint32_t i = 0u; i < n_nodes; ++i) {
        bc->seqs[i]      = seq;
        bc->positions[i] = cur_pos + tree.depth[i];
        bc->in_tokens[i] = tree.token[i];
        bc->masks[i]     = mask;
        bc->want_logits[i] = 1u;
        bc->spec_tree_parent[i]        = tree.parent[i];
        bc->spec_tree_depth[i]         = tree.depth[i];
        bc->spec_tree_ancestor_mask[i] = tree.ancestor_mask[i];
    }
    bc->cur_batch           = n_nodes;
    bc->spec_tree_active    = 1;
    bc->spec_tree_base_pos  = cur_pos;
    bc->spec_tree_max_depth = tree.max_depth;
    bc->spec_ssm_capture    = 1;

    int32_t ran = kont_engine_batch_exec(eng, bc, deterministic_gemm, 1);
    bc->spec_tree_active = 0;
    bc->spec_ssm_capture = 0;
    if (ran != (int32_t)n_nodes) return -1;

    kont_spec_tree_commit_t cm;
    if (!kont_spec_tree_extract_winning_path(&tree, bc->out_tokens, &cm) || cm.n_accepted == 0u) {
        return -1;
    }
    if (!commit_hybrid_ssm_tree_winning_path(m, bc, seq, cur_pos, &cm, n_nodes)) {
        return -1;
    }

    for (uint32_t i = 0u; i < cm.n_accepted; ++i) {
        out_accepted_tokens[i] = cm.committed_tokens[i];
    }
    if (out_winning_node) *out_winning_node = (int32_t)cm.winning_node;
    if (out_linear_branch0_accepted) *out_linear_branch0_accepted = cm.linear_branch0_accepted;
    return (int32_t)cm.n_accepted;
}
