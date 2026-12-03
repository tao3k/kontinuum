/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Live-Evolution Isolated Metal Candidate PSO Hot-Compile, 0-ULP Diff Gate,
 * `B=1 == B=N` Batch-Invariance Verification, Read-Only Input/Weight FNV-1a
 * Integrity Guard, and ARC-Safe Atomic Live PSO Promotion / Genesis Rollback.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "shaders_looped_depth.h"

#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static _Atomic int32_t  g_metal_eval_healthy = 1;
static _Atomic uint64_t g_metal_eval_compile_us = 0;
static _Atomic uint64_t g_metal_eval_baseline_us = 0;
static _Atomic uint64_t g_metal_eval_candidate_us = 0;
static _Atomic uint64_t g_metal_pso_generation = 0;

static uint64_t kont_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000ULL + (uint64_t)(ts.tv_nsec / 1000L);
}

static uint64_t kont_fnv1a64_bytes(const void *ptr, size_t nbytes) {
    const uint8_t *p = (const uint8_t *)ptr;
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0; i < nbytes; ++i) {
        h ^= (uint64_t)p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

int32_t  kont_metal_eval_is_healthy(void)       { return atomic_load_explicit(&g_metal_eval_healthy, memory_order_acquire); }
void     kont_metal_eval_trip_fault(void)       { atomic_store_explicit(&g_metal_eval_healthy, 0, memory_order_release); }
void     kont_metal_eval_reset_worker(void)     { atomic_store_explicit(&g_metal_eval_healthy, 1, memory_order_release); }
uint64_t kont_metal_eval_last_compile_us(void)  { return atomic_load_explicit(&g_metal_eval_compile_us, memory_order_acquire); }
uint64_t kont_metal_eval_last_baseline_us(void) { return atomic_load_explicit(&g_metal_eval_baseline_us, memory_order_acquire); }
uint64_t kont_metal_eval_last_candidate_us(void){ return atomic_load_explicit(&g_metal_eval_candidate_us, memory_order_acquire); }
uint64_t kont_metal_pso_generation(void)        { return atomic_load_explicit(&g_metal_pso_generation, memory_order_acquire); }

static MTLCompileOptions *make_strict_msl_opts(void) {
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
    return opts;
}

static id<MTLComputePipelineState> compile_candidate_pso(kont_metal_runtime_t *rt,
                                                         const char *msl_source,
                                                         const char *fn_name) {
    uint64_t t0 = kont_now_us();
    NSString *srcStr = [NSString stringWithUTF8String:msl_source];
    NSString *fnStr  = [NSString stringWithUTF8String:fn_name];
    id<MTLComputePipelineState> pso = nil;
    if (srcStr && fnStr) {
        NSError *err = nil;
        id<MTLLibrary> lib = [rt->device newLibraryWithSource:srcStr options:make_strict_msl_opts() error:&err];
        if (lib) pso = kont_metal_compile_pso(rt->device, lib, fnStr);
    }
    atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
    return pso;
}

int32_t kont_metal_verify_msl_compiles(const char *msl_source, const char *fn_name) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name) return -1;
    @autoreleasepool { return (compile_candidate_pso(rt, msl_source, fn_name) != nil) ? 1 : 0; }
}

static int eval_commit_cb(id<MTLCommandBuffer> cb, _Atomic uint64_t *metric_us) {
    uint64_t t0 = kont_now_us();
    [cb commit];
    [cb waitUntilCompleted];
    if (metric_us) {
        uint64_t us = kont_now_us() - t0;
        if (cb.GPUEndTime > cb.GPUStartTime) us = (uint64_t)((cb.GPUEndTime - cb.GPUStartTime) * 1e6);
        atomic_store_explicit(metric_us, us, memory_order_release);
    }
    if (cb.status != MTLCommandBufferStatusCompleted) {
        kont_metal_eval_trip_fault();
        return 0;
    }
    return 1;
}

static int eval_run_cb(kont_metal_runtime_t *rt, _Atomic uint64_t *metric_us,
                       void (^encode_fn)(id<MTLComputeCommandEncoder>)) {
    id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    encode_fn(enc);
    [enc endEncoding];
    return eval_commit_cb(cb, metric_us);
}

static id<MTLBuffer> eval_alloc_buf(kont_metal_runtime_t *rt, size_t nbytes) {
    return [rt->device newBufferWithLength:nbytes options:MTLResourceStorageModeShared];
}

static void eval_fill_signs(float *s, uint32_t dim) {
    for (uint32_t i = 0u; i < dim; ++i) s[i] = ((i * 2654435761u) & 1u) ? -1.0f : 1.0f;
}

