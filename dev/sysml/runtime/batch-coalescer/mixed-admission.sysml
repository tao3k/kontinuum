// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package MixedAdmission {
    private import ScalarValues::*;
    private import SequenceFunctions::includes;
    private import RegionSelection::*;
    private import RegionAdmission::PairFitsTarget;
    private import RegionAdmission::BranchWork;
    private import FlashRowPacking::*;
    private import CaptureReplay::RawWeightPasses;

    calc def CanSaveWeightPass {
        doc /* The actor admits ready independent rows in one compatible Plan
           VM batch. The service bound covers the full wave through publication.
           Revalidate at submit and retain each row's original commit right. */
        in firstRows : Integer; in secondRows : Integer; in sameCertifiedBinding : Boolean;
        in privateReadyRows : Boolean; in leasesFit : Boolean;
        in extraWait : Integer; in batchCostBound : Integer; in leastSlack : Integer;
        return : Boolean;
        firstRows>0 and secondRows>0 and sameCertifiedBinding and privateReadyRows and leasesFit and
        extraWait>=0 and batchCostBound>=0 and extraWait+batchCostBound<=leastSlack and
        RawWeightPasses(firstRows+secondRows)<RawWeightPasses(firstRows)+RawWeightPasses(secondRows)
    }
    calc def ColdWeightBatchDecisions {
        return : Boolean;
        CanSaveWeightPass(4,4,true,true,true,0,6,6) and
        not CanSaveWeightPass(4,4,true,true,true,1,6,6) and
        not CanSaveWeightPass(4,5,true,true,true,0,6,6) and
        not CanSaveWeightPass(4,4,true,false,true,0,6,6)
    }

    calc def FourRowMoveCredit {
        doc /* The incumbent's next command also contains remainingRows.
           Count the two complete decode schedules under the same row bindings. */
        in remainingRows : Integer; return : Integer;
        RawWeightPasses(4)+RawWeightPasses(4+remainingRows)-RawWeightPasses(8)-RawWeightPasses(remainingRows)
    }
    calc def LastDecodePairTick {
        doc /* Absolute ticks from A ready. Negative means infeasible. slot is the
           shared starting opportunity for either schedule. The quote covers
           staging through publication with a serial handoff on the decode lane. */
        in slot : Integer; in firstLo : Integer; in firstHi : Integer; in secondLo : Integer;
        in joinedHi : Integer; in firstDue : Integer; in secondDue : Integer;
        return : Integer;
        private attribute soloCut : Integer = firstDue-firstHi;
        private attribute joinCut : Integer = (if firstDue<secondDue ? firstDue else secondDue)-joinedHi;
        private attribute dueCut : Integer = if soloCut<joinCut ? soloCut else joinCut;
        private attribute tailCut : Integer = slot+firstLo+secondLo-joinedHi;
        if joinedHi>secondLo and tailCut<dueCut ? tailCut else dueCut
    }
    calc def AdmitLaterFourRows {
        doc /* Batch owner has the first four unsubmitted rows. At this cut
           the incumbent would issue two four-row commands. Both epochs,
           ordinary decode ABI, capacity and the independent ready receipt must
           be current at binding. At expiry the owner issues A on its reserved
           service if B has no eligible receipt. A committed ticket stays sealed. */
        in currentBindings : Boolean; in reservedService : Boolean; in remainingRowsUpper : Integer;
        in tick : Integer; in slot : Integer; in firstLo : Integer; in firstHi : Integer;
        in secondLo : Integer; in joinedHi : Integer; in firstDue : Integer; in secondDue : Integer;
        return : Boolean;
        currentBindings and reservedService and remainingRowsUpper==0 and slot>=0 and tick>=slot and
            firstLo>=0 and firstHi>=firstLo and secondLo>=0 and joinedHi>=0 and
            tick<=LastDecodePairTick(slot,firstLo,firstHi,secondLo,joinedHi,firstDue,secondDue)
    }
    calc def LaterDecodeDecisions {
        return : Boolean;
        FourRowMoveCredit(0)==1 and FourRowMoveCredit(4)==0 and
            LastDecodePairTick(2,4,4,4,6,11,14)==4 and
            AdmitLaterFourRows(true,true,0,4,2,4,4,4,6,11,14) and
            not AdmitLaterFourRows(true,true,0,5,2,4,4,4,6,11,14) and
            not AdmitLaterFourRows(true,true,0,2,2,4,4,4,6,7,14) and
            not AdmitLaterFourRows(false,true,0,4,2,4,4,4,6,11,14) and
            not AdmitLaterFourRows(true,false,0,4,2,4,4,4,6,11,14) and
            not AdmitLaterFourRows(true,true,1,4,2,4,4,4,6,11,14) and
            not AdmitLaterFourRows(true,true,-1,4,2,4,4,4,6,11,14)
    }

    item def FlashServiceQuote {
        doc /* Service slack is measured at the original dispatch turn. costContext binds the full plan, input grants, KV width, other work and queue/reservation snapshot for the quote. All bounds share one clock. fixedTicks includes queue, all other kernels, retirement and actor publication. The slab term covers every staging in the quoted scope, with layers/heads accounted for in the bound or by summation. */
        attribute dispatchId : Integer; attribute readSetId : Integer; attribute shapeRows : Integer; attribute costContext : Integer;
        attribute fixedTicks : Integer; attribute ticksPerStaging : Integer; attribute bounded : Boolean;
    }
    calc def FlashMeetsBudget {
        in item quote : FlashServiceQuote; in item chosen : FlashDispatch; in item frozen : FrozenTileReads;
        in liveCostContext : Integer; in slackTicks : Integer;
        return : Boolean;
        attribute loads : Integer = ReadSetStagings(frozen,chosen.staging);
        quote.bounded and quote.dispatchId == chosen.dispatchId and quote.costContext == liveCostContext and
            quote.shapeRows == chosen.queryRows and quote.readSetId == frozen.readSetId and
            ((chosen.queryRows == 1 and frozen.aPos == -1) or (chosen.queryRows == 2 and frozen.aPos >= 0)) and
            loads >= 0 and quote.fixedTicks >= 0 and quote.ticksPerStaging >= 0 and
            quote.fixedTicks+loads*quote.ticksPerStaging <= slackTicks
    }

    item def MixedBranchOffer :> BranchWork {
        doc /* Identity of the shared model and backend family resolved for this branch. Prefill and decode can have distinct standalone executable IDs. */
        attribute mixedFamilyId : Integer;
    }

    item def DecodeBudget {
        doc /* One admission snapshot. bReady includes stream credit and a pending token. bGrant covers its private KV/output extent. writableA is the contiguous exclusive extent after reserving B, bounded by KV, COW, staging and workspace capacity. timelyChunks contains only shapes whose predicted time through B publication fits its remaining service budget, including queued work. */
        attribute bReady : Boolean;
        attribute bGrant : Boolean;
        attribute requestSlots : Integer;
        attribute inputBudget : Integer;
        attribute writableA : Integer;
        attribute timelyChunks : Integer[0..*];
    }
    calc def ToolReturnLimit {
        doc /* The tool continuation owns one extent receipt for any positive grant. Completing the suffix also needs a bounded destination for its final result. The selected head determines the required bytes. */
        in remaining : Integer; in receiptReserved : Boolean;
        in requiredFinalBytes : Integer; in reservedFinalBytes : Integer;
        return : Integer;
        if remaining <= 0 or not receiptReserved ? 0
        else if requiredFinalBytes > 0 and reservedFinalBytes >= requiredFinalBytes ? remaining
        else remaining-1
    }
    calc def LargestAdmittedChunk {
        in item selection : MixedSelection;
        in familyId : Integer;
        in factsId : Integer;
        in item budget : DecodeBudget;
        in remainingA : Integer;
        in k : Integer;
        return : Integer;
        if k <= 0 or budget.requestSlots < 2 or budget.inputBudget < 2 or budget.writableA < 1
            or not budget.bReady or not budget.bGrant ? 0
        else if k >= budget.inputBudget ? LargestAdmittedChunk(selection,familyId,factsId,budget,remainingA,budget.inputBudget - 1)
        else if k > budget.writableA ? LargestAdmittedChunk(selection,familyId,factsId,budget,remainingA,budget.writableA)
        else if k <= budget.writableA and budget.timelyChunks->includes(k) and
            PairFitsTarget(budget.requestSlots,budget.inputBudget,1,k,true) and
            MixedShapeAdmitted(selection,familyId,factsId,k,remainingA) ? k
        else LargestAdmittedChunk(selection,familyId,factsId,budget,remainingA,k-1)
    }
    calc def TwoRetirementsFit {
        doc /* One original head can be released per cycle. The service clock supplies lastB from the token and flush deadlines. Each readable tick bounds the terminal status and, on success, the acquired original result. */
        in start : Integer; in lastB : Integer; in aReadable : Integer; in bReadable : Integer;
        in fencePhase : Integer; in cycle : Integer; return : Boolean;
        start >= 0 and lastB >= start+1 and cycle > 0 and fencePhase >= 0 and fencePhase < cycle and
            aReadable >= 0 and aReadable <= (lastB-1)*cycle+fencePhase and
            bReadable >= 0 and bReadable <= lastB*cycle+fencePhase
    }
    enum def Dispatch { enum mixed; enum decodeOnly; enum waitForBResources; enum reconsiderWithoutB; }
    calc def RouteDispatch {
        in item budget : DecodeBudget;
        in k : Integer;
        in singletonEligible : Boolean;
        return : Dispatch;
        if not budget.bReady ? Dispatch::reconsiderWithoutB
        else if not budget.bGrant or budget.requestSlots < 1 or budget.inputBudget < 1 ? Dispatch::waitForBResources
        else if k > 0 ? Dispatch::mixed
        else if singletonEligible ? Dispatch::decodeOnly else Dispatch::waitForBResources
    }
    item def ServiceLedger {
        doc /* One ready tool suffix and one continuing decode stream. Count only successfully retired service rounds on this lane. Stream and prefill receipts retain their own delivery order. */
        attribute epoch : Integer;
        attribute remainingA : Integer;
        attribute skippedA : Integer;
        attribute servedB : Integer;
        assert constraint { epoch >= 0 and remainingA >= 0 and skippedA >= 0 and servedB >= 0 }
    }
    calc def GiveSoloPrefill {
        in remainingA : Integer;
        in skippedA : Integer;
        in skipLimit : Integer;
        in mixedInputs : Integer;
        in safeSoloPair : Boolean;
        return : Boolean;
        remainingA > 0 and skipLimit > 0 and skippedA >= skipLimit and mixedInputs == 0 and safeSoloPair
    }
    calc def NextSkipped {
        in remainingA : Integer;
        in aGrant : Integer;
        in skippedA : Integer;
        in skipLimit : Integer;
        return : Integer;
        if remainingA == 0 or aGrant > 0 ? 0
        else if skippedA < skipLimit ? skippedA + 1 else skipLimit
    }
}
