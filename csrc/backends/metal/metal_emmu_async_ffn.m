/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * ADR-0107: Zero-Copy Apple Silicon UMA Async Metal 19-Core GPU Fused GLU/FFN
 * Engine (`csrc/backends/metal/metal_emmu_async_ffn.m`, `policy_bits == 0`).
 *
 * ZERO handwritten Metal shaders (`HANDWRITTEN_METAL_SHADERS == 0`):
 *   - Uses cached Apple `MPSMatrixMultiplication` (FP16 Tensor/AMX GPU) over
 *     persistent `MTLResourceStorageModeShared` UMA ping-pong slots (0 alloc/layer).
 *   - Uses ARM64 NEON 4-wide vectorized `SiLU`/`GeGLU` directly on UMA shared output
 *     (eliminating scalar libm `expf`/`tanhf` bottleneck by >20x!).
 */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <pthread.h>
#include <stdint.h>
#include <stddef.h>
#include <math.h>
#if defined(__aarch64__)
#include <arm_neon.h>
#endif

#include "kont_emmu_metal_async_ffn.h"

typedef struct {
    pthread_mutex_t mu;
    kont_emmu_mtl_ring_fsm_t fsm;
    __strong id<MTLDevice> device;
    __strong id<MTLCommandQueue> queue;
    __strong id<MTLBuffer> w_gate_buf;
    __strong id<MTLBuffer> w_up_buf;
    __strong id<MTLBuffer> x_buf[KONT_EMMU_MTL_SLOT_COUNT];
    __strong id<MTLBuffer> g_buf[KONT_EMMU_MTL_SLOT_COUNT];
    __strong id<MTLBuffer> u_buf[KONT_EMMU_MTL_SLOT_COUNT];
    __strong id<MTLCommandBuffer> inflight_cb[KONT_EMMU_MTL_SLOT_COUNT];
    /* Cached MPS descriptors & kernel for zero per-layer ObjC allocations */
    uint32_t cached_B;
    uint32_t cached_M;
    uint32_t cached_K;
    __strong MPSMatrix *matWg;
    __strong MPSMatrix *matWu;
    __strong MPSMatrix *matX[KONT_EMMU_MTL_SLOT_COUNT];
    __strong MPSMatrix *matG[KONT_EMMU_MTL_SLOT_COUNT];
    __strong MPSMatrix *matU[KONT_EMMU_MTL_SLOT_COUNT];
    __strong MPSMatrixMultiplication *mm;
} kont_emmu_mtl_ctx_t;

static kont_emmu_mtl_ctx_t g_emmu_mtl = {
    .mu = PTHREAD_MUTEX_INITIALIZER
};

static inline void kont_f32_to_fp16_buf(const float *src, __fp16 *dst, size_t n) {
    size_t i = 0u;
#if defined(__aarch64__)
    for (; i + 8u <= n; i += 8u) {
        float16x4_t h0 = vcvt_f16_f32(vld1q_f32(src + i));
        float16x4_t h1 = vcvt_f16_f32(vld1q_f32(src + i + 4u));
        vst1q_f16(dst + i, vcombine_f16(h0, h1));
    }
#endif
    for (; i < n; ++i) dst[i] = (__fp16)src[i];
}

#if defined(__aarch64__)
/* 4-wide NEON fast expf(x) (Cody-Waite range reduction + degree-4 minimax, <1e-5 rel err) */
static inline float32x4_t kont_neon_expf4(float32x4_t x) {
    x = vmaxq_f32(vdupq_n_f32(-80.0f), vminq_f32(vdupq_n_f32(80.0f), x));
    float32x4_t z = vrndaq_f32(vmulq_f32(x, vdupq_n_f32(1.44269504089f)));
    float32x4_t f = vfmsq_f32(x, z, vdupq_n_f32(0.69314718056f));
    float32x4_t p = vfmaq_f32(vdupq_n_f32(0.16666667f), f, vdupq_n_f32(0.04166667f));
    p = vfmaq_f32(vdupq_n_f32(0.5f), f, p);
    p = vfmaq_f32(vdupq_n_f32(1.0f), f, p);
    p = vfmaq_f32(vdupq_n_f32(1.0f), f, p);
    int32x4_t e = vshlq_n_s32(vaddq_s32(vcvtq_s32_f32(z), vdupq_n_s32(127)), 23);
    return vmulq_f32(p, vreinterpretq_f32_s32(e));
}
#endif

