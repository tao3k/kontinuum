/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0035: Apple Silicon Metal 0-ULP Frontier Fusion Encoders & Exhaustive
 * Hardware Conformance Verifier (`8x64` High-Occupancy Decode/Speculative Tile,
 * Parametric Fused `Gate+Up+SwiGLU`, and Parametric Fused `Multi-Proj (2..4)`
 * across `BF16`, `2D Block-Scaled FP8`, `Q8_0`, `Q4_K_M`, `Q6_K`, `MXFP4`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    uint64_t scale_off_gate;
    uint64_t scale_off_up;
    uint32_t B;
    uint32_t F;
    uint32_t H;
    uint32_t _pad;
} host_ext_fused_swiglu_params_t;

typedef struct {
    uint64_t scale_off[4];
    uint32_t N[4];
    uint32_t tile_end[4];
    uint32_t B;
    uint32_t K;
    uint32_t n_projs;
    uint32_t _pad;
} host_ext_fused_multi_params_t;

int kont_metal_encode_ext_fused_swiglu_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> bufA,
                                           id<MTLBuffer> bufWGate, uint64_t gate_off,
                                           id<MTLBuffer> bufWUp,   uint64_t up_off,
                                           id<MTLBuffer> bufHB,
                                           kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                           kont_dtype_t up_dt,   uint64_t up_scale_off,
                                           uint32_t B, uint32_t F, uint32_t H) {
    if (!rt || !enc || !bufA || !bufWGate || !bufWUp || !bufHB) return 0;
    int ei = kont_frontier_ext_dtype_slot(gate_dt);
    kont_ext_tile_plan_t tp;
    if (ei < 0 || !kont_frontier_select_fused_swiglu_tile(gate_dt, up_dt, B, F, H, &tp)) return 0;
    if (gate_dt == KONT_DTYPE_PTQ1_0) {
        if (kont_metal_ptq1_x3_encode_strict_swiglu_raw(rt, enc, bufA, bufWGate, gate_off, bufWUp, up_off, bufHB, B, F, H)) {
            return 1;
        }
        uint32_t pi = (B == 1u) ? 0u : 1u;
        uint32_t bm = (pi == 0u) ? 1u : 4u;
        uint32_t bn = (pi == 0u) ? 8u : 2u; /* 2 sg x NR0 (4 for b1, 1 for b4) */
        id<MTLComputePipelineState> pso = rt->pso_ptq1_fused_swiglu_fast[pi];
        if (!pso) return 0;
        host_ext_fused_swiglu_params_t p = { gate_scale_off, up_scale_off, B, F, H, 0u };
        [enc setComputePipelineState:pso];
        [enc setBuffer:bufA     offset:0 atIndex:0];
        [enc setBuffer:bufWGate offset:(NSUInteger)gate_off atIndex:1];
        [enc setBuffer:bufWUp   offset:(NSUInteger)up_off atIndex:2];
        [enc setBuffer:bufHB    offset:0 atIndex:3];
        [enc setBytes:&p length:sizeof(p) atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake((F + bn - 1u) / bn, (B + bm - 1u) / bm, 1)
            threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        return 1;
    }
    id<MTLComputePipelineState> pso = rt->pso_ext_fused_swiglu[ei][tp.tile_id];
    if (!pso) return 0;

    host_ext_fused_swiglu_params_t p = {
        kont_dtype_effective_scale_off(gate_dt, gate_scale_off, F, H),
        kont_dtype_effective_scale_off(up_dt, up_scale_off, F, H),
        B, F, H, 0u
    };
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA     offset:0 atIndex:0];
    [enc setBuffer:bufWGate offset:(NSUInteger)gate_off atIndex:1];
    [enc setBuffer:bufWUp   offset:(NSUInteger)up_off atIndex:2];
    [enc setBuffer:bufHB    offset:0 atIndex:3];
    [enc setBytes:&p length:sizeof(p) atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(tp.grid_x, tp.grid_y, 1)
        threadsPerThreadgroup:MTLSizeMake(tp.tgx, 1, 1)];
    return 1;
}

