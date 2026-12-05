// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Companion Executable SysML v2 Architecture Model for Round 10:
//   - REQ-AOFP-11: Lever H15 Cross-Process `WSDeque` Speculative Branch Stealing
//     (Bit-30 opcode 13 `STEAL_BRANCH`, fixed 96-byte wire envelope, 64-bit
//      atomic lease word `[state:3 | dirty:1 | gen:16 | race_epoch:44]`).
//   - REQ-AOFP-12: Lever H14b Suffix-Only Delta-KV Handoff & Multi-Peer
//     Prefix-Affinity Routing (`argmax` live non-retracted peer).
//
// Companion to `actor-offheap-fabric-protocols.sysml` (`REQ-AOFP-1..10`, 728L)
// so every `.sysml` specification remains strictly `< 800L`.
// Authoritatively referenced in ADR-0075 (§2.9–2.10) and ADR-0073 (§3.10).
//
// Grounds directly in machine-checked proofs (0 sorryAx, -DwarningAsError=true):
//   - dev/proofs/lean/ActorBranchStealAndPrefixHandoffSafety.lean (10/10)
//   - dev/proofs/cbmc/branch-steal-and-prefix-handoff-c11/harness.c (0/112, 8/8 mutants)
//
// Total witnesses: 4 admitted + 6 rejected = 10 mechanized witnesses.
// (Combined ADR-0075 witness total: 26 + 10 = 36 mechanized witnesses.)
package KontinuumActorBranchStealAndPrefixProtocols {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    // =========================================================================
    // Traceable Architecture Requirements (REQ-AOFP-11 .. REQ-AOFP-12)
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

    // =========================================================================
    // 4 Admitted Positive Witnesses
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
    // 6 Rejected Negative Witnesses (Must ALL Fail Admission)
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

    calc def Audit {
        return ok : Boolean =
            BranchStealLeaseAdmitted(admittedCleanRemoteSteal) and
            BranchStealLeaseAdmitted(admittedExpiredLeaseReclaim) and
            PrefixAffinityHandoffAdmitted(admittedFullHitThreeNodeRoute) and
            PrefixAffinityHandoffAdmitted(admittedShortPromptBypass) and
            not BranchStealLeaseAdmitted(rejectedDoubleStealWinner) and
            not BranchStealLeaseAdmitted(rejectedDirtyBranchStolen) and
            not BranchStealLeaseAdmitted(rejectedQsbrPinLeakedOnSteal) and
            not BranchStealLeaseAdmitted(rejectedLateResultAfterReclaim) and
            not PrefixAffinityHandoffAdmitted(rejectedSuffixDroppedBlock) and
            not PrefixAffinityHandoffAdmitted(rejectedDeadPeerSelected);
    }
}
