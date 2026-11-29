// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ThreadActorWake {
    private import ScalarValues::*;
    private import BranchIdentity::*;

    action def RouteFiberWake {
        doc /* Carry the branch instance through a notification. A Gerbil Completion, an actor envelope and an explicitly fiber-backed wait have different delivery paths. This action preserves identity; the target still needs an owner turn. */
        in item target : BranchInstanceKey;
        out item runnable : BranchInstanceKey;
        bind target = runnable;
    }
    enum def FiberQueue { enum localLifo; enum homeGlobal; }
    calc def RouteGambitFiber {
        doc /* The parked fiber-k supplies its immutable home scheduler on both routes. External callbacks have no local carrier. */
        in hasCarrier : Boolean; in carrierScheduler : Integer; in homeScheduler : Integer;
        return : FiberQueue;
        if hasCarrier and carrierScheduler == homeScheduler ? FiberQueue::localLifo else FiberQueue::homeGlobal
    }
    calc def MayClaimActorWait {
        doc /* Direct delivery requires a published payload on the issued reply cell. Mailbox delivery requires a selected protocol and request sequence. The branch actor checks its current wait and the row receipt on either route. */
        in caller : Integer; in owner : Integer; in authenticDelivery : Boolean;
        in currentWaitAndRow : Boolean; in permitLive : Boolean; in cancelled : Boolean;
        return : Boolean;
        caller == owner and authenticDelivery and currentWaitAndRow and permitLive and not cancelled
    }
    calc def GrantStructuredWorkers {
        doc /* Eight runnable host permits for this batch. One control permit services completions, row adoption and fair submission. Count a last-shard worker through return from its notification call, including a pending sequence publication or waiter signal. Parked IO and GPU waits return their host permits. */
        in active : Integer; in requested : Integer; in exclusiveStorage : Boolean;
        return : Boolean;
        exclusiveStorage and active >= 0 and requested > 0 and active + requested <= 7
    }
    item def SyntaxSubscription {
        doc /* An independently owned producer occupies (slot, epoch). Every attach allocates a new serial even if the same program wait reattaches to that producer. */
        attribute slot : Integer; attribute epoch : Integer; attribute serial : Integer;
    }
    calc def OwnsSyntaxSubscription {
        in item reply : SyntaxSubscription; in item pending : SyntaxSubscription; in currentRowWait : Boolean;
        return : Boolean;
        currentRowWait and reply.slot == pending.slot and reply.epoch == pending.epoch and reply.serial == pending.serial
    }
    calc def RecycleSyntaxSlot {
        in subscribers : Integer; in originalScopeExited : Boolean; return : Boolean;
        subscribers == 0 and originalScopeExited
    }
    calc def GrantMaskCrew {
        doc /* The row-owned caller participates as worker zero and joins its helpers. Reserve the requested width through physical exit. Control scans and FIFO retirement have an independent owner. */
        in active : Integer; in width : Integer; in ranges : Integer; in isolated : Boolean; in independentControl : Boolean;
        return : Boolean;
        width <= ranges and independentControl and GrantStructuredWorkers(active,width,isolated)
    }
    calc def JoinedPreviousCrew {
        doc /* The held original nursery scope owns the reservation until physical exit of its last participant and acknowledgement of its join. A receipt stays latched across owner and writer turns. */
        in originalScope : Integer; in reportedScope : Integer; in sameOriginalRow : Boolean;
        in allExited : Boolean; in joinAcknowledged : Boolean; return : Boolean;
        originalScope == reportedScope and sameOriginalRow and allExited and joinAcknowledged
    }
    item def MaskCrewCost {
        doc /* Bounds for this width. Each of three ordered, single-range claims covers its traversal, stores, release and opportunity to claim again while work remains. The elected final notifier can exit later. */
        attribute width : Integer; attribute dispatchDelay : Integer;
        attribute firstRange : Integer; attribute secondRange : Integer; attribute thirdRange : Integer;
    }
    calc def ThreeRangeTime {
        in item cost : MaskCrewCost; return : Integer;
        attribute a : Integer = cost.firstRange; attribute b : Integer = cost.secondRange; attribute c : Integer = cost.thirdRange;
        attribute firstDone : Integer = if a <= b ? a else b;
        attribute lastPair : Integer = if a >= b ? a else b;
        if cost.dispatchDelay < 0 or a < 0 or b < 0 or c < 0 ? -1
        else if cost.width == 1 ? cost.dispatchDelay+a+b+c
        else if cost.width == 2 ? cost.dispatchDelay+(if lastPair >= firstDone+c ? lastPair else firstDone+c)
        else if cost.width == 3 ? cost.dispatchDelay+(if lastPair >= c ? lastPair else c) else -1
    }
    calc def CanDropTokenizerScope {
        doc /* One retain covers a row's mask nursery and its selected-token reviewer. Cancellation ends publication authority. A detached child keeps its permit and byte borrow until its matching completion. */
        in ownerFinished : Boolean; in pendingShards : Integer; in reviewerBorrowing : Boolean;
        return : Boolean;
        ownerFinished and pendingShards == 0 and not reviewerBorrowing
    }
    item def MaskCellLease {
        doc /* Stable storage shared by one issued row's disjoint shard slices and its completion word. Reallocation at the same address increments the epoch after all borrowers retire. */
        attribute addressId : Integer; attribute epoch : Integer;
    }
    calc def SameMaskCell {
        in item issued : MaskCellLease; in item current : MaskCellLease; return : Boolean;
        issued.addressId == current.addressId and issued.epoch == current.epoch
    }
    calc def MayRecycleMaskCell {
        doc /* Detach cancels adoption. Hold the original word and slices until the last writer's RMW, every host reader and every original device ticket have retired. */
        in detached : Boolean; in outstandingWriters : Integer; in hostReaders : Integer; in deviceTickets : Integer;
        return : Boolean;
        detached and outstandingWriters == 0 and hostReaders == 0 and deviceTickets == 0
    }
    calc def CollectStoredResult {
        doc /* A consumed hint and the independent reserved scan turn each initiate an acquire read of both admitted row cells. Run the timed scan without waiting on channel receive or producer progress. The caller checks the current binding before using the complete result. */
        in hintTaken : Boolean; in controlTurn : Integer; in reservedScanTurn : Integer; in durableRowComplete : Boolean;
        return : Boolean;
        (hintTaken or (controlTurn == reservedScanTurn and VisitStructuredGate(controlTurn,2,true))) and durableRowComplete
    }
    calc def CanReadHint {
        doc /* Open, compiled Gerbil capacity-one ring with decoded head position. A successful producer tail CAS precedes the sequence publication seen here. */
        in head : Integer; in slotSeq : Integer; return : Boolean;
        head >= 0 and slotSeq == 2*head+1
    }
    calc def HintOfferFull {
        in tail : Integer; in slotSeq : Integer; return : Boolean;
        tail >= 0 and slotSeq >= 0 and slotSeq < 2*tail
    }
    calc def VisitStructuredGate {
        doc /* A sufficient scheduler for the isolated batch cycles through worker admission, worker return, mask collection, submission, fence, retirement, owner verdict and IO. Readiness persists until service. Each visit is nonblocking. */
        in controlTurn : Integer; in gateIndex : Integer; in latchedReady : Boolean;
        return : Boolean;
        controlTurn >= 0 and gateIndex >= 0 and gateIndex < 8 and controlTurn % 8 == gateIndex and latchedReady
    }
    calc def VisitStreamWriter {
        doc /* For this two-stream batch the control actor alternates the two connections on its IO turn. A blocked writer yields without taking the other connection's turn. */
        in controlTurn : Integer; in row : Integer;
        return : Boolean;
        VisitStructuredGate(controlTurn,7,true) and
            ((row == 0 and controlTurn % 16 == 7) or (row == 1 and controlTurn % 16 == 15))
    }
    calc def NextServiceTurn {
        doc /* First inclusive control turn on a persistent ready cell. Inputs are nonnegative turn indices on the uniform calendar used by the executable witness. A completed turn publishes by the next boundary. */
        in readyTurn : Integer; in gateIndex : Integer; in rotation : Integer;
        return : Integer;
        readyTurn + (gateIndex + rotation - readyTurn % rotation) % rotation
    }
    calc def ControlTurnBudget {
        doc /* Nonnegative certified bounds. Include carrier dispatch and GC delay, bounded inspection of admitted work, and remaining inline work until yield. */
        in dispatchTime : Integer; in maxInspections : Integer; in perInspection : Integer; in body : Integer;
        return : Integer;
        dispatchTime + maxInspections*perInspection + body
    }
    calc def VisitRowOwner {
        doc /* One verdict owner can use the control permit at gate six. Alternate the two actors even when the other row stays ready. The grant covers actual owner execution. */
        in controlTurn : Integer; in row : Integer;
        return : Boolean;
        VisitStructuredGate(controlTurn,6,true) and
            ((row == 0 and controlTurn % 16 == 6) or (row == 1 and controlTurn % 16 == 14))
    }
    calc def NurseryRefillAllowed {
        doc /* Phase C49 Theorem 1 (NurseryCasCloseContinuableFinallyAndParkerSeqRefinement): non-zero refill CAS succeeds iff active > 0. Once active == 0 (teardown complete), refill is strictly absorbing and spawns zero orphans. */
        in active : Integer; in delta : Integer;
        return : Boolean;
        active > 0 and delta > 0
    }
    calc def ActorNurseryCancelZeroOrphans {
        doc /* Unified N:M ActorNursery teardown: cancellation drains every sibling in ActorNursery-tgroup (survivingThreads == 0), reclaims off-heap COW slabs (liveSlabsAfter == 0), and keeps in-flight device pins intact until fence retirement (GambitActorHandoff.suspend_or_unwind_with_kernel_in_flight). */
        in cancelled : Boolean; in survivingThreads : Integer; in liveSlabsAfter : Integer; in devicePinsPreserved : Boolean;
        return : Boolean;
        cancelled and survivingThreads == 0 and liveSlabsAfter == 0 and devicePinsPreserved
    }
    calc def DirectReplyCompletionSafe {
        doc /* Zero-hop DirectReplyPeer actor-call / actor-call-async ABA late-reply safety: a reply settles the caller's Completion iff protocol and seqno match and the Completion has not been abandoned via completion-try-abandon!, while SRFI-226 actor-context marks survive cross-processor suspension. */
        in protocolMatch : Boolean; in seqnoMatch : Boolean; in abandoned : Boolean; in actorContextPreserved : Boolean;
        return : Boolean;
        protocolMatch and seqnoMatch and not abandoned and actorContextPreserved
    }
}