int kont_metal_encode_ext_fused_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                       id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                       kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                       kont_dtype_t up_dt,   uint64_t up_scale_off,
                                       uint32_t B, uint32_t F, uint32_t H) {
    return kont_metal_encode_ext_fused_swiglu_off(rt, enc, bufA, bufWGate, 0ULL, bufWUp, 0ULL, bufHB,
                                                  gate_dt, gate_scale_off, up_dt, up_scale_off, B, F, H);
}

int kont_metal_encode_ext_fused_multi_proj_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> bufA, uint32_t n_projs,
                                               id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                               id<MTLBuffer> const *bufCs,
                                               const kont_dtype_t *dts, const uint64_t *scale_offs,
                                               const uint32_t *Ns, uint32_t B, uint32_t K) {
    if (!rt || !enc || !bufA || !bufWs || !bufCs || !dts || !Ns) return 0;
    kont_multi_proj_plan_t mp;
    if (!kont_frontier_plan_multi_proj(n_projs, dts, Ns, B, K, &mp)) return 0;
    int ei = kont_frontier_ext_dtype_slot(dts[0]);
    if (ei < 0) return 0;
    for (uint32_t i = 0u; i < n_projs; ++i) {
        if (!bufWs[i] || !bufCs[i]) return 0;
    }
    if (dts[0] == KONT_DTYPE_PTQ1_0) {
        if (kont_metal_ptq1_x3_encode_strict_multi_raw(rt, enc, bufA, n_projs, bufWs, w_offs, bufCs, Ns, B, K)) {
            return 1;
        }
        uint32_t pi = (B == 1u) ? 0u : 1u;
        uint32_t bm = (pi == 0u) ? 1u : 4u;
        uint32_t bn = (pi == 0u) ? 16u : 4u; /* 2 sg x NR0 (8 for b1, 2 for b4) */
        id<MTLComputePipelineState> pso = rt->pso_ptq1_fused_multi_fast[pi];
        if (!pso) return 0;
        host_ext_fused_multi_params_t p;
        memset(&p, 0, sizeof(p));
        uint32_t cum = 0u;
        for (uint32_t i = 0u; i < 4u; ++i) {
            p.scale_off[i] = (i < n_projs && scale_offs) ? scale_offs[i] : 0ULL;
            p.N[i]         = (i < n_projs) ? Ns[i] : 0u;
            if (i < n_projs) cum += (Ns[i] + bn - 1u) / bn;
            p.tile_end[i]  = cum;
        }
        p.B = B; p.K = K; p.n_projs = n_projs;
        [enc setComputePipelineState:pso];
        [enc setBuffer:bufA offset:0 atIndex:0];
        for (uint32_t i = 0u; i < 4u; ++i) {
            id<MTLBuffer> wb = (i < n_projs) ? bufWs[i] : bufWs[0];
            uint64_t      wo = w_offs ? ((i < n_projs) ? w_offs[i] : w_offs[0]) : 0ULL;
            id<MTLBuffer> cb = (i < n_projs) ? bufCs[i] : bufCs[0];
            [enc setBuffer:wb offset:(NSUInteger)wo atIndex:(1u + i)];
            [enc setBuffer:cb offset:0 atIndex:(5u + i)];
        }
        [enc setBytes:&p length:sizeof(p) atIndex:9];
        [enc dispatchThreadgroups:MTLSizeMake(cum, (B + bm - 1u) / bm, 1)
            threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        return 1;
    }
    id<MTLComputePipelineState> pso = rt->pso_ext_fused_multi[ei][mp.tile_id];
    if (!pso) return 0;

    host_ext_fused_multi_params_t p;
    memset(&p, 0, sizeof(p));
    for (uint32_t i = 0u; i < 4u; ++i) {
        uint64_t raw_so = (i < n_projs && scale_offs) ? scale_offs[i] : 0ULL;
        p.scale_off[i] = (i < n_projs) ? kont_dtype_effective_scale_off(dts[i], raw_so, mp.N[i], K) : 0ULL;
        p.N[i]         = mp.N[i];
        p.tile_end[i]  = mp.tile_end[i];
    }
    p.B       = B;
    p.K       = K;
    p.n_projs = n_projs;

    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0 atIndex:0];
    for (uint32_t i = 0u; i < 4u; ++i) {
        id<MTLBuffer> wb = (i < n_projs) ? bufWs[i] : bufWs[0];
        uint64_t      wo = w_offs ? ((i < n_projs) ? w_offs[i] : w_offs[0]) : 0ULL;
        id<MTLBuffer> cb = (i < n_projs) ? bufCs[i] : bufCs[0];
        [enc setBuffer:wb offset:(NSUInteger)wo atIndex:(1u + i)];
        [enc setBuffer:cb offset:0 atIndex:(5u + i)];
    }
    [enc setBytes:&p length:sizeof(p) atIndex:9];
    [enc dispatchThreadgroups:MTLSizeMake(mp.total_grid_x, mp.grid_y, 1)
        threadsPerThreadgroup:MTLSizeMake(mp.tgx, 1, 1)];
    return 1;
}