static int32_t eval_rms_common(const char *msl_source, const char *fn_name,
                               uint32_t dim, uint32_t batch_size, int is_res,
                               id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim == 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t x_bytes   = (size_t)batch_size * row_bytes;
        id<MTLBuffer> bufXBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXCand  = is_res ? eval_alloc_buf(rt, x_bytes)   : bufXBase;
        id<MTLBuffer> bufXCand1 = is_res ? eval_alloc_buf(rt, row_bytes) : bufXBase;
        id<MTLBuffer> bufAdd    = is_res ? eval_alloc_buf(rt, x_bytes)   : nil;
        id<MTLBuffer> bufW      = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufYBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufYCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufYCand1 = eval_alloc_buf(rt, row_bytes);
        if (!bufXBase || !bufXCand || !bufXCand1 || (is_res && !bufAdd) ||
            !bufW || !bufYBase || !bufYCand || !bufYCand1) return -4;

        float *xb = (float *)bufXBase.contents, *w = (float *)bufW.contents;
        float *ad = is_res ? (float *)bufAdd.contents : NULL;
        for (uint32_t i = 0u; i < dim; ++i) w[i] = 0.75f + 0.001f * (float)(i % 31u);
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t i = 0u; i < dim; ++i) {
                size_t idx = (size_t)b * dim + i;
                xb[idx] = ((float)((b * 37u + i * 17u) % 97u) - 48.0f) * 0.05f;
                if (ad) ad[idx] = ((float)((b * 23u + i * 29u) % 89u) - 44.0f) * 0.03f;
            }
        }
        if (is_res) {
            memcpy(bufXCand.contents,  bufXBase.contents, x_bytes);
            memcpy(bufXCand1.contents, bufXBase.contents, row_bytes);
        }
        memset(bufYBase.contents, 0, x_bytes);
        memset(bufYCand.contents, 0, x_bytes);
        memset(bufYCand1.contents, 0, row_bytes);

        uint64_t ro0_fp = kont_fnv1a64_bytes(is_res ? bufAdd.contents : bufXBase.contents, x_bytes);
        uint64_t w_fp   = kont_fnv1a64_bytes(bufW.contents, row_bytes);
        host_rms_params_t pN = {batch_size, dim, 1e-6f}, p1 = {1u, dim, 1e-6f};

        int (^dispatch_rms)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>,
                            const host_rms_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bx, id<MTLBuffer> by,
                 const host_rms_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bx offset:0 atIndex:0];
                uint32_t idx = 1u;
                if (is_res) [enc setBuffer:bufAdd offset:0 atIndex:idx++];
                [enc setBuffer:bufW offset:0 atIndex:idx++];
                [enc setBuffer:by   offset:0 atIndex:idx++];
                [enc setBytes:p length:sizeof(*p) atIndex:idx];
                [enc dispatchThreadgroups:MTLSizeMake(p->B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            });
        };

        id<MTLComputePipelineState> base_pso = is_res ? rt->base_pso_residual_add_rmsnorm_0ulp : rt->base_pso_rmsnorm_0ulp;
        if (!dispatch_rms(base_pso, bufXBase,  bufYBase,  &pN, &g_metal_eval_baseline_us) ||
            !dispatch_rms(cand_pso, bufXCand,  bufYCand,  &pN, &g_metal_eval_candidate_us) ||
            !dispatch_rms(cand_pso, bufXCand1, bufYCand1, &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(is_res ? bufAdd.contents : bufXBase.contents, x_bytes) != ro0_fp ||
            kont_fnv1a64_bytes(bufW.contents, row_bytes) != w_fp) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        int ok = (memcmp(bufYBase.contents, bufYCand.contents, x_bytes) == 0) &&
                 (memcmp(bufYCand1.contents, bufYCand.contents, row_bytes) == 0);
        if (is_res) {
            ok = ok && (memcmp(bufXBase.contents, bufXCand.contents, x_bytes) == 0) &&
                       (memcmp(bufXCand1.contents, bufXCand.contents, row_bytes) == 0);
        }
        if (ok) { if (out_pso) *out_pso = cand_pso; return 1; }
        return 0;
    }
}

int32_t kont_metal_eval_rmsnorm_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_rms_common(s, fn, d, b, 0, NULL);
}
int32_t kont_metal_eval_residual_rmsnorm_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_rms_common(s, fn, d, b, 1, NULL);
}

