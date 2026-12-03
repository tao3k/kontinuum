/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 0-ULP Execution Extension for Hybrid Gated DeltaNet
 * Linear-Attention SSM + GQA + Sparse MoE (`KONT_STATE_SSM_SNAPSHOT = 2`)
 * with O(1) Block-Boundary Immutable COW Checkpoints & Zero-Race Causal-Chain
 * Execution (ADR-0025; Quint Spec #33; Lean 4 Theorems 116--119).
 *
 * Reuses:
 *   - Unified 8-dtype full-FP32 AMX dense GEMM (`kont_metal_encode_dense_amx_8dt`)
 *   - Zero-Sync GPU-Indirect Grouped AMX Sparse MoE (`kont_metal_encode_moe_ffn_layer`)
 *   - Native Metal RoPE/KV-scatter & Split-8 Flash-GQA / Paged-GQA shaders via
 *     64B-aligned `slab_buf` buffer offsets (`m->layer_slab_offsets[l]`, `layer=0`)
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "kont_profile_dispatch.h"
#include "looped_depth.h"
#include "shaders_hybrid_ssm.h"
#include "shaders_hybrid_ssm_27b.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    uint32_t B, n_chains, n_heads, d_k, d_v, d_conv, D_k, D_v, D_qkv;
    uint32_t tokens_per_block, max_blocks_per_seq, block_stride_f32;
    uint32_t conv_elems, state_elems;
    float    rms_eps;
    uint32_t ring_capture, ring_row_stride_f32, n_k_heads;
    uint32_t q_scale_inv_sqrt, has_a_scale, state_mode, decoupled_ssm;
} host_ssm_layer_params_t;

typedef struct {
    id<MTLBuffer> w_qkv;  kont_dtype_t dt_qkv; uint64_t scale_off_qkv; uint64_t off_qkv;
    id<MTLBuffer> w_z;    kont_dtype_t dt_z;   uint64_t scale_off_z;   uint64_t off_z;
    id<MTLBuffer> w_a;    kont_dtype_t dt_a;   uint64_t scale_off_a;   uint64_t off_a;
    id<MTLBuffer> w_b;    kont_dtype_t dt_b;   uint64_t scale_off_b;   uint64_t off_b;
    id<MTLBuffer> conv_w;  uint64_t off_conv_w;
    id<MTLBuffer> a_bias;  uint64_t off_a_bias;
    id<MTLBuffer> a_scale; uint64_t off_a_scale;
    id<MTLBuffer> norm_w;  uint64_t off_norm_w;
} kont_metal_ssm_layer_t;

typedef struct {
    uint32_t                    n_layers;
    id<MTLComputePipelineState> pso_ssm_conv1d_chain, pso_ssm_deltanet_chain, pso_ssm_deltanet_chain_d128, pso_ssm_f32_ab_kpar;
    id<MTLComputePipelineState> pso_ssm_f32_ab_bm8, pso_ssm_f32_ab_amx32, pso_ssm_conv1d_d4_par, pso_ssm_conv1d_d4_flush;
    id<MTLComputePipelineState> pso_ssm_deltanet_chunk16_d128_amx;
    kont_metal_ssm_layer_t     *layers;
    id<MTLBuffer>               buf_chain_offsets[KONT_METAL_SLOTS], buf_chain_rows[KONT_METAL_SLOTS];
    id<MTLBuffer>               buf_ssm_qkv, buf_ssm_qkv_act, buf_ssm_z, buf_ssm_a, buf_ssm_b, buf_ssm_o;
    id<MTLBuffer>               buf_ssm_conv_spill, buf_ssm_S_spill, buf_ssm_raw_o_spill, buf_spec_ring;
    void                       *cached_spec_ring_ptr;
    size_t                      cached_spec_ring_bytes;
} kont_metal_hybrid_ssm_ext_t;

static id<MTLBuffer> ssm_upload_wt_or_f32(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                          const kont_weight_tensor_t *wt,
                                          const float *f32_ptr,
                                          uint32_t rows, uint32_t cols,
                                          kont_dtype_t *dt_out,
                                          uint64_t *scale_off_out,
                                          uint64_t *buf_off_out) {
    if (scale_off_out) *scale_off_out = 0ULL;
    if (buf_off_out)   *buf_off_out   = 0ULL;
    if (wt && wt->data && wt->byte_len > 0u) {
        *dt_out = wt->dtype;
        if ((!mc || !mc->model || (mc->model->weight_mem_mode != 1u && mc->model->weight_mem_mode != 3u)) &&
            wt->dtype == KONT_DTYPE_PTQ1_0 && (cols & 127u) == 0u) {
            id<MTLBuffer> q2t = kont_metal_q2t_upload_direct(dev, mc, wt, rows, cols);
            if (q2t) return q2t;
        }
        if (wt->dtype == KONT_DTYPE_FP8_E4M3 && wt->scale_inv &&
            wt->scale_block_r > 0u && wt->scale_block_c > 0u && wt->scale_cols > 0u) {
            return kont_metal_pack_fp8_block_scaled(dev, wt, scale_off_out);
        }
        return kont_metal_wrap_mmap_or_copy(dev, mc, wt->data, wt->byte_len, buf_off_out);
    }
    *dt_out = KONT_DTYPE_F32;
    return kont_metal_wrap_mmap_or_copy(dev, mc, f32_ptr, (size_t)rows * cols * sizeof(float), buf_off_out);
}

