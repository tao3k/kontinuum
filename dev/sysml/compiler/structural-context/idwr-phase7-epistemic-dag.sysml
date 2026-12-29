// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Sibling SysML v2 Formal Contract Package for Phase 50+ Epistemic DAG &
// Pluggable Judge Control Plane (`REQ-IDWR-47+`).
// Split cleanly from `idwr-phase6-delimited-serving.sysml` (`741L`) so every
// SysML specification stays `< 800L`.

package KontinuumIdwrPhase7EpistemicDag {
    private import ScalarValues::*;

    requirement def <'REQ-IDWR-47'> EpistemicJudgeAutomergeRequirement {
        doc /* Phase 50: Pluggable Live `EpistemicBranchJudge.` Driving Adaptive
             * `abort-current-continuation` Pruning & Winner Selection inside COW
             * Multi-Shot DAG Auto-Merge (`server/http-plane/features/delimited-gateway/dag-auto-merge.ss`,
             * `server/http-plane/features/delimited-gateway/http-session-routes.ss`). Must evaluate live
             * probe telemetry against `pruneThresholdMilli`, dynamically prune any
             * branch with `confMilli < pruneThresholdMilli`, select & merge the
             * highest-confidence surviving winner (`winnerConfMilli >= pruneThresholdMilli`),
             * and uphold `active_big <= 1`, `0 MB` Coordinator GPU, and `0` NaN/Inf. */
    }

    part def EpistemicJudgeAutomergeContract {
        attribute pruneThresholdMilli : Integer;
        attribute prunedBranchConfMilli : Integer;
        attribute winnerBranchConfMilli : Integer;
        attribute adaptivePrunedCount : Integer;
        attribute tokensSavedByJudge : Integer;
        attribute winnerMergedOk : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def EpistemicJudgeAutomergeAdmitted {
        in c : EpistemicJudgeAutomergeContract;
        return ok : Boolean =
            c.pruneThresholdMilli >= 100 and c.pruneThresholdMilli <= 950 and
            c.prunedBranchConfMilli < c.pruneThresholdMilli and
            c.winnerBranchConfMilli >= c.pruneThresholdMilli and
            c.winnerBranchConfMilli > c.prunedBranchConfMilli and
            c.winnerBranchConfMilli <= 1000 and
            c.adaptivePrunedCount >= 1 and
            c.tokensSavedByJudge >= 4 and
            c.winnerMergedOk == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedStrictJudgeQwenWinner : EpistemicJudgeAutomergeContract {
        attribute :>> pruneThresholdMilli = 650;
        attribute :>> prunedBranchConfMilli = 420;
        attribute :>> winnerBranchConfMilli = 910;
        attribute :>> adaptivePrunedCount = 1;
        attribute :>> tokensSavedByJudge = 8;
        attribute :>> winnerMergedOk = 1;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> totalNanInf = 0;
    }

    part admittedCustomPluggableJudge : EpistemicJudgeAutomergeContract {
        attribute :>> pruneThresholdMilli = 700;
        attribute :>> prunedBranchConfMilli = 510;
        attribute :>> winnerBranchConfMilli = 880;
        attribute :>> adaptivePrunedCount = 2;
        attribute :>> tokensSavedByJudge = 16;
        attribute :>> winnerMergedOk = 1;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> totalNanInf = 0;
    }

    part rejectedJudgeIgnoreThreshold : EpistemicJudgeAutomergeContract {
        attribute :>> pruneThresholdMilli = 650;
        attribute :>> prunedBranchConfMilli = 720;
        attribute :>> winnerBranchConfMilli = 910;
        attribute :>> adaptivePrunedCount = 1;
        attribute :>> tokensSavedByJudge = 8;
        attribute :>> winnerMergedOk = 1;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> totalNanInf = 0;
    }

    part rejectedJudgeSkipAdaptivePrune : EpistemicJudgeAutomergeContract {
        attribute :>> pruneThresholdMilli = 650;
        attribute :>> prunedBranchConfMilli = 420;
        attribute :>> winnerBranchConfMilli = 910;
        attribute :>> adaptivePrunedCount = 0;
        attribute :>> tokensSavedByJudge = 0;
        attribute :>> winnerMergedOk = 1;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> totalNanInf = 0;
    }

    part rejectedJudgePickLoser : EpistemicJudgeAutomergeContract {
        attribute :>> pruneThresholdMilli = 650;
        attribute :>> prunedBranchConfMilli = 420;
        attribute :>> winnerBranchConfMilli = 910;
        attribute :>> adaptivePrunedCount = 1;
        attribute :>> tokensSavedByJudge = 8;
        attribute :>> winnerMergedOk = 0;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-48'> VerifiedParkAutomergeRequirement {
        doc /* Phase 51: Zero-RAM-Park Verifier-Guided Multi-Shot DAG Auto-Merge
             * (`POST /v1/sessions/verified-merge`, `timeline-verified-multishot-merge!`).
             * Must explore COW multi-shot branches under `active_big <= 1`, suspend via
             * `idwr-eff-tool-suspend!` parking the big MoE to `parked_active_big == 0`
             * (reclaiming >= 256 MiB) while running an external Verifier Oracle, abort
             * failing candidates via `abort-current-continuation`, merge ONLY a verified
             * survivor into `main`, and fail closed (`400`) when zero candidates verify. */
    }

    part def VerifiedParkAutomergeContract {
        attribute candidatesVerified : Integer;
        attribute failedPrunedCount : Integer;
        attribute parkedActiveBig : Integer;
        attribute parkedReclaimedMb : Integer;
        attribute winnerVerifiedMerged : Integer;
        attribute allFailRejectedOk : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def VerifiedParkAutomergeAdmitted {
        in c : VerifiedParkAutomergeContract;
        return ok : Boolean =
            c.candidatesVerified >= 2 and c.candidatesVerified <= 64 and
            c.parkedActiveBig == 0 and
            c.parkedReclaimedMb >= 256 and
            c.failedPrunedCount >= 1 and c.failedPrunedCount < c.candidatesVerified and
            c.allFailRejectedOk == 1 and
            c.winnerVerifiedMerged == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedZeroParkVerifiedQwenMerge : VerifiedParkAutomergeContract {
        attribute :>> candidatesVerified = 2; attribute :>> failedPrunedCount = 1;
        attribute :>> parkedActiveBig = 0; attribute :>> parkedReclaimedMb = 523;
        attribute :>> winnerVerifiedMerged = 1; attribute :>> allFailRejectedOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedTriBranchZeroParkVerified : VerifiedParkAutomergeContract {
        attribute :>> candidatesVerified = 3; attribute :>> failedPrunedCount = 1;
        attribute :>> parkedActiveBig = 0; attribute :>> parkedReclaimedMb = 520;
        attribute :>> winnerVerifiedMerged = 1; attribute :>> allFailRejectedOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedVparkSkipZeroPark : VerifiedParkAutomergeContract {
        attribute :>> candidatesVerified = 2; attribute :>> failedPrunedCount = 1;
        attribute :>> parkedActiveBig = 1; attribute :>> parkedReclaimedMb = 0;
        attribute :>> winnerVerifiedMerged = 1; attribute :>> allFailRejectedOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedVparkKeepFailedBranch : VerifiedParkAutomergeContract {
        attribute :>> candidatesVerified = 2; attribute :>> failedPrunedCount = 0;
        attribute :>> parkedActiveBig = 0; attribute :>> parkedReclaimedMb = 523;
        attribute :>> winnerVerifiedMerged = 1; attribute :>> allFailRejectedOk = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedVparkMergeUnverified : VerifiedParkAutomergeContract {
        attribute :>> candidatesVerified = 2; attribute :>> failedPrunedCount = 1;
        attribute :>> parkedActiveBig = 0; attribute :>> parkedReclaimedMb = 523;
        attribute :>> winnerVerifiedMerged = 0; attribute :>> allFailRejectedOk = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-49'> FormalOracleVerifiedMergeRequirement {
        doc /* Phase 52: Real OS Subprocess Formal Oracle (`sysml -strict`) Verification
             * inside Zero-RAM-Park Multi-Shot DAG Auto-Merge (`POST /v1/sessions/verified-merge`
             * with `verifier_policy = "formal_sysml_oracle"` & CLI `/verified-merge`).
             * Must enforce a strict allow-list of sanctioned formal verifier binaries
             * (rejecting unknown oracles fail-closed with 400), spawn a real OS subprocess
             * while big MoE is parked at `parked_active_big == 0` (reclaiming >= 256 MiB),
             * prune oracle-rejected candidates via `abort-current-continuation`, merge
             * ONLY oracle-proven survivors, and uphold `active_big <= 1` + `0 MB` GPU. */
    }

    part def FormalOracleVerifiedMergeContract {
        attribute subprocessOraclesRun : Integer;
        attribute oracleExitZeroPassed : Integer;
        attribute oracleRejectedPruned : Integer;
        attribute parkedActiveBig : Integer;
        attribute parkedReclaimedMb : Integer;
        attribute allowlistEnforced : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def FormalOracleVerifiedMergeAdmitted {
        in c : FormalOracleVerifiedMergeContract;
        return ok : Boolean =
            c.subprocessOraclesRun >= 2 and c.subprocessOraclesRun <= 64 and
            c.oracleExitZeroPassed >= 1 and
            c.oracleRejectedPruned >= 1 and
            (c.oracleExitZeroPassed + c.oracleRejectedPruned) <= c.subprocessOraclesRun and
            c.parkedActiveBig == 0 and
            c.parkedReclaimedMb >= 256 and
            c.allowlistEnforced == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedSysmlSubprocOracleMerge : FormalOracleVerifiedMergeContract {
        attribute :>> subprocessOraclesRun = 2; attribute :>> oracleExitZeroPassed = 1;
        attribute :>> oracleRejectedPruned = 1; attribute :>> parkedActiveBig = 0;
        attribute :>> parkedReclaimedMb = 769; attribute :>> allowlistEnforced = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedMultiSubprocOracleMerge : FormalOracleVerifiedMergeContract {
        attribute :>> subprocessOraclesRun = 3; attribute :>> oracleExitZeroPassed = 2;
        attribute :>> oracleRejectedPruned = 1; attribute :>> parkedActiveBig = 0;
        attribute :>> parkedReclaimedMb = 523; attribute :>> allowlistEnforced = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedOracleSkipSubproc : FormalOracleVerifiedMergeContract {
        attribute :>> subprocessOraclesRun = 2; attribute :>> oracleExitZeroPassed = 0;
        attribute :>> oracleRejectedPruned = 0; attribute :>> parkedActiveBig = 0;
        attribute :>> parkedReclaimedMb = 769; attribute :>> allowlistEnforced = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedOracleSkipZeroPark : FormalOracleVerifiedMergeContract {
        attribute :>> subprocessOraclesRun = 2; attribute :>> oracleExitZeroPassed = 1;
        attribute :>> oracleRejectedPruned = 1; attribute :>> parkedActiveBig = 1;
        attribute :>> parkedReclaimedMb = 0; attribute :>> allowlistEnforced = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedOracleBypassAllowlist : FormalOracleVerifiedMergeContract {
        attribute :>> subprocessOraclesRun = 2; attribute :>> oracleExitZeroPassed = 1;
        attribute :>> oracleRejectedPruned = 1; attribute :>> parkedActiveBig = 0;
        attribute :>> parkedReclaimedMb = 769; attribute :>> allowlistEnforced = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-50'> DualFormalOracleMergeRequirement {
        doc /* Dual formal engine (SysML v2 -strict AND CBMC --z3) conjunctive
             * proof-gated multi-shot DAG auto-merge must park activeBig to 0
             * (reclaiming >= 256 MiB), execute both formal engines per candidate,
             * prune failing branches via abort-current-continuation, and merge
             * only dual-verified winners under Single-Active-Big-MoE. */
    }

    part def DualFormalOracleMergeContract {
        attribute sysmlSubprocsRun : Integer;
        attribute cbmcSubprocsRun : Integer;
        attribute dualPassedCount : Integer;
        attribute failedPrunedCount : Integer;
        attribute parkedActiveBig : Integer;
        attribute parkedReclaimedMb : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def DualFormalOracleMergeAdmitted {
        in c : DualFormalOracleMergeContract;
        return ok : Boolean =
            c.dualPassedCount >= 1 and c.dualPassedCount <= 64 and
            c.failedPrunedCount >= 1 and c.failedPrunedCount <= 64 and
            c.sysmlSubprocsRun >= 2 and c.sysmlSubprocsRun <= 64 and
            (c.dualPassedCount + c.failedPrunedCount) <= c.sysmlSubprocsRun and
            c.cbmcSubprocsRun >= 2 and c.cbmcSubprocsRun <= 64 and
            (c.dualPassedCount + c.failedPrunedCount) <= c.cbmcSubprocsRun and
            c.parkedActiveBig == 0 and
            c.parkedReclaimedMb >= 256 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedDualSysmlCbmcMerge : DualFormalOracleMergeContract {
        attribute :>> sysmlSubprocsRun = 2; attribute :>> cbmcSubprocsRun = 2;
        attribute :>> dualPassedCount = 1; attribute :>> failedPrunedCount = 1;
        attribute :>> parkedActiveBig = 0; attribute :>> parkedReclaimedMb = 769;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedTriDualFormalMerge : DualFormalOracleMergeContract {
        attribute :>> sysmlSubprocsRun = 3; attribute :>> cbmcSubprocsRun = 3;
        attribute :>> dualPassedCount = 2; attribute :>> failedPrunedCount = 1;
        attribute :>> parkedActiveBig = 0; attribute :>> parkedReclaimedMb = 524;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDualOracleSkipSysml : DualFormalOracleMergeContract {
        attribute :>> sysmlSubprocsRun = 0; attribute :>> cbmcSubprocsRun = 2;
        attribute :>> dualPassedCount = 1; attribute :>> failedPrunedCount = 1;
        attribute :>> parkedActiveBig = 0; attribute :>> parkedReclaimedMb = 769;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDualOracleSkipCbmc : DualFormalOracleMergeContract {
        attribute :>> sysmlSubprocsRun = 2; attribute :>> cbmcSubprocsRun = 0;
        attribute :>> dualPassedCount = 1; attribute :>> failedPrunedCount = 1;
        attribute :>> parkedActiveBig = 0; attribute :>> parkedReclaimedMb = 769;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedDualOracleSkipZeroPark : DualFormalOracleMergeContract {
        attribute :>> sysmlSubprocsRun = 2; attribute :>> cbmcSubprocsRun = 2;
        attribute :>> dualPassedCount = 1; attribute :>> failedPrunedCount = 1;
        attribute :>> parkedActiveBig = 1; attribute :>> parkedReclaimedMb = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-51'> ProofCarryingDagCutRequirement {
        doc /* Dual-formal-oracle verified continuation cuts must carry an FNV-1a
             * sealed proof certificate preserved across cross-PID disk reload,
             * fail closed on proof certificate tampering, and stream live SSE
             * verification events under zero-parked Single-Active-Big-MoE. */
    }

    part def ProofCarryingDagCutContract {
        attribute dualProofSealed : Integer;
        attribute sseEventsEmitted : Integer;
        attribute sseDoneOk : Integer;
        attribute diskReloadCertVerified : Integer;
        attribute certTamperRejected : Integer;
        attribute parkedActiveBig : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def ProofCarryingDagCutAdmitted {
        in c : ProofCarryingDagCutContract;
        return ok : Boolean =
            c.dualProofSealed == 1 and
            c.diskReloadCertVerified == 1 and
            c.certTamperRejected == 1 and
            c.sseEventsEmitted >= 3 and c.sseEventsEmitted <= 256 and
            c.sseDoneOk == 1 and
            c.parkedActiveBig == 0 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedProofCarryingDualSseDag : ProofCarryingDagCutContract {
        attribute :>> dualProofSealed = 1; attribute :>> sseEventsEmitted = 3;
        attribute :>> sseDoneOk = 1; attribute :>> diskReloadCertVerified = 1;
        attribute :>> certTamperRejected = 1; attribute :>> parkedActiveBig = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedMultiEventProofCarryingDag : ProofCarryingDagCutContract {
        attribute :>> dualProofSealed = 1; attribute :>> sseEventsEmitted = 5;
        attribute :>> sseDoneOk = 1; attribute :>> diskReloadCertVerified = 1;
        attribute :>> certTamperRejected = 1; attribute :>> parkedActiveBig = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPccSkipCertSeal : ProofCarryingDagCutContract {
        attribute :>> dualProofSealed = 0; attribute :>> sseEventsEmitted = 3;
        attribute :>> sseDoneOk = 1; attribute :>> diskReloadCertVerified = 0;
        attribute :>> certTamperRejected = 1; attribute :>> parkedActiveBig = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPccSkipTamperReject : ProofCarryingDagCutContract {
        attribute :>> dualProofSealed = 1; attribute :>> sseEventsEmitted = 3;
        attribute :>> sseDoneOk = 1; attribute :>> diskReloadCertVerified = 1;
        attribute :>> certTamperRejected = 0; attribute :>> parkedActiveBig = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPccSkipSseStream : ProofCarryingDagCutContract {
        attribute :>> dualProofSealed = 1; attribute :>> sseEventsEmitted = 0;
        attribute :>> sseDoneOk = 0; attribute :>> diskReloadCertVerified = 1;
        attribute :>> certTamperRejected = 1; attribute :>> parkedActiveBig = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-52'> ProofMerkleDagCacheRollbackRequirement {
        doc /* Phase 55: std/algorithm/{graph,scc,witness} CSR Tarjan SCC acyclicity
               proof, transitive Merkle DAG audit, content-addressed formal proof
               cache hits, and dirty-cone verified-cut rollback under active_big<=1. */
    }

    part def ProofMerkleDagRollbackContract {
        attribute sccAcyclic : Integer;
        attribute merkleAuditValid : Integer;
        attribute verifiedCutsInChain : Integer;
        attribute proofCacheHits : Integer;
        attribute dirtyConeDropped : Integer;
        attribute rollbackCertPreserved : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def ProofMerkleDagRollbackAdmitted {
        in c : ProofMerkleDagRollbackContract;
        return ok : Boolean =
            c.sccAcyclic == 1 and
            c.merkleAuditValid == 1 and
            c.verifiedCutsInChain >= 2 and c.verifiedCutsInChain <= 256 and
            c.proofCacheHits >= 1 and c.proofCacheHits <= 256 and
            c.dirtyConeDropped >= 1 and c.dirtyConeDropped <= 256 and
            c.rollbackCertPreserved == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedMerkleProofChainRollback : ProofMerkleDagRollbackContract {
        attribute :>> sccAcyclic = 1; attribute :>> merkleAuditValid = 1;
        attribute :>> verifiedCutsInChain = 2; attribute :>> proofCacheHits = 2;
        attribute :>> dirtyConeDropped = 1; attribute :>> rollbackCertPreserved = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedDeepMerkleProofRollback : ProofMerkleDagRollbackContract {
        attribute :>> sccAcyclic = 1; attribute :>> merkleAuditValid = 1;
        attribute :>> verifiedCutsInChain = 4; attribute :>> proofCacheHits = 3;
        attribute :>> dirtyConeDropped = 2; attribute :>> rollbackCertPreserved = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPmerkleSkipSccMerkle : ProofMerkleDagRollbackContract {
        attribute :>> sccAcyclic = 0; attribute :>> merkleAuditValid = 0;
        attribute :>> verifiedCutsInChain = 2; attribute :>> proofCacheHits = 2;
        attribute :>> dirtyConeDropped = 1; attribute :>> rollbackCertPreserved = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPmerkleSkipCacheHit : ProofMerkleDagRollbackContract {
        attribute :>> sccAcyclic = 1; attribute :>> merkleAuditValid = 1;
        attribute :>> verifiedCutsInChain = 1; attribute :>> proofCacheHits = 0;
        attribute :>> dirtyConeDropped = 1; attribute :>> rollbackCertPreserved = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPmerkleSkipDirtyRollback : ProofMerkleDagRollbackContract {
        attribute :>> sccAcyclic = 1; attribute :>> merkleAuditValid = 1;
        attribute :>> verifiedCutsInChain = 2; attribute :>> proofCacheHits = 2;
        attribute :>> dirtyConeDropped = 0; attribute :>> rollbackCertPreserved = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-53'> PersistentProofSccSchedulerRequirement {
        doc /* Phase 56: Cross-PID tamper-evident persistent ProofOracleCache ledger
               (atomic save/reload + FNV-1a seal tamper rejection + 0-subprocess
               cache hits across OS restarts) and std/algorithm/scc cycle-breaking
               critical-path LPT subgraph execution under active_big <= 1. */
    }

    part def PersistentProofSccSchedContract {
        attribute cacheCrossPidReloaded : Integer;
        attribute cacheTamperRejected : Integer;
        attribute crossPidCacheHits : Integer;
        attribute cycleDetectedAndBroken : Integer;
        attribute postBreakAcyclic : Integer;
        attribute criticalPathTasksExec : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def PersistentProofSccSchedAdmitted {
        in c : PersistentProofSccSchedContract;
        return ok : Boolean =
            c.cacheCrossPidReloaded == 1 and
            c.cacheTamperRejected == 1 and
            c.crossPidCacheHits >= 1 and c.crossPidCacheHits <= 256 and
            c.cycleDetectedAndBroken >= 1 and c.cycleDetectedAndBroken <= 256 and
            c.postBreakAcyclic == 1 and
            c.criticalPathTasksExec >= 2 and c.criticalPathTasksExec <= 256 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedCrossPidProofCacheAndSccSched : PersistentProofSccSchedContract {
        attribute :>> cacheCrossPidReloaded = 1; attribute :>> cacheTamperRejected = 1;
        attribute :>> crossPidCacheHits = 2; attribute :>> cycleDetectedAndBroken = 1;
        attribute :>> postBreakAcyclic = 1; attribute :>> criticalPathTasksExec = 3;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedMultiCycleSccSched : PersistentProofSccSchedContract {
        attribute :>> cacheCrossPidReloaded = 1; attribute :>> cacheTamperRejected = 1;
        attribute :>> crossPidCacheHits = 4; attribute :>> cycleDetectedAndBroken = 2;
        attribute :>> postBreakAcyclic = 1; attribute :>> criticalPathTasksExec = 5;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPschedSkipCacheReload : PersistentProofSccSchedContract {
        attribute :>> cacheCrossPidReloaded = 0; attribute :>> cacheTamperRejected = 1;
        attribute :>> crossPidCacheHits = 0; attribute :>> cycleDetectedAndBroken = 1;
        attribute :>> postBreakAcyclic = 1; attribute :>> criticalPathTasksExec = 3;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPschedSkipTamperReject : PersistentProofSccSchedContract {
        attribute :>> cacheCrossPidReloaded = 1; attribute :>> cacheTamperRejected = 0;
        attribute :>> crossPidCacheHits = 2; attribute :>> cycleDetectedAndBroken = 1;
        attribute :>> postBreakAcyclic = 1; attribute :>> criticalPathTasksExec = 3;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedPschedSkipCycleBreak : PersistentProofSccSchedContract {
        attribute :>> cacheCrossPidReloaded = 1; attribute :>> cacheTamperRejected = 1;
        attribute :>> crossPidCacheHits = 2; attribute :>> cycleDetectedAndBroken = 0;
        attribute :>> postBreakAcyclic = 0; attribute :>> criticalPathTasksExec = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    requirement def <'REQ-IDWR-54'> VerifiedWorkflowAutohealRequirement {
        doc /* Phase 57: Autonomous proof-gated epistemic workflow combining SCC
               cycle-breaking critical-path scheduling, zero-RAM-park dual-oracle
               proof-carrying merge, automatic dirty-cone self-healing rollback on
               unverified speculative tails, Merkle audit certification, and SSE. */
    }

    part def VerifiedWorkflowAutohealContract {
        attribute cycleBrokenAcyclic : Integer;
        attribute verifiedStepsSealed : Integer;
        attribute autoRollbackTriggered : Integer;
        attribute dirtyConeHealed : Integer;
        attribute finalMerkleCertOk : Integer;
        attribute sseFramesAndDone : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def VerifiedWorkflowAutohealAdmitted {
        in c : VerifiedWorkflowAutohealContract;
        return ok : Boolean =
            c.cycleBrokenAcyclic == 1 and
            c.verifiedStepsSealed >= 1 and c.verifiedStepsSealed <= 64 and
            c.autoRollbackTriggered == 1 and
            c.dirtyConeHealed >= 1 and c.dirtyConeHealed <= 64 and
            c.finalMerkleCertOk == 1 and
            c.sseFramesAndDone == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedAutohealVerifiedWorkflowSse : VerifiedWorkflowAutohealContract {
        attribute :>> cycleBrokenAcyclic = 1; attribute :>> verifiedStepsSealed = 1;
        attribute :>> autoRollbackTriggered = 1; attribute :>> dirtyConeHealed = 1;
        attribute :>> finalMerkleCertOk = 1; attribute :>> sseFramesAndDone = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedMultiStepAutohealWorkflow : VerifiedWorkflowAutohealContract {
        attribute :>> cycleBrokenAcyclic = 1; attribute :>> verifiedStepsSealed = 3;
        attribute :>> autoRollbackTriggered = 1; attribute :>> dirtyConeHealed = 2;
        attribute :>> finalMerkleCertOk = 1; attribute :>> sseFramesAndDone = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedVwfSkipCycleBreak : VerifiedWorkflowAutohealContract {
        attribute :>> cycleBrokenAcyclic = 0; attribute :>> verifiedStepsSealed = 1;
        attribute :>> autoRollbackTriggered = 1; attribute :>> dirtyConeHealed = 1;
        attribute :>> finalMerkleCertOk = 1; attribute :>> sseFramesAndDone = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedVwfSkipAutoRollback : VerifiedWorkflowAutohealContract {
        attribute :>> cycleBrokenAcyclic = 1; attribute :>> verifiedStepsSealed = 0;
        attribute :>> autoRollbackTriggered = 0; attribute :>> dirtyConeHealed = 0;
        attribute :>> finalMerkleCertOk = 1; attribute :>> sseFramesAndDone = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedVwfSkipFinalCertSse : VerifiedWorkflowAutohealContract {
        attribute :>> cycleBrokenAcyclic = 1; attribute :>> verifiedStepsSealed = 1;
        attribute :>> autoRollbackTriggered = 1; attribute :>> dirtyConeHealed = 1;
        attribute :>> finalMerkleCertOk = 0; attribute :>> sseFramesAndDone = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    // -----------------------------------------------------------------------
    // Phase 58 (REQ-IDWR-55): SIGKILL-Resilient Verified Workflow + Cross-PID WitnessTree Snapshot Diff
    // -----------------------------------------------------------------------
    requirement <'REQ-IDWR-55'> ResilientWorkflowWitnessDiffContractRequirement {
        doc /* A resilient verified epistemic workflow wraps SCC-scheduled zero-RAM-park
             * formal verification and dirty-cone auto-heal inside the outer delimited
             * continuation supervisor so a real OS SIGKILL on the active MoE Worker PID
             * transparently cold-boots a fresh Worker PID with zero HTTP 500s, while
             * POST /v1/sessions/diff-snapshots + CLI /diff-snapshots perform fail-closed
             * cross-PID WitnessTree Merkle diffs over FNV-1a-sealed on-disk snapshots. */
    }

    part def ResilientWorkflowWitnessDiffContract {
        attribute sigkillRecovered : Integer;
        attribute workflowAutohealedOk : Integer;
        attribute witnessDiffIdenticalOk : Integer;
        attribute witnessDiffDivergedCount : Integer;
        attribute tamperedSnapshotRejected : Integer;
        attribute zeroHttp500 : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def ResilientWorkflowWitnessDiffAdmitted {
        in c : ResilientWorkflowWitnessDiffContract;
        return ok : Boolean =
            c.sigkillRecovered >= 1 and
            c.sigkillRecovered <= 32 and
            c.workflowAutohealedOk == 1 and
            c.witnessDiffIdenticalOk == 1 and
            c.witnessDiffDivergedCount >= 1 and
            c.witnessDiffDivergedCount <= 256 and
            c.tamperedSnapshotRejected == 1 and
            c.zeroHttp500 == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedSigkillResilientWfAndWitnessDiff : ResilientWorkflowWitnessDiffContract {
        attribute :>> sigkillRecovered = 1; attribute :>> workflowAutohealedOk = 1;
        attribute :>> witnessDiffIdenticalOk = 1; attribute :>> witnessDiffDivergedCount = 2;
        attribute :>> tamperedSnapshotRejected = 1; attribute :>> zeroHttp500 = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedMultiSigkillWfAndDeepWitnessDiff : ResilientWorkflowWitnessDiffContract {
        attribute :>> sigkillRecovered = 3; attribute :>> workflowAutohealedOk = 1;
        attribute :>> witnessDiffIdenticalOk = 1; attribute :>> witnessDiffDivergedCount = 5;
        attribute :>> tamperedSnapshotRejected = 1; attribute :>> zeroHttp500 = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedRwfSkipSigkillHeal : ResilientWorkflowWitnessDiffContract {
        attribute :>> sigkillRecovered = 0; attribute :>> workflowAutohealedOk = 0;
        attribute :>> witnessDiffIdenticalOk = 1; attribute :>> witnessDiffDivergedCount = 2;
        attribute :>> tamperedSnapshotRejected = 1; attribute :>> zeroHttp500 = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedRwfSkipWitnessDiff : ResilientWorkflowWitnessDiffContract {
        attribute :>> sigkillRecovered = 1; attribute :>> workflowAutohealedOk = 1;
        attribute :>> witnessDiffIdenticalOk = 0; attribute :>> witnessDiffDivergedCount = 0;
        attribute :>> tamperedSnapshotRejected = 1; attribute :>> zeroHttp500 = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedRwfSkipTamperReject : ResilientWorkflowWitnessDiffContract {
        attribute :>> sigkillRecovered = 1; attribute :>> workflowAutohealedOk = 1;
        attribute :>> witnessDiffIdenticalOk = 1; attribute :>> witnessDiffDivergedCount = 2;
        attribute :>> tamperedSnapshotRejected = 0; attribute :>> zeroHttp500 = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    calc def Audit {
        return ok : Boolean =
            EpistemicJudgeAutomergeAdmitted(c = admittedStrictJudgeQwenWinner) and
            EpistemicJudgeAutomergeAdmitted(c = admittedCustomPluggableJudge) and
            not EpistemicJudgeAutomergeAdmitted(c = rejectedJudgeIgnoreThreshold) and
            not EpistemicJudgeAutomergeAdmitted(c = rejectedJudgeSkipAdaptivePrune) and
            not EpistemicJudgeAutomergeAdmitted(c = rejectedJudgePickLoser) and
            VerifiedParkAutomergeAdmitted(c = admittedZeroParkVerifiedQwenMerge) and
            VerifiedParkAutomergeAdmitted(c = admittedTriBranchZeroParkVerified) and
            not VerifiedParkAutomergeAdmitted(c = rejectedVparkSkipZeroPark) and
            not VerifiedParkAutomergeAdmitted(c = rejectedVparkKeepFailedBranch) and
            not VerifiedParkAutomergeAdmitted(c = rejectedVparkMergeUnverified) and
            FormalOracleVerifiedMergeAdmitted(c = admittedSysmlSubprocOracleMerge) and
            FormalOracleVerifiedMergeAdmitted(c = admittedMultiSubprocOracleMerge) and
            not FormalOracleVerifiedMergeAdmitted(c = rejectedOracleSkipSubproc) and
            not FormalOracleVerifiedMergeAdmitted(c = rejectedOracleSkipZeroPark) and
            not FormalOracleVerifiedMergeAdmitted(c = rejectedOracleBypassAllowlist) and
            DualFormalOracleMergeAdmitted(c = admittedDualSysmlCbmcMerge) and
            DualFormalOracleMergeAdmitted(c = admittedTriDualFormalMerge) and
            not DualFormalOracleMergeAdmitted(c = rejectedDualOracleSkipSysml) and
            not DualFormalOracleMergeAdmitted(c = rejectedDualOracleSkipCbmc) and
            not DualFormalOracleMergeAdmitted(c = rejectedDualOracleSkipZeroPark) and
            ProofCarryingDagCutAdmitted(c = admittedProofCarryingDualSseDag) and
            ProofCarryingDagCutAdmitted(c = admittedMultiEventProofCarryingDag) and
            not ProofCarryingDagCutAdmitted(c = rejectedPccSkipCertSeal) and
            not ProofCarryingDagCutAdmitted(c = rejectedPccSkipTamperReject) and
            not ProofCarryingDagCutAdmitted(c = rejectedPccSkipSseStream) and
            ProofMerkleDagRollbackAdmitted(c = admittedMerkleProofChainRollback) and
            ProofMerkleDagRollbackAdmitted(c = admittedDeepMerkleProofRollback) and
            not ProofMerkleDagRollbackAdmitted(c = rejectedPmerkleSkipSccMerkle) and
            not ProofMerkleDagRollbackAdmitted(c = rejectedPmerkleSkipCacheHit) and
            not ProofMerkleDagRollbackAdmitted(c = rejectedPmerkleSkipDirtyRollback) and
            PersistentProofSccSchedAdmitted(c = admittedCrossPidProofCacheAndSccSched) and
            PersistentProofSccSchedAdmitted(c = admittedMultiCycleSccSched) and
            not PersistentProofSccSchedAdmitted(c = rejectedPschedSkipCacheReload) and
            not PersistentProofSccSchedAdmitted(c = rejectedPschedSkipTamperReject) and
            not PersistentProofSccSchedAdmitted(c = rejectedPschedSkipCycleBreak) and
            VerifiedWorkflowAutohealAdmitted(c = admittedAutohealVerifiedWorkflowSse) and
            VerifiedWorkflowAutohealAdmitted(c = admittedMultiStepAutohealWorkflow) and
            not VerifiedWorkflowAutohealAdmitted(c = rejectedVwfSkipCycleBreak) and
            not VerifiedWorkflowAutohealAdmitted(c = rejectedVwfSkipAutoRollback) and
            not VerifiedWorkflowAutohealAdmitted(c = rejectedVwfSkipFinalCertSse) and
            ResilientWorkflowWitnessDiffAdmitted(c = admittedSigkillResilientWfAndWitnessDiff) and
            ResilientWorkflowWitnessDiffAdmitted(c = admittedMultiSigkillWfAndDeepWitnessDiff) and
            not ResilientWorkflowWitnessDiffAdmitted(c = rejectedRwfSkipSigkillHeal) and
            not ResilientWorkflowWitnessDiffAdmitted(c = rejectedRwfSkipWitnessDiff) and
            not ResilientWorkflowWitnessDiffAdmitted(c = rejectedRwfSkipTamperReject);
    }
}
