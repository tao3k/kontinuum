/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Persistent Unified-Memory Metal Transformer batch execution context:
 * zero-copy C11 COW slab arena wrapping, weight upload, 5-tile Cross-Kernel
 * 0-ULP FP16 (`simdgroup_float8x8`) & Q4_0 (`simdgroup_half8x8`) GEMM dispatch,
 * Sparse Row-Gather LM-Head, and Quint-verified Double-Buffered Asynchronous
 * GPU Completion Fence with Deferred COW KV Slab Reclamation (`async_metal_pipeline.qnt`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "kont_linear_backend.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static MPSMatrixMultiplication *get_cached_mps_mm(kont_metal_runtime_t *rt,
                                                  kont_metal_ctx_t *mc,
                                                  uint32_t B, uint32_t N, uint32_t K) {
    for (uint32_t i = 0; i < mc->mps_cache_len; ++i) {
        if (mc->mps_cache[i].B == B && mc->mps_cache[i].N == N && mc->mps_cache[i].K == K) {
            return mc->mps_cache[i].mm;
        }
    }
    MPSMatrixMultiplication *mm = [[MPSMatrixMultiplication alloc] initWithDevice:rt->device
                                                                    transposeLeft:NO
                                                                   transposeRight:YES
                                                                       resultRows:B
                                                                    resultColumns:N
                                                                  interiorColumns:K
                                                                            alpha:1.0
                                                                             beta:0.0];
    if (mc->mps_cache_len < KONT_MPS_CACHE_CAP) {
        uint32_t idx = mc->mps_cache_len++;
        mc->mps_cache[idx].B  = B;
        mc->mps_cache[idx].N  = N;
        mc->mps_cache[idx].K  = K;
        mc->mps_cache[idx].mm = mm;
    }
    return mm;
}

static inline id<MTLComputeCommandEncoder> ensure_enc(id<MTLCommandBuffer> cb,
                                                      id<MTLComputeCommandEncoder> __strong *enc_ptr) {
    if (!*enc_ptr) *enc_ptr = [cb computeCommandEncoder];
    return *enc_ptr;
}

static inline void flush_enc(id<MTLComputeCommandEncoder> __strong *enc_ptr) {
    if (*enc_ptr) {
        [*enc_ptr endEncoding];
        *enc_ptr = nil;
    }
}

static inline void dispatch_tile_2d(id<MTLComputeCommandEncoder> enc,
                                    id<MTLComputePipelineState> pso,
                                    uint32_t nx, uint32_t ny, uint32_t tg) {
    [enc setComputePipelineState:pso];
    [enc dispatchThreadgroups:MTLSizeMake(nx, ny, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
}

static void encode_mps_gemm(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc, id<MTLCommandBuffer> cb,
                            id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                            uint32_t B, uint32_t N, uint32_t K, MPSDataType in_dt, size_t in_elem_b) {
    MPSMatrixDescriptor *descA = [MPSMatrixDescriptor matrixDescriptorWithRows:B columns:K
                                                                      rowBytes:(size_t)K * in_elem_b
                                                                      dataType:in_dt];
    MPSMatrixDescriptor *descW = [MPSMatrixDescriptor matrixDescriptorWithRows:N columns:K
                                                                      rowBytes:(size_t)K * in_elem_b
                                                                      dataType:in_dt];
    MPSMatrixDescriptor *descC = [MPSMatrixDescriptor matrixDescriptorWithRows:B columns:N
                                                                      rowBytes:(size_t)N * sizeof(float)
                                                                      dataType:MPSDataTypeFloat32];
    MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:bufA descriptor:descA];
    MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW offset:(NSUInteger)w_off descriptor:descW];
    MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC descriptor:descC];
    MPSMatrixMultiplication *mm = get_cached_mps_mm(rt, mc, B, N, K);
    [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
}

