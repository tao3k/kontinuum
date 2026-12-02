/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 0-ULP Execution Extension for Orthogonal Frontier
 * Primitives: Split-8 Flash-MLA / DSA Sparse-MLA (`KONT_STATE_MLA_LATENT`) and
 * Zero-Sync GPU-Indirect Token-Grouped AMX Sparse MoE across ALL 8 production
 * weight dtypes (`F32`, `F16`, `Q4_0`, `BF16`, `FP8_E4M3`, `Q8_0`, `Q4_K_M`,
 * `Q6_K`) sharing `shaders_dequant_traits.h`
 * (ADR-0019, ADR-0020 & ADR-0022; Quint #27--#28, #30; Lean Thms 90--99, 104--107).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "shaders_dequant_traits.h"
#include "shaders_mla_moe.h"
#include "shaders_moe_fused.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    uint64_t q4_off_uk;
    uint64_t q4_off_uv;
    uint32_t B;
    uint32_t H;
    uint32_t n_heads;
    uint32_t r_kv;
    uint32_t d_nope;
    uint32_t d_rope;
    uint32_t d_v;
    uint32_t latent_dim;
    uint32_t n_layers;
    uint32_t layer;
    uint32_t tokens_per_block;
    uint32_t max_blocks_per_seq;
    uint32_t block_bytes;
    uint32_t slot_bytes;
    uint32_t kv_dtype;
    uint32_t rope_neox;
    uint32_t sparse_topk_blocks;
    uint32_t dt_uk;
    uint32_t dt_uv;
    uint32_t _pad;
    float    rope_theta;
    float    rms_eps;
} host_mla_params_t;

typedef struct {
    uint32_t B;
    uint32_t H;
    uint32_t E;
    uint32_t K;
    uint32_t F_exp;
    uint32_t F_sh;
    uint32_t norm_topk;
    uint32_t routing_kind;
} host_moe_router_params_t;

typedef struct {
    uint64_t q4_qs_off;
    uint32_t N_per_exp;
    uint32_t K_in;
    uint32_t N_tot;
    uint32_t K_topk;
    uint32_t mode;
    uint32_t _pad;
} host_moe_grouped_gemm_params_t;

typedef struct {
    uint64_t q4_qs_off_gate;
    uint64_t q4_qs_off_up;
    uint32_t N_per_exp;
    uint32_t K_in;
    uint32_t N_tot;
    uint32_t K_topk;
    uint32_t _pad0;
    uint32_t _pad1;
} host_moe_grouped_fused_swiglu_params_t;

typedef struct {
    id<MTLBuffer> w_q;            uint32_t dt_q;       uint64_t q4_off_q;
    id<MTLBuffer> w_dkv;          uint32_t dt_dkv;     uint64_t q4_off_dkv;
    id<MTLBuffer> kv_norm;
    id<MTLBuffer> w_kr;           uint32_t dt_kr;      uint64_t q4_off_kr;
    id<MTLBuffer> w_uk;           uint32_t dt_uk;      uint64_t q4_off_uk;
    id<MTLBuffer> w_uv;           uint32_t dt_uv;      uint64_t q4_off_uv;
    id<MTLBuffer> moe_router;     uint32_t dt_router;  uint64_t q4_off_router;
    id<MTLBuffer> moe_router_bias;
    id<MTLBuffer> moe_w_gate;     uint32_t dt_gate;    uint64_t q4_off_gate;
    id<MTLBuffer> moe_w_up;       uint32_t dt_up;      uint64_t q4_off_up;
    id<MTLBuffer> moe_w_down;     uint32_t dt_down;    uint64_t q4_off_down;
    id<MTLBuffer> moe_sh_gate;    uint32_t dt_sh_gate; uint64_t q4_off_sh_gate;
    id<MTLBuffer> moe_sh_up;      uint32_t dt_sh_up;   uint64_t q4_off_sh_up;
    id<MTLBuffer> moe_sh_down;    uint32_t dt_sh_down; uint64_t q4_off_sh_down;
} kont_metal_mla_layer_t;

/* Canonical 9-dtype slot index for grouped AMX MoE PSO table (Lean Thms 106 & 139). */
static int moe_dtype_slot(uint32_t dt) {
    switch ((kont_dtype_t)dt) {
        case KONT_DTYPE_F32:      return 0;
        case KONT_DTYPE_F16:      return 1;
        case KONT_DTYPE_Q4_0:     return 2;
        case KONT_DTYPE_BF16:     return 3;
        case KONT_DTYPE_FP8_E4M3: return 4;
        case KONT_DTYPE_Q8_0:     return 5;
        case KONT_DTYPE_Q4_K_M:   return 6;
        case KONT_DTYPE_Q6_K:     return 7;
        case KONT_DTYPE_MXFP4:    return 8;
        default:                  return -1;
    }
}

typedef struct {
    uint32_t                    n_layers;
    id<MTLComputePipelineState> pso_dense_f32_1sg_8x16;
    id<MTLComputePipelineState> pso_dense_f32_32x64;
    id<MTLComputePipelineState> pso_dense_q4_f32_1sg_8x16;
    id<MTLComputePipelineState> pso_dense_q4_f32_32x64;
    id<MTLComputePipelineState> pso_mla_q_rope_inplace;
    id<MTLComputePipelineState> pso_mla_norm_rope_scatter;
    id<MTLComputePipelineState> pso_mla_absorbed_attn_split8;
    id<MTLComputePipelineState> pso_moe_router_select_topk;
    id<MTLComputePipelineState> pso_moe_build_group_plan;
    id<MTLComputePipelineState> pso_moe_grouped[9];
    id<MTLComputePipelineState> pso_moe_grouped_fused[9];
    id<MTLComputePipelineState> pso_moe_canonical_reduce;
    id<MTLComputePipelineState> pso_moe_canonical_reduce_rmsnorm;
    kont_metal_mla_layer_t     *layers;
    id<MTLBuffer>               buf_mla_q;
    id<MTLBuffer>               buf_mla_ckv;
    id<MTLBuffer>               buf_mla_kpe;
    id<MTLBuffer>               buf_mla_lat;
    id<MTLBuffer>               buf_mla_qabs;
    id<MTLBuffer>               buf_mla_olat;
    id<MTLBuffer>               buf_mla_sg_olat;
    id<MTLBuffer>               buf_mla_blk_scores;
    id<MTLBuffer>               buf_mla_blk_sel;
    id<MTLBuffer>               buf_moe_top_idx;
    id<MTLBuffer>               buf_moe_top_w;
    id<MTLBuffer>               buf_moe_probs;
    id<MTLBuffer>               buf_moe_sel;
    id<MTLBuffer>               buf_moe_used;
    id<MTLBuffer>               buf_moe_counts;
    id<MTLBuffer>               buf_moe_cursors;
    id<MTLBuffer>               buf_moe_sorted_b;
    id<MTLBuffer>               buf_moe_sorted_k;
    id<MTLBuffer>               buf_moe_tile_descs;
    id<MTLBuffer>               buf_moe_indirect;
    id<MTLBuffer>               buf_moe_hb_gate;
    id<MTLBuffer>               buf_moe_hb_up;
    id<MTLBuffer>               buf_moe_out_bk;
    id<MTLBuffer>               buf_sh_hb;
    id<MTLBuffer>               buf_sh_hb2;
    id<MTLBuffer>               buf_sh_out;
    id<MTLBuffer>               buf_zero_bias;
} kont_metal_mla_moe_ext_t;

