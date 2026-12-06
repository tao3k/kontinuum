/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal MLA/DSA + Grouped AMX Sparse MoE Lifecycle
 * (PSO compilation, weight upload, scratch allocation & teardown).
 * Extracted from `metal_mla_moe.m` to stay well below the 1,000-line ceiling.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_mla_moe_internal.h"
#include "kont_lazy_expert_overclock.h"
#include "shaders_dequant_traits.gen.h"
#include "shaders_mla_moe.gen.h"
#include "shaders_moe_router.gen.h"
#include "shaders_mla_amx.gen.h"
#include "shaders_moe_fused.gen.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

extern uint64_t kont_metal_qwen4_moe_active_digest(void);

uint64_t kont_metal_mla_moe_shader_digest(const char *family_name) {
    if (!family_name) return 0ULL;
    if (strcmp(family_name, "mla_moe") == 0)    return kKontinuumAstDigestMlaMoe;
    if (strcmp(family_name, "moe_router") == 0) return kKontinuumAstDigestMoeRouter;
    if (strcmp(family_name, "mla_amx") == 0)    return kKontinuumAstDigestMlaAmx;
    if (strcmp(family_name, "moe_fused") == 0)  return kKontinuumAstDigestMoeFused;
    if (strcmp(family_name, "qwen4_moe") == 0)  return kont_metal_qwen4_moe_active_digest();
    return 0ULL;
}

/* Phase 23: Verify hardware zero-copy Apple Silicon unified-memory `MTLBuffer` wrapping
 * (`newBufferWithBytesNoCopy:`) on a 16 KiB page-aligned Tier-1 contiguous hot-expert slab. */
int32_t kont_metal_verify_nocopy_ptr(void *ptr, uint64_t aligned_len) {
    if (!ptr || aligned_len == 0ULL) return 0;
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) return 0;
        id<MTLBuffer> buf = [dev newBufferWithBytesNoCopy:ptr
                                                   length:(NSUInteger)aligned_len
                                                  options:MTLResourceStorageModeShared
                                              deallocator:nil];
        return (buf != nil && buf.contents == ptr) ? 1 : 0;
    }
}