static int32_t eval_head_rmsnorm_internal(const char *msl_source, const char *fn_name,
                                          uint32_t head_dim, uint32_t batch_size,
                                          id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || head_dim < 32u || (head_dim & 31u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t n_heads = (head_dim == 256u) ? 24u : 16u;
        size_t w_bytes   = (size_t)head_dim * sizeof(float);
        size_t row_bytes = (size_t)n_heads * w_bytes;
        size_t x_bytes   = (size_t)batch_size * row_bytes;
        id<MTLBuffer> bufXBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXCand1 = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufW      = eval_alloc_buf(rt, w_bytes);
        if (!bufXBase || !bufXCand || !bufXCand1 || !bufW) return -4;

        float *xb = (float *)bufXBase.contents, *w = (float *)bufW.contents;
        for (uint32_t d = 0u; d < head_dim; ++d) w[d] = 0.8f + 0.002f * (float)(d % 29u);
        for (size_t i = 0; i < (size_t)batch_size * n_heads * head_dim; ++i) {
            xb[i] = sinf(0.13f * (float)(i + 1u)) * 1.1f;
        }
        memcpy(bufXCand.contents,  bufXBase.contents, x_bytes);
        memcpy(bufXCand1.contents, bufXBase.contents, row_bytes);
        uint64_t w_fp = kont_fnv1a64_bytes(bufW.contents, w_bytes);

        host_head_rms_params_t pN = {batch_size, n_heads, head_dim, 1e-6f};
        host_head_rms_params_t p1 = {1u, n_heads, head_dim, 1e-6f};
        int (^dispatch_hrms)(id<MTLComputePipelineState>, id<MTLBuffer>,
                             const host_head_rms_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bx,
                 const host_head_rms_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bx   offset:0 atIndex:0];
                [enc setBuffer:bufW offset:0 atIndex:1];
                [enc setBytes:p length:sizeof(*p) atIndex:2];
                [enc dispatchThreadgroups:MTLSizeMake(n_heads, p->B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            });
        };

        if (!dispatch_hrms(rt->base_pso_head_rmsnorm_0ulp, bufXBase,  &pN, &g_metal_eval_baseline_us) ||
            !dispatch_hrms(cand_pso,                       bufXCand,  &pN, &g_metal_eval_candidate_us) ||
            !dispatch_hrms(cand_pso,                       bufXCand1, &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufW.contents, w_bytes) != w_fp) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufXBase.contents, bufXCand.contents, x_bytes) == 0 &&
            memcmp(bufXCand1.contents, bufXCand.contents, row_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_head_rmsnorm_candidate_0ulp(const char *s, const char *fn, uint32_t hd, uint32_t b) {
    return eval_head_rmsnorm_internal(s, fn, hd, b, NULL);
}

static int32_t eval_q4_gemm_internal(const char *msl_source, const char *fn_name,
                                     uint32_t dim, uint32_t batch_size,
                                     id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim == 0u || (dim & 31u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t qs_off    = kont_q4_qs_bytes(dim, dim);
        size_t mat_bytes = kont_q4_matrix_bytes(dim, dim);
        id<MTLBuffer> bufA     = eval_alloc_buf(rt, row_bytes * batch_size);
        id<MTLBuffer> bufW     = eval_alloc_buf(rt, mat_bytes);
        id<MTLBuffer> bufCBase = eval_alloc_buf(rt, row_bytes * batch_size);
        id<MTLBuffer> bufCCand = eval_alloc_buf(rt, row_bytes * batch_size);
        id<MTLBuffer> bufCC1   = eval_alloc_buf(rt, row_bytes);
        if (!bufA || !bufW || !bufCBase || !bufCCand || !bufCC1) return -4;

        float *a = (float *)bufA.contents;
        uint8_t *wraw = (uint8_t *)bufW.contents;
        uint32_t *qs = (uint32_t *)wraw, nb = dim / 32u;
        __fp16 *sc = (__fp16 *)(wraw + qs_off);
        for (uint32_t n = 0u; n < dim; ++n) {
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                sc[(size_t)n * nb + blk] = (__fp16)(0.03f + 0.01f * sinf((float)(n * 17u + blk)));
                for (uint32_t w = 0u; w < 4u; ++w)
                    qs[((size_t)n * nb + blk) * 4u + w] = 0x9753ECA8u ^ ((n + 1u) * 2654435761u + blk * 31u + w);
            }
        }
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t k = 0u; k < dim; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.25f;
                a[(size_t)b * dim + k] = (b == 0u) ? base : (base * 0.7f + (float)(b % 5u) * 0.05f);
            }
        }
        memset(bufCBase.contents, 0, row_bytes * batch_size);
        memset(bufCCand.contents, 0, row_bytes * batch_size);
        memset(bufCC1.contents,   0, row_bytes);

        uint64_t a_fp = kont_fnv1a64_bytes(bufA.contents, row_bytes * batch_size);
        uint64_t w_fp = kont_fnv1a64_bytes(bufW.contents, mat_bytes);
        host_q4_gemm_params_t pN = {(uint64_t)qs_off, batch_size, dim, dim, 0u};
        host_q4_gemm_params_t p1 = {(uint64_t)qs_off, 1u, dim, dim, 0u};
        MTLSize gridN = MTLSizeMake((dim + 63u) / 64u, (batch_size + 7u) / 8u, 1);
        MTLSize grid1 = MTLSizeMake((dim + 63u) / 64u, 1, 1);

        int (^dispatch_q4)(id<MTLComputePipelineState>, id<MTLBuffer>,
                           const host_q4_gemm_params_t *, MTLSize, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bc,
                 const host_q4_gemm_params_t *p, MTLSize grid, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:bufW offset:0 atIndex:1];
                [enc setBuffer:bc   offset:0 atIndex:2];
                [enc setBytes:p length:sizeof(*p) atIndex:3];
                [enc dispatchThreadgroups:grid threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            });
        };

        if (!dispatch_q4(rt->base_pso_gemm_q4_8x64, bufCBase, &pN, gridN, &g_metal_eval_baseline_us) ||
            !dispatch_q4(cand_pso,                  bufCCand, &pN, gridN, &g_metal_eval_candidate_us) ||
            !dispatch_q4(cand_pso,                  bufCC1,   &p1, grid1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufA.contents, row_bytes * batch_size) != a_fp ||
            kont_fnv1a64_bytes(bufW.contents, mat_bytes) != w_fp) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufCBase.contents, bufCCand.contents, row_bytes * batch_size) == 0 &&
            memcmp(bufCC1.contents, bufCCand.contents, row_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_q4_gemm_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_q4_gemm_internal(s, fn, d, b, NULL);
}