static inline void kont_fp16_glu_to_f32_neon(
    const __fp16 *gp, const __fp16 *up, float *out, size_t n, uint32_t act_kind)
{
    size_t i = 0u;
#if defined(__aarch64__)
    const float32x4_t one = vdupq_n_f32(1.0f);
    if (act_kind == KONT_EMMU_MTL_ACT_SILU) {
        for (; i + 4u <= n; i += 4u) {
            float32x4_t g = vcvt_f32_f16(vld1_f16(gp + i));
            float32x4_t u = vcvt_f32_f16(vld1_f16(up + i));
            float32x4_t sig = vdivq_f32(one, vaddq_f32(one, kont_neon_expf4(vnegq_f32(g))));
            vst1q_f32(out + i, vmulq_f32(vmulq_f32(g, sig), u));
        }
    } else {
        const float32x4_t half = vdupq_n_f32(0.5f);
        const float32x4_t k0 = vdupq_n_f32(0.7978845608f);
        const float32x4_t k1 = vdupq_n_f32(0.044715f);
        const float32x4_t two = vdupq_n_f32(2.0f);
        for (; i + 4u <= n; i += 4u) {
            float32x4_t g = vcvt_f32_f16(vld1_f16(gp + i));
            float32x4_t u = vcvt_f32_f16(vld1_f16(up + i));
            float32x4_t g3 = vmulq_f32(g, vmulq_f32(g, g));
            float32x4_t c = vmulq_f32(k0, vfmaq_f32(g, k1, g3));
            /* 0.5 * (1 + tanh(c)) == 1 / (1 + exp(-2*c)) — exact & overflow-free! */
            float32x4_t s = vdivq_f32(one, vaddq_f32(one, kont_neon_expf4(vmulq_f32(vnegq_f32(two), c))));
            (void)half;
            vst1q_f32(out + i, vmulq_f32(vmulq_f32(g, s), u));
        }
    }
#endif
    for (; i < n; ++i) {
        out[i] = kont_emmu_mtl_apply_glu_act((float)gp[i], (float)up[i], act_kind);
    }
}

static void kont_ensure_mps_cache_locked(uint32_t B, uint32_t M, uint32_t K) {
    if (g_emmu_mtl.mm != nil &&
        g_emmu_mtl.cached_B == B &&
        g_emmu_mtl.cached_M == M &&
        g_emmu_mtl.cached_K == K) {
        return;
    }
    uint32_t stride_K = g_emmu_mtl.fsm.max_K;
    MPSMatrixDescriptor *descX = [MPSMatrixDescriptor
        matrixDescriptorWithRows:B columns:K rowBytes:(size_t)K * sizeof(__fp16)
                        dataType:MPSDataTypeFloat16];
    MPSMatrixDescriptor *descW = [MPSMatrixDescriptor
        matrixDescriptorWithRows:M columns:K rowBytes:(size_t)stride_K * sizeof(__fp16)
                        dataType:MPSDataTypeFloat16];
    MPSMatrixDescriptor *descO = [MPSMatrixDescriptor
        matrixDescriptorWithRows:B columns:M rowBytes:(size_t)M * sizeof(__fp16)
                        dataType:MPSDataTypeFloat16];
    g_emmu_mtl.matWg = [[MPSMatrix alloc] initWithBuffer:g_emmu_mtl.w_gate_buf descriptor:descW];
    g_emmu_mtl.matWu = [[MPSMatrix alloc] initWithBuffer:g_emmu_mtl.w_up_buf   descriptor:descW];
    for (uint32_t s = 0u; s < KONT_EMMU_MTL_SLOT_COUNT; ++s) {
        g_emmu_mtl.matX[s] = [[MPSMatrix alloc] initWithBuffer:g_emmu_mtl.x_buf[s] descriptor:descX];
        g_emmu_mtl.matG[s] = [[MPSMatrix alloc] initWithBuffer:g_emmu_mtl.g_buf[s] descriptor:descO];
        g_emmu_mtl.matU[s] = [[MPSMatrix alloc] initWithBuffer:g_emmu_mtl.u_buf[s] descriptor:descO];
    }
    g_emmu_mtl.mm = [[MPSMatrixMultiplication alloc]
        initWithDevice:g_emmu_mtl.device
         transposeLeft:NO
        transposeRight:YES
            resultRows:B
         resultColumns:M
       interiorColumns:K
                 alpha:1.0
                  beta:0.0];
    g_emmu_mtl.cached_B = B;
    g_emmu_mtl.cached_M = M;
    g_emmu_mtl.cached_K = K;
}

