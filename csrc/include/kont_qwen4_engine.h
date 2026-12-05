/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 3B: Portable POSIX C11 End-to-End Engine for
 * `Qwen/Qwen4-35B-A3B` (`qwen4_moe`, verified checkpoint SHA 849378c8).
 *
 * Pure portable C11 (`-std=c11 -Wall -Wextra -Werror`), zero Metal/Accelerate/
 * CUDA dependencies, zero `getenv()` lookups. Reuses `kont_qwen4_moe.h`
 * primitives directly (PLE n-gram strata, 4-stream HC, zero-centered RMSNorm,
 * and QSA 4-token compressed-key causal indexer).
 */

#ifndef KONT_QWEN4_ENGINE_H
#define KONT_QWEN4_ENGINE_H

#include "kont_qwen4_moe.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_QWEN4_MAX_LAYERS 64u

/* =========================================================================
 * 1. Architecture Configuration & Fail-Closed JSON Parser
 * ========================================================================= */

typedef struct {
    uint32_t n_layers;
    uint32_t hidden_dim;
    uint32_t hc_count;           /* Must be 4 (`KONT_QWEN4_HC_COUNT`) */
    uint32_t hc_lowrank;
    int32_t  ple_layer_id;       /* 0-based (e.g. 1 for ple_layer_ids=[2]), -1 if none */
    uint32_t ple_head_dim;       /* 128 default (ple_embed_dim / 16) */
    uint64_t ple_seed;           /* 1234 default */
    uint32_t n_q_heads;
    uint32_t n_kv_heads;
    uint32_t head_dim;
    uint32_t rotary_dim;
    uint32_t qsa_compress_ratio; /* Must be 4 (`KONT_QWEN4_QSA_COMPRESS_RATIO`) */
    uint32_t qsa_idx_heads;      /* 4 default */
    uint32_t qsa_idx_dim;        /* 128 default */
    uint32_t qsa_budget;         /* Token budget (e.g. 2048 => 512 blocks of 4) */
    uint32_t qsa_sink;           /* Pinned sink complete blocks */
    uint32_t qsa_local;          /* Pinned local complete blocks */
    uint32_t gdn_n_k_heads;
    uint32_t gdn_n_v_heads;
    uint32_t gdn_head_dim;
    uint32_t gdn_conv_kernel;
    uint32_t n_routed_experts;
    uint32_t n_experts_per_tok;
    uint32_t moe_ffn_dim;
    uint32_t shared_ffn_dim;
    uint32_t vocab_size;
    int64_t  eos_id;
    float    rms_eps;
    float    rope_theta;
    uint8_t  has_mtp;
    uint8_t  layer_is_qsa[KONT_QWEN4_MAX_LAYERS]; /* 0 = GDN, 1 = QSA */
} kont_qwen4_config_t;

/* Fail-closed parser for official `Qwen/Qwen4-35B-A3B` `config.json` (nested
 * `text_config` or flat `qwen4_moe`). Rejects non-`qwen4_moe` `model_type`,
 * `hc_count != 4`, invalid dimensions, or out-of-bounds layer/expert counts.
 * Returns 1 on success, 0 on rejection. */
int32_t kont_qwen4_parse_config_json(const char *json, kont_qwen4_config_t *out);

/* =========================================================================
 * 2. Structured `qwen4_moe` Model Weights
 * ========================================================================= */

typedef struct kont_qwen4_model kont_qwen4_model_t;

/* Deterministically synthesize a complete structured `qwen4_moe` model from
 * `cfg` and `seed` (embeddings, lm_head, single-layer PLE table backed by
 * `kont_qwen4_ple_strata_t`, 4-stream HC per sub-block, GDN/QSA layers,
 * routed + gated shared MoE, final HC mixer, and optional 1-layer MTP head).
 * Returns NULL on invalid config or allocation failure. */
kont_qwen4_model_t *kont_qwen4_model_create_synthetic(const kont_qwen4_config_t *cfg,
                                                      uint64_t seed);

typedef int32_t (*kont_qwen4_weight_visit_fn)(void *ctx, const char *name,
                                              float *data, uint32_t rank,
                                              const uint32_t shape[3]);

