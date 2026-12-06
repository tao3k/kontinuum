/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal Apple Silicon model-blind primitive Metal accelerator types,
 * CST parameter ABI mirrors, and shared compute-encoder helpers
 * (single-source C4-Tile PSOs, `fastMathEnabled=NO`, zero hand-written shaders).
 */

#ifndef KONT_METAL_PRIM_INTERNAL_H
#define KONT_METAL_PRIM_INTERNAL_H

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stddef.h>
#include <stdint.h>

#include "kont_metal_mmap_window.h"
#include "kont_qwen4_engine.h"

/* Public C ABI declarations preserved for reusable primitive Metal dispatchers. */
uint64_t kont_metal_qwen4_moe_active_digest(void);
int32_t  kont_verify_qwen4_moe_metal_0ulp(void);
int32_t  kont_verify_qwen4_moe_metal_fused_step_0ulp(void);
int32_t  kont_metal_qwen4_rmsnorm_zc_f32(const float *x, const float *w, float *out, uint32_t n_streams, uint32_t H, float eps);
int32_t  kont_metal_qwen4_hc_pre_mix_f32(const float *h_4H, const float *hc_norm_w, const float *w_down, const float *w_up,
                                         const float *w_inject, uint32_t H, uint32_t lowrank, float eps, float *out_x_H, float *out_alpha_4);
int32_t  kont_metal_qwen4_hc_post_inject_f32(float *h_4H, const float *y_H, const float *alpha_4, uint32_t H);
int32_t  kont_metal_qwen4_qsa_compress_and_score_f32(const float *k_4GxD, const float *k_ln_w, const float *q_idx_HxD, uint32_t n_q_heads,
                                                     uint32_t D, uint32_t rotary_dim, uint32_t G, float rope_theta, float eps,
                                                     float *out_k_bars_GxD, float *out_scores_G);
int32_t  kont_metal_qwen4_ple_gather_bf16_f32(const uint16_t *table_bf16, uint64_t n_rows, uint32_t head_dim, const uint64_t *row_idx_16, float *out_f32);

/* Exact ABI mirror of C4-Tile CST parameter structs (`qwen4-moe-ast.ss` / `qwen4-moe-layer-ast.ss`). */
typedef struct { uint32_t B, n_streams, H, has_w; float eps; uint32_t _p0, _p1, _p2; } kont_prim_rmsnorm_zc_params_t;
typedef struct { uint32_t B, H, lowrank, has_inject; float eps; uint32_t _p0, _p1, _p2; } kont_prim_hc_pre_mix_params_t;
typedef struct { uint32_t B, H, _p0, _p1; } kont_prim_hc_post_inject_params_t;
typedef struct { uint32_t G, D, rotary_dim, base_block_idx, has_w; float rope_theta, eps; uint32_t _p0; } kont_prim_qsa_compress_params_t;
typedef struct { uint32_t G, n_q_heads, D, _p0; } kont_prim_qsa_score_params_t;
typedef struct { uint64_t n_rows; uint32_t B, n_heads, head_dim, _p0; } kont_prim_ple_gather_params_t;
typedef struct { uint64_t w_byte_off; uint32_t row_off, N, K, dtype, row_stride_bytes, _p0; } kont_prim_quant_matvec_params_t;
typedef struct {
    uint64_t gate_byte_off, up_byte_off;
    uint32_t H, F_e, top_k, gate_dtype, up_dtype, gate_row_stride, up_row_stride, _p0;
} kont_prim_moe_gate_up_params_t;
typedef struct {
    uint64_t down_byte_off;
    uint32_t H, F_e, top_k, down_dtype, down_row_stride, _p0;
} kont_prim_moe_down_params_t;
typedef struct { uint32_t qkv_d, ck, _p0, _p1; } kont_prim_gdn_conv_params_t;
typedef struct { uint32_t nk, dk; float eps; uint32_t _p0; } kont_prim_gdn_l2_params_t;
typedef struct { uint32_t nk, nv, dk; float eps; } kont_prim_gdn_rec_params_t;
typedef struct { uint32_t nq, nkv, hd, n_sel; float scale; uint32_t _p0, _p1, _p2; } kont_prim_qsa_attn_params_t;
typedef struct { uint32_t E, K, _p0, _p1; } kont_prim_moe_router_params_t;
typedef struct { uint32_t N, _p0, _p1, _p2; } kont_prim_silu_mul_params_t;
typedef struct { uint32_t H, _p0, _p1, _p2; } kont_prim_moe_shared_accum_params_t;
typedef struct { uint32_t n_heads, head_dim, head_stride, rotary_dim, pos; float rope_theta, eps; uint32_t _p0; } kont_prim_qsa_head_norm_rope_params_t;

