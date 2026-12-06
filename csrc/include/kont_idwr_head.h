/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Native Zero-Copy `mmap` C11 + Apple AMX Runtime for Real `OpenJev-4B`
 * `decision_head.safetensors` (`csrc/include/kont_idwr_head.h`):
 *   - Directly `mmap`s `shenjunhao/OpenJev-4B`'s 30-tensor `decision_head.safetensors`
 *     (`hidden_size=2560, set_dim=512, set_layers=2, set_heads=8, ffn_dim=2048`)
 *   - Load-time Algebraic Bilinear Folding:
 *       M_compat = (W_o_compat^T * W_q_compat) / sqrt(512)
 *     deletes `K` per-option `[512 x 512]` compatibility GEMMs at 0-ULP exactness
 *   - Zero Python / PyTorch dependency at runtime; exact parity with `head.py`
 *     + `set_interactor.py`.
 */

#ifndef KONT_IDWR_HEAD_H
#define KONT_IDWR_HEAD_H

#include <stddef.h>
#include <stdint.h>
#include "kont_idwr.h"
#include "kont_emmu_cartridge.h"
#include "kont_emmu_packstore.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_OPENJEV_INPUT_DIM  2560u
#define KONT_OPENJEV_SET_DIM    512u
#define KONT_OPENJEV_SET_LAYERS 2u
#define KONT_OPENJEV_SET_HEADS  8u
#define KONT_OPENJEV_HEAD_DIM   64u
#define KONT_OPENJEV_FFN_DIM    2048u

typedef struct kont_openjev_head kont_openjev_head_t;

/* Zero-copy `mmap` loader for real `decision_head.safetensors` + load-time
 * algebraic bilinear folding `M_compat = (W_o_compat^T * W_q_compat) / sqrt(512)`. */
kont_openjev_head_t *kont_openjev_head_open(const char *safetensors_path);
void                 kont_openjev_head_close(kont_openjev_head_t *head);

/* Exact FP32 evaluation using Apple AMX (`cblas_sgemm` when `KONT_ENABLE_ACCELERATE`)
 * + folded bilinear compatibility head. Writes compact 96 B `kont_idwr_result_t`.
 *   - `question_h`: `[2560]` float32 terminal hidden state of shared State+Question
 *   - `option_h`:   `[num_options * 2560]` float32 terminal hidden states of K options */
int32_t kont_openjev_head_eval_f32(const kont_openjev_head_t *head,
                                   const float *question_h,
                                   const float *option_h,
                                   uint32_t num_options,
                                   float temperature,
                                   kont_idwr_result_t *out_res);

/* Evaluate with simulated symmetric weight quantization on projections/blocks
 * (`quant_bits` in {16, 8, 4, 1}; 0 or 32 => exact FP32) to measure real-weight
 * Brier calibration delta (`REQ-IDWR-5`) on the actual `OpenJev-4B` checkpoint. */
int32_t kont_openjev_head_eval_quant_f32(const kont_openjev_head_t *head,
                                         const float *question_h,
                                         const float *option_h,
                                         uint32_t num_options,
                                         float temperature,
                                         uint32_t quant_bits,
                                         kont_idwr_result_t *out_res);

/* Inspect loaded head metadata: returns 1 on valid loaded head. */
int32_t kont_openjev_head_info(const kont_openjev_head_t *head,
                               uint32_t *out_input_dim,
                               uint32_t *out_set_dim,
                               uint32_t *out_set_layers,
                               uint32_t *out_set_heads,
                               uint64_t *out_file_bytes);

/* Zero-copy read-only weight table view for GPU backends (`metal_openjev_head.m`). */
typedef struct {
    const float *q_proj_w, *q_proj_b;
    const float *o_proj_w, *o_proj_b;
    const float *m_compat; /* Folded `(W_o_compat^T * W_q_compat) / sqrt(512)` */
    const float *attn_norm_w[KONT_OPENJEV_SET_LAYERS];
    const float *attn_norm_b[KONT_OPENJEV_SET_LAYERS];
    const float *in_proj_w[KONT_OPENJEV_SET_LAYERS];
    const float *in_proj_b[KONT_OPENJEV_SET_LAYERS];
    const float *out_proj_w[KONT_OPENJEV_SET_LAYERS];
    const float *out_proj_b[KONT_OPENJEV_SET_LAYERS];
    const float *ffn_norm_w[KONT_OPENJEV_SET_LAYERS];
    const float *ffn_norm_b[KONT_OPENJEV_SET_LAYERS];
    const float *ffn0_w[KONT_OPENJEV_SET_LAYERS];
    const float *ffn0_b[KONT_OPENJEV_SET_LAYERS];
    const float *ffn2_w[KONT_OPENJEV_SET_LAYERS];
    const float *ffn2_b[KONT_OPENJEV_SET_LAYERS];
} kont_openjev_head_view_t;

int32_t kont_openjev_head_view(const kont_openjev_head_t *head,
                               kont_openjev_head_view_t *out_view);

/* Apple Silicon Metal GPU FP16 (`18.9 MB`) single-CB runtime for real `decision_head.safetensors`. */
typedef struct kont_metal_openjev_head kont_metal_openjev_head_t;
kont_metal_openjev_head_t *kont_metal_openjev_head_open(const char *safetensors_path);
void                       kont_metal_openjev_head_close(kont_metal_openjev_head_t *mhead);
int32_t                    kont_metal_openjev_head_eval(kont_metal_openjev_head_t *mhead,
                                                        const float *question_h,
                                                        const float *option_h,
                                                        uint32_t num_options,
                                                        float temperature,
                                                        uint32_t n_bench_waves,
                                                        kont_idwr_result_t *out_res,
                                                        double *out_hw_gpu_us);