static void encode_bitset_argmax(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                 kont_metal_cmd_slot_t *slot, uint32_t rows, uint32_t V, uint32_t n_words) {
    host_argmax_params_t ap = {rows, V, n_words};
    [enc setComputePipelineState:rt->pso_bitset_argmax];
    [enc setBuffer:slot->buf_logits     offset:0 atIndex:0];
    [enc setBuffer:slot->buf_mask_words offset:0 atIndex:1];
    [enc setBuffer:slot->buf_has_mask   offset:0 atIndex:2];
    [enc setBuffer:slot->buf_out_tokens offset:0 atIndex:3];
    [enc setBytes:&ap length:sizeof(ap) atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(rows, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static void encode_gemm(kont_metal_runtime_t *rt,
                        kont_metal_ctx_t *mc,
                        id<MTLCommandBuffer> cb,
                        id<MTLComputeCommandEncoder> __strong *enc_ptr,
                        id<MTLBuffer> bufA,
                        id<MTLBuffer> bufW,
                        uint64_t w_off,
                        id<MTLBuffer> bufC,
                        kont_dtype_t w_dt,
                        uint64_t scale_off,
                        uint32_t B, uint32_t N, uint32_t K,
                        int32_t deterministic_gemm) {
    /* Bare-Device-Pointer Commodity Linear Dispatch Hook:
     * Under `deterministic_gemm == 1` (Audit0ULP), non-0-ULP external providers
     * are unconditionally skipped (fail-closed custody, Lean `AuditNonDowngrade`). */
    if (w_off == 0ULL) {
        const kont_linear_ops_t *ext_ops = kont_linear_get_external();
        if (ext_ops &&
            ext_ops->device_backend == KONT_BACKEND_METAL &&
            (!deterministic_gemm || ext_ops->supports_audit_0ulp) &&
            (uint32_t)w_dt < (uint32_t)KONT_DTYPE_COUNT &&
            (ext_ops->dtype_mask & KONT_LINEAR_DTYPE_BIT(w_dt)) != 0u &&
            ext_ops->available && ext_ops->available() == 1 &&
            ext_ops->encode_gemm) {
            flush_enc(enc_ptr);
            kont_linear_gemm_desc_t ldesc = {
                .stream_or_cb = (__bridge void *)cb,
                .aux_state    = (void *)mc,
                .buf_a        = (__bridge void *)bufA,
                .buf_w        = (__bridge void *)bufW,
                .buf_c        = (__bridge void *)bufC,
                .B            = B,
                .N            = N,
                .K            = K,
                .weight_dtype = (uint32_t)w_dt,
                .mode         = deterministic_gemm ? KONT_LINEAR_MODE_AUDIT_0ULP
                                                   : KONT_LINEAR_MODE_FAST_COMMODITY,
                .prefill      = (B > 1u) ? 1 : 0
            };
            if (ext_ops->encode_gemm(&ldesc) == 1) {
                return;
            }
        }
    }
    /* Single-source generated Frontier / Quantized Weight Dtype Matrix (`kont_dtype_matrix_gen.h`):
     * ZERO hand-written `if (w_dt == BF16 || ...)` chains; covers ALL `KONT_EXT_DTYPE_COUNT` dtypes incl. `Q4_0`. */
    if (kont_frontier_ext_dtype_slot(w_dt) >= 0) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        if (w_dt == KONT_DTYPE_PTQ1_0) {
            if (kont_metal_q2t_encode_gemm_f16a_off(rt, mc, enc, bufA, 0, bufW, w_off, bufC, B, N, K, deterministic_gemm)) {
                return;
            }
            if (w_off == 0ULL) bufW = kont_metal_q2t_resolve_raw_ptq1(mc, bufW, N, K);
            if (kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm) && B >= 5u &&
                kont_metal_encode_ptq1_prefill_fast_off(rt, enc, bufA, bufW, w_off, bufC, B, N, K, deterministic_gemm)) {
                return;
            }
        }
        if (kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) && B == 1u &&
            (kont_dtype_matrix_caps(w_dt) & KONT_DCAP_FAST_B1_GEMV) != 0u &&
            kont_metal_encode_ext_fast_gemv_off(rt, enc, bufA, bufW, w_off, bufC, w_dt, scale_off, B, N, K, deterministic_gemm)) {
            return;
        }
        if (w_dt == KONT_DTYPE_Q4_0) {
            /* B >= 2 / Audit0ULP Q4_0 retains 2x-TFLOPS FP16 AMX (`pso_gemm_q4_*`, 0-ULP batch-invariant). */
            host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(N, K), B, N, K, 0u};
            [enc setBuffer:bufA offset:0 atIndex:0];
            [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
            [enc setBuffer:bufC offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            if ((N <= 512u && B <= 128u) || (N <= 2048u && B <= 24u) || (N > 2048u && B <= 8u)) {
                dispatch_tile_2d(enc, rt->pso_gemm_q4_8x32,  (N + 31u) / 32u, (B + 7u)  / 8u,  128u);
            } else if ((N <= 2048u && B <= 32u) || (N > 2048u && B <= 16u)) {
                dispatch_tile_2d(enc, rt->pso_gemm_q4_16x64, (N + 63u) / 64u, (B + 15u) / 16u, 128u);
            } else if ((N <= 2048u && K >= 4096u) || (N > 2048u && B > 32u)) {
                dispatch_tile_2d(enc, rt->pso_gemm_q4_64x64, (N + 63u) / 64u, (B + 63u) / 64u, 256u);
            } else {
                dispatch_tile_2d(enc, rt->pso_gemm_q4_32x64, (N + 63u) / 64u, (B + 31u) / 32u, 128u);
            }
            return;
        }
        kont_metal_encode_gemm_ext_off(rt, enc, bufA, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
        return;
    }

    if (w_dt == KONT_DTYPE_F16) {
        if (deterministic_gemm || B < 24u) {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
            host_gemm_params_t p = {B, N, K};
            [enc setBuffer:bufA offset:0 atIndex:0];
            [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
            [enc setBuffer:bufC offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            uint32_t B_pad = (B + 63u) & ~63u;
            const int is_logits_buf = (bufC == mc->slots[0].buf_logits || bufC == mc->slots[1].buf_logits);
            if ((N > 1024u || B >= 128u) &&
                (B >= 64u || (B >= 48u && !is_logits_buf && B_pad <= mc->buf_batch_cap)) &&
                (N & 63u) == 0u && (K & 31u) == 0u) {
                uint32_t B_full = ((B & 63u) >= 48u && !is_logits_buf && B_pad <= mc->buf_batch_cap)
                                  ? B_pad : (B & ~63u);
                host_gemm_params_t pf = {B_full, N, K};
                [enc setBytes:&pf length:sizeof(pf) atIndex:3];
                dispatch_tile_2d(enc, rt->pso_gemm_f16_64x64_dirA, N / 64u, B_full / 64u, 256u);
                uint32_t B_rem = (B > B_full) ? (B - B_full) : 0u;
                if (B_rem > 0u) {
                    host_gemm_params_t pr = {B_rem, N, K};
                    [enc setBuffer:bufA offset:(NSUInteger)((size_t)B_full * K * sizeof(float)) atIndex:0];
                    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
                    [enc setBuffer:bufC offset:(NSUInteger)((size_t)B_full * N * sizeof(float)) atIndex:2];
                    [enc setBytes:&pr length:sizeof(pr) atIndex:3];
                    if (B_rem > 32u)      dispatch_tile_2d(enc, rt->pso_gemm_f16_64x64, N / 64u, 1u, 256u);
                    else if (B_rem > 16u) dispatch_tile_2d(enc, rt->pso_gemm_f16_32x64, N / 64u, 1u, 128u);
                    else if (B_rem > 8u)  dispatch_tile_2d(enc, rt->pso_gemm_f16_16x64, N / 64u, 1u, 128u);
                    else                  dispatch_tile_2d(enc, rt->pso_gemm_f16_8x32,  N / 32u, 1u, 128u);
                }
            } else if ((N <= 1024u && B <= 64u) || B <= 24u) {
                dispatch_tile_2d(enc, rt->pso_gemm_f16_8x32,  (N + 31u) / 32u, (B + 7u)  / 8u,  128u);
            } else if (B > 32u) {
                dispatch_tile_2d(enc, rt->pso_gemm_f16_64x64, (N + 63u) / 64u, (B + 63u) / 64u, 256u);
            } else {
                dispatch_tile_2d(enc, rt->pso_gemm_f16_32x64, (N + 63u) / 64u, (B + 31u) / 32u, 128u);
            }
        } else {
            kont_metal_encode_elemwise_buf2(ensure_enc(cb, enc_ptr), rt->pso_f32_to_f16, bufA, mc->buf_A_f16, B * K);
            flush_enc(enc_ptr);
            encode_mps_gemm(rt, mc, cb, mc->buf_A_f16, bufW, w_off, bufC, B, N, K, MPSDataTypeFloat16, sizeof(uint16_t));
        }
        return;
    }

    if (deterministic_gemm || B < 32u) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        host_gemm_params_t p = {B, N, K};
        [enc setComputePipelineState:rt->pso_gemm_0ulp];
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        NSUInteger tx = (N >= 64u) ? 32u : ((N >= 16u) ? 16u : 8u);
        NSUInteger ty = (B >= 8u)  ? 8u  : B;
        [enc dispatchThreads:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(tx, ty, 1)];
    } else {
        flush_enc(enc_ptr);
        encode_mps_gemm(rt, mc, cb, bufA, bufW, w_off, bufC, B, N, K, MPSDataTypeFloat32, sizeof(float));
    }
}

static void encode_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                           id<MTLComputeCommandEncoder> __strong *enc_ptr,
                           id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufY,
                           uint32_t B, uint32_t H, float eps) {
    kont_metal_encode_rmsnorm_enc(rt, ensure_enc(cb, enc_ptr), bufX, bufW, w_off, bufY, B, H, eps);
}

static void encode_residual_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                                    id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                    id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                    id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufY,
                                    uint32_t B, uint32_t H, float eps) {
    kont_metal_encode_residual_rmsnorm_enc(rt, ensure_enc(cb, enc_ptr), bufX, bufAdd, bufW, w_off, bufY, B, H, eps);
}

static void encode_copy_k_to_v(id<MTLCommandBuffer> cb,
                               id<MTLComputeCommandEncoder> __strong *enc_ptr,
                               kont_metal_ctx_t *mc, uint32_t B, uint32_t kv_dim_l) {
    flush_enc(enc_ptr);
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    [blit copyFromBuffer:mc->buf_K sourceOffset:0
                toBuffer:mc->buf_V destinationOffset:0
                    size:(size_t)B * kv_dim_l * sizeof(float)];
    [blit endEncoding];
}

typedef struct {
    kont_metal_runtime_t        *rt;
    kont_metal_ctx_t            *mc;
    const kont_model_spec_t     *spec;
    kont_metal_cmd_slot_t       *slot;
    id<MTLCommandBuffer> __unsafe_unretained cb;
    id<MTLComputeCommandEncoder> __strong *active_enc;
    uint32_t B, H, KV, F, block_stride_elems, bh_len, bf_len;
    int use_f16_kv, use_q8_kv, use_lineage_gqa;
    const kont_lineage_plan_t *lineage_plan;
    int32_t deterministic_gemm, eff_logits;
    uint32_t slice_ls;
    uint8_t  exit_logits, exit_save_x;
} metal_gqa_vm_ctx_t;

static int32_t metal_gqa_vm_exec_op(void *vptr, uint32_t l, const kont_plan_op_t *op, int32_t gop, int32_t is_last_layer) {
    (void)op;
    metal_gqa_vm_ctx_t *vc = (metal_gqa_vm_ctx_t *)vptr;
    kont_metal_runtime_t *rt = vc->rt;
    kont_metal_ctx_t *mc = vc->mc;
    const kont_model_t *m = mc->model;
    const kont_model_spec_t *spec = vc->spec;
    kont_metal_layer_t *ml = &mc->layers[l];
    id<MTLCommandBuffer> cb = vc->cb;
    const uint32_t B = vc->B, H = vc->H, KV = vc->KV, F = vc->F;
    const int32_t deterministic_gemm = vc->deterministic_gemm;
    if (gop < 0) return KONT_PLAN_VM_CONT;

    const uint32_t hd_l     = kont_model_layer_head_dim(m, l);
    const uint32_t q_dim_l  = kont_model_layer_q_dim(m, l);
    const uint32_t kv_dim_l = kont_model_layer_kv_dim(m, l);
    const uint32_t k_eq_v_l = kont_model_layer_k_eq_v(m, l);
    const uint32_t swa_l    = kont_model_layer_swa_window(m, l);
    const float    r_theta_l = kont_model_layer_rope_theta(m, l);
    const uint32_t r_dim_l  = kont_model_layer_rope_dim(m, l);
    const int hetero_slab = (m->global_head_dim > 0u && m->layer_slab_offsets != NULL);
    const NSUInteger layer_slab_off = hetero_slab ? (NSUInteger)m->layer_slab_offsets[l] : 0u;
    const uint32_t rp_layer = hetero_slab ? 0u : l;

    host_rope_params_t rp = {
        B, q_dim_l, kv_dim_l, spec->n_heads, spec->n_kv_heads, hd_l,
        rp_layer, spec->tokens_per_block, vc->block_stride_elems, mc->max_blocks_per_seq,
        spec->has_qkv_bias, (spec->rope_kind == KONT_ROPE_NEOX) ? 1u : 0u,
        r_theta_l, r_dim_l, swa_l, k_eq_v_l, m->attn_logit_softcap, 0u
    };

    switch (gop) {
    case KONT_GRAPH_OP_RMSNORM_ATT:
        if (l == vc->slice_ls) {
            encode_rmsnorm(rt, cb, vc->active_enc, mc->buf_X, ml->rms_att, ml->rms_att_off, mc->buf_XB, B, H, m->rms_eps);
        }
        break;
    case KONT_GRAPH_OP_QKV_PROJ: {
        if (q_dim_l != H || kv_dim_l != KV || k_eq_v_l) {
            encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wq, ml->wq_off, mc->buf_Q, ml->wq_dt, ml->wq_scale_off, B, q_dim_l, H, deterministic_gemm);
            encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wk, ml->wk_off, mc->buf_K, ml->wk_dt, ml->wk_scale_off, B, kv_dim_l, H, deterministic_gemm);
            if (k_eq_v_l) {
                encode_copy_k_to_v(cb, vc->active_enc, mc, B, kv_dim_l);
            } else {
                encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wv, ml->wv_off, mc->buf_V, ml->wv_dt, ml->wv_scale_off, B, kv_dim_l, H, deterministic_gemm);
            }
            break;
        }
        const int qkv_q2t = (ml->wq_dt == KONT_DTYPE_PTQ1_0 &&
                             kont_metal_q2t_lookup_off(mc, ml->wq, ml->wq_off, H, H, NULL) != nil);
        if (ml->wq_dt == KONT_DTYPE_PTQ1_0) {
            id<MTLBuffer> ws[3] = { ml->wq, ml->wk, ml->wv };
            uint64_t      wo[3] = { ml->wq_off, ml->wk_off, ml->wv_off };
            id<MTLBuffer> cs[3] = { mc->buf_Q, mc->buf_K, mc->buf_V };
            kont_dtype_t dts[3] = { ml->wq_dt, ml->wk_dt, ml->wv_dt };
            uint32_t ns[3]      = { H, KV, KV };
            if ((!qkv_q2t && !(B == 1u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm))) ||
                !kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, ensure_enc(cb, vc->active_enc),
                                                          mc->buf_XB, 3u, ws, wo, cs, dts, ns, B, H, deterministic_gemm)) {
                encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wq, ml->wq_off, mc->buf_Q, ml->wq_dt, ml->wq_scale_off, B, H,  H, deterministic_gemm);
                encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wk, ml->wk_off, mc->buf_K, ml->wk_dt, ml->wk_scale_off, B, KV, H, deterministic_gemm);
                encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wv, ml->wv_off, mc->buf_V, ml->wv_dt, ml->wv_scale_off, B, KV, H, deterministic_gemm);
            }
            break;
        }
        if (kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) && B == 1u &&
            kont_frontier_ext_dtype_slot(ml->wq_dt) >= 0 &&
            ml->wq_dt == ml->wk_dt && ml->wk_dt == ml->wv_dt) {
            id<MTLBuffer> ws[3] = { ml->wq, ml->wk, ml->wv };
            uint64_t      wo[3] = { ml->wq_off, ml->wk_off, ml->wv_off };
            id<MTLBuffer> cs[3] = { mc->buf_Q, mc->buf_K, mc->buf_V };
            kont_dtype_t dts[3] = { ml->wq_dt, ml->wk_dt, ml->wv_dt };
            uint64_t so[3]      = { ml->wq_scale_off, ml->wk_scale_off, ml->wv_scale_off };
            uint32_t ns[3]      = { H, KV, KV };
            if (kont_metal_encode_ext_fast_multi_proj_off(rt, ensure_enc(cb, vc->active_enc),
                                                          mc->buf_XB, 3u, ws, wo, cs, dts, so, ns,
                                                          B, H, deterministic_gemm)) {
                break;
            }
        }
        if ((deterministic_gemm || kont_frontier_ext_dtype_slot(ml->wq_dt) >= 0) &&
            kont_dag_metal_fused_qkv_allowed(&mc->active_dag, B) &&
            ml->wq_off == 0ULL && ml->wk_off == 0ULL && ml->wv_off == 0ULL &&
            ml->wq_dt == ml->wk_dt && ml->wk_dt == ml->wv_dt &&
            kont_metal_encode_fused_qkv_ex(rt, ensure_enc(cb, vc->active_enc),
                                           mc->buf_XB, ml->wq, ml->wk, ml->wv,
                                           mc->buf_Q, mc->buf_K, mc->buf_V,
                                           ml->wq_dt, ml->wq_scale_off,
                                           ml->wk_dt, ml->wk_scale_off,
                                           ml->wv_dt, ml->wv_scale_off,
                                           B, H, KV)) {
            /* Single-pass 0-ULP fused QKV */
        } else {
            encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wq, ml->wq_off, mc->buf_Q, ml->wq_dt, ml->wq_scale_off, B, H,  H, deterministic_gemm);
            encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wk, ml->wk_off, mc->buf_K, ml->wk_dt, ml->wk_scale_off, B, KV, H, deterministic_gemm);
            encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wv, ml->wv_off, mc->buf_V, ml->wv_dt, ml->wv_scale_off, B, KV, H, deterministic_gemm);
        }
        break;
    }
    case KONT_GRAPH_OP_Q_PROJ:
        encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wq, ml->wq_off, mc->buf_Q, ml->wq_dt, ml->wq_scale_off, B, q_dim_l, H, deterministic_gemm);
        break;
    case KONT_GRAPH_OP_K_PROJ:
        encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wk, ml->wk_off, mc->buf_K, ml->wk_dt, ml->wk_scale_off, B, kv_dim_l, H, deterministic_gemm);
        break;
    case KONT_GRAPH_OP_V_PROJ:
        if (k_eq_v_l) {
            encode_copy_k_to_v(cb, vc->active_enc, mc, B, kv_dim_l);
        } else {
            encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wv, ml->wv_off, mc->buf_V, ml->wv_dt, ml->wv_scale_off, B, kv_dim_l, H, deterministic_gemm);
        }
        break;
    case KONT_GRAPH_OP_QK_NORM:
        if (ml->q_norm && ml->k_norm) {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, vc->active_enc);
            kont_metal_encode_head_rmsnorm_off(rt, enc, mc->buf_Q, ml->q_norm, ml->q_norm_off, B, spec->n_heads, hd_l, m->rms_eps);
            kont_metal_encode_head_rmsnorm_off(rt, enc, mc->buf_K, ml->k_norm, ml->k_norm_off, B, spec->n_kv_heads, hd_l, m->rms_eps);
        }
        if (ml->v_norm != nil) {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, vc->active_enc);
            kont_metal_encode_head_rmsnorm_off(rt, enc, mc->buf_V, ml->v_norm, ml->v_norm_off, B, spec->n_kv_heads, hd_l, m->rms_eps);
        }
        break;
    case KONT_GRAPH_OP_ROPE_SCATTER:
        kont_metal_encode_rope_scatter_at(rt, mc, vc->slot, ensure_enc(cb, vc->active_enc),
                                          ml, &rp, layer_slab_off, q_dim_l, vc->use_f16_kv, vc->use_q8_kv);
        if (!vc->eff_logits && !vc->exit_save_x && l + 1u == spec->n_layers)
            return KONT_PLAN_VM_LAYER_DONE;
        break;
    case KONT_GRAPH_OP_GQA_ATTN:
        kont_metal_encode_gqa_attention_at(rt, mc, vc->slot, ensure_enc(cb, vc->active_enc),
                                           &rp, layer_slab_off, vc->use_f16_kv, vc->use_q8_kv,
                                           vc->use_lineage_gqa, vc->lineage_plan);
        break;
    case KONT_GRAPH_OP_O_PROJ:
        encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->wo, ml->wo_off, mc->buf_XB2, ml->wo_dt, ml->wo_scale_off, B, H, q_dim_l, deterministic_gemm);
        break;
    case KONT_GRAPH_OP_RESIDUAL_RMS_FFN:
        if (ml->post_att_norm != nil) {
            encode_rmsnorm(rt, cb, vc->active_enc, mc->buf_XB2, ml->post_att_norm, ml->post_att_norm_off, mc->buf_XB2, B, H, m->rms_eps);
        }
        encode_residual_rmsnorm(rt, cb, vc->active_enc, mc->buf_X, mc->buf_XB2, ml->rms_ffn, ml->rms_ffn_off, mc->buf_XB, B, H, m->rms_eps);
        break;
    case KONT_GRAPH_OP_SPARSE_MOE_FFN:
        if (mc->mla_moe_ext) {
            id<MTLBuffer> next_rms = !is_last_layer ? mc->layers[l + 1u].rms_att : ((vc->exit_logits && vc->eff_logits) ? mc->rms_final : nil);
            uint64_t next_rms_off = !is_last_layer ? mc->layers[l + 1u].rms_att_off : ((vc->exit_logits && vc->eff_logits) ? mc->rms_final_off : 0ULL);
            kont_metal_encode_moe_ffn_layer_fused_rms(rt, mc, ensure_enc(cb, vc->active_enc), l, B, next_rms, next_rms_off);
        }
        break;
    case KONT_GRAPH_OP_DENSE_SWIGLU_FFN: {
        const int is_geglu = (m->ffn_act_kind == (uint32_t)KONT_ACT_GEGLU_TANH);
        const int ffn_q2t = (!is_geglu && ml->w_gate_dt == KONT_DTYPE_PTQ1_0 && ml->w_up_dt == KONT_DTYPE_PTQ1_0 &&
                             (kont_metal_q2t_lookup_off(mc, ml->w_gate, ml->w_gate_off, F, H, NULL) != nil ||
                              kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) ||
                              kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)));
        if (is_geglu) {
            encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->w_gate, ml->w_gate_off, mc->buf_HB,  ml->w_gate_dt, ml->w_gate_scale_off, B, F, H, deterministic_gemm);
            encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->w_up,   ml->w_up_off,   mc->buf_HB2, ml->w_up_dt,   ml->w_up_scale_off,   B, F, H, deterministic_gemm);
            kont_metal_encode_elemwise_buf2(ensure_enc(cb, vc->active_enc), rt->pso_geglu, mc->buf_HB, mc->buf_HB2, vc->bf_len);
        } else if (ffn_q2t &&
            kont_metal_q2t_encode_fused_swiglu_off(rt, mc, ensure_enc(cb, vc->active_enc),
                                                   mc->buf_XB, ml->w_gate, ml->w_gate_off,
                                                   ml->w_up, ml->w_up_off, mc->buf_HB,
                                                   B, F, H, deterministic_gemm)) {
        } else if (!ffn_q2t && ml->w_gate_dt != KONT_DTYPE_PTQ1_0 && kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) && B == 1u &&
            kont_frontier_ext_dtype_slot(ml->w_gate_dt) >= 0 &&
            ml->w_gate_dt == ml->w_up_dt &&
            kont_metal_encode_ext_fast_swiglu_off(rt, ensure_enc(cb, vc->active_enc),
                                                  mc->buf_XB, ml->w_gate, ml->w_gate_off, ml->w_up, ml->w_up_off, mc->buf_HB,
                                                  ml->w_gate_dt, ml->w_gate_scale_off,
                                                  ml->w_up_dt,   ml->w_up_scale_off,
                                                  B, F, H, deterministic_gemm)) {
        } else if (!ffn_q2t && ml->w_gate_off == 0ULL && ml->w_up_off == 0ULL &&
            ml->w_gate_dt != KONT_DTYPE_PTQ1_0 && (deterministic_gemm || kont_frontier_ext_dtype_slot(ml->w_gate_dt) >= 0) &&
            B <= (uint32_t)mc->active_dag.metal_fused_swiglu_max_b &&
            ml->w_gate_dt == ml->w_up_dt &&
            kont_metal_encode_fused_gate_up_swiglu_ex(rt, ensure_enc(cb, vc->active_enc),
                                                      mc->buf_XB, ml->w_gate, ml->w_up, mc->buf_HB,
                                                      ml->w_gate_dt, ml->w_gate_scale_off,
                                                      ml->w_up_dt,   ml->w_up_scale_off,
                                                      B, F, H)) {
        } else {
            encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->w_gate, ml->w_gate_off, mc->buf_HB,  ml->w_gate_dt, ml->w_gate_scale_off, B, F, H, deterministic_gemm);
            encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_XB, ml->w_up,   ml->w_up_off,   mc->buf_HB2, ml->w_up_dt,   ml->w_up_scale_off,   B, F, H, deterministic_gemm);
            kont_metal_encode_elemwise_buf2(ensure_enc(cb, vc->active_enc), rt->pso_swiglu, mc->buf_HB, mc->buf_HB2, vc->bf_len);
        }
        encode_gemm(rt, mc, cb, vc->active_enc, mc->buf_HB, ml->w_down, ml->w_down_off, mc->buf_XB2, ml->w_down_dt, ml->w_down_scale_off, B, H, F, deterministic_gemm);
        break;
    }
    case KONT_GRAPH_OP_RESIDUAL_ADD:
        if (spec->ffn_kind == KONT_FFN_SPARSE_MOE && mc->mla_moe_ext) {
            /* Fused inside KONT_GRAPH_OP_SPARSE_MOE_FFN. */
        } else {
            if (ml->post_ffn_norm != nil) {
                encode_rmsnorm(rt, cb, vc->active_enc, mc->buf_XB2, ml->post_ffn_norm, ml->post_ffn_norm_off, mc->buf_XB2, B, H, m->rms_eps);
            }
            if (!is_last_layer) {
                encode_residual_rmsnorm(rt, cb, vc->active_enc, mc->buf_X, mc->buf_XB2, mc->layers[l + 1u].rms_att, mc->layers[l + 1u].rms_att_off, mc->buf_XB, B, H, m->rms_eps);
            } else if (vc->exit_logits && vc->eff_logits) {
                encode_residual_rmsnorm(rt, cb, vc->active_enc, mc->buf_X, mc->buf_XB2, mc->rms_final, mc->rms_final_off, mc->buf_XB, B, H, m->rms_eps);
            } else {
                kont_metal_encode_elemwise_buf2(ensure_enc(cb, vc->active_enc), rt->pso_residual_add, mc->buf_X, mc->buf_XB2, vc->bh_len);
            }
        }
        break;
    default:
        break;
    }
    return KONT_PLAN_VM_CONT;
}