static int32_t eval_flash_gqa_internal(const char *msl_source, const char *fn_name,
                                       uint32_t n_heads, uint32_t batch_size,
                                       id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || n_heads == 0u || (n_heads & 1u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t head_dim = 64u, n_kv_heads = (n_heads >= 4u) ? (n_heads / 4u) : 1u;
        const uint32_t H = n_heads * head_dim, KV = n_kv_heads * head_dim;
        const uint32_t tpb = 16u, shared_blocks = 4u, max_blocks_per_seq = shared_blocks + 1u;
        const uint32_t total_slabs = shared_blocks + batch_size, block_stride_elems = 2u * tpb * KV;

        size_t row_bytes      = (size_t)H * sizeof(float);
        size_t q_bytes        = (size_t)batch_size * row_bytes;
        size_t slab_bytes     = (size_t)total_slabs * block_stride_elems * sizeof(__fp16);
        size_t pt_bytes       = (size_t)batch_size * max_blocks_per_seq * sizeof(int32_t);
        size_t pos_bytes      = (size_t)batch_size * sizeof(uint32_t);
        size_t split_o_bytes  = (size_t)batch_size * 8u * H * sizeof(float);
        size_t split_ms_bytes = (size_t)batch_size * 8u * n_heads * 2u * sizeof(float);

        id<MTLBuffer> bufQ        = eval_alloc_buf(rt, q_bytes);
        id<MTLBuffer> bufSlab     = eval_alloc_buf(rt, slab_bytes);
        id<MTLBuffer> bufPT       = eval_alloc_buf(rt, pt_bytes);
        id<MTLBuffer> bufPos      = eval_alloc_buf(rt, pos_bytes);
        id<MTLBuffer> bufSplitO   = eval_alloc_buf(rt, split_o_bytes);
        id<MTLBuffer> bufSplitMS  = eval_alloc_buf(rt, split_ms_bytes);
        id<MTLBuffer> bufOutBase  = eval_alloc_buf(rt, q_bytes);
        id<MTLBuffer> bufOutCand  = eval_alloc_buf(rt, q_bytes);
        id<MTLBuffer> bufOutCand1 = eval_alloc_buf(rt, row_bytes);
        if (!bufQ || !bufSlab || !bufPT || !bufPos || !bufSplitO || !bufSplitMS ||
            !bufOutBase || !bufOutCand || !bufOutCand1) return -4;

        float *q = (float *)bufQ.contents;
        for (size_t i = 0; i < (size_t)batch_size * H; ++i) q[i] = sinf((float)(i * 13u + 7u) * 0.017f) * 0.6f;
        __fp16 *slabs = (__fp16 *)bufSlab.contents;
        for (size_t i = 0; i < (size_t)total_slabs * block_stride_elems; ++i) slabs[i] = (__fp16)(cosf((float)(i * 11u + 3u) * 0.019f) * 0.4f);
        int32_t *pt = (int32_t *)bufPT.contents;
        uint32_t *pos = (uint32_t *)bufPos.contents;
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t k = 0u; k < shared_blocks; ++k) pt[(size_t)b * max_blocks_per_seq + k] = (int32_t)k;
            pt[(size_t)b * max_blocks_per_seq + shared_blocks] = (int32_t)(shared_blocks + b);
            pos[b] = shared_blocks * tpb + (b % tpb);
        }
        memset(bufOutBase.contents, 0, q_bytes);
        memset(bufOutCand.contents, 0, q_bytes);
        memset(bufOutCand1.contents, 0, row_bytes);

        host_rope_params_t rp = {
            batch_size, H, KV, n_heads, n_kv_heads, head_dim, 0u, tpb,
            block_stride_elems, max_blocks_per_seq, 0u, 1u, 10000.0f, 0u
        };
        host_rope_params_t rp1 = rp;
        rp1.B = 1u;

        if (!eval_run_cb(rt, NULL, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:rt->pso_flash_gqa_f16_s8_d64];
                [enc setBuffer:bufQ       offset:0 atIndex:0];
                [enc setBuffer:bufSlab    offset:0 atIndex:1];
                [enc setBuffer:bufPT      offset:0 atIndex:2];
                [enc setBuffer:bufPos     offset:0 atIndex:3];
                [enc setBuffer:bufSplitO  offset:0 atIndex:4];
                [enc setBuffer:bufSplitMS offset:0 atIndex:5];
                [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, 8) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            })) return -4;

        uint64_t fp_o  = kont_fnv1a64_bytes(bufSplitO.contents, split_o_bytes);
        uint64_t fp_ms = kont_fnv1a64_bytes(bufSplitMS.contents, split_ms_bytes);

        int (^dispatch_merge)(id<MTLComputePipelineState>, id<MTLBuffer>,
                              const host_rope_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bout,
                 const host_rope_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bufSplitO  offset:0 atIndex:0];
                [enc setBuffer:bufSplitMS offset:0 atIndex:1];
                [enc setBuffer:bout       offset:0 atIndex:2];
                [enc setBytes:p length:sizeof(*p) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(n_heads, p->B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            });
        };

        if (!dispatch_merge(rt->base_pso_flash_gqa_f16_s8_merge, bufOutBase,  &rp,  &g_metal_eval_baseline_us) ||
            !dispatch_merge(cand_pso,                             bufOutCand,  &rp,  &g_metal_eval_candidate_us) ||
            !dispatch_merge(cand_pso,                             bufOutCand1, &rp1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufSplitO.contents, split_o_bytes) != fp_o ||
            kont_fnv1a64_bytes(bufSplitMS.contents, split_ms_bytes) != fp_ms) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufOutBase.contents, bufOutCand.contents, q_bytes) == 0 &&
            memcmp(bufOutCand1.contents, bufOutCand.contents, row_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_flash_gqa_candidate_0ulp(const char *s, const char *fn, uint32_t nh, uint32_t b) {
    return eval_flash_gqa_internal(s, fn, nh, b, NULL);
}

static id<MTLComputePipelineState> ensure_base_fwht_pso(kont_metal_runtime_t *rt, int kind) {
    id<MTLComputePipelineState> __strong *slots[5] = {
        &rt->base_pso_rmsnorm_fwht_0ulp, &rt->base_pso_residual_rmsnorm_fwht_0ulp,
        &rt->base_pso_gdn_v_perm_fwht_0ulp, &rt->base_pso_fwht_0ulp,
        &rt->base_pso_sigmoid_gate_fwht_0ulp
    };
    os_unfair_lock_lock(&rt->pso_swap_lock);
    id<MTLComputePipelineState> base = *slots[kind];
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    if (base) return base;

    NSString *fullSrc = [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\n%@\n",
                         kKontinuumMslLoopedDepthPart];
    NSError *err = nil;
    id<MTLLibrary> lib = [rt->device newLibraryWithSource:fullSrc options:make_strict_msl_opts() error:&err];
    if (!lib) return nil;
    static NSString *const kNames[5] = {
        @"kont_msl_qwen35_rmsnorm_fwht_f32_0ulp", @"kont_msl_qwen35_residual_rmsnorm_fwht_f32_0ulp",
        @"kont_msl_qwen35_gdn_v_perm_fwht_f32_0ulp", @"kont_msl_looped_fwht_f32_0ulp",
        @"kont_msl_qwen35_sigmoid_gate_fwht_f32_0ulp"
    };
    id<MTLComputePipelineState> ps[5];
    for (int i = 0; i < 5; ++i) {
        ps[i] = kont_metal_compile_pso(rt->device, lib, kNames[i]);
        if (!ps[i]) return nil;
    }
    os_unfair_lock_lock(&rt->pso_swap_lock);
    for (int i = 0; i < 5; ++i) if (!*slots[i]) *slots[i] = ps[i];
    base = *slots[kind];
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    return base;
}

static uint32_t choose_fwht_eval_block(uint32_t dim) {
    static const uint32_t kCand[4] = {1024u, 256u, 128u, 64u};
    for (int i = 0; i < 4; ++i) if (dim >= kCand[i] && (dim % kCand[i]) == 0u) return kCand[i];
    return 32u;
}

static int32_t eval_fwht_common(const char *msl_source, const char *fn_name,
                                uint32_t dim, uint32_t batch_size, int is_res,
                                id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 32u || (dim % 32u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_fwht_pso(rt, is_res);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        uint32_t blk = choose_fwht_eval_block(dim);
        size_t row_bytes = (size_t)dim * sizeof(float), x_bytes = (size_t)batch_size * row_bytes;
        id<MTLBuffer> bufXBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXCand  = is_res ? eval_alloc_buf(rt, x_bytes)   : bufXBase;
        id<MTLBuffer> bufXCand1 = is_res ? eval_alloc_buf(rt, row_bytes) : bufXBase;
        id<MTLBuffer> bufAdd    = is_res ? eval_alloc_buf(rt, x_bytes)   : nil;
        id<MTLBuffer> bufW      = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufSigns  = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufYBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufRBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufYCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufRCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufYCand1 = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufRCand1 = eval_alloc_buf(rt, row_bytes);
        if (!bufXBase || !bufXCand || !bufXCand1 || (is_res && !bufAdd) || !bufW || !bufSigns ||
            !bufYBase || !bufRBase || !bufYCand || !bufRCand || !bufYCand1 || !bufRCand1) return -4;

        float *xb = (float *)bufXBase.contents, *ad = is_res ? (float *)bufAdd.contents : NULL;
        float *w  = (float *)bufW.contents;
        for (uint32_t i = 0u; i < dim; ++i) w[i] = 0.75f + 0.001f * (float)(i % 31u);
        eval_fill_signs((float *)bufSigns.contents, dim);
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t i = 0u; i < dim; ++i) {
                size_t idx = (size_t)b * dim + i;
                xb[idx] = sinf(0.11f * (float)(i + 1u) + 0.29f * (float)(b + 1u));
                if (ad) ad[idx] = cosf(0.07f * (float)(i + 1u) + 0.19f * (float)(b + 1u)) * 0.25f;
            }
        }
        if (is_res) {
            memcpy(bufXCand.contents,  bufXBase.contents, x_bytes);
            memcpy(bufXCand1.contents, bufXBase.contents, row_bytes);
        }
        uint64_t fp_ro0 = kont_fnv1a64_bytes(is_res ? bufAdd.contents : bufXBase.contents, x_bytes);
        uint64_t fp_w   = kont_fnv1a64_bytes(bufW.contents, row_bytes);
        uint64_t fp_s   = kont_fnv1a64_bytes(bufSigns.contents, row_bytes);

        typedef struct { uint32_t B, H; float eps; uint32_t block; } kont_eval_rms_fwht_params_t;
        kont_eval_rms_fwht_params_t pN = { batch_size, dim, 1e-6f, blk }, p1 = { 1u, dim, 1e-6f, blk };

        int (^dispatch_fwht)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>, id<MTLBuffer>,
                             const kont_eval_rms_fwht_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bx, id<MTLBuffer> by, id<MTLBuffer> br,
                 const kont_eval_rms_fwht_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bx offset:0 atIndex:0];
                uint32_t idx = 1u;
                if (is_res) [enc setBuffer:bufAdd offset:0 atIndex:idx++];
                [enc setBuffer:bufW     offset:0 atIndex:idx++];
                [enc setBuffer:bufSigns offset:0 atIndex:idx++];
                [enc setBuffer:by       offset:0 atIndex:idx++];
                [enc setBuffer:br       offset:0 atIndex:idx++];
                [enc setBytes:p length:sizeof(*p) atIndex:idx];
                [enc dispatchThreadgroups:MTLSizeMake(p->B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            });
        };

        if (!dispatch_fwht(base_pso, bufXBase,  bufYBase,  bufRBase,  &pN, &g_metal_eval_baseline_us) ||
            !dispatch_fwht(cand_pso, bufXCand,  bufYCand,  bufRCand,  &pN, &g_metal_eval_candidate_us) ||
            !dispatch_fwht(cand_pso, bufXCand1, bufYCand1, bufRCand1, &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(is_res ? bufAdd.contents : bufXBase.contents, x_bytes) != fp_ro0 ||
            kont_fnv1a64_bytes(bufW.contents, row_bytes) != fp_w ||
            kont_fnv1a64_bytes(bufSigns.contents, row_bytes) != fp_s) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        int ok = (memcmp(bufYBase.contents, bufYCand.contents, x_bytes) == 0) &&
                 (memcmp(bufRBase.contents, bufRCand.contents, x_bytes) == 0) &&
                 (memcmp(bufYCand1.contents, bufYCand.contents, row_bytes) == 0) &&
                 (memcmp(bufRCand1.contents, bufRCand.contents, row_bytes) == 0);
        if (is_res) {
            ok = ok && (memcmp(bufXBase.contents, bufXCand.contents, x_bytes) == 0) &&
                       (memcmp(bufXCand1.contents, bufXCand.contents, row_bytes) == 0);
        }
        if (ok) { if (out_pso) *out_pso = cand_pso; return 1; }
        return 0;
    }
}

