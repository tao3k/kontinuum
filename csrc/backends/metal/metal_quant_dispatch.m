/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Multi-Quant Weight Uploader, Qwen3 QK-Norm & Extended 0-ULP GEMM
 * Dispatch (`BF16`, `FP8_E4M3`, `Q8_0`, `Q4_K_M`, `Q6_K`, mixed-quant GGUF).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static id<MTLBuffer> wrap_or_copy(id<MTLDevice> dev, const void *src, size_t nbytes) {
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz >= 4096 && (((uintptr_t)src) & (page_sz - 1u)) == 0 && nbytes > 0) {
        size_t aligned_len = (nbytes + page_sz - 1u) & ~(page_sz - 1u);
        id<MTLBuffer> buf = [dev newBufferWithBytesNoCopy:(void *)src
                                                   length:aligned_len
                                                  options:MTLResourceStorageModeShared
                                              deallocator:nil];
        if (buf) return buf;
    }
    return [dev newBufferWithBytes:src length:nbytes options:MTLResourceStorageModeShared];
}

id<MTLBuffer> kont_metal_pack_fp8_block_scaled(id<MTLDevice> dev,
                                               const kont_weight_tensor_t *wt,
                                               uint64_t *scale_off_out) {
    if (scale_off_out) *scale_off_out = 0ULL;
    if (!dev || !wt || !wt->data || wt->byte_len == 0u) return nil;
    if (wt->dtype != KONT_DTYPE_FP8_E4M3 || !wt->scale_inv ||
        wt->scale_block_r == 0u || wt->scale_block_c == 0u || wt->scale_cols == 0u) {
        return wrap_or_copy(dev, wt->data, wt->byte_len);
    }
    uint32_t srows = (wt->rows + wt->scale_block_r - 1u) / wt->scale_block_r;
    size_t scale_bytes = (size_t)srows * (size_t)wt->scale_cols * sizeof(float);
    size_t aligned_fp8 = (wt->byte_len + 15u) & ~(size_t)15u;
    size_t total = aligned_fp8 + 16u + scale_bytes;
    id<MTLBuffer> buf = [dev newBufferWithLength:total options:MTLResourceStorageModeShared];
    if (!buf) return nil;
    uint8_t *dst = (uint8_t *)buf.contents;
    memcpy(dst, wt->data, wt->byte_len);
    if (aligned_fp8 > wt->byte_len) memset(dst + wt->byte_len, 0, aligned_fp8 - wt->byte_len);
    uint32_t meta[4] = { wt->scale_block_r, wt->scale_block_c, wt->scale_cols, 0u };
    memcpy(dst + aligned_fp8, meta, sizeof(meta));
    memcpy(dst + aligned_fp8 + 16u, wt->scale_inv, scale_bytes);
    if (scale_off_out) *scale_off_out = (uint64_t)aligned_fp8;
    return buf;
}

