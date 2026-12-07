/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Live-Evolution Isolated Metal Candidate PSO Hot-Compile, 0-ULP Diff Gate,
 * `B=1 == B=N` Batch-Invariance Verification, Read-Only Input/Weight FNV-1a
 * Integrity Guard, and ARC-Safe Atomic Live PSO Promotion / Genesis Rollback.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "shaders_looped_depth.gen.h"
#include "shaders_hybrid_ssm.gen.h"
#include "shaders_hybrid_ssm_27b.gen.h"
#include "shaders_ptq1_x3_fast.gen.h"
#include "shaders_ptq1_s18_roofline.gen.h"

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
            block_stride_elems, max_blocks_per_seq, 0u, 1u, 10000.0f, 0u, 0u, 0u, 0.0f, 0u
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

#include "metal_eval_fwht.h"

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
#include "metal_eval_ssm.h"
#include "metal_eval_ptq1_amx.h"
#include "metal_eval_ptq1_s18.h"
#include "metal_eval_ptq1_fast.h"

typedef int32_t (*kont_metal_eval_fn_t)(const char *, const char *, uint32_t, uint32_t,
                                        id<MTLComputePipelineState> __strong *);

static int32_t eval_rms_only_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) {
    return eval_rms_common(s, f, d, b, 0, o);
}
static int32_t eval_res_rms_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) {
    return eval_rms_common(s, f, d, b, 1, o);
}
static int32_t eval_rms_fwht_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) {
    return eval_fwht_common(s, f, d, b, 0, o);
}
static int32_t eval_res_rms_fwht_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) {
    return eval_fwht_common(s, f, d, b, 1, o);
}

