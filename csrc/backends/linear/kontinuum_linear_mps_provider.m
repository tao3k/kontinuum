/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bare-Device-Pointer External Commodity Linear Provider
 * (`csrc/backends/linear/kontinuum_linear_mps_provider.m`).
 *
 * Zero Python, zero `libtorch`, zero intermediate tensor copies:
 *   - Consumes bare `id<MTLBuffer>` (`buf_a`, `buf_w`, `buf_c`) and
 *     `id<MTLCommandBuffer>` (`stream_or_cb`) via `kont_linear_gemm_desc_t`.
 *   - Registers cleanly through the public `kont_linear_register_external()` VTable
 *     with `supports_audit_0ulp = 0` so `Audit0ULP` (`det=1`) NEVER dispatches
 *     through it (`ModelSpecDecoupling.lean::external_commodity_never_downgrades_audit`).
 *   - Encodes Apple's vendor AMX/GPU `MPSMatrixMultiplication` directly for
 *     `FastCommodity` dense F16/F32 prefill/large-batch waves (`kappa -> 1.0`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kont_linear_backend.h"
#include "metal_internal.h"

#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static _Atomic uint64_t g_mps_ext_dispatches = 0ULL;
static _Atomic uint64_t g_mps_ext_fallbacks  = 0ULL;

static int32_t mps_ext_available(void) {
    return kont_backend_available("metal");
}

static MPSMatrixMultiplication *mps_ext_get_mm(kont_metal_runtime_t *rt,
                                               kont_metal_ctx_t *mc,
                                               uint32_t B, uint32_t N, uint32_t K) {
    if (mc) {
        for (uint32_t i = 0u; i < mc->mps_cache_len; ++i) {
            if (mc->mps_cache[i].B == B && mc->mps_cache[i].N == N && mc->mps_cache[i].K == K) {
                return mc->mps_cache[i].mm;
            }
        }
    }
    MPSMatrixMultiplication *mm =
        [[MPSMatrixMultiplication alloc] initWithDevice:rt->device
                                          transposeLeft:NO
                                         transposeRight:YES
                                             resultRows:B
                                          resultColumns:N
                                        interiorColumns:K
                                                  alpha:1.0
                                                   beta:0.0];
    if (mc && mc->mps_cache_len < KONT_MPS_CACHE_CAP) {
        uint32_t idx = mc->mps_cache_len++;
        mc->mps_cache[idx].B  = B;
        mc->mps_cache[idx].N  = N;
        mc->mps_cache[idx].K  = K;
        mc->mps_cache[idx].mm = mm;
    }
    return mm;
}

static int32_t mps_ext_encode_gemm(const kont_linear_gemm_desc_t *desc) {
    if (!desc || !desc->stream_or_cb || !desc->buf_a || !desc->buf_w || !desc->buf_c) {
        return -1;
    }
    /* Defense-in-depth fail-closed custody: NEVER execute under Audit0ULP! */
    if (desc->mode == KONT_LINEAR_MODE_AUDIT_0ULP) {
        return 0;
    }
    if (desc->B == 0u || desc->N == 0u || desc->K == 0u) {
        return 0;
    }
    /* For tiny decode batches (B < 16), custom zero-conversion MSL GEMV wins;
     * return 0 so FastCommodity falls back cleanly to built-in MSL. */
    if (desc->B < 16u) {
        atomic_fetch_add_explicit(&g_mps_ext_fallbacks, 1ULL, memory_order_relaxed);
        return 0;
    }

    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt || !rt->ready) return 0;

    id<MTLCommandBuffer> cb = (__bridge id<MTLCommandBuffer>)desc->stream_or_cb;
    id<MTLBuffer> bufA = (__bridge id<MTLBuffer>)desc->buf_a;
    id<MTLBuffer> bufW = (__bridge id<MTLBuffer>)desc->buf_w;
    id<MTLBuffer> bufC = (__bridge id<MTLBuffer>)desc->buf_c;
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)desc->aux_state;

    if (desc->weight_dtype == (uint32_t)KONT_DTYPE_F16) {
        if (!mc || !mc->buf_A_f16) {
            atomic_fetch_add_explicit(&g_mps_ext_fallbacks, 1ULL, memory_order_relaxed);
            return 0;
        }
        uint32_t bk_len = desc->B * desc->K;
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_f32_to_f16];
        [enc setBuffer:bufA          offset:0 atIndex:0];
        [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:1];
        [enc setBytes:&bk_len length:sizeof(bk_len) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(bk_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc endEncoding];

        MPSMatrixDescriptor *descA =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->B columns:desc->K
                                                 rowBytes:(size_t)desc->K * sizeof(uint16_t)
                                                 dataType:MPSDataTypeFloat16];
        MPSMatrixDescriptor *descW =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->N columns:desc->K
                                                 rowBytes:(size_t)desc->K * sizeof(uint16_t)
                                                 dataType:MPSDataTypeFloat16];
        MPSMatrixDescriptor *descC =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->B columns:desc->N
                                                 rowBytes:(size_t)desc->N * sizeof(float)
                                                 dataType:MPSDataTypeFloat32];
        MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:mc->buf_A_f16 descriptor:descA];
        MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW          descriptor:descW];
        MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC          descriptor:descC];
        MPSMatrixMultiplication *mm = mps_ext_get_mm(rt, mc, desc->B, desc->N, desc->K);
        [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
        atomic_fetch_add_explicit(&g_mps_ext_dispatches, 1ULL, memory_order_relaxed);
        return 1;
    }

    if (desc->weight_dtype == (uint32_t)KONT_DTYPE_F32) {
        MPSMatrixDescriptor *descA =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->B columns:desc->K
                                                 rowBytes:(size_t)desc->K * sizeof(float)
                                                 dataType:MPSDataTypeFloat32];
        MPSMatrixDescriptor *descW =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->N columns:desc->K
                                                 rowBytes:(size_t)desc->K * sizeof(float)
                                                 dataType:MPSDataTypeFloat32];
        MPSMatrixDescriptor *descC =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->B columns:desc->N
                                                 rowBytes:(size_t)desc->N * sizeof(float)
                                                 dataType:MPSDataTypeFloat32];
        MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:bufA descriptor:descA];
        MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW descriptor:descW];
        MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC descriptor:descC];
        MPSMatrixMultiplication *mm = mps_ext_get_mm(rt, mc, desc->B, desc->N, desc->K);
        [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
        atomic_fetch_add_explicit(&g_mps_ext_dispatches, 1ULL, memory_order_relaxed);
        return 1;
    }

    return 0;
}

