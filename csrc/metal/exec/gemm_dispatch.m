/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal GEMM, RMSNorm, 4-in-1 Split-K epilogue, and Sparse LM-Head encoders.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kontinuum_metal_helpers.h"
#include "backends/linear/kontinuum_linear_backend.h"


/* Scale-free Static-Shape Split-K policy: depends ONLY on static shape (N, K),
 * never on dynamic batch size B -> preserves bit-exact 0-ULP invariance across
 * B=1..512 while saturating GPU cores on narrow/square decode matrices:
 *  - K >= 4*N (w_down, wk/wv): 8-way Split-K (when nb >= 16, else 4-way)
 *  - K >= N   (wq, wo):        2-way Split-K (when nb >= 16) -> 1.51x-1.74x decode,
 *                              1.05x prefill with zero regression. */
static inline uint32_t kont_q4_splitk_count(uint32_t N, uint32_t K, uint32_t max_splitk_n) {
    uint32_t nb = K >> 5u;
    if (N == 0u || N > max_splitk_n || nb < 8u) return 1u;
    if ((uint64_t)K >= 4ULL * (uint64_t)N) return (nb >= 16u) ? KONT_Q4_MAX_SPLITK : 4u;
    if ((uint64_t)K >= (uint64_t)N && nb >= 16u) return 2u;
    return 1u;
}