int32_t kont_metal_eval_rmsnorm_fwht_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_fwht_common(s, fn, d, b, 0, NULL);
}
int32_t kont_metal_eval_residual_rmsnorm_fwht_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_fwht_common(s, fn, d, b, 1, NULL);
}

static int32_t eval_gdn_v_perm_fwht_internal(const char *msl_source, const char *fn_name,
                                             uint32_t dim, uint32_t batch_size,
                                             id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 32u || (dim % 32u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_fwht_pso(rt, 2);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        uint32_t d_v = (dim >= 256u && (dim % 256u) == 0u) ? 128u
                     : ((dim >= 128u && (dim % 128u) == 0u) ? 64u : 32u);
        uint32_t n_v = dim / d_v, n_k = (n_v >= 2u && (n_v % 2u) == 0u) ? (n_v / 2u) : n_v;
        uint32_t blk = choose_fwht_eval_block(dim), tg = (blk < 32u) ? 32u : ((blk > 256u) ? 256u : blk);
        size_t row_bytes = (size_t)dim * sizeof(float), x_bytes = (size_t)batch_size * row_bytes;

        id<MTLBuffer> bufSrc      = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufSigns    = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufGrpBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufRotBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufGrpCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufRotCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufGrpCand1 = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufRotCand1 = eval_alloc_buf(rt, row_bytes);
        if (!bufSrc || !bufSigns || !bufGrpBase || !bufRotBase ||
            !bufGrpCand || !bufRotCand || !bufGrpCand1 || !bufRotCand1) return -4;

        float *src = (float *)bufSrc.contents;
        eval_fill_signs((float *)bufSigns.contents, dim);
        for (uint32_t b = 0u; b < batch_size; ++b)
            for (uint32_t i = 0u; i < dim; ++i)
                src[(size_t)b * dim + i] = sinf(0.13f * (float)(i + 1u) + 0.31f * (float)(b + 1u));
        uint64_t fp_src = kont_fnv1a64_bytes(bufSrc.contents, x_bytes);
        uint64_t fp_s   = kont_fnv1a64_bytes(bufSigns.contents, row_bytes);

        typedef struct { uint32_t B, n_k, n_v, d_v, block, write_grouped; } kont_eval_gdn_perm_fwht_params_t;
        kont_eval_gdn_perm_fwht_params_t pN = { batch_size, n_k, n_v, d_v, blk, 1u };
        kont_eval_gdn_perm_fwht_params_t p1 = { 1u, n_k, n_v, d_v, blk, 1u };

        int (^dispatch_gdn)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>,
                            const kont_eval_gdn_perm_fwht_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bgrp, id<MTLBuffer> brot,
                 const kont_eval_gdn_perm_fwht_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bufSrc   offset:0 atIndex:0];
                [enc setBuffer:bufSigns offset:0 atIndex:1];
                [enc setBuffer:bgrp     offset:0 atIndex:2];
                [enc setBuffer:brot     offset:0 atIndex:3];
                [enc setBytes:p length:sizeof(*p) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(dim / blk, p->B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
            });
        };

        if (!dispatch_gdn(base_pso, bufGrpBase,  bufRotBase,  &pN, &g_metal_eval_baseline_us) ||
            !dispatch_gdn(cand_pso, bufGrpCand,  bufRotCand,  &pN, &g_metal_eval_candidate_us) ||
            !dispatch_gdn(cand_pso, bufGrpCand1, bufRotCand1, &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufSrc.contents, x_bytes) != fp_src ||
            kont_fnv1a64_bytes(bufSigns.contents, row_bytes) != fp_s) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufGrpBase.contents, bufGrpCand.contents, x_bytes) == 0 &&
            memcmp(bufRotBase.contents, bufRotCand.contents, x_bytes) == 0 &&
            memcmp(bufGrpCand1.contents, bufGrpCand.contents, row_bytes) == 0 &&
            memcmp(bufRotCand1.contents, bufRotCand.contents, row_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_gdn_v_perm_fwht_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_gdn_v_perm_fwht_internal(s, fn, d, b, NULL);
}

