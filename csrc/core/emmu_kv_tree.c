/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Implementation of Unified EMMU Speculative Tree KV,
 * Compaction Plan & Temporal-Causality Expert Mask Manager (`csrc/core/emmu_kv_tree.c`).
 */
#include "kont_emmu_kv_tree.h"
#include <string.h>

void kont_emmu_kv_tree_init(kont_emmu_kv_tree_t *t, uint32_t max_seq) {
    if (!t) return;
    memset(t, 0, sizeof(*t));
    t->max_seq = (max_seq > 0u) ? max_seq : 2048u;
    t->kv_compress_mode = KONT_EMMU_KV_COMPRESS_FP16;
}

void kont_emmu_kv_tree_reset(kont_emmu_kv_tree_t *t) {
    if (!t) return;
    t->spine_len = 0u;
    t->is_chain = 1u;
    t->eff_n = 0u;
    memset(&t->plan, 0, sizeof(t->plan));
    for (uint32_t w = 0u; w < KONT_EMMU_KV_EXPERT_WORDS; ++w) {
        t->plan.causal_expert_mask[w] = t->causal_expert_mask[w];
    }
    t->plan.causal_mask_active = t->causal_mask_active;
    t->plan.expert_budget = t->expert_budget;
    t->plan.kv_compress_mode = t->kv_compress_mode;
}

void kont_emmu_kv_tree_set_causal_experts(kont_emmu_kv_tree_t *t,
                                          const uint64_t mask_u64_8[KONT_EMMU_KV_EXPERT_WORDS],
                                          uint32_t mask_active,
                                          uint32_t expert_budget) {
    if (!t) return;
    for (uint32_t w = 0u; w < KONT_EMMU_KV_EXPERT_WORDS; ++w) {
        uint64_t v = mask_u64_8 ? mask_u64_8[w] : 0ULL;
        t->causal_expert_mask[w] = v;
        t->plan.causal_expert_mask[w] = v;
    }
    t->causal_mask_active = mask_active ? 1u : 0u;
    t->expert_budget = expert_budget;
    t->plan.causal_mask_active = t->causal_mask_active;
    t->plan.expert_budget = expert_budget;
    if (t->causal_mask_active) t->stats.causal_expert_masks_applied++;
}

