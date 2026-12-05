/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lifecycle, PSO compilation, weight upload, and PTQ1 visitor for Metal Hybrid
 * Gated-DeltaNet SSM (`metal_hybrid_ssm_lifecycle.m`, Stage XIII-1).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_hybrid_ssm_internal.h"
#include "shaders_hybrid_ssm.gen.h"
#include "shaders_hybrid_ssm_27b.gen.h"
#include "shaders_spec_tree.gen.h"

uint64_t kont_metal_hybrid_ssm_shader_digest(void) {
    return kKontinuumAstDigestHybridSsm;
}

uint64_t kont_metal_hybrid_ssm_27b_shader_digest(void) {
    return kKontinuumAstDigestHybridSsm27b;
}

uint64_t kont_metal_spec_tree_shader_digest(void) {
    return kKontinuumAstDigestSpecTree;
}

#include <stdio.h>
#include <stdlib.h>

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
        kKontinuumMslHybridSsm27bPart,
        kKontinuumMslSpecTreePart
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
    ext->pso_ssm_conv1d_tree         = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_conv1d_tree_depth_0ulp");
    ext->pso_ssm_deltanet_tree       = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_deltanet_tree_depth_0ulp");
    ext->pso_gqa_rope_tree_kv        = kont_metal_compile_pso(dev, lib, @"kont_msl_gqa_rope_tree_kv_0ulp");
    ext->pso_gqa_tree_attend         = kont_metal_compile_pso(dev, lib, @"kont_msl_gqa_tree_attend_0ulp");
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
        ext->buf_chain_offsets[s] = [dev newBufferWithLength:((size_t)mc->max_batch * 2u + 1u) * sizeof(uint32_t)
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
    ext->buf_spec_tree_kv = nil; ext->cached_spec_tree_kv_ptr = NULL; ext->cached_spec_tree_kv_bytes = 0u;
    free(ext);
}

void kont_metal_hybrid_ssm_detach_spec_ring(void *ext_ptr, void **ptr_out, size_t *cap_out) {
    kont_metal_hybrid_ssm_ext_t *ext = (kont_metal_hybrid_ssm_ext_t *)ext_ptr;
    if (!ext) { if (ptr_out) *ptr_out = NULL; if (cap_out) *cap_out = 0u; return; }
    if (ptr_out) *ptr_out = ext->cached_spec_ring_ptr;
    if (cap_out) *cap_out = ext->cached_spec_ring_bytes;
    ext->buf_spec_ring = nil; ext->cached_spec_ring_ptr = NULL; ext->cached_spec_ring_bytes = 0u;
    ext->buf_spec_tree_kv = nil; ext->cached_spec_tree_kv_ptr = NULL; ext->cached_spec_tree_kv_bytes = 0u;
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

#endif /* KONT_ENABLE_METAL && __APPLE__ */