typedef struct {
    const void *data;      /* Zero-copy mmap pointer (NULL if F32 fallback used) */
    size_t      byte_len;
    uint32_t    rows;
    uint32_t    cols;
    uint32_t    dtype;     /* kont_dtype_t numeric enum (F32=0, F16=1, Q4_0=2, BF16=3, MXFP4=10) */
    uint8_t     owned;     /* 0 = zero-copy mmap */
} kont_qwen4_quant_mat_t;

typedef int32_t (*kont_qwen4_quant_visit_fn)(void *ctx, const char *name,
                                             uint32_t rows, uint32_t cols,
                                             kont_qwen4_quant_mat_t *out_qmat);

/* Construct a `qwen4_moe` model by populating weights via `fill_fn` and
 * optional zero-copy quantized visitor `qfill_fn` (when `qfill_fn` returns 1
 * and sets `out_qmat->data != NULL`, no F32 buffer is allocated for that
 * linear/MoE/embed matrix). Attaches an external zero-copy mmap PLE table +
 * cleanup hook (invoked on `kont_qwen4_model_destroy`; not on failure). */
kont_qwen4_model_t *kont_qwen4_model_create_from_loader_ex(
    const kont_qwen4_config_t *cfg, kont_qwen4_weight_visit_fn fill_fn,
    kont_qwen4_quant_visit_fn qfill_fn, void *ctx,
    const void *ple_mmap_base, uint64_t ple_mmap_bytes, uint64_t ple_rows,
    uint64_t ple_hot_cap_bytes, int ple_mmap_fd,
    void *loader_owned, void (*loader_cleanup)(void *));

/* Wrapper over `kont_qwen4_model_create_from_loader_ex` with `qfill_fn = NULL`. */
kont_qwen4_model_t *kont_qwen4_model_create_from_loader(
    const kont_qwen4_config_t *cfg, kont_qwen4_weight_visit_fn fill_fn, void *ctx,
    const void *ple_mmap_base, uint64_t ple_mmap_bytes, uint64_t ple_rows,
    uint64_t ple_hot_cap_bytes, int ple_mmap_fd,
    void *loader_owned, void (*loader_cleanup)(void *));

/* Report resident zero-copy quantized matrix telemetry vs F32 linear bytes. */
void kont_qwen4_model_quant_stats(const kont_qwen4_model_t *m,
                                  uint32_t *out_quant_tensors,
                                  uint64_t *out_quant_bytes,
                                  uint64_t *out_f32_linear_bytes);

/* Extract one F32 embedding row (handles both F32 and zero-copy quantized). */
int32_t kont_qwen4_model_embed_row_f32(const kont_qwen4_model_t *model,
                                       int32_t token_id, float *out_H);

/* Zero-copy quantized row-slice matvec and single-row dequantization helpers. */
void kont_qwen4_quant_matvec_slice(const kont_qwen4_quant_mat_t *qmat,
                                   uint32_t row_off, const float *x,
                                   float *out, uint32_t N, uint32_t K);
void kont_qwen4_quant_dequant_row(const kont_qwen4_quant_mat_t *qmat,
                                  uint32_t row, float *dst, uint32_t K);

int32_t kont_qwen4_model_visit_weights(kont_qwen4_model_t *model,
                                       kont_qwen4_weight_visit_fn visit_fn, void *ctx);

int32_t kont_qwen4_model_ple_backing(const kont_qwen4_model_t *model,
                                     const uint16_t **out_bf16, uint64_t *out_rows);

/* Register/query whole-file zero-copy mmap backing (e.g. GGUF shard) so GPU
 * backends can wrap the full file once via zero-copy page-aligned buffers. */
void    kont_qwen4_model_set_mmap_backing(kont_qwen4_model_t *model,
                                          const void *base, size_t bytes);
int32_t kont_qwen4_model_mmap_backing(const kont_qwen4_model_t *model,
                                      const void **out_base, size_t *out_bytes);

struct kont_qwen4_session;
typedef int32_t (*kont_qwen4_resident_mtp_fn)(void *accel_ctx,
                                              kont_qwen4_model_t *model,
                                              const struct kont_qwen4_session *sess,
                                              const float *last_hidden_H,
                                              int32_t last_tok, uint32_t K,
                                              int32_t *out_draft_toks,
                                              uint32_t *out_ple_prefetches);
/* Attach/detach a GPU-resident MTP accelerator on `model` (pure C11 hook;
 * automatically used by `kont_qwen4_mtp_draft_resident_or_cpu`). */