typedef struct {
    id<MTLDevice>               device;
    id<MTLCommandQueue>         queue;
    id<MTLComputePipelineState> pso_rmsnorm_zc;
    id<MTLComputePipelineState> pso_hc_pre_mix;
    id<MTLComputePipelineState> pso_hc_post_inject;
    id<MTLComputePipelineState> pso_qsa_compress;
    id<MTLComputePipelineState> pso_qsa_score;
    id<MTLComputePipelineState> pso_ple_gather;
    id<MTLComputePipelineState> pso_quant_matvec;
    id<MTLComputePipelineState> pso_moe_gate_up_silu;
    id<MTLComputePipelineState> pso_moe_down_accum;
    id<MTLComputePipelineState> pso_gdn_conv_silu;
    id<MTLComputePipelineState> pso_gdn_l2norm;
    id<MTLComputePipelineState> pso_gdn_recurrence;
    id<MTLComputePipelineState> pso_qsa_sparse_attn;
    id<MTLComputePipelineState> pso_moe_router_topk;
    id<MTLComputePipelineState> pso_silu_mul;
    id<MTLComputePipelineState> pso_moe_shared_accum;
    id<MTLComputePipelineState> pso_qsa_head_norm_rope;
    int                         ready;
} kont_metal_prim_ctx_t;

const kont_metal_prim_ctx_t *kont_metal_prim_get_ctx(void);

struct kont_qwen4_model;

typedef struct {
    const void *key;
    size_t      bytes;
    uint32_t    buf_idx;
} kont_prim_wbuf_entry_t;

typedef struct {
    uint64_t rmsnorm_zc, hc_pre_mix, hc_post_inject, qsa_compress, qsa_score, ple_gather;
} kont_prim_metal_counts_t;

