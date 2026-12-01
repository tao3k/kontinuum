/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 0-ULP Execution Extension for Orthogonal Frontier
 * Primitives: MLA / DSA Sparse-MLA (`KONT_STATE_MLA_LATENT`) and Sparse MoE
 * (Softmax & Sigmoid + Aux-Free Bias), composable with both MLA and GQA
 * (ADR-0018; Quint Spec #26; Lean Thms 87--92).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "shaders_mla_moe.h"

#include <stdlib.h>
#include <string.h>

typedef struct {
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
} host_moe_params_t;

typedef struct {
    id<MTLBuffer> w_q;
    id<MTLBuffer> w_dkv;
    id<MTLBuffer> kv_norm;
    id<MTLBuffer> w_kr;
    id<MTLBuffer> w_uk;
    id<MTLBuffer> w_uv;
    id<MTLBuffer> moe_router;
    id<MTLBuffer> moe_router_bias;
    id<MTLBuffer> moe_w_gate;
    id<MTLBuffer> moe_w_up;
    id<MTLBuffer> moe_w_down;
    id<MTLBuffer> moe_sh_gate;
    id<MTLBuffer> moe_sh_up;
    id<MTLBuffer> moe_sh_down;
} kont_metal_mla_layer_t;

typedef struct {
    uint32_t                    n_layers;
    id<MTLComputePipelineState> pso_mla_q_rope;
    id<MTLComputePipelineState> pso_mla_compress_scatter;
    id<MTLComputePipelineState> pso_mla_absorbed_attn;
    id<MTLComputePipelineState> pso_moe_router_topk;
    id<MTLComputePipelineState> pso_moe_expert_up_swiglu;
    id<MTLComputePipelineState> pso_moe_down_accum;
    kont_metal_mla_layer_t     *layers;
    /* Dynamically sized MLA + DSA device scratch (zero fixed stack caps) */
    id<MTLBuffer>               buf_mla_q;
    id<MTLBuffer>               buf_mla_lat;
    id<MTLBuffer>               buf_mla_qabs;
    id<MTLBuffer>               buf_mla_olat;
    id<MTLBuffer>               buf_mla_blk_scores;
    id<MTLBuffer>               buf_mla_blk_sel;
    /* Dynamically sized Sparse MoE device scratch (unbounded E and K) */
    id<MTLBuffer>               buf_moe_top_idx;
    id<MTLBuffer>               buf_moe_top_w;
    id<MTLBuffer>               buf_moe_probs;
    id<MTLBuffer>               buf_moe_sel;
    id<MTLBuffer>               buf_moe_used;
    id<MTLBuffer>               buf_moe_hb;
    id<MTLBuffer>               buf_sh_hb;
    id<MTLBuffer>               buf_sh_hb2;
    id<MTLBuffer>               buf_zero_bias;
} kont_metal_mla_moe_ext_t;

static id<MTLBuffer> mla_upload_f32(id<MTLDevice> dev, const float *ptr, size_t count) {
    if (!ptr || count == 0u) return nil;
    return [dev newBufferWithBytes:ptr length:count * sizeof(float) options:MTLResourceStorageModeShared];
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
    ext->pso_moe_down_accum       = kont_metal_compile_pso(dev, lib, @"kont_msl_moe_down_accum_0ulp");
    return (ext->pso_mla_q_rope && ext->pso_mla_compress_scatter && ext->pso_mla_absorbed_attn &&
            ext->pso_moe_router_topk && ext->pso_moe_expert_up_swiglu && ext->pso_moe_down_accum) ? 1 : 0;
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
            ml->w_q     = mla_upload_f32(dev, lw->mla_w_q,     (size_t)n_h * q_hd * H);
            ml->w_dkv   = mla_upload_f32(dev, lw->mla_w_dkv,   (size_t)r_kv * H);
            ml->kv_norm = mla_upload_f32(dev, lw->mla_kv_norm, (size_t)r_kv);
            ml->w_kr    = mla_upload_f32(dev, lw->mla_w_kr,    (size_t)d_rp * H);
            ml->w_uk    = mla_upload_f32(dev, lw->mla_w_uk,    (size_t)n_h * d_np * r_kv);
            ml->w_uv    = mla_upload_f32(dev, lw->mla_w_uv,    (size_t)n_h * d_v  * r_kv);
            if (!ml->w_q || !ml->w_dkv || !ml->kv_norm || !ml->w_kr || !ml->w_uk || !ml->w_uv) {
                kont_metal_mla_moe_destroy(ext);
                return 0;
            }
        }
        if (E > 0u) {
            ml->moe_router      = mla_upload_f32(dev, lw->moe_router, (size_t)E * H);
            ml->moe_router_bias = lw->moe_router_bias
                                ? mla_upload_f32(dev, lw->moe_router_bias, (size_t)E)
                                : ext->buf_zero_bias;
            ml->moe_w_gate      = mla_upload_f32(dev, lw->moe_w_gate, (size_t)E * F_exp * H);
            ml->moe_w_up        = mla_upload_f32(dev, lw->moe_w_up,   (size_t)E * F_exp * H);
            ml->moe_w_down      = mla_upload_f32(dev, lw->moe_w_down, (size_t)E * H * F_exp);
            if (!ml->moe_router || !ml->moe_router_bias ||
                !ml->moe_w_gate || !ml->moe_w_up || !ml->moe_w_down) {
                kont_metal_mla_moe_destroy(ext);
                return 0;
            }
            if (F_sh > 0u) {
                ml->moe_sh_gate = mla_upload_f32(dev, lw->moe_sh_gate, (size_t)F_sh * H);
                ml->moe_sh_up   = mla_upload_f32(dev, lw->moe_sh_up,   (size_t)F_sh * H);
                ml->moe_sh_down = mla_upload_f32(dev, lw->moe_sh_down, (size_t)H * F_sh);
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
    if (F_sh > 0u) {
        ext->buf_sh_hb  = [dev newBufferWithLength:(size_t)B * F_sh * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_sh_hb2 = [dev newBufferWithLength:(size_t)B * F_sh * sizeof(float) options:MTLResourceStorageModeShared];
    } else {
        ext->buf_sh_hb  = [dev newBufferWithLength:16u options:MTLResourceStorageModeShared];
        ext->buf_sh_hb2 = [dev newBufferWithLength:16u options:MTLResourceStorageModeShared];
    }
    if (!ext->buf_sh_hb || !ext->buf_sh_hb2) {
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
    ext->pso_moe_router_topk = nil; ext->pso_moe_expert_up_swiglu = nil; ext->pso_moe_down_accum = nil;
    ext->buf_mla_q = nil; ext->buf_mla_lat = nil; ext->buf_mla_qabs = nil; ext->buf_mla_olat = nil;
    ext->buf_mla_blk_scores = nil; ext->buf_mla_blk_sel = nil;
    ext->buf_moe_top_idx = nil; ext->buf_moe_top_w = nil; ext->buf_moe_probs = nil;
    ext->buf_moe_sel = nil; ext->buf_moe_used = nil; ext->buf_moe_hb = nil;
    ext->buf_sh_hb = nil; ext->buf_sh_hb2 = nil; ext->buf_zero_bias = nil;
    free(ext);
}

/* Single-source-of-truth 0-ULP Metal Sparse MoE FFN layer encoder (shared by MLA and GQA). */
void kont_metal_encode_moe_ffn_layer(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                     id<MTLComputeCommandEncoder> enc,
                                     uint32_t layer_idx, uint32_t B) {
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)mc->mla_moe_ext;
    const kont_model_t *m = mc->model;
    const uint32_t H = m->hidden_dim;
    kont_metal_mla_layer_t *ml = &ext->layers[layer_idx];

    host_moe_params_t moep = {
        B, H, m->n_routed_experts, m->n_experts_per_tok,
        m->moe_ffn_dim, m->shared_ffn_dim, m->moe_norm_topk_prob, m->moe_routing_kind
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
        host_gemm_params_t gsh = { B, m->shared_ffn_dim, H };
        [enc setComputePipelineState:rt->pso_gemm_0ulp];
        [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
        [enc setBuffer:ml->moe_sh_gate offset:0 atIndex:1];
        [enc setBuffer:ext->buf_sh_hb offset:0 atIndex:2];
        [enc setBytes:&gsh length:sizeof(gsh) atIndex:3];
        [enc dispatchThreads:MTLSizeMake(m->shared_ffn_dim, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setBuffer:ml->moe_sh_up offset:0 atIndex:1];
        [enc setBuffer:ext->buf_sh_hb2 offset:0 atIndex:2];
        [enc dispatchThreads:MTLSizeMake(m->shared_ffn_dim, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        uint32_t sh_len = B * m->shared_ffn_dim;
        [enc setComputePipelineState:rt->pso_swiglu];
        [enc setBuffer:ext->buf_sh_hb offset:0 atIndex:0];
        [enc setBuffer:ext->buf_sh_hb2 offset:0 atIndex:1];
        [enc setBytes:&sh_len length:sizeof(sh_len) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(sh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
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
            B, H, m->n_heads, m->mla_kv_lora_rank, m->mla_qk_nope_dim, m->mla_qk_rope_dim,
            m->mla_v_head_dim, m->mla_latent_dim, m->n_layers, l, m->tokens_per_block,
            mc->max_blocks_per_seq, mc->arena->bytes_per_block, slot_b, kv_dt,
            m->rope_neox, m->mla_sparse_topk_blocks, m->rope_theta, m->rms_eps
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

        /* 5. O-Proj (F32 0-ULP) + Fused Residual Add + FFN RMSNorm */
        {
            host_gemm_params_t gp = { B, H, H };
            [enc setComputePipelineState:rt->pso_gemm_0ulp];
            [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
            [enc setBuffer:bl->wo offset:0 atIndex:1];
            [enc setBuffer:mc->buf_XB2 offset:0 atIndex:2];
            [enc setBytes:&gp length:sizeof(gp) atIndex:3];
            [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        }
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

        /* 6. Sparse MoE FFN OR Dense SwiGLU FFN */
        if (m->n_routed_experts > 0u && ml->moe_router) {
            kont_metal_encode_moe_ffn_layer(rt, mc, enc, l, B);
        } else {
            host_gemm_params_t gf = { B, F, H };
            [enc setComputePipelineState:rt->pso_gemm_0ulp];
            [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
            [enc setBuffer:bl->w_gate offset:0 atIndex:1];
            [enc setBuffer:mc->buf_HB offset:0 atIndex:2];
            [enc setBytes:&gf length:sizeof(gf) atIndex:3];
            [enc dispatchThreads:MTLSizeMake(F, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

            [enc setBuffer:bl->w_up offset:0 atIndex:1];
            [enc setBuffer:mc->buf_HB2 offset:0 atIndex:2];
            [enc dispatchThreads:MTLSizeMake(F, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

            uint32_t bf_len = B * F;
            [enc setComputePipelineState:rt->pso_swiglu];
            [enc setBuffer:mc->buf_HB offset:0 atIndex:0];
            [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
            [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

            host_gemm_params_t gd = { B, H, F };
            [enc setComputePipelineState:rt->pso_gemm_0ulp];
            [enc setBuffer:mc->buf_HB offset:0 atIndex:0];
            [enc setBuffer:bl->w_down offset:0 atIndex:1];
            [enc setBuffer:mc->buf_XB2 offset:0 atIndex:2];
            [enc setBytes:&gd length:sizeof(gd) atIndex:3];
            [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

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