int kont_metal_encode_gqa_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                 const kont_model_spec_t *spec, const kont_plan_program_t *plan_bc,
                                 kont_batch_ctx_t *bc, kont_metal_cmd_slot_t *slot,
                                 id<MTLCommandBuffer> cb, id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                 uint32_t B, uint32_t block_stride_elems,
                                 int use_f16_kv, int use_q8_kv, int use_lineage_gqa,
                                 const kont_lineage_plan_t *lineage_plan,
                                 int32_t deterministic_gemm, int eff_logits,
                                 const kont_slice_plan_t *sp) {
    const kont_model_t *m = mc->model;
    const uint32_t H = m->hidden_dim, KV = m->kv_dim, F = m->ffn_dim;
    metal_gqa_vm_ctx_t vm_ctx = {
        rt, mc, spec, slot, cb, enc_ptr,
        B, H, KV, F, block_stride_elems, B * H, B * F,
        use_f16_kv, use_q8_kv, use_lineage_gqa, lineage_plan,
        deterministic_gemm, eff_logits, sp->ls, sp->exit_logits, sp->exit_save_x
    };
    return kont_plan_vm_exec_spec_range(plan_bc, spec->layer_ops, spec->layer_op_count,
                                        sp->ls, sp->le, spec->n_layers, deterministic_gemm ? 1u : 0u,
                                        metal_gqa_vm_exec_op, &vm_ctx,
                                        &mc->spec_op_dispatches, bc ? &bc->spec_op_dispatches : NULL);
}

