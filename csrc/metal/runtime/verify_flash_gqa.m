/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal 0-ULP GPU verifiers for Split-32 FlashGQA (D=64 & D=128, MMA & SeqFMA)
 * and 152k GPU bitset masking benchmark.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kontinuum_metal_internal.h"
#include <math.h>
#include <string.h>

int32_t kont_metal_verify_0ulp_flash_gqa_s32(uint32_t n_heads, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || n_heads == 0 || (n_heads & 1u) != 0u || batch_size == 0) return 0;
    @autoreleasepool {
        const uint32_t head_dim = 64u;
        const uint32_t n_kv_heads = (n_heads % 7u == 0u) ? (n_heads / 7u) : ((n_heads >= 4u) ? (n_heads / 4u) : 1u);
        const uint32_t kv_mul = n_heads / n_kv_heads;
        if (kv_mul > 8u) return 0;
        const uint32_t H = n_heads * head_dim;
        const uint32_t KV = n_kv_heads * head_dim;
        const uint32_t tpb = 16u;
        const uint32_t shared_blocks = 8u;
        const uint32_t max_blocks_per_seq = shared_blocks + 1u;
        const uint32_t total_slabs = shared_blocks + batch_size;
        const uint32_t block_stride_elems = 2u * tpb * KV;
        const uint32_t splits = KONT_FLASH_FAST_SPLITS;

        size_t row_bytes      = (size_t)H * sizeof(float);
        size_t q_bytes        = (size_t)batch_size * row_bytes;
        size_t slab_bytes     = (size_t)total_slabs * block_stride_elems * sizeof(__fp16);
        size_t pt_bytes       = (size_t)batch_size * max_blocks_per_seq * sizeof(int32_t);
        size_t pos_bytes      = (size_t)batch_size * sizeof(uint32_t);
        size_t split_o_bytes  = (size_t)batch_size * splits * row_bytes;
        size_t split_ms_bytes = (size_t)batch_size * splits * n_heads * 2u * sizeof(float);

        id<MTLBuffer> bufQ       = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSlab    = [rt->device newBufferWithLength:slab_bytes     options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPT      = [rt->device newBufferWithLength:pt_bytes       options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPos     = [rt->device newBufferWithLength:pos_bytes      options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitO  = [rt->device newBufferWithLength:split_o_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitMS = [rt->device newBufferWithLength:split_ms_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOut1      = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOutN      = [rt->device newBufferWithLength:q_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_1     = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Cow8  = [rt->device newBufferWithLength:q_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPTUni     = [rt->device newBufferWithLength:pt_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPosUni    = [rt->device newBufferWithLength:pos_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_2Slab  = [rt->device newBufferWithLength:q_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_SeqFma = [rt->device newBufferWithLength:q_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_RefF16 = [rt->device newBufferWithLength:(size_t)batch_size * H * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_DirF16 = [rt->device newBufferWithLength:(size_t)batch_size * H * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        if (!bufQ || !bufSlab || !bufPT || !bufPos || !bufSplitO || !bufSplitMS ||
            !bufOut1 || !bufOutN || !bufH16_1 || !bufH16_Cow8 || !bufPTUni || !bufPosUni || !bufH16_2Slab ||
            !bufH16_SeqFma || !bufH16_RefF16 || !bufH16_DirF16) return 0;

        float *q = (float *)bufQ.contents;
        for (size_t i = 0; i < (size_t)batch_size * H; ++i) {
            q[i] = sinf((float)(i * 13u + 7u) * 0.017f) * 0.6f;
        }
        __fp16 *slabs = (__fp16 *)bufSlab.contents;
        for (size_t i = 0; i < (size_t)total_slabs * block_stride_elems; ++i) {
            slabs[i] = (__fp16)(cosf((float)(i * 11u + 3u) * 0.019f) * 0.4f);
        }
        int32_t *pt = (int32_t *)bufPT.contents;
        uint32_t *pos = (uint32_t *)bufPos.contents;
        int32_t *pt_uni = (int32_t *)bufPTUni.contents;
        uint32_t *pos_uni = (uint32_t *)bufPosUni.contents;
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < shared_blocks; ++k) {
                pt[(size_t)b * max_blocks_per_seq + k] = (int32_t)k;
                pt_uni[(size_t)b * max_blocks_per_seq + k] = (int32_t)k;
            }
            pt[(size_t)b * max_blocks_per_seq + shared_blocks] = (int32_t)(shared_blocks + b);
            pt_uni[(size_t)b * max_blocks_per_seq + shared_blocks] = (int32_t)shared_blocks;
            pos[b] = shared_blocks * tpb + (b % tpb);
            pos_uni[b] = shared_blocks * tpb + ((b < tpb) ? b : (tpb - 1u));
        }

        host_rope_params_t rp1 = {
            1u, H, KV, n_heads, n_kv_heads, head_dim, 0u, tpb,
            block_stride_elems, max_blocks_per_seq, 0u, 1u, 10000.0f
        };
        host_rope_params_t rpN = rp1;
        rpN.B = batch_size;

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        /* 1. FP32-MMA Split-32 FlashGQA: B=1 1row vs B=batch_size COW cow8 */
        [enc setComputePipelineState:rt->pso_flash_gqa_f16_s32_1row_d64];
        [enc setBuffer:bufQ       offset:0 atIndex:0];
        [enc setBuffer:bufSlab    offset:0 atIndex:1];
        [enc setBuffer:bufPT      offset:0 atIndex:2];
        [enc setBuffer:bufPos     offset:0 atIndex:3];
        [enc setBuffer:bufSplitO  offset:0 atIndex:4];
        [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rp1 length:sizeof(rp1) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, 1, splits)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_f16_s32_merge];
        [enc setBuffer:bufSplitO  offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufOut1    offset:0 atIndex:2];
        [enc setBytes:&rp1 length:sizeof(rp1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_f16_s32_d64];
        [enc setBuffer:bufQ       offset:0 atIndex:0];
        [enc setBuffer:bufSlab    offset:0 atIndex:1];
        [enc setBuffer:bufPT      offset:0 atIndex:2];
        [enc setBuffer:bufPos     offset:0 atIndex:3];
        [enc setBuffer:bufSplitO  offset:0 atIndex:4];
        [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, splits)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_f16_s32_merge];
        [enc setBuffer:bufSplitO  offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufOutN    offset:0 atIndex:2];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        /* 2. Phase 5 FP16-MMA Split-32 FlashGQA: B=1 1row == B=batch_size cow8 == B=batch_size uniform-PT 2slab */
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_1row_d64];
        [enc setBuffer:bufQ       offset:0 atIndex:0];
        [enc setBuffer:bufSlab    offset:0 atIndex:1];
        [enc setBuffer:bufPT      offset:0 atIndex:2];
        [enc setBuffer:bufPos     offset:0 atIndex:3];
        [enc setBuffer:bufSplitO  offset:0 atIndex:4];
        [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rp1 length:sizeof(rp1) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, 1, splits)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d64];
        [enc setBuffer:bufSplitO  offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_1   offset:0 atIndex:2];
        [enc setBytes:&rp1 length:sizeof(rp1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((n_heads + 1u) / 2u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_cow8_d64];
        [enc setBuffer:bufQ       offset:0 atIndex:0];
        [enc setBuffer:bufSlab    offset:0 atIndex:1];
        [enc setBuffer:bufPT      offset:0 atIndex:2];
        [enc setBuffer:bufPos     offset:0 atIndex:3];
        [enc setBuffer:bufSplitO  offset:0 atIndex:4];
        [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, splits)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d64];
        [enc setBuffer:bufSplitO   offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS  offset:0 atIndex:1];
        [enc setBuffer:bufH16_Cow8 offset:0 atIndex:2];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((n_heads + 1u) / 2u, batch_size, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_2slab_d64];
        [enc setBuffer:bufQ       offset:0 atIndex:0];
        [enc setBuffer:bufSlab    offset:0 atIndex:1];
        [enc setBuffer:bufPTUni   offset:0 atIndex:2];
        [enc setBuffer:bufPosUni  offset:0 atIndex:3];
        [enc setBuffer:bufSplitO  offset:0 atIndex:4];
        [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, splits)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d64];
        [enc setBuffer:bufSplitO    offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS   offset:0 atIndex:1];
        [enc setBuffer:bufH16_2Slab offset:0 atIndex:2];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((n_heads + 1u) / 2u, batch_size, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        uint32_t bh_len = batch_size * H;
        [enc setComputePipelineState:rt->pso_f32_to_f16];
        [enc setBuffer:bufH16_2Slab  offset:0 atIndex:0];
        [enc setBuffer:bufH16_RefF16 offset:0 atIndex:1];
        [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_f16a_d64];
        [enc setBuffer:bufSplitO     offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS    offset:0 atIndex:1];
        [enc setBuffer:bufH16_DirF16 offset:0 atIndex:2];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((n_heads + 1u) / 2u, batch_size, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        if (rt->seqfma_0ulp_verified) {
            [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_1row_4sg_seqfma_d64];
            [enc setBuffer:bufQ       offset:0 atIndex:0];
            [enc setBuffer:bufSlab    offset:0 atIndex:1];
            [enc setBuffer:bufPT      offset:0 atIndex:2];
            [enc setBuffer:bufPos     offset:0 atIndex:3];
            [enc setBuffer:bufSplitO  offset:0 atIndex:4];
            [enc setBuffer:bufSplitMS offset:0 atIndex:5];
            [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, batch_size, splits)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d64];
            [enc setBuffer:bufSplitO     offset:0 atIndex:0];
            [enc setBuffer:bufSplitMS    offset:0 atIndex:1];
            [enc setBuffer:bufH16_SeqFma offset:0 atIndex:2];
            [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((n_heads + 1u) / 2u, batch_size, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        }

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        int ok = (memcmp(bufOut1.contents, bufOutN.contents, row_bytes) == 0 &&
                  memcmp(bufH16_1.contents, bufH16_Cow8.contents, row_bytes) == 0 &&
                  memcmp(bufH16_1.contents, bufH16_2Slab.contents, row_bytes) == 0 &&
                  memcmp(bufH16_RefF16.contents, bufH16_DirF16.contents, (size_t)batch_size * H * sizeof(uint16_t)) == 0);
        if (rt->seqfma_0ulp_verified) {
            ok = ok && (memcmp(bufH16_Cow8.contents, bufH16_SeqFma.contents, q_bytes) == 0);
        }
        return ok ? 1 : 0;
    }
}

int32_t kont_metal_verify_0ulp_flash_gqa_d128_s32(uint32_t n_heads, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || n_heads == 0 || (n_heads & 1u) != 0u || batch_size == 0) return 0;
    @autoreleasepool {
        const uint32_t head_dim = 128u;
        const uint32_t n_kv_heads = (n_heads >= 8u && (n_heads % 8u == 0u)) ? (n_heads / 8u) : ((n_heads >= 4u) ? (n_heads / 4u) : 1u);
        const uint32_t kv_mul = n_heads / n_kv_heads;
        if (kv_mul > 8u) return 0;
        const uint32_t H = n_heads * head_dim;
        const uint32_t KV = n_kv_heads * head_dim;
        const uint32_t tpb = 16u;
        const uint32_t shared_blocks = 8u;
        const uint32_t max_blocks_per_seq = shared_blocks + 1u;
        const uint32_t total_slabs = shared_blocks + batch_size;
        const uint32_t block_stride_elems = 2u * tpb * KV;
        const uint32_t splits = KONT_FLASH_FAST_SPLITS;

        size_t row_bytes      = (size_t)H * sizeof(float);
        size_t q_bytes        = (size_t)batch_size * row_bytes;
        size_t slab_bytes     = (size_t)total_slabs * block_stride_elems * sizeof(__fp16);
        size_t pt_bytes       = (size_t)batch_size * max_blocks_per_seq * sizeof(int32_t);
        size_t pos_bytes      = (size_t)batch_size * sizeof(uint32_t);
        size_t split_o_bytes  = (size_t)batch_size * splits * row_bytes;
        size_t split_ms_bytes = (size_t)batch_size * splits * n_heads * 2u * sizeof(float);

        id<MTLBuffer> bufQ       = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSlab    = [rt->device newBufferWithLength:slab_bytes     options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPT      = [rt->device newBufferWithLength:pt_bytes       options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPos     = [rt->device newBufferWithLength:pos_bytes      options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPTUni   = [rt->device newBufferWithLength:pt_bytes       options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPosUni  = [rt->device newBufferWithLength:pos_bytes      options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitO  = [rt->device newBufferWithLength:split_o_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitMS = [rt->device newBufferWithLength:split_ms_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_1    = [rt->device newBufferWithLength:row_bytes      options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Cow  = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Cow4 = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Uni  = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Uni4   = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Seq1r  = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_SeqC2  = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_RefF16 = [rt->device newBufferWithLength:(size_t)batch_size * H * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_DirF16 = [rt->device newBufferWithLength:(size_t)batch_size * H * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        if (!bufQ || !bufSlab || !bufPT || !bufPos || !bufPTUni || !bufPosUni ||
            !bufSplitO || !bufSplitMS || !bufH16_1 || !bufH16_Cow || !bufH16_Cow4 || !bufH16_Uni || !bufH16_Uni4 ||
            !bufH16_Seq1r || !bufH16_SeqC2 || !bufH16_RefF16 || !bufH16_DirF16) return 0;

        float *q = (float *)bufQ.contents;
        for (size_t i = 0; i < (size_t)batch_size * H; ++i) q[i] = sinf((float)(i * 13u + 7u) * 0.017f) * 0.6f;
        __fp16 *slabs = (__fp16 *)bufSlab.contents;
        for (size_t i = 0; i < (size_t)total_slabs * block_stride_elems; ++i) slabs[i] = (__fp16)(cosf((float)(i * 11u + 3u) * 0.019f) * 0.4f);
        int32_t *pt = (int32_t *)bufPT.contents, *pt_uni = (int32_t *)bufPTUni.contents;
        uint32_t *pos = (uint32_t *)bufPos.contents, *pos_uni = (uint32_t *)bufPosUni.contents;
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < shared_blocks; ++k) {
                pt[(size_t)b * max_blocks_per_seq + k] = (int32_t)k;
                pt_uni[(size_t)b * max_blocks_per_seq + k] = (int32_t)k;
            }
            pt[(size_t)b * max_blocks_per_seq + shared_blocks] = (int32_t)(shared_blocks + b);
            pt_uni[(size_t)b * max_blocks_per_seq + shared_blocks] = (int32_t)shared_blocks;
            pos[b] = shared_blocks * tpb + (b % tpb);
            pos_uni[b] = shared_blocks * tpb + ((b < tpb) ? b : (tpb - 1u));
        }

        host_rope_params_t rp1 = {1u, H, KV, n_heads, n_kv_heads, head_dim, 0u, tpb, block_stride_elems, max_blocks_per_seq, 0u, 1u, 10000.0f};
        host_rope_params_t rpN = rp1;
        rpN.B = batch_size;

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_1row_d128];
        [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
        [enc setBuffer:bufPT offset:0 atIndex:2]; [enc setBuffer:bufPos offset:0 atIndex:3];
        [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rp1 length:sizeof(rp1) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, 1, splits) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
        [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_1 offset:0 atIndex:2]; [enc setBytes:&rp1 length:sizeof(rp1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_cow8_d128];
        [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
        [enc setBuffer:bufPT offset:0 atIndex:2]; [enc setBuffer:bufPos offset:0 atIndex:3];
        [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, splits) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
        [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_Cow offset:0 atIndex:2]; [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_uni_d128];
        [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
        [enc setBuffer:bufPTUni offset:0 atIndex:2]; [enc setBuffer:bufPosUni offset:0 atIndex:3];
        [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, splits) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
        [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_Uni offset:0 atIndex:2]; [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_cow4_d128];
        [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
        [enc setBuffer:bufPT offset:0 atIndex:2]; [enc setBuffer:bufPos offset:0 atIndex:3];
        [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 3u) / 4u, splits) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
        [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_Cow4 offset:0 atIndex:2]; [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_uni4_d128];
        [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
        [enc setBuffer:bufPTUni offset:0 atIndex:2]; [enc setBuffer:bufPosUni offset:0 atIndex:3];
        [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 3u) / 4u, splits) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
        [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_Uni4 offset:0 atIndex:2]; [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        uint32_t bh_len = batch_size * H;
        [enc setComputePipelineState:rt->pso_f32_to_f16];
        [enc setBuffer:bufH16_Uni4   offset:0 atIndex:0];
        [enc setBuffer:bufH16_RefF16 offset:0 atIndex:1];
        [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_f16a_d128];
        [enc setBuffer:bufSplitO     offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS    offset:0 atIndex:1];
        [enc setBuffer:bufH16_DirF16 offset:0 atIndex:2];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        if (rt->seqfma_0ulp_verified) {
            [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_1row_4sg_seqfma_d128];
            [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
            [enc setBuffer:bufPT offset:0 atIndex:2]; [enc setBuffer:bufPos offset:0 atIndex:3];
            [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
            [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, batch_size, splits) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
            [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
            [enc setBuffer:bufH16_Seq1r offset:0 atIndex:2]; [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

            [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_cow2_8sg_seqfma_d128];
            [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
            [enc setBuffer:bufPT offset:0 atIndex:2]; [enc setBuffer:bufPos offset:0 atIndex:3];
            [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
            [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 1u) / 2u, splits) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
            [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
            [enc setBuffer:bufH16_SeqC2 offset:0 atIndex:2]; [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        }

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        int ok = (memcmp(bufH16_1.contents, bufH16_Cow.contents, row_bytes) == 0 &&
                  memcmp(bufH16_1.contents, bufH16_Cow4.contents, row_bytes) == 0 &&
                  memcmp(bufH16_1.contents, bufH16_Uni.contents, row_bytes) == 0 &&
                  memcmp(bufH16_1.contents, bufH16_Uni4.contents, row_bytes) == 0 &&
                  memcmp(bufH16_RefF16.contents, bufH16_DirF16.contents, (size_t)batch_size * H * sizeof(uint16_t)) == 0);
        if (rt->seqfma_0ulp_verified) {
            ok = ok &&
                 (memcmp(bufH16_Cow4.contents, bufH16_Seq1r.contents, q_bytes) == 0) &&
                 (memcmp(bufH16_Cow4.contents, bufH16_SeqC2.contents, q_bytes) == 0);
        }
        return ok ? 1 : 0;
    }
}

uint64_t kont_metal_bench_bitset_152k(uint32_t batch_size, uint32_t iters) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || batch_size == 0 || iters == 0) return 0;
    @autoreleasepool {
        const uint32_t V = 151936u;
        const uint32_t n_words = (V + 63u) / 64u;
        id<MTLBuffer> bufLogits = [rt->device newBufferWithLength:(size_t)batch_size * V * sizeof(float)
                                                          options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufMasks  = [rt->device newBufferWithLength:(size_t)batch_size * n_words * sizeof(uint64_t)
                                                          options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufHasM   = [rt->device newBufferWithLength:(size_t)batch_size * sizeof(uint32_t)
                                                          options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOut    = [rt->device newBufferWithLength:(size_t)batch_size * sizeof(int32_t)
                                                          options:MTLResourceStorageModeShared];
        if (!bufLogits || !bufMasks || !bufHasM || !bufOut) return 0;

        float *lg = (float *)bufLogits.contents;
        uint64_t *mw = (uint64_t *)bufMasks.contents;
        uint32_t *hm = (uint32_t *)bufHasM.contents;
        memset(mw, 0, (size_t)batch_size * n_words * sizeof(uint64_t));
        for (uint32_t b = 0; b < batch_size; ++b) {
            hm[b] = 1u;
            for (uint32_t v = 0; v < V; ++v) {
                lg[(size_t)b * V + v] = (float)((v * 2654435761u + b) & 1023u) * 0.01f;
            }
            for (uint32_t k = 0; k < 256u; ++k) {
                uint32_t tok = (k * 577u + b * 13u) % V;
                mw[(size_t)b * n_words + (tok >> 6u)] |= (1ULL << (tok & 63u));
            }
        }

        host_argmax_params_t p = {batch_size, V, n_words};
        uint64_t acc = 0;
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_bitset_argmax];
        [enc setBuffer:bufLogits offset:0 atIndex:0];
        [enc setBuffer:bufMasks  offset:0 atIndex:1];
        [enc setBuffer:bufHasM   offset:0 atIndex:2];
        [enc setBuffer:bufOut    offset:0 atIndex:3];
        [enc setBytes:&p length:sizeof(p) atIndex:4];
        for (uint32_t it = 0; it < iters; ++it) {
            [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        const int32_t *out = (const int32_t *)bufOut.contents;
        for (uint32_t b = 0; b < batch_size; ++b) acc += (uint64_t)(out[b] + 1);
        return acc;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