/* Single-source-of-truth X-macro table for all 26 Metal eval/promotion ops (100% ARC-safe). */
#define KONT_METAL_EVAL_OPS(X) \
    X(RMSNORM,          "rmsnorm_f32",               eval_rms_only_internal,              pso_rmsnorm_0ulp,                     0) \
    X(RES_RMSNORM,      "residual_rmsnorm_f32",      eval_res_rms_internal,               pso_residual_add_rmsnorm_0ulp,        0) \
    X(HEAD_RMSNORM,     "head_rmsnorm_f32",          eval_head_rmsnorm_internal,          pso_head_rmsnorm_0ulp,                0) \
    X(GEMM_Q4,          "gemm_q4_0",                 eval_q4_gemm_internal,               pso_gemm_q4_8x64,                     0) \
    X(FLASH_GQA_MERGE,  "flash_gqa_s8_merge",        eval_flash_gqa_internal,             pso_flash_gqa_f16_s8_merge,           0) \
    X(RMSNORM_FWHT,     "rmsnorm_fwht_f32",          eval_rms_fwht_internal,              pso_rmsnorm_fwht_0ulp,                0) \
    X(RES_RMSNORM_FWHT, "residual_rmsnorm_fwht_f32", eval_res_rms_fwht_internal,          pso_residual_rmsnorm_fwht_0ulp,       0) \
    X(GDN_V_PERM_FWHT,  "gdn_v_perm_fwht_f32",       eval_gdn_v_perm_fwht_internal,       pso_gdn_v_perm_fwht_0ulp,             0) \
    X(SIG_GATE_FWHT,    "sigmoid_gate_fwht_f32",     eval_sigmoid_gate_fwht_internal,     pso_sigmoid_gate_fwht_0ulp,           0) \
    X(FWHT,             "fwht_f32",                  eval_fwht_standalone_internal,       pso_fwht_0ulp,                        0) \
    X(Q2T_GEMM,         "q2t_gemm_bm_0ulp",          eval_q2t_gemm_bm_internal,           pso_q2t_gemm_staged_0ulp,             1) \
    X(Q2T_SWIGLU,       "q2t_fused_swiglu_bm_0ulp",  eval_q2t_swiglu_bm_internal,         pso_q2t_swiglu_staged_0ulp,           2) \
    X(PTQ1_GEMM,        "ptq1_gemm_bm_0ulp",         eval_ptq1_gemm_bm_internal,          pso_ptq1_gemm_staged_0ulp,            3) \
    X(PTQ1_SWIGLU,      "ptq1_fused_swiglu_bm_0ulp", eval_ptq1_swiglu_bm_internal,        pso_ptq1_swiglu_staged_0ulp,          4) \
    X(PTQ1_MULTI,       "ptq1_fused_multi_bm_0ulp",  eval_ptq1_multi_bm_internal,         pso_ptq1_multi_staged_0ulp,           5) \
    X(SSM_AB_BM8,       "ssm_f32_ab_bm_0ulp",        eval_ssm_ab_bm8_internal,            pso_ssm_f32_ab_bm8_staged_0ulp,       0) \
    X(SSM_CONV1D_PAR,   "ssm_conv1d_d4_par_0ulp",    eval_ssm_conv1d_d4_par_internal,     pso_ssm_conv1d_d4_par_staged_0ulp,    0) \
    X(Q35_SPLIT_QG,     "qwen35_split_qg_0ulp",      eval_qwen35_split_qg_internal,       pso_qwen35_split_qg_staged_0ulp,      0) \
    X(Q35_SIG_GATE,     "qwen35_sigmoid_gate_0ulp",  eval_qwen35_sigmoid_gate_internal,   pso_qwen35_sigmoid_gate_staged_0ulp,  0) \
    X(Q35_GDN_V_PERM,   "qwen35_gdn_v_perm_0ulp",    eval_qwen35_gdn_v_perm_internal,     pso_qwen35_gdn_v_perm_staged_0ulp,    0) \
    X(PTQ1_AMX_G8,      "ptq1_amx_gemm_8x32",        eval_ptq1_amx_gemm_8x32_internal,    pso_ptq1_amx_gemm_staged[0],          0) \
    X(PTQ1_AMX_G16,     "ptq1_amx_gemm_16x32",       eval_ptq1_amx_gemm_16x32_internal,   pso_ptq1_amx_gemm_staged[1],          0) \
    X(PTQ1_AMX_G24,     "ptq1_amx_gemm_24x32",       eval_ptq1_amx_gemm_24x32_internal,   pso_ptq1_amx_gemm_staged[2],          0) \
    X(PTQ1_AMX_S8,      "ptq1_amx_swiglu_8x32",      eval_ptq1_amx_swiglu_8x32_internal,  pso_ptq1_amx_swiglu_staged[0],        0) \
    X(PTQ1_AMX_S16,     "ptq1_amx_swiglu_16x32",     eval_ptq1_amx_swiglu_16x32_internal, pso_ptq1_amx_swiglu_staged[1],        0) \
    X(PTQ1_AMX_S24,     "ptq1_amx_swiglu_24x32",     eval_ptq1_amx_swiglu_24x32_internal, pso_ptq1_amx_swiglu_staged[2],        0) \
    X(S18_CLUT_G16X32,  "ptq1_amx_gemm_16x32_clut",  eval_ptq1_s18_gemm_16x32_internal,   pso_ptq1_s18_amx_gemm_clut_staged[1],   0) \
    X(S18_CLUT_G32X32,  "ptq1_amx_gemm_32x32_clut",  eval_ptq1_s18_gemm_32x32_internal,   pso_ptq1_s18_amx_gemm_clut_staged[2],   0) \
    X(S18_CLUT_S16X32,  "ptq1_amx_swiglu_16x32_clut",eval_ptq1_s18_swiglu_16x32_internal, pso_ptq1_s18_amx_swiglu_clut_staged[0], 0) \
    X(S18_CLUT_S32X32,  "ptq1_amx_swiglu_32x32_clut",eval_ptq1_s18_swiglu_32x32_internal, pso_ptq1_s18_amx_swiglu_clut_staged[1], 0) \
    X(S18_B1_GEMV,      "ptq1_b1_gemv_nr4",          eval_ptq1_s18_b1_gemv_internal,      pso_ptq1_s18_b1_nr4_staged[0],          0) \
    X(S18_B1_SWIGLU,    "ptq1_b1_swiglu_nr4",        eval_ptq1_s18_b1_swiglu_internal,    pso_ptq1_s18_b1_nr4_staged[1],          0) \
    X(S18_B1_MULTI,     "ptq1_b1_multi_nr4",         eval_ptq1_s18_b1_multi_internal,     pso_ptq1_s18_b1_nr4_staged[2],          0) \
    X(X3_FAST_G_BM4,    "ptq1_gemm_bm4_tglut_nr4",   eval_ptq1_fast_gemm_bm4_internal,    pso_ptq1_x3_fast_staged[0],             0) \
    X(X3_FAST_G_BM8,    "ptq1_gemm_bm8_tglut_nr2",   eval_ptq1_fast_gemm_bm8_internal,    pso_ptq1_x3_fast_staged[1],             0) \
    X(X3_FAST_S_BM4,    "ptq1_swiglu_bm4_tglut_nr2", eval_ptq1_fast_swiglu_bm4_internal,  pso_ptq1_x3_fast_staged[2],             0) \
    X(X3_FAST_S_BM8,    "ptq1_swiglu_bm8_tglut_nr1", eval_ptq1_fast_swiglu_bm8_internal,  pso_ptq1_x3_fast_staged[3],             0) \
    X(X3_AMX_S64X32,    "ptq1_amx_swiglu_64x32",     eval_ptq1_amx_swiglu_64x32_internal, pso_ptq1_x3_fast_staged[4],             0) \
    X(X3_AMX_G64X64,    "ptq1_amx_gemm_64x64",       eval_ptq1_amx_gemm_64x64_internal,   pso_ptq1_x3_fast_staged[5],             0)