static int32_t eval_fwht_standalone_internal(const char *msl_source, const char *fn_name,
                                             uint32_t dim, uint32_t batch_size,
                                             id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 32u || (dim % 32u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_fwht_pso(rt, 3);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        uint32_t blk = choose_fwht_eval_block(dim), tg = (blk < 32u) ? 32u : ((blk > 256u) ? 256u : blk);
        size_t row_bytes = (size_t)dim * sizeof(float), x_bytes = (size_t)batch_size * row_bytes;
        id<MTLBuffer> bufSrc     = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufSigns   = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufDstBase = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufDstCand = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufDstC1   = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufInvBase = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufInvCand = eval_alloc_buf(rt, x_bytes);
        if (!bufSrc || !bufSigns || !bufDstBase || !bufDstCand || !bufDstC1 ||
            !bufInvBase || !bufInvCand) return -4;

        float *src = (float *)bufSrc.contents;
        eval_fill_signs((float *)bufSigns.contents, dim);
        for (uint32_t b = 0u; b < batch_size; ++b)
            for (uint32_t i = 0u; i < dim; ++i)
                src[(size_t)b * dim + i] = sinf(0.17f * (float)(i + 1u) + 0.23f * (float)(b + 1u));
        memcpy(bufInvBase.contents, bufSrc.contents, x_bytes);
        memcpy(bufInvCand.contents, bufSrc.contents, x_bytes);
        uint64_t fp_src = kont_fnv1a64_bytes(bufSrc.contents, x_bytes);
        uint64_t fp_s   = kont_fnv1a64_bytes(bufSigns.contents, row_bytes);

        typedef struct { uint32_t B, width, block, inverse; } kont_eval_loop_fwht_params_t;
        kont_eval_loop_fwht_params_t pN = { batch_size, dim, blk, 0u }, p1 = { 1u, dim, blk, 0u }, pInv = { batch_size, dim, blk, 1u };

        int (^dispatch_op)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>,
                           const kont_eval_loop_fwht_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bsrc, id<MTLBuffer> bdst,
                 const kont_eval_loop_fwht_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bsrc     offset:0 atIndex:0];
                [enc setBuffer:bufSigns offset:0 atIndex:1];
                [enc setBuffer:bdst     offset:0 atIndex:2];
                [enc setBytes:p length:sizeof(*p) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(dim / blk, p->B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
            });
        };

        if (!dispatch_op(base_pso, bufSrc,     bufDstBase, &pN,   &g_metal_eval_baseline_us) ||
            !dispatch_op(cand_pso, bufSrc,     bufDstCand, &pN,   &g_metal_eval_candidate_us) ||
            !dispatch_op(cand_pso, bufSrc,     bufDstC1,   &p1,   NULL) ||
            !dispatch_op(base_pso, bufInvBase, bufInvBase, &pInv, NULL) ||
            !dispatch_op(cand_pso, bufInvCand, bufInvCand, &pInv, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufSrc.contents, x_bytes) != fp_src ||
            kont_fnv1a64_bytes(bufSigns.contents, row_bytes) != fp_s) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufDstBase.contents, bufDstCand.contents, x_bytes) == 0 &&
            memcmp(bufDstC1.contents, bufDstCand.contents, row_bytes) == 0 &&
            memcmp(bufInvBase.contents, bufInvCand.contents, x_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_fwht_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_fwht_standalone_internal(s, fn, d, b, NULL);
}

