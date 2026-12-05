/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Q2T Sidecar & TG-LUT Fast-Path Self-Verifier
 * (`csrc/backends/metal/metal_q2t_mmap_verify.h`).
 *
 * Extracted from `csrc/backends/metal/metal_q2t_mmap.m` to keep every Metal
 * backend translation unit modular and well below the 1,000-line ceiling.
 */

#ifndef KONT_METAL_Q2T_MMAP_VERIFY_H
#define KONT_METAL_Q2T_MMAP_VERIFY_H

static int32_t verify_b1_tglut_fast(void);

/* Self-verifier: sidecar atomic build + mmap NoCopy + offset lookup + fail-closed corruption tests. */
int32_t kont_metal_q2t_mmap_verify_sidecar(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt || !rt->ready || !rt->pso_ptq1_to_q2t_repack) return 0;

    @autoreleasepool {
        const uint32_t N = 137u, K = 256u, nb = 2u;
        const size_t ptq_bytes = (size_t)N * nb * 28u;
        const size_t src_off   = 12640u; /* non-page-aligned 32B offset matching real 27B GGUF */
        const size_t page_sz   = (size_t)sysconf(_SC_PAGESIZE);
        const size_t map_len   = (size_t)q2t_align_up((uint64_t)(src_off + ptq_bytes), (uint64_t)page_sz);
        void *fake_gguf = mmap(NULL, map_len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (fake_gguf == MAP_FAILED) return 0;

        uint8_t *wraw = (uint8_t *)fake_gguf + src_off;
        for (uint32_t blk = 0u; blk < N * nb; ++blk) {
            for (uint32_t j = 0u; j < 26u; ++j) wraw[blk * 28u + j] = (uint8_t)((blk * 37u + j * 13u + 5u) & 0xFFu);
            wraw[blk * 28u + 26u] = 0x00u; wraw[blk * 28u + 27u] = 0x34u; /* 0.25h */
        }

        id<MTLBuffer> orig_buf = [rt->device newBufferWithBytesNoCopy:fake_gguf
                                                               length:map_len
                                                              options:MTLResourceStorageModeShared
                                                          deallocator:nil];
        if (!orig_buf) { munmap(fake_gguf, map_len); return 0; }

        kont_model_t fake_m;
        memset(&fake_m, 0, sizeof(fake_m));
        fake_m.mmap_base = fake_gguf;
        fake_m.mmap_size = map_len;

        kont_weight_tensor_t wt;
        memset(&wt, 0, sizeof(wt));
        wt.data = wraw;
        wt.byte_len = ptq_bytes;
        wt.dtype = KONT_DTYPE_PTQ1_0;

        q2t_mmap_plan_t plan;
        memset(&plan, 0, sizeof(plan));
        q2t_plan_add(&plan, orig_buf, (uint64_t)src_off, &wt, KONT_DTYPE_PTQ1_0, N, K);

        kont_q2t_sidecar_hdr_t hdr;
        kont_q2t_sidecar_entry_t dir[1];
        q2t_sidecar_build_layout(&fake_m, &plan, &hdr, dir);

        char path[PATH_MAX];
        snprintf(path, sizeof(path), "/tmp/kont_q2t_sidecar_verify_%ld.cache", (long)getpid());
        unlink(path);

        int ok = q2t_sidecar_build_atomic(rt->device, rt, path, &fake_m, &plan, &hdr, dir);
        size_t msz = 0u;
        void *mapped = ok ? q2t_sidecar_try_open_mmap(path, &hdr, dir, &msz) : NULL;
        if (!mapped || msz != (size_t)hdr.total_file_bytes) ok = 0;

        /* Verify negative fail-closed controls on corrupted copies of the header/directory! */
        if (ok) {
            void *bad = malloc(msz);
            if (!bad) {
                ok = 0;
            } else {
                memcpy(bad, mapped, msz);
                /* Mutant 1: flip 1 bit in magic -> MUST fail closed. */
                ((uint8_t *)bad)[0] ^= 0x01u;
                if (q2t_sidecar_validate_mapped(bad, msz, &hdr, dir) != 0) ok = 0;
                memcpy(bad, mapped, msz);
                /* Mutant 2: flip 1 bit in directory_fnv64 -> MUST fail closed. */
                ((kont_q2t_sidecar_hdr_t *)bad)->directory_fnv64 ^= 1ULL;
                if (q2t_sidecar_validate_mapped(bad, msz, &hdr, dir) != 0) ok = 0;
                memcpy(bad, mapped, msz);
                /* Mutant 3: truncated file size -> MUST fail closed. */
                if (q2t_sidecar_validate_mapped(bad, msz - page_sz, &hdr, dir) != 0) ok = 0;
                memcpy(bad, mapped, msz);
                /* Mutant 4: mismatched source GGUF fingerprint -> MUST fail closed. */
                kont_q2t_sidecar_hdr_t alt_hdr = hdr;
                alt_hdr.source_fnv64 ^= 0x8000000000000000ULL;
                if (q2t_sidecar_validate_mapped(bad, msz, &alt_hdr, dir) != 0) ok = 0;
                free(bad);
            }
        }

        /* Verify GPU execution from mapped NoCopy sidecar at non-zero offset (4096B)! */
        if (ok) {
            id<MTLBuffer> q2t_buf = [rt->device newBufferWithBytesNoCopy:mapped
                                                                  length:msz
                                                                 options:MTLResourceStorageModeShared
                                                             deallocator:nil];
            kont_metal_ctx_t *mc = (kont_metal_ctx_t *)calloc(1u, sizeof(kont_metal_ctx_t));
            id<MTLBuffer> bufA = [rt->device newBufferWithLength:(size_t)13u * K * sizeof(float) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufAf16 = [rt->device newBufferWithLength:(size_t)16u * K * sizeof(uint16_t) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:(size_t)13u * N * sizeof(float) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufC2 = [rt->device newBufferWithLength:(size_t)13u * N * sizeof(float) options:MTLResourceStorageModeShared];
            if (!q2t_buf || !mc || !bufA || !bufAf16 || !bufC1 || !bufC2 ||
                !kont_metal_q2t_register_mmap_backing(mc, mapped, msz, q2t_buf) ||
                !kont_metal_q2t_register_mmap_entry(mc, orig_buf, (uint64_t)src_off, q2t_buf, dir[0].q2t_offset, N, K)) {
                ok = 0;
                if (mc && mc->q2t_ext) {
                    kont_metal_q2t_destroy(mc->q2t_ext);
                    mc->q2t_ext = NULL;
                    mapped = NULL;
                }
            } else {
                kont_metal_q2t_mark_repacked(mc);
                mc->buf_A_f16 = bufAf16;
                if (kont_metal_q2t_mmap_bytes(mc) != (uint64_t)msz) ok = 0;
                float *ap = (float *)bufA.contents;
                for (uint32_t i = 0u; i < 13u * K; ++i) ap[i] = sinf((float)i * 0.13f + 0.2f) * 0.5f;

                /* Audit0ULP B=1 vs B=13 row 0 literal memcmp == 0 through sidecar offset! */
                kont_dag_desc_init_default(&mc->active_dag, 1u);
                id<MTLCommandBuffer> cb0 = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> e0 = [cb0 computeCommandEncoder];
                if (!kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e0, bufA, 0, orig_buf, (uint64_t)src_off, bufC1, 1u,  N, K, 1) ||
                    !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e0, bufA, 0, orig_buf, (uint64_t)src_off, bufC2, 13u, N, K, 1)) {
                    ok = 0;
                }
                [e0 endEncoding]; [cb0 commit]; [cb0 waitUntilCompleted];
                if (ok && memcmp(bufC1.contents, bufC2.contents, N * sizeof(float)) != 0) ok = 0;

                /* FastCommodity 16x16_bk64_1sg (B=13) through sidecar offset matches Audit0ULP! */
                kont_dag_desc_init_default(&mc->active_dag, 0u);
                id<MTLCommandBuffer> cb1 = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> e1 = [cb1 computeCommandEncoder];
                if (ok && !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e1, bufA, 0, orig_buf, (uint64_t)src_off, bufC1, 13u, N, K, 0)) {
                    ok = 0;
                }
                [e1 endEncoding]; [cb1 commit]; [cb1 waitUntilCompleted];
                if (ok) {
                    const float *r1 = (const float *)bufC1.contents, *r2 = (const float *)bufC2.contents;
                    for (uint32_t i = 0u; i < 13u * N; ++i) {
                        if (!(fabsf(r1[i] - r2[i]) < 5e-3f)) { ok = 0; break; }
                    }
                }
                mc->buf_A_f16 = nil;
                q2t_buf = nil;
                kont_metal_q2t_destroy(mc->q2t_ext); /* releases q2t_mmap_buf & munmaps mapped */
                mc->q2t_ext = NULL;
                mapped = NULL;
            }
            free(mc);
        }

        if (mapped) munmap(mapped, msz);
        unlink(path);
        q2t_plan_destroy(&plan);
        orig_buf = nil;
        munmap(fake_gguf, map_len);
        if (ok && !verify_b1_tglut_fast()) ok = 0;
        return ok ? 1 : 0;
    }
}