/* Extract final RMSNorm-normalized hidden vector `RMSNorm(bc->X[row_idx], m->rms_final, eps)`
 * directly from a `KONT_SLICE_EXIT_SAVE_X` batch execution (0 lm_head GEMM overhead). */
struct kont_model;
struct kont_batch_ctx;
struct kont_engine;
struct kont_arena;
int32_t kont_idwr_extract_normed_hidden(const struct kont_model *model,
                                        const struct kont_batch_ctx *bc,
                                        uint32_t row_idx,
                                        float *out_h);

/* Phase 8: Unified Zero-Clone SpecTree + Adaptive Zero-Recompute Split-Depth
 * (`L=0..16 -> L=16..32`) Single-Backbone OpenJev-4B Decision Wave Engine. */
#define KONT_IDWR_WAVE_UNIFIED_1WAVE_TREE   1u /* Prefix + K options in ONE SpecTree (<= 64 nodes, 1x weights, 0 clones) */
#define KONT_IDWR_WAVE_SHARED_PREFIX_TREE   2u /* Long prefix prefill + K options in ONE zero-clone SpecTree (<= 64 opts) */
#define KONT_IDWR_WAVE_LARGE_OPT_BATCH      3u /* Phase 9: Unbounded Zero-Clone OptionForest (K<=20, any len, 0 SSM clones, Chunk-16 AMX) */
#define KONT_IDWR_WAVE_OPTION_FOREST        3u /* Alias for unbounded zero-clone OptionForest */
#define KONT_IDWR_WAVE_SESSION_SPECTREE     4u /* Phase 10: 1-Weight-Scan Zero-Mutation SpecTree on Persistent Prefix Session */
#define KONT_IDWR_WAVE_FORK_STAR            5u /* Phase 11: Unbounded Register-Resident 1-Weight-Scan ForkStar (K<=20, any len, 1 SSM slot) */
#define KONT_IDWR_WAVE_MULTI_FORK           6u /* Phase 12: Batched M-tree Multi-Fork (1..8 concurrent decisions in 1 weight scan) */
#define KONT_IDWR_MAX_MULTI_TREES           8u
#define KONT_IDWR_MAX_MULTI_BRANCHES        64u

typedef struct {
    uint32_t path_kind;        /* KONT_IDWR_WAVE_* */
    uint32_t layers_ran;       /* 16 (early exit) or 32 (full / lossless continuation) */
    uint32_t early_exited;     /* 1 if stopped at early_exit_layer with 0 wasted recompute */
    uint32_t escalated_clean;  /* 1 if resumed losslessly at [early_exit_layer..n_layers) */
    uint32_t ssm_clones_saved; /* Number of SSM slot clones avoided via zero-clone SpecTree */
    uint32_t lcop_tokens_saved;/* Option tokens eliminated by automatic LCOP trie factorization */
    uint64_t ssm_bytes_saved;  /* Bytes of SSM memcpy avoided */
    double   backbone_us;      /* Total backbone wall-clock microseconds */
    double   head_gpu_us;      /* Metal FP16 decision_head hardware GPU microseconds */
    double   total_us;         /* End-to-end decision wave microseconds */
} kont_idwr_wave_stats_t;

int32_t kont_idwr_openjev_eval_wave(struct kont_engine *eng,
                                    const struct kont_model *model,
                                    struct kont_arena *arena,
                                    struct kont_batch_ctx *bc,
                                    kont_metal_openjev_head_t *mhead,
                                    const kont_openjev_head_t *cpu_head,
                                    const int32_t *prefix_tokens,
                                    uint32_t n_prefix,
                                    const int32_t *opt_tokens_flat,
                                    const uint32_t *opt_lens,
                                    uint32_t num_options,
                                    uint32_t early_exit_layer,
                                    uint32_t tau_ee_milli,
                                    uint32_t tau_margin_milli,
                                    float temperature,
                                    int32_t deterministic_gemm,
                                    kont_idwr_result_t *out_res,
                                    kont_idwr_wave_stats_t *out_stats);

/* Phase 11 (Rebased to ADR-0081 EMMU): EMMU Scope-Native IDWR Engine (`idwr_openjev_session.c` + `idwr_emmu_gdn_codec.c`).
 * Replaces legacy 1D prefix-KV caching with model-agnostic, dynamically regulated EMMU custody:
 *   - ZERO hardcoded payload ratios: derives exact `gdn_state` vs `attn_kv` byte budgets live
 *     from `model->layer_kinds`, context length `L`, per-head spectral contraction `rho_h`,
 *     Plane-B `shadow_price`, `host_pressure`, and IDWR verification state (`kont_idwr_emmu_adapt_payload_plan`).
 *   - Full EMMU custody: Dual-Plane 64B Seqlock (`kont_emmu_arena_t`), Split-Merkle (`H_spine`/`H_dirty`),
 *     Weaver tenant isolation, SRFI-226 16B virtual capability, Anti-Trap firewall, ARM64 NEON
 *     Ghost-Resonance scan, Head-Stratified CoW GDN Tier-3 atomic cartridges, and Phase-4 Symbolic Escape.
 *   - Physical execution via Pareto-optimal Unbounded Register-Resident SRAM-Tiled `ForkStar`
 *     (`max_ssm_slots = 1`) or Chunk-16 AMX + Flash-GQA `OptionForest` (`max_ssm_slots >= 2`). */
typedef struct kont_idwr_emmu_scope kont_idwr_emmu_scope_t;