static id<MTLBuffer> upload_wt_or_legacy(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m,
                                         const kont_weight_tensor_t *wt,
                                         const float *w_f32, const uint16_t *w_f16, const uint8_t *w_q4,
                                         uint32_t rows, uint32_t cols, int allow_q2t_inplace,
                                         kont_dtype_t *dt_out, uint64_t *scale_off_out, uint64_t *buf_off_out) {
    if (scale_off_out) *scale_off_out = 0ULL;
    if (buf_off_out)   *buf_off_out   = 0ULL;
    if (wt && wt->data && wt->byte_len > 0u) {
        *dt_out = wt->dtype;
        if (allow_q2t_inplace && m->weight_mem_mode != 1u && m->weight_mem_mode != 3u &&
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
    if (m->weight_dtype == (uint32_t)KONT_DTYPE_Q4_0) {
        *dt_out = KONT_DTYPE_Q4_0;
        return kont_metal_wrap_mmap_or_copy(dev, mc, w_q4, kont_q4_matrix_bytes(rows, cols), buf_off_out);
    }
    if (m->weight_dtype == (uint32_t)KONT_DTYPE_F16) {
        *dt_out = KONT_DTYPE_F16;
        return kont_metal_wrap_mmap_or_copy(dev, mc, w_f16, (size_t)rows * cols * sizeof(uint16_t), buf_off_out);
    }
    *dt_out = KONT_DTYPE_F32;
    return kont_metal_wrap_mmap_or_copy(dev, mc, w_f32, (size_t)rows * cols * sizeof(float), buf_off_out);
}

static int upload_dense_ffn_weights(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m,
                                    const kont_layer_weights_t *lw, kont_metal_layer_t *ml) {
    if (m->n_routed_experts != 0u) return 1;
    ml->w_gate = upload_wt_or_legacy(dev, mc, m, &lw->wt_gate, lw->w_gate, lw->w_gate_f16, lw->w_gate_q4, m->ffn_dim,    m->hidden_dim, 1, &ml->w_gate_dt, &ml->w_gate_scale_off, &ml->w_gate_off);
    ml->w_up   = upload_wt_or_legacy(dev, mc, m, &lw->wt_up,   lw->w_up,   lw->w_up_f16,   lw->w_up_q4,   m->ffn_dim,    m->hidden_dim, 1, &ml->w_up_dt,   &ml->w_up_scale_off,   &ml->w_up_off);
    ml->w_down = upload_wt_or_legacy(dev, mc, m, &lw->wt_down, lw->w_down, lw->w_down_f16, lw->w_down_q4, m->hidden_dim, m->ffn_dim,    1, &ml->w_down_dt, &ml->w_down_scale_off, &ml->w_down_off);
    return (ml->w_gate && ml->w_up && ml->w_down) ? 1 : 0;
}

int kont_metal_upload_model_weights(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m) {
    kont_metal_mmap_weights_init(dev, mc, m);
    mc->rms_final = kont_metal_wrap_mmap_or_copy(dev, mc, m->rms_final, (size_t)m->hidden_dim * sizeof(float), &mc->rms_final_off);
    mc->tok_embed = upload_wt_or_legacy(dev, mc, m, &m->wt_tok_embed,
                                        m->tok_embed, m->tok_embed_f16, m->tok_embed_q4,
                                        m->vocab_size, m->hidden_dim, 0, &mc->tok_embed_dt,
                                        &mc->tok_embed_scale_off, &mc->tok_embed_off);
    int tied = (m->tie_word_embeddings &&
                ((m->wt_tok_embed.data && m->wt_lm_head.data == m->wt_tok_embed.data) ||
                 (m->tok_embed_f16 && m->lm_head_f16 == m->tok_embed_f16) ||
                 (m->tok_embed_q4 && m->lm_head_q4 == m->tok_embed_q4)));
    if (tied) {
        mc->lm_head           = mc->tok_embed;
        mc->lm_head_dt        = mc->tok_embed_dt;
        mc->lm_head_scale_off = mc->tok_embed_scale_off;
        mc->lm_head_off       = mc->tok_embed_off;
    } else {
        mc->lm_head = upload_wt_or_legacy(dev, mc, m, &m->wt_lm_head,
                                          m->lm_head, m->lm_head_f16, m->lm_head_q4,
                                          m->vocab_size, m->hidden_dim, 1, &mc->lm_head_dt,
                                          &mc->lm_head_scale_off, &mc->lm_head_off);
    }
    mc->layers = (kont_metal_layer_t *)calloc(m->n_layers, sizeof(kont_metal_layer_t));
    if (!mc->tok_embed || !mc->rms_final || !mc->lm_head || !mc->layers || !mc->dummy_bias) return 0;

    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        kont_metal_layer_t *ml = &mc->layers[l];
        const uint32_t hd_l     = kont_model_layer_head_dim(m, l);
        const uint32_t q_dim_l  = kont_model_layer_q_dim(m, l);
        const uint32_t kv_dim_l = kont_model_layer_kv_dim(m, l);
        const uint32_t k_eq_v_l = kont_model_layer_k_eq_v(m, l);
        ml->rms_att       = kont_metal_wrap_mmap_or_copy(dev, mc, lw->rms_att, (size_t)m->hidden_dim * sizeof(float), &ml->rms_att_off);
        ml->rms_ffn       = kont_metal_wrap_mmap_or_copy(dev, mc, lw->rms_ffn, (size_t)m->hidden_dim * sizeof(float), &ml->rms_ffn_off);
        ml->q_norm        = lw->q_norm        ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->q_norm,        (size_t)hd_l * sizeof(float),          &ml->q_norm_off)        : nil;
        ml->k_norm        = lw->k_norm        ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->k_norm,        (size_t)hd_l * sizeof(float),          &ml->k_norm_off)        : nil;
        ml->v_norm        = lw->v_norm        ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->v_norm,        (size_t)hd_l * sizeof(float),          &ml->v_norm_off)        : nil;
        ml->post_att_norm = lw->post_att_norm ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->post_att_norm, (size_t)m->hidden_dim * sizeof(float), &ml->post_att_norm_off) : nil;
        ml->post_ffn_norm = lw->post_ffn_norm ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->post_ffn_norm, (size_t)m->hidden_dim * sizeof(float), &ml->post_ffn_norm_off) : nil;
        const uint32_t wq_rows = m->has_attn_q_gate ? (2u * q_dim_l) : q_dim_l;
        ml->bq = lw->bq ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->bq, (size_t)q_dim_l  * sizeof(float), &ml->bq_off) : mc->dummy_bias;
        ml->bk = lw->bk ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->bk, (size_t)kv_dim_l * sizeof(float), &ml->bk_off) : mc->dummy_bias;
        ml->bv = lw->bv ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->bv, (size_t)kv_dim_l * sizeof(float), &ml->bv_off) : mc->dummy_bias;

        const int is_ssm_layer = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
                                  m->layer_kinds &&
                                  m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        const uint32_t wo_cols = is_ssm_layer ? (m->ssm_n_heads * m->ssm_head_v_dim) : q_dim_l;
        ml->wo = upload_wt_or_legacy(dev, mc, m, &lw->wt_o, lw->wo, lw->wo_f16, lw->wo_q4, m->hidden_dim, wo_cols, 1, &ml->wo_dt, &ml->wo_scale_off, &ml->wo_off);
        if (!upload_dense_ffn_weights(dev, mc, m, lw, ml)) return 0;
        if (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT || is_ssm_layer) {
            if (!ml->rms_att || !ml->rms_ffn || !ml->wo) return 0;
            continue;
        }
        ml->wq = upload_wt_or_legacy(dev, mc, m, &lw->wt_q, lw->wq, lw->wq_f16, lw->wq_q4, wq_rows,  m->hidden_dim, 1, &ml->wq_dt, &ml->wq_scale_off, &ml->wq_off);
        ml->wk = upload_wt_or_legacy(dev, mc, m, &lw->wt_k, lw->wk, lw->wk_f16, lw->wk_q4, kv_dim_l, m->hidden_dim, 1, &ml->wk_dt, &ml->wk_scale_off, &ml->wk_off);
        if (k_eq_v_l && !lw->wv && !lw->wv_f16 && !lw->wv_q4 && !lw->wt_v.data) {
            ml->wv           = ml->wk;
            ml->wv_dt        = ml->wk_dt;
            ml->wv_off       = ml->wk_off;
            ml->wv_scale_off = ml->wk_scale_off;
        } else {
            ml->wv = upload_wt_or_legacy(dev, mc, m, &lw->wt_v, lw->wv, lw->wv_f16, lw->wv_q4, kv_dim_l, m->hidden_dim, 1, &ml->wv_dt, &ml->wv_scale_off, &ml->wv_off);
        }
        if (!ml->rms_att || !ml->rms_ffn || !ml->wq || !ml->wk || !ml->wv || !ml->wo) return 0;
    }
    if (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT ||
        m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT ||
        m->n_routed_experts > 0u) {
        if (!kont_metal_mla_moe_init(dev, mc, m)) return 0;
    }
    if (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT) {
        if (!kont_metal_ssm_pool_bind(dev, mc, m)) return 0;
        if (!kont_metal_hybrid_ssm_init(dev, mc, m)) return 0;
    }
    if (m->weight_mem_mode == 3u) {
        (void)kont_metal_q2t_mmap_init(dev, mc, m);
    }
    kont_metal_q2t_finish_upload(mc);
    return 1;
}

