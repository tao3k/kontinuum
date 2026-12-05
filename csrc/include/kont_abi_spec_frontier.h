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

/* ── ADR-0071 Step 2 (Stage XXI-2): DraftProvider Top-K, Mixed-Depth T=1<->T=3 & MoE Strata ── */

/* Deterministic top-K token + softmax probability extraction from batch row `row` FP32 logits
 * (tie-break by smallest token ID; returns count written in `[0..min(k,16,V)]`). */
int32_t kont_engine_row_topk_tokens(const kont_engine_t *eng, uint32_t row, uint32_t k,
                                    int32_t *out_ids, float *out_probs);

/* Coalesced Mixed-Depth T=1 <-> T=target batch decode step:
 *   1. Executes ONE coalesced B=n_reqs T=1 CAPTURE_CORE0 forward pass (Coda-only backup on SSM).
 *   2. Easy rows (margin >= margin_thresh && p1 >= prob_thresh, or pinned target_pass==1) exit
 *      immediately at T=1 (-33.3% layers, keeping fresh T=1 Coda state).
 *   3. Hard rows restore pre-step Coda SSM and execute ONE coalesced B=n_hard RESUME_CORE1 pass
 *      (-41.7% skip, 0-ULP exact vs serial T=target). Skips T=target entirely when n_hard == 0!
 * Fail-closed return codes: n_reqs on success, -1 pre-mutation, -2 post-mutation (BUG F). */
int32_t kont_engine_mixed_depth_batch_step(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                           uint32_t n_reqs, kont_seq_t *const *seqs,
                                           const uint32_t *cur_pos, const int32_t *cur_tok,
                                           const uint32_t *pinned_target_passes,
                                           uint32_t default_target_passes,
                                           float margin_thresh, float prob_thresh,
                                           int32_t deterministic_gemm,
                                           int32_t *out_tokens,
                                           uint32_t *out_used_passes,
                                           float *out_margins);

/* Convenience wrapper reading (seqs, positions, in_tokens) staged in `bc`. */
int32_t kont_engine_mixed_depth_batch_from_bc(kont_engine_t *eng, kont_batch_ctx_t *bc,
                                              const uint32_t *pinned_target_passes,
                                              uint32_t default_target_passes,
                                              float margin_thresh, float prob_thresh,
                                              int32_t deterministic_gemm,
                                              int32_t *out_tokens,
                                              uint32_t *out_used_passes,
                                              float *out_margins);

/* Live Sparse MoE 3-Tier Strata Cache model attachment & flat stats FFI (15 uint64 words). */
int32_t  kont_model_attach_moe_strata(kont_model_t *m, uint64_t expert_bytes,
                                      uint64_t hot_cap_bytes, uint64_t warm_cap_bytes);
uint32_t kont_model_moe_strata_reclaim(kont_model_t *m);
uint32_t kont_model_moe_strata_reclaim_tri(kont_model_t *m, uint64_t min_parked_epoch);
void     kont_model_moe_strata_set_min_parked_epoch(kont_model_t *m, uint64_t min_parked_epoch);
uint64_t kont_model_moe_strata_reclaim_skipped_parked(const kont_model_t *m);
int32_t  kont_model_moe_strata_stats_flat(const kont_model_t *m, uint64_t *out_u64_15);

/* Step 2 0-ULP conformance & regression oracle (top-K tie-break, mixed-depth [easy,hard,easy]
 * & all-easy parity vs serial T=1/T=3, BUG F -2 custody, live MoE strata attach/record). */
int32_t kont_verify_spec_frontier_step2_0ulp(const char *backend_name);

/* Step 3 BUG H root-cause regression oracle: d_k=d_v=128 zero-clone depth-parallel SSM
 * spec-tree across F32 (CPU+Metal), F16 & Q8_0 (Metal) vs branch-chain oracle (depth-3 leaf
 * commit + partial rollback + follow-up token parity + zero KV/SSM slab leaks). */
int32_t kont_verify_spec_frontier_step3_q8_tree_0ulp(const char *backend_name);

/* Step 4 (Stage XXI-4): Portable C11 native zero-extra-model-RAM MTPHead forward projector.
 * Fail-closed validates `hidden_dim`, `wt_fc [H, 2*H]`, `vocab_size > 0`, and `0 <= root_tok < V`
 * (Step4AdaptiveDraftLinearFastpathAndMtp.lean Thm 5). When `last_hidden == NULL`, seeds from
 * `emb[root_tok]`. Clamps `max_steps <= 8`, stops before `eos_id`, strict `>` argmax tie-break. */
int32_t kont_model_mtp_propose_tokens(const kont_model_t *m, const float *last_hidden,
                                      int32_t root_tok, uint32_t max_steps,
                                      int32_t eos_id, int32_t *out_tokens);

#ifdef __cplusplus
}
#endif

#endif /* KONT_ABI_SPEC_FRONTIER_H */