/* Dynamically regulated EMMU payload & phase plan (ZERO hardcoded 75/25 ratios). */
typedef struct {
    uint32_t n_gdn_layers;      /* Derived live from model->layer_kinds */
    uint32_t n_attn_layers;     /* Derived live from model->layer_kinds */
    uint64_t gdn_active_bytes;  /* Active recurrent GDN state bytes (O(1) in L) */
    uint64_t attn_kv_bytes;     /* Active Attention KV bytes at current length L (O(L)) */
    uint32_t gdn_share_milli;   /* Live dynamic gdn_active / (gdn_active + attn_kv) in permille */
    uint32_t attn_share_milli;  /* Live dynamic attn_kv / (gdn_active + attn_kv) in permille */
    uint32_t target_phase;      /* Recommended KONT_EMMU_PHASE_{LIQUID,CRYSTALLINE,SYMBOLIC} */
    uint32_t recommended_path;  /* Recommended KONT_IDWR_WAVE_{FORK_STAR,OPTION_FOREST} */
    uint32_t strat_park_now;    /* 1 = park GDN to stratified NEON cartridge under current pressure/price */
    uint32_t symbolic_escape;   /* 1 = verified & halted -> release tensor payloads, keep symbolic_fact */
} kont_idwr_emmu_payload_plan_t;

int32_t  kont_idwr_emmu_adapt_payload_plan(const kont_idwr_emmu_scope_t *scope,
                                           uint32_t wave_tokens,
                                           uint32_t host_pressure,
                                           uint32_t verified_milestone,
                                           uint32_t idwr_halt_confirmed,
                                           kont_idwr_emmu_payload_plan_t *out_plan);

kont_idwr_emmu_scope_t *kont_idwr_emmu_scope_open(struct kont_engine *eng,
                                                  const struct kont_model *model,
                                                  struct kont_arena *arena,
                                                  struct kont_batch_ctx *bc,
                                                  kont_metal_openjev_head_t *mhead,
                                                  const kont_openjev_head_t *cpu_head,
                                                  kont_emmu_arena_t *emmu,
                                                  uint32_t emmu_slot,
                                                  uint32_t weaver_domain_tag,
                                                  uint32_t max_blocks,
                                                  int32_t deterministic_gemm);
kont_idwr_emmu_scope_t *kont_idwr_emmu_scope_fork(const kont_idwr_emmu_scope_t *parent,
                                                  uint32_t child_emmu_slot);
int32_t  kont_idwr_emmu_scope_publish(kont_idwr_emmu_scope_t *scope,
                                      const uint8_t *spine_sig,
                                      size_t spine_sig_len,
                                      const int32_t *tokens,
                                      uint32_t n_tokens,
                                      const uint8_t ghost_sig[16],
                                      uint8_t segment_role);
int32_t  kont_idwr_emmu_scope_decide(kont_idwr_emmu_scope_t *scope,
                                     uint32_t req_weaver_domain,
                                     const int32_t *question_tokens,
                                     uint32_t n_question,
                                     const int32_t *opt_tokens_flat,
                                     const uint32_t *opt_lens,
                                     uint32_t num_options,
                                     uint32_t early_exit_layer,
                                     uint32_t tau_ee_milli,
                                     uint32_t tau_margin_milli,
                                     float temperature,
                                     kont_idwr_result_t *out_res,
                                     kont_idwr_wave_stats_t *out_stats);
int32_t  kont_idwr_emmu_scope_decide_multi(kont_idwr_emmu_scope_t *scope,
                                           uint32_t req_weaver_domain,
                                           uint32_t n_trees,
                                           const int32_t *q_tokens_flat,
                                           const uint32_t *q_lens,
                                           const int32_t *opt_tokens_flat,
                                           const uint32_t *opt_lens_flat,
                                           const uint32_t *opt_counts,
                                           float temperature,
                                           kont_idwr_result_t *out_results,
                                           kont_idwr_wave_stats_t *out_stats);
int32_t  kont_idwr_emmu_scope_decide_multi_adaptive(kont_idwr_emmu_scope_t *scope,
                                                    uint32_t req_weaver_domain,
                                                    uint32_t n_trees,
                                                    const int32_t *q_tokens_flat,
                                                    const uint32_t *q_lens,
                                                    const int32_t *opt_tokens_flat,
                                                    const uint32_t *opt_lens_flat,
                                                    const uint32_t *opt_counts,
                                                    uint32_t early_exit_layer,
                                                    uint32_t tau_ee_milli,
                                                    uint32_t tau_margin_milli,
                                                    float temperature,
                                                    kont_idwr_result_t *out_results,
                                                    kont_idwr_wave_stats_t *out_stats);
int32_t  kont_idwr_emmu_scope_extract_gdn_f32(const kont_idwr_emmu_scope_t *scope,
                                              float *out_heads_f32,
                                              float *out_conv_f32);
int32_t  kont_idwr_emmu_scope_park_cartridge(kont_idwr_emmu_scope_t *scope,
                                             const char *cart_path,
                                             uint32_t chunk_len,
                                             const float *parent_heads_f32,
                                             const uint8_t *parent_h_spine,
                                             uint32_t verify_and_escape,
                                             uint32_t nvme_block_id,
                                             kont_emmu_strat_summary_t *out_strat,
                                             kont_emmu_cart_stats_t *out_cart);
int32_t  kont_idwr_emmu_scope_repark_symbolic(kont_idwr_emmu_scope_t *scope,
                                              uint32_t nvme_block_id);
int32_t  kont_idwr_emmu_scope_recall_cartridge(kont_idwr_emmu_scope_t *scope,
                                               uint32_t req_weaver_domain,
                                               const char *cart_path,
                                               const float *parent_heads_f32,
                                               const uint8_t *parent_h_spine,
                                               kont_emmu_cart_stats_t *out_cart);
int32_t  kont_idwr_emmu_scope_ghost_lookup(const kont_emmu_arena_t *emmu,
                                           const uint8_t query_sig[16],
                                           uint32_t req_weaver_domain,
                                           uint32_t max_hamming,
                                           kont_emmu_ghost_hit_t *out_hit);