void kont_qwen4_model_set_resident_mtp(kont_qwen4_model_t *model,
                                       void *accel_ctx,
                                       kont_qwen4_resident_mtp_fn fn);
int32_t kont_qwen4_mtp_draft_resident_or_cpu(kont_qwen4_model_t *model,
                                             const struct kont_qwen4_session *sess,
                                             const float *last_hidden_H,
                                             int32_t last_tok, uint32_t K,
                                             int32_t *out_draft_toks,
                                             uint32_t *out_ple_prefetches);

void kont_qwen4_model_destroy(kont_qwen4_model_t *model);

const kont_qwen4_config_t *kont_qwen4_model_config(const kont_qwen4_model_t *model);

kont_qwen4_ple_strata_t *kont_qwen4_model_ple_strata(kont_qwen4_model_t *model);

/* =========================================================================
 * 3. O(1) Copy-On-Write Session State (Snapshot / Clone / Rewind)
 * ========================================================================= */

typedef struct kont_qwen4_session kont_qwen4_session_t;

/* Create an inference session holding per-layer GDN recurrent states + conv1d
 * ring buffers, per-QSA-layer KV caches + 4-token compressed-key `k_bar` block
 * caches, PLE n-gram token history `(x_tm2, x_tm1)`, and sequence position. */
kont_qwen4_session_t *kont_qwen4_session_create(const kont_qwen4_model_t *model,
                                                uint32_t max_seq_len);

void kont_qwen4_session_destroy(kont_qwen4_session_t *sess);

/* O(1) COW snapshot/clone sharing backing state until next mutation. */
kont_qwen4_session_t *kont_qwen4_session_clone(const kont_qwen4_session_t *src);

/* O(1) lossless rollback of `sess` to an earlier snapshot `snap` (exact for
 * both GDN recurrent states and QSA KV / compressed-key caches).
 * Returns 1 on success, 0 on mismatched model or NULL arguments. */
int32_t kont_qwen4_session_rewind(kont_qwen4_session_t *sess,
                                  const kont_qwen4_session_t *snap);

/* Alias for `kont_qwen4_session_rewind`. */
int32_t kont_qwen4_session_rewind_to(kont_qwen4_session_t *sess,
                                     const kont_qwen4_session_t *snap);

/* C3 x C8 straddling-block rewind demotion: validates `p_min <= pos`, sets
 * `pos = p_min`, and retains QSA compressed blocks strictly for `blockId < p_min / 4`
 * (dropping any straddling block so `p_min % 4` tokens stay uncompressed tail). */
int32_t kont_qwen4_session_rewind_pos(kont_qwen4_session_t *sess, uint32_t p_min);

uint32_t kont_qwen4_session_pos(const kont_qwen4_session_t *sess);
uint32_t kont_qwen4_session_qsa_blocks(const kont_qwen4_session_t *sess);
int32_t  kont_qwen4_session_state_backing(const kont_qwen4_session_t *sess,
                                          void **out_base, size_t *out_bytes);
void    *kont_qwen4_alloc_page_aligned(size_t min_bytes, size_t *out_alloc_bytes);

/* =========================================================================
 * 4. End-to-End Forward, Batched Decode, Native MTP + PLE Prefetch & Verify
 * ========================================================================= */

typedef struct {
    const float *hc_norm, *w_down, *w_up, *w_inject;
} kont_qwen4_hc_desc_t;

/* Portable C11 layer descriptors for single-CommandBuffer fused GDN & MoE
 * execution (zero GPU/platform types). */
typedef struct {
    const kont_qwen4_quant_mat_t *q_qkv, *q_z, *q_a, *q_b, *q_o;
    const float *w_qkv, *w_z, *w_a, *w_b, *w_o;
    const float *conv_w, *A_log, *dt_bias, *linear_norm_w;
    uint32_t H, nk, nv, dk, ck;
    float rms_eps;
} kont_qwen4_gdn_desc_t;

typedef struct {
    const kont_qwen4_quant_mat_t *q_router, *q_w_gate, *q_w_up, *q_w_down;
    const kont_qwen4_quant_mat_t *q_sh_gate, *q_sh_up, *q_sh_down;
    const float *router, *w_gate, *w_up, *w_down;
    const float *sh_gate_scalar, *sh_gate, *sh_up, *sh_down;
    uint32_t H, E, K, mf, sf;
} kont_qwen4_moe_desc_t;