static int32_t eval_sigmoid_gate_fwht_internal(const char *msl_source, const char *fn_name,
                                               uint32_t dim, uint32_t batch_size,
                                               id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 32u || (dim % 32u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_fwht_pso(rt, 4);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        uint32_t blk = choose_fwht_eval_block(dim), tg = (blk < 32u) ? 32u : ((blk > 256u) ? 256u : blk);
        size_t row_bytes = (size_t)dim * sizeof(float), x_bytes = (size_t)batch_size * row_bytes;
        id<MTLBuffer> bufXBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXCand0 = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXC1    = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufGate   = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufSigns  = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufDBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufDCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufDCand0 = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufDC1    = eval_alloc_buf(rt, row_bytes);
        if (!bufXBase || !bufXCand || !bufXCand0 || !bufXC1 || !bufGate || !bufSigns ||
            !bufDBase || !bufDCand || !bufDCand0 || !bufDC1) return -4;

        float *xb = (float *)bufXBase.contents, *gp = (float *)bufGate.contents;
        eval_fill_signs((float *)bufSigns.contents, dim);
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t i = 0u; i < dim; ++i) {
                size_t idx = (size_t)b * dim + i;
                xb[idx] = sinf(0.13f * (float)(i + 1u) + 0.29f * (float)(b + 1u));
                gp[idx] = cosf(0.11f * (float)(i + 3u) - 0.19f * (float)(b + 2u)) * 1.7f;
            }
        }
        memcpy(bufXCand.contents,  bufXBase.contents, x_bytes);
        memcpy(bufXCand0.contents, bufXBase.contents, x_bytes);
        memcpy(bufXC1.contents,    bufXBase.contents, row_bytes);
        uint64_t fp_x0   = kont_fnv1a64_bytes(bufXCand0.contents, x_bytes);
        uint64_t fp_gate = kont_fnv1a64_bytes(bufGate.contents, x_bytes);
        uint64_t fp_s    = kont_fnv1a64_bytes(bufSigns.contents, row_bytes);

        typedef struct { uint32_t B, width, block, write_unrot; } kont_eval_sg_fwht_params_t;
        kont_eval_sg_fwht_params_t pN1 = { batch_size, dim, blk, 1u };
        kont_eval_sg_fwht_params_t pN0 = { batch_size, dim, blk, 0u };
        kont_eval_sg_fwht_params_t p1  = { 1u, dim, blk, 1u };

        int (^dispatch_op)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>,
                           const kont_eval_sg_fwht_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bx, id<MTLBuffer> bdst,
                 const kont_eval_sg_fwht_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bx       offset:0 atIndex:0];
                [enc setBuffer:bufGate  offset:0 atIndex:1];
                [enc setBuffer:bufSigns offset:0 atIndex:2];
                [enc setBuffer:bdst     offset:0 atIndex:3];
                [enc setBytes:p length:sizeof(*p) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(dim / blk, p->B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
            });
        };

        if (!dispatch_op(base_pso, bufXBase,  bufDBase,  &pN1, &g_metal_eval_baseline_us) ||
            !dispatch_op(cand_pso, bufXCand,  bufDCand,  &pN1, &g_metal_eval_candidate_us) ||
            !dispatch_op(cand_pso, bufXCand0, bufDCand0, &pN0, NULL) ||
            !dispatch_op(cand_pso, bufXC1,    bufDC1,    &p1,  NULL)) return -4;

        if (kont_fnv1a64_bytes(bufGate.contents, x_bytes) != fp_gate ||
            kont_fnv1a64_bytes(bufSigns.contents, row_bytes) != fp_s ||
            kont_fnv1a64_bytes(bufXCand0.contents, x_bytes) != fp_x0) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufXBase.contents, bufXCand.contents, x_bytes) == 0 &&
            memcmp(bufDBase.contents, bufDCand.contents, x_bytes) == 0 &&
            memcmp(bufDBase.contents, bufDCand0.contents, x_bytes) == 0 &&
            memcmp(bufXC1.contents,   bufXCand.contents, row_bytes) == 0 &&
            memcmp(bufDC1.contents,   bufDCand.contents, row_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_sigmoid_gate_fwht_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_sigmoid_gate_fwht_internal(s, fn, d, b, NULL);
}

static void swap_pso_slot(kont_metal_runtime_t *rt,
                          id<MTLComputePipelineState> __strong *slot,
                          id<MTLComputePipelineState> promoted) {
    os_unfair_lock_lock(&rt->pso_swap_lock);
    *slot = promoted;
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    atomic_fetch_add_explicit(&g_metal_pso_generation, 1ULL, memory_order_release);
}

#include "metal_eval_q2t.h"
#include "metal_eval_ptq1.h"

