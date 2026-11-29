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
