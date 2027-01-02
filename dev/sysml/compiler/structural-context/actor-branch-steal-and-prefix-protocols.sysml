// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Companion Executable SysML v2 Architecture Model for Rounds 10-12:
//   - REQ-AOFP-11: Lever H15 Cross-Process `WSDeque` Speculative Branch Stealing
//     (Bit-30 opcode 13 `STEAL_BRANCH`, fixed 96-byte wire envelope, 64-bit
//      atomic lease word `[state:3 | dirty:1 | gen:16 | race_epoch:44]`).
//   - REQ-AOFP-12: Lever H14b Suffix-Only Delta-KV Handoff & Multi-Peer
//     Prefix-Affinity Routing (`argmax` live non-retracted peer).
//   - REQ-AOFP-13: Lever H17 Single-Flight Continuation Forest (Bit-30 opcode 14).
//   - REQ-AOFP-14: Lever H16a Pluggable Kernel-Bypass Transport ABI.
//   - REQ-AOFP-15: Lever H19 Algebraic Speculative Memo-Trees (Bit-30 opcode 15
//     `DRAFT_GRAFT`, `32..284 B`, `W <= 63`, `C1` MoE clamp, `0-ULP` parity).
//   - REQ-AOFP-16: Lever H20a Dual-Custody Attention-Sink Delta KV Paging
//     (exact FP16 sinks + tail, `Audit0ULP` vs `FastCommodity` middle tier).
//
// Companion to `actor-offheap-fabric-protocols.sysml` (`REQ-AOFP-1..10`, 728L)
// so every `.sysml` specification remains strictly `< 800L`.
// Authoritatively referenced in ADR-0075 (§2.9–2.14) and ADR-0073 (§3.10).
//
// Grounds directly in machine-checked proofs (0 sorryAx, -DwarningAsError=true):
//   - dev/proofs/lean/ActorBranchStealAndPrefixHandoffSafety.lean (10/10)
//   - dev/proofs/lean/ActorSingleFlightAndTransportAbiSafety.lean (10/10)
//   - dev/proofs/lean/ActorSpecMemoTreeAndSinkPagingSafety.lean (10/10)
//   - dev/proofs/cbmc/branch-steal-and-prefix-handoff-c11/harness.c (0/112, 8/8 mutants)
//   - dev/proofs/cbmc/single-flight-and-transport-abi-c11/harness.c (0/47, 8/8 mutants)
//   - dev/proofs/cbmc/spec-memo-and-sink-paging-c11/harness.c (0/35, 8/8 mutants)
//
// Total witnesses: 12 admitted + 18 rejected = 30 mechanized witnesses.
// (Combined ADR-0075 witness total: 26 + 30 = 56 mechanized witnesses.)
package KontinuumActorBranchStealAndPrefixProtocols {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    // =========================================================================
    // Traceable Architecture Requirements (REQ-AOFP-11 .. REQ-AOFP-16)
    // =========================================================================

    requirement <'REQ-AOFP-11'> crossProcessSpeculativeBranchSteal : 'KontinuumInvariant' {
        doc /* Cross-process speculative branch stealing (Lever H15, Bit-30 opcode 13
             * `STEAL_BRANCH`) MUST transmit a constant 96-byte payload (fitting 42x
             * inside the 4 KiB reusable RX scratch buffer), pack slot ownership into
             * one disjoint 64-bit atomic lease word `[state:3|dirty:1|gen:16|epoch:44]`,
             * enforce single-winner CAS exclusion between remote steals and local
             * resume, strictly increment `gen` (rejecting `gen == 65535`), reject
             * dirty or stale-`race_epoch` slots, immediately detach local 4-domain
             * QSBR pin on steal (`STOLEN_REMOTE -> WATCH-ONLY`), and permanently
             * reject late thief results after lease-expiry reclaim or race cancel. */
    }

    requirement <'REQ-AOFP-12'> suffixOnlyPrefixAffinityHandoff : 'KontinuumInvariant' {
        doc /* Multi-node KV delta handoff (Lever H14b) MUST skip Merkle probing
             * (`0 B`, `0 RTT`) when `promptTokens < 512`, transmit strictly the
             * missing suffix `[matchLen .. totalBlocks)` such that
             * `startBlock + missingBlocks == totalBlocks` (0 bytes on full hit),
             * and select `argmax` `matchLen` exclusively over live non-retracted
             * peers (never routing to dead or retracted peers). */
    }

    requirement <'REQ-AOFP-13'> singleFlightContinuationForest : 'KontinuumInvariant' {
        doc /* Cross-tenant `<think>` single-flight coalescing (Lever H17, Bit-30
             * opcode 14 `FLIGHT_JOIN`, fixed 64B envelope fitting 64x in 4 KiB
             * RX scratch) MUST refuse `opaqueTop == true` and non-deterministic
             * requests, isolate `Audit0ULP` from `FastCommodity` composite keys,
             * elect strictly 1 leader per in-flight key, wake ALL followers on
             * leader abort (`0` deadlocks), and poison matching live/memo entries
             * on bi-temporal retraction while keeping immune entries intact. */
    }

    requirement <'REQ-AOFP-14'> pluggableTransportAbiProvenance : 'KontinuumInvariant' {
        doc /* Pluggable kernel-bypass off-heap transport plugins (`H16a`,
             * `kont_oh_transport_ops_t`) MUST enforce strict 5-tier priority
             * `SHM > RDMA_TB5 > IO_URING_KTLS > POSIX_TCP_AEAD > MTLS_BIT31`,
             * admit RDMA / `io_uring+kTLS` ONLY with verified single-image
             * provenance (no `RTLD_DEFAULT`), passing boot-time KAT, mandatory
             * AEAD when `requireAead == true`, and `payloadBytes >= 65536`. */
    }

    requirement <'REQ-AOFP-15'> algebraicSpeculativeMemoTree : 'KontinuumInvariant' {
        doc /* Algebraic speculative memo-tree drafting (Lever H19, Bit-30 opcode
             * 15 `DRAFT_GRAFT`, `32..284 B` fitting 14x in 4 KiB RX scratch)
             * MUST cap draft spans at `W <= 63`, clamp `W <= 4` when a MoE layer
             * crosses the `C1` DRAM thrash threshold, isolate `(model, quant)`,
             * reject dirty or stale-`fact_kt` traces, and accept tokens strictly
             * up to the first greedy mismatch (`0.0000%` `Audit0ULP` decay). */
    }

    requirement <'REQ-AOFP-16'> dualCustodyAttentionSinkPaging : 'KontinuumInvariant' {
        doc /* Dual-custody attention-sink delta KV paging (Lever H20a) MUST
             * partition every page disjointly with exact conservation
             * `sink + middleFp16 + middleQuant + tail == total`, ALWAYS keep
             * attention-sink `[0..wantSink)` and sliding tail windows exact
             * FP16/BF16, and force `middleQuant == 0` under `Audit0ULP`. */
    }

    // =========================================================================
    // Executable Contract Definitions & Admission Predicates
    // =========================================================================

    part def BranchStealLeaseContract {
        attribute opcode : Integer;
        attribute wireBytes : Integer;
        attribute rxScratchBytes : Integer;
        attribute wordBitsTotal : Integer;
        // 0=FREE, 1=PARKED, 2=RUNNING_LOCAL, 3=STOLEN_REMOTE, 4=COMPLETED, 5=ABORTED
        attribute prevState : Integer;
        attribute prevDirty : Boolean;
        attribute prevGen : Integer;
        attribute maxGen : Integer;
        attribute slotRaceEpoch : Integer;
        attribute curRaceEpoch : Integer;
        attribute stealSucceeded : Boolean;
        attribute nextState : Integer;
        attribute nextGen : Integer;
        attribute doubleWinnerCount : Integer;
        attribute holdsLocalQsbrPinAfterSteal : Boolean;
        attribute reclaimedOrCancelled : Boolean;
        attribute lateResultAccepted : Boolean;
    }

    calc def BranchStealLeaseAdmitted {
        in c : BranchStealLeaseContract;
        return ok : Boolean =
            (c.opcode == 13) and
            (c.wireBytes == 96) and
            ((c.wireBytes * 42) <= c.rxScratchBytes) and
            (c.wordBitsTotal == 64) and
            (c.maxGen == 65535) and
            (c.doubleWinnerCount == 0) and
            (c.stealSucceeded implies (
                (c.prevState == 1) and
                (not c.prevDirty) and
                (c.slotRaceEpoch >= c.curRaceEpoch) and
                (c.prevGen < c.maxGen) and
                (c.nextState == 3) and
                (c.nextGen == (c.prevGen + 1)) and
                (not c.holdsLocalQsbrPinAfterSteal)
            )) and
            (c.reclaimedOrCancelled implies (not c.lateResultAccepted));
    }

    part def PrefixAffinityHandoffContract {
        attribute promptTokens : Integer;
        attribute minProbeTokens : Integer;
        attribute probeWireBytes : Integer;
        attribute totalBlocks : Integer;
        attribute matchLen : Integer;
        attribute startBlock : Integer;
        attribute missingBlocks : Integer;
        attribute selectedPeerLive : Boolean;
        attribute selectedPeerRetracted : Boolean;
        attribute selectedMatchLen : Integer;
        attribute maxEligibleMatchLen : Integer;
    }

    calc def PrefixAffinityHandoffAdmitted {
        in c : PrefixAffinityHandoffContract;
        return ok : Boolean =
            (c.minProbeTokens == 512) and
            ((c.promptTokens < c.minProbeTokens) implies (c.probeWireBytes == 0)) and
            ((c.promptTokens >= c.minProbeTokens) implies (c.probeWireBytes >= 48)) and
            (c.startBlock <= c.totalBlocks) and
            ((c.startBlock + c.missingBlocks) == c.totalBlocks) and
            ((c.matchLen >= c.totalBlocks) implies (c.missingBlocks == 0)) and
            c.selectedPeerLive and
            (not c.selectedPeerRetracted) and
            (c.selectedMatchLen == c.maxEligibleMatchLen);
    }

    part def SingleFlightForestContract {
        attribute opcode : Integer;
        attribute wireBytes : Integer;
        attribute rxScratchBytes : Integer;
        attribute opaqueTop : Boolean;
        attribute deterministic : Boolean;
        attribute coalesced : Boolean;
        attribute mixedAuditAndFast : Boolean;
        attribute concurrentLeaders : Integer;
        attribute leaderAborted : Boolean;
        attribute deadlockedFollowers : Integer;
        attribute dirtyOrStale : Boolean;
        attribute servedPoisonedMemo : Boolean;
        attribute immuneEvicted : Boolean;
    }

    calc def SingleFlightForestAdmitted {
        in c : SingleFlightForestContract;
        return ok : Boolean =
            (c.opcode == 14) and
            (c.wireBytes == 64) and
            ((c.wireBytes * 64) <= c.rxScratchBytes) and
            (c.coalesced implies ((not c.opaqueTop) and c.deterministic)) and
            (not c.mixedAuditAndFast) and
            (c.concurrentLeaders <= 1) and
            (c.leaderAborted implies (c.deadlockedFollowers == 0)) and
            (c.dirtyOrStale implies (not c.servedPoisonedMemo)) and
            (not c.immuneEvicted);
    }

    part def TransportAbiPluginContract {
        attribute shmEligible : Boolean;
        attribute requireAead : Boolean;
        attribute payloadBytes : Integer;
        // 0=reject, 1=shm, 2=rdmaTb5, 3=ioUringKtls, 4=posixTcpAead, 5=mtlsBit31
        attribute selectedDriver : Integer;
        attribute driverProvenanceOk : Boolean;
        attribute driverKatOk : Boolean;
        attribute driverAeadOk : Boolean;
    }

    calc def TransportAbiPluginAdmitted {
        in c : TransportAbiPluginContract;
        return ok : Boolean =
            (c.shmEligible implies (c.selectedDriver == 1)) and
            (((c.selectedDriver == 2) or (c.selectedDriver == 3)) implies (
                c.driverProvenanceOk and
                c.driverKatOk and
                ((not c.requireAead) or c.driverAeadOk) and
                (c.payloadBytes >= 65536)
            )) and
            ((c.selectedDriver == 4) implies (
                c.driverProvenanceOk and
                c.driverKatOk and
                ((not c.requireAead) or c.driverAeadOk)
            ));
    }

    part def SpecMemoTreeContract {
        attribute opcode : Integer;
        attribute maxWireBytes : Integer;
        attribute rxScratchBytes : Integer;
        attribute draftLen : Integer;
        attribute isMoe : Boolean;
        attribute moeThrashing : Boolean;
        attribute modelAndQuantMatch : Boolean;
        attribute traceDirtyOrStale : Boolean;
        attribute grafted : Boolean;
        attribute verifyFirstMismatch : Integer;
        attribute verifyAccepted : Integer;
    }

    calc def SpecMemoTreeAdmitted {
        in c : SpecMemoTreeContract;
        return ok : Boolean =
            (c.opcode == 15) and (c.maxWireBytes == 284) and
            ((c.maxWireBytes * 14) <= c.rxScratchBytes) and
            (c.draftLen >= 0) and (c.draftLen <= 63) and
            ((c.isMoe and c.moeThrashing) implies (c.draftLen <= 4)) and
            (c.grafted implies (c.modelAndQuantMatch and (not c.traceDirtyOrStale))) and
            (c.verifyAccepted <= c.draftLen) and
            (c.verifyAccepted == c.verifyFirstMismatch);
    }

    part def SinkKvPagingContract {
        attribute totalPages : Integer;
        attribute wantSink : Integer;
        attribute wantTail : Integer;
        attribute audit0Ulp : Boolean;
        attribute sinkPages : Integer;
        attribute middleFp16 : Integer;
        attribute middleQuant : Integer;
        attribute tailPages : Integer;
    }

    calc def SinkKvPagingAdmitted {
        in c : SinkKvPagingContract;
        return ok : Boolean =
            ((c.sinkPages + c.middleFp16 + c.middleQuant + c.tailPages) == c.totalPages) and
            ((c.totalPages >= c.wantSink) implies (c.sinkPages == c.wantSink)) and
            ((c.totalPages < c.wantSink) implies (c.sinkPages == c.totalPages)) and
            ((c.totalPages >= (c.wantSink + c.wantTail)) implies (c.tailPages == c.wantTail)) and
            (c.audit0Ulp implies (c.middleQuant == 0));
    }

    // =========================================================================
    // Mechanized Admitted Positive Witnesses (12 total)
    // =========================================================================

    part admittedCleanRemoteSteal : BranchStealLeaseContract {
        attribute :>> opcode = 13;
        attribute :>> wireBytes = 96;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> wordBitsTotal = 64; // 3 + 1 + 16 + 44
        attribute :>> prevState = 1;      // PARKED
        attribute :>> prevDirty = false;
        attribute :>> prevGen = 0;
        attribute :>> maxGen = 65535;
        attribute :>> slotRaceEpoch = 5;
        attribute :>> curRaceEpoch = 5;
        attribute :>> stealSucceeded = true;
        attribute :>> nextState = 3;      // STOLEN_REMOTE (WATCH-ONLY)
        attribute :>> nextGen = 1;
        attribute :>> doubleWinnerCount = 0;
        attribute :>> holdsLocalQsbrPinAfterSteal = false;
        attribute :>> reclaimedOrCancelled = false;
        attribute :>> lateResultAccepted = false;
    }

    part admittedExpiredLeaseReclaim : BranchStealLeaseContract {
        attribute :>> opcode = 13;
        attribute :>> wireBytes = 96;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> wordBitsTotal = 64;
        attribute :>> prevState = 3;      // already STOLEN_REMOTE
        attribute :>> prevDirty = false;
        attribute :>> prevGen = 1;
        attribute :>> maxGen = 65535;
        attribute :>> slotRaceEpoch = 5;
        attribute :>> curRaceEpoch = 5;
        attribute :>> stealSucceeded = false;
        attribute :>> nextState = 5;      // ABORTED after reclaim
        attribute :>> nextGen = 2;
        attribute :>> doubleWinnerCount = 0;
        attribute :>> holdsLocalQsbrPinAfterSteal = false;
        attribute :>> reclaimedOrCancelled = true;
        attribute :>> lateResultAccepted = false; // permanently blocked
    }

    part admittedFullHitThreeNodeRoute : PrefixAffinityHandoffContract {
        attribute :>> promptTokens = 131072;
        attribute :>> minProbeTokens = 512;
        attribute :>> probeWireBytes = 48;
        attribute :>> totalBlocks = 256;
        attribute :>> matchLen = 256;
        attribute :>> startBlock = 256;
        attribute :>> missingBlocks = 0;  // 64 MiB saved
        attribute :>> selectedPeerLive = true;
        attribute :>> selectedPeerRetracted = false;
        attribute :>> selectedMatchLen = 256;
        attribute :>> maxEligibleMatchLen = 256;
    }

    part admittedShortPromptBypass : PrefixAffinityHandoffContract {
        attribute :>> promptTokens = 256; // < 512
        attribute :>> minProbeTokens = 512;
        attribute :>> probeWireBytes = 0; // zero network overhead
        attribute :>> totalBlocks = 1;
        attribute :>> matchLen = 0;
        attribute :>> startBlock = 0;
        attribute :>> missingBlocks = 1;
        attribute :>> selectedPeerLive = true;
        attribute :>> selectedPeerRetracted = false;
        attribute :>> selectedMatchLen = 0;
        attribute :>> maxEligibleMatchLen = 0;
    }

    // =========================================================================
    // Mechanized Rejected Negative Witnesses (18 total; Must ALL Fail)
    // =========================================================================

    part rejectedDoubleStealWinner : BranchStealLeaseContract {
        attribute :>> opcode = 13;
        attribute :>> wireBytes = 96;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> wordBitsTotal = 64;
        attribute :>> prevState = 3; // already stolen
        attribute :>> prevDirty = false;
        attribute :>> prevGen = 1;
        attribute :>> maxGen = 65535;
        attribute :>> slotRaceEpoch = 5;
        attribute :>> curRaceEpoch = 5;
        attribute :>> stealSucceeded = true; // MUTANT_ALLOW_DOUBLE_STEAL
        attribute :>> nextState = 3;
        attribute :>> nextGen = 2;
        attribute :>> doubleWinnerCount = 1;
        attribute :>> holdsLocalQsbrPinAfterSteal = false;
        attribute :>> reclaimedOrCancelled = false;
        attribute :>> lateResultAccepted = false;
    }

    part rejectedDirtyBranchStolen : BranchStealLeaseContract {
        attribute :>> opcode = 13;
        attribute :>> wireBytes = 96;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> wordBitsTotal = 64;
        attribute :>> prevState = 1;
        attribute :>> prevDirty = true; // retracted branch
        attribute :>> prevGen = 0;
        attribute :>> maxGen = 65535;
        attribute :>> slotRaceEpoch = 5;
        attribute :>> curRaceEpoch = 5;
        attribute :>> stealSucceeded = true; // MUTANT_STEAL_DIRTY_BRANCH
        attribute :>> nextState = 3;
        attribute :>> nextGen = 1;
        attribute :>> doubleWinnerCount = 0;
        attribute :>> holdsLocalQsbrPinAfterSteal = false;
        attribute :>> reclaimedOrCancelled = false;
        attribute :>> lateResultAccepted = false;
    }

    part rejectedQsbrPinLeakedOnSteal : BranchStealLeaseContract {
        attribute :>> opcode = 13;
        attribute :>> wireBytes = 96;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> wordBitsTotal = 64;
        attribute :>> prevState = 1;
        attribute :>> prevDirty = false;
        attribute :>> prevGen = 0;
        attribute :>> maxGen = 65535;
        attribute :>> slotRaceEpoch = 5;
        attribute :>> curRaceEpoch = 5;
        attribute :>> stealSucceeded = true;
        attribute :>> nextState = 3;
        attribute :>> nextGen = 1;
        attribute :>> doubleWinnerCount = 0;
        attribute :>> holdsLocalQsbrPinAfterSteal = true; // MUTANT_KEEP_QSBR_PIN_ON_STOLEN
        attribute :>> reclaimedOrCancelled = false;
        attribute :>> lateResultAccepted = false;
    }

    part rejectedLateResultAfterReclaim : BranchStealLeaseContract {
        attribute :>> opcode = 13;
        attribute :>> wireBytes = 96;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> wordBitsTotal = 64;
        attribute :>> prevState = 5;
        attribute :>> prevDirty = false;
        attribute :>> prevGen = 2;
        attribute :>> maxGen = 65535;
        attribute :>> slotRaceEpoch = 5;
        attribute :>> curRaceEpoch = 5;
        attribute :>> stealSucceeded = false;
        attribute :>> nextState = 4;
        attribute :>> nextGen = 3;
        attribute :>> doubleWinnerCount = 0;
        attribute :>> holdsLocalQsbrPinAfterSteal = false;
        attribute :>> reclaimedOrCancelled = true;
        attribute :>> lateResultAccepted = true; // MUTANT_ACCEPT_LATE_AFTER_RECLAIM
    }

    part rejectedSuffixDroppedBlock : PrefixAffinityHandoffContract {
        attribute :>> promptTokens = 131072;
        attribute :>> minProbeTokens = 512;
        attribute :>> probeWireBytes = 1260;
        attribute :>> totalBlocks = 256;
        attribute :>> matchLen = 192;
        attribute :>> startBlock = 192;
        attribute :>> missingBlocks = 63; // MUTANT_SUFFIX_DROP_ONE_BLOCK (192+63 != 256)
        attribute :>> selectedPeerLive = true;
        attribute :>> selectedPeerRetracted = false;
        attribute :>> selectedMatchLen = 192;
        attribute :>> maxEligibleMatchLen = 192;
    }

    part rejectedDeadPeerSelected : PrefixAffinityHandoffContract {
        attribute :>> promptTokens = 131072;
        attribute :>> minProbeTokens = 512;
        attribute :>> probeWireBytes = 48;
        attribute :>> totalBlocks = 256;
        attribute :>> matchLen = 256;
        attribute :>> startBlock = 256;
        attribute :>> missingBlocks = 0;
        attribute :>> selectedPeerLive = false; // MUTANT_PICK_DEAD_PEER
        attribute :>> selectedPeerRetracted = false;
        attribute :>> selectedMatchLen = 256;
        attribute :>> maxEligibleMatchLen = 192;
    }

    part admittedSingleFlightFanIn64 : SingleFlightForestContract {
        attribute :>> opcode = 14;
        attribute :>> wireBytes = 64;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> opaqueTop = false;
        attribute :>> deterministic = true;
        attribute :>> coalesced = true;
        attribute :>> mixedAuditAndFast = false;
        attribute :>> concurrentLeaders = 1;
        attribute :>> leaderAborted = false;
        attribute :>> deadlockedFollowers = 0;
        attribute :>> dirtyOrStale = false;
        attribute :>> servedPoisonedMemo = false;
        attribute :>> immuneEvicted = false;
    }

    part admittedSingleFlightAbortWakeAll : SingleFlightForestContract {
        attribute :>> opcode = 14;
        attribute :>> wireBytes = 64;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> opaqueTop = false;
        attribute :>> deterministic = true;
        attribute :>> coalesced = true;
        attribute :>> mixedAuditAndFast = false;
        attribute :>> concurrentLeaders = 1;
        attribute :>> leaderAborted = true;
        attribute :>> deadlockedFollowers = 0;
        attribute :>> dirtyOrStale = true;
        attribute :>> servedPoisonedMemo = false;
        attribute :>> immuneEvicted = false;
    }

    part admittedRdmaTb5Plugin : TransportAbiPluginContract {
        attribute :>> shmEligible = false;
        attribute :>> requireAead = true;
        attribute :>> payloadBytes = 262144; // >= 64 KiB
        attribute :>> selectedDriver = 2;    // RDMA_TB5
        attribute :>> driverProvenanceOk = true;
        attribute :>> driverKatOk = true;
        attribute :>> driverAeadOk = true;
    }

    part admittedPosixTcpHostDefault : TransportAbiPluginContract {
        attribute :>> shmEligible = false;
        attribute :>> requireAead = true;
        attribute :>> payloadBytes = 262144;
        attribute :>> selectedDriver = 4; // POSIX_TCP_AEAD
        attribute :>> driverProvenanceOk = true;
        attribute :>> driverKatOk = true;
        attribute :>> driverAeadOk = true;
    }

    part rejectedOpaqueCoalesced : SingleFlightForestContract {
        attribute :>> opcode = 14;
        attribute :>> wireBytes = 64;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> opaqueTop = true; // external tool side effect
        attribute :>> deterministic = true;
        attribute :>> coalesced = true; // MUTANT_SF_ALLOW_OPAQUE
        attribute :>> mixedAuditAndFast = false;
        attribute :>> concurrentLeaders = 1;
        attribute :>> leaderAborted = false;
        attribute :>> deadlockedFollowers = 0;
        attribute :>> dirtyOrStale = false;
        attribute :>> servedPoisonedMemo = false;
        attribute :>> immuneEvicted = false;
    }

    part rejectedTwoConcurrentLeaders : SingleFlightForestContract {
        attribute :>> opcode = 14;
        attribute :>> wireBytes = 64;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> opaqueTop = false;
        attribute :>> deterministic = true;
        attribute :>> coalesced = true;
        attribute :>> mixedAuditAndFast = false;
        attribute :>> concurrentLeaders = 2; // MUTANT_SF_ALLOW_TWO_LEADERS
        attribute :>> leaderAborted = false;
        attribute :>> deadlockedFollowers = 0;
        attribute :>> dirtyOrStale = false;
        attribute :>> servedPoisonedMemo = false;
        attribute :>> immuneEvicted = false;
    }

    part rejectedPoisonedMemoServed : SingleFlightForestContract {
        attribute :>> opcode = 14;
        attribute :>> wireBytes = 64;
        attribute :>> rxScratchBytes = 4096;
        attribute :>> opaqueTop = false;
        attribute :>> deterministic = true;
        attribute :>> coalesced = true;
        attribute :>> mixedAuditAndFast = false;
        attribute :>> concurrentLeaders = 0;
        attribute :>> leaderAborted = false;
        attribute :>> deadlockedFollowers = 0;
        attribute :>> dirtyOrStale = true;
        attribute :>> servedPoisonedMemo = true; // MUTANT_SF_SERVE_POISONED_MEMO
        attribute :>> immuneEvicted = false;
    }

    part rejectedPluginNoProvenance : TransportAbiPluginContract {
        attribute :>> shmEligible = false;
        attribute :>> requireAead = true;
        attribute :>> payloadBytes = 262144;
        attribute :>> selectedDriver = 2;
        attribute :>> driverProvenanceOk = false; // MUTANT_TP_SKIP_PROVENANCE
        attribute :>> driverKatOk = true;
        attribute :>> driverAeadOk = true;
    }

    part rejectedPluginNoKat : TransportAbiPluginContract {
        attribute :>> shmEligible = false;
        attribute :>> requireAead = true;
        attribute :>> payloadBytes = 262144;
        attribute :>> selectedDriver = 3; // IO_URING_KTLS
        attribute :>> driverProvenanceOk = true;
        attribute :>> driverKatOk = false; // MUTANT_TP_SKIP_KAT
        attribute :>> driverAeadOk = true;
    }

    part rejectedPluginTinyPayload : TransportAbiPluginContract {
        attribute :>> shmEligible = false;
        attribute :>> requireAead = true;
        attribute :>> payloadBytes = 32768; // < 64 KiB negative ROI
        attribute :>> selectedDriver = 2;   // MUTANT_TP_BYPASS_TINY_PAYLOAD
        attribute :>> driverProvenanceOk = true;
        attribute :>> driverKatOk = true;
        attribute :>> driverAeadOk = true;
    }

    // Round 12 Witnesses (4 admitted + 6 rejected for REQ-AOFP-15 & REQ-AOFP-16)
    part admittedDenseMemoGraft63 : SpecMemoTreeContract {
        attribute :>> opcode = 15; attribute :>> maxWireBytes = 284; attribute :>> rxScratchBytes = 4096;
        attribute :>> draftLen = 63; attribute :>> isMoe = false; attribute :>> moeThrashing = false;
        attribute :>> modelAndQuantMatch = true; attribute :>> traceDirtyOrStale = false;
        attribute :>> grafted = true; attribute :>> verifyFirstMismatch = 63; attribute :>> verifyAccepted = 63;
    }

    part admittedMoeThrashClamped4 : SpecMemoTreeContract {
        attribute :>> opcode = 15; attribute :>> maxWireBytes = 284; attribute :>> rxScratchBytes = 4096;
        attribute :>> draftLen = 4; attribute :>> isMoe = true; attribute :>> moeThrashing = true;
        attribute :>> modelAndQuantMatch = true; attribute :>> traceDirtyOrStale = false;
        attribute :>> grafted = true; attribute :>> verifyFirstMismatch = 3; attribute :>> verifyAccepted = 3;
    }

    part admittedSinkPagingAudit0Ulp : SinkKvPagingContract {
        attribute :>> totalPages = 2048; attribute :>> wantSink = 4; attribute :>> wantTail = 64;
        attribute :>> audit0Ulp = true; attribute :>> sinkPages = 4; attribute :>> middleFp16 = 1980;
        attribute :>> middleQuant = 0; attribute :>> tailPages = 64;
    }

    part admittedSinkPagingFastCommodity : SinkKvPagingContract {
        attribute :>> totalPages = 2048; attribute :>> wantSink = 4; attribute :>> wantTail = 64;
        attribute :>> audit0Ulp = false; attribute :>> sinkPages = 4; attribute :>> middleFp16 = 0;
        attribute :>> middleQuant = 1980; attribute :>> tailPages = 64;
    }

    part rejectedDraftOver63 : SpecMemoTreeContract {
        attribute :>> opcode = 15; attribute :>> maxWireBytes = 284; attribute :>> rxScratchBytes = 4096;
        attribute :>> draftLen = 64; // MUTANT_SMT_ALLOW_W_OVER_63
        attribute :>> isMoe = false; attribute :>> moeThrashing = false;
        attribute :>> modelAndQuantMatch = true; attribute :>> traceDirtyOrStale = false;
        attribute :>> grafted = true; attribute :>> verifyFirstMismatch = 64; attribute :>> verifyAccepted = 64;
    }

    part rejectedMoeThrashUnclamped : SpecMemoTreeContract {
        attribute :>> opcode = 15; attribute :>> maxWireBytes = 284; attribute :>> rxScratchBytes = 4096;
        attribute :>> draftLen = 16; // MUTANT_SMT_IGNORE_MOE_THRASH
        attribute :>> isMoe = true; attribute :>> moeThrashing = true;
        attribute :>> modelAndQuantMatch = true; attribute :>> traceDirtyOrStale = false;
        attribute :>> grafted = true; attribute :>> verifyFirstMismatch = 16; attribute :>> verifyAccepted = 16;
    }

    part rejectedWrongModelOrDirtyGraft : SpecMemoTreeContract {
        attribute :>> opcode = 15; attribute :>> maxWireBytes = 284; attribute :>> rxScratchBytes = 4096;
        attribute :>> draftLen = 16; attribute :>> isMoe = false; attribute :>> moeThrashing = false;
        attribute :>> modelAndQuantMatch = false; // MUTANT_SMT_GRAFT_WRONG_MODEL
        attribute :>> traceDirtyOrStale = true;   // MUTANT_SMT_GRAFT_DIRTY_ZONE
        attribute :>> grafted = true; attribute :>> verifyFirstMismatch = 0; attribute :>> verifyAccepted = 0;
    }

    part rejectedVerifyAcceptsMismatch : SpecMemoTreeContract {
        attribute :>> opcode = 15; attribute :>> maxWireBytes = 284; attribute :>> rxScratchBytes = 4096;
        attribute :>> draftLen = 16; attribute :>> isMoe = false; attribute :>> moeThrashing = false;
        attribute :>> modelAndQuantMatch = true; attribute :>> traceDirtyOrStale = false;
        attribute :>> grafted = true; attribute :>> verifyFirstMismatch = 5;
        attribute :>> verifyAccepted = 6; // MUTANT_SMT_VERIFY_ACCEPT_MISMATCH
    }

    part rejectedQuantUnderAudit0Ulp : SinkKvPagingContract {
        attribute :>> totalPages = 2048; attribute :>> wantSink = 4; attribute :>> wantTail = 64;
        attribute :>> audit0Ulp = true; attribute :>> sinkPages = 4; attribute :>> middleFp16 = 0;
        attribute :>> middleQuant = 1980; // MUTANT_KV_QUANT_UNDER_AUDIT0ULP
        attribute :>> tailPages = 64;
    }

    part rejectedQuantizedAttentionSink : SinkKvPagingContract {
        attribute :>> totalPages = 2048; attribute :>> wantSink = 4; attribute :>> wantTail = 64;
        attribute :>> audit0Ulp = false; attribute :>> sinkPages = 0; // MUTANT_KV_QUANT_ATTENTION_SINK
        attribute :>> middleFp16 = 0; attribute :>> middleQuant = 1984; attribute :>> tailPages = 64;
    }

    calc def Audit {
        return ok : Boolean =
            BranchStealLeaseAdmitted(admittedCleanRemoteSteal) and
            BranchStealLeaseAdmitted(admittedExpiredLeaseReclaim) and
            PrefixAffinityHandoffAdmitted(admittedFullHitThreeNodeRoute) and
            PrefixAffinityHandoffAdmitted(admittedShortPromptBypass) and
            SingleFlightForestAdmitted(admittedSingleFlightFanIn64) and
            SingleFlightForestAdmitted(admittedSingleFlightAbortWakeAll) and
            TransportAbiPluginAdmitted(admittedRdmaTb5Plugin) and
            TransportAbiPluginAdmitted(admittedPosixTcpHostDefault) and
            SpecMemoTreeAdmitted(admittedDenseMemoGraft63) and
            SpecMemoTreeAdmitted(admittedMoeThrashClamped4) and
            SinkKvPagingAdmitted(admittedSinkPagingAudit0Ulp) and
            SinkKvPagingAdmitted(admittedSinkPagingFastCommodity) and
            not BranchStealLeaseAdmitted(rejectedDoubleStealWinner) and
            not BranchStealLeaseAdmitted(rejectedDirtyBranchStolen) and
            not BranchStealLeaseAdmitted(rejectedQsbrPinLeakedOnSteal) and
            not BranchStealLeaseAdmitted(rejectedLateResultAfterReclaim) and
            not PrefixAffinityHandoffAdmitted(rejectedSuffixDroppedBlock) and
            not PrefixAffinityHandoffAdmitted(rejectedDeadPeerSelected) and
            not SingleFlightForestAdmitted(rejectedOpaqueCoalesced) and
            not SingleFlightForestAdmitted(rejectedTwoConcurrentLeaders) and
            not SingleFlightForestAdmitted(rejectedPoisonedMemoServed) and
            not TransportAbiPluginAdmitted(rejectedPluginNoProvenance) and
            not TransportAbiPluginAdmitted(rejectedPluginNoKat) and
            not TransportAbiPluginAdmitted(rejectedPluginTinyPayload) and
            not SpecMemoTreeAdmitted(rejectedDraftOver63) and
            not SpecMemoTreeAdmitted(rejectedMoeThrashUnclamped) and
            not SpecMemoTreeAdmitted(rejectedWrongModelOrDirtyGraft) and
            not SpecMemoTreeAdmitted(rejectedVerifyAcceptsMismatch) and
            not SinkKvPagingAdmitted(rejectedQuantUnderAudit0Ulp) and
            not SinkKvPagingAdmitted(rejectedQuantizedAttentionSink);
    }
}
