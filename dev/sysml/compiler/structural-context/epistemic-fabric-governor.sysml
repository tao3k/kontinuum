/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Strict Executable SysML v2 Architectural Specification for the
 * Epistemic Fabric Governor & Ensemble Channel Closure
 * (`dev/sysml/compiler/structural-context/epistemic-fabric-governor.sysml`).
 *
 * Bound Design Spec: docs/40-49-specs/48.02-universal-staging-ring-shannon-roofline-abi.org
 */

package KontinuumEpistemicFabricGovernor {
    private import ScalarValues::*;

    // =========================================================================
    // Requirements
    // =========================================================================

    requirement def <'REQ-EFG-1'> AtomicConservedBurnLeaseReq {
        doc /* Tenant burn-lease accounting MUST execute atomically inside a
             * cache-line aligned still-slab escrow preserving
             * 0 <= burnSpent <= burnLimit with monotonic revocation and zero
             * Actor-Fanout overdraw races. */
    }

    requirement def <'REQ-EFG-2'> RewindEpochAndReplayFirewallReq {
        doc /* Authenticated compact graft capsules MUST bind frameEpoch to
             * both the active leaseEpoch and the backbone rewindFloor and
             * pass an O(1) replay-digest window before debiting burn quota. */
    }

    requirement def <'REQ-EFG-3'> CompactGraftTrafficDominanceReq {
        doc /* Authenticated 284-byte replayable graft transfers MUST strictly
             * dominate dense raw KV block transfers (284 < rawKvBytes) and
             * account exact avoided wire bytes wait-free. */
    }

    requirement def <'REQ-EFG-4'> ExactIntegerSinkTailPagingReq {
        doc /* Mandatory long-context Sink-Tail paging MUST preserve attention
             * sinks and recency tail pages while certifying exact integer
             * ratio (totalPages * 100 >= retainedPages * 395). */
    }

    requirement def <'REQ-EFG-5'> ZeroOrphanEnsembleChannelTeardownReq {
        doc /* Per-peer coalescing TX channels MUST protect all condvar locks
             * with unwind-protect and close the close-vs-enqueue race via
             * atomic inflight accounting, post-enqueue closed recheck, and
             * immediate TX slab drainage (zero orphaned slabs). */
    }

    requirement def <'REQ-EFG-6'> ExactOnceCoordinatorAndBackboneShutdownReq {
        doc /* Session coordinators and the twelve-engine epistemic execution
             * backbone MUST enforce exact-once atomic shutdown fencing with
             * zero post-close UAF or state mutation. */
    }

    requirement <'REQ-EFG-1'> reqEfg1 : AtomicConservedBurnLeaseReq;
    requirement <'REQ-EFG-2'> reqEfg2 : RewindEpochAndReplayFirewallReq;
    requirement <'REQ-EFG-3'> reqEfg3 : CompactGraftTrafficDominanceReq;
    requirement <'REQ-EFG-4'> reqEfg4 : ExactIntegerSinkTailPagingReq;
    requirement <'REQ-EFG-5'> reqEfg5 : ZeroOrphanEnsembleChannelTeardownReq;
    requirement <'REQ-EFG-6'> reqEfg6 : ExactOnceCoordinatorAndBackboneShutdownReq;

    // =========================================================================
    // Executable Constraint Guards
    // =========================================================================

    calc def BurnLeaseConservedAndFenced {
        in burnSpent : Integer;
        in stepCost : Integer;
        in burnLimit : Integer;
        in revoked : Boolean;
        in frameEpoch : Integer;
        in leaseEpoch : Integer;
        in rewindFloor : Integer;
        in digestSeen : Boolean;
        return admissible : Boolean =
            (not revoked) and
            (stepCost >= 0) and
            (burnSpent >= 0) and
            ((burnSpent + stepCost) <= burnLimit) and
            (frameEpoch == leaseEpoch) and
            (frameEpoch >= rewindFloor) and
            (not digestSeen);
    }

    calc def SinkTailRatioExactCertified {
        in totalPages : Integer;
        in sinkPages : Integer;
        in tailPages : Integer;
        in bridgePages : Integer;
        return certified : Boolean =
            (totalPages > 0) and
            (sinkPages >= 1) and
            ((sinkPages + tailPages + bridgePages) <= totalPages) and
            ((totalPages * 100) >= ((sinkPages + tailPages + bridgePages) * 395));
    }

    calc def ChannelAndCoordinatorTeardownSafe {
        in channelClosed : Boolean;
        in queuedAfterClose : Integer;
        in orphanedSlabs : Integer;
        in coordClosed : Boolean;
        in postCloseUaf : Integer;
        return safe : Boolean =
            (orphanedSlabs == 0) and
            (postCloseUaf == 0) and
            ((not channelClosed) or (queuedAfterClose == 0)) and
            ((not coordClosed) or (postCloseUaf == 0));
    }

    // =========================================================================
    // Architecture Part & Satisfaction Bindings
    // =========================================================================

    part def EpistemicFabricGovernorPart {
        attribute graftWireBytes : Integer = 284;
        attribute backedBackboneEngines : Integer = 12;
        attribute sinkTailRatioScaled : Integer = 395;
    }

    part fabricGovernor : EpistemicFabricGovernorPart;

    satisfy reqEfg1 by fabricGovernor;
    satisfy reqEfg2 by fabricGovernor;
    satisfy reqEfg3 by fabricGovernor;
    satisfy reqEfg4 by fabricGovernor;
    satisfy reqEfg5 by fabricGovernor;
    satisfy reqEfg6 by fabricGovernor;

    // =========================================================================
    // Nominal & Adversarial Witnesses
    // =========================================================================

    part nominalWitness {
        attribute leaseOk : Boolean = BurnLeaseConservedAndFenced(
            burnSpent = 5, stepCost = 3, burnLimit = 40,
            revoked = false, frameEpoch = 2, leaseEpoch = 2,
            rewindFloor = 2, digestSeen = false);
        attribute sinkTailOk : Boolean = SinkTailRatioExactCertified(
            totalPages = 128, sinkPages = 4, tailPages = 24, bridgePages = 4);
        attribute teardownOk : Boolean = ChannelAndCoordinatorTeardownSafe(
            channelClosed = true, queuedAfterClose = 0, orphanedSlabs = 0,
            coordClosed = true, postCloseUaf = 0);
    }

    part adversarialWitness {
        attribute replayRejected : Boolean = not BurnLeaseConservedAndFenced(
            burnSpent = 5, stepCost = 1, burnLimit = 40,
            revoked = false, frameEpoch = 2, leaseEpoch = 2,
            rewindFloor = 2, digestSeen = true);
        attribute staleRewindRejected : Boolean = not BurnLeaseConservedAndFenced(
            burnSpent = 5, stepCost = 1, burnLimit = 40,
            revoked = false, frameEpoch = 1, leaseEpoch = 2,
            rewindFloor = 2, digestSeen = false);
        attribute overdrawRejected : Boolean = not BurnLeaseConservedAndFenced(
            burnSpent = 38, stepCost = 5, burnLimit = 40,
            revoked = false, frameEpoch = 2, leaseEpoch = 2,
            rewindFloor = 2, digestSeen = false);
    }
}
