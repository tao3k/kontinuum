// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package LineageAttentionPilot {
    private import ScalarValues::*;
    private import ExecutionLineage::*;
    private import SharedAttentionRules::*;
    private import ThreadActorWake::*;
    private import ClauseResumption::CanAdoptAfterResume;
    private import RegionAdmission::WaveFitsDeadline;
    private import RegionAdmission::SameStructuredRow;
    private import RegionAdmission::StructuredRowKey;
    private import MetalRetirement::SameMetalSubmission;
    private import Kontinuum::kontinuumEngine;

    enum def Execution { enum dormant; enum reuse; enum grouped; enum ordinary; }
    calc def AllRowPrefixBoundary {
        return : Boolean;
        item a : FullBlockView { attribute :>> domainId = 8; attribute :>> viewId = 0; attribute :>> generation = 3; attribute :>> extent = 258; }
        item b : FullBlockView { attribute :>> domainId = 8; attribute :>> viewId = 1; attribute :>> generation = 3; attribute :>> extent = 258; }
        item c : FullBlockView { attribute :>> domainId = 8; attribute :>> viewId = 2; attribute :>> generation = 3; attribute :>> extent = 258; }
        item d : FullBlockView { attribute :>> domainId = 8; attribute :>> viewId = 3; attribute :>> generation = 3; attribute :>> extent = 258; }
        item newer : FullBlockView { attribute :>> domainId = 8; attribute :>> viewId = 1; attribute :>> generation = 4; attribute :>> extent = 258; }
        item aa : AnchorComparison { item :>> anchor = a; item :>> member = a; attribute :>> depth = 258; }
        item ab : AnchorComparison { item :>> anchor = a; item :>> member = b; attribute :>> depth = 256; }
        item ac : AnchorComparison { item :>> anchor = a; item :>> member = c; attribute :>> depth = 256; }
        item ad : AnchorComparison { item :>> anchor = a; item :>> member = d; attribute :>> depth = 257; }
        item nextA : FullBlockView { attribute :>> domainId = 8; attribute :>> viewId = 0; attribute :>> generation = 4; attribute :>> extent = 259; }
        item ea : ParkedPrefix::BlockPrefixEdit { item :>> parent = a; item :>> child = nextA; attribute :>> kept = 258; }
        item eb : ParkedPrefix::BlockPrefixEdit { item :>> parent = b; item :>> child = newer; attribute :>> kept = 257; }
        item ebAtCut : ParkedPrefix::BlockPrefixEdit { item :>> parent = b; item :>> child = newer; attribute :>> kept = 256; }
        attribute cut : Integer = CertifiedGroupFloor(a,(b,a,d,c),(aa,ad,ac,ab));
        cut == 256 and CertifiedGroupFloor(a,(a,b,c,d),(aa,ad)) == -1 and
        CertifiedGroupFloor(a,(a,newer,c,d),(aa,ab,ac,ad)) == -1 and
        CertifiedGroupFloor(a,(b,c),(ac,ab)) == 256 and
        ParkedPrefix::CanRenewComparison(ab,ea,eb) and not ParkedPrefix::CanRenewComparison(ab,ea,ebAtCut) and
        FlashRowPacking::FirstDynamicBlock(0,cut) == 256 and
        FlashRowPacking::FirstDynamicBlock(7,cut) == 263 and
        FlashRowPacking::FirstDynamicBlock(4,4) == 4 and FlashRowPacking::FirstDynamicBlock(0,4) == 8
    }
    calc def ReadyFamilyPacking {
        doc /* One command, two eight-row groups. Both candidates preserve original row destinations. Every row has one private slab and both groups stage the common root. Reordering needs the usual schedule, row, address and deadline checks. */
        return : Boolean;
        attribute sequential : Integer = 18+FamilyStageLoads(6,6,8)+FamilyStageLoads(5,2,32)+FamilyStageLoads(3,0,8)+FamilyStageLoads(2,0,8);
        attribute packed : Integer = 18+FamilyStageLoads(6,6,8)+FamilyStageLoads(5,0,32)+FamilyStageLoads(3,0,8)+FamilyStageLoads(2,2,8);
        attribute fourPure : Integer = 4+16+8+32+8+8;
        sequential == 106 and packed == 74 and fourPure == 76 and
            sequential+6 == 112 and packed+6 == 80 and
            FamilyStageLoads(6,3,1) == 2 and FamilyStageLoads(2,3,8) == -1
    }
    calc def ChooseExecution {
        in consumers : Integer; in currentPureHit : Boolean; in admittedTile : Boolean;
        in readyRows : Integer; in meetsDeadline : Boolean; in positiveNetBenefit : Boolean;
        return : Execution;
        if consumers <= 0 ? Execution::dormant else if currentPureHit ? Execution::reuse
        else if admittedTile and readyRows >= 2 and meetsDeadline and positiveNetBenefit ? Execution::grouped
        else Execution::ordinary
    }
    action def BindSharedWave {
        in item a : AttentionUse; in item b : AttentionUse; in sealedAndPinned : Boolean;
        in scheduleQualified : Boolean; in complete : Boolean; in rowEffectsCompatible : Boolean;
        out shareLoads : Boolean = ShareTile(SamePrefixRead(a.span,b.span),sealedAndPinned,
            scheduleQualified,complete,rowEffectsCompatible and a.pure and b.pure and a.numericId == b.numericId);
        out sameValue : Boolean = ReuseAttentionValue(a,b,complete);
    }
    dependency publishedInputs from SamePrefixRead to kontinuumEngine::compilerPlane::graphIr;
    dependency checkedRule from ShareTile to kontinuumEngine::compilerPlane::ascentScheduler;
    dependency readyRows from ChooseExecution to kontinuumEngine::runtimePlane::batchCoalescer;
    dependency qualifiedSchedule from BindSharedWave to kontinuumEngine::kernelPlane::tilePipeline;

    action def ReceiveWaveRow {
        in item issued : StructuredRowKey; in item waiting : StructuredRowKey;
        in actorId : Integer; in owner : Integer; in receiptPublished : Boolean;
        in promptMatches : Boolean; in live : Boolean; in cancelled : Boolean;
        in q : Integer; in slot : Integer; in epoch : Integer; in ordinal : Integer;
        in savedQueue : Integer; in savedSlot : Integer; in savedEpoch : Integer; in savedOrdinal : Integer;
        in wonOneShot : Boolean; in enteredTarget : Boolean; in stillCurrent : Boolean;
        out claim : Boolean = MayClaimActorWait(actorId,owner,receiptPublished,promptMatches and
            SameStructuredRow(issued,waiting) and ordinal == savedOrdinal and
            SameMetalSubmission(q,slot,epoch,savedQueue,savedSlot,savedEpoch),live,cancelled);
        out adopt : Boolean = CanAdoptAfterResume(claim,wonOneShot,enteredTarget,stillCurrent);
    }
    calc def ActorWaveDecisions {
        return : Boolean;
        RouteGambitFiber(true,2,2) == FiberQueue::localLifo and
        RouteGambitFiber(false,2,2) == FiberQueue::homeGlobal and RouteGambitFiber(true,3,2) == FiberQueue::homeGlobal and
        MayClaimActorWait(22,22,true,true,true,false) and not MayClaimActorWait(33,22,true,true,true,false) and
        not MayClaimActorWait(22,22,true,false,true,false) and not MayClaimActorWait(22,22,true,true,true,true) and
        not CanAdoptAfterResume(true,true,false,true) and CanAdoptAfterResume(true,true,true,true) and
        ChooseExecution(8,false,true,8,WaveFitsDeadline(5,1,3,5,9,2,5,2,15),true) == Execution::grouped and
        ChooseExecution(8,false,true,8,WaveFitsDeadline(6,1,3,5,9,2,5,2,15),true) == Execution::ordinary and
        WaveFitsDeadline(7,1,3,5,9,1,4,2,15) and not WaveFitsDeadline(0,1,3,5,14,1,4,2,15)
    }
    calc def LaterTime {
        in a : Integer; in b : Integer; return : Integer;
        if a >= b ? a else b
    }
    calc def RetiredByTurn {
        doc /* On this two-slot queue the fence gate scans both durable, full-ticket callback cells. The retirement gate can consume just one authenticated FIFO head in a turn. */
        in authenticCallback : Integer; in priorRetired : Integer; return : Integer;
        NextServiceTurn(LaterTime(NextServiceTurn(authenticCallback,4,8)+1,priorRetired),5,8)+1
    }
    calc def RetirementLimit {
        doc /* An admission-time bound when the future control calendar is unknown. Fence and retire each need up to nine turn gaps through publication. */
        in callbackLimit : Integer; in previousHead : Integer; in gap : Integer; return : Integer;
        LaterTime(callbackLimit+9*gap,previousHead)+9*gap
    }
    calc def SealBudgetFits {
        in wake : Integer; in reusableSlot : Integer; in deviceFree : Integer; in olderRetired : Integer;
        in gap : Integer; in pack : Integer; in gpu : Integer; in notice : Integer;
        in workerCredit : Integer; in checkCost : Integer; in deadline : Integer; return : Boolean;
        gap > 0 and notice >= 0 and workerCredit >= 0 and checkCost >= 0 and
          WaveFitsDeadline(wake,8*gap,reusableSlot,deviceFree,olderRetired,pack,gpu,
            notice+workerCredit+checkCost+53*gap,deadline)
    }
    calc def SealedBTurn {
        doc /* Inclusive sampling on the uniform unit clock. The check needs its own worker grant; only B's logical owner applies its published verdict. This is B's second token with a reserved outbox credit. */
        in wake : Integer; in reusableSlot : Integer; in deviceFree : Integer; in olderRetired : Integer;
        in pack : Integer; in gpu : Integer; in notice : Integer; in workerCredit : Integer; in checkCost : Integer;
        return : Integer;
        attribute submitStart : Integer = NextServiceTurn(LaterTime(wake,reusableSlot),3,8);
        attribute gpuEnd : Integer = LaterTime(submitStart+pack,deviceFree)+gpu;
        attribute retired : Integer = RetiredByTurn(gpuEnd+notice,olderRetired);
        attribute checking : Integer = NextServiceTurn(retired+workerCredit,0,8)+1;
        attribute checked : Integer = NextServiceTurn(checking+checkCost,1,8)+1;
        NextServiceTurn(checked,14,16)+1
    }
    private calc def QueueWindow {
        in lo : Integer; in hi : Integer; in wake : Integer; in due : Integer;
        return : RegionAdmission::IntervalVerdict;
        attribute eagerLo : Integer = SealedBTurn(0,0,lo,0,1,4,1,0,2);
        attribute eagerHi : Integer = SealedBTurn(0,0,hi,0,1,4,1,0,2);
        attribute heldLo : Integer = LaterTime(SealedBTurn(wake,0,lo,0,1,4,1,0,2),SealedBTurn(wake,0,lo,0,2,5,1,0,2));
        attribute heldHi : Integer = LaterTime(SealedBTurn(wake,0,hi,0,1,4,1,0,2),SealedBTurn(wake,0,hi,0,2,5,1,0,2));
        RegionAdmission::ClassifyCohortWindow(eagerLo,eagerHi,heldLo,heldHi,due)
    }
    calc def CohortWindowBoundary {
        return : Boolean;
        item a : FullBlockView { attribute :>> domainId = 8; attribute :>> viewId = 0; attribute :>> generation = 3; attribute :>> extent = 514; }
        item b : FullBlockView { attribute :>> domainId = 8; attribute :>> viewId = 1; attribute :>> generation = 3; attribute :>> extent = 514; }
        item aa : AnchorComparison { item :>> anchor = a; item :>> member = a; attribute :>> depth = 514; }
        item ab : AnchorComparison { item :>> anchor = a; item :>> member = b; attribute :>> depth = 512; }
        attribute shared : Boolean = CertifiedGroupFloor(a,(b,a),(aa,ab)) == 512;
        attribute window : Boolean = QueueWindow(8,15,11,47) == RegionAdmission::IntervalVerdict::admit;
        attribute freeForNext : Boolean = RegionAdmission::KeepsDeviceBooking(LaterTime(11+1,15)+4,LaterTime(11+2,15)+5,20);
        QueueWindow(3,3,3,47) == RegionAdmission::IntervalVerdict::admit and
        QueueWindow(15,15,3,47) == RegionAdmission::IntervalVerdict::admit and
        QueueWindow(3,15,3,47) == RegionAdmission::IntervalVerdict::subdivide and
        QueueWindow(7,7,3,47) == RegionAdmission::IntervalVerdict::decline and
        SealedBTurn(0,0,7,0,1,4,1,0,2) == 31 and SealedBTurn(3,0,7,0,2,5,1,0,2) == 47 and
        QueueWindow(8,22,19,47) == RegionAdmission::IntervalVerdict::admit and
        QueueWindow(8,22,20,47) == RegionAdmission::IntervalVerdict::decline and
        QueueWindow(8,22,19,46) == RegionAdmission::IntervalVerdict::decline and
        QueueWindow(8,15,19,47) == RegionAdmission::IntervalVerdict::admit and
        not RegionAdmission::KeepsDeviceBooking(LaterTime(19+1,15)+4,LaterTime(19+2,15)+5,20) and
        freeForNext and
        ChooseExecution(2,false,shared,2,window and freeForNext,true) == Execution::grouped and
        ChooseExecution(2,false,shared,1,window and freeForNext,true) == Execution::ordinary
    }
    calc def CohortPlanningBoundary {
        return : Boolean;
        item a : ProgramBranchOwner::ProgramWait { attribute :>> branchId = 0; attribute :>> incarnation = 1; attribute :>> programId = 3; attribute :>> generation = 1; attribute :>> cutId = 2; attribute :>> waitId = 7; }
        item b : ProgramBranchOwner::ProgramWait { attribute :>> branchId = 1; attribute :>> incarnation = 1; attribute :>> programId = 3; attribute :>> generation = 1; attribute :>> cutId = 2; attribute :>> waitId = 7; }
        item wanted : RegionAdmission::CohortReceiptKey { item :>> lead = b; item :>> peer = a; attribute :>> scopeId = 1; attribute :>> timingOffer = 8; attribute :>> directory = 51; }
        item old : RegionAdmission::CohortReceiptKey { item :>> lead = b; item :>> peer = a; attribute :>> scopeId = 1; attribute :>> timingOffer = 7; attribute :>> directory = 51; }
        attribute single : Integer = RegionAdmission::LatestCohortRoute(47,15,20,1,4,1,0,2);
        attribute pair : Integer = RegionAdmission::LatestCohortRoute(47,15,20,2,5,1,0,2);
        attribute room : Boolean = CanInspectCohortReceipt(11,3,1,3,2,4);
        attribute audit : Boolean = QueueWindow(8,15,0,47) == RegionAdmission::IntervalVerdict::admit;
        single == 11 and pair == 11 and room and not CanInspectCohortReceipt(10,3,1,3,2,4) and
        GrantStructuredWorkers(4+2,1,true) and not GrantStructuredWorkers(7,1,true) and
        RegionAdmission::MayHoldCohort(audit,wanted,wanted,room,CanSpendOwnerTurn(true,8,8,true),3,single,pair) and
        not RegionAdmission::MayHoldCohort(audit,wanted,wanted,room,CanSpendOwnerTurn(true,8,9,true),3,single,pair) and
        not RegionAdmission::MayHoldCohort(false,wanted,wanted,room,true,3,single,pair) and
        not RegionAdmission::MayHoldCohort(audit,old,wanted,room,true,3,single,pair) and
        not RegionAdmission::MayHoldCohort(audit,wanted,wanted,room,false,3,single,pair) and
        not RegionAdmission::MayHoldCohort(audit,wanted,wanted,room,true,19,single,pair) and
        not JoinedPreviousCrew(3,3,true,false,true) and JoinedPreviousCrew(3,3,true,true,true) and
        SealedBTurn(3,0,3,0,1,4,1,0,2) == 31 and SealedBTurn(11,0,3,0,1,4,1,0,2) == 47
    }
    calc def QueueEvidenceBoundary {
        return : Boolean;
        item firstKey : MetalRetirement::MetalSubmissionKey { attribute :>> queueInstance = 12; attribute :>> slotId = 0; attribute :>> submitEpoch = 4; }
        item secondKey : MetalRetirement::MetalSubmissionKey { attribute :>> queueInstance = 11; attribute :>> slotId = 0; attribute :>> submitEpoch = 4; }
        item x : MetalRetirement::QueuePredecessor { attribute :>> physicalQueue = 10; attribute :>> position = 40; item :>> original = firstKey; attribute :>> commitLo = 0; attribute :>> commitHi = 0; attribute :>> elapsedLo = 4; attribute :>> elapsedHi = 7; }
        item y : MetalRetirement::QueuePredecessor { attribute :>> physicalQueue = 10; attribute :>> position = 41; item :>> original = secondKey; attribute :>> commitLo = 2; attribute :>> commitHi = 2; attribute :>> elapsedLo = 4; attribute :>> elapsedHi = 8; }
        attribute lo : Integer = MetalRetirement::AdvanceDeviceEndpoint(MetalRetirement::AdvanceDeviceEndpoint(0,x.commitLo,x.elapsedLo),y.commitLo,y.elapsedLo);
        attribute hi : Integer = MetalRetirement::AdvanceDeviceEndpoint(MetalRetirement::AdvanceDeviceEndpoint(0,x.commitHi,x.elapsedHi),y.commitHi,y.elapsedHi);
        MetalRetirement::PriceablePredecessor(x,x,3,true) and MetalRetirement::PriceablePredecessor(y,y,3,true) and
        not MetalRetirement::PriceablePredecessor(x,y,3,true) and not MetalRetirement::PriceablePredecessor(y,y,1,true) and
        not MetalRetirement::PriceablePredecessor(y,y,3,false) and
        lo == 8 and hi == 15 and QueueWindow(lo,hi,11,47) == RegionAdmission::IntervalVerdict::admit and
        QueueWindow(7,7,11,47) == RegionAdmission::IntervalVerdict::decline and
        RegionAdmission::KeepsDeviceBooking(LaterTime(11+1,hi)+4,LaterTime(11+2,hi)+5,20) and
        CanSpendOwnerTurn(true,8,8,true) and not CanSpendOwnerTurn(true,8,9,true) and
        not CanSpendOwnerTurn(false,8,8,true) and not CanSpendOwnerTurn(true,8,8,false)
    }
    calc def ReservedControlAndFIFO {
        return : Boolean;
        attribute firstRelease : Integer = RetiredByTurn(4+5,0);
        attribute secondRelease : Integer = RetiredByTurn(6,firstRelease);
        attribute gap : Integer = ControlTurnBudget(0,1,1,0);
        attribute slotBound : Integer = RetirementLimit(9,0,gap);
        attribute priorBound : Integer = RetirementLimit(6,slotBound,gap);
        not VisitRowOwner(6,1) and VisitRowOwner(14,1) and VisitRowOwner(22,0) and
        RetiredByTurn(3+9,0) == 14 and SealedBTurn(0,0,3,14,1,2,1,0,2) == 47 and
        firstRelease == 14 and secondRelease == 22 and NextServiceTurn(firstRelease,3,8) == 19 and
        SealedBTurn(0,firstRelease,6,secondRelease,1,2,1,0,2) == 47 and
        not WaveFitsDeadline(0,8,14,0,0,1,2,0,17) and slotBound == 27 and priorBound == 36 and
        SealBudgetFits(0,slotBound,6,priorBound,gap,1,2,1,0,2,94) and
        not SealBudgetFits(0,slotBound,6,priorBound,gap,1,2,1,0,2,93)
        and NextServiceTurn(47,15,16) == 47 and NextServiceTurn(48,15,16) == 63
    }

    calc def LineageDecisions {
        return : Boolean;
        item a : AttentionUse {
            item :>> span {
                attribute :>> domainId = 1; attribute :>> planId = 7; attribute :>> arenaId = 2;
                attribute :>> sliceVersion = 32; attribute :>> firstBlock = 0; attribute :>> fullBlocks = 256;
                attribute :>> layerId = 1; attribute :>> kvHead = 0;
            }
            attribute :>> pure = true; attribute :>> numericId = 2; attribute :>> inputRevision = 7;
            attribute :>> familyId = 1; attribute :>> waitId = 3;
        }
        item b : AttentionUse {
            item :>> span = a.span;
            attribute :>> pure = true; attribute :>> numericId = 2; attribute :>> inputRevision = 8;
            attribute :>> familyId = 1; attribute :>> waitId = 4;
        }
        ShareTile(SamePrefixRead(a.span,b.span),true,true,true,true) and
        not ReuseAttentionValue(a,b,true) and ReuseAttentionValue(a,a,true) and
        not ReuseAttentionValue(a,a,false) and not ShareTile(true,true,false,true,true) and
        ChooseExecution(0,true,true,2,true,true) == Execution::dormant and
        ChooseExecution(1,true,true,1,true,true) == Execution::reuse and
        ChooseExecution(2,false,true,2,true,true) == Execution::grouped and
        ChooseExecution(2,false,true,2,false,true) == Execution::ordinary and
        ChooseExecution(2,false,true,2,true,false) == Execution::ordinary
    }
}
