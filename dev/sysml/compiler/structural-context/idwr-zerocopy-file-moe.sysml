// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Kontinuum IDWR Structural Context — Feature Namespace: Zero-Copy Direct-File MoE
// (executes full 30L/40L MoE weights directly out of PROT_READ | MAP_SHARED
//  MTLBuffer(bytesNoCopy) windows over the GGUF file on NVMe with 0 B MAP_ANON
//  weight slabs, 0 B pread copies, and 0 B CPU memcpy).

package KontinuumIdwrZeroCopyFileMoe {
    private import ScalarValues::*;

    requirement <'REQ-IDWR-57'> ZeroCopyFileMoeContractRequirement {
        doc /* Full-depth 30L/40L MoE execution via direct file-backed PROT_READ | MAP_SHARED
             * MTLBuffer(bytesNoCopy) strata MUST allocate 0 bytes of MAP_ANON weight slabs
             * and copy 0 weight bytes on CPU (zero pread, zero memcpy). Mode 0 (ZC_MICRO_STREAM)
             * MUST keep process phys_footprint <= 384 MiB and Metal currentAllocatedSize
             * <= 96 MiB across all layers via per-layer 16 KiB-aligned sub-file strata +
             * instant QSBR retirement; Mode 1 (ZC_FULL_FILE_1CB) MUST execute all 30L/40L in
             * 1 Metal 3 AMX CommandBuffer with <= 100 ppm relative L2 parity vs MAP_ANON
             * baseline and 0 NaN/Inf under active_big <= 1. */
    }

    part def ZeroCopyFileMoeContract {
        attribute anonSlabBytes : Integer;
        attribute cpuCopyBytes : Integer;
        attribute microPeakPhysMb : Integer;
        attribute microPeakMtlMb : Integer;
        attribute fullFile1cbOk : Integer;
        attribute parityRelPpm : Integer;
        attribute layersExecuted : Integer;
        attribute maxActiveBigModels : Integer;
        attribute totalNanInf : Integer;
    }

    calc def ZeroCopyFileMoeAdmitted {
        in c : ZeroCopyFileMoeContract;
        return ok : Boolean =
            c.anonSlabBytes == 0 and
            c.cpuCopyBytes == 0 and
            c.microPeakPhysMb >= 1 and
            c.microPeakPhysMb <= 384 and
            c.microPeakMtlMb >= 1 and
            c.microPeakMtlMb <= 96 and
            c.fullFile1cbOk == 1 and
            c.parityRelPpm <= 100 and
            c.layersExecuted >= 30 and
            c.layersExecuted <= 64 and
            c.maxActiveBigModels <= 1 and
            c.totalNanInf == 0;
    }

    part admittedZeroCopyQwen35b40L : ZeroCopyFileMoeContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> microPeakPhysMb = 48; attribute :>> microPeakMtlMb = 28;
        attribute :>> fullFile1cbOk = 1; attribute :>> parityRelPpm = 0;
        attribute :>> layersExecuted = 40; attribute :>> maxActiveBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part admittedZeroCopyGemma26b30L : ZeroCopyFileMoeContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> microPeakPhysMb = 52; attribute :>> microPeakMtlMb = 36;
        attribute :>> fullFile1cbOk = 1; attribute :>> parityRelPpm = 2;
        attribute :>> layersExecuted = 30; attribute :>> maxActiveBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedZcfSkipZeroCopy : ZeroCopyFileMoeContract {
        attribute :>> anonSlabBytes = 600; attribute :>> cpuCopyBytes = 600;
        attribute :>> microPeakPhysMb = 48; attribute :>> microPeakMtlMb = 28;
        attribute :>> fullFile1cbOk = 1; attribute :>> parityRelPpm = 0;
        attribute :>> layersExecuted = 40; attribute :>> maxActiveBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedZcfExceedMicroRamCap : ZeroCopyFileMoeContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> microPeakPhysMb = 768; attribute :>> microPeakMtlMb = 512;
        attribute :>> fullFile1cbOk = 1; attribute :>> parityRelPpm = 0;
        attribute :>> layersExecuted = 40; attribute :>> maxActiveBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedZcfFailParityOr1cb : ZeroCopyFileMoeContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> microPeakPhysMb = 48; attribute :>> microPeakMtlMb = 28;
        attribute :>> fullFile1cbOk = 0; attribute :>> parityRelPpm = 500;
        attribute :>> layersExecuted = 12; attribute :>> maxActiveBigModels = 1; attribute :>> totalNanInf = 0;
    }

    // -----------------------------------------------------------------------
    // Mode 2: E-Core Double-Buffered Async Zero-Copy Ring + Darwin Adaptive Downshift
    // -----------------------------------------------------------------------
    requirement <'REQ-IDWR-58'> ZeroCopyAsyncRingContractRequirement {
        doc /* Mode 2 (ZC_ASYNC_MICRO_RING) overlaps E-Core background munmap/F_RDADVISE/mmap
             * + bytesNoCopy for layer L+1 into Bank (L+1)&1 concurrently with Metal 3 AMX
             * GPU execution of layer L out of Bank L&1, keeping anon_slab_bytes == 0,
             * cpu_copy_bytes == 0, async_peak_mtl_mb <= 96 MiB, beating synchronous Mode 0
             * wall latency, achieving <= 100 ppm exact parity, and supporting live Darwin
             * VM pressure adaptive switching between Mode 1 (1-CB) and Mode 2 (async micro). */
    }

    part def ZeroCopyAsyncRingContract {
        attribute anonSlabBytes : Integer;
        attribute cpuCopyBytes : Integer;
        attribute asyncPeakMtlMb : Integer;
        attribute asyncFasterThanSync : Integer;
        attribute adaptiveDownshiftOk : Integer;
        attribute parityRelPpm : Integer;
        attribute layersExecuted : Integer;
        attribute maxActiveBigModels : Integer;
        attribute totalNanInf : Integer;
    }

    calc def ZeroCopyAsyncRingAdmitted {
        in c : ZeroCopyAsyncRingContract;
        return ok : Boolean =
            c.anonSlabBytes == 0 and
            c.cpuCopyBytes == 0 and
            c.asyncPeakMtlMb >= 1 and
            c.asyncPeakMtlMb <= 96 and
            c.asyncFasterThanSync == 1 and
            c.adaptiveDownshiftOk == 1 and
            c.parityRelPpm <= 100 and
            c.layersExecuted >= 30 and
            c.layersExecuted <= 64 and
            c.maxActiveBigModels <= 1 and
            c.totalNanInf == 0;
    }

    part admittedAsyncZeroCopyQwen35b : ZeroCopyAsyncRingContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> asyncPeakMtlMb = 56; attribute :>> asyncFasterThanSync = 1;
        attribute :>> adaptiveDownshiftOk = 1; attribute :>> parityRelPpm = 0;
        attribute :>> layersExecuted = 40; attribute :>> maxActiveBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part admittedAsyncZeroCopyGemma26b : ZeroCopyAsyncRingContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> asyncPeakMtlMb = 62; attribute :>> asyncFasterThanSync = 1;
        attribute :>> adaptiveDownshiftOk = 1; attribute :>> parityRelPpm = 0;
        attribute :>> layersExecuted = 30; attribute :>> maxActiveBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedZcaSkipZeroCopy : ZeroCopyAsyncRingContract {
        attribute :>> anonSlabBytes = 600; attribute :>> cpuCopyBytes = 600;
        attribute :>> asyncPeakMtlMb = 56; attribute :>> asyncFasterThanSync = 1;
        attribute :>> adaptiveDownshiftOk = 1; attribute :>> parityRelPpm = 0;
        attribute :>> layersExecuted = 40; attribute :>> maxActiveBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedZcaSkipAsyncOverlap : ZeroCopyAsyncRingContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> asyncPeakMtlMb = 256; attribute :>> asyncFasterThanSync = 0;
        attribute :>> adaptiveDownshiftOk = 1; attribute :>> parityRelPpm = 0;
        attribute :>> layersExecuted = 40; attribute :>> maxActiveBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedZcaSkipAdaptiveParity : ZeroCopyAsyncRingContract {
        attribute :>> anonSlabBytes = 0; attribute :>> cpuCopyBytes = 0;
        attribute :>> asyncPeakMtlMb = 56; attribute :>> asyncFasterThanSync = 1;
        attribute :>> adaptiveDownshiftOk = 0; attribute :>> parityRelPpm = 500;
        attribute :>> layersExecuted = 16; attribute :>> maxActiveBigModels = 1; attribute :>> totalNanInf = 0;
    }

    calc def Audit {
        return ok : Boolean =
            ZeroCopyFileMoeAdmitted(c = admittedZeroCopyQwen35b40L) and
            ZeroCopyFileMoeAdmitted(c = admittedZeroCopyGemma26b30L) and
            not ZeroCopyFileMoeAdmitted(c = rejectedZcfSkipZeroCopy) and
            not ZeroCopyFileMoeAdmitted(c = rejectedZcfExceedMicroRamCap) and
            not ZeroCopyFileMoeAdmitted(c = rejectedZcfFailParityOr1cb) and
            ZeroCopyAsyncRingAdmitted(c = admittedAsyncZeroCopyQwen35b) and
            ZeroCopyAsyncRingAdmitted(c = admittedAsyncZeroCopyGemma26b) and
            not ZeroCopyAsyncRingAdmitted(c = rejectedZcaSkipZeroCopy) and
            not ZeroCopyAsyncRingAdmitted(c = rejectedZcaSkipAsyncOverlap) and
            not ZeroCopyAsyncRingAdmitted(c = rejectedZcaSkipAdaptiveParity);
    }
}