static const kont_linear_ops_t g_mps_ext_ops = {
    .id                  = KONT_LINEAR_PROV_EXTERNAL_C,
    .name                = "metal-mps-ext-v1",
    .device_backend      = KONT_BACKEND_METAL,
    .supports_audit_0ulp = 0,
    .dtype_mask          = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32),
    .available           = mps_ext_available,
    .encode_gemm         = mps_ext_encode_gemm
};

int32_t kont_linear_mps_register_external(void) {
    if (!mps_ext_available()) return 0;
    return kont_linear_register_external(&g_mps_ext_ops);
}

int32_t kont_linear_mps_unregister_external(void) {
    return kont_linear_register_external(NULL);
}

uint64_t kont_linear_mps_dispatch_count(void) {
    return atomic_load_explicit(&g_mps_ext_dispatches, memory_order_acquire);
}

uint64_t kont_linear_mps_fallback_count(void) {
    return atomic_load_explicit(&g_mps_ext_fallbacks, memory_order_acquire);
}

void kont_linear_mps_reset_stats(void) {
    atomic_store_explicit(&g_mps_ext_dispatches, 0ULL, memory_order_release);
    atomic_store_explicit(&g_mps_ext_fallbacks, 0ULL, memory_order_release);
}

static double now_ms_monotonic(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec * 1e-6;
}

