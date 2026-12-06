// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 22 Executable SysML v2 Contract (`REQ-IDWR-19`):
// Single-Active-Big-MoE Zero-Cache-Pollution Sparse Loader (`F_NOCACHE` Scratch Ring +
// `F_RDADVISE` Async NVMe DMA + `< 0.1 ms` Binary `.kidx` Sidecar + `<= 8 GiB` Lean Cap).
// Strictly forbids co-loading two big MoEs simultaneously on a 32 GB desktop Mac.

package KontinuumIdwrPhase4SparsePager {
    private import ScalarValues::*;

    requirement def <'REQ-IDWR-19'> SparseMmapExpertPagerBudgetSoundness {
        doc /* On 32 GB desktop hosts, at most ONE big MoE generator (Qwen4-35B OR Gemma-4-26B) may co-run with OpenJev-4B under a strict <= 8 GiB lean physical budget with zero-cache-pollution F_NOCACHE/MADV_DONTNEED reclamation enabled. */
    }

    part def SparsePagerBudgetContract {
        attribute activeBigModels : Integer;
        attribute virtualMmapMb : Integer;
        attribute spineMb : Integer;
        attribute hotExpertCapMb : Integer;
        attribute pleCapMb : Integer;
        attribute measuredRssMb : Integer;
        attribute targetRssCapMb : Integer;
        attribute zeroCacheReclaimEnabled : Integer;
    }

    calc def SparsePagerBudgetAdmitted {
        in c : SparsePagerBudgetContract;
        return ok : Boolean =
            c.activeBigModels <= 1 and
            c.virtualMmapMb >= 1 and
            c.virtualMmapMb >= c.spineMb and
            c.targetRssCapMb >= 512 and c.targetRssCapMb <= 8192 and
            c.spineMb + c.hotExpertCapMb + c.pleCapMb <= c.targetRssCapMb and
            c.measuredRssMb <= c.targetRssCapMb and
            (c.virtualMmapMb <= c.targetRssCapMb or c.zeroCacheReclaimEnabled == 1);
    }

    // OpenJev-4B (2250 MiB) + Gemma-4-26B-A4B (Spine 1504 + Hot-VPT 1024 = 2528 MiB) -> 4778 MiB <= 6144 MiB!
    part admittedGemma26bAndOpenJevUltraLean : SparsePagerBudgetContract {
        attribute :>> activeBigModels = 1;
        attribute :>> virtualMmapMb = 16020;
        attribute :>> spineMb = 3754;
        attribute :>> hotExpertCapMb = 1024;
        attribute :>> pleCapMb = 0;
        attribute :>> measuredRssMb = 4500;
        attribute :>> targetRssCapMb = 6144;
        attribute :>> zeroCacheReclaimEnabled = 1;
    }

    // OpenJev-4B (2250 MiB) + Qwen4-35B-A3B (Spine 2387 + Hot-VPT 1024 + PLE 128 = 3539 MiB) -> 5789 MiB <= 6144 MiB!
    part admittedQwen35bAndOpenJevUltraLean : SparsePagerBudgetContract {
        attribute :>> activeBigModels = 1;
        attribute :>> virtualMmapMb = 32802;
        attribute :>> spineMb = 4637;
        attribute :>> hotExpertCapMb = 1024;
        attribute :>> pleCapMb = 128;
        attribute :>> measuredRssMb = 5500;
        attribute :>> targetRssCapMb = 6144;
        attribute :>> zeroCacheReclaimEnabled = 1;
    }

    // Negative mutant 1: co-loading BOTH Gemma-4-26B AND Qwen4-35B hurts macOS desktop smoothness!
    part rejectedCoLoadTwoBigMoe : SparsePagerBudgetContract {
        attribute :>> activeBigModels = 2; // MUTANT_IDWR_PAGER_CO_LOAD_TWO_BIG_MOE
        attribute :>> virtualMmapMb = 46572;
        attribute :>> spineMb = 6141;
        attribute :>> hotExpertCapMb = 1024;
        attribute :>> pleCapMb = 128;
        attribute :>> measuredRssMb = 6800;
        attribute :>> targetRssCapMb = 8192;
        attribute :>> zeroCacheReclaimEnabled = 1;
    }

    // Negative mutant 2: pinning all 35B experts explodes measured RSS past lean cap.
    part rejectedPagerPinAllExperts : SparsePagerBudgetContract {
        attribute :>> activeBigModels = 1;
        attribute :>> virtualMmapMb = 32802;
        attribute :>> spineMb = 4637;
        attribute :>> hotExpertCapMb = 1024;
        attribute :>> pleCapMb = 128;
        attribute :>> measuredRssMb = 16384; // MUTANT_IDWR_PAGER_PIN_ALL_EXPERTS
        attribute :>> targetRssCapMb = 6144;
        attribute :>> zeroCacheReclaimEnabled = 1;
    }

    // Negative mutant 3: disabling F_NOCACHE/MADV_DONTNEED reclamation pollutes macOS page cache.
    part rejectedPagerDisableReclaim : SparsePagerBudgetContract {
        attribute :>> activeBigModels = 1;
        attribute :>> virtualMmapMb = 32802;
        attribute :>> spineMb = 4637;
        attribute :>> hotExpertCapMb = 1024;
        attribute :>> pleCapMb = 128;
        attribute :>> measuredRssMb = 5500;
        attribute :>> targetRssCapMb = 6144;
        attribute :>> zeroCacheReclaimEnabled = 0; // MUTANT_IDWR_PAGER_DISABLE_MADVISE_RECLAIM
    }

    requirement def <'REQ-IDWR-20'> PingPongBytesNoCopyAndLfuPoolSoundness {
        doc /* Double-buffered F_NOCACHE -> Metal bytesNoCopy expert streaming MUST keep producer/consumer slots strictly disjoint (producerSlot != consumerSlot) and bound LFU-Zipf L1 residency strictly within <= 1024 MiB under activeBigModels <= 1. */
    }

    part def PingPongLfuContract {
        attribute activeBigModels : Integer;
        attribute pingPongSlots : Integer;
        attribute producerSlot : Integer;
        attribute consumerSlot : Integer;
        attribute nocacheBytesNoCopy : Integer;
        attribute l1UsedMb : Integer;
        attribute l1CapMb : Integer;
    }

    calc def PingPongLfuAdmitted {
        in c : PingPongLfuContract;
        return ok : Boolean =
            c.activeBigModels <= 1 and
            c.pingPongSlots == 2 and
            c.producerSlot >= 0 and c.producerSlot < 2 and
            c.consumerSlot >= 0 and c.consumerSlot < 2 and
            c.producerSlot != c.consumerSlot and
            c.nocacheBytesNoCopy == 1 and
            c.l1CapMb >= 64 and c.l1CapMb <= 1024 and
            c.l1UsedMb <= c.l1CapMb;
    }

    part admittedPingPongLfuOverlap : PingPongLfuContract {
        attribute :>> activeBigModels = 1;
        attribute :>> pingPongSlots = 2;
        attribute :>> producerSlot = 1;
        attribute :>> consumerSlot = 0;
        attribute :>> nocacheBytesNoCopy = 1;
        attribute :>> l1UsedMb = 256;
        attribute :>> l1CapMb = 512;
    }

    part rejectedPingPongSameSlotRace : PingPongLfuContract {
        attribute :>> activeBigModels = 1;
        attribute :>> pingPongSlots = 2;
        attribute :>> producerSlot = 0;
        attribute :>> consumerSlot = 0; // MUTANT_IDWR_PINGPONG_SAME_SLOT_RACE
        attribute :>> nocacheBytesNoCopy = 1;
        attribute :>> l1UsedMb = 256;
        attribute :>> l1CapMb = 512;
    }

    part rejectedLfuExceedL1Cap : PingPongLfuContract {
        attribute :>> activeBigModels = 1;
        attribute :>> pingPongSlots = 2;
        attribute :>> producerSlot = 1;
        attribute :>> consumerSlot = 0;
        attribute :>> nocacheBytesNoCopy = 1;
        attribute :>> l1UsedMb = 768; // MUTANT_IDWR_LFU_EXCEED_L1_CAP
        attribute :>> l1CapMb = 512;
    }

    requirement def <'REQ-IDWR-21'> ZeroCopyMetalMoeAndMarkovPrefetchSoundness {
        doc /* Real Metal 3 AMX sparse MoE compute on F_NOCACHE bytesNoCopy Ping-Pong slots MUST enforce activeBigModels <= 1, disjoint GPU/IO slots, disjoint VPT active/staging banks, strict slot span containment, bounded Markov hit telemetry, and zero NaN/Inf outputs. */
    }

    part def MetalMoeMarkovContract {
        attribute activeBigModels : Integer;
        attribute gpuSlot : Integer;
        attribute ioSlot : Integer;
        attribute vptActiveBank : Integer;
        attribute vptStagingBank : Integer;
        attribute slotUsedBytes : Integer;
        attribute slotCapBytes : Integer;
        attribute markovHitPct : Integer;
        attribute nanInfCount : Integer;
    }

    calc def MetalMoeMarkovAdmitted {
        in c : MetalMoeMarkovContract;
        return ok : Boolean =
            c.activeBigModels <= 1 and
            c.gpuSlot >= 0 and c.gpuSlot < 2 and
            c.ioSlot >= 0 and c.ioSlot < 2 and
            c.gpuSlot != c.ioSlot and
            c.vptActiveBank >= 0 and c.vptActiveBank < 2 and
            c.vptStagingBank >= 0 and c.vptStagingBank < 2 and
            c.vptActiveBank != c.vptStagingBank and
            c.slotCapBytes >= 16777216 and
            c.slotUsedBytes > 0 and
            c.slotUsedBytes <= c.slotCapBytes and
            c.markovHitPct >= 0 and c.markovHitPct <= 100 and
            c.nanInfCount == 0;
    }

    part admittedMetalMoeMarkovWave : MetalMoeMarkovContract {
        attribute :>> activeBigModels = 1;
        attribute :>> gpuSlot = 0;
        attribute :>> ioSlot = 1;
        attribute :>> vptActiveBank = 0;
        attribute :>> vptStagingBank = 1;
        attribute :>> slotUsedBytes = 26763264;
        attribute :>> slotCapBytes = 33554432;
        attribute :>> markovHitPct = 100;
        attribute :>> nanInfCount = 0;
    }

    part rejectedVptMutateActiveBank : MetalMoeMarkovContract {
        attribute :>> activeBigModels = 1;
        attribute :>> gpuSlot = 0;
        attribute :>> ioSlot = 1;
        attribute :>> vptActiveBank = 1;
        attribute :>> vptStagingBank = 1; // MUTANT_IDWR_VPT_MUTATE_ACTIVE_BANK
        attribute :>> slotUsedBytes = 13631488;
        attribute :>> slotCapBytes = 33554432;
        attribute :>> markovHitPct = 95;
        attribute :>> nanInfCount = 0;
    }

    part rejectedGpuSlotSpanOverflow : MetalMoeMarkovContract {
        attribute :>> activeBigModels = 1;
        attribute :>> gpuSlot = 0;
        attribute :>> ioSlot = 1;
        attribute :>> vptActiveBank = 0;
        attribute :>> vptStagingBank = 1;
        attribute :>> slotUsedBytes = 40000000; // MUTANT_IDWR_GPU_SLOT_SPAN_OVERFLOW
        attribute :>> slotCapBytes = 33554432;
        attribute :>> markovHitPct = 90;
        attribute :>> nanInfCount = 0;
    }

    part rejectedGpuNanOutput : MetalMoeMarkovContract {
        attribute :>> activeBigModels = 1;
        attribute :>> gpuSlot = 0;
        attribute :>> ioSlot = 1;
        attribute :>> vptActiveBank = 0;
        attribute :>> vptStagingBank = 1;
        attribute :>> slotUsedBytes = 13631488;
        attribute :>> slotCapBytes = 33554432;
        attribute :>> markovHitPct = 100;
        attribute :>> nanInfCount = 3; // MUTANT_IDWR_GPU_NAN_OUTPUT_UNCHECKED
    }

    requirement def <'REQ-IDWR-22'> ZeroCopyUnifiedL1SlabAndFusedMultiLayerSoundness {
        doc /* Zero-Copy Unified L1 Slab (GPU VPT Stratum >= 2) + Single-CommandBuffer Fused Multi-Layer Metal 3 AMX MUST enforce activeBigModels <= 1, zero L1-hit memcpy bytes, strict slab slot bounds, cmdBuffersUsed <= fusedLayers, and FNV-1a-sealed tenant-isolated Markov journal integrity. */
    }

    part def SlabFusedMultiLayerContract {
        attribute activeBigModels : Integer;
        attribute nStrata : Integer;
        attribute l1SlabStratumId : Integer;
        attribute fusedLayers : Integer;
        attribute cmdBuffersUsed : Integer;
        attribute l1HitMemcpyBytes : Integer;
        attribute slabUsedSlots : Integer;
        attribute slabCapSlots : Integer;
        attribute journalDomainMatch : Integer;
        attribute journalSealOk : Integer;
    }

    calc def SlabFusedMultiLayerAdmitted {
        in c : SlabFusedMultiLayerContract;
        return ok : Boolean =
            c.activeBigModels <= 1 and
            c.nStrata >= 3 and
            c.l1SlabStratumId >= 2 and c.l1SlabStratumId < c.nStrata and
            c.fusedLayers >= 1 and c.fusedLayers <= 64 and
            c.cmdBuffersUsed >= 1 and c.cmdBuffersUsed <= c.fusedLayers and
            c.l1HitMemcpyBytes == 0 and
            c.slabCapSlots >= 16 and
            c.slabUsedSlots >= 0 and c.slabUsedSlots <= c.slabCapSlots and
            c.journalDomainMatch == 1 and
            c.journalSealOk == 1;
    }

    part admittedZeroCopySlabFusedWave : SlabFusedMultiLayerContract {
        attribute :>> activeBigModels = 1;
        attribute :>> nStrata = 3;
        attribute :>> l1SlabStratumId = 2;
        attribute :>> fusedLayers = 8;
        attribute :>> cmdBuffersUsed = 1;
        attribute :>> l1HitMemcpyBytes = 0;
        attribute :>> slabUsedSlots = 64;
        attribute :>> slabCapSlots = 76;
        attribute :>> journalDomainMatch = 1;
        attribute :>> journalSealOk = 1;
    }

    part rejectedL1HitRequiresMemcpy : SlabFusedMultiLayerContract {
        attribute :>> activeBigModels = 1;
        attribute :>> nStrata = 3;
        attribute :>> l1SlabStratumId = 2;
        attribute :>> fusedLayers = 8;
        attribute :>> cmdBuffersUsed = 1;
        attribute :>> l1HitMemcpyBytes = 209715200; // MUTANT_IDWR_L1_HIT_REQUIRES_MEMCPY
        attribute :>> slabUsedSlots = 64;
        attribute :>> slabCapSlots = 76;
        attribute :>> journalDomainMatch = 1;
        attribute :>> journalSealOk = 1;
    }

    part rejectedSlabSlotOverflow : SlabFusedMultiLayerContract {
        attribute :>> activeBigModels = 1;
        attribute :>> nStrata = 3;
        attribute :>> l1SlabStratumId = 2;
        attribute :>> fusedLayers = 8;
        attribute :>> cmdBuffersUsed = 1;
        attribute :>> l1HitMemcpyBytes = 0;
        attribute :>> slabUsedSlots = 80; // MUTANT_IDWR_SLAB_SLOT_OVERFLOW
        attribute :>> slabCapSlots = 76;
        attribute :>> journalDomainMatch = 1;
        attribute :>> journalSealOk = 1;
    }

    part rejectedMarkovJournalUnsealed : SlabFusedMultiLayerContract {
        attribute :>> activeBigModels = 1;
        attribute :>> nStrata = 3;
        attribute :>> l1SlabStratumId = 2;
        attribute :>> fusedLayers = 8;
        attribute :>> cmdBuffersUsed = 1;
        attribute :>> l1HitMemcpyBytes = 0;
        attribute :>> slabUsedSlots = 64;
        attribute :>> slabCapSlots = 76;
        attribute :>> journalDomainMatch = 0; // MUTANT_IDWR_MARKOV_JOURNAL_UNSEALED_OR_CROSS_TENANT
        attribute :>> journalSealOk = 0;
    }

    requirement def <'REQ-IDWR-23'> FullDepthSlidingWindowDoubleBankSoundness {
        doc /* Full-depth 30L/41L MoE execution inside bounded <= 1 GiB Zero-Copy Unified L1 Slab MUST enforce activeBigModels <= 1, disjoint GPU/IO sliding-window slab banks (gpuWinBank != ioWinBank), strict half-slab slot bounds, totalCmdBuffers <= ceil(totalLayers/winLayers), rssMb <= budgetMb <= 6144, and zero NaN/Inf. */
    }

    part def FullDepthSlidingWindowContract {
        attribute activeBigModels : Integer;
        attribute totalLayers : Integer;
        attribute winLayers : Integer;
        attribute gpuWinBank : Integer;
        attribute ioWinBank : Integer;
        attribute winExpertSlots : Integer;
        attribute halfSlabCapSlots : Integer;
        attribute totalCmdBuffers : Integer;
        attribute rssMb : Integer;
        attribute budgetMb : Integer;
        attribute nanInfCount : Integer;
    }

    calc def FullDepthSlidingWindowAdmitted {
        in c : FullDepthSlidingWindowContract;
        return ok : Boolean =
            c.activeBigModels <= 1 and
            c.totalLayers >= 8 and c.totalLayers <= 64 and
            c.winLayers >= 1 and c.winLayers <= c.totalLayers and
            c.gpuWinBank >= 0 and c.gpuWinBank < 2 and
            c.ioWinBank >= 0 and c.ioWinBank < 2 and
            c.gpuWinBank != c.ioWinBank and
            c.halfSlabCapSlots > 0 and
            c.winExpertSlots > 0 and c.winExpertSlots <= c.halfSlabCapSlots and
            c.totalCmdBuffers >= 1 and
            c.totalCmdBuffers * c.winLayers < c.totalLayers + c.winLayers and
            c.budgetMb >= 512 and c.budgetMb <= 6144 and
            c.rssMb <= c.budgetMb and
            c.nanInfCount == 0;
    }

    part admittedGemma30lSliding256Mb : FullDepthSlidingWindowContract {
        attribute :>> activeBigModels = 1;
        attribute :>> totalLayers = 30;
        attribute :>> winLayers = 5;
        attribute :>> gpuWinBank = 0;
        attribute :>> ioWinBank = 1;
        attribute :>> winExpertSlots = 40;
        attribute :>> halfSlabCapSlots = 40;
        attribute :>> totalCmdBuffers = 6;
        attribute :>> rssMb = 620;
        attribute :>> budgetMb = 6144;
        attribute :>> nanInfCount = 0;
    }

    part admittedQwen41lSliding256Mb : FullDepthSlidingWindowContract {
        attribute :>> activeBigModels = 1;
        attribute :>> totalLayers = 41;
        attribute :>> winLayers = 8;
        attribute :>> gpuWinBank = 1;
        attribute :>> ioWinBank = 0;
        attribute :>> winExpertSlots = 64;
        attribute :>> halfSlabCapSlots = 78;
        attribute :>> totalCmdBuffers = 6;
        attribute :>> rssMb = 720;
        attribute :>> budgetMb = 6144;
        attribute :>> nanInfCount = 0;
    }

    part rejectedSlidingBankRace : FullDepthSlidingWindowContract {
        attribute :>> activeBigModels = 1;
        attribute :>> totalLayers = 30;
        attribute :>> winLayers = 5;
        attribute :>> gpuWinBank = 1;
        attribute :>> ioWinBank = 1; // MUTANT_IDWR_SLIDING_WIN_BANK_RACE
        attribute :>> winExpertSlots = 40;
        attribute :>> halfSlabCapSlots = 40;
        attribute :>> totalCmdBuffers = 6;
        attribute :>> rssMb = 620;
        attribute :>> budgetMb = 6144;
        attribute :>> nanInfCount = 0;
    }

    part rejectedSlidingSlabOverflow : FullDepthSlidingWindowContract {
        attribute :>> activeBigModels = 1;
        attribute :>> totalLayers = 30;
        attribute :>> winLayers = 5;
        attribute :>> gpuWinBank = 0;
        attribute :>> ioWinBank = 1;
        attribute :>> winExpertSlots = 48; // MUTANT_IDWR_SLIDING_WIN_SLAB_OVERFLOW
        attribute :>> halfSlabCapSlots = 40;
        attribute :>> totalCmdBuffers = 6;
        attribute :>> rssMb = 620;
        attribute :>> budgetMb = 6144;
        attribute :>> nanInfCount = 0;
    }

    part rejectedSlidingCmdBloat : FullDepthSlidingWindowContract {
        attribute :>> activeBigModels = 1;
        attribute :>> totalLayers = 30;
        attribute :>> winLayers = 5;
        attribute :>> gpuWinBank = 0;
        attribute :>> ioWinBank = 1;
        attribute :>> winExpertSlots = 40;
        attribute :>> halfSlabCapSlots = 40;
        attribute :>> totalCmdBuffers = 30; // MUTANT_IDWR_SLIDING_WIN_CMD_BLOAT
        attribute :>> rssMb = 620;
        attribute :>> budgetMb = 6144;
        attribute :>> nanInfCount = 0;
    }

    requirement def <'REQ-IDWR-24'> DistributedTwoProcessMoeHotSwapSoundness {
        doc /* True 2-OS-Process TCP fast-rpc Single-Active-Big-MoE Worker MUST enforce coordinator 0 MB GPU weights, worker activeBigModels <= 1, strict unload-before-load hot-swap ordering, verified binary RPC opcode/seq/status framing, bounded worker RSS <= 6144 MiB, and zero NaN/Inf. */
    }

    part def RemoteMoeHotSwapContract {
        attribute coordGpuMb : Integer;
        attribute workerActiveBigModels : Integer;
        attribute prevUnloadedBeforeLoad : Integer;
        attribute rpcOpcode : Integer;
        attribute rpcSeqMatch : Integer;
        attribute rpcStatusOk : Integer;
        attribute workerRssAfterSwapMb : Integer;
        attribute budgetMb : Integer;
        attribute nanInfCount : Integer;
    }

    calc def RemoteMoeHotSwapAdmitted {
        in c : RemoteMoeHotSwapContract;
        return ok : Boolean =
            c.coordGpuMb == 0 and
            c.workerActiveBigModels <= 1 and
            c.prevUnloadedBeforeLoad == 1 and
            c.rpcOpcode >= 17 and c.rpcOpcode <= 20 and
            c.rpcSeqMatch == 1 and
            c.rpcStatusOk == 1 and
            c.budgetMb >= 512 and c.budgetMb <= 6144 and
            c.workerRssAfterSwapMb <= c.budgetMb and
            c.nanInfCount == 0;
    }

    part admittedRemoteHotSwapGemmaToQwen : RemoteMoeHotSwapContract {
        attribute :>> coordGpuMb = 0;
        attribute :>> workerActiveBigModels = 1;
        attribute :>> prevUnloadedBeforeLoad = 1;
        attribute :>> rpcOpcode = 18;
        attribute :>> rpcSeqMatch = 1;
        attribute :>> rpcStatusOk = 1;
        attribute :>> workerRssAfterSwapMb = 1298;
        attribute :>> budgetMb = 6144;
        attribute :>> nanInfCount = 0;
    }

    part admittedRemoteStepFull40l : RemoteMoeHotSwapContract {
        attribute :>> coordGpuMb = 0;
        attribute :>> workerActiveBigModels = 1;
        attribute :>> prevUnloadedBeforeLoad = 1;
        attribute :>> rpcOpcode = 17;
        attribute :>> rpcSeqMatch = 1;
        attribute :>> rpcStatusOk = 1;
        attribute :>> workerRssAfterSwapMb = 1298;
        attribute :>> budgetMb = 6144;
        attribute :>> nanInfCount = 0;
    }

    part rejectedCoordHoldsGpuWeights : RemoteMoeHotSwapContract {
        attribute :>> coordGpuMb = 2100; // MUTANT_IDWR_COORD_HOLDS_GPU_WEIGHTS
        attribute :>> workerActiveBigModels = 1;
        attribute :>> prevUnloadedBeforeLoad = 1;
        attribute :>> rpcOpcode = 18;
        attribute :>> rpcSeqMatch = 1;
        attribute :>> rpcStatusOk = 1;
        attribute :>> workerRssAfterSwapMb = 1298;
        attribute :>> budgetMb = 6144;
        attribute :>> nanInfCount = 0;
    }

    part rejectedHotSwapOverlapTwoBig : RemoteMoeHotSwapContract {
        attribute :>> coordGpuMb = 0;
        attribute :>> workerActiveBigModels = 1;
        attribute :>> prevUnloadedBeforeLoad = 0; // MUTANT_IDWR_HOTSWAP_OVERLAP_TWO_BIG_MOE
        attribute :>> rpcOpcode = 18;
        attribute :>> rpcSeqMatch = 1;
        attribute :>> rpcStatusOk = 1;
        attribute :>> workerRssAfterSwapMb = 2400;
        attribute :>> budgetMb = 6144;
        attribute :>> nanInfCount = 0;
    }

    part rejectedRpcUnverifiedSeq : RemoteMoeHotSwapContract {
        attribute :>> coordGpuMb = 0;
        attribute :>> workerActiveBigModels = 1;
        attribute :>> prevUnloadedBeforeLoad = 1;
        attribute :>> rpcOpcode = 17;
        attribute :>> rpcSeqMatch = 0; // MUTANT_IDWR_RPC_UNVERIFIED_SEQ_OR_STATUS
        attribute :>> rpcStatusOk = 1;
        attribute :>> workerRssAfterSwapMb = 1298;
        attribute :>> budgetMb = 6144;
        attribute :>> nanInfCount = 0;
    }

    requirement def <'REQ-IDWR-25'> InstantVmLedgerReclaimAndPressureAdaptiveRoutingSoundness {
        doc /* Direct mmap(MAP_ANON)/munmap slab allocation MUST return physical pages directly to the OS VM ledger upon hot-swap unload (bypassing libmalloc magazine retention) and OpenJev-4B adaptive routing MUST throttle to ultra-lean sliding window (mode == 0, slab <= 320 MiB) under high desktop memory pressure. */
    }

    part def VmReclaimAdaptiveRouteContract {
        attribute mmapAnonDirect : Integer;
        attribute rssBeforeUnloadMb : Integer;
        attribute rssAfterUnloadMb : Integer;
        attribute minReclaimMb : Integer;
        attribute desktopPressureHigh : Integer;
        attribute chosenMode : Integer;
        attribute chosenSlabMb : Integer;
        attribute workerActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute nanInfCount : Integer;
    }

    calc def VmReclaimAdaptiveRouteAdmitted {
        in c : VmReclaimAdaptiveRouteContract;
        return ok : Boolean =
            c.mmapAnonDirect == 1 and
            c.rssAfterUnloadMb <= c.rssBeforeUnloadMb and
            (c.rssBeforeUnloadMb - c.rssAfterUnloadMb) >= c.minReclaimMb and
            c.desktopPressureHigh >= 0 and c.desktopPressureHigh <= 1 and
            c.chosenMode >= 0 and c.chosenMode <= 1 and
            (c.desktopPressureHigh == 0 or (c.chosenMode == 0 and c.chosenSlabMb <= 320)) and
            c.chosenSlabMb >= 128 and c.chosenSlabMb <= 1024 and
            c.workerActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.nanInfCount == 0;
    }

    part admittedLowPressureFull1cbReclaim : VmReclaimAdaptiveRouteContract {
        attribute :>> mmapAnonDirect = 1;
        attribute :>> rssBeforeUnloadMb = 1054;
        attribute :>> rssAfterUnloadMb = 290;
        attribute :>> minReclaimMb = 400;
        attribute :>> desktopPressureHigh = 0;
        attribute :>> chosenMode = 1;
        attribute :>> chosenSlabMb = 600;
        attribute :>> workerActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> nanInfCount = 0;
    }

    part admittedHighPressureUltraLean : VmReclaimAdaptiveRouteContract {
        attribute :>> mmapAnonDirect = 1;
        attribute :>> rssBeforeUnloadMb = 880;
        attribute :>> rssAfterUnloadMb = 295;
        attribute :>> minReclaimMb = 400;
        attribute :>> desktopPressureHigh = 1;
        attribute :>> chosenMode = 0;
        attribute :>> chosenSlabMb = 288;
        attribute :>> workerActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> nanInfCount = 0;
    }

    part rejectedMallocMagazineLeak : VmReclaimAdaptiveRouteContract {
        attribute :>> mmapAnonDirect = 0; // MUTANT_IDWR_VM_MALLOC_MAGAZINE_LEAK
        attribute :>> rssBeforeUnloadMb = 1054;
        attribute :>> rssAfterUnloadMb = 290;
        attribute :>> minReclaimMb = 400;
        attribute :>> desktopPressureHigh = 0;
        attribute :>> chosenMode = 1;
        attribute :>> chosenSlabMb = 600;
        attribute :>> workerActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> nanInfCount = 0;
    }

    part rejectedNoPhysicalReclaim : VmReclaimAdaptiveRouteContract {
        attribute :>> mmapAnonDirect = 1;
        attribute :>> rssBeforeUnloadMb = 1054;
        attribute :>> rssAfterUnloadMb = 1050; // MUTANT_IDWR_VM_NO_PHYSICAL_RECLAIM
        attribute :>> minReclaimMb = 400;
        attribute :>> desktopPressureHigh = 0;
        attribute :>> chosenMode = 1;
        attribute :>> chosenSlabMb = 600;
        attribute :>> workerActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> nanInfCount = 0;
    }

    part rejectedIgnoreDesktopPressure : VmReclaimAdaptiveRouteContract {
        attribute :>> mmapAnonDirect = 1;
        attribute :>> rssBeforeUnloadMb = 1054;
        attribute :>> rssAfterUnloadMb = 290;
        attribute :>> minReclaimMb = 400;
        attribute :>> desktopPressureHigh = 1;
        attribute :>> chosenMode = 1; // MUTANT_IDWR_IGNORE_DESKTOP_PRESSURE
        attribute :>> chosenSlabMb = 832;
        attribute :>> workerActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> nanInfCount = 0;
    }

    requirement def <'REQ-IDWR-26'> RealDarwinKernelPressureGovernorSoundness {
        doc /* Real Darwin Mach/sysctl kernel memory pressure governor MUST throttle to ultra-lean sliding (mode == 0, slab <= 320 MiB) whenever kernelPressureLevel >= 2 or availRamMb < minDesktopHeadroomMb, and preserve desktop headroom (chosenSlabMb + minDesktopHeadroomMb <= availRamMb) under normal pressure. */
    }

    part def KernelPressureGovernorContract {
        attribute totalRamMb : Integer;
        attribute availRamMb : Integer;
        attribute kernelPressureLevel : Integer;
        attribute minDesktopHeadroomMb : Integer;
        attribute governorThrottleHigh : Integer;
        attribute chosenMode : Integer;
        attribute chosenSlabMb : Integer;
        attribute activeBigModels : Integer;
        attribute nanInfCount : Integer;
    }

    calc def KernelPressureGovernorAdmitted {
        in c : KernelPressureGovernorContract;
        return ok : Boolean =
            c.totalRamMb >= 8192 and c.availRamMb <= c.totalRamMb and
            (c.kernelPressureLevel == 1 or c.kernelPressureLevel == 2 or c.kernelPressureLevel == 4) and
            c.minDesktopHeadroomMb >= 4096 and c.minDesktopHeadroomMb <= 16384 and
            c.governorThrottleHigh >= 0 and c.governorThrottleHigh <= 1 and
            c.chosenMode >= 0 and c.chosenMode <= 1 and
            c.chosenSlabMb >= 128 and c.chosenSlabMb <= 1024 and
            (not (c.kernelPressureLevel >= 2 or c.availRamMb < c.minDesktopHeadroomMb) or c.governorThrottleHigh == 1) and
            (c.governorThrottleHigh == 0 or (c.chosenMode == 0 and c.chosenSlabMb <= 320)) and
            (c.governorThrottleHigh == 1 or (c.chosenSlabMb + c.minDesktopHeadroomMb <= c.availRamMb)) and
            c.activeBigModels <= 1 and c.nanInfCount == 0;
    }

    part admittedGovNormal32g : KernelPressureGovernorContract {
        attribute :>> totalRamMb = 32768; attribute :>> availRamMb = 14000;
        attribute :>> kernelPressureLevel = 1; attribute :>> minDesktopHeadroomMb = 6144;
        attribute :>> governorThrottleHigh = 0; attribute :>> chosenMode = 1;
        attribute :>> chosenSlabMb = 832; attribute :>> activeBigModels = 1; attribute :>> nanInfCount = 0;
    }

    part admittedGovWarnThrottle : KernelPressureGovernorContract {
        attribute :>> totalRamMb = 32768; attribute :>> availRamMb = 5000;
        attribute :>> kernelPressureLevel = 2; attribute :>> minDesktopHeadroomMb = 6144;
        attribute :>> governorThrottleHigh = 1; attribute :>> chosenMode = 0;
        attribute :>> chosenSlabMb = 288; attribute :>> activeBigModels = 1; attribute :>> nanInfCount = 0;
    }

    part rejectedGovIgnoreKernelWarn : KernelPressureGovernorContract {
        attribute :>> totalRamMb = 32768; attribute :>> availRamMb = 10000;
        attribute :>> kernelPressureLevel = 2; attribute :>> minDesktopHeadroomMb = 6144;
        attribute :>> governorThrottleHigh = 0; // MUTANT_IDWR_GOV_IGNORE_KERNEL_WARN
        attribute :>> chosenMode = 1; attribute :>> chosenSlabMb = 600;
        attribute :>> activeBigModels = 1; attribute :>> nanInfCount = 0;
    }

    part rejectedGovExceedLeanSlab : KernelPressureGovernorContract {
        attribute :>> totalRamMb = 32768; attribute :>> availRamMb = 4500;
        attribute :>> kernelPressureLevel = 2; attribute :>> minDesktopHeadroomMb = 6144;
        attribute :>> governorThrottleHigh = 1; attribute :>> chosenMode = 0;
        attribute :>> chosenSlabMb = 600; // MUTANT_IDWR_GOV_EXCEED_LEAN_SLAB
        attribute :>> activeBigModels = 1; attribute :>> nanInfCount = 0;
    }

    part rejectedGovBreachHeadroom : KernelPressureGovernorContract {
        attribute :>> totalRamMb = 32768; attribute :>> availRamMb = 6500;
        attribute :>> kernelPressureLevel = 1; attribute :>> minDesktopHeadroomMb = 6144;
        attribute :>> governorThrottleHigh = 0; attribute :>> chosenMode = 1;
        attribute :>> chosenSlabMb = 832; // MUTANT_IDWR_GOV_BREACH_DESKTOP_HEADROOM
        attribute :>> activeBigModels = 1; attribute :>> nanInfCount = 0;
    }

    calc def Audit {
        return ok : Boolean =
            SparsePagerBudgetAdmitted(admittedGemma26bAndOpenJevUltraLean) and
            SparsePagerBudgetAdmitted(admittedQwen35bAndOpenJevUltraLean) and
            PingPongLfuAdmitted(admittedPingPongLfuOverlap) and
            MetalMoeMarkovAdmitted(admittedMetalMoeMarkovWave) and
            SlabFusedMultiLayerAdmitted(admittedZeroCopySlabFusedWave) and
            FullDepthSlidingWindowAdmitted(admittedGemma30lSliding256Mb) and
            FullDepthSlidingWindowAdmitted(admittedQwen41lSliding256Mb) and
            RemoteMoeHotSwapAdmitted(admittedRemoteHotSwapGemmaToQwen) and
            RemoteMoeHotSwapAdmitted(admittedRemoteStepFull40l) and
            VmReclaimAdaptiveRouteAdmitted(admittedLowPressureFull1cbReclaim) and
            VmReclaimAdaptiveRouteAdmitted(admittedHighPressureUltraLean) and
            KernelPressureGovernorAdmitted(admittedGovNormal32g) and
            KernelPressureGovernorAdmitted(admittedGovWarnThrottle) and
            not SparsePagerBudgetAdmitted(rejectedCoLoadTwoBigMoe) and
            not SparsePagerBudgetAdmitted(rejectedPagerPinAllExperts) and
            not SparsePagerBudgetAdmitted(rejectedPagerDisableReclaim) and
            not PingPongLfuAdmitted(rejectedPingPongSameSlotRace) and
            not PingPongLfuAdmitted(rejectedLfuExceedL1Cap) and
            not MetalMoeMarkovAdmitted(rejectedVptMutateActiveBank) and
            not MetalMoeMarkovAdmitted(rejectedGpuSlotSpanOverflow) and
            not MetalMoeMarkovAdmitted(rejectedGpuNanOutput) and
            not SlabFusedMultiLayerAdmitted(rejectedL1HitRequiresMemcpy) and
            not SlabFusedMultiLayerAdmitted(rejectedSlabSlotOverflow) and
            not SlabFusedMultiLayerAdmitted(rejectedMarkovJournalUnsealed) and
            not FullDepthSlidingWindowAdmitted(rejectedSlidingBankRace) and
            not FullDepthSlidingWindowAdmitted(rejectedSlidingSlabOverflow) and
            not FullDepthSlidingWindowAdmitted(rejectedSlidingCmdBloat) and
            not RemoteMoeHotSwapAdmitted(rejectedCoordHoldsGpuWeights) and
            not RemoteMoeHotSwapAdmitted(rejectedHotSwapOverlapTwoBig) and
            not RemoteMoeHotSwapAdmitted(rejectedRpcUnverifiedSeq) and
            not VmReclaimAdaptiveRouteAdmitted(rejectedMallocMagazineLeak) and
            not VmReclaimAdaptiveRouteAdmitted(rejectedNoPhysicalReclaim) and
            not VmReclaimAdaptiveRouteAdmitted(rejectedIgnoreDesktopPressure) and
            not KernelPressureGovernorAdmitted(rejectedGovIgnoreKernelWarn) and
            not KernelPressureGovernorAdmitted(rejectedGovExceedLeanSlab) and
            not KernelPressureGovernorAdmitted(rejectedGovBreachHeadroom);
    }
}
