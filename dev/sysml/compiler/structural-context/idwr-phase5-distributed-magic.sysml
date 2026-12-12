// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 30+ Formalized Systems Magic Structural Contracts (`REQ-IDWR-27+`).
// Split cleanly from `idwr-phase4-sparse-pager.sysml` (`722L`) to keep all files `< 800L`.

package KontinuumIdwrPhase5DistributedMagic {
    private import ScalarValues::*;

    requirement def <'REQ-IDWR-27'> UnifiedFiveStageDistributedE2EPipelineSoundness {
        doc /* Unified 5-stage 2-OS-process turn (OpenJev-4B inline route -> Darwin kernel pressure governor -> mmap/munmap hot-swap -> F_NOCACHE cold PLE single-row lookup when required -> full-depth 30L/40L zero-copy Metal 3 AMX) MUST enforce activeBigModels <= 1, coordGpuMb == 0, mandatory OpenJev routing, mandatory cold PLE lookup for PLE-sharded models, governor admission, workerRssMb <= budgetMb <= 6144, and zero NaN/Inf. */
    }

    part def UnifiedE2EPipelineContract {
        attribute activeBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute openjevRoutedOk : Integer;
        attribute pleRequired : Integer;
        attribute pleLookupOk : Integer;
        attribute pleRowBytes : Integer;
        attribute moeLayersRan : Integer;
        attribute moeNanInf : Integer;
        attribute governorOk : Integer;
        attribute workerRssMb : Integer;
        attribute budgetMb : Integer;
    }

    calc def UnifiedE2EPipelineAdmitted {
        in c : UnifiedE2EPipelineContract;
        return ok : Boolean =
            c.activeBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.openjevRoutedOk == 1 and
            c.pleRequired >= 0 and c.pleRequired <= 1 and
            (c.pleRequired == 0 or (c.pleLookupOk == 1 and c.pleRowBytes >= 64 and c.pleRowBytes <= 4096)) and
            c.moeLayersRan >= 30 and c.moeLayersRan <= 64 and
            c.moeNanInf == 0 and
            c.governorOk == 1 and
            c.budgetMb >= 512 and c.budgetMb <= 6144 and
            c.workerRssMb <= c.budgetMb;
    }

    part admittedGemma30lE2ETurn : UnifiedE2EPipelineContract {
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> openjevRoutedOk = 1; attribute :>> pleRequired = 0;
        attribute :>> pleLookupOk = 0; attribute :>> pleRowBytes = 0;
        attribute :>> moeLayersRan = 30; attribute :>> moeNanInf = 0;
        attribute :>> governorOk = 1; attribute :>> workerRssMb = 1056; attribute :>> budgetMb = 6144;
    }

    part admittedQwen40lPleE2ETurn : UnifiedE2EPipelineContract {
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> openjevRoutedOk = 1; attribute :>> pleRequired = 1;
        attribute :>> pleLookupOk = 1; attribute :>> pleRowBytes = 256;
        attribute :>> moeLayersRan = 40; attribute :>> moeNanInf = 0;
        attribute :>> governorOk = 1; attribute :>> workerRssMb = 812; attribute :>> budgetMb = 6144;
    }

    part rejectedE2ESkipOpenJev : UnifiedE2EPipelineContract {
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> openjevRoutedOk = 0; // MUTANT_IDWR_E2E_SKIP_OPENJEV_ROUTE
        attribute :>> pleRequired = 1; attribute :>> pleLookupOk = 1; attribute :>> pleRowBytes = 256;
        attribute :>> moeLayersRan = 40; attribute :>> moeNanInf = 0;
        attribute :>> governorOk = 1; attribute :>> workerRssMb = 812; attribute :>> budgetMb = 6144;
    }

    part rejectedE2ESkipColdPle : UnifiedE2EPipelineContract {
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> openjevRoutedOk = 1; attribute :>> pleRequired = 1;
        attribute :>> pleLookupOk = 0; // MUTANT_IDWR_E2E_SKIP_COLD_PLE_LOOKUP
        attribute :>> pleRowBytes = 0; attribute :>> moeLayersRan = 40; attribute :>> moeNanInf = 0;
        attribute :>> governorOk = 1; attribute :>> workerRssMb = 812; attribute :>> budgetMb = 6144;
    }

    part rejectedE2EBypassGovernor : UnifiedE2EPipelineContract {
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> openjevRoutedOk = 1; attribute :>> pleRequired = 1;
        attribute :>> pleLookupOk = 1; attribute :>> pleRowBytes = 256;
        attribute :>> moeLayersRan = 40; attribute :>> moeNanInf = 0;
        attribute :>> governorOk = 0; // MUTANT_IDWR_E2E_BYPASS_KERNEL_GOV
        attribute :>> workerRssMb = 812; attribute :>> budgetMb = 6144;
    }

    requirement def <'REQ-IDWR-28'> EpistemicEpochAmortizedBurstDecodeSoundness {
        doc /* Multi-token autoregressive burst decoding under a bounded OpenJev-4B epistemic lease (1 <= epochTokens <= 64) MUST amortize OpenJev-4B routing strictly once per epoch (openjevCalls == 1), perform per-token F_NOCACHE cold PLE lookups whenever pleRequired == 1 (pleLookups == tokensGenerated), enforce live Darwin pressure guardrails (govChecks >= 1), hold coordGpuMb == 0 and activeBigModels <= 1, and stay finite within peakRssMb <= budgetMb <= 6144. */
    }

    part def EpochBurstDecodeContract {
        attribute epochTokens : Integer;
        attribute tokensGenerated : Integer;
        attribute openjevCalls : Integer;
        attribute activeBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute pleRequired : Integer;
        attribute pleLookups : Integer;
        attribute pleOk : Integer;
        attribute govChecks : Integer;
        attribute nanInf : Integer;
        attribute peakRssMb : Integer;
        attribute budgetMb : Integer;
    }

    calc def EpochBurstDecodeAdmitted {
        in c : EpochBurstDecodeContract;
        return ok : Boolean =
            c.epochTokens >= 1 and c.epochTokens <= 64 and
            c.tokensGenerated >= 1 and c.tokensGenerated <= c.epochTokens and
            c.openjevCalls == 1 and
            c.activeBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.pleRequired >= 0 and c.pleRequired <= 1 and
            (c.pleRequired == 0 or (c.pleLookups == c.tokensGenerated and c.pleOk == 1)) and
            c.govChecks >= 1 and
            c.nanInf == 0 and
            c.budgetMb >= 512 and c.budgetMb <= 6144 and
            c.peakRssMb <= c.budgetMb;
    }

    part admittedQwen32TokBurst : EpochBurstDecodeContract {
        attribute :>> epochTokens = 32; attribute :>> tokensGenerated = 32;
        attribute :>> openjevCalls = 1; attribute :>> activeBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> pleRequired = 1;
        attribute :>> pleLookups = 32; attribute :>> pleOk = 1;
        attribute :>> govChecks = 8; attribute :>> nanInf = 0;
        attribute :>> peakRssMb = 812; attribute :>> budgetMb = 6144;
    }

    part admittedGemma16TokBurst : EpochBurstDecodeContract {
        attribute :>> epochTokens = 16; attribute :>> tokensGenerated = 16;
        attribute :>> openjevCalls = 1; attribute :>> activeBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> pleRequired = 0;
        attribute :>> pleLookups = 0; attribute :>> pleOk = 0;
        attribute :>> govChecks = 4; attribute :>> nanInf = 0;
        attribute :>> peakRssMb = 1056; attribute :>> budgetMb = 6144;
    }

    part rejectedBurstUnamortizedOpenJev : EpochBurstDecodeContract {
        attribute :>> epochTokens = 16; attribute :>> tokensGenerated = 16;
        attribute :>> openjevCalls = 16; // MUTANT_IDWR_BURST_UNAMORTIZED_OPENJEV
        attribute :>> activeBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> pleRequired = 1; attribute :>> pleLookups = 16; attribute :>> pleOk = 1;
        attribute :>> govChecks = 4; attribute :>> nanInf = 0;
        attribute :>> peakRssMb = 812; attribute :>> budgetMb = 6144;
    }

    part rejectedBurstSkipPerTokenPle : EpochBurstDecodeContract {
        attribute :>> epochTokens = 16; attribute :>> tokensGenerated = 16;
        attribute :>> openjevCalls = 1; attribute :>> activeBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> pleRequired = 1;
        attribute :>> pleLookups = 1; // MUTANT_IDWR_BURST_SKIP_PER_TOKEN_PLE
        attribute :>> pleOk = 1; attribute :>> govChecks = 4; attribute :>> nanInf = 0;
        attribute :>> peakRssMb = 812; attribute :>> budgetMb = 6144;
    }

    part rejectedBurstNoMidPressureGuard : EpochBurstDecodeContract {
        attribute :>> epochTokens = 16; attribute :>> tokensGenerated = 16;
        attribute :>> openjevCalls = 1; attribute :>> activeBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> pleRequired = 1;
        attribute :>> pleLookups = 16; attribute :>> pleOk = 1;
        attribute :>> govChecks = 0; // MUTANT_IDWR_BURST_NO_MID_PRESSURE_GUARD
        attribute :>> nanInf = 0; attribute :>> peakRssMb = 812; attribute :>> budgetMb = 6144;
    }

    requirement def <'REQ-IDWR-29'> MidBurstPreemptionLosslessContinuationHandoffSoundness {
        doc /* When a live Darwin kernel pressure spike preempts a full-1cb burst mid-generation (epoch1EarlyStopped == 1), the Coordinator and Worker MUST conserve exact token counts (epoch1Tokens + epoch2Tokens == targetTokens), preserve the exact continuation token cursor (cursorMatched == 1), downshift Epoch 2 to ultra-lean sliding window (epoch2Mode == 0, epoch2SlabMb <= 320) with instant mmap/munmap reclamation >= 200 MiB, while preserving coordGpuMb == 0, activeBigModels <= 1, and totalNanInf == 0. */
    }

    part def PreemptibleContinuationHandoffContract {
        attribute targetTokens : Integer;
        attribute epoch1Tokens : Integer;
        attribute epoch2Tokens : Integer;
        attribute epoch1EarlyStopped : Integer;
        attribute cursorMatched : Integer;
        attribute epoch1Mode : Integer;
        attribute epoch2Mode : Integer;
        attribute epoch2SlabMb : Integer;
        attribute handoffReclaimedMb : Integer;
        attribute coordGpuMb : Integer;
        attribute activeBigModels : Integer;
        attribute totalNanInf : Integer;
    }

    calc def PreemptibleHandoffAdmitted {
        in c : PreemptibleContinuationHandoffContract;
        return ok : Boolean =
            c.targetTokens >= 2 and c.targetTokens <= 128 and
            c.epoch1Tokens >= 1 and
            c.epoch1EarlyStopped >= 0 and c.epoch1EarlyStopped <= 1 and
            c.coordGpuMb == 0 and c.activeBigModels <= 1 and c.totalNanInf == 0 and
            (c.epoch1Tokens + c.epoch2Tokens == c.targetTokens) and
            ((c.epoch1EarlyStopped == 0 and c.epoch2Tokens == 0) or
             (c.epoch1EarlyStopped == 1 and c.epoch2Tokens >= 1 and
              c.cursorMatched == 1 and c.epoch1Mode == 1 and c.epoch2Mode == 0 and
              c.epoch2SlabMb <= 320 and c.handoffReclaimedMb >= 200));
    }

    part admittedSteadySingleEpoch : PreemptibleContinuationHandoffContract {
        attribute :>> targetTokens = 32; attribute :>> epoch1Tokens = 32; attribute :>> epoch2Tokens = 0;
        attribute :>> epoch1EarlyStopped = 0; attribute :>> cursorMatched = 1;
        attribute :>> epoch1Mode = 1; attribute :>> epoch2Mode = 1; attribute :>> epoch2SlabMb = 600;
        attribute :>> handoffReclaimedMb = 0; attribute :>> coordGpuMb = 0;
        attribute :>> activeBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part admittedPreemptedQwenHandoff : PreemptibleContinuationHandoffContract {
        attribute :>> targetTokens = 12; attribute :>> epoch1Tokens = 4; attribute :>> epoch2Tokens = 8;
        attribute :>> epoch1EarlyStopped = 1; attribute :>> cursorMatched = 1;
        attribute :>> epoch1Mode = 1; attribute :>> epoch2Mode = 0; attribute :>> epoch2SlabMb = 256;
        attribute :>> handoffReclaimedMb = 340; attribute :>> coordGpuMb = 0;
        attribute :>> activeBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedHandoffDropTokens : PreemptibleContinuationHandoffContract {
        attribute :>> targetTokens = 12; attribute :>> epoch1Tokens = 4;
        attribute :>> epoch2Tokens = 6; // MUTANT_IDWR_HANDOFF_DROP_TOKENS
        attribute :>> epoch1EarlyStopped = 1; attribute :>> cursorMatched = 1;
        attribute :>> epoch1Mode = 1; attribute :>> epoch2Mode = 0; attribute :>> epoch2SlabMb = 256;
        attribute :>> handoffReclaimedMb = 340; attribute :>> coordGpuMb = 0;
        attribute :>> activeBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedHandoffBrokenCursor : PreemptibleContinuationHandoffContract {
        attribute :>> targetTokens = 12; attribute :>> epoch1Tokens = 4; attribute :>> epoch2Tokens = 8;
        attribute :>> epoch1EarlyStopped = 1;
        attribute :>> cursorMatched = 0; // MUTANT_IDWR_HANDOFF_BROKEN_CURSOR
        attribute :>> epoch1Mode = 1; attribute :>> epoch2Mode = 0; attribute :>> epoch2SlabMb = 256;
        attribute :>> handoffReclaimedMb = 340; attribute :>> coordGpuMb = 0;
        attribute :>> activeBigModels = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedHandoffSkipDownshift : PreemptibleContinuationHandoffContract {
        attribute :>> targetTokens = 12; attribute :>> epoch1Tokens = 4; attribute :>> epoch2Tokens = 8;
        attribute :>> epoch1EarlyStopped = 1; attribute :>> cursorMatched = 1;
        attribute :>> epoch1Mode = 1;
        attribute :>> epoch2Mode = 1; // MUTANT_IDWR_HANDOFF_SKIP_DOWNSHIFT
        attribute :>> epoch2SlabMb = 600; attribute :>> handoffReclaimedMb = 0;
        attribute :>> coordGpuMb = 0; attribute :>> activeBigModels = 1; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-30'> DelimitedContinuationAlgebraicControlPlaneSoundness {
        doc /* Native :std/control delimited continuation inference control plane (one-shot preemption/tool-suspend + on-demand COW multi-shot promotion for cross-model epistemic forking) MUST enforce nativePromptRuntime == 1, oneshotSuspends >= 1, multishotPromoted == 1, forkBranchesRun >= 2, maxActiveBigModels <= 1 even across multi-model branches, toolParkActiveBig == 0 with toolParkReclaimedMb >= 300 during external tool suspension, commitBarrierEnforced == 1, coordGpuMb == 0, and totalNanInf == 0. */
    }

    part def DelimitedControlPlaneContract {
        attribute nativePromptRuntime : Integer;
        attribute oneshotSuspends : Integer;
        attribute multishotPromoted : Integer;
        attribute forkBranchesRun : Integer;
        attribute maxActiveBigModels : Integer;
        attribute toolParkActiveBig : Integer;
        attribute toolParkReclaimedMb : Integer;
        attribute commitBarrierEnforced : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def DelimitedControlAdmitted {
        in c : DelimitedControlPlaneContract;
        return ok : Boolean =
            c.nativePromptRuntime == 1 and
            c.oneshotSuspends >= 1 and
            c.multishotPromoted == 1 and
            c.forkBranchesRun >= 2 and c.forkBranchesRun <= 8 and
            c.maxActiveBigModels <= 1 and
            c.toolParkActiveBig == 0 and
            c.toolParkReclaimedMb >= 300 and
            c.commitBarrierEnforced == 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedDelimControlDualModelFork : DelimitedControlPlaneContract {
        attribute :>> nativePromptRuntime = 1; attribute :>> oneshotSuspends = 2;
        attribute :>> multishotPromoted = 1; attribute :>> forkBranchesRun = 2;
        attribute :>> maxActiveBigModels = 1; attribute :>> toolParkActiveBig = 0;
        attribute :>> toolParkReclaimedMb = 520; attribute :>> commitBarrierEnforced = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedDelimControlThreeWayFork : DelimitedControlPlaneContract {
        attribute :>> nativePromptRuntime = 1; attribute :>> oneshotSuspends = 3;
        attribute :>> multishotPromoted = 1; attribute :>> forkBranchesRun = 3;
        attribute :>> maxActiveBigModels = 1; attribute :>> toolParkActiveBig = 0;
        attribute :>> toolParkReclaimedMb = 768; attribute :>> commitBarrierEnforced = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDelimColoadOnFork : DelimitedControlPlaneContract {
        attribute :>> nativePromptRuntime = 1; attribute :>> oneshotSuspends = 2;
        attribute :>> multishotPromoted = 1; attribute :>> forkBranchesRun = 2;
        attribute :>> maxActiveBigModels = 2; // MUTANT_IDWR_DELIM_COLOAD_ON_FORK
        attribute :>> toolParkActiveBig = 0; attribute :>> toolParkReclaimedMb = 520;
        attribute :>> commitBarrierEnforced = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDelimSkipToolPark : DelimitedControlPlaneContract {
        attribute :>> nativePromptRuntime = 1; attribute :>> oneshotSuspends = 2;
        attribute :>> multishotPromoted = 1; attribute :>> forkBranchesRun = 2;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> toolParkActiveBig = 1; // MUTANT_IDWR_DELIM_SKIP_TOOL_PARK
        attribute :>> toolParkReclaimedMb = 0; attribute :>> commitBarrierEnforced = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDelimBypassCommitBarrier : DelimitedControlPlaneContract {
        attribute :>> nativePromptRuntime = 1; attribute :>> oneshotSuspends = 2;
        attribute :>> multishotPromoted = 1; attribute :>> forkBranchesRun = 2;
        attribute :>> maxActiveBigModels = 1; attribute :>> toolParkActiveBig = 0;
        attribute :>> toolParkReclaimedMb = 520;
        attribute :>> commitBarrierEnforced = 0; // MUTANT_IDWR_DELIM_BYPASS_COMMIT_BARRIER
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-31'> CrashResilientContinuationAndEntropyPrunedSearchSoundness {
        doc /* Delimited-continuation crash recovery and entropy-gated branch pruning MUST recover every injected Worker OS SIGKILL crash (workerCrashesRecovered == workerCrashesInjected >= 1) and resume the exact suspended continuation (continuationResumedOk == 1), explore 3..16 epistemic branches while pruning at least 1 low-confidence branch without pruning all branches (1 <= branchesPruned < branchesExplored) saving >= 4 full-depth Metal AMX token steps, while strictly preserving maxActiveBigModels <= 1, coordGpuMb == 0, and totalNanInf == 0. */
    }

    part def ResilientPrunedContinuationContract {
        attribute workerCrashesInjected : Integer;
        attribute workerCrashesRecovered : Integer;
        attribute continuationResumedOk : Integer;
        attribute branchesExplored : Integer;
        attribute branchesPruned : Integer;
        attribute tokensSavedByPruning : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def ResilientPrunedContinuationAdmitted {
        in c : ResilientPrunedContinuationContract;
        return ok : Boolean =
            c.workerCrashesInjected >= 1 and c.workerCrashesInjected <= 8 and
            c.workerCrashesRecovered == c.workerCrashesInjected and
            c.continuationResumedOk == 1 and
            c.branchesExplored >= 3 and c.branchesExplored <= 16 and
            c.branchesPruned >= 1 and c.branchesPruned < c.branchesExplored and
            c.tokensSavedByPruning >= 4 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedCrashRecovery3WayPruned : ResilientPrunedContinuationContract {
        attribute :>> workerCrashesInjected = 1; attribute :>> workerCrashesRecovered = 1;
        attribute :>> continuationResumedOk = 1; attribute :>> branchesExplored = 3;
        attribute :>> branchesPruned = 1; attribute :>> tokensSavedByPruning = 12;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedMultiCrash5WayPruned : ResilientPrunedContinuationContract {
        attribute :>> workerCrashesInjected = 2; attribute :>> workerCrashesRecovered = 2;
        attribute :>> continuationResumedOk = 1; attribute :>> branchesExplored = 5;
        attribute :>> branchesPruned = 2; attribute :>> tokensSavedByPruning = 24;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedResilientDropRecovery : ResilientPrunedContinuationContract {
        attribute :>> workerCrashesInjected = 1;
        attribute :>> workerCrashesRecovered = 0; // MUTANT_IDWR_RESILIENT_DROP_RECOVERY
        attribute :>> continuationResumedOk = 0; attribute :>> branchesExplored = 3;
        attribute :>> branchesPruned = 1; attribute :>> tokensSavedByPruning = 12;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPruneAllBranches : ResilientPrunedContinuationContract {
        attribute :>> workerCrashesInjected = 1; attribute :>> workerCrashesRecovered = 1;
        attribute :>> continuationResumedOk = 1; attribute :>> branchesExplored = 3;
        attribute :>> branchesPruned = 3; // MUTANT_IDWR_PRUNE_ALL_OR_NONE
        attribute :>> tokensSavedByPruning = 36; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPruneNoComputeSaved : ResilientPrunedContinuationContract {
        attribute :>> workerCrashesInjected = 1; attribute :>> workerCrashesRecovered = 1;
        attribute :>> continuationResumedOk = 1; attribute :>> branchesExplored = 3;
        attribute :>> branchesPruned = 1;
        attribute :>> tokensSavedByPruning = 0; // MUTANT_IDWR_PRUNE_NO_COMPUTE_SAVED
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-32'> PortableContinuationCheckpointZeroRamHibernationSoundness {
        doc /* Cross-process FNV-1a-sealed portable continuation checkpointing MUST verify the integrity seal (sealVerified == 1) and fail-closed reject tampered snapshots (tamperRejected == 1), fully exit the Worker OS process to 0 MiB RAM during hibernation (hibernatedWorkerExited == 1 and hibernatedWorkerRssMb == 0), cold-boot replay into a fresh Worker OS PID with exact cursor continuity (resumedNewPid == 1, cursorExactMatch == 1, preTokens + postTokens == targetTokens), while preserving maxActiveBigModels <= 1, coordGpuMb == 0, and totalNanInf == 0. */
    }

    part def PortableContinuationCkptContract {
        attribute sealVerified : Integer;
        attribute tamperRejected : Integer;
        attribute hibernatedWorkerExited : Integer;
        attribute hibernatedWorkerRssMb : Integer;
        attribute resumedNewPid : Integer;
        attribute cursorExactMatch : Integer;
        attribute targetTokens : Integer;
        attribute preTokens : Integer;
        attribute postTokens : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def PortableContinuationCkptAdmitted {
        in c : PortableContinuationCkptContract;
        return ok : Boolean =
            c.targetTokens >= 2 and c.targetTokens <= 128 and
            c.preTokens >= 1 and c.postTokens >= 1 and
            c.sealVerified == 1 and c.tamperRejected == 1 and
            c.hibernatedWorkerExited == 1 and c.hibernatedWorkerRssMb == 0 and
            c.resumedNewPid == 1 and c.cursorExactMatch == 1 and
            (c.preTokens + c.postTokens == c.targetTokens) and
            c.maxActiveBigModels <= 1 and c.coordGpuMb == 0 and c.totalNanInf == 0;
    }

    part admittedQwenHibernateReplay32 : PortableContinuationCkptContract {
        attribute :>> sealVerified = 1; attribute :>> tamperRejected = 1;
        attribute :>> hibernatedWorkerExited = 1; attribute :>> hibernatedWorkerRssMb = 0;
        attribute :>> resumedNewPid = 1; attribute :>> cursorExactMatch = 1;
        attribute :>> targetTokens = 32; attribute :>> preTokens = 16; attribute :>> postTokens = 16;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedGemmaHibernateReplay24 : PortableContinuationCkptContract {
        attribute :>> sealVerified = 1; attribute :>> tamperRejected = 1;
        attribute :>> hibernatedWorkerExited = 1; attribute :>> hibernatedWorkerRssMb = 0;
        attribute :>> resumedNewPid = 1; attribute :>> cursorExactMatch = 1;
        attribute :>> targetTokens = 24; attribute :>> preTokens = 8; attribute :>> postTokens = 16;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedCkptAcceptTampered : PortableContinuationCkptContract {
        attribute :>> sealVerified = 1;
        attribute :>> tamperRejected = 0; // MUTANT_IDWR_CKPT_ACCEPT_TAMPERED_SEAL
        attribute :>> hibernatedWorkerExited = 1; attribute :>> hibernatedWorkerRssMb = 0;
        attribute :>> resumedNewPid = 1; attribute :>> cursorExactMatch = 1;
        attribute :>> targetTokens = 32; attribute :>> preTokens = 16; attribute :>> postTokens = 16;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedCkptSkipZeroRamHibernate : PortableContinuationCkptContract {
        attribute :>> sealVerified = 1; attribute :>> tamperRejected = 1;
        attribute :>> hibernatedWorkerExited = 0; // MUTANT_IDWR_CKPT_SKIP_ZERO_RAM_HIBERNATE
        attribute :>> hibernatedWorkerRssMb = 800;
        attribute :>> resumedNewPid = 1; attribute :>> cursorExactMatch = 1;
        attribute :>> targetTokens = 32; attribute :>> preTokens = 16; attribute :>> postTokens = 16;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedCkptBrokenConservation : PortableContinuationCkptContract {
        attribute :>> sealVerified = 1; attribute :>> tamperRejected = 1;
        attribute :>> hibernatedWorkerExited = 1; attribute :>> hibernatedWorkerRssMb = 0;
        attribute :>> resumedNewPid = 1; attribute :>> cursorExactMatch = 1;
        attribute :>> targetTokens = 32; attribute :>> preTokens = 16;
        attribute :>> postTokens = 12; // MUTANT_IDWR_CKPT_BROKEN_REPLAY_CONSERVATION
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-33'> UnifiedDesktopControlPlaneCliSoundness {
        doc /* The Server.delimited-control CLI (declared via defbuild-script exe slot) MUST execute interactive/scripted /fork, /park, /hibernate, /resume, and /quit commands cleanly (commandsExecuted >= 5, forkCmdOk == 1, parkCmdOk == 1, hibernateCmdOk == 1, resumeCmdOk == 1, workerExitZero == 1) while strictly maintaining maxActiveBigModels <= 1, coordGpuMb == 0, and totalNanInf == 0. */
    }

    part def DesktopCliSessionContract {
        attribute commandsExecuted : Integer;
        attribute forkCmdOk : Integer;
        attribute parkCmdOk : Integer;
        attribute hibernateCmdOk : Integer;
        attribute resumeCmdOk : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute workerExitZero : Integer;
        attribute totalNanInf : Integer;
    }

    calc def DesktopCliSessionAdmitted {
        in c : DesktopCliSessionContract;
        return ok : Boolean =
            c.commandsExecuted >= 5 and c.commandsExecuted <= 256 and
            c.forkCmdOk == 1 and c.parkCmdOk == 1 and
            c.hibernateCmdOk == 1 and c.resumeCmdOk == 1 and
            c.maxActiveBigModels <= 1 and c.coordGpuMb == 0 and
            c.workerExitZero == 1 and c.totalNanInf == 0;
    }

    part admittedCliFullLifecycle : DesktopCliSessionContract {
        attribute :>> commandsExecuted = 7; attribute :>> forkCmdOk = 1; attribute :>> parkCmdOk = 1;
        attribute :>> hibernateCmdOk = 1; attribute :>> resumeCmdOk = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> workerExitZero = 1; attribute :>> totalNanInf = 0;
    }

    part admittedCliLongSession : DesktopCliSessionContract {
        attribute :>> commandsExecuted = 24; attribute :>> forkCmdOk = 1; attribute :>> parkCmdOk = 1;
        attribute :>> hibernateCmdOk = 1; attribute :>> resumeCmdOk = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> workerExitZero = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedCliSkipForkOrPark : DesktopCliSessionContract {
        attribute :>> commandsExecuted = 7; attribute :>> forkCmdOk = 0; // MUTANT_IDWR_CLI_SKIP_FORK_OR_PARK
        attribute :>> parkCmdOk = 1; attribute :>> hibernateCmdOk = 1; attribute :>> resumeCmdOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> workerExitZero = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedCliSkipHibernateResume : DesktopCliSessionContract {
        attribute :>> commandsExecuted = 7; attribute :>> forkCmdOk = 1; attribute :>> parkCmdOk = 1;
        attribute :>> hibernateCmdOk = 1; attribute :>> resumeCmdOk = 0; // MUTANT_IDWR_CLI_SKIP_HIBERNATE_RESUME
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0;
        attribute :>> workerExitZero = 1; attribute :>> totalNanInf = 0;
    }

    part rejectedCliOrphanWorker : DesktopCliSessionContract {
        attribute :>> commandsExecuted = 7; attribute :>> forkCmdOk = 1; attribute :>> parkCmdOk = 1;
        attribute :>> hibernateCmdOk = 1; attribute :>> resumeCmdOk = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> workerExitZero = 0; // MUTANT_IDWR_CLI_ALLOW_ORPHAN_WORKER
        attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-34'> NativeGgufBpeTokenizerAndDelimitedStreamingEmitSoundness {
        doc /* Native GGUF BPE tokenization + delimited-continuation streaming token-piece emit (+streaming-emit) MUST load a genuine model vocabulary (32000 <= realGgufVocabSize <= 512000), encode >= 2 prompt tokens, emit every generated token piece (piecesEmitted == tokensGenerated >= 1, nonemptyDecodedPieces >= 1), honor early stop-condition abort via abort-current-continuation (stopAbortHonored == 1), while strictly preserving maxActiveBigModels <= 1, coordGpuMb == 0, and totalNanInf == 0. */
    }

    part def GgufStreamingEmitContract {
        attribute realGgufVocabSize : Integer;
        attribute promptTokensEncoded : Integer;
        attribute tokensGenerated : Integer;
        attribute piecesEmitted : Integer;
        attribute nonemptyDecodedPieces : Integer;
        attribute stopAbortHonored : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def GgufStreamingEmitAdmitted {
        in c : GgufStreamingEmitContract;
        return ok : Boolean =
            c.realGgufVocabSize >= 32000 and c.realGgufVocabSize <= 512000 and
            c.promptTokensEncoded >= 2 and c.promptTokensEncoded <= 4096 and
            c.tokensGenerated >= 1 and c.piecesEmitted == c.tokensGenerated and
            c.nonemptyDecodedPieces >= 1 and c.stopAbortHonored == 1 and
            c.maxActiveBigModels <= 1 and c.coordGpuMb == 0 and c.totalNanInf == 0;
    }

    part admittedQwen248kStreamEmit : GgufStreamingEmitContract {
        attribute :>> realGgufVocabSize = 248320; attribute :>> promptTokensEncoded = 9;
        attribute :>> tokensGenerated = 16; attribute :>> piecesEmitted = 16;
        attribute :>> nonemptyDecodedPieces = 16; attribute :>> stopAbortHonored = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedGemma262kStreamEmit : GgufStreamingEmitContract {
        attribute :>> realGgufVocabSize = 262144; attribute :>> promptTokensEncoded = 7;
        attribute :>> tokensGenerated = 8; attribute :>> piecesEmitted = 8;
        attribute :>> nonemptyDecodedPieces = 8; attribute :>> stopAbortHonored = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedStreamFakeTinyVocab : GgufStreamingEmitContract {
        attribute :>> realGgufVocabSize = 256; // MUTANT_IDWR_STREAM_FAKE_TINY_VOCAB
        attribute :>> promptTokensEncoded = 9; attribute :>> tokensGenerated = 16;
        attribute :>> piecesEmitted = 16; attribute :>> nonemptyDecodedPieces = 16;
        attribute :>> stopAbortHonored = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedStreamDropEmittedPiece : GgufStreamingEmitContract {
        attribute :>> realGgufVocabSize = 248320; attribute :>> promptTokensEncoded = 9;
        attribute :>> tokensGenerated = 16;
        attribute :>> piecesEmitted = 12; // MUTANT_IDWR_STREAM_DROP_EMITTED_PIECE
        attribute :>> nonemptyDecodedPieces = 12; attribute :>> stopAbortHonored = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedStreamIgnoreStopAbort : GgufStreamingEmitContract {
        attribute :>> realGgufVocabSize = 248320; attribute :>> promptTokensEncoded = 9;
        attribute :>> tokensGenerated = 16; attribute :>> piecesEmitted = 16;
        attribute :>> nonemptyDecodedPieces = 16;
        attribute :>> stopAbortHonored = 0; // MUTANT_IDWR_STREAM_IGNORE_STOP_ABORT
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-35'> OpenAiSseDelimitedStreamingGatewaySoundness {
        doc /* The OpenAI-compatible HTTP/1.1 + SSE streaming gateway (+http-sse) MUST serve /health and /v1/models with HTTP 200 (health200Ok == 1, models200Ok == 1), stream /v1/chat/completions over text/event-stream with >= 4 data chunks and terminating [DONE] sentinel (sse200Ok == 1, sseDataChunks >= 4, sseDoneSentinel == 1), arm an unbypassable commit barrier before flushing SSE bytes (commitBarrierArmed == 1), and maintain maxActiveBigModels <= 1, coordGpuMb == 0, and totalNanInf == 0. */
    }

    part def OpenAiSseGatewayContract {
        attribute health200Ok : Integer;
        attribute models200Ok : Integer;
        attribute sse200Ok : Integer;
        attribute sseDataChunks : Integer;
        attribute sseDoneSentinel : Integer;
        attribute commitBarrierArmed : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def OpenAiSseGatewayAdmitted {
        in c : OpenAiSseGatewayContract;
        return ok : Boolean =
            c.health200Ok == 1 and c.models200Ok == 1 and
            c.sse200Ok == 1 and c.sseDataChunks >= 4 and c.sseDataChunks <= 4096 and
            c.sseDoneSentinel == 1 and c.commitBarrierArmed == 1 and
            c.maxActiveBigModels <= 1 and c.coordGpuMb == 0 and c.totalNanInf == 0;
    }

    part admittedOpenAiSseQwen12 : OpenAiSseGatewayContract {
        attribute :>> health200Ok = 1; attribute :>> models200Ok = 1; attribute :>> sse200Ok = 1;
        attribute :>> sseDataChunks = 12; attribute :>> sseDoneSentinel = 1;
        attribute :>> commitBarrierArmed = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedOpenAiSseGemma8 : OpenAiSseGatewayContract {
        attribute :>> health200Ok = 1; attribute :>> models200Ok = 1; attribute :>> sse200Ok = 1;
        attribute :>> sseDataChunks = 8; attribute :>> sseDoneSentinel = 1;
        attribute :>> commitBarrierArmed = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedSseSkipHealth : OpenAiSseGatewayContract {
        attribute :>> health200Ok = 0; // MUTANT_IDWR_SSE_SKIP_HEALTH_OR_MODELS
        attribute :>> models200Ok = 1; attribute :>> sse200Ok = 1; attribute :>> sseDataChunks = 12;
        attribute :>> sseDoneSentinel = 1; attribute :>> commitBarrierArmed = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedSseMissingDone : OpenAiSseGatewayContract {
        attribute :>> health200Ok = 1; attribute :>> models200Ok = 1; attribute :>> sse200Ok = 1;
        attribute :>> sseDataChunks = 12;
        attribute :>> sseDoneSentinel = 0; // MUTANT_IDWR_SSE_MISSING_DONE_SENTINEL
        attribute :>> commitBarrierArmed = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedSseUnarmedBarrier : OpenAiSseGatewayContract {
        attribute :>> health200Ok = 1; attribute :>> models200Ok = 1; attribute :>> sse200Ok = 1;
        attribute :>> sseDataChunks = 12; attribute :>> sseDoneSentinel = 1;
        attribute :>> commitBarrierArmed = 0; // MUTANT_IDWR_SSE_UNARMED_COMMIT_BARRIER
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-36'> SseClientDisconnectDelimitedContinuationAbortSoundness {
        doc /* When an HTTP SSE client closes its TCP socket mid-stream, the gateway MUST detect the broken pipe and immediately abort the delimited continuation (disconnectAbortTriggered == 1), stop before completing all requested tokens saving >= 4 Metal AMX token steps (chunksSentBeforeDisconnect < requestedTokens, tokensSavedByAbort >= 4), remain healthy for subsequent requests (serverHealthyAfterDisconnect == 1), and maintain maxActiveBigModels <= 1, coordGpuMb == 0, and totalNanInf == 0. */
    }

    part def SseDisconnectAbortContract {
        attribute requestedTokens : Integer;
        attribute chunksSentBeforeDisconnect : Integer;
        attribute disconnectAbortTriggered : Integer;
        attribute tokensSavedByAbort : Integer;
        attribute serverHealthyAfterDisconnect : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def SseDisconnectAbortAdmitted {
        in c : SseDisconnectAbortContract;
        return ok : Boolean =
            c.requestedTokens >= 8 and c.requestedTokens <= 4096 and
            c.chunksSentBeforeDisconnect >= 1 and
            c.disconnectAbortTriggered == 1 and
            c.chunksSentBeforeDisconnect < c.requestedTokens and
            c.tokensSavedByAbort >= 4 and
            c.serverHealthyAfterDisconnect == 1 and
            c.maxActiveBigModels <= 1 and c.coordGpuMb == 0 and c.totalNanInf == 0;
    }

    part admittedDisconnAbortQwen24 : SseDisconnectAbortContract {
        attribute :>> requestedTokens = 24; attribute :>> chunksSentBeforeDisconnect = 8;
        attribute :>> disconnectAbortTriggered = 1; attribute :>> tokensSavedByAbort = 16;
        attribute :>> serverHealthyAfterDisconnect = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedDisconnAbortGemma16 : SseDisconnectAbortContract {
        attribute :>> requestedTokens = 16; attribute :>> chunksSentBeforeDisconnect = 5;
        attribute :>> disconnectAbortTriggered = 1; attribute :>> tokensSavedByAbort = 11;
        attribute :>> serverHealthyAfterDisconnect = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDisconnIgnoreBrokenPipe : SseDisconnectAbortContract {
        attribute :>> requestedTokens = 24; attribute :>> chunksSentBeforeDisconnect = 8;
        attribute :>> disconnectAbortTriggered = 0; // MUTANT_IDWR_DISCONN_IGNORE_BROKEN_PIPE
        attribute :>> tokensSavedByAbort = 16; attribute :>> serverHealthyAfterDisconnect = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDisconnNoComputeSaved : SseDisconnectAbortContract {
        attribute :>> requestedTokens = 24; attribute :>> chunksSentBeforeDisconnect = 24;
        attribute :>> disconnectAbortTriggered = 1;
        attribute :>> tokensSavedByAbort = 0; // MUTANT_IDWR_DISCONN_NO_COMPUTE_SAVED
        attribute :>> serverHealthyAfterDisconnect = 1; attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDisconnCrashServerAfter : SseDisconnectAbortContract {
        attribute :>> requestedTokens = 24; attribute :>> chunksSentBeforeDisconnect = 8;
        attribute :>> disconnectAbortTriggered = 1; attribute :>> tokensSavedByAbort = 16;
        attribute :>> serverHealthyAfterDisconnect = 0; // MUTANT_IDWR_DISCONN_CRASH_SERVER_AFTER
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    calc def Audit {
        return ok : Boolean =
            UnifiedE2EPipelineAdmitted(admittedGemma30lE2ETurn) and
            UnifiedE2EPipelineAdmitted(admittedQwen40lPleE2ETurn) and
            not UnifiedE2EPipelineAdmitted(rejectedE2ESkipOpenJev) and
            not UnifiedE2EPipelineAdmitted(rejectedE2ESkipColdPle) and
            not UnifiedE2EPipelineAdmitted(rejectedE2EBypassGovernor) and
            EpochBurstDecodeAdmitted(admittedQwen32TokBurst) and
            EpochBurstDecodeAdmitted(admittedGemma16TokBurst) and
            not EpochBurstDecodeAdmitted(rejectedBurstUnamortizedOpenJev) and
            not EpochBurstDecodeAdmitted(rejectedBurstSkipPerTokenPle) and
            not EpochBurstDecodeAdmitted(rejectedBurstNoMidPressureGuard) and
            PreemptibleHandoffAdmitted(admittedSteadySingleEpoch) and
            PreemptibleHandoffAdmitted(admittedPreemptedQwenHandoff) and
            not PreemptibleHandoffAdmitted(rejectedHandoffDropTokens) and
            not PreemptibleHandoffAdmitted(rejectedHandoffBrokenCursor) and
            not PreemptibleHandoffAdmitted(rejectedHandoffSkipDownshift) and
            DelimitedControlAdmitted(admittedDelimControlDualModelFork) and
            DelimitedControlAdmitted(admittedDelimControlThreeWayFork) and
            not DelimitedControlAdmitted(rejectedDelimColoadOnFork) and
            not DelimitedControlAdmitted(rejectedDelimSkipToolPark) and
            not DelimitedControlAdmitted(rejectedDelimBypassCommitBarrier) and
            ResilientPrunedContinuationAdmitted(admittedCrashRecovery3WayPruned) and
            ResilientPrunedContinuationAdmitted(admittedMultiCrash5WayPruned) and
            not ResilientPrunedContinuationAdmitted(rejectedResilientDropRecovery) and
            not ResilientPrunedContinuationAdmitted(rejectedPruneAllBranches) and
            not ResilientPrunedContinuationAdmitted(rejectedPruneNoComputeSaved) and
            PortableContinuationCkptAdmitted(admittedQwenHibernateReplay32) and
            PortableContinuationCkptAdmitted(admittedGemmaHibernateReplay24) and
            not PortableContinuationCkptAdmitted(rejectedCkptAcceptTampered) and
            not PortableContinuationCkptAdmitted(rejectedCkptSkipZeroRamHibernate) and
            not PortableContinuationCkptAdmitted(rejectedCkptBrokenConservation) and
            DesktopCliSessionAdmitted(admittedCliFullLifecycle) and
            DesktopCliSessionAdmitted(admittedCliLongSession) and
            not DesktopCliSessionAdmitted(rejectedCliSkipForkOrPark) and
            not DesktopCliSessionAdmitted(rejectedCliSkipHibernateResume) and
            not DesktopCliSessionAdmitted(rejectedCliOrphanWorker) and
            GgufStreamingEmitAdmitted(admittedQwen248kStreamEmit) and
            GgufStreamingEmitAdmitted(admittedGemma262kStreamEmit) and
            not GgufStreamingEmitAdmitted(rejectedStreamFakeTinyVocab) and
            not GgufStreamingEmitAdmitted(rejectedStreamDropEmittedPiece) and
            not GgufStreamingEmitAdmitted(rejectedStreamIgnoreStopAbort) and
            OpenAiSseGatewayAdmitted(admittedOpenAiSseQwen12) and
            OpenAiSseGatewayAdmitted(admittedOpenAiSseGemma8) and
            not OpenAiSseGatewayAdmitted(rejectedSseSkipHealth) and
            not OpenAiSseGatewayAdmitted(rejectedSseMissingDone) and
            not OpenAiSseGatewayAdmitted(rejectedSseUnarmedBarrier) and
            SseDisconnectAbortAdmitted(admittedDisconnAbortQwen24) and
            SseDisconnectAbortAdmitted(admittedDisconnAbortGemma16) and
            not SseDisconnectAbortAdmitted(rejectedDisconnIgnoreBrokenPipe) and
            not SseDisconnectAbortAdmitted(rejectedDisconnNoComputeSaved) and
            not SseDisconnectAbortAdmitted(rejectedDisconnCrashServerAfter);
    }
}