uint32_t kont_idwr_emmu_scope_len(const kont_idwr_emmu_scope_t *scope);
int32_t  kont_idwr_emmu_scope_h_spine(const kont_idwr_emmu_scope_t *scope, uint8_t out_h_spine[32]);
void     kont_idwr_emmu_scope_close(kont_idwr_emmu_scope_t *scope);

/* Phase 14 (`EMMU-HDS` — Hierarchical Epistemic Decision & Multi-Step Search Engine, `idwr_emmu_hds.c`):
 * Breaks the flat `K <= 20` ceiling to unbounded `K = 50..4,096+` in `O(log K)` contextual waves
 * via Adaptive Beam-2 `Multi-Fork` + mandatory `opt_0` escape + `REQ-IDWR-6` early-exit, and
 * unifies Zero-Decode $S_K$-Equivariant Trajectory Selection with CoW Scope Fork & Tier-3 Backtracking. */
#define KONT_IDWR_HIER_ESCAPED_ID  0xFFFFFFFFu

typedef struct {
    uint32_t       is_leaf;       /* 1 = terminal action/tool/memory leaf, 0 = internal routing node */
    uint32_t       leaf_id;       /* Caller-owned global ID when is_leaf == 1 */
    const int32_t *label_tokens;  /* Native `<OPTION>...</OPTION>` tokens describing this node */
    uint32_t       label_len;
    uint32_t       first_child;   /* Index into nodes[] when is_leaf == 0 */
    uint32_t       num_children;  /* 1..19 children (slot 0 reserved for opt_0 escape sentinel) */
} kont_idwr_hier_node_t;

typedef struct {
    uint32_t chosen_leaf_id;  /* Global leaf_id, or KONT_IDWR_HIER_ESCAPED_ID on Null-Option Escape */
    uint32_t escaped;         /* 1 if escaped via opt_0 sentinel */
    uint32_t depth_traversed; /* Number of tree levels evaluated (O(log K)) */
    uint32_t nodes_expanded;  /* Total internal routing waves evaluated */
    uint32_t beam2_triggers;  /* Number of borderline levels expanded via Beam-2 Multi-Fork */
    uint32_t early_exits;     /* Number of levels resolved early via REQ-IDWR-6 */
    float    joint_prob;      /* Exact hierarchical posterior P(leaf | state) in [0, 1] */
    double   backbone_us;
    double   head_gpu_us;
    double   total_us;
} kont_idwr_hier_result_t;

int32_t kont_idwr_emmu_scope_decide_hier(kont_idwr_emmu_scope_t *scope,
                                         uint32_t req_weaver_domain,
                                         const int32_t *question_tokens,
                                         uint32_t n_question,
                                         const int32_t *opt0_escape_tokens,
                                         uint32_t n_opt0_escape,
                                         const kont_idwr_hier_node_t *nodes,
                                         uint32_t num_nodes,
                                         uint32_t root_idx,
                                         uint32_t tau_escape_internal_milli,
                                         uint32_t tau_beam_milli,
                                         uint32_t early_exit_layer,
                                         uint32_t tau_ee_milli,
                                         uint32_t tau_margin_milli,
                                         float temperature,
                                         kont_idwr_hier_result_t *out_res);

int32_t kont_idwr_emmu_search_step_fork(kont_idwr_emmu_scope_t *parent_scope,
                                        uint32_t req_weaver_domain,
                                        uint32_t child_emmu_slot,
                                        const int32_t *question_tokens,
                                        uint32_t n_question,
                                        const int32_t *cand_tokens_flat,
                                        const uint32_t *cand_lens,
                                        uint32_t num_candidates,
                                        const uint8_t child_ghost_sig[16],
                                        const char *opt_park_parent_cart_path,
                                        float temperature,
                                        kont_idwr_result_t *out_decision,
                                        kont_idwr_emmu_scope_t **out_winner_scope,
                                        kont_idwr_wave_stats_t *out_stats);

/* Phase 15 (`EMMU-MemTree` & Verifier-Guided $O(1)$-VRAM Backtracking Engine):
 *   - Tenant-isolated & DRed-safe `O(log M)` contextual memory retrieval (`memtree_recall`),
 *     pruning cross-tenant and DRed-retracted leaves fail-closed BEFORE GPU evaluation.
 *   - Profile-agnostic Verifier-Guided Backtracking Loop (`search_verify_loop`) driving any
 *     Open-World POO Epistemic Engine Mesh collaboration with `<= 2` live SSM slots. */
typedef struct {
    uint32_t    weaver_domain_tag; /* Tenant owner of this memory node/leaf (0 = shared internal dir) */
    uint32_t    dred_alive;        /* 1 = valid live memory, 0 = DRed-retracted (fail-closed masked!) */
    const char *opt_cart_path;     /* Optional Tier-3 cartridge path for 64 ms teleport recall */
} kont_idwr_memtree_guard_t;

int32_t kont_idwr_emmu_memtree_recall(kont_idwr_emmu_scope_t *query_scope,
                                      uint32_t req_weaver_domain,
                                      const int32_t *question_tokens,
                                      uint32_t n_question,
                                      const int32_t *opt0_absent_tokens,
                                      uint32_t n_opt0_absent,
                                      const kont_idwr_hier_node_t *nodes,
                                      const kont_idwr_memtree_guard_t *guards,
                                      uint32_t num_nodes,
                                      uint32_t root_idx,
                                      uint32_t tau_escape_internal_milli,
                                      uint32_t tau_beam_milli,
                                      float temperature,
                                      kont_idwr_hier_result_t *out_res,
                                      uint32_t *out_pruned_leaves);