static inline void encode_f32_to_f16(kont_metal_runtime_t *rt,
                                     id<MTLCommandBuffer> cb,
                                     id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                     id<MTLBuffer> src, id<MTLBuffer> dst, uint32_t len) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:rt->pso_f32_to_f16];
    [enc setBuffer:src offset:0 atIndex:0];
    [enc setBuffer:dst offset:0 atIndex:1];
    [enc setBytes:&len length:sizeof(len) atIndex:2];
    [enc dispatchThreads:MTLSizeMake(len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_encode_gemm_ex(kont_metal_runtime_t *rt,
                           kont_metal_ctx_t *mc,
                           id<MTLCommandBuffer> cb,
                           id<MTLComputeCommandEncoder> __strong *enc_ptr,
                           id<MTLBuffer> bufA,
                           id<MTLBuffer> bufW,
                           id<MTLBuffer> bufC,
                           uint32_t B, uint32_t N, uint32_t K,
                           int32_t deterministic_gemm, bool prefill,
                           bool reuse_prefilled_f16a,
                           id<MTLBuffer> bufA_f16_override,
                           bool defer_splitk) {
    /* Bare-device-pointer pluggable external C/C++ linear provider hook
     * (e.g. ggml / mlx-c). Zero overhead when unregistered (single acquire load);
     * respects fail-closed Audit0ULP mode (`deterministic_gemm != 0`). */
    const kont_linear_ops_t *ext_lin = kont_linear_get_external();
    if (ext_lin && !defer_splitk && !bufA_f16_override) {
        const kont_linear_exec_mode_t lin_mode =
            deterministic_gemm ? KONT_LINEAR_MODE_AUDIT_0ULP : KONT_LINEAR_MODE_FAST_COMMODITY;
        const kont_linear_ops_t *sel = kont_linear_select(KONT_DEV_METAL, lin_mode, mc->weight_dtype, NULL);
        if (sel && sel->id == KONT_LINEAR_PROV_EXTERNAL_C && sel->encode_gemm) {
            flush_enc(enc_ptr);
            kont_linear_gemm_desc_t desc = {
                .stream_or_cb = (__bridge void *)cb,
                .aux_state    = (void *)mc,
                .buf_a        = (__bridge void *)bufA,
                .buf_w        = (__bridge void *)bufW,
                .buf_c        = (__bridge void *)bufC,
                .B = B, .N = N, .K = K,
                .weight_dtype = mc->weight_dtype,
                .mode         = lin_mode,
                .prefill      = prefill ? 1 : 0
            };
            if (sel->encode_gemm(&desc) == 1) return;
        }
    }

    if (mc->weight_dtype == 2u) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        const uint32_t splits = kont_q4_splitk_count(N, K, mc->model->hidden_dim);
        id<MTLBuffer> dst = (splits > 1u) ? mc->buf_splitk_partials : bufC;
        id<MTLBuffer> af16 = bufA_f16_override ? bufA_f16_override : mc->buf_A_f16;
        host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(N, K), B, N, K, splits};
        if (B > 32u) {
            if (!reuse_prefilled_f16a && !bufA_f16_override) {
                encode_f32_to_f16(rt, cb, enc_ptr, bufA, af16, B * K);
            }
            [enc setComputePipelineState:rt->pso_gemm_q4_4sg_64x64_bk64_f16a];
            [enc setBuffer:af16 offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:dst  offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, splits)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else if (B == 1u && rt->seqfma_0ulp_verified) {
            /* Phase 12 Zero-TG Zero-Barrier Sequential-FMA 0-ULP Q4_0 GEMV (MaxThr=1024):
             * executes exact sequential IEEE-754 FMA matching Apple Silicon simdgroup_half8x8
             * MMA bit-for-bit (runtime-verified at init) at 101-165 GB/s (1.56x-2.24x decode). */
            if (!reuse_prefilled_f16a && !bufA_f16_override) {
                encode_f32_to_f16(rt, cb, enc_ptr, bufA, af16, B * K);
            }
            uint32_t tg_x = (64u / splits > 0u) ? (64u / splits) : 1u;
            if (tg_x > N) tg_x = N;
            [enc setComputePipelineState:rt->pso_gemv_q4_seqfma_b1_f16a];
            [enc setBuffer:af16 offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:dst  offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreads:MTLSizeMake(N, splits, 1)
                threadsPerThreadgroup:MTLSizeMake(tg_x, splits, 1)];
        } else if (B <= 8u) {
            /* Phase 11 compact-TG (1.5 KB) software-pipelined 1-SG 8x16 Q4_0 MMA
             * with pre-converted FP16 activation + static Split-K (0-ULP bit-exact). */
            if (!reuse_prefilled_f16a && !bufA_f16_override) {
                encode_f32_to_f16(rt, cb, enc_ptr, bufA, af16, B * K);
            }
            [enc setComputePipelineState:rt->pso_gemm_q4_1sg_8x16_f16a];
            [enc setBuffer:af16 offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:dst  offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, (B + 7u) / 8u, splits)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        } else {
            [enc setBuffer:bufA offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:dst  offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            if (B > 16u) {
                [enc setComputePipelineState:rt->pso_gemm_q4_32x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, splits)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else {
                [enc setComputePipelineState:rt->pso_gemm_q4_16x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, splits)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            }
        }
        if (splits > 1u && !defer_splitk) {
            uint32_t bn = B * N;
            [enc setComputePipelineState:rt->pso_splitk_reduce];
            [enc setBuffer:mc->buf_splitk_partials offset:0 atIndex:0];
            [enc setBuffer:bufC                    offset:0 atIndex:1];
            [enc setBytes:&p length:sizeof(p) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bn, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        return;
    }

    if (mc->weight_dtype == 1u) {
        /* Cross-kernel 0-ULP FP16-weight x FP32-activation `simdgroup_float8x8`
         * tiled GEMM family: zero FP16 activation rounding, 64x weight reuse on
         * prefill, and bit-exact 0-ULP invariance across B=1..2048. */
        if (deterministic_gemm || B < 24u) {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
            host_gemm_params_t p = {B, N, K};
            [enc setBuffer:bufA offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:bufC offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            if (mc->strict_qwen_f16) {
                /* Preserve the published GEMV reduction for decode and small chunks. */
                if (prefill && B >= 64u && B <= 8192u && K % 8u == 0 && N % 32u == 0 &&
                    rt->pso_gemm_f16_strict_tile.threadExecutionWidth == 32u &&
                    rt->pso_gemm_f16_strict_tile.maxTotalThreadsPerThreadgroup >= 128u) {
                    [enc setComputePipelineState:rt->pso_gemm_f16_strict_tile];
                    [enc dispatchThreadgroups:MTLSizeMake(N / 32u, (B + 1u) / 2u, 1)
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                } else {
                    [enc setComputePipelineState:rt->pso_gemv_f16_0ulp];
                    [enc dispatchThreadgroups:MTLSizeMake((N + 3u) / 4u, B, 1)
                        threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
                }
                return;
            }
            if (B >= 64u && (N & 63u) == 0u && (K & 31u) == 0u) {
                uint32_t B_full = B & ~63u;
                host_gemm_params_t pf = {B_full, N, K};
                [enc setComputePipelineState:rt->pso_gemm_f16_64x64_dirA];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:bufW offset:0 atIndex:1];
                [enc setBuffer:bufC offset:0 atIndex:2];
                [enc setBytes:&pf length:sizeof(pf) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(N / 64u, B_full / 64u, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                uint32_t B_rem = B - B_full;
                if (B_rem > 0u) {
                    host_gemm_params_t pr = {B_rem, N, K};
                    [enc setBuffer:bufA offset:(NSUInteger)((size_t)B_full * K * sizeof(float)) atIndex:0];
                    [enc setBuffer:bufW offset:0 atIndex:1];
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
            } else if (B > 32u) {
                [enc setComputePipelineState:rt->pso_gemm_f16_64x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (B > 16u) {
                [enc setComputePipelineState:rt->pso_gemm_f16_32x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else if (B > 8u) {
                [enc setComputePipelineState:rt->pso_gemm_f16_16x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, 1)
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
            MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW descriptor:descW];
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
        [enc setBuffer:bufW offset:0 atIndex:1];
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
        MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW descriptor:descW];
        MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC descriptor:descC];
        MPSMatrixMultiplication *mm = get_cached_mps_mm(rt, mc, B, N, K);
        [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
    }
}

void kont_metal_encode_gemm(kont_metal_runtime_t *rt,
                               kont_metal_ctx_t *mc,
                               id<MTLCommandBuffer> cb,
                               id<MTLComputeCommandEncoder> __strong *enc_ptr,
                               id<MTLBuffer> bufA,
                               id<MTLBuffer> bufW,
                               id<MTLBuffer> bufC,
                               uint32_t B, uint32_t N, uint32_t K,
                               int32_t deterministic_gemm, bool prefill,
                               bool reuse_prefilled_f16a) {
    kont_metal_encode_gemm_ex(rt, mc, cb, enc_ptr, bufA, bufW, bufC, B, N, K,
                   deterministic_gemm, prefill, reuse_prefilled_f16a, nil, false);
}

void kont_metal_encode_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                           id<MTLComputeCommandEncoder> __strong *enc_ptr,
                           id<MTLBuffer> bufX, id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                           uint32_t B, uint32_t H, float eps) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:rt->pso_rmsnorm_0ulp];
    host_rms_params_t p = {B, H, eps};
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufY offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_encode_rmsnorm_f16a(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                                id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                id<MTLBuffer> bufX, id<MTLBuffer> bufW, id<MTLBuffer> bufYf16,
                                uint32_t B, uint32_t H, float eps) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:rt->pso_rmsnorm_f16a_0ulp];
    host_rms_params_t p = {B, H, eps};
    [enc setBuffer:bufX    offset:0 atIndex:0];
    [enc setBuffer:bufW    offset:0 atIndex:1];
    [enc setBuffer:bufYf16 offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_encode_splitk_res_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                                      id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                      id<MTLBuffer> bufX, id<MTLBuffer> bufPartials,
                                      id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                                      uint32_t B, uint32_t H, uint32_t splits, float eps,
                                      bool out_f16) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:(out_f16 ? rt->pso_splitk_res_rmsnorm_f16a_0ulp
                                          : rt->pso_splitk_res_rmsnorm_f32_0ulp)];
    host_split_rms_params_t p = {B, H, splits, eps};
    [enc setBuffer:bufX        offset:0 atIndex:0];
    [enc setBuffer:bufPartials offset:0 atIndex:1];
    [enc setBuffer:bufW        offset:0 atIndex:2];
    [enc setBuffer:bufY        offset:0 atIndex:3];
    [enc setBytes:&p length:sizeof(p) atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

int kont_metal_try_prepare_sparse_lm_head(const kont_metal_ctx_t *mc,
                                      const kont_batch_ctx_t *bc,
                                      kont_metal_cmd_slot_t *slot,
                                      uint32_t B, uint32_t V) {
    if (mc->weight_dtype == 0u || B == 0u) return 0;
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

#endif /* KONT_ENABLE_METAL && __APPLE__ */
