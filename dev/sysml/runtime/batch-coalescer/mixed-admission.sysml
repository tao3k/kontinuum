// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package MixedAdmission {
    private import ScalarValues::*;
    private import SequenceFunctions::includes;
    private import RegionSelection::*;
    private import RegionAdmission::PairFitsTarget;
    private import RegionAdmission::BranchWork;
    private import FlashRowPacking::*;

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

    calc def TimelySparseLayout {
        doc /* The issued physical order must bind target inputs, hidden, KV, masks and result owners together. A protected singleton may require a different free slot and different stores. Quote the original FIFO, both slots, bounded comparisons and the next GPU booking. */
        in fullBinding : Boolean; in exclusiveSlot : Boolean; in singletonProtected : Boolean;
        in cost : Integer[1..*] ordered nonunique; in lane : Integer[1..*] ordered nonunique;
        in older : Integer; in grant : Integer; in setup : Integer; in lastAcquire : Integer;
        return : Boolean;
        fullBinding and exclusiveSlot and singletonProtected and
            ThreadActorWake::MaskLaneBookingFits(cost,lane,older,grant,setup,lastAcquire)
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
    calc def ProbeDue {
        doc /* Ordinal is frozen at split submission. At most one reserved fence visit per original; earlier callback evidence is durable. The regular release owner still checks FIFO head and acquired outcome. */
        in lastB : Integer; in originalOrdinal : Integer; in roundId : Integer;
        in isHead : Boolean; in hasEvidence : Boolean; return : Boolean;
        lastB >= 1 and (originalOrdinal == 0 or originalOrdinal == 1) and
            isHead and not hasEvidence and roundId == lastB-1+originalOrdinal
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