void kont_metal_encode_embed(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                             kont_metal_ctx_t *mc, id<MTLBuffer> buf_in_tokens,
                             uint32_t B, uint32_t H, uint32_t V) {
    [enc setBuffer:mc->tok_embed offset:(NSUInteger)mc->tok_embed_off atIndex:0];
    [enc setBuffer:buf_in_tokens offset:0 atIndex:1];
    [enc setBuffer:mc->buf_X     offset:0 atIndex:2];
    if (mc->tok_embed_dt == KONT_DTYPE_Q4_0) {
        [enc setComputePipelineState:rt->pso_embed_q4];
        host_q4_embed_params_t qep = {(uint64_t)kont_q4_qs_bytes(V, H), B, H};
        [enc setBytes:&qep length:sizeof(qep) atIndex:3];
    } else if (mc->tok_embed_dt == KONT_DTYPE_FP8_E4M3) {
        [enc setComputePipelineState:rt->pso_embed_fp8_e4m3];
        host_q4_embed_params_t qep = {mc->tok_embed_scale_off, B, H};
        [enc setBytes:&qep length:sizeof(qep) atIndex:3];
    } else {
        id<MTLComputePipelineState> pso = rt->pso_embed;
        switch (mc->tok_embed_dt) {
            case KONT_DTYPE_F16:      pso = rt->pso_embed_f16;      break;
            case KONT_DTYPE_BF16:     pso = rt->pso_embed_bf16;     break;
            case KONT_DTYPE_Q8_0:     pso = rt->pso_embed_q8_0;     break;
            case KONT_DTYPE_Q4_K_M:   pso = rt->pso_embed_q4_k;     break;
            case KONT_DTYPE_Q6_K:     pso = rt->pso_embed_q6_k;     break;
            case KONT_DTYPE_MXFP4:    pso = rt->pso_embed_mxfp4;    break;
            case KONT_DTYPE_PTQ1_0:   pso = rt->pso_embed_ptq1_0;   break;
            default:                  pso = rt->pso_embed;          break;
        }
        [enc setComputePipelineState:pso];
        host_embed_params_t ep = {B, H};
        [enc setBytes:&ep length:sizeof(ep) atIndex:3];
    }
    [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

int kont_metal_encode_gemm_ext_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                   id<MTLBuffer> bufC, kont_dtype_t w_dt, uint64_t scale_off,
                                   uint32_t B, uint32_t N, uint32_t K) {
    if (w_dt == KONT_DTYPE_PTQ1_0) {
        if (!rt || !enc || !bufA || !bufW || !bufC || B == 0u || N == 0u || K == 0u || (K % 128u) != 0u) return 0;
        if (kont_metal_ptq1_x3_encode_strict_gemm_raw(rt, enc, bufA, bufW, w_off, bufC, B, N, K)) return 1;
        uint32_t pi = (B == 1u) ? 0u : 1u;
        uint32_t bm = (pi == 0u) ? 1u : 4u;
        uint32_t bn = (pi == 0u) ? 16u : 4u; /* 2 sg x NR0 (8 for b1, 2 for b4) */
        id<MTLComputePipelineState> pso = rt->pso_ptq1_fast[pi];
        if (!pso) return 0;
        host_q4_gemm_params_t p = {kont_dtype_effective_scale_off(w_dt, scale_off, N, K), B, N, K, 0u};
        [enc setComputePipelineState:pso];
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((N + bn - 1u) / bn, (B + bm - 1u) / bm, 1)
            threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        return 1;
    }
    int ei = kont_frontier_ext_dtype_slot(w_dt);
    kont_ext_tile_plan_t tp;
    if (ei < 0 || !rt || !enc || !kont_frontier_select_ext_tile(w_dt, B, N, K, &tp)) return 0;

    /* ADR-0021, ADR-0035 & ADR-0038 (Quint #29, #43, #46; Lean Thms 100--102, 156, 168):
     * Geometry-driven 5-tile AMX dispatch + interior Direct-A `64x64` (`BK=64`, `16.0 KB`
     * TG SRAM, zero `sA` copy, 2x fewer barriers). Every tile executes identical K=0..K-1
     * step-8 `simdgroup_float8x8` MMA -> literal 0-ULP (`memcmp == 0`)! */
    id<MTLComputePipelineState> pso = rt->pso_ext_tiled[ei][tp.tile_id];
    if (tp.tile_id == (uint32_t)KONT_EXT_TILE_64X64 &&
        (B & 63u) == 0u && (N & 63u) == 0u && (K & 63u) == 0u &&
        rt->pso_ext_64x64_dirA[ei]) {
        pso = rt->pso_ext_64x64_dirA[ei];
    }
    if (!pso) return 0;

    host_q4_gemm_params_t p = {kont_dtype_effective_scale_off(w_dt, scale_off, N, K), B, N, K, 0u};
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(tp.grid_x, tp.grid_y, 1)
        threadsPerThreadgroup:MTLSizeMake(tp.tgx, 1, 1)];
    return 1;
}

