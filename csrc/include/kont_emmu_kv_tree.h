/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Unified EMMU Speculative Tree KV, Compaction Plan & Temporal-Causality Expert
 * Mask Manager (`csrc/include/kont_emmu_kv_tree.h`).
 *
 * Pure portable C11 (zero Metal/ObjC/Scheme callbacks; CBMC-verifiable):
 *   - Unifies shared COW Prefix Spine (`spine_len`), Ephemeral Spec-Tree slots
 *     (`0..63`), ASCENT-certified ancestor bitmasks, race-free in-place KV
 *     compaction plans (`acc_nodes[i] >= i`), and Temporal-Causality ASCENT's
 *     512-bit `causal_active ∪ must_pin` expert retention mask inside EMMU.
 *   - Model-blind Metal executors (`metal_graph_{batch,tree}.m`) act strictly
 *     as thin GPU actuators consuming `kont_emmu_kv_tree_plan_t`.
 */
#ifndef KONTINUUM_EMMU_KV_TREE_H
#define KONTINUUM_EMMU_KV_TREE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_EMMU_KV_MAX_TREE_NODES = 64u,
    KONT_EMMU_KV_EXPERT_WORDS   = 8u,  /* 8 x 64 = 512 routed experts */
    KONT_EMMU_KV_COMPRESS_FP16  = 0u,
    KONT_EMMU_KV_COMPRESS_INT8  = 1u
};

/* Binary-identical GPU/CPU transfer descriptor consumed by Metal kernels
 * (`mg_qkv_prep_b`, `mg_gqa_attn_b`, `mg_kv_compact_tree`, `mg_moe_coalesce_buckets`). */
typedef struct {
    uint64_t ancestor_mask[KONT_EMMU_KV_MAX_TREE_NODES];
    uint32_t depth[KONT_EMMU_KV_MAX_TREE_NODES];
    uint32_t acc_nodes[KONT_EMMU_KV_MAX_TREE_NODES];
    uint32_t is_tree;
    uint32_t n_acc;
    uint32_t spine_pos0;
    uint32_t n_nodes;
    uint64_t causal_expert_mask[KONT_EMMU_KV_EXPERT_WORDS];
    uint32_t causal_mask_active;
    uint32_t expert_budget;
    uint32_t kv_compress_mode;
    uint32_t reserved;
} kont_emmu_kv_tree_plan_t;

typedef struct {
    uint64_t trees_staged;
    uint64_t nodes_verified;
    uint64_t nodes_accepted;
    uint64_t compactions_run;
    uint64_t compactions_skipped;
    uint64_t ascent_masks_applied;
    uint64_t causal_expert_masks_applied;
} kont_emmu_kv_tree_stats_t;

typedef struct {
    uint32_t                 spine_len;
    uint32_t                 max_seq;
    uint32_t                 kv_compress_mode;
    uint32_t                 is_chain;
    uint32_t                 eff_n;
    int32_t                  eff_tokens[KONT_EMMU_KV_MAX_TREE_NODES];
    int32_t                  eff_parents[KONT_EMMU_KV_MAX_TREE_NODES];
    uint64_t                 causal_expert_mask[KONT_EMMU_KV_EXPERT_WORDS];
    uint32_t                 causal_mask_active;
    uint32_t                 expert_budget;
    kont_emmu_kv_tree_plan_t plan;
    kont_emmu_kv_tree_stats_t stats;
} kont_emmu_kv_tree_t;

void kont_emmu_kv_tree_init(kont_emmu_kv_tree_t *t, uint32_t max_seq);
void kont_emmu_kv_tree_reset(kont_emmu_kv_tree_t *t);

/* Install Temporal-Causality ASCENT's certified active expert mask (`causal_active ∪ must_pin`)
 * and optional budget cap into EMMU. `mask_active == 0` disables causal mask priority. */
void kont_emmu_kv_tree_set_causal_experts(kont_emmu_kv_tree_t *t,
                                          const uint64_t mask_u64_8[KONT_EMMU_KV_EXPERT_WORDS],
                                          uint32_t mask_active,
                                          uint32_t expert_budget);

/* Stage a speculative tree (or chain) over the current EMMU COW Prefix Spine `spine_pos`.
 * - Validates strict DAG acyclicity (`parent[0] == -1`, `0 <= parent[i] < i`).
 * - If `ascent_masks_opt != NULL`, cross-validates and adopts ASCENT-certified ancestor masks.
 * - If `is_recurrent_only != 0` and tree branches, projects deepest root-to-leaf chain for
 *   0-ULP bit-exact recurrent (GDN/PLE) state preservation.
 * Returns `0` on success, `< 0` on invalid DAG/bounds. */
int32_t kont_emmu_kv_tree_stage(kont_emmu_kv_tree_t *t,
                                uint32_t spine_pos,
                                const int32_t *tokens,
                                const int32_t *parents,
                                uint32_t n_nodes,
                                const uint64_t *ascent_masks_opt,
                                int32_t is_recurrent_only);

/* Commit the exact greedy verified path from root `0` into the EMMU Prefix Spine:
 * - Emits `1 <= n_acc <= eff_n` verified target tokens into `out_accepted`.
 * - Populates `t->plan.acc_nodes[0..n_acc-1]` with strict monotonicity `acc_nodes[i] >= i`
 *   (proving race-free in-place compaction when `*out_needs_compact != 0`).
 * - Advances `t->spine_len = spine_pos0 + n_acc`.
 * Returns `n_acc` (`>= 1`) on success, `< 0` on invalid state. */
int32_t kont_emmu_kv_tree_commit_path(kont_emmu_kv_tree_t *t,
                                      const int32_t *pred_tokens,
                                      int32_t *out_accepted,
                                      int32_t *out_needs_compact);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_KV_TREE_H */