/* Model-blind GPU-resident weight, zero-copy mmap/session, & scratch executor. */
typedef struct kont_metal_prim_exec {
    id<MTLDevice>            device;
    kont_prim_wbuf_entry_t  *w_tab;
    uint32_t                 w_tab_cap;
    id<MTLBuffer> __strong  *w_bufs;
    uint32_t                 w_buf_count;
    uint32_t                 w_buf_cap;
    const uint16_t          *ple_ptr;
    size_t                   ple_bytes;
    id<MTLBuffer>            buf_ple_table;
    uint8_t                  ple_zero_copy;
    id<MTLBuffer>            buf_h_4H, buf_x_H, buf_y_H, buf_alpha_4;
    id<MTLBuffer>            buf_k4, buf_kbars, buf_q_idx, buf_scores;
    id<MTLBuffer>            buf_ple_rows, buf_ple_out;
    size_t                   cap_h_4H, cap_x_H, cap_y_H;
    size_t                   cap_k4, cap_kbars, cap_q_idx, cap_scores, cap_ple_out;
    const uint8_t           *mmap_base;
    size_t                   mmap_bytes;
    id<MTLBuffer>            buf_gguf_mmap;
    id<MTLBuffer>            gguf_mmap_windows[KONT_METAL_MMAP_MAX_WINDOWS];
    uint32_t                 gguf_mmap_window_count;
    uint64_t                 gguf_mmap_window_stride;
    uint8_t                  gguf_mmap_zero_copy;
    id<MTLBuffer>            buf_lin_x, buf_lin_out, buf_moe_act, buf_moe_ids, buf_moe_w;
    size_t                   cap_lin_x, cap_lin_out, cap_moe_act, cap_moe_ids, cap_moe_w;
    uint64_t                 resident_buf_hits;
    uint64_t                 per_step_buf_allocs;
    uint64_t                 gpu_quant_matvec_dispatches;
    uint64_t                 gpu_moe_fused_dispatches;
    id<MTLBuffer>            buf_gdn_qkv, buf_gdn_z, buf_gdn_a, buf_gdn_b, buf_gdn_S, buf_gdn_conv, buf_gdn_y;
    size_t                   cap_gdn_qkv, cap_gdn_z, cap_gdn_a, cap_gdn_b, cap_gdn_S, cap_gdn_conv, cap_gdn_y;
    id<MTLBuffer>            buf_qsa_qg, buf_qsa_kc, buf_qsa_vc, buf_qsa_sel, buf_qsa_acc;
    size_t                   cap_qsa_qg, cap_qsa_kc, cap_qsa_vc, cap_qsa_sel, cap_qsa_acc;
    id<MTLBuffer>            buf_moe_pr, buf_sh_g, buf_sh_u, buf_sh_ey;
    size_t                   cap_moe_pr, cap_sh_g, cap_sh_u, cap_sh_ey;
    uint64_t                 gpu_gdn_fused_dispatches;
    uint64_t                 gpu_qsa_attn_fused_dispatches;
    uint64_t                 gpu_moe_full_fused_dispatches;
    uint8_t                 *sess_buf_ptr;
    size_t                   sess_buf_bytes;
    id<MTLBuffer>            buf_sess_state;
    uint64_t                 gpu_sess_zero_copy_hits;
    uint64_t                 gpu_gdn_moe_full_layer_dispatches;
    id<MTLBuffer>            buf_qsa_k_pos, buf_qsa_v_pos, buf_qsa_iq;
    size_t                   cap_qsa_k_pos, cap_qsa_v_pos, cap_qsa_iq;
    uint64_t                 gpu_gdn_run_super_cb_dispatches, gpu_qsa_prep_fused_dispatches, gpu_mtp_draft_dispatches;
    struct kont_qwen4_model *owner_qm;
    uint64_t                 gpu_qsa_post_moe_dispatches;
} kont_metal_prim_exec_t;

/* Executor lifecycle, weight cache, telemetry & Plan-VM dispatch (`metal_prim_plan_exec.m`). */
kont_metal_prim_exec_t *kont_metal_prim_exec_create(id<MTLDevice> dev, struct kont_qwen4_model *qm);
void                    kont_metal_prim_exec_destroy(kont_metal_prim_exec_t *ex);
void                    kont_metal_prim_exec_stats(const kont_metal_prim_exec_t *ex,
                                                   uint64_t *out_hits, uint64_t *out_allocs,
                                                   uint8_t *out_ple_zero_copy);
id<MTLBuffer>           kont_metal_prim_wrap_or_copy(id<MTLDevice> dev, const void *src,
                                                     size_t nbytes, uint8_t *out_zc);
int                     kont_metal_prim_insert_weight(kont_metal_prim_exec_t *ex, const void *key,
                                                      size_t bytes, id<MTLBuffer> buf);
id<MTLBuffer>           kont_metal_prim_lookup_or_cache_weight(kont_metal_prim_exec_t *ex,
                                                               const void *ptr, size_t bytes);
const kont_qwen4_accel_ops_t *kont_metal_prim_get_ops(void);
kont_metal_prim_exec_t *kont_metal_prim_get_active_exec(void);
void                    kont_metal_prim_set_active_exec(kont_metal_prim_exec_t *ex);
kont_metal_prim_exec_t *kont_metal_prim_last_attached_exec(void);
void                    kont_metal_prim_clear_last_attached_exec(void);
kont_prim_metal_counts_t kont_metal_prim_counts_snapshot(void);
int32_t                 kont_metal_prim_forward_step_with_exec(kont_metal_prim_exec_t *ex,
                                                               kont_qwen4_model_t *m, kont_qwen4_session_t *s,
                                                               int32_t tok, float *hid, float *logits);