typedef enum {
#define X_ENUM(ID, NAME, FN, FIELD, BM_KIND) KONT_EVAL_OP_##ID,
    KONT_METAL_EVAL_OPS(X_ENUM)
#undef X_ENUM
    KONT_EVAL_OP_COUNT
} kont_metal_eval_op_id_t;

typedef struct {
    kont_metal_eval_op_id_t id;
    const char             *op;
    kont_metal_eval_fn_t    eval_fn;
    uint8_t                 bm_kind;
} kont_metal_eval_op_desc_t;

static const kont_metal_eval_op_desc_t g_metal_eval_ops[KONT_EVAL_OP_COUNT] = {
#define X_DESC(ID, NAME, FN, FIELD, BM_KIND) { KONT_EVAL_OP_##ID, NAME, FN, BM_KIND },
    KONT_METAL_EVAL_OPS(X_DESC)
#undef X_DESC
};

static id<MTLComputePipelineState> __strong *eval_slot_ptr(kont_metal_runtime_t *rt, kont_metal_eval_op_id_t id) {
    switch (id) {
#define X_CASE(ID, NAME, FN, FIELD, BM_KIND) case KONT_EVAL_OP_##ID: return &rt->FIELD;
        KONT_METAL_EVAL_OPS(X_CASE)
#undef X_CASE
        default: return NULL;
    }
}

static const kont_metal_eval_op_desc_t *find_metal_eval_op(const char *op) {
    if (!op) return NULL;
    for (size_t i = 0; i < (size_t)KONT_EVAL_OP_COUNT; ++i) {
        if (strcmp(g_metal_eval_ops[i].op, op) == 0) return &g_metal_eval_ops[i];
    }
    return NULL;
}

int32_t kont_metal_eval_candidate_0ulp(const char *op, const char *msl_source,
                                       const char *fn_name, uint32_t dim, uint32_t batch_size) {
    const kont_metal_eval_op_desc_t *desc = find_metal_eval_op(op);
    if (!desc) return -1;
    return desc->eval_fn(msl_source, fn_name, dim, batch_size, NULL);
}

int32_t kont_metal_promote_certified_pso(const char *op, const char *msl_source,
                                         const char *fn_name, uint32_t dim, uint32_t batch_size) {
    if (!op || !msl_source || !fn_name) return -1;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return -2;
    const kont_metal_eval_op_desc_t *desc = find_metal_eval_op(op);
    if (!desc) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> promoted = nil;
        int32_t rc = desc->eval_fn(msl_source, fn_name, dim, batch_size, &promoted);
        id<MTLComputePipelineState> __strong *slot = eval_slot_ptr(rt, desc->id);
        if (rc == 1 && promoted != nil && slot != NULL) {
            if      (desc->bm_kind == 1u) rt->staged_q2t_gemm_bm    = eval_q2t_parse_bm(fn_name);
            else if (desc->bm_kind == 2u) rt->staged_q2t_swiglu_bm  = eval_q2t_parse_bm(fn_name);
            else if (desc->bm_kind == 3u) rt->staged_ptq1_gemm_bm   = eval_q2t_parse_bm(fn_name);
            else if (desc->bm_kind == 4u) rt->staged_ptq1_swiglu_bm = eval_q2t_parse_bm(fn_name);
            else if (desc->bm_kind == 5u) rt->staged_ptq1_multi_bm  = eval_q2t_parse_bm(fn_name);
            swap_pso_slot(rt, slot, promoted);
        }
        return rc;
    }
}

