// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for:
//   - REQ-EMMU-32: Per-Tensor Independent Open Strata & Native 256-Weight Super-Block Formats (IQ4_XS, Q4_K)
//   - REQ-EMMU-33: Zero-Sync Single-Command-Buffer Multi-Layer Pipelined VPT AMX Execution

package KontinuumEmmuVptSuperblockPipeline {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-32'> perTensorStrataAndSuperblockDtypes : 'KontinuumInvariant' {
        doc /* The platform-neutral GPU VPT (`kont_emmu_gpu_vpt_t`) MUST allow
             * `(gate, up, down)` of a single expert PTE to reside in independent
             * open physical strata (supporting multi-window zero-copy GGUF shards
             * exceeding hardware `maxBufferLength`) while preserving 64-byte PTE
             * cacheline alignment, MUST validate independent per-tensor bounds and
             * cross-bank refcounts, and MUST validate 256-weight super-block byte
             * coverage for native `IQ4_XS` (136 B / 256 weights) and `Q4_K`
             * (144 B / 256 weights) alongside `Q4_0` (18 B / 32) and `Q2_0_EMMU`
             * (10 B / 32) with zero weight transcoding. */
    }

    requirement <'REQ-EMMU-33'> zeroSyncMultiLayerCommandBuffer : 'KontinuumInvariant' {
        doc /* The Apple Silicon Metal 3 VPT AMX actuator MUST encode `L >= 1`
             * consecutive MoE layers into a single Metal command buffer with one
             * demand-driven union `useResources:` residency mask and zero
             * inter-layer CPU-GPU synchronization barriers, preserving canonical
             * ascending rank-order reduction per layer. */
    }

    part def SuperblockTensorWitness {
        attribute rows : Integer;
        attribute cols : Integer;
        attribute dtypeCode : Integer;
        attribute groupWeights : Integer;
        attribute blockBytes : Integer;
        attribute expectedBytes : Integer;
        attribute declaredBytes : Integer;
        attribute admitted : Boolean;
    }

    part def MultiLayerPipelineWitness {
        attribute layerCount : Integer;
        attribute commandBuffers : Integer;
        attribute interLayerCpuSyncs : Integer;
        attribute gateStratumId : Integer;
        attribute downStratumId : Integer;
        attribute maxStrata : Integer;
        attribute pipelineValid : Boolean;
    }

    part qwen4GateIq4xs : SuperblockTensorWitness {
        // Real Qwen4-35B-A3B gate/up: 512 x (2048/256) x 136 = 557,056 B
        attribute :>> rows = 512;
        attribute :>> cols = 2048;
        attribute :>> dtypeCode = 2;
        attribute :>> groupWeights = 256;
        attribute :>> blockBytes = 136;
        attribute :>> expectedBytes = 557056;
        attribute :>> declaredBytes = 557056;
        attribute :>> admitted = true;
    }

    part qwen4DownQ4k : SuperblockTensorWitness {
        // Real Qwen4-35B-A3B down: 2048 x (512/256) x 144 = 589,824 B
        attribute :>> rows = 2048;
        attribute :>> cols = 512;
        attribute :>> dtypeCode = 3;
        attribute :>> groupWeights = 256;
        attribute :>> blockBytes = 144;
        attribute :>> expectedBytes = 589824;
        attribute :>> declaredBytes = 589824;
        attribute :>> admitted = true;
    }

    part qwen4TruncatedIq4xsRejected : SuperblockTensorWitness {
        attribute :>> rows = 512;
        attribute :>> cols = 2048;
        attribute :>> dtypeCode = 2;
        attribute :>> groupWeights = 256;
        attribute :>> blockBytes = 136;
        attribute :>> expectedBytes = 557056;
        attribute :>> declaredBytes = 500000;
        attribute :>> admitted = false;
    }

    part qwen4Full40LayerPipeline : MultiLayerPipelineWitness {
        // 40 layers in 1 CB, 0 inter-layer CPU syncs, gate in Window 0 (stratum 0), down in Window 1 (stratum 1)
        attribute :>> layerCount = 40;
        attribute :>> commandBuffers = 1;
        attribute :>> interLayerCpuSyncs = 0;
        attribute :>> gateStratumId = 0;
        attribute :>> downStratumId = 1;
        attribute :>> maxStrata = 8;
        attribute :>> pipelineValid = true;
    }

    part rejectedPerLayerSyncPipeline : MultiLayerPipelineWitness {
        attribute :>> layerCount = 40;
        attribute :>> commandBuffers = 40;
        attribute :>> interLayerCpuSyncs = 39;
        attribute :>> gateStratumId = 0;
        attribute :>> downStratumId = 1;
        attribute :>> maxStrata = 8;
        attribute :>> pipelineValid = false;
    }

    calc def SuperblockBytesAdmitted {
        in w : SuperblockTensorWitness;
        return ok : Boolean =
            ((w.dtypeCode == 2 and w.groupWeights == 256 and w.blockBytes == 136) or
             (w.dtypeCode == 3 and w.groupWeights == 256 and w.blockBytes == 144)) and
            (w.rows > 0) and
            (w.cols > 0) and
            ((w.cols % w.groupWeights) == 0) and
            (w.expectedBytes == (w.rows * (w.cols / w.groupWeights) * w.blockBytes)) and
            (w.declaredBytes >= w.expectedBytes);
    }

    calc def MultiLayerZeroSyncValid {
        in w : MultiLayerPipelineWitness;
        return ok : Boolean =
            (w.layerCount >= 1) and
            (w.commandBuffers == 1) and
            (w.interLayerCpuSyncs == 0) and
            (w.gateStratumId >= 0) and (w.gateStratumId < w.maxStrata) and
            (w.downStratumId >= 0) and (w.downStratumId < w.maxStrata);
    }

    calc def Audit {
        return ok : Boolean =
            (SuperblockBytesAdmitted(qwen4GateIq4xs) == qwen4GateIq4xs.admitted) and
            (SuperblockBytesAdmitted(qwen4DownQ4k) == qwen4DownQ4k.admitted) and
            (SuperblockBytesAdmitted(qwen4TruncatedIq4xsRejected) == qwen4TruncatedIq4xsRejected.admitted) and
            (MultiLayerZeroSyncValid(qwen4Full40LayerPipeline) == qwen4Full40LayerPipeline.pipelineValid) and
            (MultiLayerZeroSyncValid(rejectedPerLayerSyncPipeline) == rejectedPerLayerSyncPipeline.pipelineValid);
    }
}