/* Zero-copy GGUF mmap, session NoCopy binding, encoders & standalone ops (`metal_prim_quant_moe.m`). */
void          kont_metal_prim_quant_init(kont_metal_prim_exec_t *ex, struct kont_qwen4_model *qm);
void          kont_metal_prim_quant_destroy(kont_metal_prim_exec_t *ex);
void          kont_metal_prim_sess_bind_buf(kont_metal_prim_exec_t *ex, void *base, size_t bytes);
int           kont_metal_prim_resolve_sess_slice(kont_metal_prim_exec_t *ex, const void *ptr, size_t bytes,
                                                 id<MTLBuffer> __strong *out_buf, NSUInteger *out_off);
void          kont_metal_prim_quant_stats(const kont_metal_prim_exec_t *ex,
                                          uint64_t *out_quant_mv, uint64_t *out_moe_fused,
                                          uint8_t *out_gguf_zero_copy);
void          kont_metal_prim_layer_stats(const kont_metal_prim_exec_t *ex,
                                          uint64_t *out_gdn, uint64_t *out_qsa,
                                          uint64_t *out_moe_full);
void          kont_metal_prim_sess_stats(const kont_metal_prim_exec_t *ex,
                                         uint64_t *out_sess_zc_hits, uint64_t *out_gdn_moe_full);
id<MTLBuffer> kont_metal_prim_ensure_scratch(kont_metal_prim_exec_t *ex,
                                             id<MTLBuffer> __strong *slot, size_t *cap,
                                             size_t need_bytes, int count_alloc);
int           kont_metal_prim_resolve_weight(kont_metal_prim_exec_t *ex,
                                             const kont_qwen4_quant_mat_t *qmat,
                                             const float *f32_w, uint32_t min_rows, uint32_t K,
                                             id<MTLBuffer> __strong *out_buf, uint64_t *out_byte_off,
                                             uint32_t *out_dtype, uint32_t *out_row_stride);
void          kont_metal_prim_encode_quant_matvec(id<MTLComputeCommandEncoder> enc,
                                                  const kont_metal_prim_ctx_t *ctx,
                                                  id<MTLBuffer> w_buf, uint64_t w_off, uint32_t row_off,
                                                  uint32_t N, uint32_t K, uint32_t dtype, uint32_t row_stride,
                                                  id<MTLBuffer> bx, id<MTLBuffer> bout);
void          kont_metal_prim_encode_moe_gate_up(id<MTLComputeCommandEncoder> enc,
                                                 const kont_metal_prim_ctx_t *ctx,
                                                 id<MTLBuffer> bg, uint64_t og, uint32_t dg, uint32_t sg,
                                                 id<MTLBuffer> bu, uint64_t ou, uint32_t du, uint32_t su,
                                                 id<MTLBuffer> bx, id<MTLBuffer> bids, id<MTLBuffer> bact,
                                                 uint32_t H, uint32_t F_e, uint32_t top_k);
void          kont_metal_prim_encode_moe_down(id<MTLComputeCommandEncoder> enc,
                                              const kont_metal_prim_ctx_t *ctx,
                                              id<MTLBuffer> bd, uint64_t od, uint32_t dd, uint32_t sd,
                                              id<MTLBuffer> bact, id<MTLBuffer> bids, id<MTLBuffer> bw,
                                              id<MTLBuffer> bout, uint32_t H, uint32_t F_e, uint32_t top_k);
int           kont_metal_prim_encode_gdn_body(kont_metal_prim_exec_t *ex, const kont_metal_prim_ctx_t *ctx,
                                              id<MTLComputeCommandEncoder> enc, const kont_qwen4_gdn_desc_t *d,
                                              id<MTLBuffer> bx, id<MTLBuffer> bS, NSUInteger off_S,
                                              id<MTLBuffer> bconv, NSUInteger off_conv, id<MTLBuffer> bout);
int           kont_metal_prim_encode_moe_body(kont_metal_prim_exec_t *ex, const kont_metal_prim_ctx_t *ctx,
                                              id<MTLComputeCommandEncoder> enc, const kont_qwen4_moe_desc_t *d,
                                              id<MTLBuffer> bx, id<MTLBuffer> bout);
int32_t       kont_metal_prim_quant_matvec_exec(kont_metal_prim_exec_t *ex,
                                                const kont_qwen4_quant_mat_t *qmat,
                                                const float *f32_w, uint32_t row_off,
                                                const float *x, float *out, uint32_t N, uint32_t K);