void kont_metal_rollback_psos(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return;
    os_unfair_lock_lock(&rt->pso_swap_lock);
    rt->pso_rmsnorm_0ulp                   = rt->base_pso_rmsnorm_0ulp;
    rt->pso_residual_add_rmsnorm_0ulp      = rt->base_pso_residual_add_rmsnorm_0ulp;
    rt->pso_head_rmsnorm_0ulp              = rt->base_pso_head_rmsnorm_0ulp;
    rt->pso_rmsnorm_fwht_0ulp              = nil;
    rt->pso_residual_rmsnorm_fwht_0ulp     = nil;
    rt->pso_gdn_v_perm_fwht_0ulp           = nil;
    rt->pso_sigmoid_gate_fwht_0ulp         = nil;
    rt->pso_fwht_0ulp                      = nil;
    rt->pso_gemm_q4_8x64                   = rt->base_pso_gemm_q4_8x64;
    rt->pso_flash_gqa_f16_s8_merge         = rt->base_pso_flash_gqa_f16_s8_merge;
    rt->pso_q2t_gemm_staged_0ulp           = nil;
    rt->pso_q2t_swiglu_staged_0ulp         = nil;
    rt->staged_q2t_gemm_bm                 = 0u;
    rt->staged_q2t_swiglu_bm               = 0u;
    rt->pso_ptq1_gemm_staged_0ulp          = nil;
    rt->pso_ptq1_swiglu_staged_0ulp        = nil;
    rt->pso_ptq1_multi_staged_0ulp         = nil;
    rt->staged_ptq1_gemm_bm                = 0u;
    rt->staged_ptq1_swiglu_bm              = 0u;
    rt->staged_ptq1_multi_bm               = 0u;
    rt->pso_ssm_f32_ab_bm8_staged_0ulp     = nil;
    rt->pso_ssm_conv1d_d4_par_staged_0ulp  = nil;
    rt->pso_qwen35_split_qg_staged_0ulp    = nil;
    rt->pso_qwen35_sigmoid_gate_staged_0ulp = nil;
    rt->pso_qwen35_gdn_v_perm_staged_0ulp  = nil;
    for (int i = 0; i < 3; ++i) {
        rt->pso_ptq1_amx_gemm_staged[i]          = nil;
        rt->pso_ptq1_amx_swiglu_staged[i]        = nil;
        rt->pso_ptq1_s18_amx_gemm_clut_staged[i] = nil;
        rt->pso_ptq1_s18_b1_nr4_staged[i]        = nil;
    }
    for (int i = 0; i < 2; ++i) rt->pso_ptq1_s18_amx_swiglu_clut_staged[i] = nil;
    for (int i = 0; i < 6; ++i) rt->pso_ptq1_x3_fast_staged[i] = nil;
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    atomic_store_explicit(&g_metal_pso_generation, 0ULL, memory_order_release);
}

/* =========================================================================
 * ADR-0157 / REQ-IDWR-108 Domain #3 (`metal-objc-gpu`) Generic 5-Primitive
 * Native Metal Capability Sidecar (ZERO domain/operator semantics in C/ObjC)
 * ========================================================================= */
#define KONT_CAP_MAX_HANDLES 128
#define KONT_CAP_OP_WORDS    32u

static id<MTLComputePipelineState> g_cap_psos[KONT_CAP_MAX_HANDLES];
static id<MTLBuffer>               g_cap_bufs[KONT_CAP_MAX_HANDLES];
static id<MTLLibrary>              g_cap_cached_lib = nil;
static uint64_t                    g_cap_cached_hash = 0ULL;

int32_t kont_mtl_cap_compile_pso(const char *msl_source, const char *fn_name) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name) return -1;
    @autoreleasepool {
        size_t slen = strlen(msl_source);
        uint64_t h = kont_fnv1a64_bytes(msl_source, slen);
        if (!g_cap_cached_lib || g_cap_cached_hash != h) {
            NSString *srcStr = [NSString stringWithUTF8String:msl_source];
            if (!srcStr) return -2;
            NSError *err = nil;
            id<MTLLibrary> lib = [rt->device newLibraryWithSource:srcStr options:make_strict_msl_opts() error:&err];
            if (!lib) {
                if (err) fprintf(stderr, "[mtl-cap] MSL compile error: %s\n", err.localizedDescription.UTF8String);
                return -3;
            }
            g_cap_cached_lib = lib;
            g_cap_cached_hash = h;
        }
        NSString *fnStr = [NSString stringWithUTF8String:fn_name];
        if (!fnStr) return -4;
        id<MTLComputePipelineState> pso = kont_metal_compile_pso(rt->device, g_cap_cached_lib, fnStr);
        if (!pso) return -5;
        for (int32_t i = 0; i < KONT_CAP_MAX_HANDLES; ++i) {
            if (!g_cap_psos[i]) { g_cap_psos[i] = pso; return i; }
        }
        return -6;
    }
}

