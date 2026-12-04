/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0071 Step 1 (Stage XXI-1): Unified SpecFrontier Forest Verification &
 * Stride-S Sparse Hybrid-SSM Replay Public C ABI (`kont_abi_spec_frontier.h`).
 *
 * Subsumes single-token decode, multi-request continuous batch, linear
 * speculation, coalesced multi-request Byte-DFA/SplitMix64 co-execution,
 * Looped `RESUME_CORE1` dynamic depth (`entry_stage`/`target_pass`), and
 * zero-clone depth-parallel Spec-Tree under ONE forest contract.
 *
 * Formal grounding:
 *   - Lean 4: `ZeroTransitionRootArchitecture.lean` (8/8 theorems)
 *   - Lean 4: `Step1SpecFrontierLayoutAndSparseRing.lean` (7/7 theorems)
 *   - Quint Apalache: `zero-transition-root-architecture` (18 VCs, 7 mutants)
 *   - Quint Apalache: `step1-frontier-sparse-ssm` (18 VCs, 9 mutants)
 */

#ifndef KONT_ABI_SPEC_FRONTIER_H
#define KONT_ABI_SPEC_FRONTIER_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SPEC_FRONTIER_MAX_NODES   64u
#define KONT_SPEC_FRONTIER_MAX_DEPTH   16u
#define KONT_SPEC_FRONTIER_MAX_REQS    64u
#define KONT_SPEC_FRONTIER_SPARSE_DEF  4u

typedef struct {
    uint32_t n_nodes;
    uint32_t max_depth;
    uint32_t n_reqs;
    uint32_t stride_s;                                       /* 0/1=dense, >=2=sparse per-chain stride */
    uint8_t  is_tree;                                        /* 1 iff any node has >= 2 children */
    int      finalized;
    int32_t  token_id[KONT_SPEC_FRONTIER_MAX_NODES];
    int32_t  parent[KONT_SPEC_FRONTIER_MAX_NODES];           /* -1 for per-request root; else 0 <= p < i */
    uint32_t req_id[KONT_SPEC_FRONTIER_MAX_NODES];           /* parent[i]>=0 => req_id[parent[i]]==req_id[i] */
    uint32_t pos[KONT_SPEC_FRONTIER_MAX_NODES];
    uint32_t depth[KONT_SPEC_FRONTIER_MAX_NODES];
    uint8_t  entry_stage[KONT_SPEC_FRONTIER_MAX_NODES];      /* 0=FULL, 1=RESUME_CORE1 (40L skip) */
    uint8_t  target_pass[KONT_SPEC_FRONTIER_MAX_NODES];      /* per-node target Looped active_passes */
    uint8_t  is_leaf[KONT_SPEC_FRONTIER_MAX_NODES];
    uint64_t ancestor_mask[KONT_SPEC_FRONTIER_MAX_NODES];
    uint32_t level_off[KONT_SPEC_FRONTIER_MAX_DEPTH + 2u];
    uint32_t level_nodes[KONT_SPEC_FRONTIER_MAX_NODES];
} kont_spec_frontier_t;

typedef struct {
    kont_seq_t    *seq;
    uint32_t       start_pos;
    const int32_t *tokens;
    uint32_t       count;
} kont_spec_frontier_replay_t;

/* Forest construction & strict causal / same-request validation. */
void    kont_spec_frontier_init(kont_spec_frontier_t *f, uint32_t stride_s);
int32_t kont_spec_frontier_add_node(kont_spec_frontier_t *f, int32_t parent_idx,
                                    uint32_t req_id, uint32_t pos, int32_t token_id,
                                    uint8_t entry_stage, uint8_t target_pass);
int     kont_spec_frontier_finalize(kont_spec_frontier_t *f);

/* Canonical O(1) prefix COW adoption + sole-owner decoupled-SSM move-borrow transfer. */
int     kont_spec_frontier_adopt_fork(kont_seq_t *dst_seq, kont_seq_t *scratch,
                                      uint32_t keep_blks, int borrowed_ssm);

/* Restore exact anchor sparse/dense SSM ring slot into `scratch` and optionally emit
 * a bounded (`count < stride`) 0-ULP replay descriptor into `out_replay`. */
int     kont_spec_frontier_commit_chain_ssm_sparse(const kont_model_t *m,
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
                                                   kont_spec_frontier_replay_t *out_replay);

/* Execute ONE coalesced `compute_logits=0` 0-ULP replay wave across all mismatching requests. */
int     kont_spec_frontier_exec_replay(kont_engine_t *eng,
                                       kont_batch_ctx_t *bc,
                                       const kont_spec_frontier_replay_t *items,
                                       uint32_t n_items,
                                       int32_t deterministic_gemm);

/* Explicit sparse/dense ring-slot commit (exposed for Scheme `smp-spec-verify.ss`). */
int32_t kont_hybrid_ssm_commit_ring_slot(const kont_model_t *m, kont_seq_t *seq,
                                         uint32_t win_blk, const kont_batch_ctx_t *bc,
                                         uint32_t ring_slot, int allow_tail_fastpath,
                                         uint32_t win_row);

/* Comprehensive 0-ULP conformance & regression oracle (BUG A/B/C, sparse S=4 replay,
 * heterogeneous L=5/L=8 ckpt_base disjointness, live-engine pass escalation fail-closed). */
int32_t kont_verify_spec_frontier_0ulp(const char *backend_name);

#ifdef __cplusplus
}
#endif

#endif /* KONT_ABI_SPEC_FRONTIER_H */