int32_t       kont_metal_prim_moe_routed_exec(kont_metal_prim_exec_t *ex,
                                              const kont_qwen4_quant_mat_t *q_gate, const float *f_gate,
                                              const kont_qwen4_quant_mat_t *q_up, const float *f_up,
                                              const kont_qwen4_quant_mat_t *q_down, const float *f_down,
                                              const float *x_H, const uint32_t *top_ids, const float *top_w,
                                              uint32_t E, uint32_t top_k, uint32_t H, uint32_t F_e, float *out_H);
int32_t       kont_metal_prim_gdn_layer_exec(kont_metal_prim_exec_t *ex,
                                             const kont_qwen4_gdn_desc_t *desc,
                                             float *S_all, float *conv_buf,
                                             const float *x_H, float *out_H);
int32_t       kont_metal_prim_qsa_sparse_attn_exec(kont_metal_prim_exec_t *ex,
                                                   const float *qg_2qd, const float *kc, const float *vc,
                                                   const uint32_t *sel, uint32_t n_sel, uint32_t vlen,
                                                   uint32_t nq, uint32_t nkv, uint32_t hd,
                                                   const kont_qwen4_quant_mat_t *q_o, const float *w_o,
                                                   uint32_t H, float *out_H);
int32_t       kont_metal_prim_moe_full_exec(kont_metal_prim_exec_t *ex,
                                            const kont_qwen4_moe_desc_t *desc,
                                            const float *x_H, float *out_H);

/* Shared inline Metal buffer & command-encoder primitives. */
static inline id<MTLBuffer> prim_buf_from(id<MTLDevice> dev, const void *src, size_t bytes) {
    return [dev newBufferWithBytes:src length:bytes options:MTLResourceStorageModeShared];
}
static inline id<MTLBuffer> prim_buf_empty(id<MTLDevice> dev, size_t bytes) {
    return [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
}
static inline void prim_encode_3buf(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pso,
                                    id<MTLBuffer> b0, id<MTLBuffer> b1, id<MTLBuffer> b2,
                                    const void *params, size_t params_len, MTLSize tg_grid, MTLSize tg_size) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:b0 offset:0 atIndex:0]; [enc setBuffer:b1 offset:0 atIndex:1]; [enc setBuffer:b2 offset:0 atIndex:2];
    [enc setBytes:params length:params_len atIndex:3];
    [enc dispatchThreadgroups:tg_grid threadsPerThreadgroup:tg_size];
}
static inline void prim_encode_hc_pre_mix(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pso,
                                          id<MTLBuffer> bh, id<MTLBuffer> bnw, id<MTLBuffer> bwd,
                                          id<MTLBuffer> bwu, id<MTLBuffer> bwi, id<MTLBuffer> bx,
                                          id<MTLBuffer> ba, const kont_prim_hc_pre_mix_params_t *p) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:bh offset:0 atIndex:0]; [enc setBuffer:bnw offset:0 atIndex:1]; [enc setBuffer:bwd offset:0 atIndex:2];
    [enc setBuffer:bwu offset:0 atIndex:3]; [enc setBuffer:bwi offset:0 atIndex:4]; [enc setBuffer:bx offset:0 atIndex:5];
    [enc setBuffer:ba offset:0 atIndex:6]; [enc setBytes:p length:sizeof(*p) atIndex:7];
    [enc dispatchThreadgroups:MTLSizeMake(p->B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}
static inline int prim_dispatch_3buf(const kont_metal_prim_ctx_t *ctx, id<MTLComputePipelineState> pso,
                                     id<MTLBuffer> b0, id<MTLBuffer> b1, id<MTLBuffer> b2,
                                     const void *params, size_t params_len, MTLSize tg_grid, MTLSize tg_size) {
    id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
    if (!cb || !enc) return 0;
    prim_encode_3buf(enc, pso, b0, b1, b2, params, params_len, tg_grid, tg_size);
    [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
    return cb.status == MTLCommandBufferStatusCompleted;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
#endif /* KONT_METAL_PRIM_INTERNAL_H */