int kont_metal_hybrid_ssm_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m) {
    if (!dev || !mc || !m || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT) return 0;
    if (!m->layer_kinds || !m->layer_slab_offsets) return 0;

    kont_metal_hybrid_ssm_ext_t *ext = (kont_metal_hybrid_ssm_ext_t *)calloc(1u, sizeof(*ext));
    if (!ext) return 0;
    ext->n_layers = m->n_layers;

    NSError *err = nil;
    NSString *src = [@[
        @"#include <metal_stdlib>\nusing namespace metal;\n",
        kKontinuumMslHybridSsmPart,
        kKontinuumMslHybridSsm27bPart
    ] componentsJoinedByString:@""];
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
    id<MTLLibrary> lib = [dev newLibraryWithSource:src options:opts error:&err];
    if (!lib) {
        fprintf(stderr, "kontinuum_metal(hybrid_ssm): MSL compile error: %s\n",
                err ? [[err localizedDescription] UTF8String] : "unknown");
        kont_metal_hybrid_ssm_destroy(ext);
        return 0;
    }
    ext->pso_ssm_conv1d_chain        = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_conv1d_chain_0ulp");
    ext->pso_ssm_deltanet_chain      = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_deltanet_chain_0ulp");
    ext->pso_ssm_deltanet_chain_d128 = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_deltanet_chain_d128_0ulp");
    ext->pso_ssm_f32_ab_kpar         = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_f32_ab_kpar_0ulp");
    ext->pso_ssm_f32_ab_bm8          = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_f32_ab_bm8_0ulp");
    ext->pso_ssm_conv1d_d4_par       = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_conv1d_d4_par_0ulp");
    ext->pso_ssm_conv1d_d4_flush     = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_conv1d_d4_flush_0ulp");
    {
        MTLCompileOptions *fopts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        fopts.fastMathEnabled = YES;
#pragma clang diagnostic pop
        NSError *ferr = nil;
        id<MTLLibrary> flib = [dev newLibraryWithSource:src options:fopts error:&ferr];
        if (flib) {
            ext->pso_ssm_f32_ab_amx32              = kont_metal_compile_pso(dev, flib, @"kont_msl_ssm_f32_ab_amx32");
            ext->pso_ssm_deltanet_chunk16_d128_amx = kont_metal_compile_pso(dev, flib, @"kont_msl_ssm_deltanet_chunk16_d128_amx");
        }
    }
    if (!ext->pso_ssm_conv1d_chain || !ext->pso_ssm_deltanet_chain ||
        !ext->pso_ssm_deltanet_chain_d128 || !ext->pso_ssm_f32_ab_kpar) {
        kont_metal_hybrid_ssm_destroy(ext);
        return 0;
    }

    ext->layers = (kont_metal_ssm_layer_t *)calloc(m->n_layers, sizeof(kont_metal_ssm_layer_t));
    if (!ext->layers) { kont_metal_hybrid_ssm_destroy(ext); return 0; }

    const uint32_t H     = m->hidden_dim;
    const uint32_t n_h   = m->ssm_n_heads;
    const uint32_t n_k   = kont_model_ssm_n_k_heads(m);
    const uint32_t d_k   = m->ssm_head_k_dim;
    const uint32_t d_v   = m->ssm_head_v_dim;
    const uint32_t d_c   = m->ssm_conv_kernel;
    const uint32_t D_k   = n_k * d_k;
    const uint32_t D_v   = n_h * d_v;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const uint32_t B_cap = (mc->max_batch + 63u) & ~63u;

    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        if (m->layer_kinds[l] != (uint8_t)KONT_LAYER_DELTANET_SSM) continue;
        const kont_layer_weights_t *lw = &m->layers[l];
        kont_metal_ssm_layer_t *sl = &ext->layers[l];
        sl->w_qkv   = ssm_upload_wt_or_f32(dev, mc, &lw->wt_ssm_qkv, lw->ssm_w_qkv, D_qkv, H, &sl->dt_qkv, &sl->scale_off_qkv, &sl->off_qkv);
        sl->w_z     = ssm_upload_wt_or_f32(dev, mc, &lw->wt_ssm_z,   lw->ssm_w_z,   D_v,   H, &sl->dt_z,   &sl->scale_off_z,   &sl->off_z);
        sl->w_a     = ssm_upload_wt_or_f32(dev, mc, &lw->wt_ssm_a,   lw->ssm_w_a,   n_h,   H, &sl->dt_a,   &sl->scale_off_a,   &sl->off_a);
        sl->w_b     = ssm_upload_wt_or_f32(dev, mc, &lw->wt_ssm_b,   lw->ssm_w_b,   n_h,   H, &sl->dt_b,   &sl->scale_off_b,   &sl->off_b);
        sl->conv_w  = kont_metal_wrap_mmap_or_copy(dev, mc, lw->ssm_conv_w, (size_t)D_qkv * d_c * sizeof(float), &sl->off_conv_w);
        sl->a_bias  = kont_metal_wrap_mmap_or_copy(dev, mc, lw->ssm_a_bias, (size_t)n_h * sizeof(float), &sl->off_a_bias);
        sl->a_scale = lw->ssm_a_scale ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->ssm_a_scale, (size_t)n_h * sizeof(float), &sl->off_a_scale) : nil;
        sl->norm_w  = kont_metal_wrap_mmap_or_copy(dev, mc, lw->ssm_norm_w, (size_t)d_v * sizeof(float), &sl->off_norm_w);
        if (!sl->w_qkv || !sl->w_z || !sl->w_a || !sl->w_b ||
            !sl->conv_w || !sl->a_bias || (lw->ssm_a_scale && !sl->a_scale) || !sl->norm_w) {
            kont_metal_hybrid_ssm_destroy(ext);
            return 0;
        }
    }

    for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
        ext->buf_chain_offsets[s] = [dev newBufferWithLength:((size_t)mc->max_batch + 1u) * sizeof(uint32_t)
                                                     options:MTLResourceStorageModeShared];
        ext->buf_chain_rows[s]    = [dev newBufferWithLength:(size_t)mc->max_batch * sizeof(uint32_t)
                                                     options:MTLResourceStorageModeShared];
        if (!ext->buf_chain_offsets[s] || !ext->buf_chain_rows[s]) {
            kont_metal_hybrid_ssm_destroy(ext);
            return 0;
        }
    }

    ext->buf_ssm_qkv     = [dev newBufferWithLength:(size_t)B_cap * D_qkv * sizeof(float) options:MTLResourceStorageModeShared];
    ext->buf_ssm_qkv_act = [dev newBufferWithLength:(size_t)B_cap * D_qkv * sizeof(float) options:MTLResourceStorageModeShared];
    ext->buf_ssm_z       = [dev newBufferWithLength:(size_t)B_cap * D_v   * sizeof(float) options:MTLResourceStorageModeShared];
    ext->buf_ssm_a       = [dev newBufferWithLength:(size_t)B_cap * n_h   * sizeof(float) options:MTLResourceStorageModeShared];
    ext->buf_ssm_b       = [dev newBufferWithLength:(size_t)B_cap * n_h   * sizeof(float) options:MTLResourceStorageModeShared];
    ext->buf_ssm_o       = [dev newBufferWithLength:(size_t)B_cap * D_v   * sizeof(float) options:MTLResourceStorageModeShared];

    size_t conv_spill_b  = (d_c > 8u) ? ((size_t)mc->max_batch * D_qkv * (d_c - 1u) * sizeof(float)) : 16u;
    const int d128_reg_ok = (d_k == 128u && d_v == 128u &&
                             ext->pso_ssm_deltanet_chain_d128 != nil &&
                             ext->pso_ssm_deltanet_chain_d128.maxTotalThreadsPerThreadgroup >= 256u);
    size_t S_spill_b     = (!d128_reg_ok && (d_k > 64u || d_v > 256u))
                         ? ((size_t)mc->max_batch * n_h * d_k * d_v * sizeof(float))
                         : 16u;
    size_t raw_o_spill_b = (d_v > 256u) ? ((size_t)mc->max_batch * n_h * d_v * sizeof(float)) : 16u;
    ext->buf_ssm_conv_spill  = [dev newBufferWithLength:conv_spill_b  options:MTLResourceStorageModeShared];
    ext->buf_ssm_S_spill     = [dev newBufferWithLength:S_spill_b     options:MTLResourceStorageModeShared];
    ext->buf_ssm_raw_o_spill = [dev newBufferWithLength:raw_o_spill_b options:MTLResourceStorageModeShared];

    if (!ext->buf_ssm_qkv || !ext->buf_ssm_qkv_act || !ext->buf_ssm_z ||
        !ext->buf_ssm_a || !ext->buf_ssm_b || !ext->buf_ssm_o ||
        !ext->buf_ssm_conv_spill || !ext->buf_ssm_S_spill || !ext->buf_ssm_raw_o_spill) {
        kont_metal_hybrid_ssm_destroy(ext);
        return 0;
    }

    mc->hybrid_ssm_ext = ext;
    if (!kont_metal_looped_init(dev, mc, m)) {
        kont_metal_hybrid_ssm_destroy(ext);
        mc->hybrid_ssm_ext = NULL;
        return 0;
    }
    return 1;
}

void kont_metal_hybrid_ssm_destroy(void *ext_ptr) {
    kont_metal_hybrid_ssm_ext_t *ext = (kont_metal_hybrid_ssm_ext_t *)ext_ptr;
    if (!ext) return;
    if (ext->layers) {
        for (uint32_t l = 0u; l < ext->n_layers; ++l) {
            ext->layers[l].w_qkv = nil; ext->layers[l].w_z = nil; ext->layers[l].w_a = nil; ext->layers[l].w_b = nil;
            ext->layers[l].conv_w = nil; ext->layers[l].a_bias = nil; ext->layers[l].a_scale = nil; ext->layers[l].norm_w = nil;
        }
        free(ext->layers);
    }
    ext->pso_ssm_conv1d_chain = nil; ext->pso_ssm_deltanet_chain = nil;
    ext->pso_ssm_deltanet_chain_d128 = nil; ext->pso_ssm_f32_ab_kpar = nil;
    ext->pso_ssm_f32_ab_bm8 = nil; ext->pso_ssm_f32_ab_amx32 = nil;
    ext->pso_ssm_conv1d_d4_par = nil; ext->pso_ssm_conv1d_d4_flush = nil;
    ext->pso_ssm_deltanet_chunk16_d128_amx = nil;
    for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) { ext->buf_chain_offsets[s] = nil; ext->buf_chain_rows[s] = nil; }
    ext->buf_ssm_qkv = nil; ext->buf_ssm_qkv_act = nil; ext->buf_ssm_z = nil; ext->buf_ssm_a = nil; ext->buf_ssm_b = nil; ext->buf_ssm_o = nil;
    ext->buf_ssm_conv_spill = nil; ext->buf_ssm_S_spill = nil; ext->buf_ssm_raw_o_spill = nil;
    ext->buf_spec_ring = nil; ext->cached_spec_ring_ptr = NULL; ext->cached_spec_ring_bytes = 0u;
    free(ext);
}

void kont_metal_hybrid_ssm_detach_spec_ring(void *ext_ptr, void **ptr_out, size_t *cap_out) {
    kont_metal_hybrid_ssm_ext_t *ext = (kont_metal_hybrid_ssm_ext_t *)ext_ptr;
    if (!ext) { if (ptr_out) *ptr_out = NULL; if (cap_out) *cap_out = 0u; return; }
    if (ptr_out) *ptr_out = ext->cached_spec_ring_ptr;
    if (cap_out) *cap_out = ext->cached_spec_ring_bytes;
    ext->buf_spec_ring = nil; ext->cached_spec_ring_ptr = NULL; ext->cached_spec_ring_bytes = 0u;
}

void kont_metal_hybrid_ssm_for_each_ptq1_off(kont_metal_ctx_t *mc, void *user, kont_ptq1_visit_off_fn fn) {
    if (!mc || !mc->hybrid_ssm_ext || !mc->model || !fn) return;
    const kont_model_t *m = mc->model;
    kont_metal_hybrid_ssm_ext_t *ext = (kont_metal_hybrid_ssm_ext_t *)mc->hybrid_ssm_ext;
    const uint32_t H = m->hidden_dim, n_h = m->ssm_n_heads;
    const uint32_t D_k = kont_model_ssm_n_k_heads(m) * m->ssm_head_k_dim, D_v = n_h * m->ssm_head_v_dim, D_qkv = 2u * D_k + D_v;
    for (uint32_t l = 0u; l < ext->n_layers; ++l) {
        if (m->layer_kinds[l] != (uint8_t)KONT_LAYER_DELTANET_SSM) continue;
        kont_metal_ssm_layer_t *sl = &ext->layers[l];
        const kont_layer_weights_t *lw = &m->layers[l];
        fn(user, sl->w_qkv, sl->off_qkv, &lw->wt_ssm_qkv, sl->dt_qkv, D_qkv, H);
        fn(user, sl->w_z,   sl->off_z,   &lw->wt_ssm_z,   sl->dt_z,   D_v,   H);
        fn(user, sl->w_a,   sl->off_a,   &lw->wt_ssm_a,   sl->dt_a,   n_h,   H);
        fn(user, sl->w_b,   sl->off_b,   &lw->wt_ssm_b,   sl->dt_b,   n_h,   H);
    }
}

