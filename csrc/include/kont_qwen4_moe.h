/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 3A: Portable POSIX C11 Substrate for `Qwen/Qwen4-35B-A3B`
 * (`qwen4_moe`, verified checkpoint SHA 849378c8).
 *
 * Zero platform-specific GPU/Accelerate/CUDA dependencies and zero env lookups.
 * Implements:
 *   1. Exact SplitMix64 PLE n-gram multipliers, 16 consecutive prime tables,
 *      and EOS-reset multiplicative-XOR Euclidean-modulo hasher.
 *   2. Stratified PLE Cold-Strata Cache (`kont_qwen4_ple_strata_t`) with
 *      fail-closed Zipf hot-cap enforcement, OS prefetch (`F_RDADVISE` /
 *      `MADV_WILLNEED`), and zero-copy BF16->F32 gather.
 *   3. 4-Stream Hyper-Connections (`hc_count=4`) and zero-centered `(1 + w)`
 *      Group-RMSNorm (pre-mix, post-inject, and final mixer collapse).
 *   4. QSA 4-token compressed-key block-average top-K causal indexer
 *      (mean -> zero-centered k_layernorm -> group-start partial NeoX RoPE,
 *       ReLU-summed MQA block scoring, Sink + Local + Top-K + Tail selection).
 *   5. Built-in portable 0-ULP self-verifier.
 */

#ifndef KONT_QWEN4_MOE_H
#define KONT_QWEN4_MOE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * Official Qwen/Qwen4-35B-A3B Constants (SHA 849378c8)
 * ========================================================================= */

#define KONT_QWEN4_HC_COUNT              4u
#define KONT_QWEN4_PLE_NGRAM_SIZE        3u
#define KONT_QWEN4_PLE_HEADS_PER_NGRAM   8u
#define KONT_QWEN4_PLE_TOTAL_HEADS       16u
#define KONT_QWEN4_PLE_HEAD_DIM          128u
#define KONT_QWEN4_PLE_VOCAB_BASE        10000000ULL
#define KONT_QWEN4_PLE_DIVISIBLE_BY      512ULL
#define KONT_QWEN4_PLE_DEFAULT_SEED      1234ULL
#define KONT_QWEN4_PLE_DEFAULT_VOCAB          248320u
#define KONT_QWEN4_PLE_DEFAULT_EOS            248044LL
#define KONT_QWEN4_PLE_DEFAULT_PREFETCH_Q_CAP 16u
#define KONT_QWEN4_PLE_MAX_PREFETCH_Q_CAP     256u
#define KONT_QWEN4_QSA_COMPRESS_RATIO         4u
#define KONT_QWEN4_QSA_INDEXER_HEADS     4u
#define KONT_QWEN4_QSA_INDEXER_HEAD_DIM  128u
#define KONT_QWEN4_QSA_ROTARY_DIM        64u
#define KONT_QWEN4_QSA_DEFAULT_BUDGET    512u

/* =========================================================================
 * 1. Exact SplitMix64 PLE Multipliers & N-Gram Hasher
 * ========================================================================= */

typedef struct {
    uint64_t seed;
    uint32_t vocab_size;
    uint32_t ple_layer_idx;
    uint64_t multipliers[KONT_QWEN4_PLE_NGRAM_SIZE];
    uint64_t head_vocab_sizes[KONT_QWEN4_PLE_TOTAL_HEADS];
    uint64_t head_offsets[KONT_QWEN4_PLE_TOTAL_HEADS];
    uint64_t unpadded_rows;
    uint64_t total_rows;
} kont_qwen4_ple_params_t;

/* Initialize SplitMix64 multipliers and the 16 consecutive prime table sizes
 * (> 10,000,000 - 1) and prefix offsets. For seed=1234, vocab_size=248320,
 * ple_layer_idx=0, produces exact checkpoint multipliers
 * {23703573157769, 20109073645365, 8052911324071} and 160,003,584 total rows.
 * Returns 1 on success, 0 on invalid arguments. */
