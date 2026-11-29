// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ResourceServiceWindow {
    private import ScalarValues::*;
    private import ServicePageReserve::*;
    private import MixedAdmission::ServiceLedger;
    private import MixedAdmission::GiveSoloPrefill;
    private import MixedAdmission::NextSkipped;
    private import Kontinuum::kontinuumEngine;
    private import InferenceRegion::ServicePlanKey;
    private import RegionSelection::RegisteredServiceEvidence;
    private import RegionSelection::CoversServicePlan;
    private import ToolPrefillDecode::CompleteServiceRound;

    item def CostEnvelope {
        doc /* Worst case across partial and final unit shapes and reachable context sizes through the horizon. For sequential service the ordinary bound composes A's prefill and the following B decode at A's output size. queuedMax includes elapsed/residual backlog at a fresh B deadline. */
        attribute mixedPath : Boolean;
        attribute ordinaryTicks : Integer;
        attribute edgeExtra : Integer;
        attribute singletonTicks : Integer;
        attribute queuedMax : Integer;
        attribute deadline : Integer;
        assert constraint { ordinaryTicks >= 0 and edgeExtra >= 0 and singletonTicks >= 0 and queuedMax >= 0 and deadline >= 0 }
    }
    calc def CandidateWindow {
        in item cost : CostEnvelope;
        return : Integer;
        (if cost.queuedMax+cost.ordinaryTicks+cost.edgeExtra <= cost.deadline ? 1 else 2)
            + (if cost.mixedPath ? 0 else 1)
    }
    calc def CertifiedWindow {
        doc /* Zero means this envelope cannot certify a window. Cost and KV limits are enforced for the whole H-round reservation. */
        in item reserve : SuffixReservation;
        in item cost : CostEnvelope;
        in skipLimit : Integer;
        in admissionCurrent : Boolean;
        return : Integer;
        attribute w : Integer = CandidateWindow(cost);
        attribute horizon : Integer = reserve.suffixInputs*(skipLimit+w);
        if admissionCurrent and skipLimit > 0 and reserve.width >= 2 and
            cost.queuedMax+cost.singletonTicks <= cost.deadline and cost.queuedMax+cost.ordinaryTicks <= cost.deadline and
            RequiredPages(reserve,horizon,reserve.otherMax,reserve.cowMax) <= reserve.arenaPages ? w else 0
    }
    action def QuoteResourceRound {
        doc /* Deliberately admits only a unit chunk on the certified path. On a miss run the eligible B singleton. After standalone A, B consumes its earlier reservation before using a fresh deadline. */
        in item reserve : SuffixReservation;
        in item cost : CostEnvelope;
        in item prior : ServiceLedger;
        in skipLimit : Integer;
        in familyAndGrantsLive : Boolean;
        in freshDeadline : Boolean;
        in actualOther : Integer;
        in actualCopies : Integer;
        in queued : Integer;
        in ordinaryBound : Integer;
        attribute bPos : Integer = reserve.bStart+prior.servedB;
        attribute opensPage : Boolean = PagesForInputs(bPos+1,reserve.width) > PagesForInputs(bPos,reserve.width);
        attribute neededTicks : Integer = ordinaryBound + (if opensPage ? cost.edgeExtra else 0);
        attribute canOffer : Boolean = freshDeadline and familyAndGrantsLive and
            RequiredPages(reserve,prior.servedB,actualOther,actualCopies) <= reserve.arenaPages and queued+neededTicks <= cost.deadline;
        action service : CompleteServiceRound;
        bind prior = service.prior;
        bind skipLimit = service.skipLimit;
        assert constraint { actualOther >= 0 and actualCopies >= 0 and queued >= 0 and ordinaryBound >= 0 }
        assert constraint { service.ordinary.grantA == (if cost.mixedPath and canOffer and prior.remainingA > 0 ? 1 else 0)
            and service.safeSoloPair == (not cost.mixedPath and canOffer) }
        out nextFresh : Boolean = if service.accepted ? service.bGrant == 1 else freshDeadline;
    }
    action def CertifiedResourceRound :> QuoteResourceRound {
        doc /* A suffix-local ledger starts at zero B services and epoch zero. Its initial B interval is fresh. Each accepted retirement supplies nextFresh for the next quote. The allocator protects the bounds through the horizon, including the B write reserved at its end. */
        attribute w : Integer = CertifiedWindow(reserve,cost,skipLimit,familyAndGrantsLive);
        assert constraint { w > 0 and prior.epoch < reserve.suffixInputs*(skipLimit+w) and
            prior.servedB <= prior.epoch and prior.remainingA <= reserve.suffixInputs and
            actualOther <= reserve.otherMax and actualCopies <= reserve.cowMax and
            queued <= cost.queuedMax and ordinaryBound <= cost.ordinaryTicks and (prior.epoch != 0 or freshDeadline) }
    }
    action def SuccessiveCertifiedQuotes {
        action currentQuote : CertifiedResourceRound;
        action followingQuote : CertifiedResourceRound;
        bind currentQuote.reserve = followingQuote.reserve;
        bind currentQuote.cost = followingQuote.cost;
        bind currentQuote.skipLimit = followingQuote.skipLimit;
        flow from currentQuote.service.following to followingQuote.prior;
        bind currentQuote.nextFresh = followingQuote.freshDeadline;
        first currentQuote then followingQuote;
    }
    dependency reserveOwner from SuffixReservation to kontinuumEngine::runtimePlane::recurrentState;
    dependency costOwner from CostEnvelope to kontinuumEngine::kernelPlane::substrate;
    dependency attestAtRegistry from CertifiedWindow to kontinuumEngine::compilerPlane::extensionRegistry;
    dependency quoteAtDispatch from QuoteResourceRound to kontinuumEngine::runtimePlane::batchCoalescer;

    item def DenseServiceReservation :> SuffixReservation {
        attribute :>> width = 8; attribute :>> aStart = 12;
        attribute :>> otherMax = 2; attribute :>> cowMax = 1;
    }
    item def ThreeInputReservation :> DenseServiceReservation { attribute :>> suffixInputs = 3; }
    item def Cursor21Reservation :> ThreeInputReservation { attribute :>> bStart = 21; }
    item def UnitServiceCost :> CostEnvelope {
        attribute :>> ordinaryTicks = 8; attribute :>> edgeExtra = 2;
        attribute :>> singletonTicks = 6; attribute :>> queuedMax = 1;
    }
    item def ThreeInputCost :> UnitServiceCost;
    calc def ThreeInputsWithTenPages {
        return : Boolean;
        item reserve : Cursor21Reservation { attribute :>> arenaPages = 10; }
        item mixed : ThreeInputCost { attribute :>> mixedPath = true; attribute :>> deadline = 10; }
        item separate : ThreeInputCost { attribute :>> mixedPath = false; attribute :>> deadline = 10; }
        item tight : ThreeInputCost { attribute :>> mixedPath = true; attribute :>> deadline = 7; }
        RequiredPages(reserve,12,2,1) == 10 and CertifiedWindow(reserve,mixed,2,true) == 2 and
            CertifiedWindow(reserve,separate,2,true) == 3 and CertifiedWindow(reserve,tight,2,true) == 0 and
            CertifiedWindow(reserve,mixed,2,false) == 0
    }

    calc def CursorPeakAtQueue {
        doc /* Size a pending suffix at a fixed queue reading on successful rounds. Both base maps and peak other/copy counts remain protected. B positions only increase, so the last used or owed B position determines the peak. Return -1 for an ineligible input or an exhausted round limit. */
        in item reserve : SuffixReservation;
        in item cost : CostEnvelope;
        in skipLimit : Integer;
        in queued : Integer;
        in remainingA : Integer;
        in skippedA : Integer;
        in writtenB : Integer;
        in fresh : Boolean;
        in roundsLeft : Integer;
        return : Integer;
        attribute pos : Integer = reserve.bStart+writtenB;
        attribute opening : Boolean = PagesForInputs(pos+1,reserve.width) > PagesForInputs(pos,reserve.width);
        attribute timely : Boolean = fresh and queued+cost.ordinaryTicks+
            (if opening ? cost.edgeExtra else 0) <= cost.deadline;
        attribute mixedGrant : Integer = if cost.mixedPath and timely ? 1 else 0;
        attribute solo : Boolean = GiveSoloPrefill(remainingA,skippedA,skipLimit,mixedGrant,not cost.mixedPath and timely);
        attribute grantA : Integer = if solo ? 1 else mixedGrant;
        if roundsLeft <= 0 or remainingA <= 0 or skipLimit <= 0 or queued < 0 or
            queued > cost.queuedMax or queued+cost.singletonTicks > cost.deadline ? -1
        else if grantA == remainingA ? RequiredPages(reserve,writtenB,reserve.otherMax,reserve.cowMax)
        else CursorPeakAtQueue(reserve,cost,skipLimit,queued,remainingA-grantA,
            NextSkipped(remainingA,grantA,skippedA,skipLimit),writtenB+(if solo ? 0 else 1),not solo,roundsLeft-1)
    }

    calc def ThreeInputsFromCursor21 {
        doc /* Exact worked profile. The registry holds the path fixed. Ordinary positions are timely for every allowed queue. Only position 24 distinguishes the two opening quotes before completion. Both quotes choose B there on the sequential path. LeanPoo quantifies over independently varying readings at every round and proves necessity for each capacity. */
        return : Boolean;
        item reserve : Cursor21Reservation { attribute :>> arenaPages = 9; }
        item mixed : ThreeInputCost { attribute :>> mixedPath = true; attribute :>> deadline = 10; }
        item separate : ThreeInputCost { attribute :>> mixedPath = false; attribute :>> deadline = 10; }
        RequiredPages(reserve,0,2,1) == 8 and RequiredPages(reserve,2,2,1) == 8 and
        RequiredPages(reserve,3,2,1) == 9 and RequiredPages(reserve,6,2,1) == 9 and
        CursorPeakAtQueue(reserve,mixed,2,0,3,0,0,true,3) == 8 and
        CursorPeakAtQueue(reserve,mixed,2,1,3,0,0,true,3) == 8 and
        CursorPeakAtQueue(reserve,separate,2,0,3,0,0,true,9) == 9 and
        CursorPeakAtQueue(reserve,separate,2,1,3,0,0,true,9) == 9
    }

    calc def LastSuffixGrant {
        doc /* First possible A grant at candidate. A busy opening consumes one B-only round. After the grant, the next candidate is one position ahead on mixed, two on sequential. The sequence with every opening busy attains the maximum. */
        in inputs : Integer;
        in candidate : Integer;
        in mixedPath : Boolean;
        return : Integer;
        attribute opening : Boolean = PagesForInputs(candidate+1,8) > PagesForInputs(candidate,8);
        attribute latest : Integer = candidate + (if opening ? 1 else 0);
        if inputs <= 0 ? -1 else if inputs == 1 ? latest else
            LastSuffixGrant(inputs-1,latest+(if mixedPath ? 1 else 2),mixedPath)
    }
    calc def LastSuffixB {
        in item reserve : DenseServiceReservation;
        in mixedPath : Boolean;
        return : Integer;
        attribute candidate : Integer = reserve.bStart + (if mixedPath ? 0 else 2);
        LastSuffixGrant(reserve.suffixInputs,candidate,mixedPath)
    }
    calc def MinimumSuffixPages {
        doc /* Exact total slabs for the fixed unit costs and deadline, skip limit two and a fresh start. RequiredPages includes the final A mapping, retained occupancy and B through the last written or promised position. */
        in item reserve : DenseServiceReservation;
        in mixedPath : Boolean;
        return : Integer;
        RequiredPages(reserve,LastSuffixB(reserve,mixedPath)-reserve.bStart,reserve.otherMax,reserve.cowMax)
    }
    calc def WorstSuffixRounds {
        doc /* Stop at A's last retirement. Mixed writes B in that grant. Sequential still owes the B write reserved at that position. */
        in item reserve : DenseServiceReservation;
        in mixedPath : Boolean;
        return : Integer;
        LastSuffixB(reserve,mixedPath)-reserve.bStart+(if mixedPath ? 1 else reserve.suffixInputs)
    }
    calc def BudgetForSelectedPlan {
        doc /* At admission the actor supplies live ring-fenced capacity and the current selected key. A zero budget returns the positive suffix for reselection. A successful result is a service-round bound under the live ownership and retirement contract. */
        in item reserve : DenseServiceReservation;
        in item current : ServicePlanKey;
        in item record : RegisteredServiceEvidence;
        return : Integer;
        if CoversServicePlan(record,current,reserve.aStart+reserve.suffixInputs,LastSuffixB(reserve,current.mixedPath))
            and MinimumSuffixPages(reserve,current.mixedPath) <= reserve.arenaPages ?
            WorstSuffixRounds(reserve,current.mixedPath) else 0
    }
    calc def SelectedPlanEvidenceCases {
        return : Boolean;
        item reserve : DenseServiceReservation {
            attribute :>> suffixInputs = 10; attribute :>> bStart = 22; attribute :>> arenaPages = 12;
        }
        item evidence : RegisteredServiceEvidence {
            attribute :>> executableId = 11; attribute :>> familyId = 12; attribute :>> factsId = 13;
            attribute :>> dispatchId = 14; attribute :>> layoutId = 15; attribute :>> mixedPath = true;
            attribute :>> denseWidthEight = true; attribute :>> unitServiceQualified = true;
            attribute :>> maxALength = 22; attribute :>> maxBPosition = 33;
        }
        item nextTarget : ServicePlanKey {
            attribute :>> executableId = 11; attribute :>> familyId = 12; attribute :>> factsId = 13;
            attribute :>> dispatchId = 16; attribute :>> layoutId = 15; attribute :>> mixedPath = true;
        }
        BudgetForSelectedPlan(reserve,evidence,evidence) == 12 and BudgetForSelectedPlan(reserve,nextTarget,evidence) == 0
        and not CoversServicePlan(evidence,evidence,22,34) and not CoversServicePlan(evidence,evidence,23,33)
    }
    calc def ThreeInputMinimum {
        doc /* Exact capacity for this fixed cost profile, a fresh B deadline and skip limit two. With zero queued ticks the last grant uses B after two mixed writes or reserves B after six sequential writes. Late openings can advance B farther within that same page. CursorReserve.guaranteeAt_iff covers independent readings each round. */
        in item reserve : ThreeInputReservation;
        in mixedPath : Boolean;
        return : Integer;
        MinimumSuffixPages(reserve,mixedPath)
    }
    calc def CheckThreeInputCursor {
        in item reserve : ThreeInputReservation;
        in mixedPages : Integer;
        in sequentialPages : Integer;
        return : Boolean;
        item mixed : ThreeInputCost { attribute :>> mixedPath = true; attribute :>> deadline = 10; }
        item separate : ThreeInputCost { attribute :>> mixedPath = false; attribute :>> deadline = 10; }
        ThreeInputMinimum(reserve,true) == mixedPages and ThreeInputMinimum(reserve,false) == sequentialPages and
        CursorPeakAtQueue(reserve,mixed,2,0,3,0,0,true,4) == mixedPages and
        CursorPeakAtQueue(reserve,mixed,2,1,3,0,0,true,4) == mixedPages and
        CursorPeakAtQueue(reserve,separate,2,0,3,0,0,true,10) == sequentialPages and
        CursorPeakAtQueue(reserve,separate,2,1,3,0,0,true,10) == sequentialPages
    }
    calc def ThreeInputsAllPageOffsets {
        return : Boolean;
        item b16 : ThreeInputReservation { attribute :>> bStart = 16; attribute :>> arenaPages = 8; }
        item b17 : ThreeInputReservation { attribute :>> bStart = 17; attribute :>> arenaPages = 8; }
        item b18 : ThreeInputReservation { attribute :>> bStart = 18; attribute :>> arenaPages = 9; }
        item b19 : ThreeInputReservation { attribute :>> bStart = 19; attribute :>> arenaPages = 9; }
        item b20 : ThreeInputReservation { attribute :>> bStart = 20; attribute :>> arenaPages = 9; }
        item b21 : Cursor21Reservation { attribute :>> arenaPages = 9; }
        item b22 : ThreeInputReservation { attribute :>> bStart = 22; attribute :>> arenaPages = 9; }
        item b23 : ThreeInputReservation { attribute :>> bStart = 23; attribute :>> arenaPages = 9; }
        item mixed : ThreeInputCost { attribute :>> mixedPath = true; attribute :>> deadline = 10; }
        CheckThreeInputCursor(b16,8,8) and CheckThreeInputCursor(b17,8,8) and
        CheckThreeInputCursor(b18,8,9) and CheckThreeInputCursor(b19,8,9) and
        CheckThreeInputCursor(b20,8,9) and CheckThreeInputCursor(b21,8,9) and
        CheckThreeInputCursor(b22,9,9) and CheckThreeInputCursor(b23,9,9) and
        CursorPeakAtQueue(b23,mixed,2,0,3,0,0,true,3) == 9 and
        CursorPeakAtQueue(b23,mixed,2,1,3,0,0,true,3) == -1
    }
    calc def TenInputsAcrossOpenings {
        return : Boolean;
        item reserve : DenseServiceReservation {
            attribute :>> suffixInputs = 10; attribute :>> bStart = 22; attribute :>> arenaPages = 12;
        }
        item mixed : UnitServiceCost { attribute :>> mixedPath = true; attribute :>> deadline = 10; }
        item separate : UnitServiceCost { attribute :>> mixedPath = false; attribute :>> deadline = 10; }
        PagesForInputs(reserve.aStart,8) == 2 and PagesForInputs(reserve.aStart+reserve.suffixInputs,8) == 3 and
        LastSuffixB(reserve,true) == 33 and MinimumSuffixPages(reserve,true) == 11 and WorstSuffixRounds(reserve,true) == 12 and
        LastSuffixB(reserve,false) == 43 and MinimumSuffixPages(reserve,false) == 12 and WorstSuffixRounds(reserve,false) == 31 and
        CursorPeakAtQueue(reserve,mixed,2,0,10,0,0,true,10) == 10 and
        CursorPeakAtQueue(reserve,mixed,2,1,10,0,0,true,11) == -1 and
        CursorPeakAtQueue(reserve,mixed,2,1,10,0,0,true,12) == 11 and
        CursorPeakAtQueue(reserve,separate,2,0,10,0,0,true,30) == 12 and
        CursorPeakAtQueue(reserve,separate,2,1,10,0,0,true,30) == -1 and
        CursorPeakAtQueue(reserve,separate,2,1,10,0,0,true,31) == 12
    }
}