int kont_metal_encode_ext_fused_multi_proj(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> bufA, uint32_t n_projs,
                                           id<MTLBuffer> const *bufWs, id<MTLBuffer> const *bufCs,
                                           const kont_dtype_t *dts, const uint64_t *scale_offs,
                                           const uint32_t *Ns, uint32_t B, uint32_t K) {
    return kont_metal_encode_ext_fused_multi_proj_off(rt, enc, bufA, n_projs, bufWs, NULL, bufCs, dts, scale_offs, Ns, B, K);
}

static int fast_decode_k_ok(kont_dtype_t w_dt, uint32_t K) {
    if (K == 0u || (K & 15u) != 0u) return 0;
    kont_ext_tile_plan_t tp;
    return kont_frontier_select_ext_tile(w_dt, 1u, 16u, K, &tp);
}

/* ADR-0038 FastCommodity (`deterministic_gemm == 0 && B == 1` ONLY; fail-closed 0 under `Audit0ULP`). */
int kont_metal_encode_ext_fast_gemv_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                        id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                        kont_dtype_t w_dt, uint64_t scale_off,
                                        uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm) {
    if (deterministic_gemm || !rt || !enc || !bufA || !bufW || !bufC ||
        B != 1u || N == 0u || !fast_decode_k_ok(w_dt, K)) return 0;
    if (w_dt == KONT_DTYPE_PTQ1_0) {
        return kont_metal_encode_gemm_ext_off(rt, enc, bufA, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
    }
    int ei = kont_frontier_ext_dtype_slot(w_dt);
    if (ei < 0 || !rt->pso_ext_fast_gemv[ei]) return 0;
    host_q4_gemm_params_t p = { kont_dtype_effective_scale_off(w_dt, scale_off, N, K), 1u, N, K, 0u };
    [enc setComputePipelineState:rt->pso_ext_fast_gemv[ei]];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    const uint32_t rpt = kont_dtype_fast_rows_per_tg(w_dt);
    const uint32_t tgx = kont_dtype_fast_tg_threads(w_dt);
    [enc dispatchThreadgroups:MTLSizeMake((N + rpt - 1u) / rpt, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
    return 1;
}

int kont_metal_encode_ext_fast_gemv(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                    id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                    kont_dtype_t w_dt, uint64_t scale_off,
                                    uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm) {
    return kont_metal_encode_ext_fast_gemv_off(rt, enc, bufA, bufW, 0ULL, bufC, w_dt, scale_off, B, N, K, deterministic_gemm);
}

int kont_metal_encode_ext_fast_swiglu_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                          id<MTLBuffer> bufA,
                                          id<MTLBuffer> bufWGate, uint64_t gate_off,
                                          id<MTLBuffer> bufWUp,   uint64_t up_off,
                                          id<MTLBuffer> bufHB,
                                          kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                          kont_dtype_t up_dt,   uint64_t up_scale_off,
                                          uint32_t B, uint32_t F, uint32_t H, int32_t deterministic_gemm) {
    if (deterministic_gemm || !rt || !enc || !bufA || !bufWGate || !bufWUp || !bufHB ||
        gate_dt != up_dt || B != 1u || F == 0u || !fast_decode_k_ok(gate_dt, H)) return 0;
    if (gate_dt == KONT_DTYPE_PTQ1_0) {
        return kont_metal_encode_ext_fused_swiglu_off(rt, enc, bufA, bufWGate, gate_off, bufWUp, up_off, bufHB,
                                                      gate_dt, gate_scale_off, up_dt, up_scale_off, B, F, H);
    }
    int ei = kont_frontier_ext_dtype_slot(gate_dt);
    if (ei < 0 || !rt->pso_ext_fast_swiglu[ei]) return 0;
    host_ext_fused_swiglu_params_t p = {
        kont_dtype_effective_scale_off(gate_dt, gate_scale_off, F, H),
        kont_dtype_effective_scale_off(up_dt, up_scale_off, F, H),
        1u, F, H, 0u
    };
    [enc setComputePipelineState:rt->pso_ext_fast_swiglu[ei]];
    [enc setBuffer:bufA     offset:0 atIndex:0];
    [enc setBuffer:bufWGate offset:(NSUInteger)gate_off atIndex:1];
    [enc setBuffer:bufWUp   offset:(NSUInteger)up_off atIndex:2];
    [enc setBuffer:bufHB    offset:0 atIndex:3];
    [enc setBytes:&p length:sizeof(p) atIndex:4];
    const uint32_t rpt = kont_dtype_fast_rows_per_tg(gate_dt);
    const uint32_t tgx = kont_dtype_fast_tg_threads(gate_dt);
    [enc dispatchThreadgroups:MTLSizeMake((F + rpt - 1u) / rpt, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
    return 1;
}

int kont_metal_encode_ext_fast_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                      id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                      id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                      kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                      kont_dtype_t up_dt,   uint64_t up_scale_off,
                                      uint32_t B, uint32_t F, uint32_t H, int32_t deterministic_gemm) {
    return kont_metal_encode_ext_fast_swiglu_off(rt, enc, bufA, bufWGate, 0ULL, bufWUp, 0ULL, bufHB,
                                                 gate_dt, gate_scale_off, up_dt, up_scale_off, B, F, H, deterministic_gemm);
}

int kont_metal_encode_ext_fast_multi_proj_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                              id<MTLBuffer> bufA, uint32_t n_projs,
                                              id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                              id<MTLBuffer> const *bufCs,
                                              const kont_dtype_t *dts, const uint64_t *scale_offs,
                                              const uint32_t *Ns, uint32_t B, uint32_t K,
                                              int32_t deterministic_gemm) {
    if (deterministic_gemm || !rt || !enc || !bufA || !bufWs || !bufCs || !dts || !Ns ||
        n_projs < 2u || n_projs > 4u || B != 1u || !fast_decode_k_ok(dts[0], K)) return 0;
    if (dts[0] == KONT_DTYPE_PTQ1_0) {
        return kont_metal_encode_ext_fused_multi_proj_off(rt, enc, bufA, n_projs, bufWs, w_offs, bufCs, dts, scale_offs, Ns, B, K);
    }
    int ei = kont_frontier_ext_dtype_slot(dts[0]);
    if (ei < 0 || !rt->pso_ext_fast_multi[ei]) return 0;
    host_ext_fused_multi_params_t p;
    memset(&p, 0, sizeof(p));
    const uint32_t rpt = kont_dtype_fast_rows_per_tg(dts[0]);
    const uint32_t tgx = kont_dtype_fast_tg_threads(dts[0]);
    uint32_t cum = 0u;
    for (uint32_t i = 0u; i < n_projs; ++i) {
        if (dts[i] != dts[0] || Ns[i] == 0u || !bufWs[i] || !bufCs[i]) return 0;
        uint32_t ti = (Ns[i] + rpt - 1u) / rpt;
        if (ti == 0u || cum > UINT32_MAX - ti) return 0;
        cum += ti;
        p.scale_off[i] = kont_dtype_effective_scale_off(dts[i], scale_offs ? scale_offs[i] : 0ULL, Ns[i], K);
        p.N[i]         = Ns[i];
        p.tile_end[i]  = cum;
    }
    for (uint32_t i = n_projs; i < 4u; ++i) p.tile_end[i] = cum;
    p.B = B; p.K = K; p.n_projs = n_projs;
    [enc setComputePipelineState:rt->pso_ext_fast_multi[ei]];
    [enc setBuffer:bufA offset:0 atIndex:0];
    for (uint32_t i = 0u; i < 4u; ++i) {
        uint64_t wo = w_offs ? ((i < n_projs) ? w_offs[i] : w_offs[0]) : 0ULL;
        [enc setBuffer:(i < n_projs ? bufWs[i] : bufWs[0]) offset:(NSUInteger)wo atIndex:(1u + i)];
        [enc setBuffer:(i < n_projs ? bufCs[i] : bufCs[0]) offset:0 atIndex:(5u + i)];
    }
    [enc setBytes:&p length:sizeof(p) atIndex:9];
    [enc dispatchThreadgroups:MTLSizeMake(cum, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
    return 1;
}

int kont_metal_encode_ext_fast_multi_proj(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                          id<MTLBuffer> bufA, uint32_t n_projs,
                                          id<MTLBuffer> const *bufWs, id<MTLBuffer> const *bufCs,
                                          const kont_dtype_t *dts, const uint64_t *scale_offs,
                                          const uint32_t *Ns, uint32_t B, uint32_t K,
                                          int32_t deterministic_gemm) {
    return kont_metal_encode_ext_fast_multi_proj_off(rt, enc, bufA, n_projs, bufWs, NULL, bufCs, dts, scale_offs, Ns, B, K, deterministic_gemm);
}

/* ADR-0038 FastCommodity Byte-Owning BK=128 AMX Half Prefill for PTQ1_0
 * (`deterministic_gemm == 0 && B >= 2` ONLY; fail-closed 0 under `Audit0ULP` or `B < 2`).
 * Supporting `B >= 2` via `pso_ptq1_amx_half_16x64` (which already guards `b0 + ar < p.B`
 * and stages boundary tiles) accelerates small-batch (`B=2..8`) zero-copy mmap
 * speculative verification waves without needing extra Q2T weight RAM. */
int kont_metal_encode_ptq1_prefill_fast_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                            id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                            uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm) {
    if (deterministic_gemm || !rt || !enc || !bufA || !bufW || !bufC ||
        B < 2u || N == 0u || K == 0u || (K % 128u) != 0u) return 0;
    host_q4_gemm_params_t p = { 0ULL, B, N, K, 0u };
    if (B >= 48u) {
        if (!rt->pso_ptq1_amx_half_64x64) return 0;
        [enc setComputePipelineState:rt->pso_ptq1_amx_half_64x64];
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        return 1;
    }
    if (B <= 8u && rt->pso_ptq1_amx_half_8x16) {
        [enc setComputePipelineState:rt->pso_ptq1_amx_half_8x16];
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, (B + 7u) / 8u, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        return 1;
    }
    if (!rt->pso_ptq1_amx_half_16x64) return 0;
    [enc setComputePipelineState:rt->pso_ptq1_amx_half_16x64];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, 1)
        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    return 1;
}

int kont_metal_encode_ptq1_prefill_fast(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                        id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                        uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm) {
    return kont_metal_encode_ptq1_prefill_fast_off(rt, enc, bufA, bufW, 0ULL, bufC, B, N, K, deterministic_gemm);
}

int kont_metal_encode_ptq1_prefill_dirA_f16_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                id<MTLBuffer> bufA_f16, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                                uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm) {
    if (deterministic_gemm || !rt || !enc || !bufA_f16 || !bufW || !bufC ||
        B < 64u || (B & 63u) != 0u || N == 0u || K == 0u || (K % 128u) != 0u ||
        !rt->pso_ptq1_amx_half_64x64_dirA) return 0;
    host_q4_gemm_params_t p = { 0ULL, B, N, K, 0u };
    [enc setComputePipelineState:rt->pso_ptq1_amx_half_64x64_dirA];
    [enc setBuffer:bufA_f16 offset:0 atIndex:0];
    [enc setBuffer:bufW     offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufC     offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, B / 64u, 1)
        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    return 1;
}

int kont_metal_encode_ptq1_prefill_dirA_f16(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                            id<MTLBuffer> bufA_f16, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                            uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm) {
    return kont_metal_encode_ptq1_prefill_dirA_f16_off(rt, enc, bufA_f16, bufW, 0ULL, bufC, B, N, K, deterministic_gemm);
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
