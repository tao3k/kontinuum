// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Architecture Model for Round 13 (3rd companion file,
// strictly `< 800L`):
//   - REQ-SHSC-1 (M1 / H19b): Wait-Free Boehm C11 Seqlock & 128-Byte Apple
//     Silicon Cacheline-Padded Sharded Telemetry (zero read-path writes).
//   - REQ-SHSC-2 (M3a): Asymmetric P-Core / E-Core L2-Cluster Topology &
//     macOS Mach QoS Lane Isolation (`M2 Pro`: 2x4 P-cores 16 MiB L2 + 4 E-cores).
//   - REQ-SHSC-3 (M2 / H21): Proof-Carrying `Byte-DFA x H19` Single-Wave
//     Draft Compaction (`W <= 63`, zero rejection in forced spans, `0-ULP`).
//   - REQ-SHSC-4 (H22): Unified 4-Stage Actor Request Cascade Precedence
//     (`H17 -> H19 -> H14b/H20a -> H15`, sealing ADR-0075 cluster fabric).
//
// Authoritatively referenced in ADR-0076, ADR-0075 (closeout), and ADR-0073.
// Grounds directly in machine-checked proofs (0 sorryAx, -DwarningAsError=true):
//   - dev/proofs/lean/SingleHostSiliconConcurrencyAndCascadeSafety.lean (10/10)
//   - dev/proofs/cbmc/silicon-concurrency-and-cascade-c11/harness.c (8/8 mutants)
//
// Witnesses: 6 admitted + 8 rejected = 14 mechanized witnesses.
// (Combined fabric + single-host total: 26 + 30 + 14 = 70 mechanized witnesses.)
package KontinuumSingleHostSiliconConcurrencyProtocols {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-SHSC-1'> waitFreeSeqlockAnd128BStripes : 'KontinuumInvariant' {
        doc /* High-fanout read-mostly single-host C11 indices (`spec_memo_tree.c`,
             * `branch_steal_ops.c`) MUST perform zero shared cacheline writes on
             * reads via a Boehm C11 seqlock (admitting snapshots iff `s0` is even
             * and `s0 == s1`, with bounded retry wait-freedom), isolate per-thread
             * telemetry stripes & atomic slots onto disjoint 128-byte Apple Silicon
             * cachelines, and preserve exact cross-stripe counter sum conservation. */
    }

    requirement <'REQ-SHSC-2'> asymmetricPeCoreAndL2LaneIsolation : 'KontinuumInvariant' {
        doc /* On asymmetric Apple Silicon (`M2 Pro`: 2x4 P-cores w/ 16 MiB L2 +
             * 1x4 E-cores w/ 4 MiB L2, 128 B cacheline, 16 KiB VM page), synchronous
             * hot lanes (`HOT_P_CORE`, `QOS_CLASS_USER_INTERACTIVE`) MUST cap workers
             * at `<= pCores` and keep L2-resident small waves within one `cpusPerL2`
             * cluster (`<= 4`), while background lanes (`BG_E_CORE`, `QOS_CLASS_BACKGROUND`)
             * MUST remain bounded to `<= eCores` (`<= 4`) with zero P-core preemption. */
    }

    requirement <'REQ-SHSC-3'> byteDfaMemoDraftCompaction : 'KontinuumInvariant' {
        doc /* Single-wave `Byte-DFA x H19` compaction (`H21`) MUST fuse contiguous
             * `|legal| == 1` singleton forced spans with `H19` grafted draft tokens
             * under `waveLen == forcedCount + memoCount <= 63`, accept at least
             * `forcedCount` tokens on valid DFA spans, and preserve exact greedy
             * `0-ULP` equivalence (`verifyAccepted == firstMismatch`). */
    }

    requirement <'REQ-SHSC-4'> unifiedFourStageRequestCascade : 'KontinuumInvariant' {
        doc /* The sealed cluster cascade (`H22`, ADR-0075 closeout) MUST evaluate
             * stages in strict cost-elimination precedence:
             * `1=H17 SingleFlight > 2=H19 MemoGraft > 3=H14b/H20a PrefixRoute
             * (only when promptTokens >= 512) > 4=H15 BranchSteal (only when
             * victimQueueDepth >= 2) > 0=LocalExec`. */
    }

    // =========================================================================
    // Executable Contract Definitions & Admission Predicates
    // =========================================================================

    part def SeqlockCachelineContract {
        attribute s0Even : Boolean;
        attribute s0EqualsS1 : Boolean;
        attribute snapshotAccepted : Boolean;
        attribute readPathSharedWrites : Integer;
        attribute stripeBytes : Integer;
        attribute hwCachelineBytes : Integer;
        attribute stripeSumEqualsTotal : Boolean;
    }

    calc def SeqlockCachelineAdmitted {
        in c : SeqlockCachelineContract;
        return ok : Boolean =
            (c.snapshotAccepted implies (c.s0Even and c.s0EqualsS1)) and
            (c.readPathSharedWrites == 0) and
            (c.stripeBytes >= c.hwCachelineBytes) and
            ((c.stripeBytes % c.hwCachelineBytes) == 0) and
            c.stripeSumEqualsTotal;
    }

    part def SiliconLaneBudgetContract {
        attribute pCores : Integer;
        attribute eCores : Integer;
        attribute pCpusPerL2 : Integer;
        attribute pL2Bytes : Integer;
        // 0=HOT_P_CORE, 1=BG_E_CORE, 2=ALL_ASYNC
        attribute laneKind : Integer;
        attribute wantTasks : Integer;
        attribute workingBytes : Integer;
        attribute chosenWorkers : Integer;
    }

    calc def SiliconLaneBudgetAdmitted {
        in c : SiliconLaneBudgetContract;
        return ok : Boolean =
            (c.chosenWorkers >= 1) and
            ((c.laneKind == 0) implies (
                (c.chosenWorkers <= c.pCores) and
                (((c.workingBytes > 0) and (c.workingBytes <= c.pL2Bytes) and
                  (c.wantTasks <= (c.pCpusPerL2 * 2))) implies
                    (c.chosenWorkers <= c.pCpusPerL2))
            )) and
            ((c.laneKind == 1) implies (c.chosenWorkers <= c.eCores)) and
            ((c.laneKind == 2) implies (c.chosenWorkers <= (c.pCores + c.eCores)));
    }

    part def DraftCompactionContract {
        attribute forcedCount : Integer;
        attribute memoCount : Integer;
        attribute waveLen : Integer;
        attribute firstMismatch : Integer;
        attribute verifyAccepted : Integer;
    }

    calc def DraftCompactionAdmitted {
        in c : DraftCompactionContract;
        return ok : Boolean =
            (c.waveLen == (c.forcedCount + c.memoCount)) and
            (c.waveLen <= 63) and
            (c.firstMismatch >= c.forcedCount) and
            (c.verifyAccepted >= c.forcedCount) and
            (c.verifyAccepted <= c.waveLen) and
            (c.verifyAccepted == c.firstMismatch);
    }

    part def RequestCascadeContract {
        attribute sfEligible : Boolean;
        attribute sfHit : Boolean;
        attribute memoAvail : Integer;
        attribute promptTokens : Integer;
        attribute peerMatchBlocks : Integer;
        attribute victimQueueDepth : Integer;
        // 0=local, 1=H17, 2=H19, 3=H14b, 4=H15
        attribute selectedStage : Integer;
    }

    calc def RequestCascadeAdmitted {
        in c : RequestCascadeContract;
        return ok : Boolean =
            ((c.sfEligible and c.sfHit) implies (c.selectedStage == 1)) and
            (((not (c.sfEligible and c.sfHit)) and (c.memoAvail > 0)) implies (c.selectedStage == 2)) and
            ((c.selectedStage == 3) implies ((c.promptTokens >= 512) and (c.peerMatchBlocks > 0))) and
            ((c.selectedStage == 4) implies (c.victimQueueDepth >= 2));
    }

    // =========================================================================
    // 6 Admitted Positive Witnesses
    // =========================================================================

    part admittedSeqlock128B : SeqlockCachelineContract {
        attribute :>> s0Even = true; attribute :>> s0EqualsS1 = true;
        attribute :>> snapshotAccepted = true; attribute :>> readPathSharedWrites = 0;
        attribute :>> stripeBytes = 128; attribute :>> hwCachelineBytes = 128;
        attribute :>> stripeSumEqualsTotal = true;
    }

    part admittedM2ProSingleL2Cluster : SiliconLaneBudgetContract {
        attribute :>> pCores = 8; attribute :>> eCores = 4;
        attribute :>> pCpusPerL2 = 4; attribute :>> pL2Bytes = 16777216;
        attribute :>> laneKind = 0; attribute :>> wantTasks = 8;
        attribute :>> workingBytes = 4194304; attribute :>> chosenWorkers = 4;
    }

    part admittedM2ProDualClusterLarge : SiliconLaneBudgetContract {
        attribute :>> pCores = 8; attribute :>> eCores = 4;
        attribute :>> pCpusPerL2 = 4; attribute :>> pL2Bytes = 16777216;
        attribute :>> laneKind = 0; attribute :>> wantTasks = 16;
        attribute :>> workingBytes = 67108864; attribute :>> chosenWorkers = 8;
    }

    part admittedM2ProBgECoreLane : SiliconLaneBudgetContract {
        attribute :>> pCores = 8; attribute :>> eCores = 4;
        attribute :>> pCpusPerL2 = 4; attribute :>> pL2Bytes = 16777216;
        attribute :>> laneKind = 1; attribute :>> wantTasks = 12;
        attribute :>> workingBytes = 2097152; attribute :>> chosenWorkers = 4;
    }

    part admittedH21CompactedWave63 : DraftCompactionContract {
        attribute :>> forcedCount = 15; attribute :>> memoCount = 48;
        attribute :>> waveLen = 63; attribute :>> firstMismatch = 39;
        attribute :>> verifyAccepted = 39;
    }

    part admittedH22SingleFlightWins : RequestCascadeContract {
        attribute :>> sfEligible = true; attribute :>> sfHit = true;
        attribute :>> memoAvail = 63; attribute :>> promptTokens = 131072;
        attribute :>> peerMatchBlocks = 256; attribute :>> victimQueueDepth = 8;
        attribute :>> selectedStage = 1;
    }

    // =========================================================================
    // 8 Rejected Negative Witnesses (Must ALL Fail Admission)
    // =========================================================================

    part rejectedSeqlockOddAccepted : SeqlockCachelineContract {
        attribute :>> s0Even = false; // MUTANT_SEQLOCK_ALLOW_ODD
        attribute :>> s0EqualsS1 = true; attribute :>> snapshotAccepted = true;
        attribute :>> readPathSharedWrites = 0; attribute :>> stripeBytes = 128;
        attribute :>> hwCachelineBytes = 128; attribute :>> stripeSumEqualsTotal = true;
    }

    part rejectedSeqlockTornSnapshot : SeqlockCachelineContract {
        attribute :>> s0Even = true; attribute :>> s0EqualsS1 = false; // MUTANT_SEQLOCK_IGNORE_MISMATCH
        attribute :>> snapshotAccepted = true; attribute :>> readPathSharedWrites = 0;
        attribute :>> stripeBytes = 128; attribute :>> hwCachelineBytes = 128;
        attribute :>> stripeSumEqualsTotal = true;
    }

    part rejectedX86FalseSharing64B : SeqlockCachelineContract {
        attribute :>> s0Even = true; attribute :>> s0EqualsS1 = true;
        attribute :>> snapshotAccepted = true; attribute :>> readPathSharedWrites = 0;
        attribute :>> stripeBytes = 64; // x86 64B causes 2-way false sharing on M2 128B!
        attribute :>> hwCachelineBytes = 128; attribute :>> stripeSumEqualsTotal = true;
    }

    part rejectedHotLaneSpillsECore : SiliconLaneBudgetContract {
        attribute :>> pCores = 8; attribute :>> eCores = 4;
        attribute :>> pCpusPerL2 = 4; attribute :>> pL2Bytes = 16777216;
        attribute :>> laneKind = 0; attribute :>> wantTasks = 12;
        attribute :>> workingBytes = 67108864; attribute :>> chosenWorkers = 12; // MUTANT_LANE_HOT_SPILL_ECORE
    }

    part rejectedSmallWaveCrossesL2 : SiliconLaneBudgetContract {
        attribute :>> pCores = 8; attribute :>> eCores = 4;
        attribute :>> pCpusPerL2 = 4; attribute :>> pL2Bytes = 16777216;
        attribute :>> laneKind = 0; attribute :>> wantTasks = 8;
        attribute :>> workingBytes = 4194304; attribute :>> chosenWorkers = 8; // MUTANT_LANE_IGNORE_L2_CLUSTER
    }

    part rejectedBgLaneStealsPCore : SiliconLaneBudgetContract {
        attribute :>> pCores = 8; attribute :>> eCores = 4;
        attribute :>> pCpusPerL2 = 4; attribute :>> pL2Bytes = 16777216;
        attribute :>> laneKind = 1; attribute :>> wantTasks = 12;
        attribute :>> workingBytes = 2097152; attribute :>> chosenWorkers = 8; // MUTANT_LANE_BG_STEAL_PCORE
    }

    part rejectedH21WaveOver63 : DraftCompactionContract {
        attribute :>> forcedCount = 20; attribute :>> memoCount = 44;
        attribute :>> waveLen = 64; // MUTANT_H21_ALLOW_OVER_63
        attribute :>> firstMismatch = 64; attribute :>> verifyAccepted = 64;
    }

    part rejectedH22InvertedPrecedence : RequestCascadeContract {
        attribute :>> sfEligible = true; attribute :>> sfHit = true;
        attribute :>> memoAvail = 63; attribute :>> promptTokens = 131072;
        attribute :>> peerMatchBlocks = 256; attribute :>> victimQueueDepth = 8;
        attribute :>> selectedStage = 2; // MUTANT_H22_INVERT_ORDER
    }

    calc def Audit {
        return ok : Boolean =
            SeqlockCachelineAdmitted(admittedSeqlock128B) and
            SiliconLaneBudgetAdmitted(admittedM2ProSingleL2Cluster) and
            SiliconLaneBudgetAdmitted(admittedM2ProDualClusterLarge) and
            SiliconLaneBudgetAdmitted(admittedM2ProBgECoreLane) and
            DraftCompactionAdmitted(admittedH21CompactedWave63) and
            RequestCascadeAdmitted(admittedH22SingleFlightWins) and
            not SeqlockCachelineAdmitted(rejectedSeqlockOddAccepted) and
            not SeqlockCachelineAdmitted(rejectedSeqlockTornSnapshot) and
            not SeqlockCachelineAdmitted(rejectedX86FalseSharing64B) and
            not SiliconLaneBudgetAdmitted(rejectedHotLaneSpillsECore) and
            not SiliconLaneBudgetAdmitted(rejectedSmallWaveCrossesL2) and
            not SiliconLaneBudgetAdmitted(rejectedBgLaneStealsPCore) and
            not DraftCompactionAdmitted(rejectedH21WaveOver63) and
            not RequestCascadeAdmitted(rejectedH22InvertedPrecedence);
    }
}
