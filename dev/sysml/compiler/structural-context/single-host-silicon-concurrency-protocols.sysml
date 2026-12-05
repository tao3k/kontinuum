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
//   - dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean (10/10)
//   - dev/proofs/lean/SingleHostSpscRingAndTripleOverlapSafety.lean (10/10)
//   - dev/proofs/cbmc/silicon-concurrency-and-cascade-c11/harness.c (0/127, 8/8 mutants)
//   - dev/proofs/cbmc/single-host-barrier-and-batch-graft-c11/harness.c (0/37, 8/8 mutants)
//   - dev/proofs/cbmc/spsc-worker-ring-and-overlap-c11/harness.c (8/8 mutants)
//
// Witnesses: 14 admitted + 20 rejected = 34 mechanized witnesses.
// (Combined fabric + single-host total: 26 + 30 + 34 = 90 mechanized witnesses.)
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

    requirement <'REQ-SHSC-5'> adaptiveSpinSleepZeroLostWakeup : 'KontinuumInvariant' {
        doc /* Adaptive hybrid spin-then-sleep barriers (`M4`, `shm_batch_ops.c`)
             * MUST cap spinning at `<= 4096` pause iterations before parking,
             * skip condvar syscalls only when observed `sleepers == 0`, and
             * ALWAYS signal when `sleepers > 0` after publishing `gen` (Dekker). */
    }

    requirement <'REQ-SHSC-6'> dualL2ClusterLocalFirstStealing : 'KontinuumInvariant' {
        doc /* On dual-L2 P-core silicon (`M2 Pro`: 2x4 cores, 16 MiB L2 each),
             * `M4` MUST partition `[0..count)` disjointly with zero gaps
             * (`c0Hi == c1Lo`, sum == `count`), place `100%` in cluster 0 when
             * `workers <= cpusPerL2`, and exhaust a worker's home L2 cluster
             * before stealing across the inter-cluster fabric. */
    }

    requirement <'REQ-SHSC-7'> batchedSingleSeqlockGraft : 'KontinuumInvariant' {
        doc /* Batched multi-anchor grafting (`M9a`, `kont_smt_graft_batch`) MUST
             * read all `B` items inside one Boehm seqlock bracket `(s0, s1)`
             * (`s0` even and `s0 == s1`), clamp each item to `<= 63` tokens,
             * and amortize FFI + ARM64 barrier crossings by exact factor `B`. */
    }

    requirement <'REQ-SHSC-8'> nativeVmPageBytesNoCopyAndTripleOverlap : 'KontinuumInvariant' {
        doc /* Zero-copy unified RAM `MTLBuffer(bytesNoCopy:)` rings (`M5a`) MUST
             * enforce `byteLen > 0`, `addr % hwPageBytes == 0`, and
             * `byteLen % hwPageBytes == 0` (`16,384 B` on Apple M-series);
             * `M8` triple-overlap wave time MUST equal `max(gpu, pcore, ecore)`. */
    }

    requirement <'REQ-SHSC-9'> singlePageWaitFreeSpscWorkerRing : 'KontinuumInvariant' {
        doc /* Wait-free per-worker SPSC command rings (`M7`, `spsc_worker_ring.c`)
             * MUST pack all `nWorkers <= 12` mailboxes onto disjoint 128B native
             * cachelines fitting inside ONE `16 KiB` Mach VM page, enforce strict
             * alternating ownership (`dispatcher: cmd==ack`, `worker: cmd==ack+1`),
             * and partition `[0..count)` with zero gaps and zero overlaps. */
    }

    requirement <'REQ-SHSC-10'> nativePageBufferAndTripleOverlapSavings : 'KontinuumInvariant' {
        doc /* Unified page buffer allocation (`M5b`) MUST always return a positive
             * whole multiple of `hwPageBytes` (`16,384 B` on Apple M-series), and
             * 3-engine triple-overlap scheduling (`M8`) MUST conserve
             * `savedNs + max(gpu, pcore, ecore) == gpu + pcore + ecore`. */
    }

    requirement <'REQ-SHSC-11'> siliconAdaptiveSubwakeAndPerWorkerSeqSafety : 'KontinuumInvariant' {
        doc /* Dynamic SPSC sub-wake (`M10`) MUST clamp micro-waves (`2000 <= estNs < 40000`)
             * to one P-core L2 cluster (`activeW <= pCpusPerL2`), keep tiny waves inline
             * (`activeW == 1`), and preserve per-worker independent `cmdSeq` so idle
             * workers incur zero cacheline traffic and resume with exact `+1`. */
    }

    requirement <'REQ-SHSC-12'> boundedPrefixHashFusedH21AndDoubleBufferedStaging : 'KontinuumInvariant' {
        doc /* Parallel prefix-block hashing (`M7b`) MUST clamp written blocks `<= blkStride`,
             * fused `H19 x H21` compaction stays `<= 63`, and `16 KiB` double-buffered
             * unified staging (`M11`) MUST keep `gpuSlot != pcoreSlot` (`wave & 1`). */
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

    part def SpinBarrierClusterContract {
        attribute spinCap : Integer;
        attribute sleepersObserved : Integer;
        attribute condSignaled : Boolean;
        attribute totalCount : Integer;
        attribute c0Hi : Integer;
        attribute c1Lo : Integer;
        attribute homeRem : Integer;
        attribute pickedHome : Boolean;
    }

    calc def SpinBarrierClusterAdmitted {
        in c : SpinBarrierClusterContract;
        return ok : Boolean =
            (c.spinCap <= 4096) and
            ((c.sleepersObserved > 0) implies c.condSignaled) and
            ((c.sleepersObserved == 0) implies (not c.condSignaled)) and
            (c.c0Hi <= c.totalCount) and
            (c.c1Lo == c.c0Hi) and
            ((c.homeRem > 0) implies c.pickedHome);
    }

    part def BatchGraftAndNoCopyContract {
        attribute batchSize : Integer;
        attribute barrierCrossings : Integer;
        attribute maxItemW : Integer;
        attribute s0EvenAndMatch : Boolean;
        attribute batchAccepted : Boolean;
        attribute addr : Integer;
        attribute byteLen : Integer;
        attribute hwPageBytes : Integer;
        attribute noCopyAdmitted : Boolean;
    }

    calc def BatchGraftAndNoCopyAdmitted {
        in c : BatchGraftAndNoCopyContract;
        return ok : Boolean =
            (c.batchSize >= 1) and
            (c.barrierCrossings <= c.batchSize) and
            (c.maxItemW <= 63) and
            (c.batchAccepted implies c.s0EvenAndMatch) and
            (c.noCopyAdmitted implies (
                (c.byteLen > 0) and
                ((c.addr % c.hwPageBytes) == 0) and
                ((c.byteLen % c.hwPageBytes) == 0)
            ));
    }

    part def SpscRingAndOverlapContract {
        attribute nWorkers : Integer;
        attribute slotBytes : Integer;
        attribute hwPageBytes : Integer;
        attribute cmdSeq : Integer;
        attribute ackSeq : Integer;
        attribute dispatcherRuns : Boolean;
        attribute workerRuns : Boolean;
        attribute sliceSum : Integer;
        attribute totalItems : Integer;
        attribute allocBytes : Integer;
        attribute serialNs : Integer;
        attribute waveMaxNs : Integer;
        attribute savedNs : Integer;
    }

    calc def SpscRingAndOverlapAdmitted {
        in c : SpscRingAndOverlapContract;
        return ok : Boolean =
            (c.nWorkers >= 1) and (c.nWorkers <= 12) and
            (c.slotBytes >= 128) and ((c.slotBytes % 128) == 0) and
            ((c.nWorkers * c.slotBytes) <= c.hwPageBytes) and
            (not (c.dispatcherRuns and c.workerRuns)) and
            (c.dispatcherRuns implies (c.cmdSeq == c.ackSeq)) and
            (c.workerRuns implies (c.cmdSeq == (c.ackSeq + 1))) and
            (c.sliceSum == c.totalItems) and
            (c.allocBytes > 0) and ((c.allocBytes % c.hwPageBytes) == 0) and
            ((c.savedNs + c.waveMaxNs) == c.serialNs);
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

    // Round 14 Witnesses (4 admitted + 6 rejected for REQ-SHSC-5..8)
    part admittedZeroSyscallSpinWave : SpinBarrierClusterContract {
        attribute :>> spinCap = 256; attribute :>> sleepersObserved = 0;
        attribute :>> condSignaled = false; attribute :>> totalCount = 256;
        attribute :>> c0Hi = 128; attribute :>> c1Lo = 128;
        attribute :>> homeRem = 64; attribute :>> pickedHome = true;
    }

    part admittedDekkerWakeSleepingHelpers : SpinBarrierClusterContract {
        attribute :>> spinCap = 256; attribute :>> sleepersObserved = 3;
        attribute :>> condSignaled = true; attribute :>> totalCount = 64;
        attribute :>> c0Hi = 64; attribute :>> c1Lo = 64;
        attribute :>> homeRem = 0; attribute :>> pickedHome = false;
    }

    part admittedBatchGraft64And16kPage : BatchGraftAndNoCopyContract {
        attribute :>> batchSize = 64; attribute :>> barrierCrossings = 1;
        attribute :>> maxItemW = 63; attribute :>> s0EvenAndMatch = true;
        attribute :>> batchAccepted = true; attribute :>> addr = 32768;
        attribute :>> byteLen = 65536; attribute :>> hwPageBytes = 16384;
        attribute :>> noCopyAdmitted = true;
    }

    part admittedUnalignedNoCopyRejected : BatchGraftAndNoCopyContract {
        attribute :>> batchSize = 16; attribute :>> barrierCrossings = 1;
        attribute :>> maxItemW = 32; attribute :>> s0EvenAndMatch = true;
        attribute :>> batchAccepted = true; attribute :>> addr = 4096;
        attribute :>> byteLen = 16384; attribute :>> hwPageBytes = 16384;
        attribute :>> noCopyAdmitted = false;
    }

    part rejectedLostWakeupSkippedSignal : SpinBarrierClusterContract {
        attribute :>> spinCap = 256; attribute :>> sleepersObserved = 2;
        attribute :>> condSignaled = false; // MUTANT_M4_SKIP_WAKE_WHEN_SLEEPERS
        attribute :>> totalCount = 256; attribute :>> c0Hi = 128; attribute :>> c1Lo = 128;
        attribute :>> homeRem = 32; attribute :>> pickedHome = true;
    }

    part rejectedUnboundedSpinCap : SpinBarrierClusterContract {
        attribute :>> spinCap = 8192; // > 4096 cap (MUTANT_M4_INFINITE_SPIN_OVER_CAP)
        attribute :>> sleepersObserved = 0; attribute :>> condSignaled = false;
        attribute :>> totalCount = 256; attribute :>> c0Hi = 128; attribute :>> c1Lo = 128;
        attribute :>> homeRem = 32; attribute :>> pickedHome = true;
    }

    part rejectedClusterDroppedItem : SpinBarrierClusterContract {
        attribute :>> spinCap = 256; attribute :>> sleepersObserved = 0;
        attribute :>> condSignaled = false; attribute :>> totalCount = 256;
        attribute :>> c0Hi = 128; attribute :>> c1Lo = 129; // MUTANT_M4_CLUSTER_DROP_ITEM
        attribute :>> homeRem = 32; attribute :>> pickedHome = true;
    }

    part rejectedRemoteStealBeforeLocal : SpinBarrierClusterContract {
        attribute :>> spinCap = 256; attribute :>> sleepersObserved = 0;
        attribute :>> condSignaled = false; attribute :>> totalCount = 256;
        attribute :>> c0Hi = 128; attribute :>> c1Lo = 128;
        attribute :>> homeRem = 16; attribute :>> pickedHome = false; // MUTANT_M4_STEAL_REMOTE_BEFORE_LOCAL
    }

    part rejectedBatchTornSnapshot : BatchGraftAndNoCopyContract {
        attribute :>> batchSize = 32; attribute :>> barrierCrossings = 1;
        attribute :>> maxItemW = 63; attribute :>> s0EvenAndMatch = false;
        attribute :>> batchAccepted = true; // MUTANT_M9_BATCH_ACCEPT_TORN_SEQ
        attribute :>> addr = 16384; attribute :>> byteLen = 16384;
        attribute :>> hwPageBytes = 16384; attribute :>> noCopyAdmitted = true;
    }

    part rejected4kUnalignedNoCopy : BatchGraftAndNoCopyContract {
        attribute :>> batchSize = 16; attribute :>> barrierCrossings = 1;
        attribute :>> maxItemW = 63; attribute :>> s0EvenAndMatch = true;
        attribute :>> batchAccepted = true; attribute :>> addr = 4096;
        attribute :>> byteLen = 16384; attribute :>> hwPageBytes = 16384;
        attribute :>> noCopyAdmitted = true; // MUTANT_M5_ALLOW_UNALIGNED_4K_NOCOPY
    }

    // Round 15 Witnesses (4 admitted + 6 rejected for REQ-SHSC-9..10)
    part admittedSpsc8PCoresDispatch : SpscRingAndOverlapContract {
        attribute :>> nWorkers = 8; attribute :>> slotBytes = 128; attribute :>> hwPageBytes = 16384;
        attribute :>> cmdSeq = 42; attribute :>> ackSeq = 42;
        attribute :>> dispatcherRuns = true; attribute :>> workerRuns = false;
        attribute :>> sliceSum = 64; attribute :>> totalItems = 64;
        attribute :>> allocBytes = 32768; attribute :>> serialNs = 2000;
        attribute :>> waveMaxNs = 1000; attribute :>> savedNs = 1000;
    }

    part admittedSpscWorkerExec : SpscRingAndOverlapContract {
        attribute :>> nWorkers = 12; attribute :>> slotBytes = 128; attribute :>> hwPageBytes = 16384;
        attribute :>> cmdSeq = 43; attribute :>> ackSeq = 42;
        attribute :>> dispatcherRuns = false; attribute :>> workerRuns = true;
        attribute :>> sliceSum = 256; attribute :>> totalItems = 256;
        attribute :>> allocBytes = 16384; attribute :>> serialNs = 1500;
        attribute :>> waveMaxNs = 900; attribute :>> savedNs = 600;
    }

    part admittedSpsc4ClusterWave : SpscRingAndOverlapContract {
        attribute :>> nWorkers = 4; attribute :>> slotBytes = 128; attribute :>> hwPageBytes = 16384;
        attribute :>> cmdSeq = 1; attribute :>> ackSeq = 0;
        attribute :>> dispatcherRuns = false; attribute :>> workerRuns = true;
        attribute :>> sliceSum = 128; attribute :>> totalItems = 128;
        attribute :>> allocBytes = 65536; attribute :>> serialNs = 3000;
        attribute :>> waveMaxNs = 1200; attribute :>> savedNs = 1800;
    }

    part admittedSpscSingleWorker : SpscRingAndOverlapContract {
        attribute :>> nWorkers = 1; attribute :>> slotBytes = 128; attribute :>> hwPageBytes = 16384;
        attribute :>> cmdSeq = 0; attribute :>> ackSeq = 0;
        attribute :>> dispatcherRuns = true; attribute :>> workerRuns = false;
        attribute :>> sliceSum = 17; attribute :>> totalItems = 17;
        attribute :>> allocBytes = 16384; attribute :>> serialNs = 500;
        attribute :>> waveMaxNs = 500; attribute :>> savedNs = 0;
    }

    part rejectedSpsc64BSlotFalseShare : SpscRingAndOverlapContract {
        attribute :>> nWorkers = 8; attribute :>> slotBytes = 64; // MUTANT_M7_ALLOW_64B_SLOT_ON_128B
        attribute :>> hwPageBytes = 16384; attribute :>> cmdSeq = 1; attribute :>> ackSeq = 1;
        attribute :>> dispatcherRuns = true; attribute :>> workerRuns = false;
        attribute :>> sliceSum = 64; attribute :>> totalItems = 64;
        attribute :>> allocBytes = 16384; attribute :>> serialNs = 2000;
        attribute :>> waveMaxNs = 1000; attribute :>> savedNs = 1000;
    }

    part rejectedSpscSimultaneousOwner : SpscRingAndOverlapContract {
        attribute :>> nWorkers = 8; attribute :>> slotBytes = 128; attribute :>> hwPageBytes = 16384;
        attribute :>> cmdSeq = 5; attribute :>> ackSeq = 4;
        attribute :>> dispatcherRuns = true; attribute :>> workerRuns = true; // MUTANT_M7_DISPATCH_BEFORE_ACK
        attribute :>> sliceSum = 64; attribute :>> totalItems = 64;
        attribute :>> allocBytes = 16384; attribute :>> serialNs = 2000;
        attribute :>> waveMaxNs = 1000; attribute :>> savedNs = 1000;
    }

    part rejectedSpscStaleWorkerCmd : SpscRingAndOverlapContract {
        attribute :>> nWorkers = 8; attribute :>> slotBytes = 128; attribute :>> hwPageBytes = 16384;
        attribute :>> cmdSeq = 5; attribute :>> ackSeq = 5;
        attribute :>> dispatcherRuns = false; attribute :>> workerRuns = true; // MUTANT_M7_WORKER_RUN_STALE_CMD
        attribute :>> sliceSum = 64; attribute :>> totalItems = 64;
        attribute :>> allocBytes = 16384; attribute :>> serialNs = 2000;
        attribute :>> waveMaxNs = 1000; attribute :>> savedNs = 1000;
    }

    part rejectedSpscSliceDrop : SpscRingAndOverlapContract {
        attribute :>> nWorkers = 8; attribute :>> slotBytes = 128; attribute :>> hwPageBytes = 16384;
        attribute :>> cmdSeq = 1; attribute :>> ackSeq = 0;
        attribute :>> dispatcherRuns = false; attribute :>> workerRuns = true;
        attribute :>> sliceSum = 63; attribute :>> totalItems = 64; // MUTANT_M7_SLICE_DROP_TAIL
        attribute :>> allocBytes = 16384; attribute :>> serialNs = 2000;
        attribute :>> waveMaxNs = 1000; attribute :>> savedNs = 1000;
    }

    part rejectedM5bZeroPageAlloc : SpscRingAndOverlapContract {
        attribute :>> nWorkers = 8; attribute :>> slotBytes = 128; attribute :>> hwPageBytes = 16384;
        attribute :>> cmdSeq = 0; attribute :>> ackSeq = 0;
        attribute :>> dispatcherRuns = true; attribute :>> workerRuns = false;
        attribute :>> sliceSum = 64; attribute :>> totalItems = 64;
        attribute :>> allocBytes = 0; // MUTANT_M5B_ALLOW_ZERO_ALLOC
        attribute :>> serialNs = 2000; attribute :>> waveMaxNs = 1000; attribute :>> savedNs = 1000;
    }

    part rejectedM8WrongSavedSum : SpscRingAndOverlapContract {
        attribute :>> nWorkers = 8; attribute :>> slotBytes = 128; attribute :>> hwPageBytes = 16384;
        attribute :>> cmdSeq = 0; attribute :>> ackSeq = 0;
        attribute :>> dispatcherRuns = true; attribute :>> workerRuns = false;
        attribute :>> sliceSum = 64; attribute :>> totalItems = 64;
        attribute :>> allocBytes = 16384; attribute :>> serialNs = 2000;
        attribute :>> waveMaxNs = 1000; attribute :>> savedNs = 2000; // MUTANT_M8_WRONG_SAVED_SUM
    }

    part def AdaptiveSubwakeAndStagingContract {
        attribute maxWorkers : Integer;
        attribute pCpusPerL2 : Integer;
        attribute estNs : Integer;
        attribute activeW : Integer;
        attribute idlePrevSeq : Integer;
        attribute idleNextSeq : Integer;
        attribute prefixBlocksWritten : Integer;
        attribute blkStride : Integer;
        attribute gpuSlot : Integer;
        attribute pcoreSlot : Integer;
    }

    calc def AdaptiveSubwakeAndStagingAdmitted {
        in s : AdaptiveSubwakeAndStagingContract;
        return ok : Boolean =
            (s.activeW >= 1) and
            (s.activeW <= s.maxWorkers) and
            ((s.estNs >= 2000 and s.estNs < 40000) implies (s.activeW <= s.pCpusPerL2)) and
            ((s.estNs < 2000) implies (s.activeW == 1)) and
            (s.idleNextSeq == s.idlePrevSeq) and
            (s.prefixBlocksWritten >= 0) and
            (s.prefixBlocksWritten <= s.blkStride) and
            (s.gpuSlot >= 0 and s.gpuSlot <= 1) and
            (s.pcoreSlot >= 0 and s.pcoreSlot <= 1) and
            (s.gpuSlot != s.pcoreSlot);
    }

    part admittedM10InlineTinyWave : AdaptiveSubwakeAndStagingContract {
        attribute :>> maxWorkers = 8; attribute :>> pCpusPerL2 = 4; attribute :>> estNs = 800;
        attribute :>> activeW = 1; attribute :>> idlePrevSeq = 5; attribute :>> idleNextSeq = 5;
        attribute :>> prefixBlocksWritten = 8; attribute :>> blkStride = 64;
        attribute :>> gpuSlot = 0; attribute :>> pcoreSlot = 1;
    }

    part admittedM10SingleL2MicroWave : AdaptiveSubwakeAndStagingContract {
        attribute :>> maxWorkers = 8; attribute :>> pCpusPerL2 = 4; attribute :>> estNs = 8960;
        attribute :>> activeW = 4; attribute :>> idlePrevSeq = 12; attribute :>> idleNextSeq = 12;
        attribute :>> prefixBlocksWritten = 64; attribute :>> blkStride = 64;
        attribute :>> gpuSlot = 1; attribute :>> pcoreSlot = 0;
    }

    part admittedM10DualL2BulkWave : AdaptiveSubwakeAndStagingContract {
        attribute :>> maxWorkers = 8; attribute :>> pCpusPerL2 = 4; attribute :>> estNs = 245760;
        attribute :>> activeW = 8; attribute :>> idlePrevSeq = 20; attribute :>> idleNextSeq = 20;
        attribute :>> prefixBlocksWritten = 128; attribute :>> blkStride = 256;
        attribute :>> gpuSlot = 0; attribute :>> pcoreSlot = 1;
    }

    part admittedM11AlternatingOddWave : AdaptiveSubwakeAndStagingContract {
        attribute :>> maxWorkers = 8; attribute :>> pCpusPerL2 = 4; attribute :>> estNs = 16000;
        attribute :>> activeW = 4; attribute :>> idlePrevSeq = 0; attribute :>> idleNextSeq = 0;
        attribute :>> prefixBlocksWritten = 32; attribute :>> blkStride = 64;
        attribute :>> gpuSlot = 1; attribute :>> pcoreSlot = 0;
    }

    part rejectedM10ZeroActiveWorkers : AdaptiveSubwakeAndStagingContract {
        attribute :>> maxWorkers = 8; attribute :>> pCpusPerL2 = 4; attribute :>> estNs = 800;
        attribute :>> activeW = 0; // MUTANT_M10_ALLOW_ZERO_WORKERS
        attribute :>> idlePrevSeq = 0; attribute :>> idleNextSeq = 0;
        attribute :>> prefixBlocksWritten = 8; attribute :>> blkStride = 64;
        attribute :>> gpuSlot = 0; attribute :>> pcoreSlot = 1;
    }

    part rejectedM10MicroWaveSpillsSecondL2 : AdaptiveSubwakeAndStagingContract {
        attribute :>> maxWorkers = 8; attribute :>> pCpusPerL2 = 4; attribute :>> estNs = 8960;
        attribute :>> activeW = 8; // MUTANT_M10_IGNORE_L2_CLUSTER_CAP
        attribute :>> idlePrevSeq = 12; attribute :>> idleNextSeq = 12;
        attribute :>> prefixBlocksWritten = 64; attribute :>> blkStride = 64;
        attribute :>> gpuSlot = 0; attribute :>> pcoreSlot = 1;
    }

    part rejectedM10ExceedMaxWorkers : AdaptiveSubwakeAndStagingContract {
        attribute :>> maxWorkers = 8; attribute :>> pCpusPerL2 = 4; attribute :>> estNs = 100000;
        attribute :>> activeW = 9; // MUTANT_M10_EXCEED_MAX_WORKERS
        attribute :>> idlePrevSeq = 0; attribute :>> idleNextSeq = 0;
        attribute :>> prefixBlocksWritten = 64; attribute :>> blkStride = 64;
        attribute :>> gpuSlot = 0; attribute :>> pcoreSlot = 1;
    }

    part rejectedM10IdleWorkerSeqDrifts : AdaptiveSubwakeAndStagingContract {
        attribute :>> maxWorkers = 8; attribute :>> pCpusPerL2 = 4; attribute :>> estNs = 8960;
        attribute :>> activeW = 4; attribute :>> idlePrevSeq = 12; attribute :>> idleNextSeq = 13; // MUTANT_M10_ADVANCE_IDLE_WORKER_SEQ
        attribute :>> prefixBlocksWritten = 64; attribute :>> blkStride = 64;
        attribute :>> gpuSlot = 0; attribute :>> pcoreSlot = 1;
    }

    part rejectedM7bPrefixOverflowStride : AdaptiveSubwakeAndStagingContract {
        attribute :>> maxWorkers = 8; attribute :>> pCpusPerL2 = 4; attribute :>> estNs = 50000;
        attribute :>> activeW = 8; attribute :>> idlePrevSeq = 3; attribute :>> idleNextSeq = 3;
        attribute :>> prefixBlocksWritten = 65; attribute :>> blkStride = 64; // MUTANT_M7B_UNBOUNDED_PREFIX_BLOCKS
        attribute :>> gpuSlot = 0; attribute :>> pcoreSlot = 1;
    }

    part rejectedM11AliasedStagingSlots : AdaptiveSubwakeAndStagingContract {
        attribute :>> maxWorkers = 8; attribute :>> pCpusPerL2 = 4; attribute :>> estNs = 8960;
        attribute :>> activeW = 4; attribute :>> idlePrevSeq = 3; attribute :>> idleNextSeq = 3;
        attribute :>> prefixBlocksWritten = 32; attribute :>> blkStride = 64;
        attribute :>> gpuSlot = 0; attribute :>> pcoreSlot = 0; // MUTANT_M11_ALIAS_STAGING_SLOTS
    }

    calc def Audit {
        return ok : Boolean =
            SeqlockCachelineAdmitted(admittedSeqlock128B) and
            SiliconLaneBudgetAdmitted(admittedM2ProSingleL2Cluster) and
            SiliconLaneBudgetAdmitted(admittedM2ProDualClusterLarge) and
            SiliconLaneBudgetAdmitted(admittedM2ProBgECoreLane) and
            DraftCompactionAdmitted(admittedH21CompactedWave63) and
            RequestCascadeAdmitted(admittedH22SingleFlightWins) and
            SpinBarrierClusterAdmitted(admittedZeroSyscallSpinWave) and
            SpinBarrierClusterAdmitted(admittedDekkerWakeSleepingHelpers) and
            BatchGraftAndNoCopyAdmitted(admittedBatchGraft64And16kPage) and
            BatchGraftAndNoCopyAdmitted(admittedUnalignedNoCopyRejected) and
            SpscRingAndOverlapAdmitted(admittedSpsc8PCoresDispatch) and
            SpscRingAndOverlapAdmitted(admittedSpscWorkerExec) and
            SpscRingAndOverlapAdmitted(admittedSpsc4ClusterWave) and
            SpscRingAndOverlapAdmitted(admittedSpscSingleWorker) and
            not SeqlockCachelineAdmitted(rejectedSeqlockOddAccepted) and
            not SeqlockCachelineAdmitted(rejectedSeqlockTornSnapshot) and
            not SeqlockCachelineAdmitted(rejectedX86FalseSharing64B) and
            not SiliconLaneBudgetAdmitted(rejectedHotLaneSpillsECore) and
            not SiliconLaneBudgetAdmitted(rejectedSmallWaveCrossesL2) and
            not SiliconLaneBudgetAdmitted(rejectedBgLaneStealsPCore) and
            not DraftCompactionAdmitted(rejectedH21WaveOver63) and
            not RequestCascadeAdmitted(rejectedH22InvertedPrecedence) and
            not SpinBarrierClusterAdmitted(rejectedLostWakeupSkippedSignal) and
            not SpinBarrierClusterAdmitted(rejectedUnboundedSpinCap) and
            not SpinBarrierClusterAdmitted(rejectedClusterDroppedItem) and
            not SpinBarrierClusterAdmitted(rejectedRemoteStealBeforeLocal) and
            not BatchGraftAndNoCopyAdmitted(rejectedBatchTornSnapshot) and
            not BatchGraftAndNoCopyAdmitted(rejected4kUnalignedNoCopy) and
            not SpscRingAndOverlapAdmitted(rejectedSpsc64BSlotFalseShare) and
            not SpscRingAndOverlapAdmitted(rejectedSpscSimultaneousOwner) and
            not SpscRingAndOverlapAdmitted(rejectedSpscStaleWorkerCmd) and
            not SpscRingAndOverlapAdmitted(rejectedSpscSliceDrop) and
            not SpscRingAndOverlapAdmitted(rejectedM5bZeroPageAlloc) and
            not SpscRingAndOverlapAdmitted(rejectedM8WrongSavedSum) and
            AdaptiveSubwakeAndStagingAdmitted(admittedM10InlineTinyWave) and
            AdaptiveSubwakeAndStagingAdmitted(admittedM10SingleL2MicroWave) and
            AdaptiveSubwakeAndStagingAdmitted(admittedM10DualL2BulkWave) and
            AdaptiveSubwakeAndStagingAdmitted(admittedM11AlternatingOddWave) and
            not AdaptiveSubwakeAndStagingAdmitted(rejectedM10ZeroActiveWorkers) and
            not AdaptiveSubwakeAndStagingAdmitted(rejectedM10MicroWaveSpillsSecondL2) and
            not AdaptiveSubwakeAndStagingAdmitted(rejectedM10ExceedMaxWorkers) and
            not AdaptiveSubwakeAndStagingAdmitted(rejectedM10IdleWorkerSeqDrifts) and
            not AdaptiveSubwakeAndStagingAdmitted(rejectedM7bPrefixOverflowStride) and
            not AdaptiveSubwakeAndStagingAdmitted(rejectedM11AliasedStagingSlots);
    }
}