int32_t kont_qwen4_ple_init_params(kont_qwen4_ple_params_t *p,
                                   uint64_t seed,
                                   uint32_t vocab_size,
                                   uint32_t ple_layer_idx);

/* Compute the 16 PLE embedding row indices (8 bigram + 8 trigram heads) for
 * token window (x_tm2, x_tm1, x_t) with EOS boundary reset, signed int64
 * multiplicative-XOR mixing, non-negative Euclidean modulo, and head offsets.
 * Returns 1 on success, 0 on invalid arguments. */
int32_t kont_qwen4_ple_hash_token(const kont_qwen4_ple_params_t *p,
                                  int64_t x_t,
                                  int64_t x_tm1,
                                  int64_t x_tm2,
                                  int64_t eos_id,
                                  uint64_t out_row_idx[KONT_QWEN4_PLE_TOTAL_HEADS]);

/* =========================================================================
 * 2. Stratified PLE Cold-Strata Cache (`kont_qwen4_ple_strata_t`)
 * ========================================================================= */

typedef struct kont_qwen4_ple_strata kont_qwen4_ple_strata_t;

typedef struct {
    uint64_t n_rows;
    uint32_t head_dim;
    uint32_t hot_count;
    uint32_t hot_cap_slots;
    uint64_t hot_bytes;
    uint64_t hot_cap_bytes;
    uint64_t hot_hits;
    uint64_t cold_reads;
    uint64_t cold_prefetches;
    uint64_t prefetch_skipped_hot;
    uint64_t hot_cap_rejects;
    uint64_t prefetch_skipped_dup;
    uint64_t prefetch_throttled;
} kont_qwen4_ple_stats_t;

/* Create a stratified PLE cache over an optional mmap'd BF16 backing table
 * (`mmap_base`, `mmap_bytes`, `mmap_fd`). Returns NULL on invalid args or OOM. */
kont_qwen4_ple_strata_t *kont_qwen4_ple_strata_create(uint64_t n_rows,
                                                      uint32_t head_dim,
                                                      uint64_t hot_cap_bytes,
                                                      const void *mmap_base,
                                                      uint64_t mmap_bytes,
                                                      int mmap_fd);

void kont_qwen4_ple_strata_destroy(kont_qwen4_ple_strata_t *s);

/* Pin a BF16 row into the Zipf hot cache. Strictly fail-closed when
 * `hot_bytes + row_bytes > hot_cap_bytes` (returns 0 without exceeding cap).
 * Updating an already-pinned `row_idx` overwrites in place and returns 1. */
int32_t kont_qwen4_ple_strata_pin_hot_row(kont_qwen4_ple_strata_t *s,
                                          uint64_t row_idx,
                                          const uint16_t *bf16_row);

/* Issue bounded, within-batch deduplicated OS read-ahead (`F_RDADVISE` on macOS,
 * `MADV_WILLNEED` on Linux/POSIX) for cold rows in `row_idx[0..n-1]`, skipping
 * already-pinned hot rows and throttling above `max_cold` (clamped to
 * `KONT_QWEN4_PLE_MAX_PREFETCH_Q_CAP`, per C1 `moe-ple-burst` contract).
 * `kont_qwen4_ple_strata_prefetch` uses `KONT_QWEN4_PLE_DEFAULT_PREFETCH_Q_CAP`. */
uint32_t kont_qwen4_ple_strata_prefetch_capped(kont_qwen4_ple_strata_t *s,
                                               const uint64_t *row_idx,
                                               uint32_t n,
                                               uint32_t max_cold);

uint32_t kont_qwen4_ple_strata_prefetch(kont_qwen4_ple_strata_t *s,
                                        const uint64_t *row_idx,
                                        uint32_t n);