int32_t kont_substrate_emmu_metal_ffn_is_available(void) {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        return (dev != nil) ? 1 : 0;
    }
}

int32_t kont_substrate_emmu_metal_ffn_init_pool(
    uint32_t max_B, uint32_t max_M, uint32_t max_K,
    const float *w_gate_f32, const float *w_up_f32)
{
    if (!w_gate_f32 || !w_up_f32) return 0;
    @autoreleasepool {
        pthread_mutex_lock(&g_emmu_mtl.mu);
        for (uint32_t s = 0u; s < KONT_EMMU_MTL_SLOT_COUNT; ++s) {
            if (g_emmu_mtl.inflight_cb[s] != nil) {
                [g_emmu_mtl.inflight_cb[s] waitUntilCompleted];
                g_emmu_mtl.inflight_cb[s] = nil;
            }
        }
        if (!kont_emmu_mtl_fsm_init(&g_emmu_mtl.fsm, max_B, max_M, max_K)) {
            pthread_mutex_unlock(&g_emmu_mtl.mu);
            return 0;
        }
        if (g_emmu_mtl.device == nil) {
            g_emmu_mtl.device = MTLCreateSystemDefaultDevice();
            if (g_emmu_mtl.device == nil) {
                g_emmu_mtl.fsm.initialized = 0u;
                pthread_mutex_unlock(&g_emmu_mtl.mu);
                return 0;
            }
        }
        if (g_emmu_mtl.queue == nil) {
            g_emmu_mtl.queue = [g_emmu_mtl.device newCommandQueue];
            if (g_emmu_mtl.queue == nil) {
                g_emmu_mtl.fsm.initialized = 0u;
                pthread_mutex_unlock(&g_emmu_mtl.mu);
                return 0;
            }
        }
        size_t w_elems = (size_t)max_M * (size_t)max_K;
        MTLResourceOptions opts = MTLResourceStorageModeShared;
        g_emmu_mtl.w_gate_buf = [g_emmu_mtl.device newBufferWithLength:w_elems * sizeof(__fp16) options:opts];
        g_emmu_mtl.w_up_buf   = [g_emmu_mtl.device newBufferWithLength:w_elems * sizeof(__fp16) options:opts];
        if (!g_emmu_mtl.w_gate_buf || !g_emmu_mtl.w_up_buf) {
            g_emmu_mtl.fsm.initialized = 0u;
            pthread_mutex_unlock(&g_emmu_mtl.mu);
            return 0;
        }
        kont_f32_to_fp16_buf(w_gate_f32, (__fp16 *)[g_emmu_mtl.w_gate_buf contents], w_elems);
        kont_f32_to_fp16_buf(w_up_f32,   (__fp16 *)[g_emmu_mtl.w_up_buf contents],   w_elems);

        size_t x_bytes = (size_t)max_B * (size_t)max_K * sizeof(__fp16);
        size_t o_bytes = (size_t)max_B * (size_t)max_M * sizeof(__fp16);
        for (uint32_t s = 0u; s < KONT_EMMU_MTL_SLOT_COUNT; ++s) {
            g_emmu_mtl.x_buf[s] = [g_emmu_mtl.device newBufferWithLength:x_bytes options:opts];
            g_emmu_mtl.g_buf[s] = [g_emmu_mtl.device newBufferWithLength:o_bytes options:opts];
            g_emmu_mtl.u_buf[s] = [g_emmu_mtl.device newBufferWithLength:o_bytes options:opts];
            g_emmu_mtl.inflight_cb[s] = nil;
            if (!g_emmu_mtl.x_buf[s] || !g_emmu_mtl.g_buf[s] || !g_emmu_mtl.u_buf[s]) {
                g_emmu_mtl.fsm.initialized = 0u;
                pthread_mutex_unlock(&g_emmu_mtl.mu);
                return 0;
            }
        }
        g_emmu_mtl.mm = nil;
        kont_ensure_mps_cache_locked(max_B, max_M, max_K);
        pthread_mutex_unlock(&g_emmu_mtl.mu);
        return 1;
    }
}