static id<MTLBuffer> mla_upload_wt_or_f32(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                          const kont_weight_tensor_t *wt,
                                          const float *f32_ptr,
                                          uint32_t rows, uint32_t cols,
                                          uint32_t *dt_out, uint64_t *q4_off_out,
                                          uint64_t *buf_off_out,
                                          uint64_t *zc_bytes_acc, uint64_t *cp_bytes_acc) {
    if (buf_off_out) *buf_off_out = 0ULL;
    size_t nbytes = 0u;
    id<MTLBuffer> buf = nil;
    if (wt && wt->data && wt->byte_len > 0u) {
        *dt_out = (uint32_t)wt->dtype;
        nbytes  = wt->byte_len;
        if (wt->dtype == KONT_DTYPE_FP8_E4M3 && wt->scale_inv &&
            wt->scale_block_r > 0u && wt->scale_block_c > 0u) {
            buf = kont_metal_pack_fp8_block_scaled(dev, wt, q4_off_out);
            if (cp_bytes_acc && buf) *cp_bytes_acc += (uint64_t)nbytes;
            return buf;
        }
        *q4_off_out = (wt->dtype == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(rows, cols) : 0ULL;
        buf = kont_metal_wrap_mmap_or_copy(dev, mc, wt->data, wt->byte_len, buf_off_out);
    } else {
        *dt_out     = (uint32_t)KONT_DTYPE_F32;
        *q4_off_out = 0ULL;
        nbytes      = (size_t)rows * cols * sizeof(float);
        buf = kont_metal_wrap_mmap_or_copy(dev, mc, f32_ptr, nbytes, buf_off_out);
    }
    const void *src_ptr = (wt && wt->data && wt->byte_len > 0u) ? wt->data : (const void *)f32_ptr;
    if (buf && nbytes > 0u) {
        const int is_zc = kont_metal_is_zero_copy_mmap_buf(mc, buf, src_ptr);
        if (is_zc) {
            if (zc_bytes_acc) *zc_bytes_acc += (uint64_t)nbytes;
        } else {
            if (cp_bytes_acc) *cp_bytes_acc += (uint64_t)nbytes;
        }
    }
    return buf;
}

static id<MTLBuffer> mla_alloc_shared(id<MTLDevice> dev, size_t nbytes, int *ok) {
    id<MTLBuffer> b = [dev newBufferWithLength:nbytes options:MTLResourceStorageModeShared];
    if (!b && ok) *ok = 0;
    return b;
}

int compile_mla_moe_psos(id<MTLDevice> dev, kont_metal_mla_moe_ext_t *ext) {
    NSError *err = nil;
    NSString *src = [@[
        @"#include <metal_stdlib>\nusing namespace metal;\n",
        kKontinuumMslDequantTraitsPart, kKontinuumMslMlaMoePart,
        kKontinuumMslMoeRouterPart, kKontinuumMslMlaAmxPart, kKontinuumMslMoeFusedPart
    ] componentsJoinedByString:@""];
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
    id<MTLLibrary> lib = [dev newLibraryWithSource:src options:opts error:&err];
    if (!lib) {
        fprintf(stderr, "kontinuum_metal(mla_moe): MSL compile error: %s\n",
                err ? [[err localizedDescription] UTF8String] : "unknown");
        return 0;
    }
    id<MTLComputePipelineState> __strong *scalar_slots[12] = {
        &ext->pso_dense_f32_1sg_8x16, &ext->pso_dense_f32_32x64,
        &ext->pso_dense_q4_f32_1sg_8x16, &ext->pso_dense_q4_f32_32x64,
        &ext->pso_mla_q_rope_inplace, &ext->pso_mla_norm_rope_scatter,
        &ext->pso_mla_absorbed_attn_split8, &ext->pso_moe_router_select_topk,
        &ext->pso_moe_build_group_plan, &ext->pso_moe_canonical_reduce,
        &ext->pso_moe_canonical_reduce_rmsnorm, &ext->pso_moe_canonical_reduce_store
    };
    static NSString *const scalar_names[12] = {
        @"kont_msl_mla_dense_f32_1sg_8x16", @"kont_msl_mla_dense_f32_32x64",
        @"kont_msl_mla_dense_q4_f32_1sg_8x16", @"kont_msl_mla_dense_q4_f32_32x64",
        @"kont_msl_mla_q_rope_inplace_0ulp", @"kont_msl_mla_norm_rope_scatter_0ulp",
        @"kont_msl_mla_absorbed_attn_split8_0ulp", @"kont_msl_moe_router_select_topk_0ulp",
        @"kont_msl_moe_build_group_plan", @"kont_msl_moe_canonical_reduce_0ulp",
        @"kont_msl_moe_canonical_reduce_rmsnorm_0ulp", @"kont_msl_moe_canonical_reduce_store_0ulp"
    };
    int ok = 1;
    for (int i = 0; i < 12; ++i) {
        *scalar_slots[i] = kont_metal_compile_pso(dev, lib, scalar_names[i]);
        if (!*scalar_slots[i]) ok = 0;
    }

    static NSString *const dt_names[10] = {
        @"f32", @"f16", @"q4_0", @"bf16", @"fp8_e4m3", @"q8_0", @"q4_k", @"q6_k", @"mxfp4", @"ptq1_0"
    };
    static NSString *const fmt_names[6] = {
        @"kont_msl_moe_grouped_amx_8x16_%@", @"kont_msl_moe_grouped_fused_swiglu_8x8_%@",
        @"kont_msl_moe_grouped_amx_8x64_%@", @"kont_msl_moe_grouped_gate_up_swiglu_amx_8x64_%@",
        @"kont_msl_mla_batched_wuk_amx_8x32_%@", @"kont_msl_mla_batched_wuv_amx_8x16_%@"
    };
    id<MTLComputePipelineState> __strong *arrs[6] = {
        ext->pso_moe_grouped, ext->pso_moe_grouped_fused, ext->pso_moe_grouped_4sg,
        ext->pso_moe_grouped_fused_gu_4sg, ext->pso_mla_wuk_amx, ext->pso_mla_wuv_amx
    };
    for (int i = 0; i < 10; ++i) {
        for (int k = 0; k < 6; ++k) {
            arrs[k][i] = kont_metal_compile_pso(dev, lib, [NSString stringWithFormat:fmt_names[k], dt_names[i]]);
            if (!arrs[k][i]) ok = 0;
        }
    }
    return ok;
}

int kont_metal_mla_moe_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m) {
    if (!dev || !mc || !m) return 0;
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)calloc(1u, sizeof(*ext));
    if (!ext) return 0;
    ext->n_layers = m->n_layers;
    if (!compile_mla_moe_psos(dev, ext)) {
        kont_metal_mla_moe_destroy(ext);
        return 0;
    }

    ext->layers = (kont_metal_mla_layer_t *)calloc(m->n_layers, sizeof(kont_metal_mla_layer_t));
    if (!ext->layers) {
        kont_metal_mla_moe_destroy(ext);
        return 0;
    }

    const int      is_mla = (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT);
    const uint32_t H      = m->hidden_dim;
    const uint32_t n_h    = m->n_heads;
    const uint32_t r_kv   = m->mla_kv_lora_rank;
    const uint32_t d_np   = m->mla_qk_nope_dim;
    const uint32_t d_rp   = m->mla_qk_rope_dim;
    const uint32_t d_v    = m->mla_v_head_dim;
    const uint32_t L      = m->mla_latent_dim;
    const uint32_t q_hd   = d_np + d_rp;
    const uint32_t E      = m->n_routed_experts;
    const uint32_t K      = m->n_experts_per_tok;
    const uint32_t F_exp  = m->moe_ffn_dim;
    const uint32_t F_sh   = m->shared_ffn_dim;
    const uint32_t B      = mc->max_batch;
    const uint32_t max_b  = (mc->max_blocks_per_seq > 0u) ? mc->max_blocks_per_seq : 1u;

    if (E > 0u) {
        ext->buf_zero_bias = [dev newBufferWithLength:(size_t)E * sizeof(float) options:MTLResourceStorageModeShared];
        if (!ext->buf_zero_bias) { kont_metal_mla_moe_destroy(ext); return 0; }
        memset(ext->buf_zero_bias.contents, 0, (size_t)E * sizeof(float));
    }

    uint64_t zc_moe_bytes = 0ULL;
    uint64_t cp_moe_bytes = 0ULL;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        kont_metal_mla_layer_t *ml = &ext->layers[l];
        if (is_mla) {
            ml->w_q     = mla_upload_wt_or_f32(dev, mc, &lw->wt_mla_q,   lw->mla_w_q,   n_h * q_hd, H,    &ml->dt_q,   &ml->q4_off_q,   &ml->off_w_q,   NULL, NULL);
            ml->w_dkv   = mla_upload_wt_or_f32(dev, mc, &lw->wt_mla_dkv, lw->mla_w_dkv, r_kv,       H,    &ml->dt_dkv, &ml->q4_off_dkv, &ml->off_w_dkv, NULL, NULL);
            ml->kv_norm = kont_metal_wrap_mmap_or_copy(dev, mc, lw->mla_kv_norm, (size_t)r_kv * sizeof(float), &ml->off_kv_norm);
            ml->w_kr    = mla_upload_wt_or_f32(dev, mc, &lw->wt_mla_kr,  lw->mla_w_kr,  d_rp,       H,    &ml->dt_kr,  &ml->q4_off_kr,  &ml->off_w_kr,  NULL, NULL);
            ml->w_uk    = mla_upload_wt_or_f32(dev, mc, &lw->wt_mla_uk,  lw->mla_w_uk,  n_h * d_np, r_kv, &ml->dt_uk,  &ml->q4_off_uk,  &ml->off_w_uk,  NULL, NULL);
            ml->w_uv    = mla_upload_wt_or_f32(dev, mc, &lw->wt_mla_uv,  lw->mla_w_uv,  n_h * d_v,  r_kv, &ml->dt_uv,  &ml->q4_off_uv,  &ml->off_w_uv,  NULL, NULL);
            if (!ml->w_q || !ml->w_dkv || !ml->kv_norm || !ml->w_kr || !ml->w_uk || !ml->w_uv) {
                kont_metal_mla_moe_destroy(ext); return 0;
            }
        }
        if (E > 0u) {
            ml->moe_router      = mla_upload_wt_or_f32(dev, mc, &lw->wt_moe_router, lw->moe_router, E,         H,     &ml->dt_router, &ml->q4_off_router, &ml->off_moe_router, NULL, NULL);
            ml->moe_router_bias = lw->moe_router_bias
                                ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->moe_router_bias, (size_t)E * sizeof(float), &ml->off_moe_router_bias)
                                : ext->buf_zero_bias;
            ml->moe_w_gate      = mla_upload_wt_or_f32(dev, mc, &lw->wt_moe_gate, lw->moe_w_gate, E * F_exp, H,     &ml->dt_gate, &ml->q4_off_gate, &ml->off_moe_w_gate, &zc_moe_bytes, &cp_moe_bytes);
            ml->moe_w_up        = mla_upload_wt_or_f32(dev, mc, &lw->wt_moe_up,   lw->moe_w_up,   E * F_exp, H,     &ml->dt_up,   &ml->q4_off_up,   &ml->off_moe_w_up,   &zc_moe_bytes, &cp_moe_bytes);
            ml->moe_w_down      = mla_upload_wt_or_f32(dev, mc, &lw->wt_moe_down, lw->moe_w_down, E * H,     F_exp, &ml->dt_down, &ml->q4_off_down, &ml->off_moe_w_down, &zc_moe_bytes, &cp_moe_bytes);
            if (!ml->moe_router || !ml->moe_router_bias ||
                !ml->moe_w_gate || !ml->moe_w_up || !ml->moe_w_down) {
                kont_metal_mla_moe_destroy(ext); return 0;
            }
            if (F_sh > 0u) {
                ml->moe_sh_gate = mla_upload_wt_or_f32(dev, mc, &lw->wt_moe_sh_gate, lw->moe_sh_gate, F_sh, H,    &ml->dt_sh_gate, &ml->q4_off_sh_gate, &ml->off_moe_sh_gate, NULL, NULL);
                ml->moe_sh_up   = mla_upload_wt_or_f32(dev, mc, &lw->wt_moe_sh_up,   lw->moe_sh_up,   F_sh, H,    &ml->dt_sh_up,   &ml->q4_off_sh_up,   &ml->off_moe_sh_up,   NULL, NULL);
                ml->moe_sh_down = mla_upload_wt_or_f32(dev, mc, &lw->wt_moe_sh_down, lw->moe_sh_down, H,    F_sh, &ml->dt_sh_down, &ml->q4_off_sh_down, &ml->off_moe_sh_down, NULL, NULL);
                if (!ml->moe_sh_gate || !ml->moe_sh_up || !ml->moe_sh_down) {
                    kont_metal_mla_moe_destroy(ext); return 0;
                }
            }
        }
    }
    ext->zero_copy_moe_bytes = zc_moe_bytes;
    ext->copied_moe_bytes    = cp_moe_bytes;
    if (E > 0u) {
        kont_model_lazy_record_gpu_backing((kont_model_t *)m, zc_moe_bytes, cp_moe_bytes);
    }

    int alloc_ok = 1;
    if (is_mla) {
        size_t spill_bytes = (r_kv > 512u) ? ((size_t)B * n_h * 8u * r_kv * sizeof(float)) : 16u;
        ext->buf_mla_q          = mla_alloc_shared(dev, (size_t)B * n_h * q_hd * sizeof(float), &alloc_ok);
        ext->buf_mla_ckv        = mla_alloc_shared(dev, (size_t)B * r_kv * sizeof(float), &alloc_ok);
        ext->buf_mla_kpe        = mla_alloc_shared(dev, (size_t)B * d_rp * sizeof(float), &alloc_ok);
        ext->buf_mla_lat        = mla_alloc_shared(dev, (size_t)B * L * sizeof(float), &alloc_ok);
        ext->buf_mla_qabs       = mla_alloc_shared(dev, (size_t)B * n_h * r_kv * sizeof(float), &alloc_ok);
        ext->buf_mla_olat       = mla_alloc_shared(dev, (size_t)B * n_h * r_kv * sizeof(float), &alloc_ok);
        ext->buf_mla_sg_olat    = mla_alloc_shared(dev, spill_bytes, &alloc_ok);
        ext->buf_mla_blk_scores = mla_alloc_shared(dev, (size_t)B * n_h * max_b * sizeof(float), &alloc_ok);
        ext->buf_mla_blk_sel    = mla_alloc_shared(dev, (size_t)B * n_h * max_b * sizeof(uint8_t), &alloc_ok);
    }
    if (E > 0u) {
        size_t max_slots = (size_t)B * (size_t)K;
        ext->buf_moe_top_idx    = mla_alloc_shared(dev, max_slots * sizeof(uint32_t), &alloc_ok);
        ext->buf_moe_top_w      = mla_alloc_shared(dev, max_slots * sizeof(float), &alloc_ok);
        ext->buf_moe_probs      = mla_alloc_shared(dev, (size_t)B * E * sizeof(float), &alloc_ok);
        ext->buf_moe_sel        = mla_alloc_shared(dev, (size_t)B * E * sizeof(float), &alloc_ok);
        ext->buf_moe_used       = mla_alloc_shared(dev, (size_t)B * E * sizeof(uint8_t), &alloc_ok);
        ext->moe_n_experts      = E;
        ext->moe_counts_stride  = (E + 3u) & ~3u;
        size_t counts_bytes     = (size_t)m->n_layers * (size_t)ext->moe_counts_stride * sizeof(uint32_t);
        ext->buf_moe_counts     = mla_alloc_shared(dev, counts_bytes, &alloc_ok);
        if (ext->buf_moe_counts) memset(ext->buf_moe_counts.contents, 0, counts_bytes);
        ext->buf_moe_cursors    = mla_alloc_shared(dev, (size_t)E * sizeof(uint32_t), &alloc_ok);
        ext->buf_moe_sorted_b   = mla_alloc_shared(dev, max_slots * sizeof(uint32_t), &alloc_ok);
        ext->buf_moe_sorted_k   = mla_alloc_shared(dev, max_slots * sizeof(uint32_t), &alloc_ok);
        ext->buf_moe_tile_descs = mla_alloc_shared(dev, max_slots * 16u, &alloc_ok);
        ext->buf_moe_indirect   = mla_alloc_shared(dev, 80u, &alloc_ok);
        ext->buf_moe_hb_gate    = mla_alloc_shared(dev, max_slots * F_exp * sizeof(float), &alloc_ok);
        ext->buf_moe_hb_up      = mla_alloc_shared(dev, max_slots * F_exp * sizeof(float), &alloc_ok);
        ext->buf_moe_out_bk     = mla_alloc_shared(dev, max_slots * H * sizeof(float), &alloc_ok);
    }
    ext->buf_sh_hb  = mla_alloc_shared(dev, F_sh > 0u ? (size_t)B * F_sh * sizeof(float) : 16u, &alloc_ok);
    ext->buf_sh_hb2 = mla_alloc_shared(dev, F_sh > 0u ? (size_t)B * F_sh * sizeof(float) : 16u, &alloc_ok);
    ext->buf_sh_out = mla_alloc_shared(dev, F_sh > 0u ? (size_t)B * H    * sizeof(float) : 16u, &alloc_ok);
    if (!alloc_ok) { kont_metal_mla_moe_destroy(ext); return 0; }

    mc->mla_moe_ext = ext;
    return 1;
}

