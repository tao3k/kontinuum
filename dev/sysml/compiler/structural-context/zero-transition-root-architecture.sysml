// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Root-Architecture Contract (ADR-0071, Stage XXI-0).
// Validates the 3 zero-transition architectural pillars plus anti-silo and
// domain-FFI decoupling bounds via `KontinuumRootArchitecture::Audit()`.
package KontinuumRootArchitecture {
    private import ScalarValues::*;

    part def MeasuredM2ProSiliconRoofline {
        doc /* Direct standalone Metal microbenchmark constants on Apple M2 Pro
             * (19-core GPU, Metal 4, 32 GiB RAM, Ternary-Bonsai-2.5-27B N=17408 K=5120).
             * Supersedes datasheet 200 GB/s and 6.8 TFLOPS FP16 estimates. */
        attribute dramReadCeilingTenthGBs : Integer = 1489;   // 148.9 GB/s
        attribute amxZeroUnpackHundredthTF : Integer = 356;   // 3.56 TFLOPS
        attribute ptq1Clut16x32HundredthTF : Integer = 182;   // 1.82 TFLOPS (1.570 ms)
        attribute ptq1Clut16x32Us : Integer = 1570;
        attribute mpsFp16B16Us : Integer = 4362;              // 2.78x slower than PTQ1_0
        attribute ptq1Alu16x32Us : Integer = 1604;            // 0.98x (disproved)
        attribute ptq1F16Acc16x32Us : Integer = 1531;         // 1.025x (disproved)
        attribute ptq1TwoBit16x32Us : Integer = 1464;         // 1.07x at +14.3% RAM (disproved)
        attribute b1Nr4Us : Integer = 250;                    // 78.0 GB/s baseline
        attribute b1TmacSramUs : Integer = 911;               // 3.6x slower (disproved)
        attribute denseT3ActiveParamsM : Integer = 37760;     // 37.76B (96L + lm_head)
        attribute sparseMoeActiveParamsM : Integer = 3000;    // 3.00B (e.g., 35B-A3B)
    }

    part def SpecFrontierContract {
        attribute activeVerifierEngines : Integer;
        attribute nNodes : Integer;
        attribute maxBatch : Integer;
        attribute topologicalParentsStrict : Boolean;         // parent[i] < i
        attribute sameReqParentEdges : Boolean;               // req_id[parent[i]] == req_id[i]
        attribute supportsResumeCore1Stage : Boolean;         // entry_stage = 1 (40L skip)
        attribute supportsMixedTargetPass : Boolean;          // T=1 <-> T=3 inside one wave
        attribute mutatedInPlace : Boolean;
        attribute partialCommit : Boolean;
        // faultCode: 0 = ok, -1 = safe pre-mutation retry, -2 = fatal fail-closed
        attribute faultCode : Integer;
        attribute dualSlotLiveWired : Boolean;
    }

    part def SparseSsmStateContract {
        attribute activePasses : Integer;
        attribute maxPasses : Integer;
        attribute allocatedPasses : Integer;
        attribute slotsPerCorePass : Integer;                 // 12 SSM layers per 16L core on 27B
        attribute preludeAndCodaSsmSlots : Integer;           // 36 non-core SSM layers on 27B
        attribute allocatedSsmSlots : Integer;                // preludeAndCoda + activePasses * 12
        attribute chainLenW : Integer;
        attribute checkpointStrideS : Integer;
        attribute storedCheckpoints : Integer;                // exact ceil(W / S)
        attribute maxReplaySteps : Integer;                   // strictly < S
        attribute postCommitRingAdvised : Boolean;
        attribute soleOwnerZeroCloneBorrow : Boolean;
    }

    part def ActiveParamTrafficContract {
        attribute coldDraftBytesHundredMB : Integer;          // in 0.1 GB units
        attribute coldVerifyBytesHundredMB : Integer;         // in 0.1 GB units
        attribute legacySelfSpecTotalHundredMB : Integer;     // 300 = 30.0 GB on 27B Cold R=2
        attribute sparseMoeActiveParamsM : Integer;
        attribute denseLoopedActiveParamsM : Integer;
        attribute moeStrataLiveWired : Boolean;
        attribute disprovedKernelRewriteEnabled : Boolean;
    }

    part def SingleSourceCodegenContract {
        attribute migratedKernelFamilies : Integer;
        attribute shadowHandwrittenHeaders : Integer;
        attribute activeShaderDigest : Integer;
        attribute generatedAstDigest : Integer;
        attribute governorActorLiveWired : Boolean;
    }

    part def HotPathWiringAndFfiContract {
        attribute claimedLiveInDocs : Boolean;
        attribute hotPathCallers : Integer;
        attribute metricsOnlyCallers : Integer;
        // Step 0 domain-direct FFI decoupling invariant (implemented in sibling session)
        attribute domainDependents : Integer;
        attribute totalServerModules : Integer;
        attribute maxAbiHeaderLines : Integer;
    }

    calc def SpecFrontierAdmitted {
        in c : SpecFrontierContract;
        return : Boolean =
            (c.activeVerifierEngines == 1) and
            (c.nNodes >= 1) and
            (c.nNodes <= c.maxBatch) and
            c.topologicalParentsStrict and
            c.sameReqParentEdges and
            c.supportsResumeCore1Stage and
            c.supportsMixedTargetPass and
            c.dualSlotLiveWired and
            ((c.faultCode == 0 and not c.partialCommit) or
             (c.faultCode == -1 and not c.mutatedInPlace and not c.partialCommit) or
             (c.faultCode == -2));
    }

    calc def SparseSsmAdmitted {
        in s : SparseSsmStateContract;
        return : Boolean =
            (s.activePasses >= 1) and
            (s.activePasses <= s.maxPasses) and
            (s.allocatedPasses == s.activePasses) and
            (s.allocatedSsmSlots == s.preludeAndCodaSsmSlots + s.activePasses * s.slotsPerCorePass) and
            (s.chainLenW >= 1) and
            (s.checkpointStrideS >= 2) and
            (s.storedCheckpoints >= 1) and
            (s.storedCheckpoints * s.checkpointStrideS >= s.chainLenW) and
            ((s.storedCheckpoints - 1) * s.checkpointStrideS < s.chainLenW) and
            (s.maxReplaySteps >= 0) and
            (s.maxReplaySteps < s.checkpointStrideS) and
            s.postCommitRingAdvised and
            s.soleOwnerZeroCloneBorrow;
    }

    calc def ActiveParamTrafficAdmitted {
        in t : ActiveParamTrafficContract;
        return : Boolean =
            (t.coldDraftBytesHundredMB + t.coldVerifyBytesHundredMB < t.legacySelfSpecTotalHundredMB) and
            (t.sparseMoeActiveParamsM * 10 < t.denseLoopedActiveParamsM) and
            t.moeStrataLiveWired and
            not t.disprovedKernelRewriteEnabled;
    }

    calc def SingleSourceCodegenAdmitted {
        in g : SingleSourceCodegenContract;
        return : Boolean =
            (g.migratedKernelFamilies >= 1) and
            (g.shadowHandwrittenHeaders == 0) and
            (g.activeShaderDigest == g.generatedAstDigest) and
            g.governorActorLiveWired;
    }

    calc def HotPathWiringAndFfiAdmitted {
        in w : HotPathWiringAndFfiContract;
        return : Boolean =
            ((not w.claimedLiveInDocs) or (w.hotPathCallers >= 1)) and
            (w.domainDependents >= 1) and
            (w.domainDependents < w.totalServerModules) and
            (w.maxAbiHeaderLines < 800);
    }

    calc def RooflineFactsConsistent {
        in r : MeasuredM2ProSiliconRoofline;
        return : Boolean =
            (r.ptq1Clut16x32Us * 2 < r.mpsFp16B16Us) and      // raw PTQ1_0 > 2x faster than MPS FP16
            (r.ptq1Alu16x32Us > r.ptq1Clut16x32Us) and        // ALU-only slower than CLUT
            (r.b1TmacSramUs > r.b1Nr4Us * 3) and              // T-MAC > 3x slower than b1_nr4
            (r.ptq1Clut16x32HundredthTF * 2 > r.amxZeroUnpackHundredthTF) and // > 50% peak AMX
            (r.sparseMoeActiveParamsM * 12 < r.denseT3ActiveParamsM);         // > 12x fewer active params
    }

    // --- Admitted target-architecture witnesses ---
    part measuredRoofline : MeasuredM2ProSiliconRoofline;

    part admittedFrontierOk : SpecFrontierContract {
        attribute :>> activeVerifierEngines = 1;
        attribute :>> nNodes = 16;
        attribute :>> maxBatch = 32;
        attribute :>> topologicalParentsStrict = true;
        attribute :>> sameReqParentEdges = true;
        attribute :>> supportsResumeCore1Stage = true;
        attribute :>> supportsMixedTargetPass = true;
        attribute :>> mutatedInPlace = true;
        attribute :>> partialCommit = false;
        attribute :>> faultCode = 0;
        attribute :>> dualSlotLiveWired = true;
    }

    part admittedFrontierFatalFailClosed : SpecFrontierContract {
        attribute :>> activeVerifierEngines = 1;
        attribute :>> nNodes = 8;
        attribute :>> maxBatch = 32;
        attribute :>> topologicalParentsStrict = true;
        attribute :>> sameReqParentEdges = true;
        attribute :>> supportsResumeCore1Stage = true;
        attribute :>> supportsMixedTargetPass = true;
        attribute :>> mutatedInPlace = true;
        attribute :>> partialCommit = true;
        attribute :>> faultCode = -2;
        attribute :>> dualSlotLiveWired = true;
    }

    part admittedSparseSsm27B : SparseSsmStateContract {
        attribute :>> activePasses = 3;
        attribute :>> maxPasses = 4;
        attribute :>> allocatedPasses = 3;
        attribute :>> slotsPerCorePass = 12;
        attribute :>> preludeAndCodaSsmSlots = 36;
        attribute :>> allocatedSsmSlots = 72;                // vs 84 legacy (-14.3%)
        attribute :>> chainLenW = 16;
        attribute :>> checkpointStrideS = 4;
        attribute :>> storedCheckpoints = 4;                 // ceil(16 / 4) = 4 (-75% slots, -78.6% bytes)
        attribute :>> maxReplaySteps = 3;                    // S - 1 < S
        attribute :>> postCommitRingAdvised = true;
        attribute :>> soleOwnerZeroCloneBorrow = true;
    }

    part admittedTraffic27BMoe : ActiveParamTrafficContract {
        attribute :>> coldDraftBytesHundredMB = 37;          // 3.7 GB tiny draft / MTP
        attribute :>> coldVerifyBytesHundredMB = 49;         // 4.9 GB RESUME_CORE1 verify (total 8.6 GB)
        attribute :>> legacySelfSpecTotalHundredMB = 300;    // 30.0 GB legacy cold R=2
        attribute :>> sparseMoeActiveParamsM = 3000;
        attribute :>> denseLoopedActiveParamsM = 37760;
        attribute :>> moeStrataLiveWired = true;
        attribute :>> disprovedKernelRewriteEnabled = false;
    }

    part admittedCodegen : SingleSourceCodegenContract {
        attribute :>> migratedKernelFamilies = 1;
        attribute :>> shadowHandwrittenHeaders = 0;
        attribute :>> activeShaderDigest = 918273645;
        attribute :>> generatedAstDigest = 918273645;
        attribute :>> governorActorLiveWired = true;
    }

    part admittedLiveWiring : HotPathWiringAndFfiContract {
        attribute :>> claimedLiveInDocs = true;
        attribute :>> hotPathCallers = 2;
        attribute :>> metricsOnlyCallers = 1;
        attribute :>> domainDependents = 8;
        attribute :>> totalServerModules = 45;
        attribute :>> maxAbiHeaderLines = 420;
    }

    part admittedHonestPendingDoc : HotPathWiringAndFfiContract {
        attribute :>> claimedLiveInDocs = false;
        attribute :>> hotPathCallers = 0;
        attribute :>> metricsOnlyCallers = 1;
        attribute :>> domainDependents = 6;
        attribute :>> totalServerModules = 45;
        attribute :>> maxAbiHeaderLines = 420;
    }

    // --- Rejected legacy / mutant witnesses ---
    part rejectedSixVerifierLegacy : SpecFrontierContract {
        attribute :>> activeVerifierEngines = 6;
        attribute :>> nNodes = 16;
        attribute :>> maxBatch = 32;
        attribute :>> topologicalParentsStrict = true;
        attribute :>> sameReqParentEdges = true;
        attribute :>> supportsResumeCore1Stage = true;
        attribute :>> supportsMixedTargetPass = false;
        attribute :>> mutatedInPlace = false;
        attribute :>> partialCommit = false;
        attribute :>> faultCode = 0;
        attribute :>> dualSlotLiveWired = false;
    }

    part rejectedRetryAfterMutation : SpecFrontierContract {
        attribute :>> activeVerifierEngines = 1;
        attribute :>> nNodes = 8;
        attribute :>> maxBatch = 32;
        attribute :>> topologicalParentsStrict = true;
        attribute :>> sameReqParentEdges = true;
        attribute :>> supportsResumeCore1Stage = true;
        attribute :>> supportsMixedTargetPass = true;
        attribute :>> mutatedInPlace = true;
        attribute :>> partialCommit = false;
        attribute :>> faultCode = -1;                        // illegal retry after in-place borrow write
        attribute :>> dualSlotLiveWired = true;
    }

    part rejectedMaxPassesOverAllocSsm : SparseSsmStateContract {
        attribute :>> activePasses = 3;
        attribute :>> maxPasses = 4;
        attribute :>> allocatedPasses = 4;                   // 12 dead pass-3 slots (84 vs 72)
        attribute :>> slotsPerCorePass = 12;
        attribute :>> preludeAndCodaSsmSlots = 36;
        attribute :>> allocatedSsmSlots = 84;
        attribute :>> chainLenW = 16;
        attribute :>> checkpointStrideS = 4;
        attribute :>> storedCheckpoints = 4;
        attribute :>> maxReplaySteps = 3;
        attribute :>> postCommitRingAdvised = true;
        attribute :>> soleOwnerZeroCloneBorrow = true;
    }

    part rejectedDenseSsmRing : SparseSsmStateContract {
        attribute :>> activePasses = 3;
        attribute :>> maxPasses = 4;
        attribute :>> allocatedPasses = 3;
        attribute :>> slotsPerCorePass = 12;
        attribute :>> preludeAndCodaSsmSlots = 36;
        attribute :>> allocatedSsmSlots = 72;
        attribute :>> chainLenW = 16;
        attribute :>> checkpointStrideS = 1;                 // dense per-token ring forbidden
        attribute :>> storedCheckpoints = 16;
        attribute :>> maxReplaySteps = 0;
        attribute :>> postCommitRingAdvised = true;
        attribute :>> soleOwnerZeroCloneBorrow = true;
    }

    part rejectedDisprovedKernelRewrite : ActiveParamTrafficContract {
        attribute :>> coldDraftBytesHundredMB = 37;
        attribute :>> coldVerifyBytesHundredMB = 49;
        attribute :>> legacySelfSpecTotalHundredMB = 300;
        attribute :>> sparseMoeActiveParamsM = 3000;
        attribute :>> denseLoopedActiveParamsM = 37760;
        attribute :>> moeStrataLiveWired = true;
        attribute :>> disprovedKernelRewriteEnabled = true;  // T-MAC / ALU-only / .q2t sidecar
    }

    part rejectedShadowShaderDualTrack : SingleSourceCodegenContract {
        attribute :>> migratedKernelFamilies = 1;
        attribute :>> shadowHandwrittenHeaders = 1;          // dual-track shadow .h forbidden
        attribute :>> activeShaderDigest = 111111111;
        attribute :>> generatedAstDigest = 918273645;
        attribute :>> governorActorLiveWired = true;
    }

    part rejectedTelemetryOnlySiloClaim : HotPathWiringAndFfiContract {
        attribute :>> claimedLiveInDocs = true;
        attribute :>> hotPathCallers = 0;                    // imported only by metrics-routes.ss
        attribute :>> metricsOnlyCallers = 1;
        attribute :>> domainDependents = 8;
        attribute :>> totalServerModules = 45;
        attribute :>> maxAbiHeaderLines = 420;
    }

    part rejectedUmbrellaFfiFanout : HotPathWiringAndFfiContract {
        attribute :>> claimedLiveInDocs = true;
        attribute :>> hotPathCallers = 2;
        attribute :>> metricsOnlyCallers = 1;
        attribute :>> domainDependents = 45;                 // all 45 modules coupled to umbrella
        attribute :>> totalServerModules = 45;
        attribute :>> maxAbiHeaderLines = 800;               // hits/exceeds 800L ceiling
    }

    calc def Audit {
        return : Boolean =
            RooflineFactsConsistent(measuredRoofline) and
            SpecFrontierAdmitted(admittedFrontierOk) and
            SpecFrontierAdmitted(admittedFrontierFatalFailClosed) and
            SparseSsmAdmitted(admittedSparseSsm27B) and
            ActiveParamTrafficAdmitted(admittedTraffic27BMoe) and
            SingleSourceCodegenAdmitted(admittedCodegen) and
            HotPathWiringAndFfiAdmitted(admittedLiveWiring) and
            HotPathWiringAndFfiAdmitted(admittedHonestPendingDoc) and
            not SpecFrontierAdmitted(rejectedSixVerifierLegacy) and
            not SpecFrontierAdmitted(rejectedRetryAfterMutation) and
            not SparseSsmAdmitted(rejectedMaxPassesOverAllocSsm) and
            not SparseSsmAdmitted(rejectedDenseSsmRing) and
            not ActiveParamTrafficAdmitted(rejectedDisprovedKernelRewrite) and
            not SingleSourceCodegenAdmitted(rejectedShadowShaderDualTrack) and
            not HotPathWiringAndFfiAdmitted(rejectedTelemetryOnlySiloClaim) and
            not HotPathWiringAndFfiAdmitted(rejectedUmbrellaFfiFanout);
    }
}