static int32_t verify_b1_tglut_fast(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt || !rt->ready || !rt->pso_q2t_gemv_b1_tglut_4sg_nr2 ||
        !rt->pso_q2t_gemv_b1_tglut_2sg_nr4 || !rt->pso_q2t_fused_swiglu_b1_tglut_4sg_nr4 ||
        !rt->pso_q2t_fused_multi_b1_tglut_4sg_nr2 || !rt->pso_ptq1_gemv_b1_tglut_4sg_nr2 ||
        !rt->pso_ptq1_fused_swiglu_b1_tglut_4sg_nr2 || !rt->pso_ptq1_fused_multi_b1_tglut_4sg_nr2 ||
        !rt->pso_q2t_gemm_bm4_tglut_4sg_nr2 || !rt->pso_q2t_fused_swiglu_bm4_tglut_4sg_nr1) {
        return 0;
    }
    @autoreleasepool {
        const uint32_t N = 273u, N8 = 272u, K = 256u, nb = 2u, sent = 16u, B_bm = 5u;
        const size_t ptq_b = (size_t)N * nb * 28u;
        const size_t q2t_b = (size_t)N * nb * 34u;
        id<MTLBuffer> bufA   = [rt->device newBufferWithLength:(size_t)B_bm * K * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufAf  = [rt->device newBufferWithLength:(size_t)B_bm * K * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufP1  = [rt->device newBufferWithLength:ptq_b options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufP2  = [rt->device newBufferWithLength:ptq_b options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQ1  = [rt->device newBufferWithLength:q2t_b options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQ2  = [rt->device newBufferWithLength:q2t_b options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRef = [rt->device newBufferWithLength:(size_t)(B_bm * N + sent) * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOut = [rt->device newBufferWithLength:(size_t)(B_bm * N + sent) * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufO2  = [rt->device newBufferWithLength:(size_t)(B_bm * N + sent) * sizeof(float) options:MTLResourceStorageModeShared];
        if (!bufA || !bufAf || !bufP1 || !bufP2 || !bufQ1 || !bufQ2 || !bufRef || !bufOut || !bufO2) return 0;

        float *ap = (float *)bufA.contents;
        for (uint32_t b = 0u; b < B_bm; ++b) {
            for (uint32_t i = 0u; i < K; ++i) ap[b * K + i] = sinf((float)(b * K + i) * 0.19f + 0.4f) * 0.75f;
        }
        uint8_t *w1 = (uint8_t *)bufP1.contents, *w2 = (uint8_t *)bufP2.contents;
        for (uint32_t blk = 0u; blk < N * nb; ++blk) {
            for (uint32_t j = 0u; j < 26u; ++j) {
                w1[blk * 28u + j] = (uint8_t)((blk * 37u + j * 13u + 5u) & 0xFFu);
                w2[blk * 28u + j] = (uint8_t)((blk * 53u + j * 9u  + 1u) & 0xFFu);
            }
            w1[blk * 28u + 26u] = 0x00u; w1[blk * 28u + 27u] = 0x34u; /* 0.25 */
            w2[blk * 28u + 26u] = 0x00u; w2[blk * 28u + 27u] = 0x38u; /* 0.50 */
        }
        /* GPU repack P1->Q1, P2->Q2 */
        struct { uint32_t n_blks_total, blk_offset, chunk_blks; } rp = { N * nb, 0u, N * nb };
        id<MTLCommandBuffer> cb0 = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> e0 = [cb0 computeCommandEncoder];
        [e0 setComputePipelineState:rt->pso_ptq1_to_q2t_repack];
        [e0 setBuffer:bufP1 offset:0 atIndex:0]; [e0 setBuffer:bufQ1 offset:0 atIndex:1];
        [e0 setBytes:&rp length:sizeof(rp) atIndex:2];
        [e0 dispatchThreadgroups:MTLSizeMake((N * nb * 8u + 255u) / 256u, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [e0 setBuffer:bufP2 offset:0 atIndex:0]; [e0 setBuffer:bufQ2 offset:0 atIndex:1];
        [e0 setBytes:&rp length:sizeof(rp) atIndex:2];
        [e0 dispatchThreadgroups:MTLSizeMake((N * nb * 8u + 255u) / 256u, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [e0 endEncoding]; [cb0 commit]; [cb0 waitUntilCompleted];
        if (cb0.status == MTLCommandBufferStatusError) return 0;

        kont_metal_ctx_t *mc = (kont_metal_ctx_t *)calloc(1u, sizeof(kont_metal_ctx_t));
        if (!mc) return 0;
        mc->buf_A_f16 = bufAf;
        int ok = 1;
        uint32_t *ou = (uint32_t *)bufOut.contents, *o2u = (uint32_t *)bufO2.contents;
        const float *rf = (const float *)bufRef.contents, *of = (const float *)bufOut.contents, *o2f = (const float *)bufO2.contents;

        /* Part A: Q2T TG-LUT (GEMV 4SG_NR2, GEMV 2SG_NR4, Fused SwiGLU, Fused Multi) vs Audit0ULP */
        if (!kont_metal_q2t_register_mmap_entry(mc, bufP1, 0ULL, bufQ1, 0ULL, N, K) ||
            !kont_metal_q2t_register_mmap_entry(mc, bufP2, 0ULL, bufQ2, 0ULL, N, K)) {
            ok = 0;
        }
        if (ok) {
            kont_metal_q2t_mark_repacked(mc);
            /* 1. GEMV: Audit0ULP ref vs FastCommodity 4SG_NR2 + direct 2SG_NR4 + fail-closed Audit0ULP */
            for (uint32_t s = 0u; s < sent; ++s) ou[N + s] = 0xDEADBEEFu;
            kont_dag_desc_init_default(&mc->active_dag, 1u);
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            if (!kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufRef, 1u, N, K, 1)) ok = 0;
            /* Audit0ULP with fast_b1 bit force-injected MUST STILL stay bit-exact! */
            mc->active_dag.flags |= KONT_DAG_METAL_FAST_B1_DECODE;
            if (ok && !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufOut, 1u, N, K, 1)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (ok && memcmp(bufRef.contents, bufOut.contents, N * sizeof(float)) != 0) ok = 0;

            kont_dag_desc_init_default(&mc->active_dag, 0u);
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            /* Also explicitly test 2SG_NR4 kernel on unaligned N=273 */
            struct { uint32_t B, N, K, nb; uint64_t sc_off_h; } qp = { 1u, N, K, nb, (uint64_t)N * nb * 16ULL };
            for (uint32_t s = 0u; s < sent; ++s) o2u[N + s] = 0xDEADBEEFu;
            [e setComputePipelineState:rt->pso_q2t_gemv_b1_tglut_2sg_nr4];
            [e setBuffer:bufAf offset:0 atIndex:0]; [e setBuffer:bufQ1 offset:0 atIndex:1];
            [e setBuffer:bufO2 offset:0 atIndex:2]; [e setBytes:&qp length:sizeof(qp) atIndex:3];
            [e dispatchThreadgroups:MTLSizeMake((N + 7u) / 8u, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) {
                if (ou[N + s] != 0xDEADBEEFu || o2u[N + s] != 0xDEADBEEFu) ok = 0;
            }
            for (uint32_t i = 0u; ok && i < N; ++i) {
                if (!(fabsf(rf[i] - of[i]) < 5e-3f) || !(fabsf(rf[i] - o2f[i]) < 5e-3f)) ok = 0;
            }

            /* 2. Q2T Fused SwiGLU FastCommodity vs Audit0ULP */
            for (uint32_t s = 0u; s < sent; ++s) ou[N + s] = 0xDEADBEEFu;
            kont_dag_desc_init_default(&mc->active_dag, 1u);
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufRef, 1u, N, K, 1)) ok = 0;
            kont_dag_desc_init_default(&mc->active_dag, 0u);
            if (ok && !kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (ou[N + s] != 0xDEADBEEFu) ok = 0;
            for (uint32_t i = 0u; ok && i < N; ++i) if (!(fabsf(rf[i] - of[i]) < 1.5e-2f)) ok = 0;

            /* 2b. Wave B4-D Coalesced BM=4 TG-LUT: LITERAL B=1 == B=5 memcmp == 0 on GEMM & Fused SwiGLU! */
            for (uint32_t s = 0u; s < sent; ++s) o2u[B_bm * N + s] = 0xDEADBEEFu;
            kont_dag_desc_init_default(&mc->active_dag, 0u);
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            if (ok && !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufO2, B_bm, N, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (o2u[B_bm * N + s] != 0xDEADBEEFu) ok = 0;
            if (ok && memcmp(bufOut.contents, bufO2.contents, N * sizeof(float)) != 0) ok = 0;

            for (uint32_t s = 0u; s < sent; ++s) o2u[B_bm * N + s] = 0xDEADBEEFu;
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            if (ok && !kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufO2, B_bm, N, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (o2u[B_bm * N + s] != 0xDEADBEEFu) ok = 0;
            if (ok && memcmp(bufOut.contents, bufO2.contents, N * sizeof(float)) != 0) ok = 0;

            /* 3. Q2T Fused Multi (2 outs, N8=272; distinct Q2T repack for exact sc_off_h!) */
            id<MTLBuffer> bufQ1_8 = [rt->device newBufferWithLength:(size_t)N8 * nb * 34u options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufQ2_8 = [rt->device newBufferWithLength:(size_t)N8 * nb * 34u options:MTLResourceStorageModeShared];
            if (!bufQ1_8 || !bufQ2_8) {
                ok = 0;
            } else {
                struct { uint32_t n_blks_total, blk_offset, chunk_blks; } rp8 = { N8 * nb, 0u, N8 * nb };
                cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
                [e setComputePipelineState:rt->pso_ptq1_to_q2t_repack];
                [e setBuffer:bufP1 offset:0 atIndex:0]; [e setBuffer:bufQ1_8 offset:0 atIndex:1];
                [e setBytes:&rp8 length:sizeof(rp8) atIndex:2];
                [e dispatchThreadgroups:MTLSizeMake((N8 * nb * 8u + 255u) / 256u, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [e setBuffer:bufP2 offset:0 atIndex:0]; [e setBuffer:bufQ2_8 offset:0 atIndex:1];
                [e setBytes:&rp8 length:sizeof(rp8) atIndex:2];
                [e dispatchThreadgroups:MTLSizeMake((N8 * nb * 8u + 255u) / 256u, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
                kont_metal_q2t_destroy(mc->q2t_ext); mc->q2t_ext = NULL;
                if (!kont_metal_q2t_register_mmap_entry(mc, bufP1, 0ULL, bufQ1_8, 0ULL, N8, K) ||
                    !kont_metal_q2t_register_mmap_entry(mc, bufP2, 0ULL, bufQ2_8, 0ULL, N8, K)) ok = 0;
                kont_metal_q2t_mark_repacked(mc);
            }
            id<MTLBuffer> ws2[2] = { bufP1, bufP2 }, cs_r[2] = { bufRef, bufO2 }, cs_f[2] = { bufOut, bufO2 };
            kont_dtype_t dts2[2] = { KONT_DTYPE_PTQ1_0, KONT_DTYPE_PTQ1_0 };
            uint32_t ns2[2] = { N8, N8 };
            for (uint32_t s = 0u; s < sent; ++s) ou[N8 + s] = 0xDEADBEEFu;
            kont_dag_desc_init_default(&mc->active_dag, 1u);
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, e, bufA, 2u, ws2, NULL, cs_r, dts2, ns2, 1u, K, 1)) ok = 0;
            kont_dag_desc_init_default(&mc->active_dag, 0u);
            if (ok && !kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, e, bufA, 2u, ws2, NULL, cs_f, dts2, ns2, 1u, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (ou[N8 + s] != 0xDEADBEEFu) ok = 0;
            for (uint32_t i = 0u; ok && i < N8; ++i) if (!(fabsf(rf[i] - of[i]) < 5e-3f)) ok = 0;
        }

        /* Part B: Raw PTQ1_0 (zero Q2T cache!) Direct 2.5 KB TG-LUT (GEMV, Fused SwiGLU, Fused Multi) */
        if (mc->q2t_ext) { kont_metal_q2t_destroy(mc->q2t_ext); mc->q2t_ext = NULL; }
        if (ok) {
            /* Ref from CPU exact PTQ1_0 dot on P1, P2 */
            float *ref_p1 = (float *)bufRef.contents;
            float row_w[256];
            for (uint32_t r = 0u; r < N; ++r) {
                kont_dequant_ptq1_0_row(w1 + (size_t)r * nb * 28u, row_w, K);
                float acc = 0.0f;
                for (uint32_t k = 0u; k < K; ++k) acc += row_w[k] * ap[k];
                ref_p1[r] = acc;
            }
            for (uint32_t s = 0u; s < sent; ++s) ou[N + s] = 0xDEADBEEFu;
            kont_dag_desc_init_default(&mc->active_dag, 0u);
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            if (!kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (ou[N + s] != 0xDEADBEEFu) ok = 0;
            for (uint32_t i = 0u; ok && i < N; ++i) if (!(fabsf(ref_p1[i] - of[i]) < 1.5e-2f)) ok = 0;

            /* Raw PTQ1_0 Fused SwiGLU */
            for (uint32_t r = 0u; r < N; ++r) {
                kont_dequant_ptq1_0_row(w2 + (size_t)r * nb * 28u, row_w, K);
                float au = 0.0f;
                for (uint32_t k = 0u; k < K; ++k) au += row_w[k] * ap[k];
                float g = ref_p1[r];
                ref_p1[r] = (g / (1.0f + expf(-g))) * au;
            }
            for (uint32_t s = 0u; s < sent; ++s) ou[N + s] = 0xDEADBEEFu;
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (ou[N + s] != 0xDEADBEEFu) ok = 0;
            for (uint32_t i = 0u; ok && i < N; ++i) if (!(fabsf(ref_p1[i] - of[i]) < 1.5e-2f)) ok = 0;

            /* Raw PTQ1_0 Fused Multi (2 outs, N8=272) */
            for (uint32_t r = 0u; r < N8; ++r) {
                kont_dequant_ptq1_0_row(w1 + (size_t)r * nb * 28u, row_w, K);
                float ag = 0.0f;
                for (uint32_t k = 0u; k < K; ++k) ag += row_w[k] * ap[k];
                ref_p1[r] = ag;
            }
            id<MTLBuffer> ws2[2] = { bufP1, bufP2 }, cs_f[2] = { bufOut, bufO2 };
            kont_dtype_t dts2[2] = { KONT_DTYPE_PTQ1_0, KONT_DTYPE_PTQ1_0 };
            uint32_t ns2[2] = { N8, N8 };
            for (uint32_t s = 0u; s < sent; ++s) ou[N8 + s] = 0xDEADBEEFu;
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, e, bufA, 2u, ws2, NULL, cs_f, dts2, ns2, 1u, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (ou[N8 + s] != 0xDEADBEEFu) ok = 0;
            for (uint32_t i = 0u; ok && i < N8; ++i) if (!(fabsf(ref_p1[i] - of[i]) < 5e-3f)) ok = 0;

            /* Fail-closed: Audit0ULP MUST reject raw PTQ1_0 TG-LUT (returns 0)! */
            kont_dag_desc_init_default(&mc->active_dag, 1u);
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufOut, 1u, N, K, 1) != 0 ||
                kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufOut, 1u, N, K, 1) != 0 ||
                kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, e, bufA, 2u, ws2, NULL, cs_f, dts2, ns2, 1u, K, 1) != 0) {
                ok = 0;
            }
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
        }
        mc->buf_A_f16 = nil;
        free(mc);
        return ok ? 1 : 0;
    }
}

#endif /* KONT_METAL_Q2T_MMAP_VERIFY_H */