void kont_metal_mla_moe_destroy(void *ext_ptr) {
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)ext_ptr;
    if (!ext) return;
    if (ext->layers) {
        for (uint32_t l = 0u; l < ext->n_layers; ++l) {
            ext->layers[l].w_q = nil; ext->layers[l].w_dkv = nil; ext->layers[l].kv_norm = nil;
            ext->layers[l].w_kr = nil; ext->layers[l].w_uk = nil; ext->layers[l].w_uv = nil;
            ext->layers[l].moe_router = nil; ext->layers[l].moe_router_bias = nil;
            ext->layers[l].moe_w_gate = nil; ext->layers[l].moe_w_up = nil; ext->layers[l].moe_w_down = nil;
            ext->layers[l].moe_sh_gate = nil; ext->layers[l].moe_sh_up = nil; ext->layers[l].moe_sh_down = nil;
        }
        free(ext->layers);
    }
    ext->pso_dense_f32_1sg_8x16 = nil;
    ext->pso_dense_f32_32x64 = nil;
    ext->pso_dense_q4_f32_1sg_8x16 = nil;
    ext->pso_dense_q4_f32_32x64 = nil;
    ext->pso_mla_q_rope_inplace = nil;
    ext->pso_mla_norm_rope_scatter = nil;
    ext->pso_mla_absorbed_attn_split8 = nil;
    ext->pso_moe_router_select_topk = nil;
    ext->pso_moe_build_group_plan = nil;
    for (int i = 0; i < 10; ++i) {
        ext->pso_moe_grouped[i] = nil;
        ext->pso_moe_grouped_fused[i] = nil;
        ext->pso_moe_grouped_4sg[i] = nil;
        ext->pso_moe_grouped_fused_gu_4sg[i] = nil;
        ext->pso_mla_wuk_amx[i] = nil;
        ext->pso_mla_wuv_amx[i] = nil;
    }
    ext->pso_moe_canonical_reduce = nil;
    ext->pso_moe_canonical_reduce_rmsnorm = nil;
    ext->pso_moe_canonical_reduce_store = nil;
    ext->buf_mla_q = nil; ext->buf_mla_ckv = nil; ext->buf_mla_kpe = nil;
    ext->buf_mla_lat = nil; ext->buf_mla_qabs = nil; ext->buf_mla_olat = nil;
    ext->buf_mla_sg_olat = nil; ext->buf_mla_blk_scores = nil; ext->buf_mla_blk_sel = nil;
    ext->buf_moe_top_idx = nil; ext->buf_moe_top_w = nil; ext->buf_moe_probs = nil;
    ext->buf_moe_sel = nil; ext->buf_moe_used = nil; ext->buf_moe_counts = nil;
    ext->buf_moe_cursors = nil; ext->buf_moe_sorted_b = nil; ext->buf_moe_sorted_k = nil;
    ext->buf_moe_tile_descs = nil; ext->buf_moe_indirect = nil;
    ext->buf_moe_hb_gate = nil; ext->buf_moe_hb_up = nil; ext->buf_moe_out_bk = nil;
    ext->buf_sh_hb = nil; ext->buf_sh_hb2 = nil; ext->buf_sh_out = nil;
    ext->buf_zero_bias = nil;
    free(ext);
}

void kont_metal_mla_moe_wave_retire(kont_metal_ctx_t *mc, uint64_t retired_epoch,
                                    uint32_t ls, uint32_t le) {
    if (!mc || !mc->model) return;
    kont_model_t *m = (kont_model_t *)mc->model;
    if (!m->lazy_oc) return;
    const kont_metal_mla_moe_ext_t *ext = (const kont_metal_mla_moe_ext_t *)mc->mla_moe_ext;
    const uint32_t *counts = (ext && ext->buf_moe_counts && ext->moe_n_experts > 0u)
                                 ? (const uint32_t *)ext->buf_moe_counts.contents
                                 : NULL;
    kont_model_lazy_gpu_wave_retire(m, retired_epoch, counts,
                                    ext ? ext->n_layers : m->n_layers,
                                    ext ? ext->moe_n_experts : 0u,
                                    ext ? ext->moe_counts_stride : 0u,
                                    ls, le);
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