/* End-to-end bare-pointer external MPS provider verification + hardware kappa
 * benchmark on Apple Metal:
 *   1. Registers `metal-mps-ext-v1` strictly via `kont_linear_register_external()`.
 *   2. Runs real F32 model forward batches (B tokens) in Audit0ULP (`det=1`) and
 *      FastCommodity (`det=0`) modes.
 *   3. Verifies:
 *        - Audit0ULP external dispatches == 0 (fail-closed custody!).
 *        - FastCommodity external dispatches > 0 (real external MPS GEMM!).
 *        - Numerical logit parity (`max_abs_diff < 5e-2`).
 *        - Measures real hardware `mps_ms` vs `audit_ms` (`kappa`). */
int32_t kont_linear_mps_verify_and_bench(uint32_t B, uint32_t hidden_dim,
                                         uint32_t ffn_dim, uint32_t iters,
                                         double *out_mps_ms, double *out_audit_ms,
                                         float *out_max_abs_diff) {
    if (!mps_ext_available() || B < 16u || hidden_dim < 64u || ffn_dim < 64u || iters == 0u) {
        return 0;
    }
    const uint32_t n_layers = 2u;
    const uint32_t n_heads  = (hidden_dim >= 128u) ? (hidden_dim / 64u) : 4u;
    const uint32_t n_kv     = (n_heads >= 4u) ? (n_heads / 2u) : 2u;
    const uint32_t vocab    = 256u;
    const uint32_t tpb      = 16u;
    kont_model_t *m = kont_model_create(n_layers, hidden_dim, n_heads, n_kv, ffn_dim, vocab, tpb, 1337ULL);
    if (!m) return 0;

    uint32_t kv_bytes = kont_model_kv_block_bytes(m);
    kont_arena_t *arena = kont_arena_create(64u, kv_bytes);
    kont_engine_t *eng = arena ? kont_engine_create("metal", m, arena, B, 256u) : NULL;
    kont_batch_ctx_t *bc = eng ? kont_batch_ctx_create(m, B, 256u) : NULL;
    kont_seq_t *seq_a = bc ? kont_seq_create(arena, 16u) : NULL;
    kont_seq_t *seq_f = seq_a ? kont_seq_create(arena, 16u) : NULL;
    float *audit_logits = (float *)calloc(vocab, sizeof(float));
    int ok = (arena && eng && bc && seq_a && seq_f && audit_logits);

    if (ok) {
        kont_linear_mps_reset_stats();
        if (kont_linear_mps_register_external() != 1) ok = 0;

        /* Verify fail-closed selector under registered external MPS provider. */
        const char *p_fast  = kont_linear_active_provider_name("metal", "fast",  KONT_DTYPE_F32);
        const char *p_audit = kont_linear_active_provider_name("metal", "audit", KONT_DTYPE_F32);
        if (ok && (strcmp(p_fast, "metal-mps-ext-v1") != 0 ||
                   strcmp(p_audit, "metal-0ulp-native") != 0 ||
                   kont_linear_active_is_0ulp("metal", "fast", KONT_DTYPE_F32) != 0 ||
                   kont_linear_active_is_0ulp("metal", "audit", KONT_DTYPE_F32) != 1)) {
            ok = 0;
        }
    }

    double audit_ms = 0.0;
    double mps_ms   = 0.0;
    float max_diff  = 0.0f;

    if (ok) {
        /* Warmup + timed Audit0ULP (`det=1`): external MPS dispatch count MUST stay 0! */
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < B; ++b) {
            kont_batch_push(bc, seq_a, b, (int32_t)((b * 7u + 3u) % vocab), NULL);
        }
        if (kont_engine_batch_exec(eng, bc, 1, 1) != (int32_t)B) ok = 0;
        if (ok && kont_linear_mps_dispatch_count() != 0ULL) ok = 0;

        double t0 = now_ms_monotonic();
        for (uint32_t it = 0u; ok && it < iters; ++it) {
            if (kont_engine_batch_exec(eng, bc, 1, 1) != (int32_t)B) ok = 0;
        }
        audit_ms = (now_ms_monotonic() - t0) / (double)iters;
        if (ok && kont_linear_mps_dispatch_count() != 0ULL) ok = 0;
        const float *pa = ok ? kont_engine_batch_logits_ptr(eng, B - 1u) : NULL;
        if (pa) memcpy(audit_logits, pa, (size_t)vocab * sizeof(float));
        else ok = 0;
    }

    if (ok) {
        /* Warmup + timed FastCommodity (`det=0`): MUST dispatch through `metal-mps-ext-v1`! */
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < B; ++b) {
            kont_batch_push(bc, seq_f, b, (int32_t)((b * 7u + 3u) % vocab), NULL);
        }
        if (kont_engine_batch_exec(eng, bc, 0, 1) != (int32_t)B) ok = 0;
        uint64_t after_warm = kont_linear_mps_dispatch_count();
        if (ok && after_warm == 0ULL) ok = 0;

        double t1 = now_ms_monotonic();
        for (uint32_t it = 0u; ok && it < iters; ++it) {
            if (kont_engine_batch_exec(eng, bc, 0, 1) != (int32_t)B) ok = 0;
        }
        mps_ms = (now_ms_monotonic() - t1) / (double)iters;
        if (ok && kont_linear_mps_dispatch_count() <= after_warm) ok = 0;

        const float *pf = ok ? kont_engine_batch_logits_ptr(eng, B - 1u) : NULL;
        if (pf) {
            for (uint32_t v = 0u; v < vocab; ++v) {
                float d = fabsf(pf[v] - audit_logits[v]);
                if (d > max_diff) max_diff = d;
            }
            if (!(max_diff < 0.05f)) ok = 0;
        } else {
            ok = 0;
        }
    }

    kont_linear_mps_unregister_external();
    free(audit_logits);
    if (seq_f) kont_seq_release_all(seq_f);
    if (seq_a) kont_seq_release_all(seq_a);
    if (bc) kont_batch_ctx_destroy(bc);
    if (eng) kont_engine_destroy(eng);
    if (arena) kont_arena_destroy(arena);
    kont_model_destroy(m);

    if (out_mps_ms) *out_mps_ms = mps_ms;
    if (out_audit_ms) *out_audit_ms = audit_ms;
    if (out_max_abs_diff) *out_max_abs_diff = max_diff;
    return ok ? 1 : 0;
}

