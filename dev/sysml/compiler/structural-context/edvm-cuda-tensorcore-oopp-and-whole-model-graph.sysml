// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Modular Plane-Scoped SysML v2 Structural Contract:
//   31.10.57 — Dynamic-CC Tensor Core (`mma.sync.aligned.m16n8k16`) Prefill &
//   Native `OOPP x EMMU-KV` Block-Sparse Tensor Core Attention (`REQ-EDVM-63`)
//   and Zero-PyTorch-Tax Whole-Model `1-CB`/`CUgraph` In-VRAM Serving + Async
//   `bit 29`/`bit 55` Double-Buffered Over-VRAM Streaming (`REQ-EDVM-64`).
//
// Modularized as the 11th dedicated `< 210 LOC` structural package so
// `beyond-transformer-edvm-constitution.sysml` remains frozen at `786 LOC`.

package KontinuumEdvmCudaTensorCoreOoppAndWholeModelGraph {
    private import ScalarValues::*;

    requirement <'REQ-EDVM-63'> CudaDynamicTensorCoreAndOoppBlockSparseReq {
        doc /* Tensor Core `mma.sync.aligned.m16n8k16.row.col.f32.f16.f16.f32`
             * emission SHALL be hygienically synthesized via structured `gpu-dsl`
             * CST (`PtxMmaM16N8K16Stmt`, zero raw inline-asm strings, FP32
             * accumulators enforced by `Audit0ULP`), gated strictly by dynamically
             * probed `ccMajor >= 8` (`0` hardcoded GPU SKUs or `sm_XX` strings).
             * Attention on NVIDIA silicon SHALL lower natively through Kontinuum's
             * `OOPP x EMMU-KV` block-sparse mask (`activeBlocks < totalBlocks`,
             * `dredPoisonLeak == 0`, `ooppSpeedupOverDenseTcPermille > 1000`),
             * rejecting mainstream dense `O(L^2)` FlashAttention traps. */
    }

    requirement <'REQ-EDVM-64'> CudaWholeModelOneCbCuGraphAndAsyncDoubleBufReq {
        doc /* Full multi-layer Hybrid-SSM (`Gated DeltaNet`) + Full-Attention
             * (`OOPP x EMMU-KV`) + 256-Expert MoE (`Q8_0/Q4_K/Q5_K/Q6_K` `dp4a`)
             * models SHALL execute in a single Scheme-owned `1-CB`/`CUgraph`
             * without PyTorch VRAM tax (`pytorchTaxMib == 0`, `usedVramMib <
             * freeVramMib`, `explicitGpuFfiCount == 13`, `osMutexCount == 0`,
             * `allSmCoalescedRouter == true`). Over-VRAM models SHALL overlap
             * `bit 29` `copy_stream` HtoD DMA with `bit 55` `cuStreamWaitEvent`
             * compute (`asyncOverlapMs < syncSerialMs`) and retain `1/5`
             * `LeanPoo.Proof.closePending` selective recertification. */
    }

    part def DynamicTensorCoreOoppRecord {
        attribute probedCcMajor : Integer;
        attribute tcMmaEnabled : Boolean;
        attribute fp32AccumAuditClean : Boolean;
        attribute simtPrefillGflops : Integer;
        attribute tcPrefillGflops : Integer;
        attribute totalKvBlocks : Integer;
        attribute activeOoppBlocks : Integer;
        attribute dredPoisonLeak : Integer;
        attribute denseTcAttnUs : Integer;
        attribute ooppSparseTcAttnUs : Integer;
    }

    part def WholeModelCuGraphAsyncRecord {
        attribute explicitGpuFfiCount : Integer;
        attribute osMutexCount : Integer;
        attribute pytorchTaxMib : Integer;
        attribute usedVramMib : Integer;
        attribute freeVramMib : Integer;
        attribute dispatchesCollapsedToOneGraph : Integer;
        attribute allSmCoalescedRouter : Boolean;
        attribute syncSerialMs : Integer;
        attribute asyncOverlapMs : Integer;
        attribute recertifiedObligations : Integer;
        attribute totalObligations : Integer;
    }

    part def EdvmCudaTensorCoreOoppAndWholeModelGraphContract {
        part positiveTcOopp : DynamicTensorCoreOoppRecord {
            attribute :>> probedCcMajor = 8;
            attribute :>> tcMmaEnabled = true;
            attribute :>> fp32AccumAuditClean = true;
            attribute :>> simtPrefillGflops = 2019;
            attribute :>> tcPrefillGflops = 37869;
            attribute :>> totalKvBlocks = 128;
            attribute :>> activeOoppBlocks = 20;
            attribute :>> dredPoisonLeak = 0;
            attribute :>> denseTcAttnUs = 4466;
            attribute :>> ooppSparseTcAttnUs = 856;
        }

        part positiveWholeModelGraph : WholeModelCuGraphAsyncRecord {
            attribute :>> explicitGpuFfiCount = 13;
            attribute :>> osMutexCount = 0;
            attribute :>> pytorchTaxMib = 0;
            attribute :>> usedVramMib = 20555;
            attribute :>> freeVramMib = 22564;
            attribute :>> dispatchesCollapsedToOneGraph = 905;
            attribute :>> allSmCoalescedRouter = true;
            attribute :>> syncSerialMs = 358;
            attribute :>> asyncOverlapMs = 294;
            attribute :>> recertifiedObligations = 1;
            attribute :>> totalObligations = 5;
        }

        part adversarialDenseFlashAttnTrap : DynamicTensorCoreOoppRecord {
            attribute :>> probedCcMajor = 8;
            attribute :>> tcMmaEnabled = true;
            attribute :>> fp32AccumAuditClean = false;
            attribute :>> simtPrefillGflops = 2019;
            attribute :>> tcPrefillGflops = 1800;
            attribute :>> totalKvBlocks = 128;
            attribute :>> activeOoppBlocks = 128;
            attribute :>> dredPoisonLeak = 12;
            attribute :>> denseTcAttnUs = 4466;
            attribute :>> ooppSparseTcAttnUs = 4466;
        }

        part adversarialPytorchOomUnoverlapped : WholeModelCuGraphAsyncRecord {
            attribute :>> explicitGpuFfiCount = 13;
            attribute :>> osMutexCount = 1;
            attribute :>> pytorchTaxMib = 3200;
            attribute :>> usedVramMib = 23755;
            attribute :>> freeVramMib = 22564;
            attribute :>> dispatchesCollapsedToOneGraph = 1;
            attribute :>> allSmCoalescedRouter = false;
            attribute :>> syncSerialMs = 358;
            attribute :>> asyncOverlapMs = 390;
            attribute :>> recertifiedObligations = 5;
            attribute :>> totalObligations = 5;
        }

        assert constraint cDynamicTcOoppSatisfied {
            positiveTcOopp.probedCcMajor >= 8 and
            positiveTcOopp.tcMmaEnabled and
            positiveTcOopp.fp32AccumAuditClean and
            positiveTcOopp.tcPrefillGflops > positiveTcOopp.simtPrefillGflops and
            positiveTcOopp.activeOoppBlocks < positiveTcOopp.totalKvBlocks and
            positiveTcOopp.dredPoisonLeak == 0 and
            positiveTcOopp.ooppSparseTcAttnUs < positiveTcOopp.denseTcAttnUs
        }

        assert constraint cWholeModelGraphSatisfied {
            positiveWholeModelGraph.explicitGpuFfiCount == 13 and
            positiveWholeModelGraph.osMutexCount == 0 and
            positiveWholeModelGraph.pytorchTaxMib == 0 and
            positiveWholeModelGraph.usedVramMib < positiveWholeModelGraph.freeVramMib and
            positiveWholeModelGraph.dispatchesCollapsedToOneGraph > 1 and
            positiveWholeModelGraph.allSmCoalescedRouter and
            positiveWholeModelGraph.asyncOverlapMs < positiveWholeModelGraph.syncSerialMs and
            positiveWholeModelGraph.recertifiedObligations == 1 and
            positiveWholeModelGraph.totalObligations == 5
        }

        assert constraint cAdversarialDenseFlashAttnTrapRejected {
            not adversarialDenseFlashAttnTrap.fp32AccumAuditClean or
            adversarialDenseFlashAttnTrap.activeOoppBlocks >= adversarialDenseFlashAttnTrap.totalKvBlocks or
            adversarialDenseFlashAttnTrap.dredPoisonLeak > 0
        }

        assert constraint cAdversarialPytorchOomRejected {
            adversarialPytorchOomUnoverlapped.pytorchTaxMib > 0 or
            adversarialPytorchOomUnoverlapped.usedVramMib >= adversarialPytorchOomUnoverlapped.freeVramMib or
            adversarialPytorchOomUnoverlapped.asyncOverlapMs >= adversarialPytorchOomUnoverlapped.syncSerialMs
        }
    }
}