static id<MTLBuffer> mla_wrap_or_copy(id<MTLDevice> dev, const void *ptr, size_t nbytes) {
    if (!ptr || nbytes == 0u) return nil;
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz >= 4096u && (((uintptr_t)ptr) & (page_sz - 1u)) == 0u) {
        size_t aligned = (nbytes + page_sz - 1u) & ~(page_sz - 1u);
        id<MTLBuffer> buf = [dev newBufferWithBytesNoCopy:(void *)ptr
                                                   length:aligned
                                                  options:MTLResourceStorageModeShared
                                              deallocator:nil];
        if (buf) return buf;
    }
    return [dev newBufferWithBytes:ptr length:nbytes options:MTLResourceStorageModeShared];
}

static id<MTLBuffer> mla_upload_wt_or_f32(id<MTLDevice> dev,
                                          const kont_weight_tensor_t *wt,
                                          const float *f32_ptr,
                                          uint32_t rows, uint32_t cols,
                                          uint32_t *dt_out, uint64_t *q4_off_out) {
    if (wt && wt->data && wt->byte_len > 0u) {
        *dt_out = (uint32_t)wt->dtype;
        if (wt->dtype == KONT_DTYPE_FP8_E4M3 && wt->scale_inv &&
            wt->scale_block_r > 0u && wt->scale_block_c > 0u) {
            return kont_metal_pack_fp8_block_scaled(dev, wt, q4_off_out);
        }
        *q4_off_out = (wt->dtype == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(rows, cols) : 0ULL;
        return mla_wrap_or_copy(dev, wt->data, wt->byte_len);
    }
    *dt_out     = (uint32_t)KONT_DTYPE_F32;
    *q4_off_out = 0ULL;
    return mla_wrap_or_copy(dev, f32_ptr, (size_t)rows * cols * sizeof(float));
}

static int compile_mla_moe_psos(id<MTLDevice> dev, kont_metal_mla_moe_ext_t *ext) {
    NSError *err = nil;
    NSString *src = [@[
        @"#include <metal_stdlib>\nusing namespace metal;\n",
        kKontinuumMslDequantTraitsPart,
        kKontinuumMslMlaMoePart,
        kKontinuumMslMoeFusedPart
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
    ext->pso_dense_f32_1sg_8x16       = kont_metal_compile_pso(dev, lib, @"kont_msl_mla_dense_f32_1sg_8x16");
    ext->pso_dense_f32_32x64          = kont_metal_compile_pso(dev, lib, @"kont_msl_mla_dense_f32_32x64");
    ext->pso_dense_q4_f32_1sg_8x16    = kont_metal_compile_pso(dev, lib, @"kont_msl_mla_dense_q4_f32_1sg_8x16");
    ext->pso_dense_q4_f32_32x64       = kont_metal_compile_pso(dev, lib, @"kont_msl_mla_dense_q4_f32_32x64");
    ext->pso_mla_q_rope_inplace       = kont_metal_compile_pso(dev, lib, @"kont_msl_mla_q_rope_inplace_0ulp");
    ext->pso_mla_norm_rope_scatter    = kont_metal_compile_pso(dev, lib, @"kont_msl_mla_norm_rope_scatter_0ulp");
    ext->pso_mla_absorbed_attn_split8 = kont_metal_compile_pso(dev, lib, @"kont_msl_mla_absorbed_attn_split8_0ulp");
    ext->pso_moe_router_select_topk   = kont_metal_compile_pso(dev, lib, @"kont_msl_moe_router_select_topk_0ulp");
    ext->pso_moe_build_group_plan     = kont_metal_compile_pso(dev, lib, @"kont_msl_moe_build_group_plan");
    ext->pso_moe_canonical_reduce     = kont_metal_compile_pso(dev, lib, @"kont_msl_moe_canonical_reduce_0ulp");
    ext->pso_moe_canonical_reduce_rmsnorm = kont_metal_compile_pso(dev, lib, @"kont_msl_moe_canonical_reduce_rmsnorm_0ulp");

    static NSString *const dt_names[9] = {
        @"f32", @"f16", @"q4_0", @"bf16", @"fp8_e4m3", @"q8_0", @"q4_k", @"q6_k", @"mxfp4"
    };
    int grouped_ok = 1;
    for (int i = 0; i < 9; ++i) {
        NSString *kname = [NSString stringWithFormat:@"kont_msl_moe_grouped_amx_8x16_%@", dt_names[i]];
        NSString *fname = [NSString stringWithFormat:@"kont_msl_moe_grouped_fused_swiglu_8x8_%@", dt_names[i]];
        ext->pso_moe_grouped[i]       = kont_metal_compile_pso(dev, lib, kname);
        ext->pso_moe_grouped_fused[i] = kont_metal_compile_pso(dev, lib, fname);
        if (!ext->pso_moe_grouped[i] || !ext->pso_moe_grouped_fused[i]) grouped_ok = 0;
    }
    return (grouped_ok && ext->pso_dense_f32_1sg_8x16 && ext->pso_dense_f32_32x64 &&
            ext->pso_dense_q4_f32_1sg_8x16 && ext->pso_dense_q4_f32_32x64 &&
            ext->pso_mla_q_rope_inplace && ext->pso_mla_norm_rope_scatter &&
            ext->pso_mla_absorbed_attn_split8 && ext->pso_moe_router_select_topk &&
            ext->pso_moe_build_group_plan && ext->pso_moe_canonical_reduce &&
            ext->pso_moe_canonical_reduce_rmsnorm) ? 1 : 0;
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

    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        kont_metal_mla_layer_t *ml = &ext->layers[l];
        if (is_mla) {
            ml->w_q     = mla_upload_wt_or_f32(dev, &lw->wt_mla_q,   lw->mla_w_q,   n_h * q_hd, H,    &ml->dt_q,   &ml->q4_off_q);
            ml->w_dkv   = mla_upload_wt_or_f32(dev, &lw->wt_mla_dkv, lw->mla_w_dkv, r_kv,       H,    &ml->dt_dkv, &ml->q4_off_dkv);
            ml->kv_norm = mla_wrap_or_copy(dev, lw->mla_kv_norm, (size_t)r_kv * sizeof(float));
            ml->w_kr    = mla_upload_wt_or_f32(dev, &lw->wt_mla_kr,  lw->mla_w_kr,  d_rp,       H,    &ml->dt_kr,  &ml->q4_off_kr);
            ml->w_uk    = mla_upload_wt_or_f32(dev, &lw->wt_mla_uk,  lw->mla_w_uk,  n_h * d_np, r_kv, &ml->dt_uk,  &ml->q4_off_uk);
            ml->w_uv    = mla_upload_wt_or_f32(dev, &lw->wt_mla_uv,  lw->mla_w_uv,  n_h * d_v,  r_kv, &ml->dt_uv,  &ml->q4_off_uv);
            if (!ml->w_q || !ml->w_dkv || !ml->kv_norm || !ml->w_kr || !ml->w_uk || !ml->w_uv) {
                kont_metal_mla_moe_destroy(ext); return 0;
            }
        }
        if (E > 0u) {
            ml->moe_router      = mla_upload_wt_or_f32(dev, &lw->wt_moe_router, lw->moe_router, E,         H,     &ml->dt_router, &ml->q4_off_router);
            ml->moe_router_bias = lw->moe_router_bias
                                ? mla_wrap_or_copy(dev, lw->moe_router_bias, (size_t)E * sizeof(float))
                                : ext->buf_zero_bias;
            ml->moe_w_gate      = mla_upload_wt_or_f32(dev, &lw->wt_moe_gate, lw->moe_w_gate, E * F_exp, H,     &ml->dt_gate, &ml->q4_off_gate);
            ml->moe_w_up        = mla_upload_wt_or_f32(dev, &lw->wt_moe_up,   lw->moe_w_up,   E * F_exp, H,     &ml->dt_up,   &ml->q4_off_up);
            ml->moe_w_down      = mla_upload_wt_or_f32(dev, &lw->wt_moe_down, lw->moe_w_down, E * H,     F_exp, &ml->dt_down, &ml->q4_off_down);
            if (!ml->moe_router || !ml->moe_router_bias ||
                !ml->moe_w_gate || !ml->moe_w_up || !ml->moe_w_down) {
                kont_metal_mla_moe_destroy(ext); return 0;
            }
            if (F_sh > 0u) {
                ml->moe_sh_gate = mla_upload_wt_or_f32(dev, &lw->wt_moe_sh_gate, lw->moe_sh_gate, F_sh, H,    &ml->dt_sh_gate, &ml->q4_off_sh_gate);
                ml->moe_sh_up   = mla_upload_wt_or_f32(dev, &lw->wt_moe_sh_up,   lw->moe_sh_up,   F_sh, H,    &ml->dt_sh_up,   &ml->q4_off_sh_up);
                ml->moe_sh_down = mla_upload_wt_or_f32(dev, &lw->wt_moe_sh_down, lw->moe_sh_down, H,    F_sh, &ml->dt_sh_down, &ml->q4_off_sh_down);
                if (!ml->moe_sh_gate || !ml->moe_sh_up || !ml->moe_sh_down) {
                    kont_metal_mla_moe_destroy(ext); return 0;
                }
            }
        }
    }

    if (is_mla) {
        size_t spill_bytes = (r_kv > 512u) ? ((size_t)B * n_h * 8u * r_kv * sizeof(float)) : 16u;
        ext->buf_mla_q          = [dev newBufferWithLength:(size_t)B * n_h * q_hd * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_ckv        = [dev newBufferWithLength:(size_t)B * r_kv * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_kpe        = [dev newBufferWithLength:(size_t)B * d_rp * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_lat        = [dev newBufferWithLength:(size_t)B * L * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_qabs       = [dev newBufferWithLength:(size_t)B * n_h * r_kv * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_olat       = [dev newBufferWithLength:(size_t)B * n_h * r_kv * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_sg_olat    = [dev newBufferWithLength:spill_bytes options:MTLResourceStorageModeShared];
        ext->buf_mla_blk_scores = [dev newBufferWithLength:(size_t)B * n_h * max_b * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_blk_sel    = [dev newBufferWithLength:(size_t)B * n_h * max_b * sizeof(uint8_t) options:MTLResourceStorageModeShared];
        if (!ext->buf_mla_q || !ext->buf_mla_ckv || !ext->buf_mla_kpe || !ext->buf_mla_lat ||
            !ext->buf_mla_qabs || !ext->buf_mla_olat || !ext->buf_mla_sg_olat ||
            !ext->buf_mla_blk_scores || !ext->buf_mla_blk_sel) {
            kont_metal_mla_moe_destroy(ext); return 0;
        }
    }
    if (E > 0u) {
        size_t max_slots = (size_t)B * (size_t)K;
        ext->buf_moe_top_idx    = [dev newBufferWithLength:max_slots * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_top_w      = [dev newBufferWithLength:max_slots * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_probs      = [dev newBufferWithLength:(size_t)B * E * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_sel        = [dev newBufferWithLength:(size_t)B * E * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_used       = [dev newBufferWithLength:(size_t)B * E * sizeof(uint8_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_counts     = [dev newBufferWithLength:(size_t)E * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_cursors    = [dev newBufferWithLength:(size_t)E * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_sorted_b   = [dev newBufferWithLength:max_slots * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_sorted_k   = [dev newBufferWithLength:max_slots * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_tile_descs = [dev newBufferWithLength:max_slots * 16u options:MTLResourceStorageModeShared];
        ext->buf_moe_indirect   = [dev newBufferWithLength:64u options:MTLResourceStorageModeShared];
        ext->buf_moe_hb_gate    = [dev newBufferWithLength:max_slots * F_exp * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_hb_up      = [dev newBufferWithLength:max_slots * F_exp * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_out_bk     = [dev newBufferWithLength:max_slots * H * sizeof(float) options:MTLResourceStorageModeShared];
        if (!ext->buf_moe_top_idx || !ext->buf_moe_top_w || !ext->buf_moe_probs ||
            !ext->buf_moe_sel || !ext->buf_moe_used || !ext->buf_moe_counts ||
            !ext->buf_moe_cursors || !ext->buf_moe_sorted_b || !ext->buf_moe_sorted_k ||
            !ext->buf_moe_tile_descs || !ext->buf_moe_indirect ||
            !ext->buf_moe_hb_gate || !ext->buf_moe_hb_up || !ext->buf_moe_out_bk) {
            kont_metal_mla_moe_destroy(ext); return 0;
        }
    }
    ext->buf_sh_hb  = [dev newBufferWithLength:(F_sh > 0u ? (size_t)B * F_sh * sizeof(float) : 16u) options:MTLResourceStorageModeShared];
    ext->buf_sh_hb2 = [dev newBufferWithLength:(F_sh > 0u ? (size_t)B * F_sh * sizeof(float) : 16u) options:MTLResourceStorageModeShared];
    ext->buf_sh_out = [dev newBufferWithLength:(F_sh > 0u ? (size_t)B * H    * sizeof(float) : 16u) options:MTLResourceStorageModeShared];
    if (!ext->buf_sh_hb || !ext->buf_sh_hb2 || !ext->buf_sh_out) {
        kont_metal_mla_moe_destroy(ext); return 0;
    }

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
    for (int i = 0; i < 9; ++i) {
        ext->pso_moe_grouped[i] = nil;
        ext->pso_moe_grouped_fused[i] = nil;
    }
    ext->pso_moe_canonical_reduce = nil;
    ext->pso_moe_canonical_reduce_rmsnorm = nil;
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

/* Unified 8-dtype AMX 0-ULP dense projection dispatcher (zero scalar 1x1 GEMV). */
static void encode_dense_amx_0ulp(kont_metal_runtime_t *rt, kont_metal_mla_moe_ext_t *ext,
                                  id<MTLComputeCommandEncoder> enc,
                                  id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                  kont_dtype_t w_dt, uint64_t scale_off, uint32_t B, uint32_t N, uint32_t K) {
    if (w_dt == KONT_DTYPE_BF16 || w_dt == KONT_DTYPE_FP8_E4M3 ||
        w_dt == KONT_DTYPE_Q8_0 || w_dt == KONT_DTYPE_Q4_K_M ||
        w_dt == KONT_DTYPE_Q6_K || w_dt == KONT_DTYPE_MXFP4) {
        (void)kont_metal_encode_gemm_ext_ex(rt, enc, bufA, bufW, bufC, w_dt, scale_off, B, N, K);
        return;
    }
    if (w_dt == KONT_DTYPE_Q4_0) {
        /* Full-FP32 simdgroup_float8x8 AMX (zero FP16 activation truncation -> bit-tight CPU parity). */
        host_q4_gemm_params_t p = { (uint64_t)kont_q4_qs_bytes(N, K), B, N, K, 0u };
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        if (B <= 8u) {
            [enc setComputePipelineState:ext->pso_dense_q4_f32_1sg_8x16];
            [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, (B + 7u) / 8u, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        } else {
            [enc setComputePipelineState:ext->pso_dense_q4_f32_32x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        return;
    }
    if (w_dt == KONT_DTYPE_F16) {
        host_gemm_params_t p = { B, N, K };
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        if (B > 32u) {
            [enc setComputePipelineState:rt->pso_gemm_f16_64x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        } else if (B > 16u) {
            [enc setComputePipelineState:rt->pso_gemm_f16_32x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else if (B > 8u) {
            [enc setComputePipelineState:rt->pso_gemm_f16_16x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            [enc setComputePipelineState:rt->pso_gemm_f16_8x32];
            [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        return;
    }
    /* F32: full-FP32 AMX (1sg_8x16 for B<=8, 32x64 for B>8) with 0-ULP invariance! */
    host_q4_gemm_params_t gp = { 0ULL, B, N, K, 0u };
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:&gp length:sizeof(gp) atIndex:3];
    if (B <= 8u) {
        [enc setComputePipelineState:ext->pso_dense_f32_1sg_8x16];
        [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, (B + 7u) / 8u, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    } else {
        [enc setComputePipelineState:ext->pso_dense_f32_32x64];
        [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    }
}

void kont_metal_encode_dense_amx_8dt_ex(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                        id<MTLComputeCommandEncoder> enc,
                                        id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                        kont_dtype_t w_dt, uint64_t scale_off, uint32_t B, uint32_t N, uint32_t K) {
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)mc->mla_moe_ext;
    if (!ext) return;
    encode_dense_amx_0ulp(rt, ext, enc, bufA, bufW, bufC, w_dt, scale_off, B, N, K);
}

void kont_metal_encode_dense_amx_8dt(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                     id<MTLComputeCommandEncoder> enc,
                                     id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                     kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K) {
    kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, bufA, bufW, bufC, w_dt, 0ULL, B, N, K);
}

static void encode_moe_grouped_indirect(kont_metal_mla_moe_ext_t *ext,
                                        id<MTLComputeCommandEncoder> enc,
                                        id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                        uint32_t w_dt, uint64_t q4_qs_off,
                                        uint32_t N_per_exp, uint32_t K_in, uint32_t E, uint32_t K_topk,
                                        uint32_t mode, NSUInteger indirect_off) {
    int slot = moe_dtype_slot(w_dt);
    if (slot < 0) return;
    const kont_dtype_traits_t *tr = kont_dtype_traits((kont_dtype_t)w_dt);
    if (!tr || tr->block_elems == 0u || (K_in % tr->block_elems) != 0u) return;

    host_moe_grouped_gemm_params_t gp = {
        q4_qs_off, N_per_exp, K_in, E * N_per_exp, K_topk, mode, 0u
    };
    [enc setComputePipelineState:ext->pso_moe_grouped[slot]];
    [enc setBuffer:bufA                    offset:0 atIndex:0];
    [enc setBuffer:bufW                    offset:0 atIndex:1];
    [enc setBuffer:bufC                    offset:0 atIndex:2];
    [enc setBuffer:ext->buf_moe_sorted_b   offset:0 atIndex:3];
    [enc setBuffer:ext->buf_moe_sorted_k   offset:0 atIndex:4];
    [enc setBuffer:ext->buf_moe_tile_descs offset:0 atIndex:5];
    [enc setBytes:&gp length:sizeof(gp) atIndex:6];
    [enc dispatchThreadgroupsWithIndirectBuffer:ext->buf_moe_indirect
                           indirectBufferOffset:indirect_off
                          threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
}

static int encode_moe_grouped_fused_indirect(kont_metal_mla_moe_ext_t *ext,
                                             id<MTLComputeCommandEncoder> enc,
                                             id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                             id<MTLBuffer> bufWUp, id<MTLBuffer> bufCHb,
                                             uint32_t gate_dt, uint64_t q4_off_gate,
                                             uint32_t up_dt,   uint64_t q4_off_up,
                                             uint32_t N_per_exp, uint32_t K_in, uint32_t E, uint32_t K_topk,
                                             NSUInteger indirect_off) {
    if (gate_dt != up_dt) return 0;
    int slot = moe_dtype_slot(gate_dt);
    if (slot < 0 || !ext->pso_moe_grouped_fused[slot]) return 0;
    const kont_dtype_traits_t *tr = kont_dtype_traits((kont_dtype_t)gate_dt);
    if (!tr || tr->block_elems == 0u || (K_in % tr->block_elems) != 0u) return 0;

    host_moe_grouped_fused_swiglu_params_t fp = {
        q4_off_gate, q4_off_up, N_per_exp, K_in, E * N_per_exp, K_topk, 0u, 0u
    };
    [enc setComputePipelineState:ext->pso_moe_grouped_fused[slot]];
    [enc setBuffer:bufA                    offset:0 atIndex:0];
    [enc setBuffer:bufWGate                offset:0 atIndex:1];
    [enc setBuffer:bufWUp                  offset:0 atIndex:2];
    [enc setBuffer:bufCHb                  offset:0 atIndex:3];
    [enc setBuffer:ext->buf_moe_sorted_b   offset:0 atIndex:4];
    [enc setBuffer:ext->buf_moe_tile_descs offset:0 atIndex:5];
    [enc setBytes:&fp length:sizeof(fp) atIndex:6];
    [enc dispatchThreadgroupsWithIndirectBuffer:ext->buf_moe_indirect
                           indirectBufferOffset:indirect_off
                          threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    return 1;
}

typedef struct {
    uint32_t B;
    uint32_t H;
    uint32_t K;
    uint32_t F_sh;
    float    rms_eps;
} host_moe_reduce_rms_params_t;

/* Single-source-of-truth 0-ULP Zero-Sync GPU-Indirect Grouped AMX Sparse MoE FFN
 * with branchless parallel-load 1sg_8x8 Gate+Up+SwiGLU and optional cross-layer fused next-RMSNorm. */
void kont_metal_encode_moe_ffn_layer_fused_rms(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                               id<MTLComputeCommandEncoder> enc,
                                               uint32_t layer_idx, uint32_t B,
                                               id<MTLBuffer> next_rms_w) {
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)mc->mla_moe_ext;
    const kont_model_t *m = mc->model;
    const uint32_t H     = m->hidden_dim;
    const uint32_t E     = m->n_routed_experts;
    const uint32_t K     = m->n_experts_per_tok;
    const uint32_t F_exp = m->moe_ffn_dim;
    const uint32_t F_sh  = m->shared_ffn_dim;
    kont_metal_mla_layer_t *ml = &ext->layers[layer_idx];
    const char *gu_env = getenv("KONTINUUM_METAL_FUSED_MOE_FFN");
    const int allow_fused_gu = (!gu_env || strcmp(gu_env, "0") != 0);

    host_moe_router_params_t rp = {
        B, H, E, K, F_exp, F_sh, m->moe_norm_topk_prob, m->moe_routing_kind
    };

    /* 1. Router logits via unified 9-dtype AMX dense GEMM: XB * W_router^T -> buf_moe_probs */
    encode_dense_amx_0ulp(rt, ext, enc, mc->buf_XB, ml->moe_router, ext->buf_moe_probs,
                          (kont_dtype_t)ml->dt_router, ml->q4_off_router, B, E, H);

    /* 2. Parallel 32-lane Router Activation + Canonical Tie-Broken Top-K */
    [enc setComputePipelineState:ext->pso_moe_router_select_topk];
    [enc setBuffer:ext->buf_moe_probs   offset:0 atIndex:0];
    [enc setBuffer:ml->moe_router_bias  offset:0 atIndex:1];
    [enc setBuffer:ext->buf_moe_top_idx offset:0 atIndex:2];
    [enc setBuffer:ext->buf_moe_top_w   offset:0 atIndex:3];
    [enc setBuffer:ext->buf_moe_sel     offset:0 atIndex:4];
    [enc setBuffer:ext->buf_moe_used    offset:0 atIndex:5];
    [enc setBytes:&rp length:sizeof(rp) atIndex:6];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

    /* 3. Zero-Sync GPU Expert Grouping Plan + Indirect Dispatch Arguments */
    [enc setComputePipelineState:ext->pso_moe_build_group_plan];
    [enc setBuffer:ext->buf_moe_top_idx    offset:0 atIndex:0];
    [enc setBuffer:ext->buf_moe_counts     offset:0 atIndex:1];
    [enc setBuffer:ext->buf_moe_cursors    offset:0 atIndex:2];
    [enc setBuffer:ext->buf_moe_sorted_b   offset:0 atIndex:3];
    [enc setBuffer:ext->buf_moe_sorted_k   offset:0 atIndex:4];
    [enc setBuffer:ext->buf_moe_tile_descs offset:0 atIndex:5];
    [enc setBuffer:ext->buf_moe_indirect   offset:0 atIndex:6];
    [enc setBytes:&rp length:sizeof(rp) atIndex:7];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

    /* 4. ADR-0035 Single-Pass Parallel-Load Zero-Spill Indirect Grouped AMX Fused Gate+Up+SwiGLU (all 9 dtypes) */
    if (allow_fused_gu &&
        encode_moe_grouped_fused_indirect(ext, enc, mc->buf_XB, ml->moe_w_gate, ml->moe_w_up,
                                          ext->buf_moe_hb_gate,
                                          ml->dt_gate, ml->q4_off_gate,
                                          ml->dt_up,   ml->q4_off_up,
                                          F_exp, H, E, K, 32u)) {
        /* Single-pass 0-ULP branchless lockstep 1sg_8x8 fused Gate+Up+SwiGLU */
    } else {
        encode_moe_grouped_indirect(ext, enc, mc->buf_XB, ml->moe_w_gate, ext->buf_moe_hb_gate,
                                    ml->dt_gate, ml->q4_off_gate, F_exp, H, E, K, 0u, 0u);
        encode_moe_grouped_indirect(ext, enc, mc->buf_XB, ml->moe_w_up, ext->buf_moe_hb_up,
                                    ml->dt_up, ml->q4_off_up, F_exp, H, E, K, 0u, 0u);
        uint32_t bk_f = B * K * F_exp;
        [enc setComputePipelineState:rt->pso_swiglu];
        [enc setBuffer:ext->buf_moe_hb_gate offset:0 atIndex:0];
        [enc setBuffer:ext->buf_moe_hb_up   offset:0 atIndex:1];
        [enc setBytes:&bk_f length:sizeof(bk_f) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(bk_f, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    }
    encode_moe_grouped_indirect(ext, enc, ext->buf_moe_hb_gate, ml->moe_w_down, ext->buf_moe_out_bk,
                                ml->dt_down, ml->q4_off_down, H, F_exp, E, K, 1u, 16u);

    /* 5. Optional Shared Expert via ADR-0035 Fused Gate+Up+SwiGLU (all 6 frontier dtypes + F16/Q4_0) */
    if (F_sh > 0u && ml->moe_sh_gate && ml->moe_sh_up && ml->moe_sh_down) {
        if (allow_fused_gu &&
            kont_metal_encode_fused_gate_up_swiglu_ex(rt, enc, mc->buf_XB, ml->moe_sh_gate, ml->moe_sh_up,
                                                      ext->buf_sh_hb,
                                                      (kont_dtype_t)ml->dt_sh_gate, ml->q4_off_sh_gate,
                                                      (kont_dtype_t)ml->dt_sh_up,   ml->q4_off_sh_up,
                                                      B, F_sh, H)) {
            /* Single-pass 0-ULP fused shared-expert Gate+Up+SwiGLU */
        } else {
            encode_dense_amx_0ulp(rt, ext, enc, mc->buf_XB, ml->moe_sh_gate, ext->buf_sh_hb,
                                  (kont_dtype_t)ml->dt_sh_gate, ml->q4_off_sh_gate, B, F_sh, H);
            encode_dense_amx_0ulp(rt, ext, enc, mc->buf_XB, ml->moe_sh_up, ext->buf_sh_hb2,
                                  (kont_dtype_t)ml->dt_sh_up, ml->q4_off_sh_up, B, F_sh, H);
            uint32_t b_fsh = B * F_sh;
            [enc setComputePipelineState:rt->pso_swiglu];
            [enc setBuffer:ext->buf_sh_hb  offset:0 atIndex:0];
            [enc setBuffer:ext->buf_sh_hb2 offset:0 atIndex:1];
            [enc setBytes:&b_fsh length:sizeof(b_fsh) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(b_fsh, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        encode_dense_amx_0ulp(rt, ext, enc, ext->buf_sh_hb, ml->moe_sh_down, ext->buf_sh_out,
                              (kont_dtype_t)ml->dt_sh_down, ml->q4_off_sh_down, B, H, F_sh);
    }

    /* 6. Canonical Ascending Rank-Order Reduction k=0..K-1 + Shared Expert Residual,
     *    fused with next-layer rms_att / rms_final unless explicitly disabled via env.
     *    Engage fused single-TG-per-row kernel when B >= 8 (saturates GPU cores and
     *    avoids DRAM reload) or when explicitly forced via `=1`; below B=8 the unfused
     *    `(H/64)*B` reduce grid keeps all GPU cores active while `[B,H]` stays L1-hot. */
    const char *fenv = getenv("KONTINUUM_METAL_FUSED_MOE_RMSNORM");
    const int force_fused = (fenv && strcmp(fenv, "1") == 0);
    const int force_unfused = (fenv && strcmp(fenv, "0") == 0);
    const int use_fused_rms = (next_rms_w != nil && !force_unfused &&
                               (force_fused || B >= 8u) &&
                               ext->pso_moe_canonical_reduce_rmsnorm != nil);
    if (use_fused_rms) {
        host_moe_reduce_rms_params_t frp = { B, H, K, F_sh, m->rms_eps };
        [enc setComputePipelineState:ext->pso_moe_canonical_reduce_rmsnorm];
        [enc setBuffer:ext->buf_moe_out_bk offset:0 atIndex:0];
        [enc setBuffer:ext->buf_moe_top_w  offset:0 atIndex:1];
        [enc setBuffer:ext->buf_sh_out     offset:0 atIndex:2];
        [enc setBuffer:mc->buf_X           offset:0 atIndex:3];
        [enc setBuffer:next_rms_w          offset:0 atIndex:4];
        [enc setBuffer:mc->buf_XB          offset:0 atIndex:5];
        [enc setBytes:&frp length:sizeof(frp) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    } else {
        [enc setComputePipelineState:ext->pso_moe_canonical_reduce];
        [enc setBuffer:ext->buf_moe_out_bk offset:0 atIndex:0];
        [enc setBuffer:ext->buf_moe_top_w  offset:0 atIndex:1];
        [enc setBuffer:ext->buf_sh_out     offset:0 atIndex:2];
        [enc setBuffer:mc->buf_X           offset:0 atIndex:3];
        [enc setBytes:&rp length:sizeof(rp) atIndex:4];
        [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        if (next_rms_w != nil) {
            host_rms_params_t rmp = { B, H, m->rms_eps };
            [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
            [enc setBuffer:mc->buf_X  offset:0 atIndex:0];
            [enc setBuffer:next_rms_w offset:0 atIndex:1];
            [enc setBuffer:mc->buf_XB offset:0 atIndex:2];
            [enc setBytes:&rmp length:sizeof(rmp) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
    }
}

void kont_metal_encode_moe_ffn_layer(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                     id<MTLComputeCommandEncoder> enc,
                                     uint32_t layer_idx, uint32_t B) {
    kont_metal_encode_moe_ffn_layer_fused_rms(rt, mc, enc, layer_idx, B, nil);
}

void kont_metal_encode_mla_moe_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                      kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                      uint32_t B, int32_t compute_logits) {
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)mc->mla_moe_ext;
    const kont_model_t *m = mc->model;
    const uint32_t H    = m->hidden_dim;
    const uint32_t F    = m->ffn_dim;
    const uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
    const uint32_t kv_dt  = kont_model_kv_dtype(m);
    const uint32_t slot_b = kont_mla_slot_bytes(m->mla_latent_dim, kv_dt);

    /* Hoist Layer-0 pre-attention RMSNorm once; subsequent transitions fuse
     * FFN residual reduction + next rms_att / rms_final in a single pass. */
    if (m->n_layers > 0u) {
        host_rms_params_t rp = { B, H, m->rms_eps };
        [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
        [enc setBuffer:mc->buf_X             offset:0 atIndex:0];
        [enc setBuffer:mc->layers[0].rms_att offset:0 atIndex:1];
        [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    }

    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        kont_metal_layer_t *bl = &mc->layers[l];
        kont_metal_mla_layer_t *ml = &ext->layers[l];

        host_mla_params_t mp = {
            ml->q4_off_uk, ml->q4_off_uv,
            B, H, m->n_heads, m->mla_kv_lora_rank, m->mla_qk_nope_dim, m->mla_qk_rope_dim,
            m->mla_v_head_dim, m->mla_latent_dim, m->n_layers, l, m->tokens_per_block,
            mc->max_blocks_per_seq, mc->arena->bytes_per_block, slot_b, kv_dt,
            m->rope_neox, m->mla_sparse_topk_blocks,
            ml->dt_uk, ml->dt_uv, 0u,
            m->rope_theta, m->rms_eps
        };

        /* 2 & 3. MLA Q + Latent Compression (W_q, W_dkv, W_kr): ADR-0035 3-way Fused Multi-Proj
         *        when all 3 share an extended frontier dtype, else unified AMX dense GEMMs. */
        {
            id<MTLBuffer> ws[3] = { ml->w_q, ml->w_dkv, ml->w_kr };
            id<MTLBuffer> cs[3] = { ext->buf_mla_q, ext->buf_mla_ckv, ext->buf_mla_kpe };
            kont_dtype_t dts[3] = { (kont_dtype_t)ml->dt_q, (kont_dtype_t)ml->dt_dkv, (kont_dtype_t)ml->dt_kr };
            uint64_t     sos[3] = { ml->q4_off_q, ml->q4_off_dkv, ml->q4_off_kr };
            uint32_t     ns[3]  = { m->n_heads * q_hd, m->mla_kv_lora_rank, m->mla_qk_rope_dim };
            if (!kont_metal_encode_ext_fused_multi_proj(rt, enc, mc->buf_XB, 3u, ws, cs, dts, sos, ns, B, H)) {
                encode_dense_amx_0ulp(rt, ext, enc, mc->buf_XB, ml->w_q, ext->buf_mla_q,
                                      (kont_dtype_t)ml->dt_q, ml->q4_off_q, B, m->n_heads * q_hd, H);
                encode_dense_amx_0ulp(rt, ext, enc, mc->buf_XB, ml->w_dkv, ext->buf_mla_ckv,
                                      (kont_dtype_t)ml->dt_dkv, ml->q4_off_dkv, B, m->mla_kv_lora_rank, H);
                encode_dense_amx_0ulp(rt, ext, enc, mc->buf_XB, ml->w_kr, ext->buf_mla_kpe,
                                      (kont_dtype_t)ml->dt_kr, ml->q4_off_kr, B, m->mla_qk_rope_dim, H);
            }
        }
        [enc setComputePipelineState:ext->pso_mla_q_rope_inplace];
        [enc setBuffer:ext->buf_mla_q      offset:0 atIndex:0];
        [enc setBuffer:slot->buf_positions offset:0 atIndex:1];
        [enc setBytes:&mp length:sizeof(mp) atIndex:2];
        [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:ext->pso_mla_norm_rope_scatter];
        [enc setBuffer:ext->buf_mla_ckv     offset:0 atIndex:0];
        [enc setBuffer:ml->kv_norm          offset:0 atIndex:1];
        [enc setBuffer:ext->buf_mla_kpe     offset:0 atIndex:2];
        [enc setBuffer:slot->buf_positions  offset:0 atIndex:3];
        [enc setBuffer:slot->buf_page_table offset:0 atIndex:4];
        [enc setBuffer:mc->slab_buf         offset:0 atIndex:5];
        [enc setBuffer:ext->buf_mla_lat     offset:0 atIndex:6];
        [enc setBytes:&mp length:sizeof(mp) atIndex:7];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        if (!compute_logits && l + 1u == m->n_layers) break;

        /* 4. 256-Thread Split-8 Simdgroup Flash-MLA / DSA Sparse-MLA -> XB */
        [enc setComputePipelineState:ext->pso_mla_absorbed_attn_split8];
        [enc setBuffer:ext->buf_mla_q          offset:0 atIndex:0];
        [enc setBuffer:ml->w_uk                offset:0 atIndex:1];
        [enc setBuffer:ml->w_uv                offset:0 atIndex:2];
        [enc setBuffer:slot->buf_positions     offset:0 atIndex:3];
        [enc setBuffer:slot->buf_page_table    offset:0 atIndex:4];
        [enc setBuffer:mc->slab_buf            offset:0 atIndex:5];
        [enc setBuffer:mc->buf_XB              offset:0 atIndex:6];
        [enc setBuffer:ext->buf_mla_qabs       offset:0 atIndex:7];
        [enc setBuffer:ext->buf_mla_olat       offset:0 atIndex:8];
        [enc setBuffer:ext->buf_mla_blk_scores offset:0 atIndex:9];
        [enc setBuffer:ext->buf_mla_blk_sel    offset:0 atIndex:10];
        [enc setBuffer:ext->buf_mla_sg_olat    offset:0 atIndex:11];
        [enc setBytes:&mp length:sizeof(mp) atIndex:12];
        [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        /* 5. Unified 9-Dtype AMX O-Proj + Fused Residual Add + FFN RMSNorm */
        encode_dense_amx_0ulp(rt, ext, enc, mc->buf_XB, bl->wo, mc->buf_XB2, bl->wo_dt, bl->wo_scale_off, B, H, H);
        {
            host_rms_params_t rp = { B, H, m->rms_eps };
            [enc setComputePipelineState:rt->pso_residual_add_rmsnorm_0ulp];
            [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
            [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
            [enc setBuffer:bl->rms_ffn offset:0 atIndex:2];
            [enc setBuffer:mc->buf_XB  offset:0 atIndex:3];
            [enc setBytes:&rp length:sizeof(rp) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }

        /* 6. Zero-Sync GPU-Indirect Grouped AMX Sparse MoE OR Dense AMX SwiGLU FFN
         *    with cross-layer fused residual reduction + next rms_att / rms_final. */
        id<MTLBuffer> next_rms = (l + 1u < m->n_layers)
            ? mc->layers[l + 1u].rms_att
            : (compute_logits ? mc->rms_final : nil);
        if (m->n_routed_experts > 0u && ml->moe_router) {
            kont_metal_encode_moe_ffn_layer_fused_rms(rt, mc, enc, l, B, next_rms);
        } else {
            if (!kont_metal_encode_ext_fused_swiglu(rt, enc, mc->buf_XB, bl->w_gate, bl->w_up, mc->buf_HB,
                                                    bl->w_gate_dt, bl->w_gate_scale_off,
                                                    bl->w_up_dt,   bl->w_up_scale_off, B, F, H)) {
                encode_dense_amx_0ulp(rt, ext, enc, mc->buf_XB, bl->w_gate, mc->buf_HB,  bl->w_gate_dt, bl->w_gate_scale_off, B, F, H);
                encode_dense_amx_0ulp(rt, ext, enc, mc->buf_XB, bl->w_up,   mc->buf_HB2, bl->w_up_dt,   bl->w_up_scale_off,   B, F, H);
                uint32_t bf_len = B * F;
                [enc setComputePipelineState:rt->pso_swiglu];
                [enc setBuffer:mc->buf_HB  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
                [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }

            encode_dense_amx_0ulp(rt, ext, enc, mc->buf_HB, bl->w_down, mc->buf_XB2, bl->w_down_dt, bl->w_down_scale_off, B, H, F);
            if (next_rms != nil) {
                host_rms_params_t rp = { B, H, m->rms_eps };
                [enc setComputePipelineState:rt->pso_residual_add_rmsnorm_0ulp];
                [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
                [enc setBuffer:next_rms    offset:0 atIndex:2];
                [enc setBuffer:mc->buf_XB  offset:0 atIndex:3];
                [enc setBytes:&rp length:sizeof(rp) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else {
                uint32_t bh_len = B * H;
                [enc setComputePipelineState:rt->pso_residual_add];
                [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
                [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
        }
    }

    if (m->n_layers == 0u && compute_logits) {
        host_rms_params_t rp = { B, H, m->rms_eps };
        [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
        [enc setBuffer:mc->buf_X     offset:0 atIndex:0];
        [enc setBuffer:mc->rms_final offset:0 atIndex:1];
        [enc setBuffer:mc->buf_XB    offset:0 atIndex:2];
        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    }
}

/* ADR-0035 Exhaustive 9-Dtype MoE Indirect Grouped AMX Fused Gate+Up+SwiGLU 0-ULP Verifier. */
int32_t kont_metal_verify_moe_grouped_fused_0ulp(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return 0;

    static const kont_dtype_t dtypes[9] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0,
        KONT_DTYPE_BF16, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0,
        KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K, KONT_DTYPE_MXFP4
    };
    const uint32_t B = 13u, H = 256u, E = 4u, K = 2u, F_exp = 73u;
    const uint32_t total_slots = B * K;

    @autoreleasepool {
        kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)calloc(1u, sizeof(*ext));
        if (!ext || !compile_mla_moe_psos(rt->device, ext)) {
            kont_metal_mla_moe_destroy(ext);
            return 0;
        }
        id<MTLBuffer> bufA = [rt->device newBufferWithLength:(size_t)B * H * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_top_idx    = [rt->device newBufferWithLength:(size_t)total_slots * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_counts     = [rt->device newBufferWithLength:(size_t)E * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_cursors    = [rt->device newBufferWithLength:(size_t)E * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_sorted_b   = [rt->device newBufferWithLength:(size_t)total_slots * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_sorted_k   = [rt->device newBufferWithLength:(size_t)total_slots * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_tile_descs = [rt->device newBufferWithLength:(size_t)(total_slots + E) * 16u options:MTLResourceStorageModeShared];
        ext->buf_moe_indirect   = [rt->device newBufferWithLength:64u options:MTLResourceStorageModeShared];
        ext->buf_moe_hb_gate    = [rt->device newBufferWithLength:(size_t)total_slots * F_exp * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_hb_up      = [rt->device newBufferWithLength:(size_t)total_slots * F_exp * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFus    = [rt->device newBufferWithLength:(size_t)total_slots * F_exp * sizeof(float) options:MTLResourceStorageModeShared];
        if (!bufA || !ext->buf_moe_top_idx || !ext->buf_moe_counts || !ext->buf_moe_cursors ||
            !ext->buf_moe_sorted_b || !ext->buf_moe_sorted_k || !ext->buf_moe_tile_descs ||
            !ext->buf_moe_indirect || !ext->buf_moe_hb_gate || !ext->buf_moe_hb_up || !bufFus) {
            kont_metal_mla_moe_destroy(ext);
            return 0;
        }

        float *a = (float *)bufA.contents;
        for (size_t i = 0; i < (size_t)B * H; ++i) a[i] = sinf((float)(i + 1u) * 0.083f) * 1.1f;
        uint32_t *tidx = (uint32_t *)ext->buf_moe_top_idx.contents;
        for (uint32_t b = 0u; b < B; ++b) {
            tidx[b * K + 0u] = b % E;
            tidx[b * K + 1u] = (b + 1u) % E;
        }

        /* Build indirect plan once on GPU */
        host_moe_router_params_t rp = { B, H, E, K, F_exp, 0u, 1u, 0u };
        {
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:ext->pso_moe_build_group_plan];
            [enc setBuffer:ext->buf_moe_top_idx    offset:0 atIndex:0];
            [enc setBuffer:ext->buf_moe_counts     offset:0 atIndex:1];
            [enc setBuffer:ext->buf_moe_cursors    offset:0 atIndex:2];
            [enc setBuffer:ext->buf_moe_sorted_b   offset:0 atIndex:3];
            [enc setBuffer:ext->buf_moe_sorted_k   offset:0 atIndex:4];
            [enc setBuffer:ext->buf_moe_tile_descs offset:0 atIndex:5];
            [enc setBuffer:ext->buf_moe_indirect   offset:0 atIndex:6];
            [enc setBytes:&rp length:sizeof(rp) atIndex:7];
            [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
        }

        const uint32_t rows = E * F_exp;
        float *wg_f = (float *)malloc((size_t)rows * H * sizeof(float));
        float *wu_f = (float *)malloc((size_t)rows * H * sizeof(float));
        if (!wg_f || !wu_f) { free(wg_f); free(wu_f); kont_metal_mla_moe_destroy(ext); return 0; }
        for (size_t i = 0; i < (size_t)rows * H; ++i) {
            wg_f[i] = sinf((float)(i + 3u) * 0.019f) * 0.37f;
            wu_f[i] = cosf((float)(i + 9u) * 0.023f) * 0.37f;
        }

        int ok = 1;
        for (int di = 0; di < 9 && ok; ++di) {
            kont_dtype_t dt = dtypes[di];
            size_t wb = (dt == KONT_DTYPE_Q4_0) ? kont_q4_matrix_bytes(rows, H) : kont_dtype_matrix_bytes(dt, rows, H);
            uint64_t qoff = (dt == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(rows, H) : 0ULL;
            id<MTLBuffer> bufWG = [rt->device newBufferWithLength:wb options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufWU = [rt->device newBufferWithLength:wb options:MTLResourceStorageModeShared];
            if (!bufWG || !bufWU) { ok = 0; break; }
            if (dt == KONT_DTYPE_Q4_0) {
                uint32_t nb = H / 32u;
                uint32_t *qsg = (uint32_t *)bufWG.contents, *qsu = (uint32_t *)bufWU.contents;
                uint16_t *scg = (uint16_t *)((uint8_t *)bufWG.contents + qoff);
                uint16_t *scu = (uint16_t *)((uint8_t *)bufWU.contents + qoff);
                for (size_t i = 0; i < (size_t)rows * nb; ++i) {
                    scg[i] = kont_pack_f16(0.03f + (float)(i % 9u) * 0.004f);
                    scu[i] = kont_pack_f16(0.025f + (float)(i % 7u) * 0.005f);
                    for (uint32_t w = 0; w < 4u; ++w) {
                        qsg[i * 4u + w] = (uint32_t)(0x13579BDFu ^ (uint32_t)((i + 1u) * 2654435761u + w * 17u));
                        qsu[i * 4u + w] = (uint32_t)(0x2468ACE0u ^ (uint32_t)((i + 5u) * 2246822519u + w * 29u));
                    }
                }
            } else if (!kont_quantize_f32_to_dtype(wg_f, rows, H, dt, (uint8_t *)bufWG.contents) ||
                       !kont_quantize_f32_to_dtype(wu_f, rows, H, dt, (uint8_t *)bufWU.contents)) {
                ok = 0; break;
            }
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            encode_moe_grouped_indirect(ext, enc, bufA, bufWG, ext->buf_moe_hb_gate, (uint32_t)dt, qoff, F_exp, H, E, K, 0u, 0u);
            encode_moe_grouped_indirect(ext, enc, bufA, bufWU, ext->buf_moe_hb_up,   (uint32_t)dt, qoff, F_exp, H, E, K, 0u, 0u);
            uint32_t bk_f = total_slots * F_exp;
            [enc setComputePipelineState:rt->pso_swiglu];
            [enc setBuffer:ext->buf_moe_hb_gate offset:0 atIndex:0];
            [enc setBuffer:ext->buf_moe_hb_up   offset:0 atIndex:1];
            [enc setBytes:&bk_f length:sizeof(bk_f) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bk_f, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            if (!encode_moe_grouped_fused_indirect(ext, enc, bufA, bufWG, bufWU, bufFus,
                                                   (uint32_t)dt, qoff, (uint32_t)dt, qoff, F_exp, H, E, K, 32u)) {
                [enc endEncoding]; ok = 0; break;
            }
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            if (memcmp(ext->buf_moe_hb_gate.contents, bufFus.contents, (size_t)total_slots * F_exp * sizeof(float)) != 0) {
                ok = 0;
            }
        }
        free(wg_f); free(wu_f);
        kont_metal_mla_moe_destroy(ext);
        return ok;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
