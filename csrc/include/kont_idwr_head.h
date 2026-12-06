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
int32_t kont_idwr_extract_normed_hidden(const struct kont_model *model,
                                        const struct kont_batch_ctx *bc,
                                        uint32_t row_idx,
                                        float *out_h);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_HEAD_H */