typedef struct { void *user; kont_ptq1_visit_fn fn; } ptq1_visit_wrap_t;
static void ptq1_visit_wrap_cb(void *u, id<MTLBuffer> b, uint64_t o, const kont_weight_tensor_t *wt, kont_dtype_t dt, uint32_t N, uint32_t K) {
    (void)o; (void)wt; ((ptq1_visit_wrap_t *)u)->fn(((ptq1_visit_wrap_t *)u)->user, b, dt, N, K);
}
void kont_metal_hybrid_ssm_for_each_ptq1(kont_metal_ctx_t *mc, void *user, kont_ptq1_visit_fn fn) {
    ptq1_visit_wrap_t w = { user, fn };
    kont_metal_hybrid_ssm_for_each_ptq1_off(mc, &w, ptq1_visit_wrap_cb);
}

static uint32_t metal_ssm_slot_for_cache_slot(const kont_model_t *m, uint32_t cache_slot) {
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    uint32_t cnt = 0u;
    for (uint32_t s = 0u; s < cache_slot; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) cnt++;
    }
    return cnt;
}

typedef struct {
    kont_metal_runtime_t        *rt;
    kont_metal_ctx_t            *mc;
    kont_metal_hybrid_ssm_ext_t *ext;
    kont_metal_cmd_slot_t       *slot;
    id<MTLComputeCommandEncoder> enc;
    uint32_t                     slot_id;
    uint32_t                     B;
    int32_t                      compute_logits;
    uint32_t                     n_chains;
    uint32_t                     kv_stride_elems;
    int                          use_q8_kv;
    int                          use_f16_kv;
    int                          use_lineage_gqa;
    const kont_lineage_plan_t   *lin_plan;
    const host_ssm_layer_params_t *sp;
    id<MTLBuffer>                spec_ring_buf;
    uint32_t                     ring_capture;
    size_t                       ssm_layer_b;
    int                          use_fwht;
    int                          use_fused_rms_fwht;
    int32_t                      deterministic_gemm;
    id<MTLBuffer>                buf_x_rot;
    uint32_t                     max_chain_len;
    int                          all_chains_contiguous;
} metal_hybrid_layer_env_t;

static inline int encode_hybrid_f32_to_f16(const metal_hybrid_layer_env_t *e,
                                           id<MTLBuffer> bufA, uint32_t B, uint32_t K) {
    if (!kont_dag_metal_ptq1_amx_allowed(&e->mc->active_dag, e->deterministic_gemm)) return 0;
    int b_pad = kont_metal_q2t_f32_to_f16_pad(e->rt, e->mc, e->enc, bufA, B, K, e->deterministic_gemm);
    if (b_pad > 0) return b_pad;
    if (B < 64u || (B & 63u) != 0u || !e->mc->buf_A_f16 ||
        e->mc->buf_A_f16.length < (size_t)B * K * sizeof(uint16_t)) return 0;
    kont_metal_encode_elemwise_buf2(e->enc, e->rt->pso_f32_to_f16, bufA, e->mc->buf_A_f16, B * K);
    return (int)B;
}

