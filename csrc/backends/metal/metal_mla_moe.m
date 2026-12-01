/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 0-ULP Execution Extension for Orthogonal Frontier
 * Primitives: MLA / DSA Sparse-MLA (`KONT_STATE_MLA_LATENT`) and Sparse MoE
 * (Softmax & Sigmoid + Aux-Free Bias), with native zero-copy quantized
 * `kont_weight_tensor_t` execution (`F32`/`F16`/`Q4_0`/`BF16`/`FP8_E4M3`/`Q8_0`)
 * (ADR-0019 & ADR-0020; Quint Specs #27--#28; Lean Thms 90--99).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "shaders_mla_moe.h"

#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    uint64_t q4_off_q;
    uint64_t q4_off_dkv;
    uint64_t q4_off_kr;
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
    uint32_t dt_q;
    uint32_t dt_dkv;
    uint32_t dt_kr;
    uint32_t dt_uk;
    uint32_t dt_uv;
    float    rope_theta;
    float    rms_eps;
    uint32_t _pad;
} host_mla_params_t;

typedef struct {
    uint64_t q4_off_router;
    uint64_t q4_off_gate;
    uint64_t q4_off_up;
    uint64_t q4_off_down;
    uint64_t q4_off_sh_gate;
    uint64_t q4_off_sh_up;
    uint64_t q4_off_sh_down;
    uint32_t B;
    uint32_t H;
    uint32_t E;
    uint32_t K;
    uint32_t F_exp;
    uint32_t F_sh;
    uint32_t norm_topk;
    uint32_t routing_kind;
    uint32_t dt_router;
    uint32_t dt_gate;
    uint32_t dt_up;
    uint32_t dt_down;
    uint32_t dt_sh_gate;
    uint32_t dt_sh_up;
    uint32_t dt_sh_down;
    uint32_t _pad;
} host_moe_params_t;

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

typedef struct {
    uint32_t                    n_layers;
    id<MTLComputePipelineState> pso_mla_q_rope;
    id<MTLComputePipelineState> pso_mla_compress_scatter;
    id<MTLComputePipelineState> pso_mla_absorbed_attn;
    id<MTLComputePipelineState> pso_moe_router_topk;
    id<MTLComputePipelineState> pso_moe_expert_up_swiglu;
    id<MTLComputePipelineState> pso_moe_sh_up_swiglu;
    id<MTLComputePipelineState> pso_moe_down_accum;
    kont_metal_mla_layer_t     *layers;
    id<MTLBuffer>               buf_mla_q;
    id<MTLBuffer>               buf_mla_lat;
    id<MTLBuffer>               buf_mla_qabs;
    id<MTLBuffer>               buf_mla_olat;
    id<MTLBuffer>               buf_mla_blk_scores;
    id<MTLBuffer>               buf_mla_blk_sel;
    id<MTLBuffer>               buf_moe_top_idx;
    id<MTLBuffer>               buf_moe_top_w;
    id<MTLBuffer>               buf_moe_probs;
    id<MTLBuffer>               buf_moe_sel;
    id<MTLBuffer>               buf_moe_used;
    id<MTLBuffer>               buf_moe_hb;
    id<MTLBuffer>               buf_sh_hb;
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
        *dt_out     = (uint32_t)wt->dtype;
        *q4_off_out = (wt->dtype == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(rows, cols) : 0ULL;
        return mla_wrap_or_copy(dev, wt->data, wt->byte_len);
    }
    *dt_out     = (uint32_t)KONT_DTYPE_F32;
    *q4_off_out = 0ULL;
    return mla_wrap_or_copy(dev, f32_ptr, (size_t)rows * cols * sizeof(float));
}