typedef struct {
    kont_qwen4_hc_desc_t  attn_hc;
    kont_qwen4_gdn_desc_t gdn;
    kont_qwen4_hc_desc_t  mlp_hc;
    kont_qwen4_moe_desc_t moe;
    float *S_all;
    float *conv_buf;
} kont_qwen4_gdn_moe_layer_item_t;

typedef struct {
    const kont_qwen4_quant_mat_t *q_q, *q_k, *q_v, *q_iqk;
    const float *w_q, *w_k, *w_v, *w_iqk;
    const float *q_norm, *k_norm, *index_q_ln;
    uint32_t H, nq, nkv, hd, rotary_dim, idx_heads, idx_dim, pos;
    float rope_theta, rms_eps;
} kont_qwen4_qsa_prep_desc_t;

typedef struct {
    const float *qg_2qd, *kc, *vc;
    const uint32_t *sel;
    uint32_t n_sel, vlen, nq, nkv, hd;
    const kont_qwen4_quant_mat_t *q_o;
    const float *w_o;
    const float *alpha_attn_4;
    kont_qwen4_hc_desc_t  mlp_hc;
    kont_qwen4_moe_desc_t moe;
    uint32_t H, lowrank;
    float eps;
} kont_qwen4_qsa_post_moe_desc_t;

/* Portable C11 accelerator hook table (zero GPU/platform types). Any non-NULL
 * callback overrides the corresponding primitive in `forward_step_accel_f32`. */
typedef struct {
    int32_t (*rmsnorm_zc)(const float *x, const float *w, float *out,
                          uint32_t n_streams, uint32_t H, float eps);
    int32_t (*hc_pre_mix)(const float *h_4H, const float *hc_norm_w,
                          const float *w_down, const float *w_up,
                          const float *w_inject, uint32_t H,
                          uint32_t lowrank, float eps,
                          float *out_x_H, float *out_alpha_4);
    int32_t (*hc_post_inject)(float *h_4H, const float *y_H,
                              const float *alpha_4, uint32_t H);
    int32_t (*qsa_compress_block)(const float *k_4xD, const float *k_ln_w,
                                  uint32_t D, uint32_t rotary_dim,
                                  uint32_t block_start_pos, float rope_theta,
                                  float eps, float *out_k_bar_D);
    int32_t (*qsa_score_blocks)(const float *q_idx_HxD, const float *k_bars_GxD,
                                uint32_t n_q_heads, uint32_t D, uint32_t G,
                                float *out_scores_G);
    int32_t (*ple_gather_bf16)(const uint16_t *table_bf16, uint64_t n_rows,
                               uint32_t head_dim, const uint64_t *row_idx_16,
                               float *out_f32);
    /* Optional quantized linear GEMV & fused routed MoE callbacks (return 1 if
     * executed on accelerator, 0 to fall back to portable C11). */
    int32_t (*quant_matvec_slice)(const kont_qwen4_quant_mat_t *qmat,
                                  const float *f32_w, uint32_t row_off,
                                  const float *x, float *out,
                                  uint32_t N, uint32_t K);
    int32_t (*moe_routed_experts)(const kont_qwen4_quant_mat_t *q_gate,
                                  const float *f_gate,
                                  const kont_qwen4_quant_mat_t *q_up,
                                  const float *f_up,
                                  const kont_qwen4_quant_mat_t *q_down,
                                  const float *f_down,
                                  const float *x_H,
                                  const uint32_t *top_ids, const float *top_w,
                                  uint32_t E, uint32_t top_k,
                                  uint32_t H, uint32_t F_e,
                                  float *out_H);
    /* Optional Phase 6 full-layer single-CommandBuffer fused callbacks (return
     * 1 if handled on accelerator, 0 to fall back to per-op dispatch/C11). */
    int32_t (*gdn_layer_fused)(const kont_qwen4_gdn_desc_t *desc,
                               float *S_all, float *conv_buf,
                               const float *x_H, float *out_H);
    int32_t (*qsa_sparse_attn)(const float *qg_2qd, const float *kc,
                               const float *vc, const uint32_t *sel,
                               uint32_t n_sel, uint32_t max_seq,
                               uint32_t nq, uint32_t nkv, uint32_t hd,
                               const kont_qwen4_quant_mat_t *q_o,
                               const float *w_o, uint32_t H, float *out_H);
    int32_t (*moe_full_fused)(const kont_qwen4_moe_desc_t *desc,
                              const float *x_H, float *out_H);
    /* Optional Phase 7 zero-copy session state binding (called right after
     * COW detach and unbound with NULL/0 on step exit) + full GDN+MoE layer
     * single-CommandBuffer execution (all 18 kernels in 1 CB, 0 state memcpy). */
    void    (*bind_session_state)(void *base, size_t bytes);
    int32_t (*gdn_moe_full_layer)(const kont_qwen4_hc_desc_t *attn_hc,
                                  const kont_qwen4_gdn_desc_t *gdn,
                                  const kont_qwen4_hc_desc_t *mlp_hc,
                                  const kont_qwen4_moe_desc_t *moe,
                                  float *S_all, float *conv_buf, float *h_4H,
                                  uint32_t H, uint32_t lowrank, float eps);
    /* Optional Phase 8 multi-layer consecutive GDN+MoE super-CB (e.g. 3xGDN
     * keeping h_4H GPU-resident across layers) & single-CB QSA front-end prep. */
    int32_t (*gdn_moe_layer_run)(const kont_qwen4_gdn_moe_layer_item_t *items,
                                 uint32_t n_layers, float *h_4H,
                                 uint32_t H, uint32_t lowrank, float eps);
    int32_t (*qsa_prep_fused)(const kont_qwen4_qsa_prep_desc_t *desc,
                              const float *x_H, float *qg_2qd,
                              float *kc_pos, float *vc_pos,
                              float *iq_out, float *kt_pos);
    /* Optional Phase 9 single-CB QSA post-select + o_proj + attn HC post +
     * full MoE + MLP HC post fusion (12 kernels in 1 CB, zero KV memcpy). */
    int32_t (*qsa_post_moe_fused)(const kont_qwen4_qsa_post_moe_desc_t *desc,
                                  float *h_4H);
} kont_qwen4_accel_ops_t;

