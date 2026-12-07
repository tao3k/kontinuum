/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Unified Hybrid-SSM Metal Linear & Fused-Projection Dispatch (`INV-UNIFIED-LINEAR-DISPATCH`).
 * Guarantees that Hybrid-SSM (`qwen35` / `OpenJEV-4B` / `Ternary-27B`) executes the exact same
 * ADR-0038 `FastCommodity` `B=1` zero-SRAM GEMV / Fused-SwiGLU / Fused-Multi-Proj kernels and
 * `B>=2` FP16 AMX Q4_0 kernels as Dense GQA (`metal_exec.m`), while keeping `Audit0ULP` 100%
 * bit-exact fail-closed.
 */

#ifndef KONT_METAL_HYBRID_LINEAR_DISPATCH_H
#define KONT_METAL_HYBRID_LINEAR_DISPATCH_H

static inline int hybrid_fast_b1_allowed(const metal_hybrid_layer_env_t *e) {
    return (e->B == 1u && kont_dag_metal_fast_b1_allowed(&e->mc->active_dag, e->deterministic_gemm));
}

static inline int encode_hybrid_q4_amx_fp16(const metal_hybrid_layer_env_t *e,
                                            id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                            id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K) {
    kont_metal_runtime_t *rt = e->rt;
    if (e->deterministic_gemm || B < 2u || !rt->pso_gemm_q4_8x32) return 0;
    id<MTLComputeCommandEncoder> enc = e->enc;
    host_q4_gemm_params_t p = { (uint64_t)kont_q4_qs_bytes(N, K), B, N, K, 0u };
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    id<MTLComputePipelineState> pso = rt->pso_gemm_q4_32x64;
    uint32_t gx = (N + 63u) / 64u, gy = (B + 31u) / 32u, tgx = 128u;
    if ((N <= 512u && B <= 128u) || (N <= 2048u && B <= 24u) || (N > 2048u && B <= 8u)) {
        pso = rt->pso_gemm_q4_8x32;
        gx = (N + 31u) / 32u; gy = (B + 7u) / 8u; tgx = 128u;
    } else if ((N <= 2048u && B <= 32u) || (N > 2048u && B <= 16u)) {
        pso = rt->pso_gemm_q4_16x64;
        gx = (N + 63u) / 64u; gy = (B + 15u) / 16u; tgx = 128u;
    } else if ((N <= 2048u && K >= 4096u) || (N > 2048u && B > 32u)) {
        pso = rt->pso_gemm_q4_64x64;
        gx = (N + 63u) / 64u; gy = (B + 63u) / 64u; tgx = 256u;
    }
    if (!pso) return 0;
    [enc setComputePipelineState:pso];
    [enc dispatchThreadgroups:MTLSizeMake(gx, gy, 1) threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
    return 1;
}

static inline int encode_hybrid_f32_to_f16(const metal_hybrid_layer_env_t *e,
                                           id<MTLBuffer> bufA, uint32_t B, uint32_t K) {
    if (!kont_dag_metal_ptq1_amx_allowed(&e->mc->active_dag, e->deterministic_gemm)) return 0;
    int b_pad = kont_metal_q2t_f32_to_f16_pad(e->rt, e->mc, e->enc, bufA, B, K, e->deterministic_gemm);
    if (b_pad > 0) return b_pad;
    if (B < 64u || (B & 63u) != 0u || !e->mc->buf_A_f16 ||
        e->mc->buf_A_f16.length < (size_t)B * K * sizeof(uint16_t)) return 0;
    kont_metal_encode_elemwise_buf2(e->enc, e->rt->pso_f32_to_f16, bufA, e->mc->buf_A_f16, B * K);
    return (int)B;
}

static inline void encode_hybrid_gemm_f16a(const metal_hybrid_layer_env_t *e,
                                           id<MTLBuffer> bufA, int a_is_f16_ready,
                                           id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                           kont_dtype_t w_dt, uint64_t scale_off,
                                           uint32_t B, uint32_t N, uint32_t K) {
    if (w_dt == KONT_DTYPE_PTQ1_0) {
        if (kont_metal_q2t_encode_gemm_f16a_off(e->rt, e->mc, e->enc, bufA, a_is_f16_ready,
                                                bufW, w_off, bufC, B, N, K, e->deterministic_gemm)) {
            return;
        }
        if (w_off == 0ULL) bufW = kont_metal_q2t_resolve_raw_ptq1(e->mc, bufW, N, K);
        if (kont_dag_metal_ptq1_amx_allowed(&e->mc->active_dag, e->deterministic_gemm)) {
            if (a_is_f16_ready &&
                kont_metal_encode_ptq1_prefill_dirA_f16_off(e->rt, e->enc, e->mc->buf_A_f16, bufW, w_off, bufC, B, N, K, e->deterministic_gemm)) {
                return;
            }
            if (B >= 5u && kont_metal_encode_ptq1_prefill_fast_off(e->rt, e->enc, bufA, bufW, w_off, bufC, B, N, K, e->deterministic_gemm)) {
                return;
            }
        }
    }
    if (B == 1u && kont_dag_metal_fast_b1_allowed(&e->mc->active_dag, e->deterministic_gemm) &&
        (kont_dtype_matrix_caps(w_dt) & KONT_DCAP_FAST_B1_GEMV) != 0u &&
        kont_metal_encode_ext_fast_gemv_off(e->rt, e->enc, bufA, bufW, w_off, bufC,
                                            w_dt, scale_off, B, N, K, e->deterministic_gemm)) {
        return;
    }
    if (w_dt == KONT_DTYPE_Q4_0 && encode_hybrid_q4_amx_fp16(e, bufA, bufW, w_off, bufC, B, N, K)) {
        return;
    }
    kont_metal_encode_dense_amx_8dt_off(e->rt, e->mc, e->enc, bufA, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
}

static inline void encode_hybrid_gemm(const metal_hybrid_layer_env_t *e,
                                      id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                      kont_dtype_t w_dt, uint64_t scale_off,
                                      uint32_t B, uint32_t N, uint32_t K) {
    int f16_ok = (w_dt == KONT_DTYPE_PTQ1_0 && B >= 2u &&
                  kont_dag_metal_ptq1_amx_allowed(&e->mc->active_dag, e->deterministic_gemm) &&
                  (kont_metal_q2t_lookup_off(e->mc, bufW, w_off, N, K, NULL) != nil || (B >= 64u && (B & 63u) == 0u)))
               ? encode_hybrid_f32_to_f16(e, bufA, B, K) : 0;
    encode_hybrid_gemm_f16a(e, bufA, f16_ok, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
}

static inline int encode_hybrid_multi_proj(const metal_hybrid_layer_env_t *e,
                                           id<MTLBuffer> bufA, uint32_t n_projs,
                                           id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                           id<MTLBuffer> const *bufCs,
                                           const kont_dtype_t *dts, const uint64_t *scale_offs,
                                           const uint32_t *Ns, uint32_t K) {
    if (hybrid_fast_b1_allowed(e) &&
        (kont_dtype_matrix_caps(dts[0]) & KONT_DCAP_FAST_B1_MULTI) != 0u &&
        kont_metal_encode_ext_fast_multi_proj_off(e->rt, e->enc, bufA, n_projs, bufWs, w_offs, bufCs,
                                                  dts, scale_offs, Ns, e->B, K, e->deterministic_gemm)) {
        return 1;
    }
    return kont_metal_encode_ext_fused_multi_proj_off(e->rt, e->enc, bufA, n_projs, bufWs, w_offs, bufCs,
                                                      dts, scale_offs, Ns, e->B, K);
}

static inline int encode_hybrid_fast_or_fused_swiglu(const metal_hybrid_layer_env_t *e,
                                                     id<MTLBuffer> bufA,
                                                     id<MTLBuffer> bufWGate, uint64_t gate_off,
                                                     id<MTLBuffer> bufWUp,   uint64_t up_off,
                                                     id<MTLBuffer> bufHB,
                                                     kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                     kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                     uint32_t F, uint32_t H) {
    if (gate_dt != up_dt || gate_dt == KONT_DTYPE_PTQ1_0) return 0;
    if (hybrid_fast_b1_allowed(e) &&
        (kont_dtype_matrix_caps(gate_dt) & KONT_DCAP_FAST_B1_SWIGLU) != 0u &&
        kont_metal_encode_ext_fast_swiglu_off(e->rt, e->enc, bufA, bufWGate, gate_off, bufWUp, up_off, bufHB,
                                              gate_dt, gate_scale_off, up_dt, up_scale_off,
                                              e->B, F, H, e->deterministic_gemm)) {
        return 1;
    }
    if (kont_metal_encode_ext_fused_swiglu_off(e->rt, e->enc, bufA, bufWGate, gate_off, bufWUp, up_off, bufHB,
                                               gate_dt, gate_scale_off, up_dt, up_scale_off, e->B, F, H)) {
        return 1;
    }
    if (gate_off == 0ULL && up_off == 0ULL) {
        return kont_metal_encode_fused_gate_up_swiglu_ex(e->rt, e->enc, bufA, bufWGate, bufWUp, bufHB,
                                                         gate_dt, gate_scale_off, up_dt, up_scale_off, e->B, F, H);
    }
    return 0;
}

#endif /* KONT_METAL_HYBRID_LINEAR_DISPATCH_H */