typedef int32_t (*kont_idwr_verifier_cb_t)(kont_idwr_emmu_scope_t *candidate_scope,
                                           uint32_t candidate_idx,
                                           void *user_ctx);

typedef struct {
    uint32_t verified_ok;       /* 1 if a candidate passed the execution oracle */
    uint32_t winning_cand_idx;  /* Index in [0..num_candidates-1], or UINT32_MAX if all failed */
    uint32_t attempts;          /* Total verifier oracle executions */
    uint32_t backtracks;        /* Total 64 ms Tier-3 cartridge backtrack recalls performed */
    uint32_t peak_live_ssm;     /* Strictly <= 2 (O(1) VRAM bound regardless of candidate count) */
    double   recall_us_total;   /* Cumulative Tier-3 cartridge recall microseconds */
    double   total_us;
} kont_idwr_search_episode_stats_t;

int32_t kont_idwr_emmu_search_verify_loop(kont_idwr_emmu_scope_t *parent_scope,
                                          uint32_t req_weaver_domain,
                                          uint32_t child_emmu_slot,
                                          const int32_t *question_tokens,
                                          uint32_t n_question,
                                          const int32_t *cand_tokens_flat,
                                          const uint32_t *cand_lens,
                                          uint32_t num_candidates,
                                          const uint8_t child_ghost_sig[16],
                                          const char *park_cart_path,
                                          uint32_t max_backtracks,
                                          float temperature,
                                          kont_idwr_verifier_cb_t verifier_cb,
                                          void *verifier_ctx,
                                          kont_idwr_emmu_scope_t **out_verified_scope,
                                          kont_idwr_search_episode_stats_t *out_stats);

/* Phase 20: Single-mmap zero-syscall PackStore Tier-3 park/recall/retract &
 * universal profile-agnostic live GPU autoregressive token generation. */
int32_t kont_idwr_emmu_scope_park_pack(kont_idwr_emmu_scope_t *scope,
                                       kont_emmu_packstore_t *pack,
                                       uint32_t chunk_len,
                                       const float *parent_heads_f32,
                                       const uint8_t *parent_h_spine,
                                       uint32_t verify_and_escape,
                                       uint32_t nvme_block_id,
                                       kont_emmu_strat_summary_t *out_strat,
                                       kont_emmu_pack_stats_t *out_stats);

int32_t kont_idwr_emmu_scope_recall_pack(kont_idwr_emmu_scope_t *scope,
                                         kont_emmu_packstore_t *pack,
                                         uint32_t req_weaver_domain,
                                         const float *parent_heads_f32,
                                         const uint8_t *parent_h_spine,
                                         kont_emmu_pack_stats_t *out_stats);

int32_t kont_idwr_emmu_scope_pack_retract_and_compact(kont_idwr_emmu_scope_t *scope,
                                                      kont_emmu_packstore_t *pack,
                                                      uint32_t req_weaver_domain,
                                                      kont_emmu_pack_stats_t *out_stats);

int32_t kont_idwr_emmu_scope_generate_tokens(kont_idwr_emmu_scope_t *scope,
                                             uint32_t req_weaver_domain,
                                             const int32_t *prompt_tokens,
                                             uint32_t n_prompt,
                                             uint32_t max_new_tokens,
                                             int32_t eos_token_id,
                                             int32_t *out_tokens,
                                             uint32_t *out_n_generated);

/* Phase 22: Zero-Copy Sparse-MoE `mmap` On-Demand Expert & Cold-PLE Pager (`REQ-IDWR-19`). */
typedef struct kont_idwr_sparse_pager kont_idwr_sparse_pager_t;

uint64_t kont_idwr_process_phys_footprint_kb(void);
kont_idwr_sparse_pager_t *kont_idwr_sparse_pager_open(const char *gguf_path,
                                                      uint32_t hot_expert_cap_mb,
                                                      uint32_t ple_cap_mb);
kont_idwr_sparse_pager_t *kont_idwr_sparse_pager_open_cached(const char *gguf_path,
                                                             const char *kidx_path,
                                                             uint32_t hot_expert_cap_mb,
                                                             uint32_t ple_cap_mb,
                                                             double *out_open_us,
                                                             uint32_t *out_kidx_hit);
void kont_idwr_sparse_pager_close(kont_idwr_sparse_pager_t *p);
int32_t kont_idwr_sparse_pager_get_stats(const kont_idwr_sparse_pager_t *p, uint64_t out10[10]);
int32_t kont_idwr_sparse_pager_prefetch_experts(kont_idwr_sparse_pager_t *p,
                                                uint32_t layer_idx,
                                                const uint32_t *expert_ids,
                                                uint32_t n_ids);
int32_t kont_idwr_sparse_pager_radvise_experts(kont_idwr_sparse_pager_t *p,
                                               uint32_t layer_idx,
                                               const uint32_t *expert_ids,
                                               uint32_t n_ids,
                                               double *out_submit_us);
int32_t kont_idwr_sparse_pager_touch_expert(kont_idwr_sparse_pager_t *p,
                                            uint32_t layer_idx,
                                            uint32_t expert_id,
                                            uint64_t *out_checksum,
                                            uint64_t *out_bytes,
                                            double *out_us);
int32_t kont_idwr_sparse_pager_stream_cold_expert(kont_idwr_sparse_pager_t *p,
                                                  uint32_t layer_idx,
                                                  uint32_t expert_id,
                                                  uint64_t *out_checksum,
                                                  uint64_t *out_bytes,
                                                  double *out_us);
int32_t kont_idwr_sparse_pager_lookup_ple_row(kont_idwr_sparse_pager_t *p,
                                              uint64_t row_idx,
                                              uint32_t row_bytes,
                                              uint64_t *out_checksum,
                                              double *out_us);