/* C1 wave prefetch: deduplicates `row_idx[0..n-1]`, skips already-pinned hot
 * rows, enforces `issued <= prefetch_q_cap` (setting `*out_throttled = 1`
 * when cold burst exceeds `prefetch_q_cap`), and issues OS read-ahead only
 * for admitted deduplicated cold rows. */
uint32_t kont_qwen4_ple_strata_prefetch_wave(kont_qwen4_ple_strata_t *s,
                                             const uint64_t *row_idx,
                                             uint32_t n,
                                             uint32_t prefetch_q_cap,
                                             int32_t *out_throttled);

/* C1 (`MoeSpecWindowPhaseTransition.lean`): overflow-safe speculative window
 * admissibility predicate. Returns 1 iff `A > 0` and
 * `bS + U * bE + bDraft < A * (bS + k * bE)`, else 0. */
int32_t kont_qwen4_moe_spec_admissible(uint32_t U,
                                       uint32_t A,
                                       uint32_t k,
                                       uint64_t bS,
                                       uint64_t bE,
                                       uint64_t bDraft);

/* Gather 16 PLE rows into `out_f32[16 * head_dim]`, reading from the Zipf hot
 * cache first and otherwise zero-copy decoding BF16->F32 directly from
 * `mmap_base`. Returns 1 on success, 0 on fail-closed bounds/backing error. */
int32_t kont_qwen4_ple_strata_gather_f32(kont_qwen4_ple_strata_t *s,
                                         const uint64_t row_idx[KONT_QWEN4_PLE_TOTAL_HEADS],
                                         float *out_f32);

void kont_qwen4_ple_strata_get_stats(const kont_qwen4_ple_strata_t *s,
                                     kont_qwen4_ple_stats_t *st);

/* =========================================================================
 * 3. 4-Stream Hyper-Connections & Zero-Centered `(1 + w)` Group-RMSNorm
 * ========================================================================= */

/* Zero-centered Group-RMSNorm: out = (x / sqrt(mean(x^2) + eps)) * (1 + w),
 * applied independently to each of `n_streams` groups of width `H`.
 * Safe for in-place execution (`out == x`). */
void kont_qwen4_rmsnorm_zero_centered_f32(const float *x,
                                          const float *w,
                                          float *out,
                                          uint32_t n_streams,
                                          uint32_t H,
                                          float eps);

/* 4-stream Hyper-Connection pre-mix:
 *   h_hat = GroupRMSNorm(h_4H, hc_norm_w)
 *   m     = sigmoid(w_up @ SiLU((w_down @ h_hat) / 4))   [4, H]
 *   out_x = (1/4) * sum_{c=0..3} m[c] * h_hat[c]         [H]
 *   alpha = 2 * sigmoid((w_inject @ h_hat) / 4)          [4] (if w_inject && out_alpha_4)
 * Returns 1 on success, 0 on invalid arguments or allocation failure. */
int32_t kont_qwen4_hc_pre_mix_f32(const float *h_4H,
                                  const float *hc_norm_w,
                                  const float *w_down,
                                  const float *w_up,
                                  const float *w_inject,
                                  uint32_t H,
                                  uint32_t lowrank,
                                  float eps,
                                  float *out_x_H,
                                  float *out_alpha_4);

/* 4-stream Hyper-Connection post-inject: h_4H[c] += alpha_4[c] * y_H. */
void kont_qwen4_hc_post_inject_f32(float *h_4H,
                                   const float *y_H,
                                   const float *alpha_4,
                                   uint32_t H);

/* Final `hyper_connection_mixer` collapse (4, H) -> H before `lm_head`
 * (identical to pre-mix without `block_inject_weight`). */
int32_t kont_qwen4_hc_final_collapse_f32(const float *h_4H,
                                         const float *hc_norm_w,
                                         const float *w_down,
                                         const float *w_up,
                                         uint32_t H,
                                         uint32_t lowrank,
                                         float eps,
                                         float *out_x_H);

/* =========================================================================
 * 4. QSA 4-Token Compressed-Key Block-Average Top-K Causal Indexer
 * ========================================================================= */