void kont_metal_encode_final_logits(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                    kont_metal_cmd_slot_t *slot, id<MTLCommandBuffer> cb,
                                    id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                    uint32_t B, uint32_t sel_k, int eff_logits,
                                    int use_sparse_lm, int32_t deterministic_gemm) {
    const kont_model_t *m = mc->model;
    const uint32_t H = m->hidden_dim, V = m->vocab_size;
    if (m->n_layers == 0u) {
        encode_rmsnorm(rt, cb, enc_ptr, mc->buf_X, mc->rms_final, mc->rms_final_off, mc->buf_XB, B, H, m->rms_eps);
    }
    if (eff_logits == 2) {
        kont_metal_encode_gather_rows(rt, ensure_enc(cb, enc_ptr),
                                      mc->buf_XB, mc->buf_XB2, slot->buf_sel_idx, sel_k, H);
        encode_gemm(rt, mc, cb, enc_ptr, mc->buf_XB2, mc->lm_head, mc->lm_head_off, slot->buf_logits,
                    mc->lm_head_dt, mc->lm_head_scale_off, sel_k, V, H, deterministic_gemm);
        if (m->final_logit_softcap > 0.0f) {
            kont_metal_encode_softcap_inplace_f32(rt, ensure_enc(cb, enc_ptr), slot->buf_logits, sel_k * V, m->final_logit_softcap);
        }
        encode_bitset_argmax(rt, ensure_enc(cb, enc_ptr), slot, sel_k, V, mc->mask_n_words);
    } else if (use_sparse_lm) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        host_sparse_lm_params_t sp = {
            (mc->lm_head_dt == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(V, H) : 0ULL,
            B, H, KONT_SPARSE_LM_MAX_CANDS, 0u
        };
        [enc setComputePipelineState:(mc->lm_head_dt == KONT_DTYPE_Q4_0
                                      ? rt->pso_lm_head_sparse_q4
                                      : rt->pso_lm_head_sparse_f16)];
        [enc setBuffer:mc->buf_XB              offset:0 atIndex:0];
        [enc setBuffer:mc->lm_head             offset:(NSUInteger)mc->lm_head_off atIndex:1];
        [enc setBuffer:slot->buf_sparse_ids    offset:0 atIndex:2];
        [enc setBuffer:slot->buf_sparse_counts offset:0 atIndex:3];
        [enc setBuffer:slot->buf_out_tokens    offset:0 atIndex:4];
        [enc setBytes:&sp length:sizeof(sp) atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    } else {
        encode_gemm(rt, mc, cb, enc_ptr, mc->buf_XB, mc->lm_head, mc->lm_head_off, slot->buf_logits,
                    mc->lm_head_dt, mc->lm_head_scale_off, B, V, H, deterministic_gemm);
        if (m->final_logit_softcap > 0.0f) {
            kont_metal_encode_softcap_inplace_f32(rt, ensure_enc(cb, enc_ptr), slot->buf_logits, B * V, m->final_logit_softcap);
        }
        encode_bitset_argmax(rt, ensure_enc(cb, enc_ptr), slot, B, V, mc->mask_n_words);
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
