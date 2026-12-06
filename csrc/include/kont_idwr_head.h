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

/* Phase 10: Persistent Cross-Wave Zero-Clone Prefix Session Cache (`idwr_openjev_session.c`).
 * Prefills long agent `<STATE>` incrementally ONCE and answers arbitrary subsequent
 * decision waves (`n_question >= 0`, `2 <= K <= 20`) via O(1) COW fork + OptionForest
 * (`ephemeral_ro_ssm = 1`) with 0 `<STATE>` recomputation and 0 per-option SSM clones. */
typedef struct kont_idwr_prefix_session kont_idwr_prefix_session_t;

kont_idwr_prefix_session_t *kont_idwr_prefix_session_open(struct kont_engine *eng,
                                                          const struct kont_model *model,
                                                          struct kont_arena *arena,
                                                          struct kont_batch_ctx *bc,
                                                          kont_metal_openjev_head_t *mhead,
                                                          const kont_openjev_head_t *cpu_head,
                                                          uint32_t max_blocks,
                                                          int32_t deterministic_gemm);
int32_t  kont_idwr_prefix_session_append(kont_idwr_prefix_session_t *sess,
                                         const int32_t *tokens,
                                         uint32_t n_tokens);
int32_t  kont_idwr_prefix_session_decide_ex(kont_idwr_prefix_session_t *sess,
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
int32_t  kont_idwr_prefix_session_decide(kont_idwr_prefix_session_t *sess,
                                         const int32_t *question_tokens,
                                         uint32_t n_question,
                                         const int32_t *opt_tokens_flat,
                                         const uint32_t *opt_lens,
                                         uint32_t num_options,
                                         float temperature,
                                         kont_idwr_result_t *out_res,
                                         kont_idwr_wave_stats_t *out_stats);
uint32_t kont_idwr_prefix_session_len(const kont_idwr_prefix_session_t *sess);
void     kont_idwr_prefix_session_close(kont_idwr_prefix_session_t *sess);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_HEAD_H */