static inline void encode_hybrid_gemm_f16a(const metal_hybrid_layer_env_t *e,
                                           id<MTLBuffer> bufA, int a_is_f16_ready,
                                           id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                           kont_dtype_t w_dt, uint64_t scale_off,
                                           uint32_t B, uint32_t N, uint32_t K) {
    if (w_dt == KONT_DTYPE_PTQ1_0) {
        if (kont_metal_q2t_encode_gemm_f16a_off(e->rt, e->mc, e->enc, bufA, a_is_f16_ready,
                                                bufW, w_off, bufC, B, N, K, e->deterministic_gemm)) {
            return;
        }
        if (w_off == 0ULL) bufW = kont_metal_q2t_resolve_raw_ptq1(e->mc, bufW, N, K);
        if (kont_dag_metal_ptq1_amx_allowed(&e->mc->active_dag, e->deterministic_gemm)) {
            if (a_is_f16_ready &&
                kont_metal_encode_ptq1_prefill_dirA_f16_off(e->rt, e->enc, e->mc->buf_A_f16, bufW, w_off, bufC, B, N, K, e->deterministic_gemm)) {
                return;
            }
            if (B >= 5u && kont_metal_encode_ptq1_prefill_fast_off(e->rt, e->enc, bufA, bufW, w_off, bufC, B, N, K, e->deterministic_gemm)) {
                return;
            }
        }
    }
    kont_metal_encode_dense_amx_8dt_off(e->rt, e->mc, e->enc, bufA, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
}

static inline void encode_hybrid_gemm(const metal_hybrid_layer_env_t *e,
                                      id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                      kont_dtype_t w_dt, uint64_t scale_off,
                                      uint32_t B, uint32_t N, uint32_t K) {
    int f16_ok = (w_dt == KONT_DTYPE_PTQ1_0 && B >= 2u &&
                  kont_dag_metal_ptq1_amx_allowed(&e->mc->active_dag, e->deterministic_gemm) &&
                  (kont_metal_q2t_lookup_off(e->mc, bufW, w_off, N, K, NULL) != nil || (B >= 64u && (B & 63u) == 0u)))
               ? encode_hybrid_f32_to_f16(e, bufA, B, K) : 0;
    encode_hybrid_gemm_f16a(e, bufA, f16_ok, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
}

static void encode_hybrid_layer_metal(const metal_hybrid_layer_env_t *e,
                                      uint32_t phys_l, uint32_t cache_slot,
                                      int lora_mode, uint32_t lora_idx, int32_t lora_p_idx,
                                      int pre_normed, id<MTLBuffer> next_rms_or_nil, uint64_t next_rms_off,
                                      int is_final_exec) {
    kont_metal_runtime_t *rt = e->rt;
    kont_metal_ctx_t *mc = e->mc;
    kont_metal_hybrid_ssm_ext_t *ext = e->ext;
    id<MTLComputeCommandEncoder> enc = e->enc;
    const kont_model_t *m = mc->model;
    const uint32_t B = e->B, H = m->hidden_dim, KV = m->kv_dim, F = m->ffn_dim, q_dim = kont_model_q_dim(m);
    const uint32_t n_h = m->ssm_n_heads, n_k = kont_model_ssm_n_k_heads(m);
    const uint32_t d_k = m->ssm_head_k_dim, d_v = m->ssm_head_v_dim;
    const uint32_t D_v = n_h * d_v, D_qkv = 2u * n_k * d_k + D_v;
    kont_metal_layer_t *bl = &mc->layers[phys_l];
    NSUInteger layer_off = (NSUInteger)m->layer_slab_offsets[cache_slot];

    id<MTLBuffer> x_att = mc->buf_XB;
    if (!pre_normed) {
        if (e->use_fused_rms_fwht &&
            kont_metal_looped_encode_rmsnorm_fwht_off(mc, enc, mc->buf_X, bl->rms_att, bl->rms_att_off,
                                                      mc->buf_XB, e->buf_x_rot, B, H, m->rms_eps, m->hadamard_block)) {
            x_att = e->buf_x_rot;
        } else {
            kont_metal_encode_rmsnorm_enc(rt, enc, mc->buf_X, bl->rms_att, bl->rms_att_off, mc->buf_XB, B, H, m->rms_eps);
            if (e->use_fwht && e->buf_x_rot) {
                kont_metal_looped_encode_fwht(mc, enc, mc->buf_XB, e->buf_x_rot, B, H, m->hadamard_block, 0u);
                x_att = e->buf_x_rot;
            }
        }
    } else if (e->use_fused_rms_fwht) {
        x_att = e->buf_x_rot;
    } else if (e->use_fwht && e->buf_x_rot) {
        kont_metal_looped_encode_fwht(mc, enc, mc->buf_XB, e->buf_x_rot, B, H, m->hadamard_block, 0u);
        x_att = e->buf_x_rot;
    }

    if (m->layer_kinds[phys_l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
        kont_metal_ssm_layer_t *sl = &ext->layers[phys_l];

        {
            id<MTLBuffer> x_ab = m->hadamard_skip_ssm_ab ? mc->buf_XB : x_att;
            const int ptq1_pf = (kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, e->deterministic_gemm) && B >= 2u && sl->dt_qkv == KONT_DTYPE_PTQ1_0);
            const int q2t_ssm = (sl->dt_qkv == KONT_DTYPE_PTQ1_0 &&
                                 (kont_metal_q2t_lookup_off(mc, sl->w_qkv, sl->off_qkv, D_qkv, H, NULL) != nil ||
                                  (B == 1u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, e->deterministic_gemm))));
            id<MTLBuffer> ws4[4] = { sl->w_qkv, sl->w_z, sl->w_a, sl->w_b };
            uint64_t      wo4[4] = { sl->off_qkv, sl->off_z, sl->off_a, sl->off_b };
            id<MTLBuffer> cs4[4] = { ext->buf_ssm_qkv, ext->buf_ssm_z, ext->buf_ssm_a, ext->buf_ssm_b };
            kont_dtype_t dts4[4] = { sl->dt_qkv, sl->dt_z, sl->dt_a, sl->dt_b };
            uint64_t     sos4[4] = { sl->scale_off_qkv, sl->scale_off_z, sl->scale_off_a, sl->scale_off_b };
            uint32_t     ns4[4]  = { D_qkv, D_v, n_h, n_h };
            int ab_done = 0;
            if (ptq1_pf) {
                int f16_att = encode_hybrid_f32_to_f16(e, x_att, B, H);
                encode_hybrid_gemm_f16a(e, x_att, f16_att, sl->w_qkv, sl->off_qkv, ext->buf_ssm_qkv, sl->dt_qkv, sl->scale_off_qkv, B, D_qkv, H);
                encode_hybrid_gemm_f16a(e, x_att, f16_att, sl->w_z,   sl->off_z,   ext->buf_ssm_z,   sl->dt_z,   sl->scale_off_z,   B, D_v,   H);
            } else if (q2t_ssm) {
                if (!m->hadamard_skip_ssm_ab &&
                    kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, x_att, 4u, ws4, wo4, cs4, dts4, ns4, B, H, e->deterministic_gemm)) {
                    ab_done = 1;
                } else if (!kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, x_att, 2u, ws4, wo4, cs4, dts4, ns4, B, H, e->deterministic_gemm)) {
                    encode_hybrid_gemm(e, x_att, sl->w_qkv, sl->off_qkv, ext->buf_ssm_qkv, sl->dt_qkv, sl->scale_off_qkv, B, D_qkv, H);
                    encode_hybrid_gemm(e, x_att, sl->w_z,   sl->off_z,   ext->buf_ssm_z,   sl->dt_z,   sl->scale_off_z,   B, D_v,   H);
                }
            } else if (!m->hadamard_skip_ssm_ab && sl->dt_qkv != KONT_DTYPE_PTQ1_0 &&
                       kont_metal_encode_ext_fused_multi_proj_off(rt, enc, x_att, 4u, ws4, wo4, cs4, dts4, sos4, ns4, B, H)) {
                ab_done = 1;
            } else if (sl->dt_qkv == KONT_DTYPE_PTQ1_0 ||
                       !kont_metal_encode_ext_fused_multi_proj_off(rt, enc, x_att, 2u, ws4, wo4, cs4, dts4, sos4, ns4, B, H)) {
                encode_hybrid_gemm(e, x_att, sl->w_qkv, sl->off_qkv, ext->buf_ssm_qkv, sl->dt_qkv, sl->scale_off_qkv, B, D_qkv, H);
                encode_hybrid_gemm(e, x_att, sl->w_z,   sl->off_z,   ext->buf_ssm_z,   sl->dt_z,   sl->scale_off_z,   B, D_v,   H);
            }
            if (!ab_done) {
                if (sl->dt_a == KONT_DTYPE_F32 && sl->dt_b == KONT_DTYPE_F32 &&
                    (H & 3u) == 0u && (sl->off_a & 15ULL) == 0ULL && (sl->off_b & 15ULL) == 0ULL &&
                    n_h <= 256u && ext->pso_ssm_f32_ab_kpar) {
                    uint32_t abp[4] = { B, n_h, H >> 2u, 0u };
                    const uint32_t ab_def = (!e->deterministic_gemm && B >= 96u) ? (uint32_t)KONT_KSLOT_M_SSM_AB_AMX32
                                          : ((B >= 2u) ? (uint32_t)KONT_KSLOT_M_SSM_AB_BM8_0ULP : 0u);
                    const uint32_t ab_sel = kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_SSM_AB_PROJ, (uint16_t)KONT_KDTYPE_ANY,
                        e->deterministic_gemm ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST, B, n_h, e->deterministic_gemm ? 1u : 0u, ab_def);
                    const int use_ab_amx = (!e->deterministic_gemm && ab_sel == (uint32_t)KONT_KSLOT_M_SSM_AB_AMX32 && ext->pso_ssm_f32_ab_amx32 != nil);
                    const int use_ab_bm8 = (!use_ab_amx && ab_sel == (uint32_t)KONT_KSLOT_M_SSM_AB_BM8_0ULP && ext->pso_ssm_f32_ab_bm8 != nil);
                    [enc setComputePipelineState:(use_ab_amx ? ext->pso_ssm_f32_ab_amx32
                                                            : (use_ab_bm8 ? ext->pso_ssm_f32_ab_bm8 : ext->pso_ssm_f32_ab_kpar))];
                    [enc setBuffer:x_ab           offset:0 atIndex:0];
                    [enc setBuffer:sl->w_a        offset:(NSUInteger)sl->off_a atIndex:1];
                    [enc setBuffer:sl->w_b        offset:(NSUInteger)sl->off_b atIndex:2];
                    [enc setBuffer:ext->buf_ssm_a offset:0 atIndex:3];
                    [enc setBuffer:ext->buf_ssm_b offset:0 atIndex:4];
                    [enc setBytes:abp length:sizeof(abp) atIndex:5];
                    MTLSize ab_grid = use_ab_amx ? MTLSizeMake((2u * n_h + 31u) / 32u, (B + 31u) / 32u, 1)
                                                 : (use_ab_bm8 ? MTLSizeMake(2u * n_h, (B + 7u) / 8u, 1)
                                                               : MTLSizeMake(2u * n_h, B, 1));
                    [enc dispatchThreadgroups:ab_grid threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                } else if (!kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, x_ab, 2u, ws4 + 2, wo4 + 2, cs4 + 2, dts4 + 2, ns4 + 2, B, H, e->deterministic_gemm) &&
                           (sl->dt_a == KONT_DTYPE_PTQ1_0 ||
                            !kont_metal_encode_ext_fused_multi_proj_off(rt, enc, x_ab, 2u, ws4 + 2, wo4 + 2, cs4 + 2, dts4 + 2, sos4 + 2, ns4 + 2, B, H))) {
                    encode_hybrid_gemm(e, x_ab, sl->w_a, sl->off_a, ext->buf_ssm_a, sl->dt_a, sl->scale_off_a, B, n_h, H);
                    encode_hybrid_gemm(e, x_ab, sl->w_b, sl->off_b, ext->buf_ssm_b, sl->dt_b, sl->scale_off_b, B, n_h, H);
                }
            }
        }
        if (lora_mode >= 0) {
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 0, mc->buf_XB, ext->buf_ssm_qkv, B);
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 1, mc->buf_XB, ext->buf_ssm_a,   B);
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 2, mc->buf_XB, ext->buf_ssm_b,   B);
        }

        uint32_t ssm_slot = e->ring_capture ? metal_ssm_slot_for_cache_slot(m, cache_slot) : 0u;
        NSUInteger ring_layer_off = e->ring_capture ? ((NSUInteger)ssm_slot * (NSUInteger)e->ssm_layer_b) : 0u;
        id<MTLBuffer> ssm_state_buf = m->ssm_decoupled_pool ? mc->ssm_slab_buf : mc->slab_buf;
        NSUInteger ssm_layer_off = (NSUInteger)(m->ssm_decoupled_pool ? m->ssm_slot_offsets[cache_slot] : m->layer_slab_offsets[cache_slot]);
        host_ssm_layer_params_t spl = *e->sp;
        spl.has_a_scale = (sl->a_scale != nil) ? 1u : 0u;

        if (m->ssm_conv_kernel == 4u && (D_qkv & 3u) == 0u && e->ring_capture == 0u && e->all_chains_contiguous &&
            ext->pso_ssm_conv1d_d4_par != nil && ext->pso_ssm_conv1d_d4_flush != nil &&
            kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_CONV1D_SSM, (uint16_t)KONT_KDTYPE_ANY,
                e->deterministic_gemm ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST,
                e->max_chain_len, D_qkv, e->deterministic_gemm ? 1u : 0u,
                (e->max_chain_len >= 4u) ? (uint32_t)KONT_KSLOT_M_CONV1D_PAR_0ULP : 0u) == (uint32_t)KONT_KSLOT_M_CONV1D_PAR_0ULP) {
            [enc setComputePipelineState:ext->pso_ssm_conv1d_d4_par];
            [enc setBuffer:ext->buf_ssm_qkv                   offset:0                    atIndex:0];
            [enc setBuffer:sl->conv_w                         offset:(NSUInteger)sl->off_conv_w atIndex:1];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:2];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:3];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:4];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:5];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:6];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:7];
            [enc setBytes:&spl length:sizeof(spl) atIndex:8];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:9];
            [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 255u) / 256u, e->max_chain_len, e->n_chains)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [enc setComputePipelineState:ext->pso_ssm_conv1d_d4_flush];
            [enc setBuffer:ext->buf_ssm_qkv                   offset:0                    atIndex:0];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:1];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:2];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:3];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:4];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:5];
            [enc setBytes:&spl length:sizeof(spl) atIndex:6];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:7];
            [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 255u) / 256u, e->n_chains, 1)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        } else {
            [enc setComputePipelineState:ext->pso_ssm_conv1d_chain];
            [enc setBuffer:ext->buf_ssm_qkv                   offset:0                    atIndex:0];
            [enc setBuffer:sl->conv_w                         offset:(NSUInteger)sl->off_conv_w atIndex:1];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:2];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:3];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:4];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:5];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:6];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:7];
            [enc setBuffer:ext->buf_ssm_conv_spill            offset:0                    atIndex:8];
            [enc setBytes:&spl length:sizeof(spl) atIndex:9];
            [enc setBuffer:e->spec_ring_buf                   offset:ring_layer_off       atIndex:10];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:11];
            [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 63u) / 64u, e->n_chains, 1)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }

        const int use_d128_reg = (d_k == 128u && d_v == 128u &&
                                  ext->pso_ssm_deltanet_chain_d128 != nil &&
                                  ext->pso_ssm_deltanet_chain_d128.maxTotalThreadsPerThreadgroup >= 256u);
        if (m->ssm_state_mode == 2u) {
            spl.state_mode = 2u;
        } else if (m->ssm_state_mode == 1u) {
            spl.state_mode = 1u;
        } else if (use_d128_reg && kont_dag_metal_gdn_state_q8_allowed(&mc->active_dag, e->deterministic_gemm)) {
            spl.state_mode = 2u;
        } else if (use_d128_reg && kont_dag_metal_gdn_state_f16_allowed(&mc->active_dag, e->deterministic_gemm)) {
            spl.state_mode = 1u;
        } else {
            spl.state_mode = 0u;
        }
        const int use_d128_chunk_amx =
            (use_d128_reg && !e->deterministic_gemm && e->ring_capture == 0u && e->all_chains_contiguous &&
             ext->pso_ssm_deltanet_chunk16_d128_amx != nil &&
             ext->pso_ssm_deltanet_chunk16_d128_amx.maxTotalThreadsPerThreadgroup >= 256u &&
             kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_DELTANET_SSM, (uint16_t)KONT_KDTYPE_ANY,
                 (uint8_t)KONT_KREGIME_FAST, e->max_chain_len, d_k, 0u,
                 (e->max_chain_len >= 16u) ? (uint32_t)KONT_KSLOT_M_DELTANET_CHUNK16_AMX : 0u) == (uint32_t)KONT_KSLOT_M_DELTANET_CHUNK16_AMX);
        if (use_d128_chunk_amx) {
            [enc setComputePipelineState:ext->pso_ssm_deltanet_chunk16_d128_amx];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:0];
            [enc setBuffer:ext->buf_ssm_z                     offset:0                    atIndex:1];
            [enc setBuffer:ext->buf_ssm_a                     offset:0                    atIndex:2];
            [enc setBuffer:ext->buf_ssm_b                     offset:0                    atIndex:3];
            [enc setBuffer:sl->a_bias                         offset:(NSUInteger)sl->off_a_bias atIndex:4];
            [enc setBuffer:sl->norm_w                         offset:(NSUInteger)sl->off_norm_w atIndex:5];
            [enc setBuffer:ext->buf_ssm_o                     offset:0                    atIndex:6];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:7];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:8];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:9];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:10];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:11];
            [enc setBytes:&spl length:sizeof(spl) atIndex:12];
            [enc setBuffer:(sl->a_scale ? sl->a_scale : mc->dummy_bias) offset:(sl->a_scale ? (NSUInteger)sl->off_a_scale : 0u) atIndex:13];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:14];
            [enc dispatchThreadgroups:MTLSizeMake(n_h, e->n_chains, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        } else {
            [enc setComputePipelineState:(use_d128_reg ? ext->pso_ssm_deltanet_chain_d128 : ext->pso_ssm_deltanet_chain)];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:0];
            [enc setBuffer:ext->buf_ssm_z                     offset:0                    atIndex:1];
            [enc setBuffer:ext->buf_ssm_a                     offset:0                    atIndex:2];
            [enc setBuffer:ext->buf_ssm_b                     offset:0                    atIndex:3];
            [enc setBuffer:sl->a_bias                         offset:(NSUInteger)sl->off_a_bias atIndex:4];
            [enc setBuffer:sl->norm_w                         offset:(NSUInteger)sl->off_norm_w atIndex:5];
            [enc setBuffer:ext->buf_ssm_o                     offset:0                    atIndex:6];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:7];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:8];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:9];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:10];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:11];
            [enc setBuffer:ext->buf_ssm_S_spill               offset:0                    atIndex:12];
            [enc setBuffer:ext->buf_ssm_raw_o_spill           offset:0                    atIndex:13];
            [enc setBytes:&spl length:sizeof(spl) atIndex:14];
            [enc setBuffer:e->spec_ring_buf                   offset:ring_layer_off       atIndex:15];
            [enc setBuffer:(sl->a_scale ? sl->a_scale : mc->dummy_bias) offset:(sl->a_scale ? (NSUInteger)sl->off_a_scale : 0u) atIndex:16];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:17];
            uint32_t dn_tg = use_d128_reg ? 256u : ((d_v <= 32u) ? 32u : ((d_v <= 64u) ? 64u : ((d_v <= 128u) ? 128u : 256u)));
            [enc dispatchThreadgroups:MTLSizeMake(n_h, e->n_chains, 1)
                threadsPerThreadgroup:MTLSizeMake(dn_tg, 1, 1)];
        }

        if (!e->compute_logits && is_final_exec) return;

        id<MTLBuffer> o_primal = ext->buf_ssm_o, o_wo = ext->buf_ssm_o;
        id<MTLBuffer> buf_rot_qd = kont_metal_looped_buf(mc, 6);
        if (m->hadamard_gdn_v_grouped && buf_rot_qd) {
            id<MTLBuffer> g_out = (lora_mode >= 0) ? ext->buf_ssm_z : nil;
            if (e->use_fwht && m->hadamard_signs_qdim &&
                kont_metal_looped_encode_gdn_v_perm_fwht(mc, enc, ext->buf_ssm_o, g_out, buf_rot_qd,
                                                         B, n_k, n_h, d_v, m->hadamard_block)) {
                o_primal = g_out ? g_out : ext->buf_ssm_o;
                o_wo = buf_rot_qd;
            } else {
                kont_metal_looped_encode_gdn_v_perm(mc, enc, ext->buf_ssm_o, buf_rot_qd, B, n_k, n_h, d_v);
                o_primal = buf_rot_qd;
                if (e->use_fwht && m->hadamard_signs_qdim) {
                    kont_metal_looped_encode_fwht_kind(mc, enc, 1, o_primal, ext->buf_ssm_o, B, D_v, m->hadamard_block, 0u);
                    o_wo = ext->buf_ssm_o;
                } else {
                    o_wo = o_primal;
                }
            }
        } else if (e->use_fwht && m->hadamard_signs_qdim && buf_rot_qd) {
            kont_metal_looped_encode_fwht_kind(mc, enc, 1, ext->buf_ssm_o, buf_rot_qd, B, D_v, m->hadamard_block, 0u);
            o_wo = buf_rot_qd;
        }
        encode_hybrid_gemm(e, o_wo, bl->wo, bl->wo_off, mc->buf_XB2, bl->wo_dt, bl->wo_scale_off, B, H, D_v);
        if (lora_mode >= 0) {
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 3, o_primal, mc->buf_XB2, B);
        }
    } else {
        id<MTLBuffer> buf_q_full = kont_metal_looped_buf(mc, 4);
        id<MTLBuffer> buf_q_gate = kont_metal_looped_buf(mc, 5);
        const int gqa_ptq1_pf = (kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, e->deterministic_gemm) && B >= 2u && bl->wq_dt == KONT_DTYPE_PTQ1_0);
        const int gqa_q2t = (bl->wq_dt == KONT_DTYPE_PTQ1_0 &&
                             (kont_metal_q2t_lookup_off(mc, bl->wq, bl->wq_off, m->has_attn_q_gate ? (2u * q_dim) : q_dim, H, NULL) != nil ||
                              (B == 1u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, e->deterministic_gemm))));
        if (m->has_attn_q_gate && buf_q_full && buf_q_gate) {
            id<MTLBuffer> ws3[3] = { bl->wq, bl->wk, bl->wv };
            uint64_t      wo3[3] = { bl->wq_off, bl->wk_off, bl->wv_off };
            id<MTLBuffer> cs3[3] = { buf_q_full, mc->buf_K, mc->buf_V };
            kont_dtype_t dts3[3] = { bl->wq_dt, bl->wk_dt, bl->wv_dt };
            uint64_t     sos3[3] = { bl->wq_scale_off, bl->wk_scale_off, bl->wv_scale_off };
            uint32_t     ns3[3]  = { 2u * q_dim, KV, KV };
            if (!gqa_ptq1_pf && gqa_q2t &&
                kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, x_att, 3u, ws3, wo3, cs3, dts3, ns3, B, H, e->deterministic_gemm)) {
                /* B=1 Q2T / FastCommodity PTQ1_0 Fused Q_gate+K+V */
            } else if (gqa_ptq1_pf || gqa_q2t || bl->wq_dt == KONT_DTYPE_PTQ1_0 ||
                !kont_metal_encode_ext_fused_multi_proj_off(rt, enc, x_att, 3u, ws3, wo3, cs3, dts3, sos3, ns3, B, H)) {
                int f16_att = gqa_ptq1_pf ? encode_hybrid_f32_to_f16(e, x_att, B, H) : 0;
                encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wq, bl->wq_off, buf_q_full, bl->wq_dt, bl->wq_scale_off, B, 2u * q_dim, H);
                encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wk, bl->wk_off, mc->buf_K,  bl->wk_dt, bl->wk_scale_off, B, KV, H);
                encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wv, bl->wv_off, mc->buf_V,  bl->wv_dt, bl->wv_scale_off, B, KV, H);
            }
            if (lora_mode >= 0) {
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 4, mc->buf_XB, buf_q_full, B);
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 5, mc->buf_XB, mc->buf_K,  B);
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 6, mc->buf_XB, mc->buf_V,  B);
            }
            kont_metal_looped_encode_split_qg(mc, enc, buf_q_full, mc->buf_Q, buf_q_gate, B, m->n_heads, m->head_dim);
        } else {
            id<MTLBuffer> ws3[3] = { bl->wq, bl->wk, bl->wv };
            uint64_t      wo3[3] = { bl->wq_off, bl->wk_off, bl->wv_off };
            id<MTLBuffer> cs3[3] = { mc->buf_Q, mc->buf_K, mc->buf_V };
            kont_dtype_t dts3[3] = { bl->wq_dt, bl->wk_dt, bl->wv_dt };
            uint32_t      ns3[3] = { q_dim, KV, KV };
            if (!gqa_ptq1_pf && gqa_q2t &&
                kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, x_att, 3u, ws3, wo3, cs3, dts3, ns3, B, H, e->deterministic_gemm)) {
                /* B=1 Q2T / FastCommodity PTQ1_0 Fused QKV */
            } else if (!gqa_ptq1_pf && !gqa_q2t && bl->wq_off == 0ULL && bl->wk_off == 0ULL && bl->wv_off == 0ULL &&
                bl->wq_dt != KONT_DTYPE_PTQ1_0 && q_dim == H && B <= 48u && bl->wq_dt == bl->wk_dt && bl->wk_dt == bl->wv_dt &&
                kont_metal_encode_fused_qkv_ex(rt, enc, x_att, bl->wq, bl->wk, bl->wv,
                                               mc->buf_Q, mc->buf_K, mc->buf_V,
                                               bl->wq_dt, bl->wq_scale_off,
                                               bl->wk_dt, bl->wk_scale_off,
                                               bl->wv_dt, bl->wv_scale_off,
                                               B, H, KV)) {
                /* 0-ULP single-pass fused QKV */
            } else {
                int f16_att = gqa_ptq1_pf ? encode_hybrid_f32_to_f16(e, x_att, B, H) : 0;
                encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wq, bl->wq_off, mc->buf_Q, bl->wq_dt, bl->wq_scale_off, B, q_dim, H);
                encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wk, bl->wk_off, mc->buf_K, bl->wk_dt, bl->wk_scale_off, B, KV,    H);
                encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wv, bl->wv_off, mc->buf_V, bl->wv_dt, bl->wv_scale_off, B, KV,    H);
            }
            if (lora_mode >= 0) {
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 4, mc->buf_XB, mc->buf_Q, B);
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 5, mc->buf_XB, mc->buf_K, B);
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 6, mc->buf_XB, mc->buf_V, B);
            }
        }

        if (m->has_qk_norm && bl->q_norm && bl->k_norm) {
            kont_metal_encode_head_rmsnorm_off(rt, enc, mc->buf_Q, bl->q_norm, bl->q_norm_off, B, m->n_heads, m->head_dim, m->rms_eps);
            kont_metal_encode_head_rmsnorm_off(rt, enc, mc->buf_K, bl->k_norm, bl->k_norm_off, B, m->n_kv_heads, m->head_dim, m->rms_eps);
        }

        host_rope_params_t rp = {
            B, q_dim, KV, m->n_heads, m->n_kv_heads, m->head_dim,
            0u, m->tokens_per_block, e->kv_stride_elems, mc->max_blocks_per_seq,
            m->has_qkv_bias, m->rope_neox, m->rope_theta, m->rope_dim
        };
        kont_metal_encode_rope_scatter_at(rt, mc, e->slot, enc, bl, &rp, layer_off, q_dim, e->use_f16_kv, e->use_q8_kv);

        if (!e->compute_logits && is_final_exec) return;

        kont_metal_encode_gqa_attention_at(rt, mc, e->slot, enc, &rp, layer_off,
                                           e->use_f16_kv, e->use_q8_kv, e->use_lineage_gqa, e->lin_plan);

        id<MTLBuffer> o_in = mc->buf_XB;
        id<MTLBuffer> buf_rot_qd = kont_metal_looped_buf(mc, 6);
        if (m->has_attn_q_gate && buf_q_gate && e->use_fwht && m->hadamard_signs_qdim && buf_rot_qd &&
            kont_metal_looped_encode_sigmoid_gate_fwht(mc, enc, mc->buf_XB, buf_q_gate, buf_rot_qd,
                                                       B, q_dim, m->hadamard_block, (lora_mode >= 0) ? 1u : 0u)) {
            o_in = buf_rot_qd;
        } else {
            if (m->has_attn_q_gate && buf_q_gate) {
                kont_metal_looped_encode_sigmoid_gate(mc, enc, mc->buf_XB, buf_q_gate, B * q_dim);
            }
            if (e->use_fwht && m->hadamard_signs_qdim && buf_rot_qd) {
                kont_metal_looped_encode_fwht_kind(mc, enc, 1, mc->buf_XB, buf_rot_qd, B, q_dim, m->hadamard_block, 0u);
                o_in = buf_rot_qd;
            }
        }
        encode_hybrid_gemm(e, o_in, bl->wo, bl->wo_off, mc->buf_XB2, bl->wo_dt, bl->wo_scale_off, B, H, q_dim);
        if (lora_mode >= 0) {
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 7, mc->buf_XB, mc->buf_XB2, B);
        }
    }

    id<MTLBuffer> x_ffn = mc->buf_XB;
    if (e->use_fused_rms_fwht &&
        kont_metal_looped_encode_residual_rmsnorm_fwht_off(mc, enc, mc->buf_X, mc->buf_XB2, bl->rms_ffn, bl->rms_ffn_off,
                                                           mc->buf_XB, e->buf_x_rot, B, H, m->rms_eps, m->hadamard_block)) {
        x_ffn = e->buf_x_rot;
    } else {
        kont_metal_encode_residual_rmsnorm_enc(rt, enc, mc->buf_X, mc->buf_XB2, bl->rms_ffn, bl->rms_ffn_off, mc->buf_XB, B, H, m->rms_eps);
        if (e->use_fwht && e->buf_x_rot) {
            kont_metal_looped_encode_fwht(mc, enc, mc->buf_XB, e->buf_x_rot, B, H, m->hadamard_block, 0u);
            x_ffn = e->buf_x_rot;
        }
    }

    if (m->n_routed_experts > 0u && mc->mla_moe_ext) {
        if (e->use_fwht && e->buf_x_rot) {
            kont_metal_looped_encode_copy(mc, enc, e->buf_x_rot, mc->buf_XB, B * H);
        }
        kont_metal_encode_moe_ffn_layer_fused_rms(rt, mc, enc, phys_l, B, next_rms_or_nil, next_rms_off);
    } else {
        int has_up_lora = (lora_mode >= 0) ? kont_metal_looped_has_mlp_up_lora(mc, lora_mode, lora_idx) : 0;
        const int ffn_ptq1_pf = (kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, e->deterministic_gemm) && B >= 2u && bl->w_gate_dt == KONT_DTYPE_PTQ1_0);
        const int ffn_q2t = (bl->w_gate_dt == KONT_DTYPE_PTQ1_0 && bl->w_up_dt == KONT_DTYPE_PTQ1_0 &&
                             (kont_metal_q2t_lookup_off(mc, bl->w_gate, bl->w_gate_off, F, H, NULL) != nil ||
                              kont_dag_metal_fast_b1_allowed(&mc->active_dag, e->deterministic_gemm) ||
                              kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, e->deterministic_gemm)));
        if (!has_up_lora && (!ffn_ptq1_pf || (B <= 8u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, e->deterministic_gemm)) || (B >= 25u && B <= 256u)) && ffn_q2t &&
            kont_metal_q2t_encode_fused_swiglu_off(rt, mc, enc, x_ffn, bl->w_gate, bl->w_gate_off,
                                                   bl->w_up, bl->w_up_off, mc->buf_HB, B, F, H, e->deterministic_gemm)) {
            /* 0-ULP Q2T Fused Gate+Up+SwiGLU */
        } else if (!has_up_lora && !ffn_ptq1_pf && !ffn_q2t && bl->w_gate_off == 0ULL && bl->w_up_off == 0ULL &&
            bl->w_gate_dt != KONT_DTYPE_PTQ1_0 && bl->w_gate_dt == bl->w_up_dt &&
            kont_metal_encode_fused_gate_up_swiglu_ex(rt, enc, x_ffn, bl->w_gate, bl->w_up,
                                                      mc->buf_HB,
                                                      bl->w_gate_dt, bl->w_gate_scale_off,
                                                      bl->w_up_dt,   bl->w_up_scale_off,
                                                      B, F, H)) {
            /* P3 & ADR-0035 0-ULP Fused Gate+Up+SwiGLU */
        } else {
            int f16_ffn = ffn_ptq1_pf ? encode_hybrid_f32_to_f16(e, x_ffn, B, H) : 0;
            encode_hybrid_gemm_f16a(e, x_ffn, f16_ffn, bl->w_gate, bl->w_gate_off, mc->buf_HB,  bl->w_gate_dt, bl->w_gate_scale_off, B, F, H);
            encode_hybrid_gemm_f16a(e, x_ffn, f16_ffn, bl->w_up,   bl->w_up_off,   mc->buf_HB2, bl->w_up_dt,   bl->w_up_scale_off,   B, F, H);
            if (has_up_lora) {
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 8, mc->buf_XB, mc->buf_HB2, B);
            }
            kont_metal_encode_elemwise_buf2(enc, rt->pso_swiglu, mc->buf_HB, mc->buf_HB2, B * F);
        }
        id<MTLBuffer> d_in = mc->buf_HB;
        id<MTLBuffer> buf_rot_ffn = kont_metal_looped_buf(mc, 7);
        if (e->use_fwht && m->hadamard_signs_ffn && buf_rot_ffn) {
            kont_metal_looped_encode_fwht_kind(mc, enc, 2, mc->buf_HB, buf_rot_ffn, B, F, m->hadamard_block, 0u);
            d_in = buf_rot_ffn;
        }
        encode_hybrid_gemm(e, d_in, bl->w_down, bl->w_down_off, mc->buf_XB2, bl->w_down_dt, bl->w_down_scale_off, B, H, F);
        if (lora_mode >= 0) {
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 9, mc->buf_HB, mc->buf_XB2, B);
        }
        if (next_rms_or_nil) {
            id<MTLBuffer> out_unrot = (is_final_exec && e->compute_logits) ? e->buf_x_rot : mc->buf_XB;
            id<MTLBuffer> out_rot   = (is_final_exec && e->compute_logits) ? mc->buf_XB   : e->buf_x_rot;
            if (!e->use_fused_rms_fwht ||
                !kont_metal_looped_encode_residual_rmsnorm_fwht_off(mc, enc, mc->buf_X, mc->buf_XB2, next_rms_or_nil, next_rms_off,
                                                                    out_unrot, out_rot, B, H, m->rms_eps, m->hadamard_block)) {
                kont_metal_encode_residual_rmsnorm_enc(rt, enc, mc->buf_X, mc->buf_XB2, next_rms_or_nil, next_rms_off, mc->buf_XB, B, H, m->rms_eps);
            }
        } else {
            kont_metal_encode_elemwise_buf2(enc, rt->pso_residual_add, mc->buf_X, mc->buf_XB2, B * H);
        }
    }
}