/* Execute one full `qwen4_moe` forward step for `token_id`, updating `sess`,
 * dispatching non-NULL `accel` hooks (`accel == NULL` runs pure portable C11).
 * Returns greedy argmax next token ID (>= 0), or -1 on error. */
int32_t kont_qwen4_forward_step_plan_f32(kont_qwen4_model_t *model,
                                         kont_qwen4_session_t *sess,
                                         int32_t token_id,
                                         const kont_qwen4_accel_ops_t *accel,
                                         const void *plan_program,
                                         float *out_hidden_H,
                                         float *out_logits_V);

int32_t kont_qwen4_forward_step_accel_f32(kont_qwen4_model_t *model,
                                          kont_qwen4_session_t *sess,
                                          int32_t token_id,
                                          const kont_qwen4_accel_ops_t *accel,
                                          float *out_hidden_H,
                                          float *out_logits_V);

/* Execute one full `qwen4_moe` forward step with live Apple Silicon Metal GPU
 * dispatch across all 6 C4-Tile kernels (returns -1 on non-Metal builds). */
int32_t kont_qwen4_forward_step_metal_f32(kont_qwen4_model_t *model,
                                          kont_qwen4_session_t *sess,
                                          int32_t token_id,
                                          float *out_hidden_H,
                                          float *out_logits_V);

/* Execute one full `qwen4_moe` forward step for `token_id`, updating `sess`.
 * Optionally writes collapsed hidden state `out_hidden_H[H]` and `out_logits_V[V]`.
 * Returns greedy argmax next token ID (>= 0), or -1 on error. */
int32_t kont_qwen4_forward_step_f32(kont_qwen4_model_t *model,
                                    kont_qwen4_session_t *sess,
                                    int32_t token_id,
                                    float *out_hidden_H,
                                    float *out_logits_V);

/* Batched decode across `B` independent sessions. Guaranteed 0-ULP
 * (`memcmp == 0`) bit-for-bit identical to `B` serial `forward_step_f32` calls.
 * `out_hidden_BxH` and `out_logits_BxV` may be NULL. Returns 1 on success, 0 on error. */
