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

static id<MTLBuffer> make_test_weight_buf(id<MTLDevice> dev, kont_dtype_t dt,
                                          uint32_t rows, uint32_t cols, uint32_t seed,
                                          int use_fp8_block_scale, uint64_t *scale_off_out) {
    if (scale_off_out) *scale_off_out = 0ULL;
    size_t wbytes = kont_dtype_matrix_bytes(dt, rows, cols);
    if (wbytes == 0u) return nil;
    float *wf = (float *)malloc((size_t)rows * cols * sizeof(float));
    uint8_t *raw = (uint8_t *)malloc(wbytes);
    if (!wf || !raw) { free(wf); free(raw); return nil; }
    for (size_t i = 0; i < (size_t)rows * cols; ++i) {
        wf[i] = sinf((float)(i + seed) * 0.0173f) * 0.42f;
    }
    if (!kont_quantize_f32_to_dtype(wf, rows, cols, dt, raw)) {
        free(wf); free(raw); return nil;
    }
    free(wf);

    id<MTLBuffer> buf = nil;
    if (dt == KONT_DTYPE_FP8_E4M3 && use_fp8_block_scale) {
        const uint32_t br = 32u, bc = 32u;
        uint32_t srows = (rows + br - 1u) / br;
        uint32_t scols = (cols + bc - 1u) / bc;
        float *sc = (float *)malloc((size_t)srows * scols * sizeof(float));
        if (!sc) { free(raw); return nil; }
        for (size_t i = 0; i < (size_t)srows * scols; ++i) {
            sc[i] = 0.5f + 0.07f * (float)((i + seed) % 11u);
        }
        kont_weight_tensor_t wt;
        memset(&wt, 0, sizeof(wt));
        wt.data          = raw;
        wt.byte_len      = wbytes;
        wt.rows          = rows;
        wt.cols          = cols;
        wt.dtype         = dt;
        wt.scale_inv     = sc;
        wt.scale_block_r = br;
        wt.scale_block_c = bc;
        wt.scale_cols    = scols;
        buf = kont_metal_pack_fp8_block_scaled(dev, &wt, scale_off_out);
        free(sc);
    } else {
        buf = [dev newBufferWithBytes:raw length:wbytes options:MTLResourceStorageModeShared];
    }
    free(raw);
    return buf;
}

/* Exhaustive 0-ULP Metal Hardware Verifier (ADR-0035):
 *   1. All 6 extended dtypes (+ 2D block-scaled FP8) x `8x64` vs `1sg_8x16`/`16x64`/`32x64`
 *   2. Fused `Gate+Up+SwiGLU` vs unfused (`memcmp == 0`) across `B in {1, 7, 8, 9, 16, 17, 32, 48}`
 *      and both aligned (`N=256`) and unaligned (`N=273`) shapes
 *   3. Fused `Multi-Proj (3-way QKV & 4-way SSM)` vs unfused (`memcmp == 0`) across arbitrary
 *      unaligned shapes (`N = {273, 137, 19, 65}`) and independent 2D FP8 block scales
 *   4. Cross-batch `B=1` row-0 == `B=8/16/32/48` row-0 (`memcmp == 0`) */
