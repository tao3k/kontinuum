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

    calc def NestedCowClose {
        doc /* The parent row may already be installed while its END(1) overtakes the child's
           registration. After the transfer, 31 inherits its own open right. Close enrollment
           at the owner's turn, then submit once the third row is installed. */
        return : Boolean;
        item rootActor : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 0; attribute :>> parentId = -1; attribute :>> birthSerial = -1;
            attribute :>> receivedCount = 2; attribute :>> finalCount = 2;
        }
        item parentOpen : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 1; attribute :>> parentId = 0; attribute :>> birthSerial = 0;
            attribute :>> receivedCount = 0; attribute :>> finalCount = -1;
        }
        item ended17 : RegionAdmission::CowEndMessage {
            attribute :>> issuerEpoch = 7; attribute :>> attempt = 5;
            attribute :>> pathId = 1; attribute :>> totalIssued = 1;
        }
        item delayed : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 1; attribute :>> parentId = 0; attribute :>> birthSerial = 0;
            attribute :>> receivedCount = 0; attribute :>> finalCount = 1;
        }
        item parentDone : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 1; attribute :>> parentId = 0; attribute :>> birthSerial = 0;
            attribute :>> receivedCount = 1; attribute :>> finalCount = 1;
        }
        item peer : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 2; attribute :>> parentId = 0; attribute :>> birthSerial = 1;
            attribute :>> receivedCount = 0; attribute :>> finalCount = 0;
        }
        item childOpen : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 3; attribute :>> parentId = 1; attribute :>> birthSerial = 0;
            attribute :>> receivedCount = 0; attribute :>> finalCount = -1;
        }
        item childDone : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 3; attribute :>> parentId = 1; attribute :>> birthSerial = 0;
            attribute :>> receivedCount = 0; attribute :>> finalCount = 0;
        }
        item granted17 : RegionAdmission::CowGrant { attribute :>> issuerEpoch = 7; attribute :>> packing = 10;
            attribute :>> directory = 6; attribute :>> attempt = 5; attribute :>> serial = 0;
            attribute :>> branch = 17; attribute :>> incarnation = 1; attribute :>> expectedRow = 17; attribute :>> targetRow = 64; }
        item granted23 : RegionAdmission::CowGrant { attribute :>> issuerEpoch = 7; attribute :>> packing = 10;
            attribute :>> directory = 6; attribute :>> attempt = 5; attribute :>> serial = 1;
            attribute :>> branch = 23; attribute :>> incarnation = 1; attribute :>> expectedRow = 23; attribute :>> targetRow = 65; }
        item granted31 : RegionAdmission::CowGrant { attribute :>> issuerEpoch = 7; attribute :>> packing = 10;
            attribute :>> directory = 6; attribute :>> attempt = 5; attribute :>> serial = 2;
            attribute :>> branch = 31; attribute :>> incarnation = 1; attribute :>> expectedRow = 31; attribute :>> targetRow = 66; }
        item paid17 : RegionAdmission::CowEdgeAtCut { item :>> issued = granted17; item :>> receipt = granted17;
            attribute :>> hasReceipt = true; attribute :>> liveRow = 64; }
        item paid23 : RegionAdmission::CowEdgeAtCut { item :>> issued = granted23; item :>> receipt = granted23;
            attribute :>> hasReceipt = true; attribute :>> liveRow = 65; }
        item pending : RegionAdmission::CowEdgeAtCut { item :>> issued = granted31; item :>> receipt = granted31;
            attribute :>> hasReceipt = false; attribute :>> liveRow = 31; }
        item paid : RegionAdmission::CowEdgeAtCut { item :>> issued = granted31; item :>> receipt = granted31;
            attribute :>> hasReceipt = true; attribute :>> liveRow = 66; }
        item gap : RegionAdmission::NestedCowCut {
            item :>> commandAttempt { attribute :>> issuerEpoch = 7; attribute :>> attempt = 5;
                attribute :>> instruction = CowInstruction::joinSubmit; item :>> ledger = (paid17,paid23); }
            item :>> producers = (rootActor,delayed,peer);
        }
        item unpaid : RegionAdmission::NestedCowCut {
            item :>> commandAttempt { attribute :>> issuerEpoch = 7; attribute :>> attempt = 5;
                attribute :>> instruction = CowInstruction::joinSubmit; item :>> ledger = (paid17,paid23,pending); }
            item :>> producers = (rootActor,parentDone,peer,childDone);
        }
        item ready : RegionAdmission::NestedCowCut {
            item :>> commandAttempt { attribute :>> issuerEpoch = 7; attribute :>> attempt = 5;
                attribute :>> instruction = CowInstruction::joinSubmit; item :>> ledger = (paid17,paid23,paid); }
            item :>> producers = (rootActor,parentDone,peer,childDone);
        }
        RegionAdmission::MayRecordCowEnd(parentOpen,ended17,7,5) and
        not RegionAdmission::MayRecordCowEnd(parentOpen,ended17,7,6) and
        not RegionAdmission::MayRecordCowEnd(delayed,ended17,7,5) and
        not RegionAdmission::MayCloseNestedCow(gap,true,7,5) and
        RegionAdmission::TransfersCowSpawnRight(delayed,parentDone,childOpen,0,true,true) and
        not RegionAdmission::TransfersCowSpawnRight(delayed,parentDone,childOpen,0,true,false) and
        not RegionAdmission::CowProducerReleased(childOpen) and RegionAdmission::MayCloseNestedCow(unpaid,true,7,5) and
        not RegionAdmission::MaySubmitNestedCow(unpaid,true,7,5) and
        not RegionAdmission::MayCloseNestedCow(ready,false,7,5) and RegionAdmission::MaySubmitNestedCow(ready,true,7,5)
    }

    calc def LostCowRegistration {
        doc /* #42 lost the push from 17 for serial zero. END(1) identifies the retained outbox.
           The same import transfers one spawning right to 31. The earlier submit witness
           supplies the exact independent row-receipt gate at this cut. */
        return : Boolean;
        item key : RegionAdmission::CowOutboxKey {
            attribute :>> scopeId = 42; attribute :>> pathId = 17; attribute :>> generation = 7;
        }
        item recycled : RegionAdmission::CowOutboxKey {
            attribute :>> scopeId = 42; attribute :>> pathId = 17; attribute :>> generation = 8;
        }
        item gap : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 17; attribute :>> parentId = 0; attribute :>> birthSerial = 0;
            attribute :>> receivedCount = 0; attribute :>> finalCount = 1;
        }
        item twoMissing : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 17; attribute :>> parentId = 0; attribute :>> birthSerial = 0;
            attribute :>> receivedCount = 0; attribute :>> finalCount = 2;
        }
        item paid17 : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 17; attribute :>> parentId = 0; attribute :>> birthSerial = 0;
            attribute :>> receivedCount = 1; attribute :>> finalCount = 1;
        }
        item child : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 31; attribute :>> parentId = 17; attribute :>> birthSerial = 0;
            attribute :>> receivedCount = 0; attribute :>> finalCount = -1;
        }
        item end31 : RegionAdmission::CowProducerRecord {
            attribute :>> pathId = 31; attribute :>> parentId = 17; attribute :>> birthSerial = 0;
            attribute :>> receivedCount = 0; attribute :>> finalCount = 0;
        }
        item current : RegionAdmission::CowAttemptCut {
            attribute :>> issuerEpoch = 7; attribute :>> attempt = 5;
            attribute :>> instruction = ExecutionLineage::CowInstruction::joinSubmit;
        }
        RegionAdmission::MayApplyCowPull(gap,paid17,child,key,key,42,1,0,true,true,true) and
          not RegionAdmission::MayApplyCowPull(gap,paid17,child,key,recycled,42,1,0,true,true,true) and
          RegionAdmission::MayInlineCowTail(gap,paid17,child,key,key,42,1,0,true,true,true) and
          not RegionAdmission::MayInlineCowTail(gap,paid17,child,key,key,42,1,0,false,true,true) and
          RegionAdmission::MayRetainCowTail(twoMissing,key,key,42,2,1,true) and
          not RegionAdmission::MayRetainCowTail(gap,key,key,42,1,0,true) and
          not RegionAdmission::MayInlineCowTail(twoMissing,paid17,child,key,key,42,2,1,true,true,true) and
          not RegionAdmission::MayPullCowSlot(paid17,key,key,42,1,0) and
          RegionAdmission::CowOpenAfter(1,gap,paid17,true) == 1 and
          not RegionAdmission::MayCloseCountedCow(current,true,7,5,1) and
          not RegionAdmission::MayCollectCowOutbox(paid17,true) and
          RegionAdmission::MayCollectCowOutbox(paid17,false) and
          RegionAdmission::CowOpenAfter(1,child,end31,false) == 0 and
          RegionAdmission::MayCloseCountedCow(current,true,7,5,0) and
          not RegionAdmission::MayCloseCountedCow(current,false,7,5,0) and NestedCowClose()
    }

    calc def BothCowNotificationsLost {
        doc /* 31 seals first at ordinal 0. That visit precedes its enrollment. 17 loses
           the stale tail race, commits at 1 and exits on readback. Its fork and END
           packets never arrive. Repair enrolls 31 and point-looks-up ordinal 0. */
        return : Boolean;
        item a : RegionAdmission::CowSealSlot {
            item :>> key { attribute :>> scopeId = 42; attribute :>> pathId = 17; attribute :>> generation = 7; }
            attribute :>> ordinal = 1; attribute :>> imageId = 71; attribute :>> extent = 1;
        }
        item child : RegionAdmission::CowSealSlot {
            item :>> key { attribute :>> scopeId = 42; attribute :>> pathId = 31; attribute :>> generation = 9; }
            attribute :>> ordinal = 0; attribute :>> imageId = 91; attribute :>> extent = 0;
        }
        RegionAdmission::MayPublishCowSeal(child,42,0,0,-1,true) and
          not RegionAdmission::MayPublishCowSeal(a,42,0,1,-1,true) and
          not RegionAdmission::CowExitHasCustody(a,child,42,-1,1) and
          RegionAdmission::MayPublishCowSeal(a,42,1,1,-1,true) and
          RegionAdmission::CowExitHasCustody(a,a,42,1,2) and
          not RegionAdmission::CowExitHasCustody(a,a,41,1,2) and
          RegionAdmission::MayVisitCowSeal(child,42,0,1) and
          not RegionAdmission::MayAdoptIndexedCowSeal(child,42,17,0,1) and
          RegionAdmission::MayVisitCowSeal(a,42,1,2) and
          RegionAdmission::MayAdoptIndexedCowSeal(a,42,17,1,2) and
          RegionAdmission::MayAdoptIndexedCowSeal(child,42,31,0,2) and
          ThreadActorWake::CowJoinReadyEntries(ThreadActorWake::CowWaitPhase::homeLinked) == 1 and
          ThreadActorWake::CowJoinReadyEntries(ThreadActorWake::CowWaitPhase::spent) == 0 and LostCowRegistration()
    }

    calc def ParkAtCowSealTail {
        doc /* #42 consumed revision 8 and ordinal 1. 17's seal and the later row receipt
           each make a new work revision. Only a serviced owner may adopt or submit. */
        return : Boolean;
        item waitKey : ThreadActorWake::CowJoinWaitKey {
            attribute :>> scopeId = 42; attribute :>> incarnation = 2;
            attribute :>> homeId = 3; attribute :>> generation = 7;
        }
        item oldKey : ThreadActorWake::CowJoinWaitKey {
            attribute :>> scopeId = 42; attribute :>> incarnation = 2;
            attribute :>> homeId = 3; attribute :>> generation = 6;
        }
        item original : RegionAdmission::CowSealSlot {
            item :>> key { attribute :>> scopeId = 42; attribute :>> pathId = 17; attribute :>> generation = 7; }
            attribute :>> ordinal = 1; attribute :>> imageId = 71; attribute :>> extent = 1;
        }
        ThreadActorWake::MayParkCowJoin(waitKey,waitKey,ThreadActorWake::CowWaitPhase::armed,true,8,8,1,1,0) and
          ThreadActorWake::CowJoinReadyEntries(ThreadActorWake::CowWaitPhase::parked) == 0 and
          not ThreadActorWake::MayParkCowJoin(waitKey,waitKey,ThreadActorWake::CowWaitPhase::armed,true,8,9,1,2,0) and
          not ThreadActorWake::MayParkCowJoin(waitKey,waitKey,ThreadActorWake::CowWaitPhase::claimed,true,8,8,1,1,0) and
          not ThreadActorWake::MayParkCowJoin(waitKey,waitKey,ThreadActorWake::CowWaitPhase::armed,true,9,10,2,2,0) and
          ThreadActorWake::CowPublicationFindsWait(ThreadActorWake::CowWaitPhase::parked,8,9) and
          not ThreadActorWake::CowPublicationFindsWait(ThreadActorWake::CowWaitPhase::parked,9,9) and
          ThreadActorWake::MayClaimCowJoin(waitKey,waitKey,ThreadActorWake::CowWaitPhase::parked) and
          not ThreadActorWake::MayClaimCowJoin(oldKey,waitKey,ThreadActorWake::CowWaitPhase::parked) and
          not RegionAdmission::MayExitAfterCowParkProbe(original,original,42,1,2,9,-1,ThreadActorWake::CowWaitPhase::preparing,8,waitKey,waitKey,false) and
          RegionAdmission::MayExitAfterCowParkProbe(original,original,42,1,2,9,9,ThreadActorWake::CowWaitPhase::preparing,8,waitKey,waitKey,false) and
          not RegionAdmission::MayExitAfterCowParkProbe(original,original,42,1,2,9,9,ThreadActorWake::CowWaitPhase::parked,8,waitKey,oldKey,true) and
          not RegionAdmission::MayExitAfterCowParkProbe(original,original,42,1,2,9,9,ThreadActorWake::CowWaitPhase::parked,8,waitKey,waitKey,false) and
          RegionAdmission::MayExitAfterCowParkProbe(original,original,42,1,2,9,9,ThreadActorWake::CowWaitPhase::parked,8,waitKey,waitKey,true) and
          BothCowNotificationsLost()
    }

    calc def HelpPausedCowClaim {
        doc /* The helper has the same saved node as 17. It publishes ordinal 0, can acknowledge
           after dequeue, and cannot apply an old sample to ordinal 1 in the same physical cell. */
        return : Boolean;
        item ticket : ThreadActorWake::CowHomeSlot {
            attribute :>> ordinal = 0;
            item :>> offer {
                attribute :>> nodeId = 1007;
                item :>> waitKey { attribute :>> scopeId = 42; attribute :>> incarnation = 2;
                    attribute :>> homeId = 3; attribute :>> generation = 7; }
            }
        }
        item later : ThreadActorWake::CowHomeSlot {
            attribute :>> ordinal = 1;
            item :>> offer {
                attribute :>> nodeId = 1008;
                item :>> waitKey { attribute :>> scopeId = 42; attribute :>> incarnation = 2;
                    attribute :>> homeId = 3; attribute :>> generation = 8; }
            }
        }
        item image : RegionAdmission::CowSealSlot {
            item :>> key { attribute :>> scopeId = 42; attribute :>> pathId = 17; attribute :>> generation = 7; }
            attribute :>> ordinal = 1; attribute :>> imageId = 71; attribute :>> extent = 1;
        }
        item alarm : ThreadActorWake::CowWakeAlarm {
            item :>> offer = ticket.offer; attribute :>> deadline = 10;
            attribute :>> shardStarted = true; attribute :>> admitted = true;
            attribute :>> shardId = 3; attribute :>> incarnation = 1;
            item :>> observation {
                attribute :>> shardId = 3; attribute :>> incarnation = 1;
                attribute :>> mode = ThreadActorWake::CowTimerMode::sleeping; attribute :>> lockReleased = true;
                attribute :>> savedDeadline = -1; attribute :>> observedTime = 10; attribute :>> mailboxToken = true;
            }
            attribute :>> live = true; attribute :>> firing = false;
        }
        item unconfirmed : ThreadActorWake::CowWakeAlarm {
            item :>> offer = ticket.offer; attribute :>> deadline = 10;
            attribute :>> shardStarted = true; attribute :>> admitted = true;
            attribute :>> shardId = 3; attribute :>> incarnation = 1;
            item :>> observation {
                attribute :>> shardId = 3; attribute :>> incarnation = 1;
                attribute :>> mode = ThreadActorWake::CowTimerMode::sleeping; attribute :>> lockReleased = true;
                attribute :>> savedDeadline = -1; attribute :>> observedTime = 10; attribute :>> mailboxToken = false;
            }
            attribute :>> live = true; attribute :>> firing = false;
        }
        ThreadActorWake::MayReserveCowHomeSlot(ticket,ticket.offer,alarm,ThreadActorWake::CowWaitPhase::parked,8,9,-1,0) and
          not ThreadActorWake::MayReserveCowHomeSlot(ticket,ticket.offer,unconfirmed,ThreadActorWake::CowWaitPhase::parked,8,9,-1,0) and
          not ThreadActorWake::MayReserveCowHomeSlot(later,later.offer,alarm,ThreadActorWake::CowWaitPhase::parked,8,9,-1,1) and
          not ThreadActorWake::MayReserveCowHomeSlot(ticket,later.offer,alarm,ThreadActorWake::CowWaitPhase::parked,8,9,-1,0) and
          ThreadActorWake::MayLinkCowHomeSlot(ticket,ticket,ThreadActorWake::CowHomeSlotPhase::reserved) and
          not ThreadActorWake::MayLinkCowHomeSlot(ticket,ticket,ThreadActorWake::CowHomeSlotPhase::readable) and
          not ThreadActorWake::MayLinkCowHomeSlot(ticket,later,ThreadActorWake::CowHomeSlotPhase::reserved) and
          not ThreadActorWake::MayReuseCowHomeCell(ThreadActorWake::CowHomeSlotPhase::taken,false,0,1) and
          ThreadActorWake::MayReuseCowHomeCell(ThreadActorWake::CowHomeSlotPhase::taken,true,0,1) and
          not RegionAdmission::MayExitAfterHelpedCowWake(image,image,42,1,2,9,9,8,ticket,ticket,
            ThreadActorWake::CowHomeSlotPhase::reserved,true) and
          not RegionAdmission::MayExitAfterHelpedCowWake(image,image,42,1,2,9,9,8,ticket,later,
            ThreadActorWake::CowHomeSlotPhase::taken,true) and
          RegionAdmission::MayExitAfterHelpedCowWake(image,image,42,1,2,9,9,8,ticket,ticket,
            ThreadActorWake::CowHomeSlotPhase::taken,true) and ParkAtCowSealTail()
    }

    calc def TimerInboxWithoutSender {
        doc /* The home is asleep, the eligible row-17 alarm is due at 10 and the sender
           never signals. The receiver's previously armed cutoff alone expires at 16. */
        return : Boolean;
        item slot : ThreadActorWake::CowHomeSlot {
            attribute :>> ordinal = 0; item :>> offer { attribute :>> nodeId = 1007;
                item :>> waitKey { attribute :>> scopeId = 42; attribute :>> incarnation = 2;
                    attribute :>> homeId = 3; attribute :>> generation = 7; } }
        }
        item timed : ThreadActorWake::CowWakeAlarm {
            item :>> offer = slot.offer; attribute :>> deadline = 10; attribute :>> shardId = 0;
            attribute :>> incarnation = 4; attribute :>> admitted = true; attribute :>> shardStarted = true;
            attribute :>> live = true; attribute :>> firing = false;
            item :>> observation {
                attribute :>> shardId = 0; attribute :>> incarnation = 4;
                attribute :>> mode = ThreadActorWake::CowTimerMode::sleeping; attribute :>> lockReleased = true;
                attribute :>> savedDeadline = ThreadActorWake::CowTimerReceiveLimit(0,16,-1);
                attribute :>> observedTime = 16; attribute :>> mailboxToken = false;
            }
        }
        item locked : ThreadActorWake::CowTimerObservation {
            attribute :>> shardId = 0; attribute :>> incarnation = 4;
            attribute :>> mode = ThreadActorWake::CowTimerMode::detaching; attribute :>> lockReleased = false;
            attribute :>> savedDeadline = 16; attribute :>> observedTime = 17; attribute :>> mailboxToken = false;
        }
        ThreadActorWake::CowTimerReceiveLimit(0,-1,-1) == -1 and
          ThreadActorWake::CowTimerReceiveLimit(0,16,9) == 9 and timed.observation.savedDeadline == 16 and
          ThreadActorWake::MayReserveCowHomeSlot(slot,slot.offer,timed,ThreadActorWake::CowWaitPhase::parked,8,9,-1,0) and
          not ThreadActorWake::CowTimerCanInspect(locked,0,4) and
          not ThreadActorWake::CowTimerCanInspect(timed.observation,0,5) and HelpPausedCowClaim()
    }

    calc def CasTimerInboxHandoff {
        doc /* 17 stops immediately after CAS from marker 0 to node 1. A hot producer
           prepends 2. The shard exchanges 2 for fresh marker 3 and reads 2 -> 1 -> 0. */
        return : Boolean;
        item slot : ThreadActorWake::CowHomeSlot {
            attribute :>> ordinal = 0; item :>> offer { attribute :>> nodeId = 1007;
                item :>> waitKey { attribute :>> scopeId = 42; attribute :>> incarnation = 2;
                    attribute :>> homeId = 3; attribute :>> generation = 7; } }
        }
        item candidate : ThreadActorWake::CowTimerCandidate {
            item :>> offer = slot.offer; attribute :>> shardId = 0; attribute :>> incarnation = 4;
            attribute :>> nodeId = 1; attribute :>> nextId = 0; attribute :>> deadline = 10;
        }
        item callback : ThreadActorWake::CowWakeAlarm {
            item :>> offer = slot.offer; attribute :>> deadline = 10; attribute :>> shardId = 0;
            attribute :>> incarnation = 4; attribute :>> admitted = true; attribute :>> shardStarted = true;
            attribute :>> live = false; attribute :>> firing = true;
            item :>> observation {
                attribute :>> shardId = 0; attribute :>> incarnation = 4;
                attribute :>> mode = ThreadActorWake::CowTimerMode::sleeping; attribute :>> lockReleased = false;
                attribute :>> savedDeadline = ThreadActorWake::CowTimerReceiveLimit(0,16,-1);
                attribute :>> observedTime = 16; attribute :>> mailboxToken = false;
            }
        }
        ThreadActorWake::CowTimerCasPublished(candidate,slot.offer,0,4,0,0) and
          not ThreadActorWake::CowTimerCasPublished(candidate,slot.offer,0,4,0,3) and
          not ThreadActorWake::CowTimerCasPublished(candidate,slot.offer,0,5,0,0) and
          not ThreadActorWake::CowTimerCanInspect(callback.observation,0,4) and
          ThreadActorWake::CowTimerExchangeOwns(callback.observation,0,4,2,2,3,(0,1,2)) and
          not ThreadActorWake::CowTimerExchangeOwns(callback.observation,0,4,2,1,3,(0,1,2)) and
          not ThreadActorWake::CowTimerExchangeOwns(callback.observation,0,4,2,2,0,(0,1,2)) and
          ThreadActorWake::CowTimerFiredFromCut(2,(2,1),(1,0),candidate,callback,16) and
          not ThreadActorWake::CowTimerFiredFromCut(2,(2,1),(0,0),candidate,callback,16) and
          not ThreadActorWake::CowTimerFiredFromCut(2,(2,1),(1,0),candidate,callback,9) and
          ThreadActorWake::MayReserveCowHomeSlot(slot,slot.offer,callback,ThreadActorWake::CowWaitPhase::parked,8,9,-1,0) and
          HelpPausedCowClaim()
    }

    calc def HotRootCowWatch {
        doc /* Every timer-inbox CAS by 17 can lose. Its committed seal advances the
           attempt ledger. A pre-admitted watch at index 2 observes that ledger even
           if no inbox cut contains 17. The existing home owns the sole FIFO link. */
        return : Boolean;
        item slot : ThreadActorWake::CowHomeSlot {
            attribute :>> ordinal = 0; item :>> offer { attribute :>> nodeId = 1007;
                item :>> waitKey { attribute :>> scopeId = 42; attribute :>> incarnation = 2;
                    attribute :>> homeId = 3; attribute :>> generation = 7; } }
        }
        item w : ThreadActorWake::CowTimerWatch {
            attribute :>> shardId = 0; attribute :>> epoch = 4; attribute :>> index = 2;
            attribute :>> leaseTag = 12; item :>> offer = slot.offer;
            attribute :>> consumed = 0; attribute :>> deadline = 10;
        }
        item callback : ThreadActorWake::CowWakeAlarm {
            item :>> offer = slot.offer; attribute :>> deadline = 10; attribute :>> shardId = 0;
            attribute :>> incarnation = 4; attribute :>> admitted = true; attribute :>> shardStarted = true;
            attribute :>> live = false; attribute :>> firing = true;
            item :>> observation {
                attribute :>> shardId = 0; attribute :>> incarnation = 4;
                attribute :>> mode = ThreadActorWake::CowTimerMode::sleeping; attribute :>> lockReleased = false;
                attribute :>> savedDeadline = 16; attribute :>> observedTime = 16; attribute :>> mailboxToken = false;
            }
        }
        ThreadActorWake::CowWatchBindingAllowsPark(w,slot.offer,0,4,3,12,0,true) and
          not ThreadActorWake::CowWatchBindingAllowsPark(w,slot.offer,0,4,3,12,0,false) and
          ThreadActorWake::MayParkCowJoin(slot.offer.waitKey,slot.offer.waitKey,
            ThreadActorWake::CowWaitPhase::armed,true,0,0,0,0,0) and
          ThreadActorWake::CowWatchProbeBound(3,2,0,2,2) == 9 and
          ThreadActorWake::CowWatchProbeBound(3,0,2,1,0) == 3 and
          ThreadActorWake::CowWatchQuantum(3,2,0,2,false,0,1) and
          not ThreadActorWake::CowWatchQuantum(3,2,0,1,false,0,1) and
          not ThreadActorWake::CowWatchQuantum(3,2,0,0,false,0,0) and
          ThreadActorWake::CowWatchQuantum(3,2,2,0,true,0,2) and
          ThreadActorWake::CowWatchWorkDue(w,slot.offer,callback.observation,2,12,42,1,false) and
          ThreadActorWake::CowWatchWorkDue(w,slot.offer,callback.observation,2,12,42,0,true) and
          not ThreadActorWake::CowWatchWorkDue(w,slot.offer,callback.observation,2,12,42,0,false) and
          not ThreadActorWake::CowWatchWorkDue(w,slot.offer,callback.observation,2,12,41,1,false) and
          ThreadActorWake::CowWatchCanHelp(w,callback,12,2,true) and
          not ThreadActorWake::CowWatchCanHelp(w,callback,13,2,true) and
          ThreadActorWake::MayReserveCowHomeSlot(slot,slot.offer,callback,ThreadActorWake::CowWaitPhase::parked,0,1,-1,0) and
          HelpPausedCowClaim()
    }

    calc def FullWatchBankAdmission {
        doc /* Both watch seats are occupied. Roster order is homes 1,2,3.
           #42 posts at ordinal 1 of home 3 while its head is 0. With two hot lanes
           and cursor 0, distinct returns serve homes 1,2,3,1,2,3. */
        return : Boolean;
        item pending : ThreadActorWake::CowAdmissionIntent {
            attribute :>> shardId = 0; attribute :>> epoch = 4; attribute :>> ordinal = 1;
            attribute :>> consumed = 0; attribute :>> deadline = 10;
            item :>> offer { attribute :>> nodeId = 1007;
                item :>> waitKey { attribute :>> scopeId = 42; attribute :>> incarnation = 2;
                    attribute :>> homeId = 3; attribute :>> generation = 7; } }
        }
        item old : ThreadActorWake::CowTimerWatch {
            attribute :>> shardId = 0; attribute :>> epoch = 4; attribute :>> index = 1;
            attribute :>> leaseTag = 5; attribute :>> consumed = 0; attribute :>> deadline = 10;
            item :>> offer { attribute :>> nodeId = 1101;
                item :>> waitKey { attribute :>> scopeId = 42; attribute :>> incarnation = 2;
                    attribute :>> homeId = 1; attribute :>> generation = 101; } }
        }
        item assigned : ThreadActorWake::CowTimerWatch {
            attribute :>> shardId = 0; attribute :>> epoch = 4; attribute :>> index = 1;
            attribute :>> leaseTag = 7; attribute :>> consumed = 0; attribute :>> deadline = 10;
            item :>> offer = pending.offer;
        }
        ThreadActorWake::CowAdmissionPosted(pending,3,0,4,1,2,true) and
          not ThreadActorWake::CowAdmissionPosted(pending,1,0,4,1,2,true) and
          not ThreadActorWake::CowAdmissionPosted(pending,3,0,4,1,2,false) and
          ThreadActorWake::CowAdmissionReturnBound(3,0,2,1) == 6 and
          ThreadActorWake::CowAdmissionReturnBound(3,2,0,0) == 2 and
          ThreadActorWake::CowAdmissionProbe(3,2,true,false,1,2,0,2) and
          not ThreadActorWake::CowAdmissionProbe(3,2,true,false,1,2,0,0) and
          ThreadActorWake::CowAdmissionMayBind(pending,old,assigned,3,1,1,old,true,true,true) and
          not ThreadActorWake::CowAdmissionMayBind(pending,old,assigned,3,0,0,old,true,true,true) and
          not ThreadActorWake::CowAdmissionMayBind(pending,old,assigned,3,1,1,assigned,true,true,true) and
          not ThreadActorWake::CowAdmissionMayBind(pending,old,assigned,3,1,1,old,true,false,true) and
          ThreadActorWake::CowWatchBindingAllowsPark(assigned,pending.offer,0,4,2,7,0,true) and
          HotRootCowWatch()
    }

    calc def CancelAtThirdWatchReturn {
        doc /* Both samples name the same vacancy, return counter and next lease tag.
           Only the posted identity and ordinal differ. Home 3 cancels generation 6. */
        return : Boolean;
        item old : ThreadActorWake::CowAdmissionPick {
            attribute :>> seat = 0; attribute :>> leaseTag = 4; attribute :>> returnSerial = 3;
            item :>> intent { attribute :>> shardId = 0; attribute :>> epoch = 4; attribute :>> ordinal = 0;
                attribute :>> consumed = 0; attribute :>> deadline = 10;
                item :>> offer { attribute :>> nodeId = 1006;
                    item :>> waitKey { attribute :>> scopeId = 42; attribute :>> incarnation = 2;
                        attribute :>> homeId = 3; attribute :>> generation = 6; } } }
        }
        item cold : ThreadActorWake::CowAdmissionPick {
            attribute :>> seat = 0; attribute :>> leaseTag = 4; attribute :>> returnSerial = 3;
            item :>> intent { attribute :>> shardId = 0; attribute :>> epoch = 4; attribute :>> ordinal = 1;
                attribute :>> consumed = 0; attribute :>> deadline = 10;
                item :>> offer { attribute :>> nodeId = 1007;
                    item :>> waitKey { attribute :>> scopeId = 42; attribute :>> incarnation = 2;
                        attribute :>> homeId = 3; attribute :>> generation = 7; } } }
        }
        ThreadActorWake::CowCancelWon(old.intent.offer.waitKey,old.intent,old.intent,ThreadActorWake::CowIntentDecision::pending) and
          not ThreadActorWake::CowCancelWon(old.intent.offer.waitKey,cold.intent,old.intent,ThreadActorWake::CowIntentDecision::pending) and
          not ThreadActorWake::CowCancelWon(old.intent.offer.waitKey,old.intent,old.intent,ThreadActorWake::CowIntentDecision::awarded) and
          ThreadActorWake::CowSkipCancelledHead(old,old,ThreadActorWake::CowIntentDecision::cancelled,2,1,0,3,true) and
          not ThreadActorWake::CowSkipCancelledHead(old,old,ThreadActorWake::CowIntentDecision::awarded,2,1,0,3,true) and
          not ThreadActorWake::CowCanInstallAward(cold,old,old,ThreadActorWake::CowIntentDecision::awarded) and
          ThreadActorWake::CowCanInstallAward(cold,cold,cold,ThreadActorWake::CowIntentDecision::awarded) and
          ThreadActorWake::CowAdmissionReturnBound(3,0,2,0) == 3 and FullWatchBankAdmission()
    }

    calc def DelayedCowProposal {
        doc /* #41 retains the original handles. At the two reached tail writes the interpreter
           registers the copy producers. The local success for 17 is not yet an owner receipt.
           Only after both publications can #42 freeze the two-edit encoding. */
        return : Boolean;
        item a : RegionAdmission::CowGrant {
            attribute :>> issuerEpoch = 7; attribute :>> packing = 10; attribute :>> directory = 6;
            attribute :>> attempt = 5; attribute :>> serial = 0; attribute :>> branch = 17;
            attribute :>> incarnation = 1; attribute :>> expectedRow = 17; attribute :>> targetRow = 64;
        }
        item b : RegionAdmission::CowGrant {
            attribute :>> issuerEpoch = 7; attribute :>> packing = 10; attribute :>> directory = 6;
            attribute :>> attempt = 5; attribute :>> serial = 1; attribute :>> branch = 23;
            attribute :>> incarnation = 1; attribute :>> expectedRow = 23; attribute :>> targetRow = 65;
        }
        item outstanding : RegionAdmission::CowEdgeAtCut {
            item :>> issued = a; item :>> receipt = b; attribute :>> hasReceipt = false; attribute :>> liveRow = 17;
        }
        item installedA : RegionAdmission::CowEdgeAtCut {
            item :>> issued = a; item :>> receipt = a; attribute :>> hasReceipt = true; attribute :>> liveRow = 64;
        }
        item installedB : RegionAdmission::CowEdgeAtCut {
            item :>> issued = b; item :>> receipt = b; attribute :>> hasReceipt = true; attribute :>> liveRow = 65;
        }
        item waitingB : RegionAdmission::CowEdgeAtCut {
            item :>> issued = b; item :>> receipt = b; attribute :>> hasReceipt = false; attribute :>> liveRow = 23;
        }
        item oneFork : RegionAdmission::CowAttemptCut {
            attribute :>> issuerEpoch = 7; attribute :>> attempt = 5;
            attribute :>> instruction = TailHandleInstruction(true,true); item :>> ledger = (outstanding);
        }
        item dispatched : RegionAdmission::CowAttemptCut {
            attribute :>> issuerEpoch = 7; attribute :>> attempt = 5;
            attribute :>> instruction = CowInstruction::joinSubmit; item :>> ledger = (outstanding,waitingB);
        }
        item onlyB : RegionAdmission::CowAttemptCut {
            attribute :>> issuerEpoch = 7; attribute :>> attempt = 5;
            attribute :>> instruction = CowInstruction::joinSubmit; item :>> ledger = (outstanding,installedB);
        }
        item ready : RegionAdmission::CowAttemptCut {
            attribute :>> issuerEpoch = 7; attribute :>> attempt = 5;
            attribute :>> instruction = CowInstruction::joinSubmit; item :>> ledger = (installedA,installedB);
        }
        TailHandleInstruction(false,true) == CowInstruction::continuePath and
        RegionAdmission::MayDispatchCow(oneFork,dispatched,b) and
        not RegionAdmission::MayDispatchCow(oneFork,dispatched,a) and
        not RegionAdmission::MayReserveCowJoin(oneFork) and
        not RegionAdmission::MayReserveCowJoin(onlyB) and RegionAdmission::MayReserveCowJoin(ready) and
        MetalRetirement::TwoEditHandle(17,64,17,23,65,17,64) == 64 and
        MetalRetirement::TwoEditHandle(23,64,23,23,65,17,64) == 65
    }

    calc def ReversedCowNotices {
        doc /* Ticket 41 keeps its original directory and row handles as the owner accepts COW
           for 17 then 23. Ticket 42 samples the packed publication even if only notice 23 arrived.
           The genuine root and edit count select the binding. The notification order is unobserved. */
        return : Boolean;
        item parentCut : RegionAdmission::PackedOrderCut {
            attribute :>> issuerEpoch = 7; attribute :>> orderGeneration = 10;
            item :>> head { attribute :>> revision = 0; attribute :>> descriptor = 70; }
            attribute :>> firstOrdinal = -1; attribute :>> secondOrdinal = -1;
        }
        item firstChild : RegionAdmission::PackedOrderCut {
            attribute :>> issuerEpoch = 7; attribute :>> orderGeneration = 10;
            item :>> head { attribute :>> revision = 1; attribute :>> descriptor = 71; }
            attribute :>> firstOrdinal = 17; attribute :>> secondOrdinal = -1; attribute :>> firstRowHandle = 64;
        }
        item both : RegionAdmission::PackedOrderCut {
            attribute :>> issuerEpoch = 7; attribute :>> orderGeneration = 10;
            item :>> head { attribute :>> revision = 2; attribute :>> descriptor = 72; }
            attribute :>> firstOrdinal = 17; attribute :>> secondOrdinal = 23;
            attribute :>> firstRowHandle = 64; attribute :>> secondRowHandle = 65;
        }
        item missing : RegionAdmission::PackedOrderCut {
            attribute :>> issuerEpoch = 7; attribute :>> orderGeneration = 10;
            item :>> head { attribute :>> revision = 3; attribute :>> descriptor = 73; }
            attribute :>> firstOrdinal = -2; attribute :>> secondOrdinal = -1;
        }
        RegionAdmission::InstallsPackedCow(parentCut,parentCut,firstChild,true,17,17,17,64,64) and
        RegionAdmission::InstallsPackedCow(firstChild,firstChild,both,true,23,23,23,65,65) and
        not RegionAdmission::InstallsPackedCow(parentCut,firstChild,both,true,23,23,23,65,65) and
        RegionAdmission::NextPackedEditCount(-1,-1,17) == 1 and
        RegionAdmission::NextPackedEditCount(17,-1,23) == 2 and
        RegionAdmission::NextPackedEditCount(17,23,17) == 2 and
        RegionAdmission::NextPackedEditCount(17,23,31) == -1 and
        RegionAdmission::NextPackedEditCount(-2,-1,17) == -1 and
        RegionAdmission::PackedBindingMode(both,both,7,10,true,2) == 1 and
        RegionAdmission::PackedBindingMode(firstChild,both,7,10,true,2) == -1 and
        RegionAdmission::PackedBindingMode(both,both,7,9,true,2) == 0 and
        RegionAdmission::PackedBindingMode(missing,missing,7,10,true,2) == 0 and
        RegionAdmission::PackedBindingMode(both,both,7,10,true,1) == 0 and
        MetalRetirement::TwoEditHandle(17,64,17,17,64,23,65) == 64 and
        MetalRetirement::TwoEditHandle(23,64,23,17,64,23,65) == 65 and
        MetalRetirement::TwoEditHandle(31,64,31,17,64,23,65) == 31
    }

    calc def SegmentedDevicePageTable {
        doc /* One retained 256-word device directory in two Metal slots. Each command writes two
           group words and 64 packed row handles. One changed private block needs one new tail word
           and three descriptor words. For stable row order, bind one 64-word template and
           five words per command with a frozen ordinal exception. */
        return : Boolean;
        item before : MetalRetirement::MetalSubmissionKey {
            attribute :>> queueInstance = 9; attribute :>> slotId = 0; attribute :>> submitEpoch = 41;
        }
        item reused : MetalRetirement::MetalSubmissionKey {
            attribute :>> queueInstance = 9; attribute :>> slotId = 0; attribute :>> submitEpoch = 43;
        }
        EditKvPages::PageTableSegment(255,257,256,1,-1) == 0 and
        EditKvPages::PageTableSegment(256,257,256,1,-1) == 1 and
        EditKvPages::PageTableSegment(257,257,256,1,-1) == -1 and
        EditKvPages::PageTableSegment(255,257,256,1,255) == 2 and
        EditKvPages::CanPublishDetachedRow(true,true,true,true,false,true) and
        EditKvPages::CanPublishDetachedRow(true,true,true,false,true,true) and
        not EditKvPages::CanPublishDetachedRow(true,true,true,false,false,true) and
        not EditKvPages::CanPublishDetachedRow(true,true,true,true,false,false) and
        MetalRetirement::MayBindSegmentedTable(true,true,true,true,true) and
        not MetalRetirement::MayBindSegmentedTable(true,true,true,true,false) and
        not MetalRetirement::MayRetireSegmentedBinding(reused,before,true,true,true) and
        MetalRetirement::MayRetireSegmentedBinding(before,before,true,true,true) and
        MetalRetirement::MayPatchPackedOrder(4,4,true,true,1) and
        not MetalRetirement::MayPatchPackedOrder(4,5,true,true,1) and
        not MetalRetirement::MayPatchPackedOrder(4,4,false,true,1) and
        not MetalRetirement::MayPatchPackedOrder(4,4,true,true,2) and
        MetalRetirement::FrozenOrdinalHandle(17,64,17,-1,-1,true) == 17 and
        MetalRetirement::FrozenOrdinalHandle(17,64,17,17,64,true) == 64 and
        MetalRetirement::FrozenOrdinalHandle(16,64,16,17,64,true) == 16 and
        MetalRetirement::FrozenOrdinalHandle(17,64,17,17,64,false) == -1 and
        4*(256+65+3*65+64+5*8) == 2480 and 4*(256+65+3*65+8*64+2*8) == 4176 and 4*8*64*(256+1) == 526336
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