int32_t kont_idwr_sparse_pager_evict_cold(kont_idwr_sparse_pager_t *p);
int32_t kont_idwr_sparse_pager_copy_expert_nocache(const kont_idwr_sparse_pager_t *p,
                                                   uint32_t layer_idx,
                                                   uint32_t expert_id,
                                                   uint8_t *dst_buf,
                                                   size_t dst_cap,
                                                   size_t *out_bytes);

/* Phase 24: Data-driven GGUF `(gate, up, down)` tensor layout for Metal 3 AMX VPT dispatch. */
typedef struct {
    uint32_t gate_off;
    uint32_t gate_bytes;
    uint32_t up_off;
    uint32_t up_bytes;
    uint32_t down_off;
    uint32_t down_bytes;
    uint32_t total_bytes;
    uint32_t gate_vpt_dtype;
    uint32_t up_vpt_dtype;
    uint32_t down_vpt_dtype;
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t act_kind;        /* 0 = SiLU (split gate/up), 1 = GEGLU (fused gate_up) */
    uint32_t n_experts_layer;
} kont_idwr_expert_tensor_layout_t;

int32_t kont_idwr_sparse_pager_copy_expert_tensors_nocache(const kont_idwr_sparse_pager_t *p,
                                                           uint32_t layer_idx,
                                                           uint32_t expert_id,
                                                           uint8_t *dst_buf,
                                                           size_t dst_cap,
                                                           kont_idwr_expert_tensor_layout_t *out_layout);

/* Zero-Copy Direct-File Expert Metadata Locator (`0 B` read/copied). */
typedef struct {
    uint64_t gate_file_off;
    uint64_t up_file_off;
    uint64_t down_file_off;
    uint32_t gate_bytes;
    uint32_t up_bytes;
    uint32_t down_bytes;
    uint32_t gate_vpt_dtype;
    uint32_t up_vpt_dtype;
    uint32_t down_vpt_dtype;
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t act_kind;
    uint32_t n_experts_layer;
    uint32_t total_bytes;
} kont_idwr_expert_file_loc_t;

int32_t kont_idwr_sparse_pager_locate_expert_tensors(const kont_idwr_sparse_pager_t *p,
                                                     uint32_t layer_idx,
                                                     uint32_t expert_id,
                                                     kont_idwr_expert_file_loc_t *out_loc);

int32_t kont_idwr_sparse_pager_file_info(const kont_idwr_sparse_pager_t *p,
                                         int *out_fd,
                                         size_t *out_file_bytes,
                                         size_t *out_page_size);

/* Phase 23: Double-Buffered Zero-Copy Metal `bytesNoCopy` Ping-Pong Ring & Bounded LFU-Zipf L1 Pool (`REQ-IDWR-20`). */
typedef struct kont_idwr_pingpong_lfu kont_idwr_pingpong_lfu_t;

void    *kont_metal_default_device(void);
void    *kont_metal_new_command_queue(void *mtl_dev);
void    *kont_metal_new_shared_buffer(void *mtl_dev, size_t len, void **out_ptr);
void     kont_metal_release_obj(void *obj);
void    *kont_metal_wrap_bytes_nocopy(void *page_aligned_ptr, size_t len);
uint64_t kont_metal_nocopy_gpu_addr(void *mtl_buf);
uint64_t kont_metal_nocopy_verify_fnv64(void *mtl_buf, size_t n_bytes);
void     kont_metal_release_nocopy(void *mtl_buf);
uint64_t kont_metal_device_allocated_bytes(void *mtl_dev);

kont_idwr_pingpong_lfu_t *kont_idwr_pingpong_lfu_open(kont_idwr_sparse_pager_t *pager,
                                                      uint32_t l1_cap_mb);
void kont_idwr_pingpong_lfu_close(kont_idwr_pingpong_lfu_t *r);
int32_t kont_idwr_pingpong_lfu_prewarm(kont_idwr_pingpong_lfu_t *r,
                                       uint32_t n_layers,
                                       const uint32_t *expert_ids,
                                       uint32_t n_experts_per_layer,
                                       uint32_t *out_warmed_count,
                                       uint32_t *out_l1_used_mb);
int32_t kont_idwr_pingpong_lfu_bench_overlap(kont_idwr_pingpong_lfu_t *r,
                                             uint32_t n_layers,
                                             const uint32_t *expert_ids,
                                             uint32_t n_experts_per_layer,
                                             uint32_t sim_compute_us,
                                             double out_f64_6[6],
                                             uint64_t out_u64_8[8]);

/* Phase 24: Real Metal 3 AMX Zero-Copy Sparse MoE Executor on Ping-Pong `bytesNoCopy` Slots (`REQ-IDWR-21`). */
typedef struct kont_idwr_metal_moe_exec kont_idwr_metal_moe_exec_t;

kont_idwr_metal_moe_exec_t *kont_idwr_metal_moe_exec_open(kont_idwr_sparse_pager_t *pager,
                                                          uint32_t n_layers,
                                                          uint32_t l1_cap_mb,
                                                          uint32_t batch_tokens,
                                                          uint32_t top_k);
void kont_idwr_metal_moe_exec_close(kont_idwr_metal_moe_exec_t *ex);
int32_t kont_idwr_metal_moe_exec_prewarm_layer(kont_idwr_metal_moe_exec_t *ex,
                                               uint32_t layer_idx,
                                               const uint32_t *expert_ids,
                                               uint32_t n_experts,
                                               uint32_t *out_warmed,
                                               uint32_t *out_l1_used_mb);
int32_t kont_idwr_metal_moe_exec_run_wave(kont_idwr_metal_moe_exec_t *ex,
                                          uint32_t n_layers_run,
                                          const uint32_t *layer_eids_flat,
                                          uint32_t top_k,
                                          uint32_t overlap_enabled,
                                          uint32_t promote_l1,
                                          double out_f64_6[6],
                                          uint64_t out_u64_10[10]);