static int compile_mla_moe_psos(id<MTLDevice> dev, kont_metal_mla_moe_ext_t *ext) {
    NSError *err = nil;
    NSString *src = [NSString stringWithUTF8String:KONT_MSL_MLA_MOE_SOURCE];
    MTLCompileOptions *opts = [MTLCompileOptions new];
    id<MTLLibrary> lib = [dev newLibraryWithSource:src options:opts error:&err];
    if (!lib) return 0;
    ext->pso_mla_q_rope           = kont_metal_compile_pso(dev, lib, @"kont_msl_mla_q_rope_0ulp");
    ext->pso_mla_compress_scatter = kont_metal_compile_pso(dev, lib, @"kont_msl_mla_compress_scatter_0ulp");
    ext->pso_mla_absorbed_attn    = kont_metal_compile_pso(dev, lib, @"kont_msl_mla_absorbed_attn_0ulp");
    ext->pso_moe_router_topk      = kont_metal_compile_pso(dev, lib, @"kont_msl_moe_router_topk_0ulp");
    ext->pso_moe_expert_up_swiglu = kont_metal_compile_pso(dev, lib, @"kont_msl_moe_expert_up_swiglu_0ulp");
    ext->pso_moe_sh_up_swiglu     = kont_metal_compile_pso(dev, lib, @"kont_msl_moe_sh_up_swiglu_0ulp");
    ext->pso_moe_down_accum       = kont_metal_compile_pso(dev, lib, @"kont_msl_moe_down_accum_0ulp");
    return (ext->pso_mla_q_rope && ext->pso_mla_compress_scatter && ext->pso_mla_absorbed_attn &&
            ext->pso_moe_router_topk && ext->pso_moe_expert_up_swiglu &&
            ext->pso_moe_sh_up_swiglu && ext->pso_moe_down_accum) ? 1 : 0;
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
        if (!ext->buf_zero_bias) {
            kont_metal_mla_moe_destroy(ext);
            return 0;
        }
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
                kont_metal_mla_moe_destroy(ext);
                return 0;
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
                kont_metal_mla_moe_destroy(ext);
                return 0;
            }
            if (F_sh > 0u) {
                ml->moe_sh_gate = mla_upload_wt_or_f32(dev, &lw->wt_moe_sh_gate, lw->moe_sh_gate, F_sh, H,    &ml->dt_sh_gate, &ml->q4_off_sh_gate);
                ml->moe_sh_up   = mla_upload_wt_or_f32(dev, &lw->wt_moe_sh_up,   lw->moe_sh_up,   F_sh, H,    &ml->dt_sh_up,   &ml->q4_off_sh_up);
                ml->moe_sh_down = mla_upload_wt_or_f32(dev, &lw->wt_moe_sh_down, lw->moe_sh_down, H,    F_sh, &ml->dt_sh_down, &ml->q4_off_sh_down);
                if (!ml->moe_sh_gate || !ml->moe_sh_up || !ml->moe_sh_down) {
                    kont_metal_mla_moe_destroy(ext);
                    return 0;
                }
            }
        }
    }

    if (is_mla) {
        ext->buf_mla_q          = [dev newBufferWithLength:(size_t)B * n_h * q_hd * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_lat        = [dev newBufferWithLength:(size_t)B * L * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_qabs       = [dev newBufferWithLength:(size_t)B * n_h * r_kv * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_olat       = [dev newBufferWithLength:(size_t)B * n_h * r_kv * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_blk_scores = [dev newBufferWithLength:(size_t)B * n_h * max_b * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_mla_blk_sel    = [dev newBufferWithLength:(size_t)B * n_h * max_b * sizeof(uint8_t) options:MTLResourceStorageModeShared];
        if (!ext->buf_mla_q || !ext->buf_mla_lat || !ext->buf_mla_qabs ||
            !ext->buf_mla_olat || !ext->buf_mla_blk_scores || !ext->buf_mla_blk_sel) {
            kont_metal_mla_moe_destroy(ext);
            return 0;
        }
    }
    if (E > 0u) {
        ext->buf_moe_top_idx = [dev newBufferWithLength:(size_t)B * K * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_top_w   = [dev newBufferWithLength:(size_t)B * K * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_probs   = [dev newBufferWithLength:(size_t)B * E * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_sel     = [dev newBufferWithLength:(size_t)B * E * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_used    = [dev newBufferWithLength:(size_t)B * E * sizeof(uint8_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_hb      = [dev newBufferWithLength:(size_t)B * K * F_exp * sizeof(float) options:MTLResourceStorageModeShared];
        if (!ext->buf_moe_top_idx || !ext->buf_moe_top_w || !ext->buf_moe_probs ||
            !ext->buf_moe_sel || !ext->buf_moe_used || !ext->buf_moe_hb) {
            kont_metal_mla_moe_destroy(ext);
            return 0;
        }
    }
    ext->buf_sh_hb = [dev newBufferWithLength:(F_sh > 0u ? (size_t)B * F_sh * sizeof(float) : 16u)
                                      options:MTLResourceStorageModeShared];
    if (!ext->buf_sh_hb) {
        kont_metal_mla_moe_destroy(ext);
        return 0;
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
    ext->pso_mla_q_rope = nil; ext->pso_mla_compress_scatter = nil; ext->pso_mla_absorbed_attn = nil;
    ext->pso_moe_router_topk = nil; ext->pso_moe_expert_up_swiglu = nil;
    ext->pso_moe_sh_up_swiglu = nil; ext->pso_moe_down_accum = nil;
    ext->buf_mla_q = nil; ext->buf_mla_lat = nil; ext->buf_mla_qabs = nil; ext->buf_mla_olat = nil;
    ext->buf_mla_blk_scores = nil; ext->buf_mla_blk_sel = nil;
    ext->buf_moe_top_idx = nil; ext->buf_moe_top_w = nil; ext->buf_moe_probs = nil;
    ext->buf_moe_sel = nil; ext->buf_moe_used = nil; ext->buf_moe_hb = nil;
    ext->buf_sh_hb = nil; ext->buf_zero_bias = nil;
    free(ext);
}

static void encode_typed_proj_0ulp(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                   kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K) {
    if (w_dt == KONT_DTYPE_BF16 || w_dt == KONT_DTYPE_FP8_E4M3 ||
        w_dt == KONT_DTYPE_Q8_0 || w_dt == KONT_DTYPE_Q4_K_M || w_dt == KONT_DTYPE_Q6_K) {
        kont_metal_encode_gemm_ext(rt, enc, bufA, bufW, bufC, w_dt, B, N, K);
        return;
    }
    if (w_dt == KONT_DTYPE_Q4_0) {
        host_q4_gemm_params_t p = { (uint64_t)kont_q4_qs_bytes(N, K), B, N, K, 0u };
        [enc setComputePipelineState:rt->pso_gemm_q4_8x32];
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        return;
    }
    if (w_dt == KONT_DTYPE_F16) {
        host_gemm_params_t p = { B, N, K };
        [enc setComputePipelineState:rt->pso_gemm_f16_8x32];
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        return;
    }
    host_gemm_params_t gp = { B, N, K };
    [enc setComputePipelineState:rt->pso_gemm_0ulp];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:&gp length:sizeof(gp) atIndex:3];
    [enc dispatchThreads:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
}

/* Single-source-of-truth 0-ULP Metal Quantized Sparse MoE FFN layer encoder (MLA & GQA). */
void kont_metal_encode_moe_ffn_layer(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                     id<MTLComputeCommandEncoder> enc,
                                     uint32_t layer_idx, uint32_t B) {
    (void)rt;
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)mc->mla_moe_ext;
    const kont_model_t *m = mc->model;
    const uint32_t H = m->hidden_dim;
    kont_metal_mla_layer_t *ml = &ext->layers[layer_idx];

    host_moe_params_t moep = {
        ml->q4_off_router, ml->q4_off_gate, ml->q4_off_up, ml->q4_off_down,
        ml->q4_off_sh_gate, ml->q4_off_sh_up, ml->q4_off_sh_down,
        B, H, m->n_routed_experts, m->n_experts_per_tok,
        m->moe_ffn_dim, m->shared_ffn_dim, m->moe_norm_topk_prob, m->moe_routing_kind,
        ml->dt_router, ml->dt_gate, ml->dt_up, ml->dt_down,
        ml->dt_sh_gate, ml->dt_sh_up, ml->dt_sh_down, 0u
    };
    [enc setComputePipelineState:ext->pso_moe_router_topk];
    [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
    [enc setBuffer:ml->moe_router offset:0 atIndex:1];
    [enc setBuffer:ml->moe_router_bias offset:0 atIndex:2];
    [enc setBuffer:ext->buf_moe_top_idx offset:0 atIndex:3];
    [enc setBuffer:ext->buf_moe_top_w offset:0 atIndex:4];
    [enc setBuffer:ext->buf_moe_probs offset:0 atIndex:5];
    [enc setBuffer:ext->buf_moe_sel offset:0 atIndex:6];
    [enc setBuffer:ext->buf_moe_used offset:0 atIndex:7];
    [enc setBytes:&moep length:sizeof(moep) atIndex:8];
    [enc dispatchThreads:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];

    [enc setComputePipelineState:ext->pso_moe_expert_up_swiglu];
    [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
    [enc setBuffer:ml->moe_w_gate offset:0 atIndex:1];
    [enc setBuffer:ml->moe_w_up offset:0 atIndex:2];
    [enc setBuffer:ext->buf_moe_top_idx offset:0 atIndex:3];
    [enc setBuffer:ext->buf_moe_hb offset:0 atIndex:4];
    [enc setBytes:&moep length:sizeof(moep) atIndex:5];
    [enc dispatchThreads:MTLSizeMake(m->moe_ffn_dim, m->n_experts_per_tok, B)
         threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];

    if (m->shared_ffn_dim > 0u && ml->moe_sh_gate && ml->moe_sh_up && ml->moe_sh_down) {
        [enc setComputePipelineState:ext->pso_moe_sh_up_swiglu];
        [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
        [enc setBuffer:ml->moe_sh_gate offset:0 atIndex:1];
        [enc setBuffer:ml->moe_sh_up offset:0 atIndex:2];
        [enc setBuffer:ext->buf_sh_hb offset:0 atIndex:3];
        [enc setBytes:&moep length:sizeof(moep) atIndex:4];
        [enc dispatchThreads:MTLSizeMake(m->shared_ffn_dim, B, 1)
             threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
    }

    [enc setComputePipelineState:ext->pso_moe_down_accum];
    [enc setBuffer:ext->buf_moe_hb offset:0 atIndex:0];
    [enc setBuffer:ml->moe_w_down offset:0 atIndex:1];
    [enc setBuffer:ext->buf_moe_top_idx offset:0 atIndex:2];
    [enc setBuffer:ext->buf_moe_top_w offset:0 atIndex:3];
    [enc setBuffer:ext->buf_sh_hb offset:0 atIndex:4];
    [enc setBuffer:(ml->moe_sh_down ? ml->moe_sh_down : mc->dummy_bias) offset:0 atIndex:5];
    [enc setBuffer:mc->buf_X offset:0 atIndex:6];
    [enc setBytes:&moep length:sizeof(moep) atIndex:7];
    [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
}

void kont_metal_encode_mla_moe_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                      kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                      uint32_t B, int32_t compute_logits) {
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)mc->mla_moe_ext;
    const kont_model_t *m = mc->model;
    const uint32_t H = m->hidden_dim;
    const uint32_t F = m->ffn_dim;
    const uint32_t kv_dt = kont_model_kv_dtype(m);
    const uint32_t slot_b = kont_mla_slot_bytes(m->mla_latent_dim, kv_dt);

    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        kont_metal_layer_t *bl = &mc->layers[l];
        kont_metal_mla_layer_t *ml = &ext->layers[l];

        /* 1. Attention RMSNorm: X -> XB */
        {
            host_rms_params_t rp = { B, H, m->rms_eps };
            [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
            [enc setBuffer:mc->buf_X offset:0 atIndex:0];
            [enc setBuffer:bl->rms_att offset:0 atIndex:1];
            [enc setBuffer:mc->buf_XB offset:0 atIndex:2];
            [enc setBytes:&rp length:sizeof(rp) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }

        host_mla_params_t mp = {
            ml->q4_off_q, ml->q4_off_dkv, ml->q4_off_kr, ml->q4_off_uk, ml->q4_off_uv,
            B, H, m->n_heads, m->mla_kv_lora_rank, m->mla_qk_nope_dim, m->mla_qk_rope_dim,
            m->mla_v_head_dim, m->mla_latent_dim, m->n_layers, l, m->tokens_per_block,
            mc->max_blocks_per_seq, mc->arena->bytes_per_block, slot_b, kv_dt,
            m->rope_neox, m->mla_sparse_topk_blocks,
            ml->dt_q, ml->dt_dkv, ml->dt_kr, ml->dt_uk, ml->dt_uv,
            m->rope_theta, m->rms_eps, 0u
        };

        /* 2. MLA Q + RoPE */
        [enc setComputePipelineState:ext->pso_mla_q_rope];
        [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
        [enc setBuffer:ml->w_q offset:0 atIndex:1];
        [enc setBuffer:slot->buf_positions offset:0 atIndex:2];
        [enc setBuffer:ext->buf_mla_q offset:0 atIndex:3];
        [enc setBytes:&mp length:sizeof(mp) atIndex:4];
        [enc dispatchThreads:MTLSizeMake(m->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];

        /* 3. MLA Compress & Scatter [c_KV | k_pe] into COW slab */
        [enc setComputePipelineState:ext->pso_mla_compress_scatter];
        [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
        [enc setBuffer:ml->w_dkv offset:0 atIndex:1];
        [enc setBuffer:ml->kv_norm offset:0 atIndex:2];
        [enc setBuffer:ml->w_kr offset:0 atIndex:3];
        [enc setBuffer:slot->buf_positions offset:0 atIndex:4];
        [enc setBuffer:slot->buf_page_table offset:0 atIndex:5];
        [enc setBuffer:mc->slab_buf offset:0 atIndex:6];
        [enc setBuffer:ext->buf_mla_lat offset:0 atIndex:7];
        [enc setBytes:&mp length:sizeof(mp) atIndex:8];
        [enc dispatchThreads:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];

        if (!compute_logits && l + 1u == m->n_layers) break;

        /* 4. Weight-Absorbed MLA / DSA Sparse-MLA Attention -> XB */
        [enc setComputePipelineState:ext->pso_mla_absorbed_attn];
        [enc setBuffer:ext->buf_mla_q offset:0 atIndex:0];
        [enc setBuffer:ml->w_uk offset:0 atIndex:1];
        [enc setBuffer:ml->w_uv offset:0 atIndex:2];
        [enc setBuffer:slot->buf_positions offset:0 atIndex:3];
        [enc setBuffer:slot->buf_page_table offset:0 atIndex:4];
        [enc setBuffer:mc->slab_buf offset:0 atIndex:5];
        [enc setBuffer:mc->buf_XB offset:0 atIndex:6];
        [enc setBuffer:ext->buf_mla_qabs offset:0 atIndex:7];
        [enc setBuffer:ext->buf_mla_olat offset:0 atIndex:8];
        [enc setBuffer:ext->buf_mla_blk_scores offset:0 atIndex:9];
        [enc setBuffer:ext->buf_mla_blk_sel offset:0 atIndex:10];
        [enc setBytes:&mp length:sizeof(mp) atIndex:11];
        [enc dispatchThreads:MTLSizeMake(m->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];

        /* 5. Quantized O-Proj (0-ULP) + Fused Residual Add + FFN RMSNorm */
        encode_typed_proj_0ulp(rt, enc, mc->buf_XB, bl->wo, mc->buf_XB2, bl->wo_dt, B, H, H);
        {
            host_rms_params_t rp = { B, H, m->rms_eps };
            [enc setComputePipelineState:rt->pso_residual_add_rmsnorm_0ulp];
            [enc setBuffer:mc->buf_X offset:0 atIndex:0];
            [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
            [enc setBuffer:bl->rms_ffn offset:0 atIndex:2];
            [enc setBuffer:mc->buf_XB offset:0 atIndex:3];
            [enc setBytes:&rp length:sizeof(rp) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }

        /* 6. Quantized Sparse MoE FFN OR Dense SwiGLU FFN */
        if (m->n_routed_experts > 0u && ml->moe_router) {
            kont_metal_encode_moe_ffn_layer(rt, mc, enc, l, B);
        } else {
            encode_typed_proj_0ulp(rt, enc, mc->buf_XB, bl->w_gate, mc->buf_HB,  bl->w_gate_dt, B, F, H);
            encode_typed_proj_0ulp(rt, enc, mc->buf_XB, bl->w_up,   mc->buf_HB2, bl->w_up_dt,   B, F, H);
            uint32_t bf_len = B * F;
            [enc setComputePipelineState:rt->pso_swiglu];
            [enc setBuffer:mc->buf_HB offset:0 atIndex:0];
            [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
            [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

            encode_typed_proj_0ulp(rt, enc, mc->buf_HB, bl->w_down, mc->buf_XB2, bl->w_down_dt, B, H, F);
            uint32_t bh_len = B * H;
            [enc setComputePipelineState:rt->pso_residual_add];
            [enc setBuffer:mc->buf_X offset:0 atIndex:0];
            [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
            [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }
    }

    if (compute_logits) {
        host_rms_params_t rp = { B, H, m->rms_eps };
        [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
        [enc setBuffer:mc->buf_X offset:0 atIndex:0];
        [enc setBuffer:mc->rms_final offset:0 atIndex:1];
        [enc setBuffer:mc->buf_XB offset:0 atIndex:2];
        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
