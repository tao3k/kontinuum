// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for:
//   - REQ-EMMU-46: Metal 3 GPU Fused Plane-A EMMU Super32 Outward-Rounded FP16
//                  [K_min, K_max] Interval Pruner -> Plane-B Block-Sparse Flash-Attention
//                  (Zero Plane-B reads on pruned/dirty/cross-tenant blocks; 8K..64K ctx)
//   - REQ-EMMU-47: Unified Single-CB Full-Transformer-Layer (Super32 Attention +
//                  FP16-Direct x_norm_h + WS128-2Bar Shared Expert + 6-Bucket Sparse MoE)

package KontinuumEmmuGpuSuper32UnifiedLayer {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-46'> gpuSuper32BlockSparseFlashAttention : 'KontinuumInvariant' {
        doc /* The GPU Super32 Flash-Attention actuator MUST enforce fail-closed Weaver tenant
             * equality (block_domain == wave_domain > 0) and 2-bit Seqlock cleanliness
             * ((seq_ver & 3) == 0) BEFORE sink/local pinning, guarantee ZERO Plane-B KV DRAM
             * reads on pruned/dirty/cross-tenant blocks, and execute fused online-softmax
             * block-sparse Flash-Attention across Prefill and Decode waves (B=1..512, 64K ctx). */
    }

    requirement <'REQ-EMMU-47'> unifiedSingleCbTransformerLayerWs128SharedFp16 : 'KontinuumInvariant' {
        doc /* The unified single-CB Full-Transformer-Layer pipeline MUST emit FP16-direct
             * normalized activations x_norm_h alongside RMSNorm, execute Shared/Dense Experts
             * (Q8_0 & Q4_0) on 256-thread half-core WS128-2Bar AMX (15,360 B <= 16,384 B SRAM),
             * and fuse Super32 Sparse Attention + Concurrent Full-FFN in ONE GPU command buffer
             * with zero intermediate host-CPU synchronization. */
    }

    part def GpuSuper32AttnWitness {
        attribute batchTokens : Integer;
        attribute nQHeads : Integer;
        attribute nKvHeads : Integer;
        attribute nBlocks : Integer;
        attribute blkTokens : Integer;
        attribute headDim : Integer;
        attribute waveDomain : Integer;
        attribute coldBlockReads : Integer;
        attribute nanPoisonCount : Integer;
    }

    part def UnifiedLayerWitness {
        attribute layerCount : Integer;
        attribute sharedWs128SramBytes : Integer;
        attribute fp16XnormDirect : Boolean;
        attribute hostSyncBarriers : Integer;
        attribute concurrentEncoder : Boolean;
    }

    part qwen4Super32Attn8k : GpuSuper32AttnWitness {
        attribute :>> batchTokens = 256;
        attribute :>> nQHeads = 16;
        attribute :>> nKvHeads = 2;
        attribute :>> nBlocks = 256;
        attribute :>> blkTokens = 32;
        attribute :>> headDim = 128;
        attribute :>> waveDomain = 42;
        attribute :>> coldBlockReads = 0;
        attribute :>> nanPoisonCount = 0;
    }

    part gemma4Super32Attn8k : GpuSuper32AttnWitness {
        attribute :>> batchTokens = 256;
        attribute :>> nQHeads = 16;
        attribute :>> nKvHeads = 8;
        attribute :>> nBlocks = 256;
        attribute :>> blkTokens = 32;
        attribute :>> headDim = 256;
        attribute :>> waveDomain = 42;
        attribute :>> coldBlockReads = 0;
        attribute :>> nanPoisonCount = 0;
    }

    part unifiedFullTransformerCb : UnifiedLayerWitness {
        attribute :>> layerCount = 40;
        attribute :>> sharedWs128SramBytes = 15360;
        attribute :>> fp16XnormDirect = true;
        attribute :>> hostSyncBarriers = 0;
        attribute :>> concurrentEncoder = true;
    }

    calc def AuditSuper32Attn {
        in a : GpuSuper32AttnWitness;
        return ok : Boolean =
            (a.batchTokens >= 1) and (a.batchTokens <= 512) and
            (a.nKvHeads >= 1) and (a.nQHeads >= a.nKvHeads) and (a.nQHeads <= 64) and
            (a.nBlocks >= 1) and (a.nBlocks <= 2048) and
            (a.blkTokens == 32) and
            ((a.headDim == 64) or (a.headDim == 128) or (a.headDim == 256)) and
            (a.waveDomain > 0) and
            (a.coldBlockReads == 0) and
            (a.nanPoisonCount == 0);
    }

    calc def AuditUnifiedLayer {
        in u : UnifiedLayerWitness;
        return ok : Boolean =
            (u.layerCount >= 1) and (u.layerCount <= 64) and
            (u.sharedWs128SramBytes == 15360) and (u.sharedWs128SramBytes <= 16384) and
            u.fp16XnormDirect and
            (u.hostSyncBarriers == 0) and
            u.concurrentEncoder;
    }

    calc def Audit {
        return ok : Boolean =
            AuditSuper32Attn(qwen4Super32Attn8k) and
            AuditSuper32Attn(gemma4Super32Attn8k) and
            AuditUnifiedLayer(unifiedFullTransformerCb);
    }
}
