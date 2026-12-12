// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Architecture Model for Kontinuum's Six Actor-Native
// Single-Node & Distributed Inference Iron Laws plus the Tri-State QSBR Lease
// Anti-Starvation Invariant (calibrated in ADR-0073 §3.9).
//
// Grounds directly in existing downstream refinement modules verified by
// `just verify-gambit-actor-handoff` (`GambitActorHandoff`, `TwoQueueReceiptMerge`,
// `PoolAdmissionWake`, `ShardTicketPublication`, `PhaseShardAdmission`,
// `ActorPermitCalendar`, `ActorFanoutZeroSleepWakeup`, `CowWatchAdmission`,
// `CowWatchCancellation`, `CowWakeHelp`, `DistributedActorCluster`,
// `TimeoutHomeTakeover`, `TimerParkTransfer`) and `InvertedWatchIndexSafety.lean`.
//
// Total witnesses: 7 admitted + 9 rejected = 16 mechanized witnesses.
//
// Validate via:
//   sysml -strict -no-record-cache -validate \
//     -calc 'KontinuumActorNativeInferenceProtocols::Audit()' \
//     project.sysml dev/sysml/compiler/structural-context/actor-native-inference-protocols.sysml
package KontinuumActorNativeInferenceProtocols {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    // =========================================================================
    // Traceable Architecture Requirements (Six Iron Laws + Tri-State Lease)
    // =========================================================================

    requirement <'REQ-ANIP-1'> batchedAsyncMicroStreaming : 'KontinuumInvariant' {
        doc /* Law 1: Control-plane token steps MUST use fire-and-forget batched
             * lock-free queues (`LFQueue` / two-queue receipt merge) and
             * work-stealing CPU pools (`WSDeque`) with zero-sleep wakeups;
             * synchronous per-token `actor-call` round trips are forbidden. */
    }

    requirement <'REQ-ANIP-2'> decentralizedBinaryActorMesh : 'KontinuumInvariant' {
        doc /* Law 2: Inter-node inference traffic MUST travel as binary framed
             * `:std/actor` envelopes over `:std/ensemble/network` (DID+UCAN+mTLS)
             * with zero JSON/HTTP hops, decentralized wait-free prefix affinity
             * tables (`ConcurrentTable`), and control/data plane separation
             * (`PortableCheckpointDescriptor` vs Delta-KV block stream).
             * Extended for 3-way disjoint wire framing (Bit-30 Fast-RPC opcodes
             * 1..11, Bit-31 raw slabs), batched POSIX `MAP_SHARED` SHM, direct C11
             * off-heap AES-256-GCM + RFC 5869 HKDF-SHA256 data lanes, single-image
             * OpenSSL 3 ABI provenance, and persistent multi-core Audit0ULP in
             * `KontinuumActorOffheapFabricProtocols` (`actor-offheap-fabric-protocols.sysml`,
             * ADR-0075). */
    }

    requirement <'REQ-ANIP-3'> streamingFirstWinnerKillAndCalm : 'KontinuumInvariant' {
        doc /* Law 3: Distributed speculative tree races MUST arbitrate via
             * monotonic coordinator epoch single-winner CAS and broadcast
             * immediate loser `CANCEL` (<= 1 token lag, zero leaked COW slabs).
             * CALM `k-of-n` early wakeup is permitted strictly on monotone stages. */
    }

    requirement <'REQ-ANIP-4'> partitionedInvertedWatchMesh : 'KontinuumInvariant' {
        doc /* Law 4: Fact retraction wakeups MUST use an O(|cone|+|opaque|)
             * wait-free inverted `ConcurrentTable` watch index with single-winner
             * CAS push mailbox delivery (`thread-send`/`DirectReplyPeer`), zero
             * immune-sibling wakeup messages, and partitioned remote topic routing
             * (blind cluster-wide broadcasts are forbidden). */
    }

    requirement <'REQ-ANIP-5'> expertAffinityClusterRouting : 'KontinuumInvariant' {
        doc /* Law 5: Sparse MoE decode workers advertise compact hot-expert
             * residency bitmaps; routers cluster co-routing requests onto shared
             * nodes to reduce unique active experts U below the C1 DRAM break-even. */
    }

    requirement <'REQ-ANIP-6'> fourDimCreditBackpressure : 'KontinuumInvariant' {
        doc /* Law 6: Dispatch MUST debit conserved 4D `Stock = (hostMB, deviceMB,
             * batchSlots, kvPages)` before execution, offload excess waiters to
             * `COLD-HIBERNATED` under overload, forbid `thread-sleep!`, and run
             * `TimeoutHomeTakeover` on peer disconnect. */
    }

    requirement <'REQ-ANIP-7'> triStateQsbrLeaseAntiStarvation : 'KontinuumInvariant' {
        doc /* Anti-Starvation Invariant: Only micro-quantum/slice `HOT-ACTIVE` or
             * `WARM-PINNED` actors may hold a QSBR `epoch` pin. Long-wait actors
             * (`WATCH-ONLY` / `COLD-HIBERNATED`, > 10 ms) MUST detach their epoch
             * pin while keeping their inverted demand watch active so sleeping
             * actors never stall slab reclamation or violate `poolSlots >= (D+1)*uWave`. */
    }

    // =========================================================================
    // Executable Contract Definitions & Admission Predicates
    // =========================================================================

    part def BatchedMicroStreamContract {
        attribute perTokenSyncRpc : Boolean;
        attribute usesLockFreeBatchQueue : Boolean;
        attribute usesWorkStealingCpuPool : Boolean;
        attribute zeroSleepWakeup : Boolean;
        attribute hostStepOverheadUs : Integer;
        attribute maxAllowedOverheadUs : Integer;
    }

    calc def BatchedMicroStreamAdmitted {
        in c : BatchedMicroStreamContract;
        return ok : Boolean =
            (not c.perTokenSyncRpc) and
            c.usesLockFreeBatchQueue and
            c.usesWorkStealingCpuPool and
            c.zeroSleepWakeup and
            (c.hostStepOverheadUs >= 0) and
            (c.hostStepOverheadUs <= c.maxAllowedOverheadUs);
    }

    part def BinaryActorMeshContract {
        attribute zeroJsonHttpInterNode : Boolean;
        attribute mutualTlsDidUcan : Boolean;
        attribute decentralizedWaitFreeAffinity : Boolean;
        attribute controlDataPlaneSplit : Boolean;
        attribute deltaKvOnly : Boolean;
        attribute descriptorBytes : Integer;
    }

    calc def BinaryActorMeshAdmitted {
        in c : BinaryActorMeshContract;
        return ok : Boolean =
            c.zeroJsonHttpInterNode and
            c.mutualTlsDidUcan and
            c.decentralizedWaitFreeAffinity and
            c.controlDataPlaneSplit and
            c.deltaKvOnly and
            (c.descriptorBytes > 0) and
            (c.descriptorBytes <= 512);
    }

    part def StreamingTreeRaceContract {
        attribute monotonicEpochLedgerCas : Boolean;
        attribute cancelLagTokens : Integer;
        attribute liveCowSlabsAfter : Integer;
        attribute isMonotoneCalmStage : Boolean;
        attribute quorumK : Integer;
        attribute totalN : Integer;
        attribute earlyWakeUsed : Boolean;
    }

    calc def StreamingTreeRaceAdmitted {
        in c : StreamingTreeRaceContract;
        return ok : Boolean =
            c.monotonicEpochLedgerCas and
            (c.cancelLagTokens >= 0) and
            (c.cancelLagTokens <= 1) and
            (c.liveCowSlabsAfter == 0) and
            (c.quorumK >= 1) and
            (c.quorumK <= c.totalN) and
            ((not c.earlyWakeUsed) or c.isMonotoneCalmStage);
    }

    part def PartitionedWatchMeshContract {
        attribute usesInvertedWatchIndex : Boolean;
        attribute fullTableScanOnRetract : Boolean;
        attribute singleWinnerWakeCas : Boolean;
        attribute immuneMessagesSent : Integer;
        attribute partitionedRemoteTopics : Boolean;
        attribute blindClusterBroadcast : Boolean;
        attribute o1ShardMinEpoch : Boolean;
    }

    calc def PartitionedWatchMeshAdmitted {
        in c : PartitionedWatchMeshContract;
        return ok : Boolean =
            c.usesInvertedWatchIndex and
            (not c.fullTableScanOnRetract) and
            c.singleWinnerWakeCas and
            (c.immuneMessagesSent == 0) and
            c.partitionedRemoteTopics and
            (not c.blindClusterBroadcast) and
            c.o1ShardMinEpoch;
    }

    part def ExpertAffinityRoutingContract {
        attribute advertisesHotExpertBitmap : Boolean;
        attribute bitmapBits : Integer;
        attribute acceptedA : Integer;
        attribute topK : Integer;
        attribute uniqueExpertsU : Integer;
        attribute baseDenseMB : Integer;
        attribute expertSliceMB : Integer;
        attribute draftCostMB : Integer;
    }

    calc def ExpertAffinityRoutingAdmitted {
        in c : ExpertAffinityRoutingContract;
        return ok : Boolean =
            c.advertisesHotExpertBitmap and
            (c.bitmapBits >= 64) and
            (c.bitmapBits <= 512) and
            (c.acceptedA > 0) and
            ((c.baseDenseMB + c.uniqueExpertsU * c.expertSliceMB + c.draftCostMB) <
             (c.acceptedA * (c.baseDenseMB + c.topK * c.expertSliceMB)));
    }

    part def CreditBackpressureContract {
        attribute needHostMB : Integer;
        attribute freeHostMB : Integer;
        attribute needDeviceMB : Integer;
        attribute freeDeviceMB : Integer;
        attribute needSlots : Integer;
        attribute freeSlots : Integer;
        attribute needPages : Integer;
        attribute freePages : Integer;
        attribute zeroThreadSleep : Boolean;
        attribute timeoutHomeTakeover : Boolean;
    }

    calc def CreditBackpressureAdmitted {
        in c : CreditBackpressureContract;
        return ok : Boolean =
            (c.needHostMB >= 0) and (c.needHostMB <= c.freeHostMB) and
            (c.needDeviceMB >= 0) and (c.needDeviceMB <= c.freeDeviceMB) and
            (c.needSlots >= 0) and (c.needSlots <= c.freeSlots) and
            (c.needPages >= 0) and (c.needPages <= c.freePages) and
            c.zeroThreadSleep and
            c.timeoutHomeTakeover;
    }

    part def TriStateQsbrLeaseContract {
        attribute isLongWaitActor : Boolean;
        attribute waitDurationMs : Integer;
        attribute holdsEpochPin : Boolean;
        attribute holdsRawSlabPtr : Boolean;
        attribute demandWatchActive : Boolean;
        attribute minEpochLagWaves : Integer;
        attribute maxInFlightWavesD : Integer;
        attribute poolSlots : Integer;
        attribute waveSlots : Integer;
    }

    calc def TriStateQsbrLeaseAdmitted {
        in c : TriStateQsbrLeaseContract;
        return ok : Boolean =
            c.demandWatchActive and
            ((not c.holdsRawSlabPtr) or c.holdsEpochPin) and
            ((not (c.isLongWaitActor or (c.waitDurationMs > 10))) or
             ((not c.holdsEpochPin) and (not c.holdsRawSlabPtr))) and
            (c.minEpochLagWaves >= 0) and
            (c.minEpochLagWaves <= c.maxInFlightWavesD) and
            (c.poolSlots >= (c.maxInFlightWavesD + 1) * c.waveSlots);
    }

    // =========================================================================
    // Admitted Witnesses (7)
    // =========================================================================

    part admittedLaw1BatchedStream : BatchedMicroStreamContract {
        attribute :>> perTokenSyncRpc = false;
        attribute :>> usesLockFreeBatchQueue = true;
        attribute :>> usesWorkStealingCpuPool = true;
        attribute :>> zeroSleepWakeup = true;
        attribute :>> hostStepOverheadUs = 42;
        attribute :>> maxAllowedOverheadUs = 100;
    }

    part admittedLaw2BinaryMesh : BinaryActorMeshContract {
        attribute :>> zeroJsonHttpInterNode = true;
        attribute :>> mutualTlsDidUcan = true;
        attribute :>> decentralizedWaitFreeAffinity = true;
        attribute :>> controlDataPlaneSplit = true;
        attribute :>> deltaKvOnly = true;
        attribute :>> descriptorBytes = 128;
    }

    part admittedLaw3TreeRaceCalm : StreamingTreeRaceContract {
        attribute :>> monotonicEpochLedgerCas = true;
        attribute :>> cancelLagTokens = 1;
        attribute :>> liveCowSlabsAfter = 0;
        attribute :>> isMonotoneCalmStage = true;
        attribute :>> quorumK = 2;
        attribute :>> totalN = 3;
        attribute :>> earlyWakeUsed = true;
    }

    part admittedLaw4WatchMesh : PartitionedWatchMeshContract {
        attribute :>> usesInvertedWatchIndex = true;
        attribute :>> fullTableScanOnRetract = false;
        attribute :>> singleWinnerWakeCas = true;
        attribute :>> immuneMessagesSent = 0;
        attribute :>> partitionedRemoteTopics = true;
        attribute :>> blindClusterBroadcast = false;
        attribute :>> o1ShardMinEpoch = true;
    }

    part admittedLaw5ExpertAffinity : ExpertAffinityRoutingContract {
        attribute :>> advertisesHotExpertBitmap = true;
        attribute :>> bitmapBits = 128;
        attribute :>> acceptedA = 4;
        attribute :>> topK = 8;
        attribute :>> uniqueExpertsU = 16;
        attribute :>> baseDenseMB = 1426;
        attribute :>> expertSliceMB = 68;
        attribute :>> draftCostMB = 0;
    }

    part admittedLaw6CreditStock : CreditBackpressureContract {
        attribute :>> needHostMB = 512;
        attribute :>> freeHostMB = 4096;
        attribute :>> needDeviceMB = 2048;
        attribute :>> freeDeviceMB = 16384;
        attribute :>> needSlots = 4;
        attribute :>> freeSlots = 32;
        attribute :>> needPages = 64;
        attribute :>> freePages = 1024;
        attribute :>> zeroThreadSleep = true;
        attribute :>> timeoutHomeTakeover = true;
    }

    part admittedLaw7WatchOnlyLongWait : TriStateQsbrLeaseContract {
        attribute :>> isLongWaitActor = true;
        attribute :>> waitDurationMs = 30000;
        attribute :>> holdsEpochPin = false;
        attribute :>> holdsRawSlabPtr = false;
        attribute :>> demandWatchActive = true;
        attribute :>> minEpochLagWaves = 2;
        attribute :>> maxInFlightWavesD = 2;
        attribute :>> poolSlots = 48;
        attribute :>> waveSlots = 16;
    }

    // =========================================================================
    // Adversarial Rejected Witnesses (9)
    // =========================================================================

    part rejectedLaw1PerTokenSyncRpc : BatchedMicroStreamContract {
        attribute :>> perTokenSyncRpc = true;
        attribute :>> usesLockFreeBatchQueue = true;
        attribute :>> usesWorkStealingCpuPool = true;
        attribute :>> zeroSleepWakeup = true;
        attribute :>> hostStepOverheadUs = 40;
        attribute :>> maxAllowedOverheadUs = 100;
    }

    part rejectedLaw2HttpJsonHop : BinaryActorMeshContract {
        attribute :>> zeroJsonHttpInterNode = false;
        attribute :>> mutualTlsDidUcan = true;
        attribute :>> decentralizedWaitFreeAffinity = true;
        attribute :>> controlDataPlaneSplit = true;
        attribute :>> deltaKvOnly = true;
        attribute :>> descriptorBytes = 128;
    }

    part rejectedLaw3DelayedCancel : StreamingTreeRaceContract {
        attribute :>> monotonicEpochLedgerCas = true;
        attribute :>> cancelLagTokens = 12;
        attribute :>> liveCowSlabsAfter = 0;
        attribute :>> isMonotoneCalmStage = true;
        attribute :>> quorumK = 2;
        attribute :>> totalN = 3;
        attribute :>> earlyWakeUsed = false;
    }

    part rejectedLaw3NonMonotoneEarlyWake : StreamingTreeRaceContract {
        attribute :>> monotonicEpochLedgerCas = true;
        attribute :>> cancelLagTokens = 0;
        attribute :>> liveCowSlabsAfter = 0;
        attribute :>> isMonotoneCalmStage = false;
        attribute :>> quorumK = 2;
        attribute :>> totalN = 3;
        attribute :>> earlyWakeUsed = true;
    }

    part rejectedLaw4FullTableScan : PartitionedWatchMeshContract {
        attribute :>> usesInvertedWatchIndex = false;
        attribute :>> fullTableScanOnRetract = true;
        attribute :>> singleWinnerWakeCas = true;
        attribute :>> immuneMessagesSent = 0;
        attribute :>> partitionedRemoteTopics = true;
        attribute :>> blindClusterBroadcast = false;
        attribute :>> o1ShardMinEpoch = true;
    }

    part rejectedLaw4BlindClusterBroadcast : PartitionedWatchMeshContract {
        attribute :>> usesInvertedWatchIndex = true;
        attribute :>> fullTableScanOnRetract = false;
        attribute :>> singleWinnerWakeCas = true;
        attribute :>> immuneMessagesSent = 0;
        attribute :>> partitionedRemoteTopics = false;
        attribute :>> blindClusterBroadcast = true;
        attribute :>> o1ShardMinEpoch = true;
    }

    part rejectedLaw5NegativeRoiUnclusteredMoe : ExpertAffinityRoutingContract {
        attribute :>> advertisesHotExpertBitmap = true;
        attribute :>> bitmapBits = 128;
        attribute :>> acceptedA = 2;
        attribute :>> topK = 8;
        attribute :>> uniqueExpertsU = 44;
        attribute :>> baseDenseMB = 1426;
        attribute :>> expertSliceMB = 68;
        attribute :>> draftCostMB = 1125;
    }

    part rejectedLaw6OverdraftDeviceCredit : CreditBackpressureContract {
        attribute :>> needHostMB = 512;
        attribute :>> freeHostMB = 4096;
        attribute :>> needDeviceMB = 20000;
        attribute :>> freeDeviceMB = 16384;
        attribute :>> needSlots = 4;
        attribute :>> freeSlots = 32;
        attribute :>> needPages = 64;
        attribute :>> freePages = 1024;
        attribute :>> zeroThreadSleep = true;
        attribute :>> timeoutHomeTakeover = true;
    }

    part rejectedLaw7LongWaitEpochPinStarvation : TriStateQsbrLeaseContract {
        attribute :>> isLongWaitActor = true;
        attribute :>> waitDurationMs = 30000;
        attribute :>> holdsEpochPin = true;
        attribute :>> holdsRawSlabPtr = false;
        attribute :>> demandWatchActive = true;
        attribute :>> minEpochLagWaves = 50000;
        attribute :>> maxInFlightWavesD = 2;
        attribute :>> poolSlots = 48;
        attribute :>> waveSlots = 16;
    }

    calc def Audit {
        return ok : Boolean =
            BatchedMicroStreamAdmitted(admittedLaw1BatchedStream) and
            BinaryActorMeshAdmitted(admittedLaw2BinaryMesh) and
            StreamingTreeRaceAdmitted(admittedLaw3TreeRaceCalm) and
            PartitionedWatchMeshAdmitted(admittedLaw4WatchMesh) and
            ExpertAffinityRoutingAdmitted(admittedLaw5ExpertAffinity) and
            CreditBackpressureAdmitted(admittedLaw6CreditStock) and
            TriStateQsbrLeaseAdmitted(admittedLaw7WatchOnlyLongWait) and
            not BatchedMicroStreamAdmitted(rejectedLaw1PerTokenSyncRpc) and
            not BinaryActorMeshAdmitted(rejectedLaw2HttpJsonHop) and
            not StreamingTreeRaceAdmitted(rejectedLaw3DelayedCancel) and
            not StreamingTreeRaceAdmitted(rejectedLaw3NonMonotoneEarlyWake) and
            not PartitionedWatchMeshAdmitted(rejectedLaw4FullTableScan) and
            not PartitionedWatchMeshAdmitted(rejectedLaw4BlindClusterBroadcast) and
            not ExpertAffinityRoutingAdmitted(rejectedLaw5NegativeRoiUnclusteredMoe) and
            not CreditBackpressureAdmitted(rejectedLaw6OverdraftDeviceCredit) and
            not TriStateQsbrLeaseAdmitted(rejectedLaw7LongWaitEpochPinStarvation);
    }
}
