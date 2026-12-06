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

#include "metal_mla_moe_internal.h"
#include "kont_idwr.h"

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
    uint32_t amx_proj_flags;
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

/* Lifecycle (PSO compile, weight upload, init & destroy) lives in `metal_mla_moe_lifecycle.m`. */

/* Unified 8-dtype AMX 0-ULP dense projection dispatcher (zero scalar 1x1 GEMV). */
static void encode_dense_amx_0ulp_off(kont_metal_runtime_t *rt, kont_metal_mla_moe_ext_t *ext,
                                      id<MTLComputeCommandEncoder> enc,
                                      id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                      kont_dtype_t w_dt, uint64_t scale_off, uint32_t B, uint32_t N, uint32_t K) {
    if (w_dt == KONT_DTYPE_BF16 || w_dt == KONT_DTYPE_FP8_E4M3 ||
        w_dt == KONT_DTYPE_Q8_0 || w_dt == KONT_DTYPE_Q4_K_M ||
        w_dt == KONT_DTYPE_Q6_K || w_dt == KONT_DTYPE_MXFP4 ||
        w_dt == KONT_DTYPE_PTQ1_0) {
        (void)kont_metal_encode_gemm_ext_off(rt, enc, bufA, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
        return;
    }
    if (w_dt == KONT_DTYPE_Q4_0) {
        /* Full-FP32 simdgroup_float8x8 AMX (zero FP16 activation truncation -> bit-tight CPU parity). */
        host_q4_gemm_params_t p = { (uint64_t)kont_q4_qs_bytes(N, K), B, N, K, 0u };
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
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
        [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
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
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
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

void kont_metal_encode_dense_amx_8dt_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         id<MTLComputeCommandEncoder> enc,
                                         id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                         kont_dtype_t w_dt, uint64_t scale_off, uint32_t B, uint32_t N, uint32_t K) {
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)mc->mla_moe_ext;
    if (!ext) return;
    encode_dense_amx_0ulp_off(rt, ext, enc, bufA, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
}

void kont_metal_encode_dense_amx_8dt_ex(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                        id<MTLComputeCommandEncoder> enc,
                                        id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                        kont_dtype_t w_dt, uint64_t scale_off, uint32_t B, uint32_t N, uint32_t K) {
    kont_metal_encode_dense_amx_8dt_off(rt, mc, enc, bufA, bufW, 0ULL, bufC, w_dt, scale_off, B, N, K);
}

void kont_metal_encode_dense_amx_8dt(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                     id<MTLComputeCommandEncoder> enc,
                                     id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                     kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K) {
    kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, bufA, bufW, bufC, w_dt, 0ULL, B, N, K);
}

/* Lowered Compute DAG predicate for Metal 4-simdgroup 8x64 MoE (ZERO getenv()). */
static inline int moe_use_4sg_for_dim(const kont_metal_ctx_t *mc, uint32_t N_per_exp, uint32_t B) {
    return kont_dag_metal_moe_4sg(&mc->active_dag, N_per_exp, B);
}

static void encode_moe_grouped_indirect(kont_metal_mla_moe_ext_t *ext,
                                        id<MTLComputeCommandEncoder> enc,
                                        id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                        uint32_t w_dt, uint64_t q4_qs_off,
                                        uint32_t N_per_exp, uint32_t K_in, uint32_t E, uint32_t K_topk,
                                        uint32_t mode, NSUInteger indirect_off, int use_4sg) {
    int slot = moe_dtype_slot(w_dt);
    if (slot < 0) return;
    const kont_dtype_traits_t *tr = kont_dtype_traits((kont_dtype_t)w_dt);
    if (!tr || tr->block_elems == 0u || (K_in % tr->block_elems) != 0u) return;

    host_moe_grouped_gemm_params_t gp = {
        q4_qs_off, N_per_exp, K_in, E * N_per_exp, K_topk, mode, 0u
    };
    const int do_4sg = (use_4sg && ext->pso_moe_grouped_4sg[slot] != nil);
    [enc setComputePipelineState:(do_4sg ? ext->pso_moe_grouped_4sg[slot] : ext->pso_moe_grouped[slot])];
    [enc setBuffer:bufA                    offset:0 atIndex:0];
    [enc setBuffer:bufW                    offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufC                    offset:0 atIndex:2];
    [enc setBuffer:ext->buf_moe_sorted_b   offset:0 atIndex:3];
    [enc setBuffer:ext->buf_moe_sorted_k   offset:0 atIndex:4];
    [enc setBuffer:ext->buf_moe_tile_descs offset:0 atIndex:5];
    [enc setBytes:&gp length:sizeof(gp) atIndex:6];
    [enc dispatchThreadgroupsWithIndirectBuffer:ext->buf_moe_indirect
                           indirectBufferOffset:(do_4sg ? (indirect_off + 48u) : indirect_off)
                          threadsPerThreadgroup:MTLSizeMake(do_4sg ? 128 : 32, 1, 1)];
}

static int encode_moe_grouped_fused_indirect(kont_metal_mla_moe_ext_t *ext,
                                             id<MTLComputeCommandEncoder> enc,
                                             id<MTLBuffer> bufA,
                                             id<MTLBuffer> bufWGate, uint64_t gate_off,
                                             id<MTLBuffer> bufWUp,   uint64_t up_off,
                                             id<MTLBuffer> bufCHb,
                                             uint32_t gate_dt, uint64_t q4_off_gate,
                                             uint32_t up_dt,   uint64_t q4_off_up,
                                             uint32_t N_per_exp, uint32_t K_in, uint32_t E, uint32_t K_topk,
                                             NSUInteger indirect_off, int use_4sg) {
    if (gate_dt != up_dt) return 0;
    int slot = moe_dtype_slot(gate_dt);
    const int do_4sg = (use_4sg && slot >= 0 && ext->pso_moe_grouped_fused_gu_4sg[slot] != nil);
    if (slot < 0 || (!do_4sg && !ext->pso_moe_grouped_fused[slot])) return 0;
    const kont_dtype_traits_t *tr = kont_dtype_traits((kont_dtype_t)gate_dt);
    if (!tr || tr->block_elems == 0u || (K_in % tr->block_elems) != 0u) return 0;

    host_moe_grouped_fused_swiglu_params_t fp = {
        q4_off_gate, q4_off_up, N_per_exp, K_in, E * N_per_exp, K_topk, 0u, 0u
    };
    [enc setComputePipelineState:(do_4sg ? ext->pso_moe_grouped_fused_gu_4sg[slot]
                                         : ext->pso_moe_grouped_fused[slot])];
    [enc setBuffer:bufA                    offset:0 atIndex:0];
    [enc setBuffer:bufWGate                offset:(NSUInteger)gate_off atIndex:1];
    [enc setBuffer:bufWUp                  offset:(NSUInteger)up_off atIndex:2];
    [enc setBuffer:bufCHb                  offset:0 atIndex:3];
    [enc setBuffer:ext->buf_moe_sorted_b   offset:0 atIndex:4];
    [enc setBuffer:ext->buf_moe_tile_descs offset:0 atIndex:5];
    [enc setBytes:&fp length:sizeof(fp) atIndex:6];
    [enc dispatchThreadgroupsWithIndirectBuffer:ext->buf_moe_indirect
                           indirectBufferOffset:(do_4sg ? 48u : indirect_off)
                          threadsPerThreadgroup:MTLSizeMake(do_4sg ? 128 : 32, 1, 1)];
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
                                               id<MTLBuffer> next_rms_w, uint64_t next_rms_off) {
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)mc->mla_moe_ext;
    const kont_model_t *m = mc->model;
    const uint32_t H     = m->hidden_dim;
    const uint32_t E     = m->n_routed_experts;
    const uint32_t K     = m->n_experts_per_tok;
    const uint32_t F_exp = m->moe_ffn_dim;
    const uint32_t F_sh  = m->shared_ffn_dim;
    kont_metal_mla_layer_t *ml = &ext->layers[layer_idx];
    const int is_geglu = (m->ffn_act_kind == (uint32_t)KONT_ACT_GEGLU_TANH);
    const int allow_fused_gu = (!is_geglu && (mc->active_dag.flags & KONT_DAG_METAL_MOE_FUSED_GU) != 0u) ? 1 : 0;

    host_moe_router_params_t rp = {
        B, H, E, K, F_exp, F_sh, m->moe_norm_topk_prob, m->moe_routing_kind
    };

    /* 1. Router logits via unified 9-dtype AMX dense GEMM: XB * W_router^T -> buf_moe_probs */
    encode_dense_amx_0ulp_off(rt, ext, enc, mc->buf_XB, ml->moe_router, ml->off_moe_router, ext->buf_moe_probs,
                              (kont_dtype_t)ml->dt_router, ml->q4_off_router, B, E, H);

    /* 2. Parallel 32-lane Router Activation + Canonical Tie-Broken Top-K */
    [enc setComputePipelineState:ext->pso_moe_router_select_topk];
    [enc setBuffer:ext->buf_moe_probs   offset:0 atIndex:0];
    [enc setBuffer:ml->moe_router_bias  offset:(NSUInteger)ml->off_moe_router_bias atIndex:1];
    [enc setBuffer:ext->buf_moe_top_idx offset:0 atIndex:2];
    [enc setBuffer:ext->buf_moe_top_w   offset:0 atIndex:3];
    [enc setBuffer:ext->buf_moe_sel     offset:0 atIndex:4];
    [enc setBuffer:ext->buf_moe_used    offset:0 atIndex:5];
    [enc setBytes:&rp length:sizeof(rp) atIndex:6];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

    /* 3. Zero-Sync GPU Expert Grouping Plan + Per-Layer Activation Histogram + Indirect Dispatch */
    const NSUInteger counts_off = (NSUInteger)layer_idx * (NSUInteger)ext->moe_counts_stride * sizeof(uint32_t);
    [enc setComputePipelineState:ext->pso_moe_build_group_plan];
    [enc setBuffer:ext->buf_moe_top_idx    offset:0 atIndex:0];
    [enc setBuffer:ext->buf_moe_counts     offset:counts_off atIndex:1];
    [enc setBuffer:ext->buf_moe_cursors    offset:0 atIndex:2];
    [enc setBuffer:ext->buf_moe_sorted_b   offset:0 atIndex:3];
    [enc setBuffer:ext->buf_moe_sorted_k   offset:0 atIndex:4];
    [enc setBuffer:ext->buf_moe_tile_descs offset:0 atIndex:5];
    [enc setBuffer:ext->buf_moe_indirect   offset:0 atIndex:6];
    [enc setBytes:&rp length:sizeof(rp) atIndex:7];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

    /* 4. Single-pass indirect grouped AMX Fused Gate+Up+SwiGLU + Indirect Down (zero-copy mmap offsets):
     *    4-simdgroup 8x64 when calibrated/enabled (B>=16, N>=512), 1sg_8x8 parallel-load fallback. */
    const int use_4sg_gu   = moe_use_4sg_for_dim(mc, F_exp, B);
    const int use_4sg_down = moe_use_4sg_for_dim(mc, H, B);
    if (allow_fused_gu &&
        encode_moe_grouped_fused_indirect(ext, enc, mc->buf_XB,
                                          ml->moe_w_gate, ml->off_moe_w_gate,
                                          ml->moe_w_up,   ml->off_moe_w_up,
                                          ext->buf_moe_hb_gate,
                                          ml->dt_gate, ml->q4_off_gate,
                                          ml->dt_up,   ml->q4_off_up,
                                          F_exp, H, E, K, 32u, use_4sg_gu)) {
        /* Single-pass 0-ULP fused Gate+Up+SwiGLU (4sg_8x64 or lockstep 1sg_8x8) */
    } else {
        encode_moe_grouped_indirect(ext, enc, mc->buf_XB, ml->moe_w_gate, ml->off_moe_w_gate, ext->buf_moe_hb_gate,
                                    ml->dt_gate, ml->q4_off_gate, F_exp, H, E, K, 0u, 0u, use_4sg_gu);
        encode_moe_grouped_indirect(ext, enc, mc->buf_XB, ml->moe_w_up, ml->off_moe_w_up, ext->buf_moe_hb_up,
                                    ml->dt_up, ml->q4_off_up, F_exp, H, E, K, 0u, 0u, use_4sg_gu);
        uint32_t bk_f = B * K * F_exp;
        [enc setComputePipelineState:(is_geglu ? rt->pso_geglu : rt->pso_swiglu)];
        [enc setBuffer:ext->buf_moe_hb_gate offset:0 atIndex:0];
        [enc setBuffer:ext->buf_moe_hb_up   offset:0 atIndex:1];
        [enc setBytes:&bk_f length:sizeof(bk_f) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(bk_f, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    }
    encode_moe_grouped_indirect(ext, enc, ext->buf_moe_hb_gate, ml->moe_w_down, ml->off_moe_w_down, ext->buf_moe_out_bk,
                                ml->dt_down, ml->q4_off_down, H, F_exp, E, K, 1u, 16u, use_4sg_down);

    /* 5. Optional Shared Expert via ADR-0035 Fused Gate+Up+SwiGLU (all 6 frontier dtypes + F16/Q4_0) */
    if (F_sh > 0u && ml->moe_sh_gate && ml->moe_sh_up && ml->moe_sh_down) {
        if (allow_fused_gu && ml->off_moe_sh_gate == 0ULL && ml->off_moe_sh_up == 0ULL &&
            kont_metal_encode_fused_gate_up_swiglu_ex(rt, enc, mc->buf_XB, ml->moe_sh_gate, ml->moe_sh_up,
                                                      ext->buf_sh_hb,
                                                      (kont_dtype_t)ml->dt_sh_gate, ml->q4_off_sh_gate,
                                                      (kont_dtype_t)ml->dt_sh_up,   ml->q4_off_sh_up,
                                                      B, F_sh, H)) {
            /* Single-pass 0-ULP fused shared-expert Gate+Up+SwiGLU */
        } else {
            encode_dense_amx_0ulp_off(rt, ext, enc, mc->buf_XB, ml->moe_sh_gate, ml->off_moe_sh_gate, ext->buf_sh_hb,
                                      (kont_dtype_t)ml->dt_sh_gate, ml->q4_off_sh_gate, B, F_sh, H);
            encode_dense_amx_0ulp_off(rt, ext, enc, mc->buf_XB, ml->moe_sh_up, ml->off_moe_sh_up, ext->buf_sh_hb2,
                                      (kont_dtype_t)ml->dt_sh_up, ml->q4_off_sh_up, B, F_sh, H);
            uint32_t b_fsh = B * F_sh;
            [enc setComputePipelineState:(is_geglu ? rt->pso_geglu : rt->pso_swiglu)];
            [enc setBuffer:ext->buf_sh_hb  offset:0 atIndex:0];
            [enc setBuffer:ext->buf_sh_hb2 offset:0 atIndex:1];
            [enc setBytes:&b_fsh length:sizeof(b_fsh) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(b_fsh, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        encode_dense_amx_0ulp_off(rt, ext, enc, ext->buf_sh_hb, ml->moe_sh_down, ml->off_moe_sh_down, ext->buf_sh_out,
                                  (kont_dtype_t)ml->dt_sh_down, ml->q4_off_sh_down, B, H, F_sh);
    }

    /* 6. Canonical Ascending Rank-Order Reduction k=0..K-1 + Shared Expert Residual,
     *    optional post_ffn_norm sandwich, and fused next-layer rms_att / rms_final. */
    const kont_metal_layer_t *bl = &mc->layers[layer_idx];
    const int use_fused_rms = (next_rms_w != nil &&
                               kont_dag_metal_moe_fused_rms(&mc->active_dag, B) &&
                               ext->pso_moe_canonical_reduce_rmsnorm != nil);
    if (bl->post_ffn_norm != nil && ext->pso_moe_canonical_reduce_store != nil) {
        [enc setComputePipelineState:ext->pso_moe_canonical_reduce_store];
        [enc setBuffer:ext->buf_moe_out_bk offset:0 atIndex:0];
        [enc setBuffer:ext->buf_moe_top_w  offset:0 atIndex:1];
        [enc setBuffer:ext->buf_sh_out     offset:0 atIndex:2];
        [enc setBuffer:mc->buf_XB2         offset:0 atIndex:3];
        [enc setBytes:&rp length:sizeof(rp) atIndex:4];
        [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        kont_metal_encode_rmsnorm_enc(rt, enc, mc->buf_XB2, bl->post_ffn_norm, bl->post_ffn_norm_off,
                                      mc->buf_XB2, B, H, m->rms_eps);
        if (next_rms_w != nil) {
            kont_metal_encode_residual_rmsnorm_enc(rt, enc, mc->buf_X, mc->buf_XB2,
                                                   next_rms_w, next_rms_off, mc->buf_XB, B, H, m->rms_eps);
        } else {
            kont_metal_encode_elemwise_buf2(enc, rt->pso_residual_add, mc->buf_X, mc->buf_XB2, B * H);
        }
    } else if (use_fused_rms) {
        host_moe_reduce_rms_params_t frp = { B, H, K, F_sh, m->rms_eps };
        [enc setComputePipelineState:ext->pso_moe_canonical_reduce_rmsnorm];
        [enc setBuffer:ext->buf_moe_out_bk offset:0 atIndex:0];
        [enc setBuffer:ext->buf_moe_top_w  offset:0 atIndex:1];
        [enc setBuffer:ext->buf_sh_out     offset:0 atIndex:2];
        [enc setBuffer:mc->buf_X           offset:0 atIndex:3];
        [enc setBuffer:next_rms_w          offset:(NSUInteger)next_rms_off atIndex:4];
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
            [enc setBuffer:next_rms_w offset:(NSUInteger)next_rms_off atIndex:1];
            [enc setBuffer:mc->buf_XB offset:0 atIndex:2];
            [enc setBytes:&rmp length:sizeof(rmp) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
    }
}

void kont_metal_encode_moe_ffn_layer(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                     id<MTLComputeCommandEncoder> enc,
                                     uint32_t layer_idx, uint32_t B) {
    kont_metal_encode_moe_ffn_layer_fused_rms(rt, mc, enc, layer_idx, B, nil, 0ULL);
}

static int mla_can_use_amx_proj(const kont_metal_ctx_t *mc, uint32_t dt, uint32_t r_kv) {
    if (!mc || (mc->active_dag.flags & KONT_DAG_METAL_MLA_AMX) == 0u) return 0;
    if (moe_dtype_slot(dt) < 0 || r_kv == 0u) return 0;
    const kont_dtype_traits_t *tr = kont_dtype_traits((kont_dtype_t)dt);
    return (tr && tr->block_elems > 0u && (r_kv % tr->block_elems) == 0u) ? 1 : 0;
}

typedef struct {
    kont_metal_runtime_t     *rt;
    kont_metal_ctx_t         *mc;
    kont_metal_mla_moe_ext_t *ext;
    kont_metal_cmd_slot_t    *slot;
    id<MTLComputeCommandEncoder> __unsafe_unretained enc;
    uint32_t B, H, F, q_hd, kv_dt, slot_b;
    int32_t  compute_logits;
    uint8_t  exit_save_x;
    uint32_t cur_layer;
    int      layer_init_done;
    int      use_amx_wuk, use_amx_wuv;
    int      slot_uk, slot_uv;
    host_mla_params_t mp;
} metal_mla_vm_ctx_t;

static void metal_mla_vm_prepare_layer(metal_mla_vm_ctx_t *vc, uint32_t l) {
    if (vc->layer_init_done && vc->cur_layer == l) return;
    const kont_model_t *m = vc->mc->model;
    kont_metal_mla_layer_t *ml = &vc->ext->layers[l];
    vc->cur_layer = l;
    vc->layer_init_done = 1;
    vc->slot_uk = moe_dtype_slot(ml->dt_uk);
    vc->slot_uv = moe_dtype_slot(ml->dt_uv);
    vc->use_amx_wuk = (mla_can_use_amx_proj(vc->mc, ml->dt_uk, m->mla_kv_lora_rank) &&
                       vc->slot_uk >= 0 && vc->ext->pso_mla_wuk_amx[vc->slot_uk] != nil);
    vc->use_amx_wuv = (mla_can_use_amx_proj(vc->mc, ml->dt_uv, m->mla_kv_lora_rank) &&
                       vc->slot_uv >= 0 && vc->ext->pso_mla_wuv_amx[vc->slot_uv] != nil);
    vc->mp = (host_mla_params_t){
        ml->q4_off_uk, ml->q4_off_uv,
        vc->B, vc->H, m->n_heads, m->mla_kv_lora_rank, m->mla_qk_nope_dim, m->mla_qk_rope_dim,
        m->mla_v_head_dim, m->mla_latent_dim, m->n_layers, l, m->tokens_per_block,
        vc->mc->max_blocks_per_seq, vc->mc->arena->bytes_per_block, vc->slot_b, vc->kv_dt,
        m->rope_neox, m->mla_sparse_topk_blocks,
        ml->dt_uk, ml->dt_uv, (vc->use_amx_wuk ? 1u : 0u) | (vc->use_amx_wuv ? 2u : 0u),
        m->rope_theta, m->rms_eps
    };
}

static int32_t metal_mla_vm_exec_op(void *vptr, uint32_t l, const kont_plan_op_t *op,
                                    int32_t gop, int32_t is_last_layer) {
    (void)op;
    metal_mla_vm_ctx_t *vc = (metal_mla_vm_ctx_t *)vptr;
    kont_metal_runtime_t *rt = vc->rt;
    kont_metal_ctx_t *mc = vc->mc;
    kont_metal_mla_moe_ext_t *ext = vc->ext;
    id<MTLComputeCommandEncoder> enc = vc->enc;
    if (op && op->opcode == (uint16_t)KONT_PLAN_OP_SET_INTERACT_DECIDE && mc->idwr_ext)
        return kont_metal_idwr_vm_dispatch(mc->idwr_ext, (__bridge void *)enc, (__bridge void *)mc->buf_X, l, op);
    const kont_model_t *m = mc->model;
    kont_metal_layer_t *bl = &mc->layers[l];
    kont_metal_mla_layer_t *ml = &ext->layers[l];
    const uint32_t B = vc->B, H = vc->H, F = vc->F, q_hd = vc->q_hd;
    if (gop < 0) return KONT_PLAN_VM_CONT;
    metal_mla_vm_prepare_layer(vc, l);

    id<MTLBuffer> next_rms = (!is_last_layer)
        ? mc->layers[l + 1u].rms_att
        : (vc->compute_logits ? mc->rms_final : nil);
    uint64_t next_rms_off = (!is_last_layer)
        ? mc->layers[l + 1u].rms_att_off
        : (vc->compute_logits ? mc->rms_final_off : 0ULL);

    switch (gop) {
    case KONT_GRAPH_OP_RMSNORM_ATT:
        /* Layer 0 pre-attention norm hoisted; subsequent layers fused into prev FFN residual. */
        break;
    case KONT_GRAPH_OP_MLA_LATENT_PROJ: {
        id<MTLBuffer> ws[3] = { ml->w_q, ml->w_dkv, ml->w_kr };
        id<MTLBuffer> cs[3] = { ext->buf_mla_q, ext->buf_mla_ckv, ext->buf_mla_kpe };
        kont_dtype_t dts[3] = { (kont_dtype_t)ml->dt_q, (kont_dtype_t)ml->dt_dkv, (kont_dtype_t)ml->dt_kr };
        uint64_t     sos[3] = { ml->q4_off_q, ml->q4_off_dkv, ml->q4_off_kr };
        uint32_t     ns[3]  = { m->n_heads * q_hd, m->mla_kv_lora_rank, m->mla_qk_rope_dim };
        if (!(ml->off_w_q == 0ULL && ml->off_w_dkv == 0ULL && ml->off_w_kr == 0ULL &&
              kont_metal_encode_ext_fused_multi_proj(rt, enc, mc->buf_XB, 3u, ws, cs, dts, sos, ns, B, H))) {
            encode_dense_amx_0ulp_off(rt, ext, enc, mc->buf_XB, ml->w_q,   ml->off_w_q,   ext->buf_mla_q,   (kont_dtype_t)ml->dt_q,   ml->q4_off_q,   B, m->n_heads * q_hd, H);
            encode_dense_amx_0ulp_off(rt, ext, enc, mc->buf_XB, ml->w_dkv, ml->off_w_dkv, ext->buf_mla_ckv, (kont_dtype_t)ml->dt_dkv, ml->q4_off_dkv, B, m->mla_kv_lora_rank, H);
            encode_dense_amx_0ulp_off(rt, ext, enc, mc->buf_XB, ml->w_kr,  ml->off_w_kr,  ext->buf_mla_kpe, (kont_dtype_t)ml->dt_kr,  ml->q4_off_kr,  B, m->mla_qk_rope_dim, H);
        }
        [enc setComputePipelineState:ext->pso_mla_q_rope_inplace];
        [enc setBuffer:ext->buf_mla_q          offset:0 atIndex:0];
        [enc setBuffer:vc->slot->buf_positions offset:0 atIndex:1];
        [enc setBytes:&vc->mp length:sizeof(vc->mp) atIndex:2];
        [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:ext->pso_mla_norm_rope_scatter];
        [enc setBuffer:ext->buf_mla_ckv         offset:0 atIndex:0];
        [enc setBuffer:ml->kv_norm              offset:(NSUInteger)ml->off_kv_norm atIndex:1];
        [enc setBuffer:ext->buf_mla_kpe         offset:0 atIndex:2];
        [enc setBuffer:vc->slot->buf_positions  offset:0 atIndex:3];
        [enc setBuffer:vc->slot->buf_page_table offset:0 atIndex:4];
        [enc setBuffer:mc->slab_buf             offset:0 atIndex:5];
        [enc setBuffer:ext->buf_mla_lat         offset:0 atIndex:6];
        [enc setBytes:&vc->mp length:sizeof(vc->mp) atIndex:7];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        if (!vc->compute_logits && !vc->exit_save_x && is_last_layer) return KONT_PLAN_VM_LAYER_DONE;
        break;
    }
    case KONT_GRAPH_OP_MLA_DENSE_ATTN:
    case KONT_GRAPH_OP_MLA_SPARSE_DSA:
        if (vc->use_amx_wuk) {
            [enc setComputePipelineState:ext->pso_mla_wuk_amx[vc->slot_uk]];
            [enc setBuffer:ext->buf_mla_q    offset:0 atIndex:0];
            [enc setBuffer:ml->w_uk          offset:(NSUInteger)ml->off_w_uk atIndex:1];
            [enc setBuffer:ext->buf_mla_qabs offset:0 atIndex:2];
            [enc setBytes:&vc->mp length:sizeof(vc->mp) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((m->mla_kv_lora_rank + 31u) / 32u, (B + 7u) / 8u, m->n_heads)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        }
        [enc setComputePipelineState:ext->pso_mla_absorbed_attn_split8];
        [enc setBuffer:ext->buf_mla_q          offset:0 atIndex:0];
        [enc setBuffer:ml->w_uk                offset:(NSUInteger)ml->off_w_uk atIndex:1];
        [enc setBuffer:ml->w_uv                offset:(NSUInteger)ml->off_w_uv atIndex:2];
        [enc setBuffer:vc->slot->buf_positions offset:0 atIndex:3];
        [enc setBuffer:vc->slot->buf_page_table offset:0 atIndex:4];
        [enc setBuffer:mc->slab_buf            offset:0 atIndex:5];
        [enc setBuffer:mc->buf_XB              offset:0 atIndex:6];
        [enc setBuffer:ext->buf_mla_qabs       offset:0 atIndex:7];
        [enc setBuffer:ext->buf_mla_olat       offset:0 atIndex:8];
        [enc setBuffer:ext->buf_mla_blk_scores offset:0 atIndex:9];
        [enc setBuffer:ext->buf_mla_blk_sel    offset:0 atIndex:10];
        [enc setBuffer:ext->buf_mla_sg_olat    offset:0 atIndex:11];
        [enc setBytes:&vc->mp length:sizeof(vc->mp) atIndex:12];
        [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        if (vc->use_amx_wuv) {
            [enc setComputePipelineState:ext->pso_mla_wuv_amx[vc->slot_uv]];
            [enc setBuffer:ext->buf_mla_olat offset:0 atIndex:0];
            [enc setBuffer:ml->w_uv          offset:(NSUInteger)ml->off_w_uv atIndex:1];
            [enc setBuffer:mc->buf_XB        offset:0 atIndex:2];
            [enc setBytes:&vc->mp length:sizeof(vc->mp) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((m->mla_v_head_dim + 15u) / 16u, (B + 7u) / 8u, m->n_heads)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        }
        break;
    case KONT_GRAPH_OP_O_PROJ:
        encode_dense_amx_0ulp_off(rt, ext, enc, mc->buf_XB, bl->wo, bl->wo_off, mc->buf_XB2, bl->wo_dt, bl->wo_scale_off, B, H, H);
        break;
    case KONT_GRAPH_OP_RESIDUAL_RMS_FFN: {
        if (bl->post_att_norm != nil) {
            kont_metal_encode_rmsnorm_enc(rt, enc, mc->buf_XB2, bl->post_att_norm, bl->post_att_norm_off,
                                          mc->buf_XB2, B, H, m->rms_eps);
        }
        host_rms_params_t rp = { B, H, m->rms_eps };
        [enc setComputePipelineState:kont_metal_active_pso_residual_rmsnorm(rt)];
        [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
        [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
        [enc setBuffer:bl->rms_ffn offset:(NSUInteger)bl->rms_ffn_off atIndex:2];
        [enc setBuffer:mc->buf_XB  offset:0 atIndex:3];
        [enc setBytes:&rp length:sizeof(rp) atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        break;
    }
    case KONT_GRAPH_OP_SPARSE_MOE_FFN:
        if (m->n_routed_experts > 0u && ml->moe_router) {
            kont_metal_encode_moe_ffn_layer_fused_rms(rt, mc, enc, l, B, next_rms, next_rms_off);
        }
        break;
    case KONT_GRAPH_OP_DENSE_SWIGLU_FFN: {
        const int is_geglu = (m->ffn_act_kind == (uint32_t)KONT_ACT_GEGLU_TANH);
        if (is_geglu ||
            !kont_metal_encode_ext_fused_swiglu_off(rt, enc, mc->buf_XB,
                                                    bl->w_gate, bl->w_gate_off,
                                                    bl->w_up,   bl->w_up_off, mc->buf_HB,
                                                    bl->w_gate_dt, bl->w_gate_scale_off,
                                                    bl->w_up_dt,   bl->w_up_scale_off, B, F, H)) {
            encode_dense_amx_0ulp_off(rt, ext, enc, mc->buf_XB, bl->w_gate, bl->w_gate_off, mc->buf_HB,  bl->w_gate_dt, bl->w_gate_scale_off, B, F, H);
            encode_dense_amx_0ulp_off(rt, ext, enc, mc->buf_XB, bl->w_up,   bl->w_up_off,   mc->buf_HB2, bl->w_up_dt,   bl->w_up_scale_off,   B, F, H);
            uint32_t bf_len = B * F;
            [enc setComputePipelineState:(is_geglu ? rt->pso_geglu : rt->pso_swiglu)];
            [enc setBuffer:mc->buf_HB  offset:0 atIndex:0];
            [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
            [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        encode_dense_amx_0ulp_off(rt, ext, enc, mc->buf_HB, bl->w_down, bl->w_down_off, mc->buf_XB2, bl->w_down_dt, bl->w_down_scale_off, B, H, F);
        break;
    }
    case KONT_GRAPH_OP_RESIDUAL_ADD:
        if (m->n_routed_experts > 0u && ml->moe_router) {
            /* MoE residual + next-layer RMSNorm already fused inside KONT_GRAPH_OP_SPARSE_MOE_FFN. */
        } else {
            if (bl->post_ffn_norm != nil) {
                kont_metal_encode_rmsnorm_enc(rt, enc, mc->buf_XB2, bl->post_ffn_norm, bl->post_ffn_norm_off,
                                              mc->buf_XB2, B, H, m->rms_eps);
            }
            if (next_rms != nil) {
                host_rms_params_t rp = { B, H, m->rms_eps };
                [enc setComputePipelineState:kont_metal_active_pso_residual_rmsnorm(rt)];
                [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
                [enc setBuffer:next_rms    offset:(NSUInteger)next_rms_off atIndex:2];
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
        break;
    default:
        break;
    }
    return KONT_PLAN_VM_CONT;
}

int kont_metal_encode_mla_moe_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                     kont_batch_ctx_t *bc, const kont_plan_program_t *plan_bc,
                                     kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                     uint32_t B, int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)mc->mla_moe_ext;
    const kont_model_t *m = mc->model;
    const uint32_t H    = m->hidden_dim;
    const uint32_t F    = m->ffn_dim;
    const uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
    const uint32_t kv_dt  = kont_model_kv_dtype(m);
    const uint32_t slot_b = kont_mla_slot_bytes(m->mla_latent_dim, kv_dt);

    const kont_slice_plan_t sp = kont_resolve_slice_plan(bc, m->n_layers);
    const int32_t eff_logits = sp.exit_logits ? compute_logits : 0;
    if (sp.le > sp.ls) {
        host_rms_params_t rp = { B, H, m->rms_eps };
        [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
        [enc setBuffer:mc->buf_X                offset:0 atIndex:0];
        [enc setBuffer:mc->layers[sp.ls].rms_att offset:(NSUInteger)mc->layers[sp.ls].rms_att_off atIndex:1];
        [enc setBuffer:mc->buf_XB               offset:0 atIndex:2];
        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    }

    metal_mla_vm_ctx_t vm_ctx = {
        rt, mc, ext, slot, enc, B, H, F, q_hd, kv_dt, slot_b,
        eff_logits, sp.exit_save_x, 0u, 0, 0, 0, -1, -1, {0}
    };
    if (!kont_plan_vm_exec_spec_range(plan_bc, mc->spec.layer_ops, mc->spec.layer_op_count,
                                      sp.ls, sp.le, m->n_layers, deterministic_gemm ? 1u : 0u,
                                      metal_mla_vm_exec_op, &vm_ctx, &mc->spec_op_dispatches,
                                      bc ? &bc->spec_op_dispatches : NULL)) {
        return 0;
    }

    if (m->n_layers == 0u && compute_logits) {
        host_rms_params_t rp = { B, H, m->rms_eps };
        [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
        [enc setBuffer:mc->buf_X     offset:0 atIndex:0];
        [enc setBuffer:mc->rms_final offset:(NSUInteger)mc->rms_final_off atIndex:1];
        [enc setBuffer:mc->buf_XB    offset:0 atIndex:2];
        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    }
    return 1;
}

#include "metal_mla_moe_verify.h"

#endif /* KONT_ENABLE_METAL && __APPLE__ */
