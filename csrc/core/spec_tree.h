/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XVIII-3 (ADR-0070): Depth-Parallel Zero-Clone Hybrid-SSM + GQA
 * Speculative Tree Verification Engine (`csrc/core/spec_tree.h`).
 *
 * Formally grounded by:
 *   - Lean 4: `dev/proofs/lean/TreeSpecHybridSsmSafety.lean` (5 theorems, 0 sorry)
 *   - Quint Apalache: `dev/proofs/quint/tree-spec-hybrid-ssm/tree_spec_hybrid_ssm.qnt`
 *
 * Key properties:
 *   - Flat topologically sorted tree (`N <= 64`, `parent[0] = -1`, `0 <= parent[i] < i`).
 *   - Exact 64-bit causal `ancestor_mask[i]` (zero cross-branch GQA KV leakage).
 *   - Depth-level CSR buckets (`level_off[d..d+1]`, `level_nodes[]`): every node at depth `d`
 *     reads strictly from `spec_ssm_ring[parent[i]]` (depth `d - 1`) and writes strictly to
 *     disjoint `spec_ssm_ring[i]`, unlocking race-free parallel Hybrid-SSM execution across
 *     branches with ZERO extra `64 MiB` per-branch SSM slot clones!
 *   - Bit-exact `0-ULP` winning-path extraction & commit (`Tree == Serial`).
 */

#ifndef KONTINUUM_SPEC_TREE_H
#define KONTINUUM_SPEC_TREE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SPEC_TREE_MAX_NODES 64u
#define KONT_SPEC_TREE_MAX_DEPTH 16u

typedef struct {
    uint32_t n_nodes;
    uint32_t max_depth;
    int32_t  parent[KONT_SPEC_TREE_MAX_NODES];         /* parent[0] = -1; 0 <= parent[i] < i */
    int32_t  token[KONT_SPEC_TREE_MAX_NODES];          /* candidate token id at each node */
    uint32_t depth[KONT_SPEC_TREE_MAX_NODES];          /* depth[0] = 0; depth[i] = depth[parent[i]] + 1 */
    uint8_t  is_leaf[KONT_SPEC_TREE_MAX_NODES];        /* 1 iff node has no children */
    uint64_t ancestor_mask[KONT_SPEC_TREE_MAX_NODES];  /* bit j == 1 iff j is ancestor of i or j == i */
    /* Depth-level CSR buckets for race-free parallel Hybrid-SSM branch execution */
    uint32_t level_off[KONT_SPEC_TREE_MAX_DEPTH + 2u];
    uint32_t level_nodes[KONT_SPEC_TREE_MAX_NODES];
    int      finalized;
} kont_spec_tree_t;

typedef struct {
    uint32_t n_accepted;                                /* accepted path length incl. root bonus >= 1 */
    uint32_t winning_node;                              /* ring index of terminal accepted node (0..N-1) */
    uint32_t path_len;                                  /* number of nodes on root..winning_node path */
    uint32_t path_nodes[KONT_SPEC_TREE_MAX_DEPTH + 1u]; /* 0 = p_0 -> p_1 -> ... -> p_{k} */
    int32_t  committed_tokens[KONT_SPEC_TREE_MAX_DEPTH + 2u];
    uint32_t linear_branch0_accepted;                   /* baseline linear chain acceptance for telemetry */
} kont_spec_tree_commit_t;

/* Initialize a speculative tree with root node 0 (`root_token`, `parent[0] = -1`). */
void kont_spec_tree_init(kont_spec_tree_t *t, int32_t root_token);

/* Append a causal child node (`0 <= parent_idx < t->n_nodes`).
 * Fails closed (returns -1) on cycle, forward reference, depth cap, or MAX_NODES overflow. */
int32_t kont_spec_tree_add_node(kont_spec_tree_t *t, int32_t parent_idx, int32_t token_id);

/* Finalize tree: compute exact `ancestor_mask[]`, `is_leaf[]`, and depth-level CSR buckets
 * `level_off[]` / `level_nodes[]`. Verifies topological causality + same-depth independence.
 * Returns 1 on success, 0 on any invariant violation. */
int kont_spec_tree_finalize(kont_spec_tree_t *t);

/* Zero-Clone Depth-Parallel Hybrid-SSM Recurrence Kernel (Reference & Portable C11):
 * Runs an exact linear-recurrent SSM step (`S_i = decay[i] * S_{parent[i]} + k[i] * v[i]^T`,
 * `out[i] = S_i * q[i]`) in `max_depth + 1` depth-parallel levels reading ONLY from
 * `live_init_state` (for root 0) or `ssm_ring[parent[i]]` (depth d-1) and writing ONLY
 * to disjoint `ssm_ring[i]` — allocating ZERO extra per-branch state clones!
 * Bit-for-bit (`memcmp == 0`) identical to serial token-by-token evaluation along every path. */
int kont_spec_tree_eval_ssm_depth_parallel(const kont_spec_tree_t *t,
                                           uint32_t state_dim,
                                           const float *live_init_state,
                                           const float *node_decay,
                                           const float *node_k,
                                           const float *node_v,
                                           const float *node_q,
                                           float *ssm_ring,
                                           float *node_out);

/* Winning-Path Extraction (Exact Greedy / Verified Target Token Matching):
 * Given `target_next[0..n_nodes-1]` (the target model's verified next token at each tree node),
 * walks from root 0 choosing the verified child `c` with `token[c] == target_next[cur]` (if any),
 * repeating until mismatch or leaf, then emits the final bonus token `target_next[winning_node]`.
 * Also computes `linear_branch0_accepted` (first-child-only chain) to prove dominance. */
int kont_spec_tree_extract_winning_path(const kont_spec_tree_t *t,
                                        const int32_t *target_next,
                                        kont_spec_tree_commit_t *out);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_SPEC_TREE_H */