/* Compress a 4-token raw indexer key block `k_4xD[4, D]`:
 * F32 mean -> zero-centered `k_layernorm` -> partial NeoX RoPE on first
 * `rotary_dim` dims at `block_start_pos`. */
void kont_qwen4_qsa_compress_block_f32(const float *k_4xD,
                                       const float *k_ln_w,
                                       uint32_t D,
                                       uint32_t rotary_dim,
                                       uint32_t block_start_pos,
                                       float rope_theta,
                                       float eps,
                                       float *out_k_bar_D);

/* Select causal KV token indices for QSA sparse attention:
 *   - C9b Dense Bypass: when `valid_len <= block_budget * 4`, bypasses scoring
 *     and emits `[0 .. valid_len - 1]` (clamped to `max_out`).
 *   - C3 Thm 3 Tail-Slot Budget Reservation (`QsaSparseTreeAttentionSafety.lean`):
 *     reserves room inside `max_out` and caps full blocks to `min(block_budget - 1, 511)`
 *     whenever an incomplete tail `[4 * G .. valid_len - 1]` is present, guaranteeing
 *     `<= 511` full blocks + `<= 3` tail tokens `<= 2047 < 2048` and never evicting
 *     the current query token.
 *   - Scores candidate blocks via sum_h ReLU(q_h . k_g) / sqrt(D), pins
 *     `s_sink` + `s_local` + top-K (sorted ascending for 0-ULP determinism),
 *     and appends the uncompressed tail. Guarantees strict causality (`idx < valid_len`).
 * Returns exact count of selected token indices written into `out_tok_indices`. */
uint32_t kont_qwen4_qsa_index_select(const float *q_idx_HxD,
                                     const float *k_bars_GxD,
                                     uint32_t n_q_heads,
                                     uint32_t D,
                                     uint32_t n_complete_blocks,
                                     uint32_t valid_len,
                                     uint32_t s_sink,
                                     uint32_t s_local,
                                     uint32_t block_budget,
                                     uint32_t *out_tok_indices,
                                     uint32_t max_out);

/* C3 x C8 rewind helper (`EscapeVelocityComposition.lean` Thm 6):
 * rewinding to `p_min` retains complete compressed blocks `b < p_min / 4` and
 * demotes the surviving `p_min % 4` tokens back to the uncompressed tail. */
static inline uint32_t kont_qwen4_qsa_rewind_complete_blocks(uint32_t p_min) {
    return p_min / KONT_QWEN4_QSA_COMPRESS_RATIO;
}

/* C9b adaptive dense-bypass crossover (`ArchitecturalGainBounds.lean` Thm 3):
 * QSA beats dense attention iff `valid_len > token_budget + indexer_cost_toks`. */
static inline int32_t kont_qwen4_qsa_should_use_sparse(uint32_t valid_len,
                                                       uint32_t token_budget,
                                                       uint32_t indexer_cost_toks) {
    return (valid_len > token_budget && (valid_len - token_budget) > indexer_cost_toks) ? 1 : 0;
}

/* =========================================================================
 * 5. Built-In Portable 0-ULP Self-Verifier
 * ========================================================================= */

/* Verifies all 4 components (PLE multipliers/primes/EOS-reset, PLE strata hot
 * cap + BF16->F32 gather, 4-stream HC + zero-centered RMSNorm, QSA compression
 * + ReLU top-K + Sink+Local+Tail causality). Returns 1 iff all pass, else 0. */
int32_t kont_verify_qwen4_moe_primitives_0ulp(void);

/* Apple Silicon Metal single-source CST kernel digest & live GPU 0-ULP verifier
 * (returns 0 on non-Metal/portable CPU builds). */
uint64_t kont_metal_qwen4_moe_active_digest(void);
int32_t  kont_verify_qwen4_moe_metal_0ulp(void);
int32_t  kont_verify_qwen4_moe_metal_fused_step_0ulp(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_QWEN4_MOE_H */