/* Benchmark a loaded FP16/FP32 model (e.g. Qwen2.5-0.5B-Instruct)
 * prefill wave (`B` tokens) comparing `Audit0ULP` (`det=1`, external dispatches==0)
 * against `FastCommodity` (`det=0`, bare-`MTLBuffer` `metal-mps-ext-v1`).
 * Verifies exact Audit non-downgrade, real external MPS dispatches > 0, and
 * top-1 argmax parity on the final prompt position. */
int32_t kont_linear_mps_bench_real_model(const kont_model_t *m, uint32_t B, uint32_t iters,
                                         double *out_mps_ms, double *out_audit_ms,
                                         float *out_max_abs_diff, uint64_t *out_ext_dispatches) {
    if (!mps_ext_available() || !m || B < 16u || iters == 0u) return 0;
    uint32_t w_dt = kont_model_weight_dtype(m);
    if (w_dt != (uint32_t)KONT_DTYPE_F16 && w_dt != (uint32_t)KONT_DTYPE_F32) return 0;

    uint32_t vocab    = kont_model_vocab_size(m);
    uint32_t kv_bytes = kont_model_kv_block_bytes(m);
    uint32_t max_seq  = (B < 256u) ? 256u : (B + 64u);
    kont_arena_t *arena = kont_arena_create(64u, kv_bytes);
    kont_engine_t *eng  = arena ? kont_engine_create("metal", m, arena, B, max_seq) : NULL;
    kont_batch_ctx_t *bc = eng ? kont_batch_ctx_create(m, B, max_seq) : NULL;
    kont_seq_t *seq_a = bc ? kont_seq_create(arena, 32u) : NULL;
    kont_seq_t *seq_f = seq_a ? kont_seq_create(arena, 32u) : NULL;
    float *audit_logits = (float *)calloc(vocab, sizeof(float));
    int ok = (arena && eng && bc && seq_a && seq_f && audit_logits);

    double audit_ms = 0.0, mps_ms = 0.0;
    float max_diff = 0.0f;
    uint64_t ext_dispatches = 0ULL;
    int32_t tok_audit = -1, tok_mps = -1;

    if (ok) {
        kont_linear_mps_reset_stats();
        if (kont_linear_mps_register_external() != 1) ok = 0;

        /* 1. Audit0ULP (`det=1`): external MPS dispatch count MUST remain 0! */
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < B; ++b) {
            int32_t tok = (int32_t)(100u + (b * 37u) % ((vocab > 500u) ? 400u : vocab));
            kont_batch_push_ex(bc, seq_a, b, tok, NULL, (b + 1u == B) ? 1 : 0);
        }
        if (kont_engine_batch_exec(eng, bc, 1, 2) != (int32_t)B) ok = 0;
        if (ok && kont_linear_mps_dispatch_count() != 0ULL) ok = 0;
        double t0 = now_ms_monotonic();
        for (uint32_t it = 0u; ok && it < iters; ++it) {
            if (kont_engine_batch_exec(eng, bc, 1, 2) != (int32_t)B) ok = 0;
        }
        audit_ms = (now_ms_monotonic() - t0) / (double)iters;
        if (ok && kont_linear_mps_dispatch_count() != 0ULL) ok = 0;
        tok_audit = kont_batch_result_token(bc, B - 1u);
        const float *pa = ok ? kont_engine_batch_logits_ptr(eng, B - 1u) : NULL;
        if (pa) memcpy(audit_logits, pa, (size_t)vocab * sizeof(float));
        else ok = 0;
    }

    if (ok) {
        /* 2. FastCommodity (`det=0`): MUST dispatch through `metal-mps-ext-v1`! */
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < B; ++b) {
            int32_t tok = (int32_t)(100u + (b * 37u) % ((vocab > 500u) ? 400u : vocab));
            kont_batch_push_ex(bc, seq_f, b, tok, NULL, (b + 1u == B) ? 1 : 0);
        }
        if (kont_engine_batch_exec(eng, bc, 0, 2) != (int32_t)B) ok = 0;
        uint64_t after_warm = kont_linear_mps_dispatch_count();
        if (ok && after_warm == 0ULL) ok = 0;
        double t1 = now_ms_monotonic();
        for (uint32_t it = 0u; ok && it < iters; ++it) {
            if (kont_engine_batch_exec(eng, bc, 0, 2) != (int32_t)B) ok = 0;
        }
        mps_ms = (now_ms_monotonic() - t1) / (double)iters;
        ext_dispatches = kont_linear_mps_dispatch_count();
        if (ok && ext_dispatches <= after_warm) ok = 0;
        tok_mps = kont_batch_result_token(bc, B - 1u);
        const float *pf = ok ? kont_engine_batch_logits_ptr(eng, B - 1u) : NULL;
        if (pf) {
            for (uint32_t v = 0u; v < vocab; ++v) {
                float d = fabsf(pf[v] - audit_logits[v]);
                if (d > max_diff) max_diff = d;
            }
            if (tok_audit != tok_mps || !(max_diff < 1.0f)) ok = 0;
        } else {
            ok = 0;
        }
    }

    kont_linear_mps_unregister_external();
    free(audit_logits);
    if (seq_f) kont_seq_release_all(seq_f);
    if (seq_a) kont_seq_release_all(seq_a);
    if (bc) kont_batch_ctx_destroy(bc);
    if (eng) kont_engine_destroy(eng);
    if (arena) kont_arena_destroy(arena);

    if (out_mps_ms) *out_mps_ms = mps_ms;
    if (out_audit_ms) *out_audit_ms = audit_ms;
    if (out_max_abs_diff) *out_max_abs_diff = max_diff;
    if (out_ext_dispatches) *out_ext_dispatches = ext_dispatches;
    return ok ? 1 : 0;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
