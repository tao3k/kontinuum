/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 5 (Track 2): Apple Silicon Metal Quantized Linear GEMV,
 * Single-CommandBuffer Fused Routed MoE Dispatch, and Zero-Copy Whole-File
 * GGUF `mmap` Weight Resolution for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`).
 *
 * Uses ONLY the single-source C4-Tile certified PSOs compiled from
 * `kernel/tile-pipeline/qwen4-moe-ast.ss` (`fastMathEnabled = NO`, 0 B SRAM,
 * zero hand-written shaders, zero env lookups).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

#include "kont_qwen4_engine.h"
#include "metal_qwen4_internal.h"

/* =========================================================================
 * 1. Row-Stride Traits & Persistent Scratch Management
 * ========================================================================= */

static uint32_t q4_row_stride_bytes(uint32_t dtype, uint32_t K) {
    if (K == 0u) return 0u;
    switch (dtype) {
        case 0u: /* KONT_DTYPE_F32 */
            return (K <= UINT32_MAX / 4u) ? (K * 4u) : 0u;
        case 1u: /* KONT_DTYPE_F16 */
        case 3u: /* KONT_DTYPE_BF16 */
            return (K <= UINT32_MAX / 2u) ? (K * 2u) : 0u;
        case 2u: /* KONT_DTYPE_Q4_0: GGML interleaved 18 B / 32 elems */
            if ((K & 31u) != 0u) return 0u;
            return ((K >> 5u) <= UINT32_MAX / 18u) ? ((K >> 5u) * 18u) : 0u;
        case 10u: /* KONT_DTYPE_MXFP4: OCP Microscaling 17 B / 32 elems */
            if ((K & 31u) != 0u) return 0u;
            return ((K >> 5u) <= UINT32_MAX / 17u) ? ((K >> 5u) * 17u) : 0u;
        default:
            return 0u;
    }
}

id<MTLBuffer> kont_metal_qwen4_ensure_scratch(kont_metal_qwen4_ext_t *ext,
                                              id<MTLBuffer> __strong *slot,
                                              size_t *cap, size_t need_bytes,
                                              int count_alloc) {
    if (!ext || !ext->device || !slot || !cap || need_bytes == 0u) return nil;
    if (*slot && *cap >= need_bytes) return *slot;
    size_t nc = (*cap > 0u) ? *cap : 256u;
    while (nc < need_bytes) {
        if (nc > (SIZE_MAX / 2u)) { nc = need_bytes; break; }
        nc *= 2u;
    }
    id<MTLBuffer> nb = [ext->device newBufferWithLength:nc options:MTLResourceStorageModeShared];
    if (!nb) return nil;
    *slot = nb;
    *cap = nc;
    if (count_alloc) (void)__atomic_add_fetch(&ext->per_step_buf_allocs, 1ULL, __ATOMIC_RELAXED);
    return nb;
}

static size_t q4_max_sz(size_t a, size_t b) { return (a > b) ? a : b; }

/* =========================================================================
 * 2. Whole-File Zero-Copy GGUF `mmap` Wrapping & Scratch Pre-Allocation
 * ========================================================================= */

void kont_metal_qwen4_quant_init(kont_metal_qwen4_ext_t *ext, kont_qwen4_model_t *qm) {
    if (!ext || !ext->device || !qm) return;
    @autoreleasepool {
        const void *base = NULL;
        size_t bytes = 0u;
        if (kont_qwen4_model_mmap_backing(qm, &base, &bytes) && base && bytes > 0u) {
            const long psz_l = sysconf(_SC_PAGESIZE);
            const size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
            if ((((uintptr_t)base) & (psz - 1u)) == 0u && bytes <= SIZE_MAX - (psz - 1u)) {
                const size_t aligned_len = (bytes + psz - 1u) & ~(psz - 1u);
                const size_t max_len = (size_t)[ext->device maxBufferLength];
                if (max_len == 0u || aligned_len <= max_len) {
                    id<MTLBuffer> mb = [ext->device newBufferWithBytesNoCopy:(void *)base
                                                                      length:aligned_len
                                                                     options:MTLResourceStorageModeShared
                                                                 deallocator:nil];
                    if (mb) {
                        ext->buf_gguf_mmap = mb;
                        ext->mmap_base = (const uint8_t *)base;
                        ext->mmap_bytes = bytes;
                        ext->gguf_mmap_zero_copy = 1u;
                    }
                }
            }
        }

        const kont_qwen4_config_t *cfg = kont_qwen4_model_config(qm);
        if (!cfg) return;
        const size_t H      = (size_t)cfg->hidden_dim;
        const size_t V      = (size_t)cfg->vocab_size;
        const size_t E      = (size_t)cfg->n_routed_experts;
        const size_t top_k  = cfg->n_experts_per_tok ? (size_t)cfg->n_experts_per_tok : 1u;
        const size_t mf     = (size_t)cfg->moe_ffn_dim;
        const size_t sf     = (size_t)cfg->shared_ffn_dim;
        const size_t qd     = (size_t)cfg->n_q_heads * (size_t)cfg->head_dim;
        const size_t kvd    = (size_t)cfg->n_kv_heads * (size_t)cfg->head_dim;
        const size_t iqk    = (size_t)(cfg->qsa_idx_heads + 1u) * (size_t)cfg->qsa_idx_dim;
        const size_t vd     = (size_t)cfg->gdn_n_v_heads * (size_t)cfg->gdn_head_dim;
        const size_t qkv_d  = (size_t)(2u * cfg->gdn_n_k_heads + cfg->gdn_n_v_heads) * (size_t)cfg->gdn_head_dim;
        const size_t ple_in = (cfg->ple_layer_id >= 0)
            ? ((size_t)KONT_QWEN4_PLE_TOTAL_HEADS * (size_t)cfg->ple_head_dim) : 0u;

        size_t max_k = q4_max_sz(2u * H, 64u);
        max_k = q4_max_sz(max_k, ple_in);
        max_k = q4_max_sz(max_k, qd);
        max_k = q4_max_sz(max_k, vd);
        max_k = q4_max_sz(max_k, q4_max_sz(mf, sf));

        size_t max_n = q4_max_sz(V, q4_max_sz(H, 64u));
        max_n = q4_max_sz(max_n, q4_max_sz(2u * qd, kvd));
        max_n = q4_max_sz(max_n, q4_max_sz(iqk, qkv_d));
        max_n = q4_max_sz(max_n, q4_max_sz(vd, E));
        max_n = q4_max_sz(max_n, q4_max_sz(mf, sf));

        const size_t act_elems = q4_max_sz(top_k * mf, 16u);
        const size_t tk_elems  = q4_max_sz(top_k, 16u);

        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_x,   &ext->cap_lin_x,   max_k * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_out, &ext->cap_lin_out, max_n * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_act, &ext->cap_moe_act, act_elems * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_ids, &ext->cap_moe_ids, tk_elems * sizeof(uint32_t), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_w,   &ext->cap_moe_w,   tk_elems * sizeof(float), 0);
    }
}

void kont_metal_qwen4_quant_destroy(kont_metal_qwen4_ext_t *ext) {
    if (!ext) return;
    ext->buf_gguf_mmap = nil;
    ext->buf_lin_x     = nil;
    ext->buf_lin_out   = nil;
    ext->buf_moe_act   = nil;
    ext->buf_moe_ids   = nil;
    ext->buf_moe_w     = nil;
    ext->mmap_base     = NULL;
    ext->mmap_bytes    = 0u;
    ext->gguf_mmap_zero_copy = 0u;
    ext->cap_lin_x = ext->cap_lin_out = ext->cap_moe_act = ext->cap_moe_ids = ext->cap_moe_w = 0u;
}

void kont_metal_qwen4_ext_quant_stats(const kont_metal_qwen4_ext_t *ext,
                                      uint64_t *out_quant_mv, uint64_t *out_moe_fused,
                                      uint8_t *out_gguf_zero_copy) {
    if (out_quant_mv) {
        *out_quant_mv = ext ? __atomic_load_n(&ext->gpu_quant_matvec_dispatches, __ATOMIC_RELAXED) : 0ULL;
    }
    if (out_moe_fused) {
        *out_moe_fused = ext ? __atomic_load_n(&ext->gpu_moe_fused_dispatches, __ATOMIC_RELAXED) : 0ULL;
    }
    if (out_gguf_zero_copy) {
        *out_gguf_zero_copy = ext ? ext->gguf_mmap_zero_copy : 0u;
    }
}

/* =========================================================================
 * 3. O(1) Zero-Copy `mmap` / Resident Weight Buffer Resolution
 * ========================================================================= */

int kont_metal_qwen4_resolve_weight(kont_metal_qwen4_ext_t *ext,
                                    const kont_qwen4_quant_mat_t *qmat,
                                    const float *f32_w,
                                    uint32_t min_rows, uint32_t K,
                                    id<MTLBuffer> __strong *out_buf,
                                    uint64_t *out_byte_off,
                                    uint32_t *out_dtype,
                                    uint32_t *out_row_stride) {
    if (!ext || min_rows == 0u || K == 0u || !out_buf || !out_byte_off || !out_dtype || !out_row_stride)
        return 0;

    const void *ptr = NULL;
    size_t bytes = 0u;
    uint32_t dtype = 0u;
    uint32_t row_stride = 0u;

    if (qmat && qmat->data) {
        if (qmat->cols != K || min_rows > qmat->rows || qmat->byte_len == 0u) return 0;
        dtype = qmat->dtype;
        row_stride = q4_row_stride_bytes(dtype, K);
        if (row_stride == 0u) return 0;
        if ((uint64_t)min_rows * (uint64_t)row_stride > (uint64_t)qmat->byte_len) return 0;
        ptr = qmat->data;
        bytes = qmat->byte_len;
    } else if (f32_w) {
        dtype = 0u;
        row_stride = q4_row_stride_bytes(0u, K);
        if (row_stride == 0u || (size_t)min_rows > SIZE_MAX / (size_t)row_stride) return 0;
        ptr = f32_w;
        bytes = (size_t)min_rows * (size_t)row_stride;
    } else {
        return 0;
    }

    /* Fast path: O(1) zero-copy pointer arithmetic into whole-file GGUF mmap MTLBuffer. */
    if (ext->buf_gguf_mmap && ext->mmap_base && (uintptr_t)ptr >= (uintptr_t)ext->mmap_base) {
        const size_t rel = (size_t)((const uint8_t *)ptr - ext->mmap_base);
        if (rel <= ext->mmap_bytes && bytes <= ext->mmap_bytes - rel) {
            *out_buf = ext->buf_gguf_mmap;
            *out_byte_off = (uint64_t)rel;
            *out_dtype = dtype;
            *out_row_stride = row_stride;
            (void)__atomic_add_fetch(&ext->resident_buf_hits, 1ULL, __ATOMIC_RELAXED);
            return 1;
        }
    }

    /* Resident weight table lookup (pre-warmed for F32/Safetensors; caches on first miss). */
    id<MTLBuffer> buf = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, ptr, bytes);
    if (!buf) return 0;
    *out_buf = buf;
    *out_byte_off = 0ULL;
    *out_dtype = dtype;
    *out_row_stride = row_stride;
    return 1;
}

/* =========================================================================
 * 4. Reusable Compute-Encoder Helpers + Single-CB Dispatchers
 * ========================================================================= */

void kont_metal_qwen4_encode_quant_matvec(id<MTLComputeCommandEncoder> enc,
                                          const kont_qwen4_metal_ctx_t *ctx,
                                          id<MTLBuffer> w_buf, uint64_t w_off, uint32_t row_off,
                                          uint32_t N, uint32_t K, uint32_t dtype, uint32_t row_stride,
                                          id<MTLBuffer> bx, id<MTLBuffer> bout) {
    kont_qwen4_quant_matvec_params_t p = { w_off, row_off, N, K, dtype, row_stride, 0u };
    qwen4_encode_3buf(enc, ctx->pso_quant_matvec, w_buf, bx, bout, &p, sizeof(p),
                      MTLSizeMake((N + 3u) / 4u, 1, 1), MTLSizeMake(128, 1, 1));
}

void kont_metal_qwen4_encode_moe_gate_up(id<MTLComputeCommandEncoder> enc,
                                         const kont_qwen4_metal_ctx_t *ctx,
                                         id<MTLBuffer> bg, uint64_t og, uint32_t dg, uint32_t sg,
                                         id<MTLBuffer> bu, uint64_t ou, uint32_t du, uint32_t su,
                                         id<MTLBuffer> bx, id<MTLBuffer> bids, id<MTLBuffer> bact,
                                         uint32_t H, uint32_t F_e, uint32_t top_k) {
    kont_qwen4_moe_gate_up_params_t p_gu = { og, ou, H, F_e, top_k, dg, du, sg, su, 0u };
    [enc setComputePipelineState:ctx->pso_moe_gate_up_silu];
    [enc setBuffer:bg   offset:0 atIndex:0];
    [enc setBuffer:bu   offset:0 atIndex:1];
    [enc setBuffer:bx   offset:0 atIndex:2];
    [enc setBuffer:bids offset:0 atIndex:3];
    [enc setBuffer:bact offset:0 atIndex:4];
    [enc setBytes:&p_gu length:sizeof(p_gu) atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake((F_e + 3u) / 4u, top_k, 1)
        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
}

void kont_metal_qwen4_encode_moe_down(id<MTLComputeCommandEncoder> enc,
                                      const kont_qwen4_metal_ctx_t *ctx,
                                      id<MTLBuffer> bd, uint64_t od, uint32_t dd, uint32_t sd,
                                      id<MTLBuffer> bact, id<MTLBuffer> bids, id<MTLBuffer> bw,
                                      id<MTLBuffer> bout, uint32_t H, uint32_t F_e, uint32_t top_k) {
    kont_qwen4_moe_down_params_t p_dn = { od, H, F_e, top_k, dd, sd, 0u };
    [enc setComputePipelineState:ctx->pso_moe_down_accum];
    [enc setBuffer:bd   offset:0 atIndex:0];
    [enc setBuffer:bact offset:0 atIndex:1];
    [enc setBuffer:bids offset:0 atIndex:2];
    [enc setBuffer:bw   offset:0 atIndex:3];
    [enc setBuffer:bout offset:0 atIndex:4];
    [enc setBytes:&p_dn length:sizeof(p_dn) atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake((H + 3u) / 4u, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
}

int32_t kont_metal_qwen4_quant_matvec_exec(kont_metal_qwen4_ext_t *ext,
                                           const kont_qwen4_quant_mat_t *qmat,
                                           const float *f32_w, uint32_t row_off,
                                           const float *x, float *out,
                                           uint32_t N, uint32_t K) {
    if (!ext || !x || !out || N == 0u || K == 0u) return 0;
    if ((uint64_t)row_off + (uint64_t)N > (uint64_t)UINT32_MAX) return 0;
    if ((size_t)K > SIZE_MAX / sizeof(float) || (size_t)N > SIZE_MAX / sizeof(float)) return 0;

    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx || !ctx->pso_quant_matvec || ext->device != ctx->device) return 0;

        id<MTLBuffer> bw = nil;
        uint64_t w_byte_off = 0ULL;
        uint32_t dtype = 0u, row_stride = 0u;
        if (!kont_metal_qwen4_resolve_weight(ext, qmat, f32_w, row_off + N, K,
                                             &bw, &w_byte_off, &dtype, &row_stride)) {
            return 0;
        }

        const size_t x_bytes   = (size_t)K * sizeof(float);
        const size_t out_bytes = (size_t)N * sizeof(float);
        id<MTLBuffer> bx = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_x,   &ext->cap_lin_x,   x_bytes,   1);
        id<MTLBuffer> bo = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_out, &ext->cap_lin_out, out_bytes, 1);
        if (!bx || !bo) return 0;

        memcpy(bx.contents, x, x_bytes);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        kont_metal_qwen4_encode_quant_matvec(enc, ctx, bw, w_byte_off, row_off, N, K, dtype, row_stride, bx, bo);
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(out, bo.contents, out_bytes);
        (void)__atomic_add_fetch(&ext->gpu_quant_matvec_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

int32_t kont_metal_qwen4_moe_routed_exec(kont_metal_qwen4_ext_t *ext,
                                         const kont_qwen4_quant_mat_t *q_gate, const float *f_gate,
                                         const kont_qwen4_quant_mat_t *q_up,   const float *f_up,
                                         const kont_qwen4_quant_mat_t *q_down, const float *f_down,
                                         const float *x_H, const uint32_t *top_ids,
                                         const float *top_w, uint32_t E, uint32_t top_k,
                                         uint32_t H, uint32_t F_e, float *out_H) {
    if (!ext || !x_H || !top_ids || !top_w || !out_H ||
        E == 0u || top_k == 0u || H == 0u || F_e == 0u) return 0;
    if ((uint64_t)E * (uint64_t)F_e > (uint64_t)UINT32_MAX ||
        (uint64_t)E * (uint64_t)H   > (uint64_t)UINT32_MAX) return 0;
    if ((size_t)H > SIZE_MAX / sizeof(float) ||
        (size_t)top_k > SIZE_MAX / sizeof(float) ||
        (size_t)top_k > (SIZE_MAX / sizeof(float)) / (size_t)F_e) return 0;
    for (uint32_t k = 0u; k < top_k; ++k) {
        if (top_ids[k] >= E) return 0;
    }

    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx || !ctx->pso_moe_gate_up_silu || !ctx->pso_moe_down_accum ||
            ext->device != ctx->device) return 0;

        id<MTLBuffer> bgate = nil, bup = nil, bdown = nil;
        uint64_t gate_off = 0ULL, up_off = 0ULL, down_off = 0ULL;
        uint32_t gate_dt = 0u, up_dt = 0u, down_dt = 0u;
        uint32_t gate_rs = 0u, up_rs = 0u, down_rs = 0u;

        if (!kont_metal_qwen4_resolve_weight(ext, q_gate, f_gate, E * F_e, H,
                                             &bgate, &gate_off, &gate_dt, &gate_rs) ||
            !kont_metal_qwen4_resolve_weight(ext, q_up, f_up, E * F_e, H,
                                             &bup, &up_off, &up_dt, &up_rs) ||
            !kont_metal_qwen4_resolve_weight(ext, q_down, f_down, E * H, F_e,
                                             &bdown, &down_off, &down_dt, &down_rs)) {
            return 0;
        }

        const size_t h_bytes   = (size_t)H * sizeof(float);
        const size_t act_bytes = (size_t)top_k * (size_t)F_e * sizeof(float);
        const size_t ids_bytes = (size_t)top_k * sizeof(uint32_t);
        const size_t w_bytes   = (size_t)top_k * sizeof(float);

        id<MTLBuffer> bx     = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_x,   &ext->cap_lin_x,   h_bytes,   1);
        id<MTLBuffer> bo     = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_out, &ext->cap_lin_out, h_bytes,   1);
        id<MTLBuffer> bact   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_act, &ext->cap_moe_act, act_bytes, 1);
        id<MTLBuffer> bids   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_ids, &ext->cap_moe_ids, ids_bytes, 1);
        id<MTLBuffer> bw_top = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_w,   &ext->cap_moe_w,   w_bytes,   1);
        if (!bx || !bo || !bact || !bids || !bw_top) return 0;

        memcpy(bx.contents, x_H, h_bytes);
        memcpy(bids.contents, top_ids, ids_bytes);
        memcpy(bw_top.contents, top_w, w_bytes);

        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;

        kont_metal_qwen4_encode_moe_gate_up(enc, ctx, bgate, gate_off, gate_dt, gate_rs,
                                            bup, up_off, up_dt, up_rs, bx, bids, bact, H, F_e, top_k);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        kont_metal_qwen4_encode_moe_down(enc, ctx, bdown, down_off, down_dt, down_rs,
                                         bact, bids, bw_top, bo, H, F_e, top_k);

        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;

        memcpy(out_H, bo.contents, h_bytes);
        (void)__atomic_add_fetch(&ext->gpu_moe_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