/* Phase 25: Zero-Copy Unified L1 Slab (VPT Stratum 2) + Single-CommandBuffer
 * Fused Multi-Layer Metal 3 AMX Dispatch (`REQ-IDWR-22`). */
int32_t kont_idwr_metal_moe_exec_run_fused_wave(kont_idwr_metal_moe_exec_t *ex,
                                                uint32_t n_layers_run,
                                                const uint32_t *layer_eids_flat,
                                                uint32_t top_k,
                                                uint32_t promote_l1,
                                                uint32_t journal_domain_match,
                                                uint32_t journal_seal_ok,
                                                double out_f64_6[6],
                                                uint64_t out_u64_12[12]);

/* Phase 26: Full-Depth 30L/41L Double-Banked Sliding-Window Zero-Copy Metal 3 AMX
 * Executor (`csrc/core/idwr_sliding_window_moe.c`, `REQ-IDWR-23`). */
typedef struct kont_idwr_sliding_moe kont_idwr_sliding_moe_t;

kont_idwr_sliding_moe_t *kont_idwr_sliding_moe_open(kont_idwr_sparse_pager_t *pager,
                                                    uint32_t total_layers,
                                                    uint32_t slab_cap_mb,
                                                    uint32_t batch_tokens,
                                                    uint32_t top_k);
void kont_idwr_sliding_moe_close(kont_idwr_sliding_moe_t *sm);
int32_t kont_idwr_sliding_moe_run(kont_idwr_sliding_moe_t *sm,
                                  const uint32_t *layer_eids_flat,
                                  uint32_t top_k,
                                  uint32_t win_layers,
                                  uint32_t mode, /* 0 = double-bank sliding window, 1 = full-depth 1-CB hot slab */
                                  double out_f64_6[6],
                                  uint64_t out_u64_10[10]);

/* Phase 29: Real Darwin Mach/sysctl Kernel Memory Pressure Sensor (`REQ-IDWR-26`).
 * out_u32_5: [0]=total_ram_mb, [1]=avail_ram_mb, [2]=kernel_pressure_level (1/2/4),
 *            [3]=proc_rss_mb, [4]=recommended_throttle_high (0/1). */
/* Zero-Copy Direct-File Metal 3 AMX MoE Executor (`csrc/core/idwr_zerocopy_file_moe.c`,
 * `REQ-IDWR-57`): executes full 30L/40L MoE models directly out of `PROT_READ | MAP_SHARED`
 * `MTLBuffer(bytesNoCopy)` slices over the `.gguf` file on NVMe with `0 B` `MAP_ANON` weight
 * slabs, `0 B` `pread` weight copies, and `0 B` CPU `memcpy`.
 *   mode = 0 (`ZC_MICRO_STREAM`): per-layer exact 16 KiB-aligned sub-file `bytesNoCopy` strata
 *            (`mtlAlloc < 64 MiB`, `phys_footprint < 64 MiB`).
 *   mode = 1 (`ZC_FULL_FILE_1CB`): 1 GiB + 16 MiB overlapping virtual file strata running
 *            ALL 30L/40L in ONE single Metal 3 AMX CommandBuffer. */
typedef struct kont_idwr_zerocopy_file_moe kont_idwr_zerocopy_file_moe_t;

kont_idwr_zerocopy_file_moe_t *kont_idwr_zerocopy_file_moe_open(kont_idwr_sparse_pager_t *pager,
                                                                uint32_t total_layers,
                                                                uint32_t batch_tokens,
                                                                uint32_t top_k,
                                                                uint32_t mode);
void kont_idwr_zerocopy_file_moe_close(kont_idwr_zerocopy_file_moe_t *zm);
int32_t kont_idwr_zerocopy_file_moe_run(kont_idwr_zerocopy_file_moe_t *zm,
                                        const uint32_t *layer_eids_flat,
                                        uint32_t top_k,
                                        uint32_t release_pages_after,
                                        double out_f64_6[6],
                                        uint64_t out_u64_12[12]);

/* Epistemic Elastic Wavefront Metal 3 AMX MoE Engine (`csrc/core/idwr_elastic_wavefront_moe.c`,
 * `REQ-IDWR-59`): fuses direct-from-GGUF zero-copy strata (`0 B` MAP_ANON, `0 B` copy) +
 * cumulative-mass elastic Top-K pruning (`tau_milli`) + Layer-Major multi-branch/speculative
 * wavefront union coalescing (`B_wave = 1..64`) + E-Core double-buffered async ring. */
typedef struct kont_idwr_elastic_wavefront kont_idwr_elastic_wavefront_t;

kont_idwr_elastic_wavefront_t *kont_idwr_elastic_wavefront_open(kont_idwr_sparse_pager_t *pager,
                                                                uint32_t total_layers,
                                                                uint32_t wave_tokens,
                                                                uint32_t max_top_k);
void kont_idwr_elastic_wavefront_close(kont_idwr_elastic_wavefront_t *ew);
int32_t kont_idwr_elastic_wavefront_run(kont_idwr_elastic_wavefront_t *ew,
                                        const uint32_t *eids_l_b_k,
                                        const float *wts_l_b_k,
                                        uint32_t k_max,
                                        uint32_t k_min,
                                        uint32_t tau_milli,
                                        uint32_t release_pages_after,
                                        float *out_act_f32,
                                        uint32_t out_act_cap,
                                        double out_f64_6[6],
                                        uint64_t out_u64_12[12]);

/* Distribution-Consistent Persistent Hot-Spine + Cost-Aware Elastic Wavefront MoE
 * (`csrc/core/idwr_spine_lda_wavefront.c`, `REQ-IDWR-60`): Tier-0 zero-copy Hot-Spine +
 * 1-CB multi-layer superblock fusion + Tier-1 E-Core cold stage + Analytic L2-LDA. */