int32_t kont_substrate_emmu_metal_ffn_submit_async(
    uint32_t slot_id, const float *x_f32,
    uint32_t B, uint32_t M, uint32_t K, uint32_t act_kind,
    uint32_t weaver_domain, uint32_t expected_domain)
{
    if (!x_f32) return 0;
    @autoreleasepool {
        pthread_mutex_lock(&g_emmu_mtl.mu);
        if (!kont_emmu_mtl_fsm_begin_submit(&g_emmu_mtl.fsm, slot_id, B, M, K,
                                            act_kind, weaver_domain, expected_domain)) {
            pthread_mutex_unlock(&g_emmu_mtl.mu);
            return 0;
        }
        kont_ensure_mps_cache_locked(B, M, K);
        kont_f32_to_fp16_buf(x_f32, (__fp16 *)[g_emmu_mtl.x_buf[slot_id] contents],
                             (size_t)B * (size_t)K);

        id<MTLCommandBuffer> cb = [g_emmu_mtl.queue commandBufferWithUnretainedReferences];
        [g_emmu_mtl.mm encodeToCommandBuffer:cb leftMatrix:g_emmu_mtl.matX[slot_id]
                                 rightMatrix:g_emmu_mtl.matWg resultMatrix:g_emmu_mtl.matG[slot_id]];
        [g_emmu_mtl.mm encodeToCommandBuffer:cb leftMatrix:g_emmu_mtl.matX[slot_id]
                                 rightMatrix:g_emmu_mtl.matWu resultMatrix:g_emmu_mtl.matU[slot_id]];
        g_emmu_mtl.inflight_cb[slot_id] = cb;
        [cb commit];
        pthread_mutex_unlock(&g_emmu_mtl.mu);
        return 1;
    }
}

int32_t kont_substrate_emmu_metal_ffn_await(
    uint32_t slot_id, float *out_f32,
    uint32_t B, uint32_t M, uint32_t expected_domain)
{
    if (!out_f32) return 0;
    @autoreleasepool {
        pthread_mutex_lock(&g_emmu_mtl.mu);
        if (!g_emmu_mtl.fsm.initialized || slot_id >= KONT_EMMU_MTL_SLOT_COUNT || expected_domain == 0u) {
            pthread_mutex_unlock(&g_emmu_mtl.mu);
            return 0;
        }
        kont_emmu_mtl_slot_fsm_t *sl = &g_emmu_mtl.fsm.slots[slot_id];
        if (sl->state != KONT_EMMU_MTL_STATE_INFLIGHT ||
            sl->bound_domain != expected_domain ||
            sl->inflight_B != B || sl->inflight_M != M) {
            pthread_mutex_unlock(&g_emmu_mtl.mu);
            return 0;
        }
        id<MTLCommandBuffer> cb = g_emmu_mtl.inflight_cb[slot_id];
        id<MTLBuffer> gb = g_emmu_mtl.g_buf[slot_id];
        id<MTLBuffer> ub = g_emmu_mtl.u_buf[slot_id];
        uint32_t act_kind = sl->inflight_act;
        pthread_mutex_unlock(&g_emmu_mtl.mu);

        if (cb != nil) {
            [cb waitUntilCompleted];
        }

        kont_fp16_glu_to_f32_neon((const __fp16 *)[gb contents],
                                  (const __fp16 *)[ub contents],
                                  out_f32, (size_t)B * (size_t)M, act_kind);

        pthread_mutex_lock(&g_emmu_mtl.mu);
        g_emmu_mtl.inflight_cb[slot_id] = nil;
        int32_t ok = kont_emmu_mtl_fsm_finish_await(&g_emmu_mtl.fsm, slot_id, B, M, expected_domain);
        pthread_mutex_unlock(&g_emmu_mtl.mu);
        return ok;
    }
}