int kont_metal_encode_gemm_ext_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                  id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                  kont_dtype_t w_dt, uint64_t scale_off,
                                  uint32_t B, uint32_t N, uint32_t K) {
    return kont_metal_encode_gemm_ext_off(rt, enc, bufA, bufW, 0ULL, bufC, w_dt, scale_off, B, N, K);
}

int kont_metal_encode_gemm_ext(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                               id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                               kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K) {
    return kont_metal_encode_gemm_ext_off(rt, enc, bufA, bufW, 0ULL, bufC, w_dt, 0ULL, B, N, K);
}

void kont_metal_encode_head_rmsnorm_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                        id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                        uint32_t B, uint32_t n_heads, uint32_t head_dim, float eps) {
    host_head_rms_params_t p = {B, n_heads, head_dim, eps};
    [enc setComputePipelineState:kont_metal_active_pso_head_rmsnorm(rt)];
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
    [enc setBytes:&p length:sizeof(p) atIndex:2];
    [enc dispatchThreadgroups:MTLSizeMake(n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
}

void kont_metal_encode_head_rmsnorm(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                    id<MTLBuffer> bufX, id<MTLBuffer> bufW,
                                    uint32_t B, uint32_t n_heads, uint32_t head_dim, float eps) {
    kont_metal_encode_head_rmsnorm_off(rt, enc, bufX, bufW, 0ULL, B, n_heads, head_dim, eps);
}

int kont_metal_encode_fused_gate_up_swiglu_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                              id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                              id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                              kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                              kont_dtype_t up_dt,   uint64_t up_scale_off,
                                              uint32_t B, uint32_t F, uint32_t H) {
    if (gate_dt != up_dt || B == 0u || B > 48u) return 0;
    if (kont_frontier_ext_dtype_slot(gate_dt) >= 0) {
        return kont_metal_encode_ext_fused_swiglu(rt, enc, bufA, bufWGate, bufWUp, bufHB,
                                                  gate_dt, gate_scale_off, up_dt, up_scale_off, B, F, H);
    }
    if (gate_scale_off != 0ULL || up_scale_off != 0ULL) return 0;
    return kont_metal_encode_fused_gate_up_swiglu(rt, enc, bufA, bufWGate, bufWUp, bufHB, gate_dt, B, F, H);
}

int kont_metal_encode_fused_qkv_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> bufA, id<MTLBuffer> bufWq, id<MTLBuffer> bufWk,
                                   id<MTLBuffer> bufWv, id<MTLBuffer> bufQ, id<MTLBuffer> bufK,
                                   id<MTLBuffer> bufV,
                                   kont_dtype_t q_dt, uint64_t q_scale_off,
                                   kont_dtype_t k_dt, uint64_t k_scale_off,
                                   kont_dtype_t v_dt, uint64_t v_scale_off,
                                   uint32_t B, uint32_t H, uint32_t KV) {
    if (q_dt != k_dt || k_dt != v_dt || B == 0u || B > 48u) return 0;
    if (kont_frontier_ext_dtype_slot(q_dt) >= 0) {
        id<MTLBuffer> ws[3] = { bufWq, bufWk, bufWv };
        id<MTLBuffer> cs[3] = { bufQ,  bufK,  bufV  };
        kont_dtype_t dts[3] = { q_dt,  k_dt,  v_dt  };
        uint64_t     sos[3] = { q_scale_off, k_scale_off, v_scale_off };
        uint32_t     ns[3]  = { H, KV, KV };
        return kont_metal_encode_ext_fused_multi_proj(rt, enc, bufA, 3u, ws, cs, dts, sos, ns, B, H);
    }
    if (q_scale_off != 0ULL || k_scale_off != 0ULL || v_scale_off != 0ULL) return 0;
    return kont_metal_encode_fused_qkv(rt, enc, bufA, bufWq, bufWk, bufWv, bufQ, bufK, bufV, q_dt, B, H, KV);
}

