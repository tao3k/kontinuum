/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure GPU POD Wire Descriptor for Scheme-Owned EMMU-KV Graph Tree Plans
 * (`csrc/include/kont_emmu_kv_tree.h`).
 *
 * Architectural Boundary Contract (`runtime/emmu-kv/actuator-boundary.json`,
 * Lean 4 Theorem 16, Quint INV-15):
 *   - ALL EMMU-KV tree staging, DAG validation, `:gerbil-ascent` ancestor masks,
 *     greedy path commit, compaction planning (`acc_nodes[i] >= i`), and 512-bit
 *     causal expert mask packing live EXCLUSIVELY in Scheme (`runtime/emmu-kv/`).
 *   - This header defines ONLY the fixed 1120-byte POD wire struct shared with
 *     Metal/GPU kernels (`struct MgEmmuKvPlan`). ZERO C control-plane functions!
 */
#ifndef KONTINUUM_EMMU_KV_TREE_H
#define KONTINUUM_EMMU_KV_TREE_H

#include <stddef.h>
#include <stdint.h>

enum {
    KONT_EMMU_KV_MAX_TREE_NODES = 64u,
    KONT_EMMU_KV_EXPERT_WORDS   = 8u,  /* 8 x 64 = 512 routed experts */
    KONT_EMMU_KV_PLAN_BYTES     = 1120u
};

/* Binary-identical 1120-byte GPU/CPU POD descriptor packed by Scheme (`runtime/emmu-kv/tree.ss`)
 * and consumed directly by GPU kernels (`mg_qkv_prep_b`, `mg_gqa_attn_b`, `mg_kv_compact_tree`,
 * `mg_moe_coalesce_buckets`). */
typedef struct {
    uint64_t ancestor_mask[KONT_EMMU_KV_MAX_TREE_NODES];      /* off    0 (512 B) */
    uint32_t depth[KONT_EMMU_KV_MAX_TREE_NODES];              /* off  512 (256 B) */
    uint32_t acc_nodes[KONT_EMMU_KV_MAX_TREE_NODES];          /* off  768 (256 B) */
    uint32_t is_tree;                                         /* off 1024 (  4 B) */
    uint32_t n_acc;                                           /* off 1028 (  4 B) */
    uint32_t spine_pos0;                                      /* off 1032 (  4 B) */
    uint32_t n_nodes;                                         /* off 1036 (  4 B) */
    uint64_t causal_expert_mask[KONT_EMMU_KV_EXPERT_WORDS];   /* off 1040 ( 64 B) */
    uint32_t causal_mask_active;                              /* off 1104 (  4 B) */
    uint32_t expert_budget;                                   /* off 1108 (  4 B) */
    uint32_t kv_compress_mode;                                /* off 1112 (  4 B) */
    uint32_t reserved;                                        /* off 1116 (  4 B) */
} kont_emmu_kv_tree_plan_t;

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(sizeof(kont_emmu_kv_tree_plan_t) == KONT_EMMU_KV_PLAN_BYTES,
               "kont_emmu_kv_tree_plan_t must be exactly 1120 bytes (Lean Theorem 16)");
#endif

#endif /* KONTINUUM_EMMU_KV_TREE_H */