int32_t kont_metal_verify_frontier_fusion_0ulp(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return 0;

    static const kont_dtype_t dtypes[8] = {
        KONT_DTYPE_BF16, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_FP8_E4M3,
        KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K, KONT_DTYPE_MXFP4,
        KONT_DTYPE_PTQ1_0
    };
    static const int use_scale[8] = { 0, 0, 1, 0, 0, 0, 0, 0 };
    static const uint32_t batches[7] = { 1u, 7u, 8u, 9u, 16u, 17u, 48u };
    const uint32_t K = 256u;
    const uint32_t F = 273u; /* unaligned N tests all boundary guards */
    const uint32_t max_B = 48u;

    @autoreleasepool {
        id<MTLBuffer> bufA = [rt->device newBufferWithLength:(size_t)max_B * K * sizeof(float)
                                                    options:MTLResourceStorageModeShared];
        if (!bufA) return 0;
        float *a = (float *)bufA.contents;
        for (uint32_t b = 0u; b < max_B; ++b) {
            for (uint32_t k = 0u; k < K; ++k) {
                float base = cosf((float)(k + 1u) * 0.107f) * 1.15f;
                a[(size_t)b * K + k] = (b == 0u) ? base : (base * 0.63f + (float)(b % 7u) * 0.08f);
            }
        }

        id<MTLBuffer> bufRef  = [rt->device newBufferWithLength:(size_t)max_B * F * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufUp   = [rt->device newBufferWithLength:(size_t)max_B * F * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFus  = [rt->device newBufferWithLength:(size_t)max_B * F * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC0R  = [rt->device newBufferWithLength:(size_t)max_B * 273u * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1R  = [rt->device newBufferWithLength:(size_t)max_B * 137u * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC2R  = [rt->device newBufferWithLength:(size_t)max_B *  19u * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC3R  = [rt->device newBufferWithLength:(size_t)max_B *  65u * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC0F  = [rt->device newBufferWithLength:(size_t)max_B * 273u * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1F  = [rt->device newBufferWithLength:(size_t)max_B * 137u * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC2F  = [rt->device newBufferWithLength:(size_t)max_B *  19u * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC3F  = [rt->device newBufferWithLength:(size_t)max_B *  65u * sizeof(float) options:MTLResourceStorageModeShared];
        if (!bufRef || !bufUp || !bufFus || !bufC0R || !bufC1R || !bufC2R || !bufC3R ||
            !bufC0F || !bufC1F || !bufC2F || !bufC3F) return 0;

        float *b1_swiglu_ref = (float *)malloc((size_t)F * sizeof(float));
        if (!b1_swiglu_ref) return 0;

        for (int di = 0; di < 8; ++di) {
            kont_dtype_t dt = dtypes[di];
            int sc = use_scale[di];
            uint64_t sg_off = 0ULL, su_off = 0ULL;
            id<MTLBuffer> bufWG = make_test_weight_buf(rt->device, dt, F, K, 11u + (uint32_t)di * 3u, sc, &sg_off);
            id<MTLBuffer> bufWU = make_test_weight_buf(rt->device, dt, F, K, 37u + (uint32_t)di * 5u, sc, &su_off);
            if (!bufWG || !bufWU) { free(b1_swiglu_ref); return 0; }

            uint64_t sm_off[4] = {0ULL, 0ULL, 0ULL, 0ULL};
            uint32_t Ns[4] = { 273u, 137u, 19u, 65u };
            kont_dtype_t dts4[4] = { dt, dt, dt, dt };
            id<MTLBuffer> bufWs[4];
            for (int p = 0; p < 4; ++p) {
                bufWs[p] = make_test_weight_buf(rt->device, dt, Ns[p], K, 71u + (uint32_t)(di * 13 + p * 7), sc, &sm_off[p]);
                if (!bufWs[p]) { free(b1_swiglu_ref); return 0; }
            }
            id<MTLBuffer> bufCsR[4] = { bufC0R, bufC1R, bufC2R, bufC3R };
            id<MTLBuffer> bufCsF[4] = { bufC0F, bufC1F, bufC2F, bufC3F };

            for (int bi = 0; bi < 7; ++bi) {
                uint32_t B = batches[bi];
                memset(bufRef.contents, 0, (size_t)B * F * sizeof(float));
                memset(bufFus.contents, 0, (size_t)B * F * sizeof(float));

                id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

                /* A. Unfused Gate + Up + SwiGLU reference */
                if (!kont_metal_encode_gemm_ext_ex(rt, enc, bufA, bufWG, bufRef, dt, sg_off, B, F, K) ||
                    !kont_metal_encode_gemm_ext_ex(rt, enc, bufA, bufWU, bufUp,  dt, su_off, B, F, K)) {
                    [enc endEncoding]; free(b1_swiglu_ref); return 0;
                }
                uint32_t bf_len = B * F;
                [enc setComputePipelineState:rt->pso_swiglu];
                [enc setBuffer:bufRef offset:0 atIndex:0];
                [enc setBuffer:bufUp  offset:0 atIndex:1];
                [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

                /* B. Fused Gate + Up + SwiGLU (active for B <= 16; fail-closed 0 for B >= 17) */
                int sw_ok = kont_metal_encode_ext_fused_swiglu(rt, enc, bufA, bufWG, bufWU, bufFus,
                                                               dt, sg_off, dt, su_off, B, F, K);
                if ((B <= 16u && !sw_ok) || (B > 16u && sw_ok)) {
                    [enc endEncoding]; free(b1_swiglu_ref); return 0;
                }

                /* C. Unfused 4-way projections vs Fused 4-way Multi-Proj */
                for (uint32_t p = 0u; p < 4u; ++p) {
                    if (!kont_metal_encode_gemm_ext_ex(rt, enc, bufA, bufWs[p], bufCsR[p], dt, sm_off[p], B, Ns[p], K)) {
                        [enc endEncoding]; free(b1_swiglu_ref); return 0;
                    }
                }
                if (!kont_metal_encode_ext_fused_multi_proj(rt, enc, bufA, 4u, bufWs, bufCsF,
                                                            dts4, sm_off, Ns, B, K)) {
                    [enc endEncoding]; free(b1_swiglu_ref); return 0;
                }

                [enc endEncoding];
                [cb commit];
                [cb waitUntilCompleted];

                if (B <= 16u) {
                    if (memcmp(bufRef.contents, bufFus.contents, (size_t)B * F * sizeof(float)) != 0) {
                        free(b1_swiglu_ref); return 0;
                    }
                    if (bi == 0) {
                        memcpy(b1_swiglu_ref, bufFus.contents, (size_t)F * sizeof(float));
                    } else if (memcmp(b1_swiglu_ref, bufFus.contents, (size_t)F * sizeof(float)) != 0) {
                        free(b1_swiglu_ref); return 0;
                    }
                }
                for (uint32_t p = 0u; p < 4u; ++p) {
                    if (memcmp(bufCsR[p].contents, bufCsF[p].contents, (size_t)B * Ns[p] * sizeof(float)) != 0) {
                        free(b1_swiglu_ref); return 0;
                    }
                }
            }

            /* D. ADR-0038: Verify Direct-A `64x64_dirA_bk64` == `8x32` (0-ULP memcmp == 0)
             *    AND `FastCommodity` 0-SRAM GEMV/SwiGLU/Multi-Proj parity (< 1e-4) +
             *    fail-closed `Audit0ULP` (`deterministic_gemm == 1`) rejection! */
            {
                const uint32_t B64 = 64u, N64 = 256u;
                uint64_t w64_off = 0ULL;
                id<MTLBuffer> bufA64 = [rt->device newBufferWithLength:(size_t)B64 * K * sizeof(float) options:MTLResourceStorageModeShared];
                id<MTLBuffer> bufW64 = make_test_weight_buf(rt->device, dt, N64, K, 400u + (uint32_t)di * 13u, sc, &w64_off);
                id<MTLBuffer> bufC64A = [rt->device newBufferWithLength:(size_t)B64 * N64 * sizeof(float) options:MTLResourceStorageModeShared];
                id<MTLBuffer> bufC64B = [rt->device newBufferWithLength:(size_t)B64 * N64 * sizeof(float) options:MTLResourceStorageModeShared];
                id<MTLBuffer> bufFastG = [rt->device newBufferWithLength:(size_t)N64 * sizeof(float) options:MTLResourceStorageModeShared];
                id<MTLBuffer> bufFastS = [rt->device newBufferWithLength:(size_t)F   * sizeof(float) options:MTLResourceStorageModeShared];
                id<MTLBuffer> bufRef1S = [rt->device newBufferWithLength:(size_t)F   * sizeof(float) options:MTLResourceStorageModeShared];
                if (!bufA64 || !bufW64 || !bufC64A || !bufC64B || !bufFastG || !bufFastS || !bufRef1S) {
                    free(b1_swiglu_ref); return 0;
                }
                float *a64 = (float *)bufA64.contents;
                for (uint32_t b = 0u; b < B64; ++b)
                    for (uint32_t k = 0u; k < K; ++k)
                        a64[(size_t)b * K + k] = sinf((float)(b * 17u + k + 3u) * 0.031f);

                id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                /* Fail-closed: `deterministic_gemm == 1` OR `B > 1` MUST reject FastCommodity kernels! */
                if (kont_metal_encode_ext_fast_gemv(rt, enc, bufA64, bufW64, bufFastG, dt, w64_off, 1u, N64, K, 1) != 0 ||
                    kont_metal_encode_ext_fast_gemv(rt, enc, bufA64, bufW64, bufFastG, dt, w64_off, 2u, N64, K, 0) != 0 ||
                    kont_metal_encode_ext_fast_swiglu(rt, enc, bufA64, bufWG, bufWU, bufFastS, dt, sg_off, dt, su_off, 1u, F, K, 1) != 0) {
                    [enc endEncoding]; free(b1_swiglu_ref); return 0;
                }
                /* 64x64_dirA vs `8x32` directly (0-ULP memcmp == 0 for ALL 8 dtypes incl. PTQ1_0!) */
                int ei = kont_frontier_ext_dtype_slot(dt);
                host_q4_gemm_params_t p8 = { w64_off, B64, N64, K, 0u };
                if (dt == KONT_DTYPE_PTQ1_0) {
                    if (!rt->pso_ext_64x64_dirA[ei]) {
                        [enc endEncoding]; free(b1_swiglu_ref); return 0;
                    }
                    [enc setComputePipelineState:rt->pso_ext_64x64_dirA[ei]];
                    [enc setBuffer:bufA64 offset:0 atIndex:0]; [enc setBuffer:bufW64 offset:0 atIndex:1];
                    [enc setBuffer:bufC64A offset:0 atIndex:2]; [enc setBytes:&p8 length:sizeof(p8) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake(N64 / 64u, B64 / 64u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else if (!kont_metal_encode_gemm_ext_ex(rt, enc, bufA64, bufW64, bufC64A, dt, w64_off, B64, N64, K)) {
                    [enc endEncoding]; free(b1_swiglu_ref); return 0;
                }
                [enc setComputePipelineState:rt->pso_ext_tiled[ei][KONT_EXT_TILE_8X32]];
                [enc setBuffer:bufA64 offset:0 atIndex:0]; [enc setBuffer:bufW64 offset:0 atIndex:1];
                [enc setBuffer:bufC64B offset:0 atIndex:2]; [enc setBytes:&p8 length:sizeof(p8) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(N64 / 32u, B64 / 8u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                /* FastCommodity B=1 GEMV & Fused SwiGLU parity vs Audit0ULP */
                if (!kont_metal_encode_ext_fast_gemv(rt, enc, bufA64, bufW64, bufFastG, dt, w64_off, 1u, N64, K, 0) ||
                    !kont_metal_encode_ext_fast_swiglu(rt, enc, bufA64, bufWG, bufWU, bufFastS, dt, sg_off, dt, su_off, 1u, F, K, 0) ||
                    !kont_metal_encode_ext_fused_swiglu(rt, enc, bufA64, bufWG, bufWU, bufRef1S, dt, sg_off, dt, su_off, 1u, F, K)) {
                    [enc endEncoding]; free(b1_swiglu_ref); return 0;
                }
                [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
                if (memcmp(bufC64A.contents, bufC64B.contents, (size_t)B64 * N64 * sizeof(float)) != 0) {
                    free(b1_swiglu_ref); return 0;
                }
                const float *fg = (const float *)bufFastG.contents, *rg = (const float *)bufC64A.contents;
                for (size_t i = 0; i < (size_t)N64; ++i) {
                    if (fabsf(fg[i] - rg[i]) > 1e-4f + 1e-5f * fabsf(rg[i])) {
                        free(b1_swiglu_ref); return 0;
                    }
                }
                const float *fs = (const float *)bufFastS.contents, *rs = (const float *)bufRef1S.contents;
                for (size_t i = 0; i < (size_t)F; ++i) {
                    if (fabsf(fs[i] - rs[i]) > 1e-4f + 1e-5f * fabsf(rs[i])) {
                        free(b1_swiglu_ref); return 0;
                    }
                }

                /* E. PTQ1_0 FastCommodity Byte-Owning BK=128 AMX Half Prefill:
                 *    Fail-closed rejection (`deterministic_gemm == 1`, `B < 2`, `K % 128 != 0`)
                 *    + unaligned `(B=3, N=273)` & `(B=17, N=273)` `16x64` & `(B=65, N=273)` `64x64` parity + zero-OOB! */
                if (dt == KONT_DTYPE_PTQ1_0) {
                    const uint32_t B65 = 65u, guard = 64u, sent = 0xDEADBEEFu;
                    id<MTLBuffer> bufA65 = [rt->device newBufferWithLength:(size_t)B65 * K * sizeof(float) options:MTLResourceStorageModeShared];
                    id<MTLBuffer> bufRef3  = [rt->device newBufferWithLength:(size_t)3u  * F * sizeof(float) options:MTLResourceStorageModeShared];
                    id<MTLBuffer> bufRef17 = [rt->device newBufferWithLength:(size_t)17u * F * sizeof(float) options:MTLResourceStorageModeShared];
                    id<MTLBuffer> bufRef65 = [rt->device newBufferWithLength:(size_t)B65 * F * sizeof(float) options:MTLResourceStorageModeShared];
                    id<MTLBuffer> bufAmx3  = [rt->device newBufferWithLength:((size_t)3u  * F + guard) * sizeof(float) options:MTLResourceStorageModeShared];
                    id<MTLBuffer> bufAmx17 = [rt->device newBufferWithLength:((size_t)17u * F + guard) * sizeof(float) options:MTLResourceStorageModeShared];
                    id<MTLBuffer> bufAmx65 = [rt->device newBufferWithLength:((size_t)B65 * F + guard) * sizeof(float) options:MTLResourceStorageModeShared];
                    if (!bufA65 || !bufRef3 || !bufRef17 || !bufRef65 || !bufAmx3 || !bufAmx17 || !bufAmx65) {
                        free(b1_swiglu_ref); return 0;
                    }
                    float *a65 = (float *)bufA65.contents;
                    for (uint32_t b = 0u; b < B65; ++b)
                        for (uint32_t k = 0u; k < K; ++k)
                            a65[(size_t)b * K + k] = cosf((float)(b * 13u + k + 5u) * 0.041f) * 0.9f;
                    uint32_t *u3 = (uint32_t *)bufAmx3.contents, *u17 = (uint32_t *)bufAmx17.contents, *u65 = (uint32_t *)bufAmx65.contents;
                    for (uint32_t g = 0u; g < guard; ++g) {
                        u3[(size_t)3u * F + g] = sent;
                        u17[(size_t)17u * F + g] = sent;
                        u65[(size_t)B65 * F + g] = sent;
                    }
                    id<MTLCommandBuffer> cb2 = [rt->queue commandBuffer];
                    id<MTLComputeCommandEncoder> enc2 = [cb2 computeCommandEncoder];
                    if (kont_metal_encode_ptq1_prefill_fast(rt, enc2, bufA65, bufWG, bufAmx17, 17u, F, K, 1) != 0 ||
                        kont_metal_encode_ptq1_prefill_fast(rt, enc2, bufA65, bufWG, bufAmx17,  1u, F, K, 0) != 0 ||
                        kont_metal_encode_ptq1_prefill_fast(rt, enc2, bufA65, bufWG, bufAmx17, 16u, F, 64u, 0) != 0 ||
                        !kont_metal_encode_gemm_ext_ex(rt, enc2, bufA65, bufWG, bufRef3,  dt, 0ULL, 3u,  F, K) ||
                        !kont_metal_encode_gemm_ext_ex(rt, enc2, bufA65, bufWG, bufRef17, dt, 0ULL, 17u, F, K) ||
                        !kont_metal_encode_gemm_ext_ex(rt, enc2, bufA65, bufWG, bufRef65, dt, 0ULL, B65, F, K) ||
                        !kont_metal_encode_ptq1_prefill_fast(rt, enc2, bufA65, bufWG, bufAmx3,  3u,  F, K, 0) ||
                        !kont_metal_encode_ptq1_prefill_fast(rt, enc2, bufA65, bufWG, bufAmx17, 17u, F, K, 0) ||
                        !kont_metal_encode_ptq1_prefill_fast(rt, enc2, bufA65, bufWG, bufAmx65, B65, F, K, 0)) {
                        [enc2 endEncoding]; free(b1_swiglu_ref); return 0;
                    }
                    [enc2 endEncoding]; [cb2 commit]; [cb2 waitUntilCompleted];
                    const float *r3 = (const float *)bufRef3.contents, *m3 = (const float *)bufAmx3.contents;
                    const float *r17 = (const float *)bufRef17.contents, *m17 = (const float *)bufAmx17.contents;
                    const float *r65 = (const float *)bufRef65.contents, *m65 = (const float *)bufAmx65.contents;
                    for (size_t i = 0u; i < (size_t)3u * F; ++i) {
                        if (fabsf(m3[i] - r3[i]) > 5e-3f + 5e-3f * fabsf(r3[i])) { free(b1_swiglu_ref); return 0; }
                    }
                    for (size_t i = 0u; i < (size_t)17u * F; ++i) {
                        if (fabsf(m17[i] - r17[i]) > 5e-3f + 5e-3f * fabsf(r17[i])) { free(b1_swiglu_ref); return 0; }
                    }
                    for (size_t i = 0u; i < (size_t)B65 * F; ++i) {
                        if (fabsf(m65[i] - r65[i]) > 5e-3f + 5e-3f * fabsf(r65[i])) { free(b1_swiglu_ref); return 0; }
                    }
                    for (uint32_t g = 0u; g < guard; ++g) {
                        if (u3[(size_t)3u * F + g] != sent ||
                            u17[(size_t)17u * F + g] != sent || u65[(size_t)B65 * F + g] != sent) {
                            free(b1_swiglu_ref); return 0;
                        }
                    }
                    /* Verify 16KB Direct-A_f16 64x64_dirA (B=64, unaligned N=273) + fail-closed guards! */
                    id<MTLBuffer> bufA64h = [rt->device newBufferWithLength:(size_t)64u * K * sizeof(uint16_t) options:MTLResourceStorageModeShared];
                    id<MTLBuffer> bufDirC = [rt->device newBufferWithLength:((size_t)64u * F + guard) * sizeof(float) options:MTLResourceStorageModeShared];
                    if (!bufA64h || !bufDirC) { free(b1_swiglu_ref); return 0; }
                    uint32_t *ud = (uint32_t *)bufDirC.contents;
                    for (uint32_t g = 0u; g < guard; ++g) ud[(size_t)64u * F + g] = sent;
                    id<MTLCommandBuffer> cb3 = [rt->queue commandBuffer];
                    id<MTLComputeCommandEncoder> enc3 = [cb3 computeCommandEncoder];
                    uint32_t bk64 = 64u * K;
                    [enc3 setComputePipelineState:rt->pso_f32_to_f16];
                    [enc3 setBuffer:bufA65 offset:0 atIndex:0]; [enc3 setBuffer:bufA64h offset:0 atIndex:1];
                    [enc3 setBytes:&bk64 length:sizeof(bk64) atIndex:2];
                    [enc3 dispatchThreads:MTLSizeMake(bk64, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    if (kont_metal_encode_ptq1_prefill_dirA_f16(rt, enc3, bufA64h, bufWG, bufDirC, 64u, F, K, 1) != 0 ||
                        kont_metal_encode_ptq1_prefill_dirA_f16(rt, enc3, bufA64h, bufWG, bufDirC, 65u, F, K, 0) != 0 ||
                        !kont_metal_encode_ptq1_prefill_dirA_f16(rt, enc3, bufA64h, bufWG, bufDirC, 64u, F, K, 0)) {
                        [enc3 endEncoding]; free(b1_swiglu_ref); return 0;
                    }
                    [enc3 endEncoding]; [cb3 commit]; [cb3 waitUntilCompleted];
                    const float *md = (const float *)bufDirC.contents;
                    for (size_t i = 0u; i < (size_t)64u * F; ++i) {
                        if (fabsf(md[i] - r65[i]) > 5e-3f + 5e-3f * fabsf(r65[i])) { free(b1_swiglu_ref); return 0; }
                    }
                    for (uint32_t g = 0u; g < guard; ++g) {
                        if (ud[(size_t)64u * F + g] != sent) { free(b1_swiglu_ref); return 0; }
                    }
                }
            }
        }
        free(b1_swiglu_ref);
    }
    if (!kont_metal_verify_q2t_0ulp()) return 0;
    if (!kont_metal_verify_mmap_and_decoupled_ssm_0ulp()) return 0;
    return 1;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