typedef struct {
    const metal_hybrid_layer_env_t *env;
    const kont_plan_program_t      *plan_bc;
    kont_slice_plan_t               sp;
    uint32_t last_ran_layer;
    int      ran_any;
} metal_hybrid_vm_ctx_t;

static int32_t metal_hybrid_vm_exec_op(void *vptr, uint32_t l, const kont_plan_op_t *op, int32_t gop, int32_t is_last_layer) {
    (void)is_last_layer;
    metal_hybrid_vm_ctx_t *hc = (metal_hybrid_vm_ctx_t *)vptr;
    const kont_metal_ctx_t *mc = hc->env->mc;
    const kont_model_t *m = mc->model;
    const int is_ssm = (m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
    if (op && hc->plan_bc && hc->plan_bc->unrolled_layers) {
        if (op->opcode == (uint16_t)KONT_PLAN_OP_SSM_DELTANET && !is_ssm) return KONT_PLAN_VM_ERR;
        if ((op->opcode == (uint16_t)KONT_PLAN_OP_QKV_PROJ || op->opcode == (uint16_t)KONT_PLAN_OP_GQA_ATTN) && is_ssm) return KONT_PLAN_VM_ERR;
    }
    if ((gop == KONT_GRAPH_OP_SSM_DELTANET || gop == KONT_GRAPH_OP_QKV_PROJ ||
         gop == KONT_GRAPH_OP_GQA_ATTN) && (!hc->ran_any || hc->last_ran_layer != l)) {
        hc->ran_any = 1; hc->last_ran_layer = l;
        id<MTLBuffer> next_rms = (l + 1u < hc->sp.le) ? mc->layers[l + 1u].rms_att : ((hc->sp.exit_logits && hc->env->compute_logits) ? mc->rms_final : nil);
        uint64_t next_off = (l + 1u < hc->sp.le) ? mc->layers[l + 1u].rms_att_off : ((hc->sp.exit_logits && hc->env->compute_logits) ? mc->rms_final_off : 0ULL);
        encode_hybrid_layer_metal(hc->env, l, l, -1, 0u, -1, (l > hc->sp.ls), next_rms, next_off, (l + 1u == m->n_layers));
    }
    return KONT_PLAN_VM_CONT;
}

int kont_metal_encode_hybrid_ssm_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                        kont_batch_ctx_t *bc, const kont_plan_program_t *plan_bc,
                                        kont_metal_cmd_slot_t *slot, uint32_t slot_id,
                                        id<MTLComputeCommandEncoder> enc, uint32_t B,
                                        int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_hybrid_ssm_ext_t *ext = (kont_metal_hybrid_ssm_ext_t *)mc->hybrid_ssm_ext;
    const kont_model_t *m = mc->model;
    if (!ext || !m || !m->layer_kinds || !m->layer_slab_offsets) return 0;
    if (m->ssm_state_mode > 0u && deterministic_gemm != 0) return 0; /* Audit0ULP custody guard */
    if (m->ssm_decoupled_pool) {
        if (!mc->arena->ssm_pool || !m->ssm_slot_offsets || !slot->buf_ssm_slots) return 0;
        int32_t *ssm_slots = (int32_t *)slot->buf_ssm_slots.contents;
        for (uint32_t b = 0u; b < B; ++b) {
            int32_t sid = bc->seqs[b]->ssm_slot_id;
            if (sid < 0) return 0;
            ssm_slots[b] = sid;
        }
        if (!kont_metal_ssm_pool_sync(rt->device, mc, ssm_slots, B)) return 0;
    }
    if (m->loop_adapter && mc->looped_ext) kont_metal_looped_sync_epoch(mc, m);
    if (m->weight_mem_mode != 1u && m->weight_mem_mode != 3u) kont_metal_q2t_ensure_repacked(rt, mc);
    uint32_t *chain_offsets = (uint32_t *)ext->buf_chain_offsets[slot_id].contents;
    uint32_t *chain_rows    = (uint32_t *)ext->buf_chain_rows[slot_id].contents;
    uint32_t  n_chains      = kont_hybrid_build_causal_chains(bc, chain_offsets, chain_rows);
    if (n_chains == 0u) return 0;
    const uint32_t *pos_host = (const uint32_t *)slot->buf_positions.contents;
    uint32_t max_chain_len = 0u; int all_chains_contiguous = 1;
    for (uint32_t g = 0u; g < n_chains; ++g) {
        uint32_t cs = chain_offsets[g], ce = chain_offsets[g + 1u];
        if (ce - cs > max_chain_len) max_chain_len = ce - cs;
        for (uint32_t k = cs + 1u; k < ce; ++k)
            if (pos_host[chain_rows[k]] != pos_host[chain_rows[k - 1u]] + 1u) { all_chains_contiguous = 0; break; }
    }
    const uint32_t H = m->hidden_dim, KV = m->kv_dim, n_h = m->ssm_n_heads, n_k = kont_model_ssm_n_k_heads(m);
    const uint32_t d_k = m->ssm_head_k_dim, d_v = m->ssm_head_v_dim, d_c = m->ssm_conv_kernel;
    const uint32_t D_k = n_k * d_k, D_v = n_h * d_v, D_qkv = 2u * D_k + D_v;
    const uint32_t conv_elems = (d_c - 1u) * D_qkv, state_elems = n_h * d_k * d_v, kv_dt = kont_model_kv_dtype(m);
    const int use_q8_kv = (kv_dt == (uint32_t)KONT_DTYPE_Q8_0), use_f16_kv = (kv_dt == (uint32_t)KONT_DTYPE_F16);
    const uint32_t kv_stride_elems = use_q8_kv ? mc->arena->bytes_per_block
        : (mc->arena->bytes_per_block / (uint32_t)(use_f16_kv ? sizeof(uint16_t) : sizeof(float)));
    const uint32_t ssm_stride_bytes = m->ssm_decoupled_pool ? mc->arena->ssm_pool->bytes_per_block : mc->arena->bytes_per_block;
    const uint32_t ssm_stride_f32 = ssm_stride_bytes / (uint32_t)sizeof(float);
    const size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m), ring_row_b = (size_t)m->ssm_n_layers * ssm_layer_b;
    const uint32_t ring_row_f32 = (uint32_t)(ring_row_b / sizeof(float));
    uint32_t ring_capture = 0u; id<MTLBuffer> spec_ring_buf = mc->dummy_bias;
    if (bc->spec_ssm_capture && bc->spec_ssm_ring && ring_row_b > 0u &&
        ((size_t)B * ring_row_b <= bc->spec_ssm_ring_cap_bytes)) {
        if (ext->cached_spec_ring_ptr != bc->spec_ssm_ring ||
            ext->cached_spec_ring_bytes != bc->spec_ssm_ring_cap_bytes || !ext->buf_spec_ring) {
            ext->buf_spec_ring = [rt->device newBufferWithBytesNoCopy:bc->spec_ssm_ring length:bc->spec_ssm_ring_cap_bytes
                                                             options:MTLResourceStorageModeShared deallocator:nil];
            if (!ext->buf_spec_ring) return 0;
            ext->cached_spec_ring_ptr = bc->spec_ssm_ring; ext->cached_spec_ring_bytes = bc->spec_ssm_ring_cap_bytes;
        }
        spec_ring_buf = ext->buf_spec_ring; ring_capture = 1u;
    }

    host_ssm_layer_params_t sp = {
        B, n_chains, n_h, d_k, d_v, d_c, D_k, D_v, D_qkv, m->tokens_per_block, mc->max_blocks_per_seq,
        ssm_stride_f32, conv_elems, state_elems, m->rms_eps, ring_capture, ring_row_f32, n_k,
        m->ssm_q_scale_inv_sqrt, 0u, 0u, (uint32_t)m->ssm_decoupled_pool
    };
    const uint32_t n_gqa_layers = m->attn_n_layers, kv_mul_check = (m->n_kv_heads > 0u) ? (m->n_heads / m->n_kv_heads) : 0u;
    const int allow_hybrid_lineage = ((mc->active_dag.flags & KONT_DAG_METAL_HYBRID_LINEAGE) != 0u);
    kont_lineage_plan_t lin_plan; memset(&lin_plan, 0, sizeof(lin_plan));
    const int use_lineage_gqa =
        (allow_hybrid_lineage && n_gqa_layers > 0u && (use_f16_kv || use_q8_kv) && m->tokens_per_block == 16u &&
         kv_mul_check > 0u && kv_mul_check <= 8u && (m->head_dim == 128u || m->head_dim == 64u) &&
         (B >= 4u || (m->head_dim == 128u && B >= 3u)) && slot->buf_lineage_rows && slot->buf_row_shared_blks &&
         kont_metal_build_lineage_plan(bc, m->tokens_per_block, m->head_dim,
                                       (uint32_t *)slot->buf_lineage_rows.contents,
                                       (uint32_t *)slot->buf_row_shared_blks.contents, &lin_plan) &&
         ((m->head_dim == 128u && B >= 4u) || B >= 5u || lin_plan.total_slabs_saved >= 48u));
    if (use_lineage_gqa) {
        uint64_t per_layer_kv_bytes = (uint64_t)m->tokens_per_block * (uint64_t)kont_kv_slot_bytes(KV, kv_dt);
        mc->lineage_gqa_batches += 1ULL;
        mc->lineage_shared_slabs_saved += lin_plan.total_slabs_saved * (uint64_t)n_gqa_layers;
        mc->lineage_kv_bytes_saved += lin_plan.total_slabs_saved * (uint64_t)n_gqa_layers * per_layer_kv_bytes;
    }

    const int use_fwht = (m->hadamard_block > 0u && m->hadamard_signs != NULL && mc->looped_ext != NULL);
    id<MTLBuffer> buf_x_rot = use_fwht ? kont_metal_looped_buf(mc, 3) : nil;
    const int use_fused_rms_fwht = (use_fwht && buf_x_rot != nil && m->n_routed_experts == 0u &&
                                    m->hadamard_block <= 1024u &&
                                    (m->hadamard_block & (m->hadamard_block - 1u)) == 0u &&
                                    (H % m->hadamard_block) == 0u);
    const metal_hybrid_layer_env_t env = {
        rt, mc, ext, slot, enc, slot_id, B, compute_logits, n_chains,
        kv_stride_elems, use_q8_kv, use_f16_kv, use_lineage_gqa, &lin_plan,
        &sp, spec_ring_buf, ring_capture, ssm_layer_b, use_fwht, use_fused_rms_fwht,
        deterministic_gemm, buf_x_rot, max_chain_len, all_chains_contiguous
    };

    if (!m->loop_adapter || !mc->looped_ext) {
        const kont_slice_plan_t slp = kont_resolve_slice_plan(bc, m->n_layers);
        metal_hybrid_vm_ctx_t hvm = { &env, plan_bc, slp, 0u, 0 };
        kont_plan_vm_stats_t vm_stats;
        int32_t fb_ops[KONT_MODEL_SPEC_MAX_LAYER_OPS];
        for (uint32_t oi = 0u; oi < mc->spec.layer_op_count; ++oi) fb_ops[oi] = (int32_t)mc->spec.layer_ops[oi];
        if (!kont_plan_vm_exec_range(plan_bc, fb_ops, mc->spec.layer_op_count,
                                     slp.ls, slp.le, m->n_layers, deterministic_gemm ? 1u : 0u,
                                     metal_hybrid_vm_exec_op, &hvm, &vm_stats)) return 0;
        mc->spec_op_dispatches += vm_stats.ops_dispatched;
        if (bc) bc->spec_op_dispatches += vm_stats.ops_dispatched;
    } else {
        const struct kont_looped_adapter *ad = m->loop_adapter;
        const uint32_t T = ad->active_passes;
        const uint32_t n_coda = m->n_layers - ad->core_end;
        const uint32_t bh_len = B * H;
        const uint8_t lstage = bc->looped_stage_mode;
        id<MTLBuffer> buf_anchor = kont_metal_looped_buf(mc, 0);
        id<MTLBuffer> buf_m_prev = kont_metal_looped_buf(mc, 1);
        id<MTLBuffer> buf_s_ref  = kont_metal_looped_buf(mc, 2);

        if (lstage != 2u) {
            for (uint32_t l = 0u; l < ad->core_start; ++l) {
                id<MTLBuffer> next_rms = (l + 1u < ad->core_start) ? mc->layers[l + 1u].rms_att : nil;
                uint64_t next_off = (l + 1u < ad->core_start) ? mc->layers[l + 1u].rms_att_off : 0ULL;
                encode_hybrid_layer_metal(&env, l, l, -1, 0u, -1, (l > 0u), next_rms, next_off, 0);
            }
            if (T > 1u || lstage == 1u || lstage == 3u) kont_metal_looped_encode_copy(mc, enc, mc->buf_X, buf_anchor, bh_len);
            for (uint32_t j = 0u; j < ad->n_core; ++j) {
                int is_fin = (lstage != 3u && T == 1u && n_coda == 0u && j + 1u == ad->n_core);
                id<MTLBuffer> next_rms = (j + 1u < ad->n_core) ? mc->layers[ad->core_start + j + 1u].rms_att : nil;
                uint64_t next_off = (j + 1u < ad->n_core) ? mc->layers[ad->core_start + j + 1u].rms_att_off : 0ULL;
                encode_hybrid_layer_metal(&env, ad->core_start + j, ad->core_start + j, -1, 0u, -1, (j > 0u), next_rms, next_off, is_fin);
            }
            if (T > 1u || lstage == 1u || lstage == 3u) kont_metal_looped_encode_copy(mc, enc, mc->buf_X, buf_m_prev, bh_len);
            if (lstage == 3u) return 1;
        } else {
            bc->looped_prelude_skips += 1ULL;
        }

        if (T > 1u) {
            if (ad->loop_cd_omega != 0.0f && ad->loop_cd_ref_first) {
                kont_metal_looped_encode_copy(mc, enc, buf_m_prev, buf_s_ref, bh_len);
            }
            for (uint32_t p = 1u; p < T; ++p) {
                uint32_t p_idx = p - 1u;
                if (ad->loop_cd_omega != 0.0f && !ad->loop_cd_ref_first && p == T - 1u) {
                    kont_metal_looped_encode_copy(mc, enc, buf_m_prev, buf_s_ref, bh_len);
                }
                kont_metal_looped_encode_workspace_entry(mc, enc, p_idx, B, H);
                for (uint32_t j = 0u; j < ad->n_core; ++j) {
                    kont_metal_looped_encode_cross_mixer(mc, enc, j, p_idx, B, H);
                    uint32_t cslot = ad->core_start + p * ad->n_core + j;
                    int is_fin = (n_coda == 0u && p + 1u == T && j + 1u == ad->n_core);
                    encode_hybrid_layer_metal(&env, ad->core_start + j, cslot, 0, j, (int32_t)p_idx, 0, nil, 0ULL, is_fin);
                }
                kont_metal_looped_encode_copy(mc, enc, mc->buf_X, buf_m_prev, bh_len);
            }
            if (ad->loop_cd_omega != 0.0f) {
                kont_metal_looped_encode_cd_hidden(mc, enc, B, H, ad->loop_cd_omega, ad->loop_cd_rms_match);
            }
        }

        for (uint32_t k = 0u; k < n_coda; ++k) {
            uint32_t cslot = ad->core_start + ad->max_passes * ad->n_core + k;
            int lmode = (T > 1u && k < ad->coda_lora_layers) ? 1 : -1;
            id<MTLBuffer> next_rms = (k + 1u < n_coda) ? mc->layers[ad->core_end + k + 1u].rms_att : nil;
            uint64_t next_off = (k + 1u < n_coda) ? mc->layers[ad->core_end + k + 1u].rms_att_off : 0ULL;
            encode_hybrid_layer_metal(&env, ad->core_end + k, cslot, lmode, k, -1, (k > 0u), next_rms, next_off, (k + 1u == n_coda));
        }

        if (compute_logits) {
            if (!use_fused_rms_fwht ||
                !kont_metal_looped_encode_rmsnorm_fwht_off(mc, enc, mc->buf_X, mc->rms_final, mc->rms_final_off,
                                                           buf_x_rot, mc->buf_XB, B, H, m->rms_eps, m->hadamard_block)) {
                kont_metal_encode_rmsnorm_enc(rt, enc, mc->buf_X, mc->rms_final, mc->rms_final_off, mc->buf_XB, B, H, m->rms_eps);
            }
        }
    }

    if (compute_logits && use_fwht && !use_fused_rms_fwht) {
        kont_metal_looped_encode_fwht(mc, enc, mc->buf_XB, mc->buf_XB, B, H, m->hadamard_block, 0u);
    }

    return 1;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