int32_t kont_mtl_cap_buf_alloc(uint64_t byte_len) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || byte_len == 0ULL) return -1;
    @autoreleasepool {
        id<MTLBuffer> b = [rt->device newBufferWithLength:(NSUInteger)byte_len options:MTLResourceStorageModeShared];
        if (!b) return -2;
        memset(b.contents, 0, (size_t)byte_len);
        for (int32_t i = 0; i < KONT_CAP_MAX_HANDLES; ++i) {
            if (!g_cap_bufs[i]) { g_cap_bufs[i] = b; return i; }
        }
        return -3;
    }
}

int32_t kont_mtl_cap_buf_xfer(int32_t buf_id, uint64_t byte_off,
                              uint8_t *host_ptr, uint64_t byte_len, int32_t is_write) {
    if (buf_id < 0 || buf_id >= KONT_CAP_MAX_HANDLES || !g_cap_bufs[buf_id] || !host_ptr) return -1;
    id<MTLBuffer> b = g_cap_bufs[buf_id];
    if (byte_off > (uint64_t)b.length || byte_len > (uint64_t)b.length - byte_off) return -2;
    uint8_t *base = (uint8_t *)b.contents + (size_t)byte_off;
    if (is_write) memcpy(base, host_ptr, (size_t)byte_len);
    else          memcpy(host_ptr, base, (size_t)byte_len);
    return 1;
}

uint64_t kont_mtl_cap_cb_dispatch_batch(const uint32_t *ops_u32, uint32_t n_ops, uint32_t iters) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !ops_u32 || n_ops == 0u || iters == 0u) return 0ULL;
    @autoreleasepool {
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        if (!cb) return 0ULL;
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        if (!enc) return 0ULL;
        for (uint32_t it = 0u; it < iters; ++it) {
            for (uint32_t op = 0u; op < n_ops; ++op) {
                const uint32_t *w = ops_u32 + (size_t)op * KONT_CAP_OP_WORDS;
                int32_t pso_id = (int32_t)w[0];
                uint32_t nb = w[1], ns = w[2];
                if (pso_id < 0 || pso_id >= KONT_CAP_MAX_HANDLES || !g_cap_psos[pso_id] || nb > 12u || ns > 8u) {
                    [enc endEncoding]; return 0ULL;
                }
                [enc setComputePipelineState:g_cap_psos[pso_id]];
                for (uint32_t bi = 0u; bi < nb; ++bi) {
                    int32_t bid = (int32_t)w[10u + bi];
                    if (bid < 0 || bid >= KONT_CAP_MAX_HANDLES || !g_cap_bufs[bid]) {
                        [enc endEncoding]; return 0ULL;
                    }
                    [enc setBuffer:g_cap_bufs[bid] offset:0 atIndex:bi];
                }
                for (uint32_t si = 0u; si < ns; ++si) {
                    uint32_t val = w[22u + si];
                    [enc setBytes:&val length:4 atIndex:(nb + si)];
                }
                [enc dispatchThreadgroups:MTLSizeMake(w[3], w[4], w[5])
                    threadsPerThreadgroup:MTLSizeMake(w[6], w[7], w[8])];
            }
        }
        [enc endEncoding];
        uint64_t t0 = kont_now_us();
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0ULL;
        if (cb.GPUEndTime > cb.GPUStartTime) {
            return (uint64_t)llround((cb.GPUEndTime - cb.GPUStartTime) * 1e9);
        }
        uint64_t wall_us = kont_now_us() - t0;
        return (wall_us > 0ULL) ? (wall_us * 1000ULL) : 1ULL;
    }
}

int32_t kont_mtl_cap_release(int32_t kind, int32_t handle_id) {
    @autoreleasepool {
        if (kind == 2) {
            for (int32_t i = 0; i < KONT_CAP_MAX_HANDLES; ++i) { g_cap_bufs[i] = nil; g_cap_psos[i] = nil; }
            g_cap_cached_lib = nil; g_cap_cached_hash = 0ULL;
            return 1;
        }
        if (handle_id < 0 || handle_id >= KONT_CAP_MAX_HANDLES) return -1;
        if (kind == 0) g_cap_bufs[handle_id] = nil;
        else if (kind == 1) g_cap_psos[handle_id] = nil;
        else return -1;
        return 1;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
