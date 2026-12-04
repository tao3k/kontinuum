/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XIX-1B (ADR-0070): Public C ABI for Depth-Parallel Zero-Clone
 * Parent-Indexed Hybrid-SSM + GQA Speculative Tree Verification & Commit.
 *
 * Formal grounding:
 *   - Lean 4: `dev/proofs/lean/TreeSpecHybridSsmSafety.lean` (5/5 theorems)
 *   - Quint Apalache: `dev/proofs/quint/tree-spec-hybrid-ssm/` (NoError + 5 mutants)
 */

#ifndef KONT_ABI_SPEC_TREE_H
#define KONT_ABI_SPEC_TREE_H

#ifdef __cplusplus
extern "C" {
#endif

/* Depth-Parallel Zero-Clone Parent-Indexed Speculative Tree Verification Step.
 *
 * Evaluates a causal speculative tree of `n_nodes` (`1 <= n_nodes <= 64`) rooted
 * at node 0 (`node_parents[0] == -1`, `0 <= node_parents[i] < i` for `i > 0`)
 * at base sequence position `cur_pos` in ONE batched forward pass with ZERO
 * extra 64 MiB Hybrid-SSM branch clones:
 *   - Every node `i` reads its parent's SSM `(conv, state)` from read-only `seq`
 *     (if `parent[i] < 0`) or `spec_ssm_ring[parent[i]]` (depth `d - 1`) and
 *     writes strictly to disjoint `spec_ssm_ring[i]`.
 *   - Every node `i` attends to read-only prefix KV `[0..cur_pos-1]` plus ONLY
 *     its causal ancestor tree nodes (`(ancestor_mask[i] >> j) & 1`).
 *   - Extracts the unique exact winning path `0 = p_0 -> ... -> p_k`, commits
 *     ONLY the winning SSM ring slot `p_k` and winning KV path `p_0..p_k` into
 *     `seq` (bit-exact 0-ULP parity with serial B=1 decode), and returns `k + 1`
 *     committed tokens (`< 0` on error).
 */
int32_t kont_engine_spec_tree_parent_verify_step(
    kont_engine_t *eng,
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
    uint32_t *out_linear_branch0_accepted);

#ifdef __cplusplus
}
#endif

#endif /* KONT_ABI_SPEC_TREE_H */
