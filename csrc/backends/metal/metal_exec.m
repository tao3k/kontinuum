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
#include <time.h>
#include <unistd.h>
#include <stdatomic.h>
#include <pthread/qos.h>
#import <os/lock.h>

static const kont_exec_ticket_t invalid_ticket = {
    .backend_id = (int32_t)KONT_BACKEND_METAL,
    .slot_id    = -1
};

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
    if (w_dt == KONT_DTYPE_BF16 || w_dt == KONT_DTYPE_FP8_E4M3 ||
        w_dt == KONT_DTYPE_Q8_0 || w_dt == KONT_DTYPE_Q4_K_M ||
        w_dt == KONT_DTYPE_Q6_K || w_dt == KONT_DTYPE_MXFP4 ||
        w_dt == KONT_DTYPE_PTQ1_0) {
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
            kont_metal_encode_ext_fast_gemv_off(rt, enc, bufA, bufW, w_off, bufC, w_dt, scale_off, B, N, K, deterministic_gemm)) {
            return;
        }
        kont_metal_encode_gemm_ext_off(rt, enc, bufA, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
        return;
    }
    if (w_dt == KONT_DTYPE_Q4_0) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(N, K), B, N, K, 0u};
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        /* Phase H1/I1 Occupancy-Optimal 0-ULP Q4_0 Tile Dispatch (Lean Thms 42 & 47):
         * N<=512 (W_kv) keeps 8x32 up to B<=128 (2.43x faster at B=64); N<=2048 keeps 8x32 for B<=24. */
        if ((N <= 512u && B <= 128u) || (N <= 2048u && B <= 24u)) {
            [enc setComputePipelineState:rt->pso_gemm_q4_8x32];
            [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else if (N <= 2048u) {
            if (B <= 32u) {
                [enc setComputePipelineState:rt->pso_gemm_q4_16x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else if (K >= 4096u) {
                [enc setComputePipelineState:rt->pso_gemm_q4_64x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else {
                [enc setComputePipelineState:rt->pso_gemm_q4_32x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            }
        } else if (B > 32u) {
            [enc setComputePipelineState:rt->pso_gemm_q4_64x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        } else if (B > 16u) {
            [enc setComputePipelineState:rt->pso_gemm_q4_32x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else if (B > 8u) {
            [enc setComputePipelineState:rt->pso_gemm_q4_16x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            [enc setComputePipelineState:rt->pso_gemm_q4_8x32];
            [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        return;
    }

    if (w_dt == KONT_DTYPE_F16) {
        /* Cross-kernel 0-ULP FP16-weight x FP32-activation `simdgroup_float8x8`
         * tiled GEMM family: zero FP16 activation rounding, 64x weight reuse on
         * prefill, and bit-exact 0-ULP invariance across B=1..2048. */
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
                /* Single-wave 64-aligned dispatch eliminates 187 tail launches on B=2047/1023/127. */
                uint32_t B_full = ((B & 63u) >= 48u && !is_logits_buf && B_pad <= mc->buf_batch_cap)
                                  ? B_pad : (B & ~63u);
                host_gemm_params_t pf = {B_full, N, K};
                [enc setComputePipelineState:rt->pso_gemm_f16_64x64_dirA];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
                [enc setBuffer:bufC offset:0 atIndex:2];
                [enc setBytes:&pf length:sizeof(pf) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(N / 64u, B_full / 64u, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                uint32_t B_rem = (B > B_full) ? (B - B_full) : 0u;
                if (B_rem > 0u) {
                    host_gemm_params_t pr = {B_rem, N, K};
                    [enc setBuffer:bufA offset:(NSUInteger)((size_t)B_full * K * sizeof(float)) atIndex:0];
                    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
                    [enc setBuffer:bufC offset:(NSUInteger)((size_t)B_full * N * sizeof(float)) atIndex:2];
                    [enc setBytes:&pr length:sizeof(pr) atIndex:3];
                    if (B_rem > 32u) {
                        [enc setComputePipelineState:rt->pso_gemm_f16_64x64];
                        [enc dispatchThreadgroups:MTLSizeMake(N / 64u, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    } else if (B_rem > 16u) {
                        [enc setComputePipelineState:rt->pso_gemm_f16_32x64];
                        [enc dispatchThreadgroups:MTLSizeMake(N / 64u, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    } else if (B_rem > 8u) {
                        [enc setComputePipelineState:rt->pso_gemm_f16_16x64];
                        [enc dispatchThreadgroups:MTLSizeMake(N / 64u, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    } else {
                        [enc setComputePipelineState:rt->pso_gemm_f16_8x32];
                        [enc dispatchThreadgroups:MTLSizeMake(N / 32u, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    }
                }
            } else if (N <= 1024u && B <= 64u) {
                /* Phase H1 Occupancy-Optimal FP16 8x32 (2.0x-4.27x faster than 16x64/32x64 on N<=1024). */
                [enc setComputePipelineState:rt->pso_gemm_f16_8x32];
                [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else if (B > 32u) {
                [enc setComputePipelineState:rt->pso_gemm_f16_64x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (B > 24u) {
                [enc setComputePipelineState:rt->pso_gemm_f16_32x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else {
                [enc setComputePipelineState:rt->pso_gemm_f16_8x32];
                [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            }
        } else {
            uint32_t bk_len = B * K;
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
            [enc setComputePipelineState:rt->pso_f32_to_f16];
            [enc setBuffer:bufA          offset:0 atIndex:0];
            [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:1];
            [enc setBytes:&bk_len length:sizeof(bk_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bk_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            flush_enc(enc_ptr);

            MPSMatrixDescriptor *descA = [MPSMatrixDescriptor matrixDescriptorWithRows:B columns:K
                                                                              rowBytes:(size_t)K * sizeof(uint16_t)
                                                                              dataType:MPSDataTypeFloat16];
            MPSMatrixDescriptor *descW = [MPSMatrixDescriptor matrixDescriptorWithRows:N columns:K
                                                                              rowBytes:(size_t)K * sizeof(uint16_t)
                                                                              dataType:MPSDataTypeFloat16];
            MPSMatrixDescriptor *descC = [MPSMatrixDescriptor matrixDescriptorWithRows:B columns:N
                                                                              rowBytes:(size_t)N * sizeof(float)
                                                                              dataType:MPSDataTypeFloat32];
            MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:mc->buf_A_f16 descriptor:descA];
            MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW offset:(NSUInteger)w_off descriptor:descW];
            MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC descriptor:descC];
            MPSMatrixMultiplication *mm = get_cached_mps_mm(rt, mc, B, N, K);
            [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
        }
        return;
    }

    if (deterministic_gemm || B < 32u) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        [enc setComputePipelineState:rt->pso_gemm_0ulp];
        host_gemm_params_t p = {B, N, K};
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        NSUInteger tx = (N >= 64u) ? 32u : ((N >= 16u) ? 16u : 8u);
        NSUInteger ty = (B >= 8u)  ? 8u  : B;
        [enc dispatchThreads:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(tx, ty, 1)];
    } else {
        flush_enc(enc_ptr);
        MPSMatrixDescriptor *descA = [MPSMatrixDescriptor matrixDescriptorWithRows:B columns:K
                                                                          rowBytes:(size_t)K * sizeof(float)
                                                                          dataType:MPSDataTypeFloat32];
        MPSMatrixDescriptor *descW = [MPSMatrixDescriptor matrixDescriptorWithRows:N columns:K
                                                                          rowBytes:(size_t)K * sizeof(float)
                                                                          dataType:MPSDataTypeFloat32];
        MPSMatrixDescriptor *descC = [MPSMatrixDescriptor matrixDescriptorWithRows:B columns:N
                                                                          rowBytes:(size_t)N * sizeof(float)
                                                                          dataType:MPSDataTypeFloat32];
        MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:bufA descriptor:descA];
        MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW offset:(NSUInteger)w_off descriptor:descW];
        MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC descriptor:descC];
        MPSMatrixMultiplication *mm = get_cached_mps_mm(rt, mc, B, N, K);
        [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
    }
}

static void encode_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                           id<MTLComputeCommandEncoder> __strong *enc_ptr,
                           id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufY,
                           uint32_t B, uint32_t H, float eps) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
    host_rms_params_t p = {B, H, eps};
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufY offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static void encode_residual_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                                    id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                    id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                    id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufY,
                                    uint32_t B, uint32_t H, float eps) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:kont_metal_active_pso_residual_rmsnorm(rt)];
    host_rms_params_t p = {B, H, eps};
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufAdd offset:0 atIndex:1];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:2];
    [enc setBuffer:bufY offset:0 atIndex:3];
    [enc setBytes:&p length:sizeof(p) atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static kont_exec_ticket_t submit_locked(kont_metal_ctx_t *mc, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                        int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !plan || !bc || bc->cur_batch == 0 || mc->submitted_epoch == UINT64_MAX) return invalid_ticket;
    const kont_model_t *m = mc->model;
    const uint32_t B  = bc->cur_batch;
    const uint32_t H  = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F  = m->ffn_dim;
    const uint32_t V  = m->vocab_size;
    if (B > mc->max_batch) return invalid_ticket;
    mc->active_dag = plan->dag;
    if (m->weight_mem_mode != 1u && m->weight_mem_mode != 3u) kont_metal_q2t_ensure_repacked(rt, mc);

    int32_t slot_id = -1;
    for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
        if (!mc->slots[s].in_flight) { slot_id = (int32_t)s; break; }
    }
    if (slot_id < 0) return invalid_ticket;

    kont_metal_cmd_slot_t *slot = &mc->slots[slot_id];

    const uint8_t lstage = (m->loop_adapter && mc->looped_ext) ? bc->looped_stage_mode : 0u;
    if (lstage != 0u) {
        if (!bc->looped_anchor_buf || !bc->looped_core0_buf || bc->looped_buf_cap_rows < B) return invalid_ticket;
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            if (mc->slots[s].in_flight) return invalid_ticket; /* require quiescent shared looped staging bufs */
        }
    }

    @autoreleasepool {
        if (lstage == 3u) compute_logits = 0;
        uint32_t sel_k = (compute_logits == 2) ? kont_metal_prepare_selective_rows(bc, slot, B) : 0u;
        const int eff_logits = (compute_logits == 2) ? (sel_k > 0u ? 2 : 0) : (compute_logits ? 1 : 0);
        const uint32_t logits_rows = (eff_logits == 2) ? sel_k : B;
        if (eff_logits) {
            if (!kont_metal_ensure_slot_mask_capacity(rt->device, mc, slot, logits_rows) ||
                !kont_metal_ensure_slot_logits_capacity(rt->device, mc, slot, logits_rows)) {
                return invalid_ticket;
            }
        }

        int32_t  *in_toks    = (int32_t  *)slot->buf_in_tokens.contents;
        uint32_t *positions  = (uint32_t *)slot->buf_positions.contents;
        int32_t  *page_table = (int32_t  *)slot->buf_page_table.contents;
        uint32_t *has_mask   = (uint32_t *)slot->buf_has_mask.contents;
        uint64_t *mask_words = (uint64_t *)slot->buf_mask_words.contents;

        static _Thread_local int s_metal_qos_elevated = 0;
        if (!s_metal_qos_elevated) {
            (void)pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
            s_metal_qos_elevated = 1;
        }
        const kont_exec_ticket_t ticket = {
            (int32_t)KONT_BACKEND_METAL, slot_id, mc->queue_instance, mc->submitted_epoch + 1, plan->plan_id
        };
        int32_t wfd = atomic_load_explicit(&mc->wake_fd, memory_order_acquire);
        KontMetalFence *fence = [[KontMetalFence alloc] initWithTicket:ticket wakeFd:wfd];
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        if (!fence || !cb) return invalid_ticket;

        /* Pass 1: validate all batch rows and ensure writable/COW-isolated blocks. */
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            int32_t tid = bc->in_tokens[b];
            uint32_t pos = bc->positions[b];
            if (!seq || seq->arena != mc->arena || tid < 0 || (uint32_t)tid >= V) return invalid_ticket;
            uint32_t blk_idx = pos / m->tokens_per_block;
            if (blk_idx >= mc->max_blocks_per_seq) return invalid_ticket;
            if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return invalid_ticket;
            if (m->ssm_decoupled_pool && kont_seq_ensure_writable_ssm_slot(seq) < 0) return invalid_ticket;
        }

        /* Pass 1b (Quint `invNoGpuUseAfterFree`): retain COW pins for every unique seq
         * referenced by this in-flight GPU command buffer until fence retirement. */
        slot->pinned_count = 0u;
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            int seen = 0;
            for (uint32_t k = 0; k < b; ++k) {
                if (bc->seqs[k] == seq) { seen = 1; break; }
            }
            if (!seen) {
                kont_seq_t *pin = kont_seq_fork(seq);
                if (!pin) {
                    for (uint32_t j = 0; j < slot->pinned_count; ++j) {
                        kont_seq_release_all(slot->pinned_seqs[j]);
                        slot->pinned_seqs[j] = NULL;
                    }
                    slot->pinned_count = 0u;
                    return invalid_ticket;
                }
                slot->pinned_seqs[slot->pinned_count++] = pin;
            }
        }

        const int use_sparse_lm = (eff_logits == 1 && compute_logits != 3) ? kont_metal_prepare_sparse_lm_head(mc, bc, slot, B, V) : 0;

        /* Pass 2: populate per-slot Metal input metadata, page tables, and vocab masks. */
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            uint32_t pos = bc->positions[b];
            uint32_t blk_idx = pos / m->tokens_per_block;
            in_toks[b]   = bc->in_tokens[b];
            positions[b] = pos;
            memcpy(page_table + (size_t)b * mc->max_blocks_per_seq,
                   seq->block_ids,
                   (size_t)(blk_idx + 1u) * sizeof(int32_t));
            const kont_bitset_t *bs = bc->masks[b];
            if (eff_logits == 1 && !use_sparse_lm && bs && bs->n_words >= mc->mask_n_words) {
                has_mask[b] = 1u;
                memcpy(mask_words + (size_t)b * mc->mask_n_words,
                       bs->words,
                       (size_t)mc->mask_n_words * sizeof(uint64_t));
            } else if (eff_logits == 1) {
                has_mask[b] = 0u;
            }
        }
        if (eff_logits == 2) {
            kont_metal_populate_selective_masks(mc, bc, slot, sel_k);
        }

        const uint32_t kv_dt = kont_model_kv_dtype(m);
        const int use_q8_kv  = (kv_dt == (uint32_t)KONT_DTYPE_Q8_0);
        const int use_f16_kv = (kv_dt == (uint32_t)KONT_DTYPE_F16);
        const uint32_t kv_mul_check = m->n_heads / m->n_kv_heads;
        kont_lineage_plan_t lineage_plan;
        memset(&lineage_plan, 0, sizeof(lineage_plan));
        const int use_lineage_gqa =
            ((mc->active_dag.flags & KONT_DAG_METAL_HYBRID_LINEAGE) != 0u &&
             mc->spec.state_kind == (uint32_t)KONT_STATE_PAGED_KV &&
             (use_f16_kv || use_q8_kv) && m->tokens_per_block == 16u &&
             kv_mul_check <= 8u && (m->head_dim == 128u || m->head_dim == 64u) &&
             (B >= 4u || (m->head_dim == 128u && B >= 3u)) &&
             kont_metal_build_lineage_plan(bc, m->tokens_per_block, m->head_dim,
                                           (uint32_t *)slot->buf_lineage_rows.contents,
                                           (uint32_t *)slot->buf_row_shared_blks.contents,
                                           &lineage_plan) &&
             ((m->head_dim == 128u && B >= 4u) || B >= 5u || lineage_plan.total_slabs_saved >= 128u));
        if (use_lineage_gqa) {
            uint64_t per_layer_kv_bytes = (uint64_t)m->tokens_per_block * (uint64_t)kont_kv_slot_bytes(KV, kv_dt);
            mc->lineage_gqa_batches += 1ULL;
            mc->lineage_shared_slabs_saved += lineage_plan.total_slabs_saved * (uint64_t)m->n_layers;
            mc->lineage_kv_bytes_saved += lineage_plan.total_slabs_saved * (uint64_t)m->n_layers * per_layer_kv_bytes;
        }

        id<MTLComputeCommandEncoder> active_enc = nil;

        if (lstage == 2u) {
            id<MTLBuffer> buf_anchor = kont_metal_looped_buf(mc, 0);
            id<MTLBuffer> buf_m_prev = kont_metal_looped_buf(mc, 1);
            if (!buf_anchor || !buf_m_prev) {
                for (uint32_t j = 0; j < slot->pinned_count; ++j) {
                    kont_seq_release_all(slot->pinned_seqs[j]);
                    slot->pinned_seqs[j] = NULL;
                }
                slot->pinned_count = 0u;
                return invalid_ticket;
            }
            size_t x_bytes = (size_t)B * H * sizeof(float);
            memcpy(buf_anchor.contents, bc->looped_anchor_buf, x_bytes);
            memcpy(buf_m_prev.contents, bc->looped_core0_buf,  x_bytes);
            memcpy(mc->buf_X.contents,  bc->looped_core0_buf,  x_bytes);
        } else {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
            kont_metal_encode_embed(rt, enc, mc, slot->buf_in_tokens, B, H, V);
            if (m->hadamard_inv_embed && m->hadamard_block > 0u && mc->looped_ext) {
                kont_metal_looped_encode_fwht(mc, enc, mc->buf_X, mc->buf_X, B, H, m->hadamard_block, 1u);
            }
        }

        const uint32_t block_stride_elems = use_q8_kv
            ? mc->arena->bytes_per_block
            : (mc->arena->bytes_per_block / (uint32_t)(use_f16_kv ? sizeof(uint16_t) : sizeof(float)));
        const uint32_t bh_len = B * H;
        const uint32_t bf_len = B * F;

        /* Declarative `ModelSpec` Graph IR execution driver (ADR-0051 Scheme-driven QKV). */
        kont_model_spec_t eff_spec_buf = mc->spec;
        kont_model_spec_apply_dag(&eff_spec_buf, &mc->active_dag);
        const kont_model_spec_t *spec = &eff_spec_buf;
        bc->last_layer_op_count = spec->layer_op_count;
        bc->last_spec_topology_digest = spec->topology_digest_fnv64;
        if ((spec->attn_kind == KONT_ATTN_MLA_LATENT ||
             spec->attn_kind == KONT_ATTN_MLA_SPARSE_DSA) && mc->mla_moe_ext) {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
            kont_metal_encode_mla_moe_layers(rt, mc, slot, enc, B, eff_logits);
            mc->spec_op_dispatches += (uint64_t)spec->n_layers * (uint64_t)spec->layer_op_count;
        } else if (spec->attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM && mc->hybrid_ssm_ext) {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
            if (!kont_metal_encode_hybrid_ssm_layers(rt, mc, bc, slot, (uint32_t)slot_id, enc, B, deterministic_gemm, eff_logits)) {
                if (active_enc) [active_enc endEncoding];
                for (uint32_t j = 0; j < slot->pinned_count; ++j) {
                    kont_seq_release_all(slot->pinned_seqs[j]);
                    slot->pinned_seqs[j] = NULL;
                }
                slot->pinned_count = 0u;
                return invalid_ticket;
            }
            mc->spec_op_dispatches += (uint64_t)spec->n_layers * (uint64_t)spec->layer_op_count;
        } else {
        for (uint32_t l = 0; l < spec->n_layers; ++l) {
            kont_metal_layer_t *ml = &mc->layers[l];
            host_rope_params_t rp = {
                B, H, KV, spec->n_heads, spec->n_kv_heads, spec->head_dim,
                l, spec->tokens_per_block, block_stride_elems, mc->max_blocks_per_seq,
                spec->has_qkv_bias, (spec->rope_kind == KONT_ROPE_NEOX) ? 1u : 0u, m->rope_theta, m->rope_dim
            };
            int layer_done = 0;
            const kont_plan_op_t *pops = NULL;
            uint32_t op_cnt = plan->plan_bytecode
                              ? kont_plan_program_layer_ops(plan->plan_bytecode, l, &pops)
                              : spec->layer_op_count;
            for (uint32_t oi = 0u; oi < op_cnt && !layer_done; ++oi) {
                int32_t gop = pops ? kont_plan_opcode_to_graph_op(pops[oi].opcode)
                                   : (int32_t)spec->layer_ops[oi];
                if (gop < 0) continue;
                mc->spec_op_dispatches += 1ULL;
                bc->spec_op_dispatches += 1ULL;
                switch (gop) {
                case KONT_GRAPH_OP_RMSNORM_ATT:
                    /* Layer 0 pre-attention norm; layers > 0 already fused into prev RESIDUAL_ADD. */
                    if (l == 0u) {
                        encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, ml->rms_att, ml->rms_att_off, mc->buf_XB, B, H, m->rms_eps);
                    }
                    break;
                case KONT_GRAPH_OP_QKV_PROJ: {
                    const int qkv_q2t = (ml->wq_dt == KONT_DTYPE_PTQ1_0 &&
                                         kont_metal_q2t_lookup_off(mc, ml->wq, ml->wq_off, H, H, NULL) != nil);
                    if (ml->wq_dt == KONT_DTYPE_PTQ1_0) {
                        id<MTLBuffer> ws[3] = { ml->wq, ml->wk, ml->wv };
                        uint64_t      wo[3] = { ml->wq_off, ml->wk_off, ml->wv_off };
                        id<MTLBuffer> cs[3] = { mc->buf_Q, mc->buf_K, mc->buf_V };
                        kont_dtype_t dts[3] = { ml->wq_dt, ml->wk_dt, ml->wv_dt };
                        uint32_t ns[3]      = { H, KV, KV };
                        if ((!qkv_q2t && !(B == 1u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm))) ||
                            !kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, ensure_enc(cb, &active_enc),
                                                                      mc->buf_XB, 3u, ws, wo, cs, dts, ns, B, H, deterministic_gemm)) {
                            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wq, ml->wq_off, mc->buf_Q, ml->wq_dt, ml->wq_scale_off, B, H,  H, deterministic_gemm);
                            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wk, ml->wk_off, mc->buf_K, ml->wk_dt, ml->wk_scale_off, B, KV, H, deterministic_gemm);
                            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wv, ml->wv_off, mc->buf_V, ml->wv_dt, ml->wv_scale_off, B, KV, H, deterministic_gemm);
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
                        if (kont_metal_encode_ext_fast_multi_proj_off(rt, ensure_enc(cb, &active_enc),
                                                                      mc->buf_XB, 3u, ws, wo, cs, dts, so, ns,
                                                                      B, H, deterministic_gemm)) {
                            break;
                        }
                    }
                    if ((deterministic_gemm || kont_frontier_ext_dtype_slot(ml->wq_dt) >= 0) &&
                        kont_dag_metal_fused_qkv_allowed(&mc->active_dag, B) &&
                        ml->wq_off == 0ULL && ml->wk_off == 0ULL && ml->wv_off == 0ULL &&
                        ml->wq_dt == ml->wk_dt && ml->wk_dt == ml->wv_dt &&
                        kont_metal_encode_fused_qkv_ex(rt, ensure_enc(cb, &active_enc),
                                                       mc->buf_XB, ml->wq, ml->wk, ml->wv,
                                                       mc->buf_Q, mc->buf_K, mc->buf_V,
                                                       ml->wq_dt, ml->wq_scale_off,
                                                       ml->wk_dt, ml->wk_scale_off,
                                                       ml->wv_dt, ml->wv_scale_off,
                                                       B, H, KV)) {
                        /* P3b & ADR-0035 Single-Pass Fused QKV (Lean Thms 32 & 158): 100% 0-ULP! */
                    } else {
                        encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wq, ml->wq_off, mc->buf_Q, ml->wq_dt, ml->wq_scale_off, B, H,  H, deterministic_gemm);
                        encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wk, ml->wk_off, mc->buf_K, ml->wk_dt, ml->wk_scale_off, B, KV, H, deterministic_gemm);
                        encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wv, ml->wv_off, mc->buf_V, ml->wv_dt, ml->wv_scale_off, B, KV, H, deterministic_gemm);
                    }
                    break;
                }
                case KONT_GRAPH_OP_Q_PROJ:
                    encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wq, ml->wq_off, mc->buf_Q, ml->wq_dt, ml->wq_scale_off, B, H, H, deterministic_gemm);
                    break;
                case KONT_GRAPH_OP_K_PROJ:
                    encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wk, ml->wk_off, mc->buf_K, ml->wk_dt, ml->wk_scale_off, B, KV, H, deterministic_gemm);
                    break;
                case KONT_GRAPH_OP_V_PROJ:
                    encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wv, ml->wv_off, mc->buf_V, ml->wv_dt, ml->wv_scale_off, B, KV, H, deterministic_gemm);
                    break;
                case KONT_GRAPH_OP_QK_NORM:
                    if (ml->q_norm && ml->k_norm) {
                        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                        kont_metal_encode_head_rmsnorm_off(rt, enc, mc->buf_Q, ml->q_norm, ml->q_norm_off, B, spec->n_heads, spec->head_dim, m->rms_eps);
                        kont_metal_encode_head_rmsnorm_off(rt, enc, mc->buf_K, ml->k_norm, ml->k_norm_off, B, spec->n_kv_heads, spec->head_dim, m->rms_eps);
                    }
                    break;
                case KONT_GRAPH_OP_ROPE_SCATTER: {
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    if (use_q8_kv) {
                        [enc setComputePipelineState:rt->pso_rope_scatter_q8_0];
                    } else {
                        [enc setComputePipelineState:(use_f16_kv ? rt->pso_rope_scatter_f16 : rt->pso_rope_scatter)];
                    }
                    [enc setBuffer:mc->buf_Q            offset:0 atIndex:0];
                    [enc setBuffer:mc->buf_K            offset:0 atIndex:1];
                    [enc setBuffer:mc->buf_V            offset:0 atIndex:2];
                    [enc setBuffer:mc->slab_buf         offset:0 atIndex:3];
                    [enc setBuffer:slot->buf_page_table offset:0 atIndex:4];
                    [enc setBuffer:slot->buf_positions  offset:0 atIndex:5];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                    [enc setBuffer:ml->bq               offset:(NSUInteger)ml->bq_off atIndex:7];
                    [enc setBuffer:ml->bk               offset:(NSUInteger)ml->bk_off atIndex:8];
                    [enc setBuffer:ml->bv               offset:(NSUInteger)ml->bv_off atIndex:9];
                    if (use_q8_kv) {
                        [enc dispatchThreadgroups:MTLSizeMake(spec->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                    } else {
                        [enc dispatchThreads:MTLSizeMake(H / 2u, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
                    }
                    if (!eff_logits && l + 1u == spec->n_layers) {
                        layer_done = 1;
                    }
                    break;
                }
                case KONT_GRAPH_OP_GQA_ATTN: {
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    const uint32_t kv_mul = spec->n_heads / spec->n_kv_heads;
                    if (use_lineage_gqa) {
                        kont_metal_encode_lineage_gqa(rt, mc, slot, enc, &rp, &lineage_plan);
                    } else if ((use_f16_kv || use_q8_kv) && spec->tokens_per_block == 16u && kv_mul <= 8u &&
                        (spec->head_dim == 128u || spec->head_dim == 64u)) {
                        if (B <= 2u) {
                            id<MTLComputePipelineState> pso_1r = use_q8_kv
                                ? (spec->head_dim == 128u ? rt->pso_flash_gqa_q8_s8_1row_d128 : rt->pso_flash_gqa_q8_s8_1row_d64)
                                : (spec->head_dim == 128u ? rt->pso_flash_gqa_f16_s8_1row_d128 : rt->pso_flash_gqa_f16_s8_1row_d64);
                            [enc setComputePipelineState:pso_1r];
                            [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                            [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                            [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                            [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                            [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                            [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                            [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                            [enc dispatchThreadgroups:MTLSizeMake(spec->n_kv_heads, B, 8)
                                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                        } else {
                            id<MTLComputePipelineState> pso_c8 = use_q8_kv
                                ? (spec->head_dim == 128u ? rt->pso_flash_gqa_q8_s8_d128 : rt->pso_flash_gqa_q8_s8_d64)
                                : (spec->head_dim == 128u ? rt->pso_flash_gqa_f16_s8_d128 : rt->pso_flash_gqa_f16_s8_d64);
                            [enc setComputePipelineState:pso_c8];
                            [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                            [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                            [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                            [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                            [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                            [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                            [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                            [enc dispatchThreadgroups:MTLSizeMake(spec->n_kv_heads, (B + 7u) / 8u, 8)
                                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                        }

                        [enc setComputePipelineState:kont_metal_active_pso_flash_gqa_merge(rt)];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
                        [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
                        [enc dispatchThreadgroups:MTLSizeMake(spec->n_heads, B, 1)
                            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                    } else {
                        [enc setComputePipelineState:(use_q8_kv ? rt->pso_paged_gqa_q8_0 : (use_f16_kv ? rt->pso_paged_gqa_f16 : rt->pso_paged_gqa))];
                        [enc setBuffer:mc->buf_Q            offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf         offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions  offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_XB           offset:0 atIndex:4];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:5];
                        [enc dispatchThreadgroups:MTLSizeMake(spec->n_heads, B, 1)
                            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    }
                    break;
                }
                case KONT_GRAPH_OP_O_PROJ:
                    encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wo, ml->wo_off, mc->buf_XB2, ml->wo_dt, ml->wo_scale_off, B, H, H, deterministic_gemm);
                    break;
                case KONT_GRAPH_OP_RESIDUAL_RMS_FFN:
                    encode_residual_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->buf_XB2, ml->rms_ffn, ml->rms_ffn_off, mc->buf_XB, B, H, m->rms_eps);
                    break;
                case KONT_GRAPH_OP_SPARSE_MOE_FFN:
                    if (mc->mla_moe_ext) {
                        id<MTLBuffer> next_rms = (l + 1u < spec->n_layers)
                            ? mc->layers[l + 1u].rms_att
                            : (eff_logits ? mc->rms_final : nil);
                        uint64_t next_rms_off = (l + 1u < spec->n_layers)
                            ? mc->layers[l + 1u].rms_att_off
                            : (eff_logits ? mc->rms_final_off : 0ULL);
                        kont_metal_encode_moe_ffn_layer_fused_rms(rt, mc, ensure_enc(cb, &active_enc), l, B, next_rms, next_rms_off);
                    }
                    break;
                case KONT_GRAPH_OP_DENSE_SWIGLU_FFN: {
                    const int ffn_q2t = (ml->w_gate_dt == KONT_DTYPE_PTQ1_0 && ml->w_up_dt == KONT_DTYPE_PTQ1_0 &&
                                         (kont_metal_q2t_lookup_off(mc, ml->w_gate, ml->w_gate_off, F, H, NULL) != nil ||
                                          (B == 1u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm))));
                    if (ffn_q2t &&
                        kont_metal_q2t_encode_fused_swiglu_off(rt, mc, ensure_enc(cb, &active_enc),
                                                               mc->buf_XB, ml->w_gate, ml->w_gate_off,
                                                               ml->w_up, ml->w_up_off, mc->buf_HB,
                                                               B, F, H, deterministic_gemm)) {
                        /* 0-ULP Q2T Fused Gate+Up+SwiGLU */
                    } else if (!ffn_q2t && ml->w_gate_dt != KONT_DTYPE_PTQ1_0 && kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) && B == 1u &&
                        kont_frontier_ext_dtype_slot(ml->w_gate_dt) >= 0 &&
                        ml->w_gate_dt == ml->w_up_dt &&
                        kont_metal_encode_ext_fast_swiglu_off(rt, ensure_enc(cb, &active_enc),
                                                              mc->buf_XB, ml->w_gate, ml->w_gate_off, ml->w_up, ml->w_up_off, mc->buf_HB,
                                                              ml->w_gate_dt, ml->w_gate_scale_off,
                                                              ml->w_up_dt,   ml->w_up_scale_off,
                                                              B, F, H, deterministic_gemm)) {
                        /* FastCommodity 0-SRAM Fused Gate+Up+SwiGLU (B == 1, Scheme-gated). */
                    } else if (!ffn_q2t && ml->w_gate_off == 0ULL && ml->w_up_off == 0ULL &&
                        ml->w_gate_dt != KONT_DTYPE_PTQ1_0 && (deterministic_gemm || kont_frontier_ext_dtype_slot(ml->w_gate_dt) >= 0) &&
                        B <= (uint32_t)mc->active_dag.metal_fused_swiglu_max_b &&
                        ml->w_gate_dt == ml->w_up_dt &&
                        kont_metal_encode_fused_gate_up_swiglu_ex(rt, ensure_enc(cb, &active_enc),
                                                                  mc->buf_XB, ml->w_gate, ml->w_up, mc->buf_HB,
                                                                  ml->w_gate_dt, ml->w_gate_scale_off,
                                                                  ml->w_up_dt,   ml->w_up_scale_off,
                                                                  B, F, H)) {
                        /* P3 & ADR-0035 0-ULP Fused Gate+Up+SwiGLU (Lean Thms 27 & 157): bit-exact! */
                    } else {
                        encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_gate, ml->w_gate_off, mc->buf_HB,  ml->w_gate_dt, ml->w_gate_scale_off, B, F, H, deterministic_gemm);
                        encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_up,   ml->w_up_off,   mc->buf_HB2, ml->w_up_dt,   ml->w_up_scale_off,   B, F, H, deterministic_gemm);
                        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                        [enc setComputePipelineState:rt->pso_swiglu];
                        [enc setBuffer:mc->buf_HB  offset:0 atIndex:0];
                        [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
                        [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
                        [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    }
                    encode_gemm(rt, mc, cb, &active_enc, mc->buf_HB, ml->w_down, ml->w_down_off, mc->buf_XB2, ml->w_down_dt, ml->w_down_scale_off, B, H, F, deterministic_gemm);
                    break;
                }
                case KONT_GRAPH_OP_RESIDUAL_ADD:
                    if (spec->ffn_kind == KONT_FFN_SPARSE_MOE && mc->mla_moe_ext) {
                        /* Residual reduction + next-layer RMSNorm already fused in KONT_GRAPH_OP_SPARSE_MOE_FFN. */
                    } else {
                        if (l + 1u < spec->n_layers) {
                            encode_residual_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->buf_XB2, mc->layers[l + 1u].rms_att, mc->layers[l + 1u].rms_att_off, mc->buf_XB, B, H, m->rms_eps);
                        } else if (eff_logits) {
                            encode_residual_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->buf_XB2, mc->rms_final, mc->rms_final_off, mc->buf_XB, B, H, m->rms_eps);
                        } else {
                            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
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
            }
        }
        }

        if (eff_logits) {
            if (m->n_layers == 0u) {
                encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->rms_final, mc->rms_final_off, mc->buf_XB, B, H, m->rms_eps);
            }
            if (eff_logits == 2) {
                kont_metal_encode_gather_rows(rt, ensure_enc(cb, &active_enc),
                                              mc->buf_XB, mc->buf_XB2, slot->buf_sel_idx, sel_k, H);
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB2, mc->lm_head, mc->lm_head_off, slot->buf_logits, mc->lm_head_dt, mc->lm_head_scale_off, sel_k, V, H, deterministic_gemm);
                host_argmax_params_t ap = {sel_k, V, mc->mask_n_words};
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_bitset_argmax];
                [enc setBuffer:slot->buf_logits     offset:0 atIndex:0];
                [enc setBuffer:slot->buf_mask_words offset:0 atIndex:1];
                [enc setBuffer:slot->buf_has_mask   offset:0 atIndex:2];
                [enc setBuffer:slot->buf_out_tokens offset:0 atIndex:3];
                [enc setBytes:&ap length:sizeof(ap) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(sel_k, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (use_sparse_lm) {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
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
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, mc->lm_head, mc->lm_head_off, slot->buf_logits, mc->lm_head_dt, mc->lm_head_scale_off, B, V, H, deterministic_gemm);

                host_argmax_params_t ap = {B, V, mc->mask_n_words};
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_bitset_argmax];
                [enc setBuffer:slot->buf_logits     offset:0 atIndex:0];
                [enc setBuffer:slot->buf_mask_words offset:0 atIndex:1];
                [enc setBuffer:slot->buf_has_mask   offset:0 atIndex:2];
                [enc setBuffer:slot->buf_out_tokens offset:0 atIndex:3];
                [enc setBytes:&ap length:sizeof(ap) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
        }
        flush_enc(&active_enc);

        if (mc->shared_event && mc->event_listener) {
            [cb encodeSignalEvent:mc->shared_event value:ticket.submit_epoch];
            [mc->shared_event notifyListener:mc->event_listener
                                     atValue:ticket.submit_epoch
                                       block:^(id<MTLSharedEvent> ev, uint64_t val) {
                (void)ev; (void)val;
                [fence signalDoneOnce];
            }];
        }
        [cb addCompletedHandler:^(id<MTLCommandBuffer> completedCb) {
            (void)completedCb;
            [fence signalDoneOnce];
        }];

        kont_exec_plan_retain(plan);
        slot->pinned_plan = plan;
        slot->cb = cb;
        slot->fence = fence;
        mc->submitted_epoch = ticket.submit_epoch;
        slot->batch_len = (int32_t)B;
        slot->compute_logits = eff_logits;
        slot->looped_stage_mode = lstage;
        slot->in_flight = 1;
        [cb commit];
        return ticket;
    }
}

kont_exec_ticket_t kont_metal_plugin_submit_ticket(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                                   int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc || !plan) return invalid_ticket;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_exec_ticket_t ticket = submit_locked(mc, plan, bc, deterministic_gemm, compute_logits);
    os_unfair_lock_unlock(&mc->owner_lock);
    return ticket;
}

int32_t kont_metal_plugin_await_ticket(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bc) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc || ticket.backend_id != (int32_t)KONT_BACKEND_METAL ||
        ticket.queue_instance != mc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_METAL_SLOTS) return 0;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_metal_cmd_slot_t *slot = &mc->slots[ticket.slot_id];
    if (!slot->in_flight || slot->retiring || ticket.submit_epoch != slot->fence.ticket.submit_epoch ||
        ticket.submit_epoch != mc->retired_epoch + 1) {
        os_unfair_lock_unlock(&mc->owner_lock);
        return 0;
    }
    slot->retiring = 1;
    KontMetalFence *wait_fence = slot->fence;
    id<MTLCommandBuffer> wait_cb = slot->cb;
    os_unfair_lock_unlock(&mc->owner_lock);

    @autoreleasepool {
        struct timespec tw0, tw1;
        clock_gettime(CLOCK_MONOTONIC, &tw0);
        if (wait_fence) {
            dispatch_semaphore_wait(wait_fence.done, DISPATCH_TIME_FOREVER);
        }
        [wait_cb waitUntilCompleted];
        clock_gettime(CLOCK_MONOTONIC, &tw1);
        double wait_ms = ((double)(tw1.tv_sec - tw0.tv_sec) * 1000.0) +
                         ((double)(tw1.tv_nsec - tw0.tv_nsec) * 1e-6);

        os_unfair_lock_lock(&mc->owner_lock);
        int32_t had_err = slot->cb.status == MTLCommandBufferStatusError;
        if (had_err) {
            fprintf(stderr, "kontinuum_metal: command buffer error: %s\n",
                    (slot->cb && slot->cb.error) ? [[slot->cb.error localizedDescription] UTF8String] : "unknown");
        } else {
            double gpu_start = (double)slot->cb.GPUStartTime;
            double gpu_end   = (double)slot->cb.GPUEndTime;
            if (gpu_end >= gpu_start && gpu_start > 0.0) {
                double active_ms = (gpu_end - gpu_start) * 1000.0;
                double union_add_ms = active_ms;
                double overlap_add_ms = 0.0;
                double gap_ms = 0.0;
                if (mc->gpu_cmd_count == 0ULL) {
                    mc->gpu_window_start_s = gpu_start;
                    mc->gpu_window_end_s   = gpu_end;
                    mc->gpu_merged_end_s   = gpu_end;
                } else {
                    if (gpu_start >= mc->gpu_merged_end_s) {
                        gap_ms = (gpu_start - mc->gpu_merged_end_s) * 1000.0;
                        mc->gpu_merged_end_s = gpu_end;
                    } else if (gpu_end > mc->gpu_merged_end_s) {
                        union_add_ms = (gpu_end - mc->gpu_merged_end_s) * 1000.0;
                        overlap_add_ms = active_ms - union_add_ms;
                        mc->gpu_merged_end_s = gpu_end;
                    } else {
                        union_add_ms = 0.0;
                        overlap_add_ms = active_ms;
                    }
                    if (gpu_start < mc->gpu_window_start_s) mc->gpu_window_start_s = gpu_start;
                    if (gpu_end > mc->gpu_window_end_s) mc->gpu_window_end_s = gpu_end;
                }
                mc->gpu_cmd_count += 1ULL;
                mc->gpu_active_ms_total += active_ms;
                mc->gpu_union_active_ms_total += union_add_ms;
                mc->gpu_overlap_ms_total += overlap_add_ms;
                mc->gpu_gap_ms_total += gap_ms;
                mc->host_wait_ms_total += wait_ms;
                mc->last_gpu_active_ms = active_ms;
                mc->last_gpu_gap_ms = gap_ms;
                mc->last_host_wait_ms = wait_ms;
                mc->prev_gpu_end_s = gpu_end;
            }
        }
        int32_t ran = had_err ? 0 : slot->batch_len;
        if (!had_err && (slot->looped_stage_mode == 1u || slot->looped_stage_mode == 3u) &&
            bc && bc->looped_anchor_buf && bc->looped_core0_buf &&
            ran > 0 && bc->looped_buf_cap_rows >= (uint32_t)ran) {
            id<MTLBuffer> buf_anchor = kont_metal_looped_buf(mc, 0);
            id<MTLBuffer> buf_m_prev = kont_metal_looped_buf(mc, 1);
            if (buf_anchor && buf_m_prev) {
                size_t x_bytes = (size_t)ran * mc->model->hidden_dim * sizeof(float);
                memcpy(bc->looped_anchor_buf, buf_anchor.contents, x_bytes);
                memcpy(bc->looped_core0_buf,  buf_m_prev.contents, x_bytes);
            }
        }
        slot->looped_stage_mode = 0u;
        kont_metal_unpack_selective_results(mc, slot, ticket.slot_id, bc, ran);
        /* Deferred COW KV slab & refcounted plan reclamation (Lean Thm 8 & 16). */
        for (uint32_t j = 0u; j < slot->pinned_count; ++j) {
            if (slot->pinned_seqs[j]) {
                kont_seq_release_all(slot->pinned_seqs[j]);
                slot->pinned_seqs[j] = NULL;
            }
        }
        slot->pinned_count = 0u;
        kont_exec_plan_t *rel_plan = slot->pinned_plan;
        slot->pinned_plan = NULL;
        slot->cb = nil;
        mc->retired_epoch = ticket.submit_epoch;
        slot->fence = nil;
        slot->retiring = 0;
        slot->in_flight = 0;
        os_unfair_lock_unlock(&mc->owner_lock);
        if (rel_plan) kont_exec_plan_release(rel_plan);
        return ran;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