int kont_metal_encode_fused_gate_up_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                           id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                           kont_dtype_t w_dt, uint32_t B, uint32_t F, uint32_t H) {
    /* Phase I1 (Lean Theorem 47): B <= 48 stays fused; B >= 49 prefill routes to 64x64 / 64x64_dirA! */
    if (B == 0u || B > 48u) return 0;
    if (w_dt == KONT_DTYPE_F16) {
        host_gemm_params_t p = {B, F, H};
        [enc setBuffer:bufA     offset:0 atIndex:0];
        [enc setBuffer:bufWGate offset:0 atIndex:1];
        [enc setBuffer:bufWUp   offset:0 atIndex:2];
        [enc setBuffer:bufHB    offset:0 atIndex:3];
        [enc setBytes:&p length:sizeof(p) atIndex:4];
        if (B <= 32u) {
            [enc setComputePipelineState:rt->pso_fused_gate_up_swiglu_f16_8x32];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            [enc setComputePipelineState:rt->pso_fused_gate_up_swiglu_f16_16x32];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 15u) / 16u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        return 1;
    }
    if (w_dt == KONT_DTYPE_Q4_0 && (H & 31u) == 0u) {
        host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(F, H), B, F, H, 0u};
        [enc setBuffer:bufA     offset:0 atIndex:0];
        [enc setBuffer:bufWGate offset:0 atIndex:1];
        [enc setBuffer:bufWUp   offset:0 atIndex:2];
        [enc setBuffer:bufHB    offset:0 atIndex:3];
        [enc setBytes:&p length:sizeof(p) atIndex:4];
        if (B <= 16u) {
            [enc setComputePipelineState:rt->pso_fused_gate_up_swiglu_q4_8x32];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            [enc setComputePipelineState:rt->pso_fused_gate_up_swiglu_q4_32x32];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 31u) / 32u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        return 1;
    }
    return 0;
}