int32_t kont_emmu_kv_tree_stage(kont_emmu_kv_tree_t *t,
                                uint32_t spine_pos,
                                const int32_t *tokens,
                                const int32_t *parents,
                                uint32_t n_nodes,
                                const uint64_t *ascent_masks_opt,
                                int32_t is_recurrent_only) {
    if (!t || !tokens || !parents || n_nodes == 0u || n_nodes > KONT_EMMU_KV_MAX_TREE_NODES) {
        return -1;
    }
    if (spine_pos + n_nodes >= t->max_seq) return -2;
    if (parents[0] != -1) return -3;
    for (uint32_t i = 1u; i < n_nodes; ++i) {
        if (parents[i] < 0 || (uint32_t)parents[i] >= i) return -3;
    }

    uint32_t is_chain = 1u;
    for (uint32_t i = 1u; i < n_nodes; ++i) {
        if (parents[i] != (int32_t)(i - 1u)) { is_chain = 0u; break; }
    }

    /* On hybrid recurrent (GDN/PLE) models, project deepest root-to-leaf chain to preserve
     * 0-ULP bit-exact recurrent state without per-node 90MB state copies. */
    uint32_t eff_n = n_nodes;
    int used_chain_proj = 0;
    if (!is_chain && is_recurrent_only) {
        uint32_t dep[KONT_EMMU_KV_MAX_TREE_NODES];
        dep[0] = 0u;
        uint32_t best = 0u;
        for (uint32_t i = 1u; i < n_nodes; ++i) {
            dep[i] = dep[(uint32_t)parents[i]] + 1u;
            if (dep[i] > dep[best]) best = i;
        }
        uint32_t chain_len = dep[best] + 1u;
        int32_t cur_n = (int32_t)best;
        for (int32_t k = (int32_t)chain_len - 1; k >= 0; --k) {
            t->eff_tokens[k]  = tokens[cur_n];
            t->eff_parents[k] = k - 1;
            cur_n = parents[cur_n];
        }
        eff_n = chain_len;
        is_chain = 1u;
        used_chain_proj = 1;
    } else {
        for (uint32_t i = 0u; i < n_nodes; ++i) {
            t->eff_tokens[i]  = tokens[i];
            t->eff_parents[i] = parents[i];
        }
    }

    t->spine_len = spine_pos;
    t->is_chain = is_chain;
    t->eff_n = eff_n;

    memset(&t->plan, 0, sizeof(t->plan));
    t->plan.is_tree = is_chain ? 0u : 1u;
    t->plan.spine_pos0 = spine_pos;
    t->plan.n_nodes = eff_n;
    t->plan.depth[0] = 0u;
    t->plan.ancestor_mask[0] = 1ULL;
    for (uint32_t i = 1u; i < eff_n; ++i) {
        uint32_t p = (uint32_t)t->eff_parents[i];
        t->plan.depth[i] = t->plan.depth[p] + 1u;
        t->plan.ancestor_mask[i] = t->plan.ancestor_mask[p] | (1ULL << i);
    }

    /* Cross-verify and adopt ASCENT-certified ancestor masks when provided (fail-closed!). */
    if (ascent_masks_opt && !used_chain_proj) {
        for (uint32_t i = 0u; i < eff_n; ++i) {
            uint64_t m = ascent_masks_opt[i];
            if (m != t->plan.ancestor_mask[i]) {
                return -4; /* Fail-closed: ASCENT mask diverges from parent DAG */
            }
        }
        t->stats.ascent_masks_applied++;
    }

    for (uint32_t w = 0u; w < KONT_EMMU_KV_EXPERT_WORDS; ++w) {
        t->plan.causal_expert_mask[w] = t->causal_expert_mask[w];
    }
    t->plan.causal_mask_active = t->causal_mask_active;
    t->plan.expert_budget = t->expert_budget;
    t->plan.kv_compress_mode = t->kv_compress_mode;

    t->stats.trees_staged++;
    t->stats.nodes_verified += eff_n;
    return 0;
}

int32_t kont_emmu_kv_tree_commit_path(kont_emmu_kv_tree_t *t,
                                      const int32_t *pred_tokens,
                                      int32_t *out_accepted,
                                      int32_t *out_needs_compact) {
    if (!t || !pred_tokens || !out_accepted || t->eff_n == 0u ||
        t->eff_n > KONT_EMMU_KV_MAX_TREE_NODES) {
        return -1;
    }
    uint32_t n_acc = 0u;
    uint32_t cur = 0u;
    int32_t needs_compact = 0;
    for (;;) {
        t->plan.acc_nodes[n_acc] = cur;
        if (cur != n_acc) needs_compact = 1;
        int32_t nxt = pred_tokens[cur];
        out_accepted[n_acc] = nxt;
        n_acc++;
        uint32_t match = 0u;
        for (uint32_t c = cur + 1u; c < t->eff_n; ++c) {
            if (t->eff_parents[c] == (int32_t)cur && t->eff_tokens[c] == nxt) {
                match = c;
                break;
            }
        }
        if (match == 0u || n_acc >= t->eff_n) break;
        cur = match;
    }
    t->plan.n_acc = n_acc;
    t->spine_len = t->plan.spine_pos0 + n_acc;
    t->stats.nodes_accepted += n_acc;
    if (!t->is_chain && needs_compact) {
        t->stats.compactions_run++;
    } else {
        t->stats.compactions_skipped++;
    }
    if (out_needs_compact) *out_needs_compact = (!t->is_chain && needs_compact) ? 1 : 0;
    return (int32_t)n_acc;
}