typedef struct kont_idwr_spine_lda_wavefront kont_idwr_spine_lda_wavefront_t;

kont_idwr_spine_lda_wavefront_t *kont_idwr_spine_lda_open(kont_idwr_sparse_pager_t *pager,
                                                          uint32_t total_layers,
                                                          uint32_t wave_tokens,
                                                          uint32_t max_top_k,
                                                          uint32_t max_spine_per_layer);
int32_t kont_idwr_spine_lda_pin_layer_spine(kont_idwr_spine_lda_wavefront_t *ew,
                                            uint32_t layer_idx,
                                            const uint32_t *spine_eids,
                                            uint32_t n_eids);
int32_t kont_idwr_spine_lda_migrate_slot(kont_idwr_spine_lda_wavefront_t *ew,
                                         uint32_t layer_idx,
                                         uint32_t slot_idx,
                                         uint32_t new_eid,
                                         uint32_t cooldown_epochs,
                                         uint32_t emergency_crit,
                                         uint64_t out_u64_4[4]);
void kont_idwr_spine_lda_close(kont_idwr_spine_lda_wavefront_t *ew);
int32_t kont_idwr_spine_lda_run(kont_idwr_spine_lda_wavefront_t *ew,
                                const uint32_t *eids_l_b_k,
                                const float *wts_l_b_k,
                                uint32_t k_max,
                                uint32_t k_min,
                                uint32_t tau_milli,
                                uint32_t max_cold_per_layer,
                                uint32_t align_mode,
                                uint32_t release_cold_after,
                                float *out_act_f32,
                                uint32_t out_act_cap,
                                double out_f64_6[6],
                                uint64_t out_u64_14[14]);
int32_t kont_idwr_spine_lda_set_input_act(kont_idwr_spine_lda_wavefront_t *ew,
                                          const float *in_act_f32,
                                          uint32_t n_elems);
int32_t kont_idwr_spine_lda_run_depth_gated(kont_idwr_spine_lda_wavefront_t *ew,
                                            const uint32_t *eids_l_b_k,
                                            const float *wts_l_b_k,
                                            uint32_t k_max,
                                            uint32_t k_min,
                                            uint32_t tau_milli,
                                            uint32_t max_cold_per_layer,
                                            uint32_t align_mode,
                                            uint32_t start_layer,
                                            uint32_t end_layer,
                                            uint32_t min_exit_layer,
                                            uint32_t openjev_conf_milli,
                                            uint32_t exit_conf_threshold_milli,
                                            uint32_t init_activations,
                                            uint32_t in_parity,
                                            uint32_t release_cold_after,
                                            float *out_act_f32,
                                            uint32_t out_act_cap,
                                            double out_f64_6[6],
                                            uint64_t out_u64_14[14]);

int32_t kont_idwr_darwin_vm_pressure_probe(uint32_t min_desktop_headroom_mb, uint32_t out_u32_5[5]);

/* Elastic Spine Breathing + Zero-Copy Row `token_embd` & Tiled `output.weight` LM-Head +
 * 4-Metric Honest Darwin Memory Audit (`csrc/core/idwr_zerocopy_head_and_breath.c`, `REQ-IDWR-63`). */
int32_t kont_idwr_memory_audit_4metric(kont_idwr_spine_lda_wavefront_t *ew,
                                       uint32_t min_headroom_mb,
                                       uint64_t out_u64_6[6]);
int32_t kont_idwr_spine_lda_breathe_slots(kont_idwr_spine_lda_wavefront_t *ew,
                                          uint32_t target_slots_per_layer,
                                          const uint32_t *expand_eids_l_s,
                                          uint32_t expand_stride,
                                          uint64_t out_u64_4[4]);
typedef struct kont_idwr_zc_embd_head kont_idwr_zc_embd_head_t;
kont_idwr_zc_embd_head_t *kont_idwr_zc_embd_head_open(const char *gguf_path);
void    kont_idwr_zc_embd_head_close(kont_idwr_zc_embd_head_t *zh);
int32_t kont_idwr_zc_embd_lookup_wave(kont_idwr_zc_embd_head_t *zh,
                                      const uint32_t *token_ids,
                                      uint32_t n_tokens,
                                      float *out_f32,
                                      uint32_t out_cap_elems,
                                      double out_f64_3[3],
                                      uint64_t out_u64_6[6]);
int32_t kont_idwr_zc_lm_head_tile_argmax(kont_idwr_zc_embd_head_t *zh,
                                         const float *hidden_f32,
                                         uint32_t hidden_len,
                                         uint32_t tile_mb,
                                         uint32_t n_threads,
                                         double out_f64_4[4],
                                         uint64_t out_u64_8[8]);
int32_t kont_idwr_zc_lm_head_neon_wave(kont_idwr_zc_embd_head_t *zh,
                                       const float *hidden_wave_f32,
                                       uint32_t wave_tokens,
                                       uint32_t tile_mb,
                                       uint32_t n_threads,
                                       uint32_t *out_argmax_ids,
                                       float *out_best_logits,
                                       double out_f64_4[4],
                                       uint64_t out_u64_8[8]);
int32_t kont_idwr_zc_lm_head_shortlist_neon(kont_idwr_zc_embd_head_t *zh,
                                            const float *hidden_wave_f32,
                                            uint32_t wave_tokens,
                                            uint32_t shortlist_start_id,
                                            uint32_t shortlist_count,
                                            uint32_t n_threads,
                                            uint32_t *out_argmax_ids,
                                            float *out_best_logits,
                                            double out_f64_4[4],
                                            uint64_t out_u64_8[8]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_HEAD_H */