int32_t kont_qwen4_forward_batch_f32(kont_qwen4_model_t *model,
                                     kont_qwen4_session_t **sessions,
                                     const int32_t *tokens,
                                     uint32_t B,
                                     float *out_hidden_BxH,
                                     float *out_logits_BxV);

/* Run the native 1-layer MTP head autoregressively for `K` draft steps without
 * mutating `sess`, computing and issuing `kont_qwen4_ple_strata_prefetch()` for
 * every drafted token's 16 PLE rows so cold strata warm before verification.
 * Returns number of drafted tokens (`K`) on success, or -1 on error. */
int32_t kont_qwen4_mtp_draft_with_ple_prefetch_accel(kont_qwen4_model_t *model,
                                                     const kont_qwen4_session_t *sess,
                                                     const float *last_hidden_H,
                                                     int32_t last_tok,
                                                     uint32_t K,
                                                     const kont_qwen4_accel_ops_t *accel,
                                                     int32_t *out_draft_toks,
                                                     uint32_t *out_ple_prefetches);

int32_t kont_qwen4_mtp_draft_metal_with_ple_prefetch(kont_qwen4_model_t *model,
                                                     const kont_qwen4_session_t *sess,
                                                     const float *last_hidden_H,
                                                     int32_t last_tok,
                                                     uint32_t K,
                                                     int32_t *out_draft_toks,
                                                     uint32_t *out_ple_prefetches);

int32_t kont_qwen4_mtp_draft_with_ple_prefetch(kont_qwen4_model_t *model,
                                               const kont_qwen4_session_t *sess,
                                               const float *last_hidden_H,
                                               int32_t last_tok,
                                               uint32_t K,
                                               int32_t *out_draft_toks,
                                               uint32_t *out_ple_prefetches);

/* Verify `anchor_tok` + `W` drafted tokens `draft_toks[0..W-1]` via speculative
 * wave execution and O(1) COW rollback on mid-span mismatch. Writes accepted
 * tokens into `out_accepted_toks[0..accepted-1]` and optional last-accepted
 * logits into `out_logits_last_V[V]`. Returns accepted count in `[1 .. W + 1]`,
 * or -1 on error. Guaranteed 0-ULP (`memcmp == 0`) vs serial B=1 decode. */
int32_t kont_qwen4_spec_verify_wave(kont_qwen4_model_t *model,
                                    kont_qwen4_session_t *sess,
                                    int32_t anchor_tok,
                                    const int32_t *draft_toks,
                                    uint32_t W,
                                    int32_t *out_accepted_toks,
                                    float *out_logits_last_V);

/* =========================================================================
 * 5. Built-In End-to-End 0-ULP Self-Verifier
 * ========================================================================= */

/* Verifies: (a) official `Qwen/Qwen4-35B-A3B` config.json parse + fail-closed
 * rejection, (b) synthetic 4L (3 GDN + 1 QSA) serial B=1 vs batched B=4 exact
 * 0-ULP parity across 12 tokens / QSA block boundaries, and (c) 1L MTP draft +
 * PLE lookahead prefetch + speculative verify wave (full-match, mid-span
 * mismatch rollback, and post-rewind continuation 0-ULP parity).
 * Returns 1 iff all checks pass, else 0. */
int32_t kont_verify_qwen4_moe_e2e_0ulp(void);

/* Live Apple Silicon Metal full multi-layer `qwen4_moe` verifier (returns 0 on
 * non-Metal builds). Verifies all 6 C4-Tile GPU kernels execute, C11 parity
 * (< 1e-4f, 100% greedy argmax), 0-ULP repeatability, and O(1) COW rewind. */
int32_t kont_verify_qwen4_moe_full_metal_0ulp(void);

/* Unified cross-backend `kont_engine_submit_ticket` verifier across 2-shard
 * Safetensors, zero-copy Q4_0 GGUF, and zero-copy MXFP4 GGUF checkpoints
 * (0-F32 linear expansion proof, 6-token decode, O(1) COW fork isolation,
 * B=4 vs B=1 0-ULP parity, DFA bitset masking, and native MTP proposal). */
int32_t kont_verify_qwen4_moe_engine_submit_0ulp(const char *tmp_dir,
                                                 const char *backend_name);

#ifdef __cplusplus
}
#endif

#endif /* KONT_QWEN4_ENGINE_H */
