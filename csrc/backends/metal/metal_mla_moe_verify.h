/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Exhaustive 9-Dtype Metal Indirect Grouped AMX MoE Fused Gate+Up+SwiGLU
 * 0-ULP Verifier (1sg_8x8 parallel-load & 4sg_8x64 vs unfused 1sg_8x16 + SwiGLU).
 * Included by `csrc/backends/metal/metal_mla_moe.m`.
 */

#ifndef KONT_METAL_MLA_MOE_VERIFY_H
#define KONT_METAL_MLA_MOE_VERIFY_H

int32_t kont_metal_verify_moe_grouped_fused_0ulp(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return 0;

    static const kont_dtype_t dtypes[10] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0,
        KONT_DTYPE_BF16, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0,
        KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K, KONT_DTYPE_MXFP4, KONT_DTYPE_PTQ1_0
    };
    const uint32_t B = 13u, H = 256u, E = 4u, K = 2u, F_exp = 73u;
    const uint32_t total_slots = B * K;

    @autoreleasepool {
        kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)calloc(1u, sizeof(*ext));
        if (!ext || !compile_mla_moe_psos(rt->device, ext)) {
            kont_metal_mla_moe_destroy(ext);
            return 0;
        }
        id<MTLBuffer> bufA = [rt->device newBufferWithLength:(size_t)B * H * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_top_idx    = [rt->device newBufferWithLength:(size_t)total_slots * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_counts     = [rt->device newBufferWithLength:(size_t)E * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_cursors    = [rt->device newBufferWithLength:(size_t)E * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_sorted_b   = [rt->device newBufferWithLength:(size_t)total_slots * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_sorted_k   = [rt->device newBufferWithLength:(size_t)total_slots * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        ext->buf_moe_tile_descs = [rt->device newBufferWithLength:(size_t)(total_slots + E) * 16u options:MTLResourceStorageModeShared];
        ext->buf_moe_indirect   = [rt->device newBufferWithLength:80u options:MTLResourceStorageModeShared];
        ext->buf_moe_hb_gate    = [rt->device newBufferWithLength:(size_t)total_slots * F_exp * sizeof(float) options:MTLResourceStorageModeShared];
        ext->buf_moe_hb_up      = [rt->device newBufferWithLength:(size_t)total_slots * F_exp * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFus    = [rt->device newBufferWithLength:(size_t)total_slots * F_exp * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFus4   = [rt->device newBufferWithLength:(size_t)total_slots * F_exp * sizeof(float) options:MTLResourceStorageModeShared];
        if (!bufA || !ext->buf_moe_top_idx || !ext->buf_moe_counts || !ext->buf_moe_cursors ||
            !ext->buf_moe_sorted_b || !ext->buf_moe_sorted_k || !ext->buf_moe_tile_descs ||
            !ext->buf_moe_indirect || !ext->buf_moe_hb_gate || !ext->buf_moe_hb_up || !bufFus || !bufFus4) {
            kont_metal_mla_moe_destroy(ext);
            return 0;
        }

        float *a = (float *)bufA.contents;
        for (size_t i = 0; i < (size_t)B * H; ++i) a[i] = sinf((float)(i + 1u) * 0.083f) * 1.1f;
        uint32_t *tidx = (uint32_t *)ext->buf_moe_top_idx.contents;
        for (uint32_t b = 0u; b < B; ++b) {
            tidx[b * K + 0u] = b % E;
            tidx[b * K + 1u] = (b + 1u) % E;
        }

        host_moe_router_params_t rp = { B, H, E, K, F_exp, 0u, 1u, 0u };
        {
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:ext->pso_moe_build_group_plan];
            [enc setBuffer:ext->buf_moe_top_idx    offset:0 atIndex:0];
            [enc setBuffer:ext->buf_moe_counts     offset:0 atIndex:1];
            [enc setBuffer:ext->buf_moe_cursors    offset:0 atIndex:2];
            [enc setBuffer:ext->buf_moe_sorted_b   offset:0 atIndex:3];
            [enc setBuffer:ext->buf_moe_sorted_k   offset:0 atIndex:4];
            [enc setBuffer:ext->buf_moe_tile_descs offset:0 atIndex:5];
            [enc setBuffer:ext->buf_moe_indirect   offset:0 atIndex:6];
            [enc setBytes:&rp length:sizeof(rp) atIndex:7];
            [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
        }

        const uint32_t rows = E * F_exp;
        float *wg_f = (float *)malloc((size_t)rows * H * sizeof(float));
        float *wu_f = (float *)malloc((size_t)rows * H * sizeof(float));
        if (!wg_f || !wu_f) { free(wg_f); free(wu_f); kont_metal_mla_moe_destroy(ext); return 0; }
        for (size_t i = 0; i < (size_t)rows * H; ++i) {
            wg_f[i] = sinf((float)(i + 3u) * 0.019f) * 0.37f;
            wu_f[i] = cosf((float)(i + 9u) * 0.023f) * 0.37f;
        }

        int ok = 1;
        for (int di = 0; di < 10 && ok; ++di) {
            kont_dtype_t dt = dtypes[di];
            size_t wb = (dt == KONT_DTYPE_Q4_0) ? kont_q4_matrix_bytes(rows, H) : kont_dtype_matrix_bytes(dt, rows, H);
            uint64_t qoff = (dt == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(rows, H) : 0ULL;
            id<MTLBuffer> bufWG = [rt->device newBufferWithLength:wb options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufWU = [rt->device newBufferWithLength:wb options:MTLResourceStorageModeShared];
            if (!bufWG || !bufWU) { ok = 0; break; }
            if (dt == KONT_DTYPE_Q4_0) {
                uint32_t nb = H / 32u;
                uint32_t *qsg = (uint32_t *)bufWG.contents, *qsu = (uint32_t *)bufWU.contents;
                uint16_t *scg = (uint16_t *)((uint8_t *)bufWG.contents + qoff);
                uint16_t *scu = (uint16_t *)((uint8_t *)bufWU.contents + qoff);
                for (size_t i = 0; i < (size_t)rows * nb; ++i) {
                    scg[i] = kont_pack_f16(0.03f + (float)(i % 9u) * 0.004f);
                    scu[i] = kont_pack_f16(0.025f + (float)(i % 7u) * 0.005f);
                    for (uint32_t w = 0; w < 4u; ++w) {
                        qsg[i * 4u + w] = (uint32_t)(0x13579BDFu ^ (uint32_t)((i + 1u) * 2654435761u + w * 17u));
                        qsu[i * 4u + w] = (uint32_t)(0x2468ACE0u ^ (uint32_t)((i + 5u) * 2246822519u + w * 29u));
                    }
                }
            } else if (!kont_quantize_f32_to_dtype(wg_f, rows, H, dt, (uint8_t *)bufWG.contents) ||
                       !kont_quantize_f32_to_dtype(wu_f, rows, H, dt, (uint8_t *)bufWU.contents)) {
                ok = 0; break;
            }
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            encode_moe_grouped_indirect(ext, enc, bufA, bufWG, ext->buf_moe_hb_gate, (uint32_t)dt, qoff, F_exp, H, E, K, 0u, 0u, 0);
            encode_moe_grouped_indirect(ext, enc, bufA, bufWU, ext->buf_moe_hb_up,   (uint32_t)dt, qoff, F_exp, H, E, K, 0u, 0u, 0);
            uint32_t bk_f = total_slots * F_exp;
            [enc setComputePipelineState:rt->pso_swiglu];
            [enc setBuffer:ext->buf_moe_hb_gate offset:0 atIndex:0];
            [enc setBuffer:ext->buf_moe_hb_up   offset:0 atIndex:1];
            [enc setBytes:&bk_f length:sizeof(bk_f) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bk_f, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            if (!encode_moe_grouped_fused_indirect(ext, enc, bufA, bufWG, bufWU, bufFus,
                                                   (uint32_t)dt, qoff, (uint32_t)dt, qoff, F_exp, H, E, K, 32u, 0) ||
                !encode_moe_grouped_fused_indirect(ext, enc, bufA, bufWG, bufWU, bufFus4,
                                                   (uint32_t)dt, qoff, (uint32_t)dt, qoff, F_exp, H, E, K, 32u, 1)) {
                [enc endEncoding]; ok = 0; break;
            }
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            size_t out_bytes = (size_t)total_slots * F_exp * sizeof(float);
            if (memcmp(ext->buf_moe_hb_gate.contents, bufFus.contents,  out_bytes) != 0 ||
                memcmp(ext->buf_moe_hb_gate.contents, bufFus4.contents, out_bytes) != 0) {
                ok = 0;
            }
        }
        free(wg_f); free(wu_f);
        kont_metal_mla_moe_destroy(ext);
        return ok;
    }
}

#endif /* KONT_METAL_MLA_MOE_VERIFY_H */
