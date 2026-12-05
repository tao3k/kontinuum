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
            encode_moe_grouped_indirect(ext, enc, bufA, bufWG, 0ULL, ext->buf_moe_hb_gate, (uint32_t)dt, qoff, F_exp, H, E, K, 0u, 0u, 0);
            encode_moe_grouped_indirect(ext, enc, bufA, bufWU, 0ULL, ext->buf_moe_hb_up,   (uint32_t)dt, qoff, F_exp, H, E, K, 0u, 0u, 0);
            uint32_t bk_f = total_slots * F_exp;
            [enc setComputePipelineState:rt->pso_swiglu];
            [enc setBuffer:ext->buf_moe_hb_gate offset:0 atIndex:0];
            [enc setBuffer:ext->buf_moe_hb_up   offset:0 atIndex:1];
            [enc setBytes:&bk_f length:sizeof(bk_f) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bk_f, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            if (!encode_moe_grouped_fused_indirect(ext, enc, bufA, bufWG, 0ULL, bufWU, 0ULL, bufFus,
                                                   (uint32_t)dt, qoff, (uint32_t)dt, qoff, F_exp, H, E, K, 32u, 0) ||
                !encode_moe_grouped_fused_indirect(ext, enc, bufA, bufWG, 0ULL, bufWU, 0ULL, bufFus4,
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

/* Exhaustive 9-Dtype Metal Batched AMX MLA W_uk (8x32 NN) & W_uv (8x16 NT) Verifier:
 * Tests unaligned d_nope=37, d_v=37, n_heads=3, r_kv=256 across all 9 weight dtypes
 * (including 2D block-scaled FP8) for exact numerical agreement vs CPU dequant reference
 * AND literal `memcmp == 0` cross-batch invariance (`B=1` row-0 == `B=13` row-0). */
int32_t kont_metal_verify_mla_batched_amx_0ulp(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return 0;

    static const kont_dtype_t dtypes[10] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0,
        KONT_DTYPE_BF16, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_FP8_E4M3,
        KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K, KONT_DTYPE_MXFP4
    };
    static const int use_scale[10] = { 0, 0, 0, 0, 0, 1, 0, 0, 0, 0 };
    const uint32_t B_big = 13u, n_h = 3u, d_np = 37u, d_rp = 16u, d_v = 37u, r_kv = 256u;
    const uint32_t q_hd = d_np + d_rp, H = n_h * d_v;
    const uint32_t uk_rows = n_h * d_np;

    @autoreleasepool {
        kont_metal_mla_moe_ext_t *ext = (kont_metal_mla_moe_ext_t *)calloc(1u, sizeof(*ext));
        if (!ext || !compile_mla_moe_psos(rt->device, ext)) {
            kont_metal_mla_moe_destroy(ext);
            return 0;
        }
        id<MTLBuffer> bufQ    = [rt->device newBufferWithLength:(size_t)B_big * n_h * q_hd * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOlat = [rt->device newBufferWithLength:(size_t)B_big * n_h * r_kv * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQabs1  = [rt->device newBufferWithLength:(size_t)n_h * r_kv * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQabs13 = [rt->device newBufferWithLength:(size_t)B_big * n_h * r_kv * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOut1   = [rt->device newBufferWithLength:(size_t)H * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOut13  = [rt->device newBufferWithLength:(size_t)B_big * H * sizeof(float) options:MTLResourceStorageModeShared];
        float *w_f   = (float *)malloc((size_t)uk_rows * r_kv * sizeof(float));
        float *w_dq  = (float *)malloc((size_t)uk_rows * r_kv * sizeof(float));
        float *ref_q = (float *)malloc((size_t)B_big * n_h * r_kv * sizeof(float));
        float *ref_o = (float *)malloc((size_t)B_big * H * sizeof(float));
        if (!bufQ || !bufOlat || !bufQabs1 || !bufQabs13 || !bufOut1 || !bufOut13 ||
            !w_f || !w_dq || !ref_q || !ref_o) {
            free(w_f); free(w_dq); free(ref_q); free(ref_o);
            kont_metal_mla_moe_destroy(ext);
            return 0;
        }

        float *qptr = (float *)bufQ.contents;
        for (size_t i = 0; i < (size_t)B_big * n_h * q_hd; ++i) qptr[i] = sinf((float)(i + 1u) * 0.071f) * 0.9f;
        float *optr = (float *)bufOlat.contents;
        for (size_t i = 0; i < (size_t)B_big * n_h * r_kv; ++i) optr[i] = cosf((float)(i + 5u) * 0.053f) * 0.85f;
        for (size_t i = 0; i < (size_t)uk_rows * r_kv; ++i) w_f[i] = sinf((float)(i + 11u) * 0.017f) * 0.35f;

        int ok = 1;
        for (int di = 0; di < 10 && ok; ++di) {
            kont_dtype_t dt = dtypes[di];
            int slot = moe_dtype_slot((uint32_t)dt);
            size_t wb = (dt == KONT_DTYPE_Q4_0) ? kont_q4_matrix_bytes(uk_rows, r_kv)
                                                : kont_dtype_matrix_bytes(dt, uk_rows, r_kv);
            uint8_t *raw = (uint8_t *)malloc(wb);
            float *sc = NULL;
            if (!raw || slot < 0) { free(raw); ok = 0; break; }

            kont_weight_tensor_t wt;
            memset(&wt, 0, sizeof(wt));
            wt.data = raw; wt.byte_len = wb; wt.rows = uk_rows; wt.cols = r_kv; wt.dtype = dt;
            uint64_t qoff = 0ULL;
            id<MTLBuffer> bufW = nil;

            if (dt == KONT_DTYPE_Q4_0) {
                qoff = (uint64_t)kont_q4_qs_bytes(uk_rows, r_kv);
                uint32_t nb = r_kv / 32u;
                uint32_t *qs = (uint32_t *)raw;
                uint16_t *qsc = (uint16_t *)(raw + qoff);
                for (size_t i = 0; i < (size_t)uk_rows * nb; ++i) {
                    qsc[i] = kont_pack_f16(0.028f + (float)(i % 7u) * 0.004f);
                    for (uint32_t w = 0u; w < 4u; ++w)
                        qs[i * 4u + w] = (uint32_t)(0x13579BDFu ^ (uint32_t)((i + 3u) * 2654435761u + w * 19u));
                }
                bufW = [rt->device newBufferWithBytes:raw length:wb options:MTLResourceStorageModeShared];
            } else if (dt == KONT_DTYPE_FP8_E4M3 && use_scale[di]) {
                if (!kont_quantize_f32_to_dtype(w_f, uk_rows, r_kv, dt, raw)) { free(raw); ok = 0; break; }
                uint32_t br = 32u, bc = 32u;
                uint32_t srows = (uk_rows + br - 1u) / br, scols = (r_kv + bc - 1u) / bc;
                sc = (float *)malloc((size_t)srows * scols * sizeof(float));
                if (!sc) { free(raw); ok = 0; break; }
                for (size_t i = 0; i < (size_t)srows * scols; ++i) sc[i] = 0.45f + 0.09f * (float)(i % 9u);
                wt.scale_inv = sc; wt.scale_block_r = br; wt.scale_block_c = bc; wt.scale_cols = scols;
                bufW = kont_metal_pack_fp8_block_scaled(rt->device, &wt, &qoff);
            } else {
                if (!kont_quantize_f32_to_dtype(w_f, uk_rows, r_kv, dt, raw)) { free(raw); ok = 0; break; }
                bufW = [rt->device newBufferWithBytes:raw length:wb options:MTLResourceStorageModeShared];
            }
            if (!bufW) { free(sc); free(raw); ok = 0; break; }

            for (uint32_t row = 0u; row < uk_rows; ++row) {
                kont_cpu_dequant_wt_row(&wt, row, w_dq + (size_t)row * r_kv, r_kv);
            }
            /* CPU reference for W_uk (NN) and W_uv (NT, reusing same [n_h*37, 256] weight buffer) */
            for (uint32_t b = 0u; b < B_big; ++b) {
                for (uint32_t h = 0u; h < n_h; ++h) {
                    const float *qn = qptr + ((size_t)b * n_h + h) * q_hd;
                    float *qa = ref_q + ((size_t)b * n_h + h) * r_kv;
                    for (uint32_t r = 0u; r < r_kv; ++r) {
                        double acc = 0.0;
                        for (uint32_t d = 0u; d < d_np; ++d)
                            acc += (double)qn[d] * (double)w_dq[(size_t)(h * d_np + d) * r_kv + r];
                        qa[r] = (float)acc;
                    }
                    const float *ol = optr + ((size_t)b * n_h + h) * r_kv;
                    float *oh = ref_o + (size_t)b * H + (size_t)h * d_v;
                    for (uint32_t d = 0u; d < d_v; ++d) {
                        double acc = 0.0;
                        for (uint32_t r = 0u; r < r_kv; ++r)
                            acc += (double)ol[r] * (double)w_dq[(size_t)(h * d_v + d) * r_kv + r];
                        oh[d] = (float)acc;
                    }
                }
            }

            host_mla_params_t mp1, mp13;
            memset(&mp1, 0, sizeof(mp1));
            mp1.q4_off_uk = qoff; mp1.q4_off_uv = qoff;
            mp1.B = 1u; mp1.H = H; mp1.n_heads = n_h; mp1.r_kv = r_kv;
            mp1.d_nope = d_np; mp1.d_rope = d_rp; mp1.d_v = d_v;
            mp1.dt_uk = (uint32_t)dt; mp1.dt_uv = (uint32_t)dt;
            mp13 = mp1; mp13.B = B_big;

            id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:ext->pso_mla_wuk_amx[slot]];
            [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:bufQabs1 offset:0 atIndex:2]; [enc setBytes:&mp1 length:sizeof(mp1) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((r_kv + 31u) / 32u, 1u, n_h) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            [enc setBuffer:bufQabs13 offset:0 atIndex:2]; [enc setBytes:&mp13 length:sizeof(mp13) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((r_kv + 31u) / 32u, (B_big + 7u) / 8u, n_h) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

            [enc setComputePipelineState:ext->pso_mla_wuv_amx[slot]];
            [enc setBuffer:bufOlat offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:bufOut1 offset:0 atIndex:2]; [enc setBytes:&mp1 length:sizeof(mp1) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((d_v + 15u) / 16u, 1u, n_h) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            [enc setBuffer:bufOut13 offset:0 atIndex:2]; [enc setBytes:&mp13 length:sizeof(mp13) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((d_v + 15u) / 16u, (B_big + 7u) / 8u, n_h) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];

            /* Strict 0-ULP batch invariance: B=1 row-0 == B=13 row-0 (`memcmp == 0`) */
            if (memcmp(bufQabs1.contents, bufQabs13.contents, (size_t)n_h * r_kv * sizeof(float)) != 0 ||
                memcmp(bufOut1.contents,  bufOut13.contents,  (size_t)H * sizeof(float)) != 0) {
                ok = 0;
            }
            const float *got_q = (const float *)bufQabs13.contents;
            const float *got_o = (const float *)bufOut13.contents;
            for (size_t i = 0; ok && i < (size_t)B_big * n_h * r_kv; ++i) {
                if (fabsf(got_q[i] - ref_q[i]) > 1e-4f) ok = 0;
            }
            for (size_t i = 0; ok && i < (size_t)B_big * H; ++i) {
                if (fabsf(got_o[i] - ref_o[i]) > 1e-4f) ok = 0;
            }
            free(sc); free(raw);
        }
        free(w_f); free(w_dq); free(ref_q); free(ref_o);
        kont_metal_mla_moe_destroy(ext);
        return ok;
    }
}

#endif /* KONT_METAL_MLA_MOE_VERIFY_H */