int32_t kont_metal_promote_certified_pso(const char *op, const char *msl_source,
                                         const char *fn_name, uint32_t dim, uint32_t batch_size) {
    if (!op || !msl_source || !fn_name) return -1;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return -2;

    @autoreleasepool {
        id<MTLComputePipelineState> promoted = nil;
        id<MTLComputePipelineState> __strong *slot = NULL;
        int32_t rc = -1;
        if      (strcmp(op, "rmsnorm_f32") == 0)               { rc = eval_rms_common(msl_source, fn_name, dim, batch_size, 0, &promoted); slot = &rt->pso_rmsnorm_0ulp; }
        else if (strcmp(op, "residual_rmsnorm_f32") == 0)      { rc = eval_rms_common(msl_source, fn_name, dim, batch_size, 1, &promoted); slot = &rt->pso_residual_add_rmsnorm_0ulp; }
        else if (strcmp(op, "head_rmsnorm_f32") == 0)          { rc = eval_head_rmsnorm_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_head_rmsnorm_0ulp; }
        else if (strcmp(op, "gemm_q4_0") == 0)                 { rc = eval_q4_gemm_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_gemm_q4_8x64; }
        else if (strcmp(op, "flash_gqa_s8_merge") == 0)        { rc = eval_flash_gqa_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_flash_gqa_f16_s8_merge; }
        else if (strcmp(op, "rmsnorm_fwht_f32") == 0)          { rc = eval_fwht_common(msl_source, fn_name, dim, batch_size, 0, &promoted); slot = &rt->pso_rmsnorm_fwht_0ulp; }
        else if (strcmp(op, "residual_rmsnorm_fwht_f32") == 0) { rc = eval_fwht_common(msl_source, fn_name, dim, batch_size, 1, &promoted); slot = &rt->pso_residual_rmsnorm_fwht_0ulp; }
        else if (strcmp(op, "gdn_v_perm_fwht_f32") == 0)       { rc = eval_gdn_v_perm_fwht_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_gdn_v_perm_fwht_0ulp; }
        else if (strcmp(op, "sigmoid_gate_fwht_f32") == 0)     { rc = eval_sigmoid_gate_fwht_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_sigmoid_gate_fwht_0ulp; }
        else if (strcmp(op, "fwht_f32") == 0)                  { rc = eval_fwht_standalone_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_fwht_0ulp; }
        else if (strcmp(op, "q2t_gemm_bm_0ulp") == 0)          { rc = eval_q2t_gemm_bm_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_q2t_gemm_staged_0ulp; }
        else if (strcmp(op, "q2t_fused_swiglu_bm_0ulp") == 0)  { rc = eval_q2t_swiglu_bm_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_q2t_swiglu_staged_0ulp; }
        else if (strcmp(op, "ptq1_gemm_bm_0ulp") == 0)         { rc = eval_ptq1_gemm_bm_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_ptq1_gemm_staged_0ulp; }
        else if (strcmp(op, "ptq1_fused_swiglu_bm_0ulp") == 0) { rc = eval_ptq1_swiglu_bm_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_ptq1_swiglu_staged_0ulp; }
        else if (strcmp(op, "ptq1_fused_multi_bm_0ulp") == 0)  { rc = eval_ptq1_multi_bm_internal(msl_source, fn_name, dim, batch_size, &promoted); slot = &rt->pso_ptq1_multi_staged_0ulp; }
        if (rc == 1 && promoted != nil && slot != NULL) {
            if (strcmp(op, "q2t_gemm_bm_0ulp") == 0)               rt->staged_q2t_gemm_bm    = eval_q2t_parse_bm(fn_name);
            else if (strcmp(op, "q2t_fused_swiglu_bm_0ulp") == 0)  rt->staged_q2t_swiglu_bm  = eval_q2t_parse_bm(fn_name);
            else if (strcmp(op, "ptq1_gemm_bm_0ulp") == 0)         rt->staged_ptq1_gemm_bm   = eval_q2t_parse_bm(fn_name);
            else if (strcmp(op, "ptq1_fused_swiglu_bm_0ulp") == 0) rt->staged_ptq1_swiglu_bm = eval_q2t_parse_bm(fn_name);
            else if (strcmp(op, "ptq1_fused_multi_bm_0ulp") == 0)  rt->staged_ptq1_multi_bm  = eval_q2t_parse_bm(fn_name);
            swap_pso_slot(rt, slot, promoted);
        }
        return rc;
    }
}

void kont_metal_rollback_psos(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return;
    os_unfair_lock_lock(&rt->pso_swap_lock);
    rt->pso_rmsnorm_0ulp               = rt->base_pso_rmsnorm_0ulp;
    rt->pso_residual_add_rmsnorm_0ulp  = rt->base_pso_residual_add_rmsnorm_0ulp;
    rt->pso_head_rmsnorm_0ulp          = rt->base_pso_head_rmsnorm_0ulp;
    rt->pso_rmsnorm_fwht_0ulp          = nil;
    rt->pso_residual_rmsnorm_fwht_0ulp = nil;
    rt->pso_gdn_v_perm_fwht_0ulp       = nil;
    rt->pso_sigmoid_gate_fwht_0ulp     = nil;
    rt->pso_fwht_0ulp                  = nil;
    rt->pso_gemm_q4_8x64               = rt->base_pso_gemm_q4_8x64;
    rt->pso_flash_gqa_f16_s8_merge     = rt->base_pso_flash_gqa_f16_s8_merge;
    rt->pso_q2t_gemm_staged_0ulp       = nil;
    rt->pso_q2t_swiglu_staged_0ulp     = nil;
    rt->staged_q2t_gemm_bm             = 0u;
    rt->staged_q2t_swiglu_bm           = 0u;
    rt->pso_ptq1_gemm_staged_0ulp      = nil;
    rt->pso_ptq1_swiglu_staged_0ulp    = nil;
    rt->pso_ptq1_multi_staged_0ulp     = nil;
    rt->staged_ptq1_gemm_bm            = 0u;
    rt->staged_ptq1_swiglu_bm          = 0u;
    rt->staged_ptq1_multi_bm           = 0u;
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    atomic_store_explicit(&g_metal_pso_generation, 0ULL, memory_order_release);
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