int kont_metal_encode_fused_qkv(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                id<MTLBuffer> bufA, id<MTLBuffer> bufWq, id<MTLBuffer> bufWk,
                                id<MTLBuffer> bufWv, id<MTLBuffer> bufQ, id<MTLBuffer> bufK,
                                id<MTLBuffer> bufV, kont_dtype_t w_dt,
                                uint32_t B, uint32_t H, uint32_t KV) {
    if (B == 0u || B > 32u) return 0;
    if (w_dt != KONT_DTYPE_F16 && !(w_dt == KONT_DTYPE_Q4_0 && (H & 31u) == 0u)) return 0;
    host_fused_qkv_params_t p = {
        (w_dt == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(H, H)  : 0ULL,
        (w_dt == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(KV, H) : 0ULL,
        B, H, KV, 0u
    };
    [enc setBuffer:bufA  offset:0 atIndex:0];
    [enc setBuffer:bufWq offset:0 atIndex:1];
    [enc setBuffer:bufWk offset:0 atIndex:2];
    [enc setBuffer:bufWv offset:0 atIndex:3];
    [enc setBuffer:bufQ  offset:0 atIndex:4];
    [enc setBuffer:bufK  offset:0 atIndex:5];
    [enc setBuffer:bufV  offset:0 atIndex:6];
    [enc setBytes:&p length:sizeof(p) atIndex:7];
    if (w_dt == KONT_DTYPE_Q4_0 && (H & 31u) == 0u && (KV & 31u) == 0u) {
        uint32_t total_tgs_x = (H + 2u * KV + 31u) / 32u;
        [enc setComputePipelineState:rt->pso_fused_qkv_q4_8x32];
        [enc dispatchThreadgroups:MTLSizeMake(total_tgs_x, (B + 7u) / 8u, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        return 1;
    }
    if (B > 8u || (w_dt == KONT_DTYPE_Q4_0 && B > 2u)) return 0;
    uint32_t total_tgs_x = (H + 7u) / 8u + 2u * ((KV + 7u) / 8u);
    [enc setComputePipelineState:(w_dt == KONT_DTYPE_Q4_0
                                  ? rt->pso_fused_qkv_q4_1sg_8x8
                                  : rt->pso_fused_qkv_f16_1sg_8x8)];
    [enc dispatchThreadgroups:MTLSizeMake(total_tgs_x, (B + 7u) / 8u, 1)
        threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    return 1;
}

int kont_metal_prepare_sparse_lm_head(kont_metal_ctx_t *mc,
                                      const kont_batch_ctx_t *bc,
                                      kont_metal_cmd_slot_t *slot,
                                      uint32_t B, uint32_t V) {
    if ((mc->lm_head_dt != KONT_DTYPE_F16 && mc->lm_head_dt != KONT_DTYPE_Q4_0) || B == 0u) return 0;
    uint32_t *sparse_ids    = (uint32_t *)slot->buf_sparse_ids.contents;
    uint32_t *sparse_counts = (uint32_t *)slot->buf_sparse_counts.contents;

    for (uint32_t b = 0u; b < B; ++b) {
        const kont_bitset_t *bs = bc->masks[b];
        if (!bs || bs->n_words < mc->mask_n_words) return 0;
        uint32_t cnt = 0u;
        for (uint32_t w = 0u; w < mc->mask_n_words; ++w) {
            cnt += (uint32_t)__builtin_popcountll(bs->words[w]);
            if (cnt > KONT_SPARSE_LM_MAX_CANDS) return 0;
        }
        if (cnt == 0u) return 0;
        uint32_t *dst = sparse_ids + (size_t)b * KONT_SPARSE_LM_MAX_CANDS;
        uint32_t out = 0u;
        for (uint32_t w = 0u; w < mc->mask_n_words; ++w) {
            uint64_t bits = bs->words[w];
            while (bits) {
                uint32_t tz = (uint32_t)__builtin_ctzll(bits);
                uint32_t id = (w << 6u) + tz;
                if (id < V && out < KONT_SPARSE_LM_MAX_CANDS) dst[out++] = id;
                bits &= bits - 1ULL;
            }
        }
        if (out == 0u) return 0;
        sparse_counts[b] = out;
    }
    return 1;
}

uint32_t kont_metal_prepare_selective_rows(const kont_batch_ctx_t *bc,
                                           kont_metal_cmd_slot_t *slot,
                                           uint32_t B) {
    uint32_t *gpu_idx = (uint32_t *)slot->buf_sel_idx.contents;
    uint32_t k = 0u;
    for (uint32_t b = 0u; b < B; ++b) {
        if (bc->want_logits && bc->want_logits[b]) {
            slot->sel_src_rows[k] = b;
            gpu_idx[k] = b;
            ++k;
        }
    }
    slot->sel_count = k;
    return k;
}

void kont_metal_populate_selective_masks(kont_metal_ctx_t *mc,
                                         const kont_batch_ctx_t *bc,
                                         kont_metal_cmd_slot_t *slot,
                                         uint32_t K) {
    uint32_t *has_mask   = (uint32_t *)slot->buf_has_mask.contents;
    uint64_t *mask_words = (uint64_t *)slot->buf_mask_words.contents;
    for (uint32_t k = 0u; k < K; ++k) {
        uint32_t b = slot->sel_src_rows[k];
        const kont_bitset_t *bs = bc->masks[b];
        if (bs && bs->n_words >= mc->mask_n_words) {
            has_mask[k] = 1u;
            memcpy(mask_words + (size_t)k * mc->mask_n_words,
                   bs->words, (size_t)mc->mask_n_words * sizeof(uint64_t));
        } else {
            has_mask[k] = 0u;
        }
    }
}

void kont_metal_encode_gather_rows(kont_metal_runtime_t *rt,
                                   id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> src,
                                   id<MTLBuffer> dst,
                                   id<MTLBuffer> idx_buf,
                                   uint32_t K, uint32_t H) {
    host_gather_rows_params_t gp = {K, H};
    [enc setComputePipelineState:rt->pso_gather_rows_f32];
    [enc setBuffer:src     offset:0 atIndex:0];
    [enc setBuffer:dst     offset:0 atIndex:1];
    [enc setBuffer:idx_buf offset:0 atIndex:2];
    [enc setBytes:&gp length:sizeof(gp) atIndex:3];
    [enc dispatchThreads:MTLSizeMake(H, K, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

void kont_metal_unpack_selective_results(kont_metal_ctx_t *mc,
                                         kont_metal_cmd_slot_t *slot,
                                         int32_t slot_id,
                                         kont_batch_ctx_t *bc,
                                         int32_t ran) {
    if (ran <= 0) return;
    if (slot->compute_logits == 2) {
        const int32_t *out = (const int32_t *)slot->buf_out_tokens.contents;
        if (bc) {
            for (int32_t i = 0; i < ran; ++i) bc->out_tokens[i] = -1;
        }
        if (slot->logits_row_map) {
            for (uint32_t i = 0u; i < (uint32_t)ran && i < mc->max_batch; ++i)
                slot->logits_row_map[i] = -1;
            slot->logits_batch = (uint32_t)ran;
        }
        for (uint32_t k = 0u; k < slot->sel_count; ++k) {
            uint32_t b = slot->sel_src_rows[k];
            if (bc && b < (uint32_t)ran) bc->out_tokens[b] = out[k];
            if (slot->logits_row_map && b < mc->max_batch)
                slot->logits_row_map[b] = (int32_t)k;
        }
        mc->last_logits_slot = slot_id;
    } else if (slot->compute_logits == 1) {
        slot->logits_batch = 0u;
        mc->last_logits_slot = slot_id;
        if (bc) memcpy(bc->out_tokens, slot->buf_out_tokens.contents, (size_t)ran * sizeof(int32_t));
    } else {
        slot->logits_batch = 0u;
        if (bc) memset(bc->out_tokens, 0, (size_t)ran * sizeof(int32_t));
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
