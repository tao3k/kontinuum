// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProgramBatchExecution {
    private import ScalarValues::*;
    private import InferenceRegion::*;
    private import RegionAdmission::*;
    private import ProgramBranchOwner::*;
    private import MetalRetirement::*;
    private import Kontinuum::kontinuumEngine;

    action def CompleteProgramPair {
        doc /* Two independent decode branches on one Metal command. The substrate retains both original result slices before releasing command pins. A physical row index belongs to this command only. Later batches may reorder either branch. */
        action pack : PackTwoRows;
        in item submittedAs : MetalSubmissionKey;
        in item notice : CompletionNotice;
        in deviceCompleted : Boolean;
        in firstRetirement : Boolean;
        attribute retire : Boolean = AcceptMetalRetirement(notice.capturedKey.queueInstance, notice.capturedKey.slotId,
            notice.capturedKey.submitEpoch, submittedAs.queueInstance, submittedAs.slotId, submittedAs.submitEpoch,
            deviceCompleted, firstRetirement);
        attribute rowsRetained : Boolean = retire and notice.succeeded;
        action resolveFirst : ResolveProgramRow;
        action resolveSecond : ResolveProgramRow;
        flow from pack.firstRow to resolveFirst.originalWait;
        flow from pack.secondRow to resolveSecond.originalWait;
        bind resolveFirst.retainedSuccessfulRow = rowsRetained;
        bind resolveSecond.retainedSuccessfulRow = rowsRetained;
    }
    dependency regionsOwnedByGraphIr from RegionTemplate to kontinuumEngine::compilerPlane::graphIr;
    dependency plansLoweredByTarget from RegionTemplate to kontinuumEngine::kernelPlane::tilePipeline;
    dependency rowsOwnedByCoalescer from PackTwoRows to kontinuumEngine::runtimePlane::batchCoalescer;
    dependency branchConsumesWait from ResolveProgramRow to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency metalRetiresCommand from CompleteProgramPair to RetireGpuFence;

    calc def TwoProgramsThenOneWaits {
        doc /* A and B reach compatible decode rows. At the following admission A waits for a tool while B can issue one more token alone. A different executable also separates the rows. */
        return : Boolean;
        attribute a : WorkRoute = ChooseWorkRoute(true, ModelPhase::decode, 1, 1, true);
        attribute b : WorkRoute = ChooseWorkRoute(true, ModelPhase::decode, 1, 1, true);
        attribute waitingA : WorkRoute = ChooseWorkRoute(false, ModelPhase::decode, 0, 1, true);
        CompatibleRows(a,b,17,17) and not CompatibleRows(a,b,17,18) and
            PairFitsTarget(2,2,1,1,true) and not PairFitsTarget(1,2,1,1,true) and
            not PairFitsTarget(2,1,1,1,true) and not PairFitsTarget(2,2,1,1,false) and
            waitingA == WorkRoute::park and not CompatibleRows(waitingA,b,17,17) and
            b == WorkRoute::nativeRow and NativeInputCount(ModelPhase::decode,1,1) == 1
    }
    calc def ReturnOnlyToCurrentWait {
        doc /* A and B shared one successful command. While it was running A was cancelled and replaced. B is live. A later duplicate cannot consume B's wait again. */
        return : Boolean;
        item oldA : ProgramWait {
            attribute :>> programId = 1; attribute :>> branchId = 3; attribute :>> incarnation = 1;
            attribute :>> generation = 1; attribute :>> cutId = 4; attribute :>> waitId = 7;
        }
        item newA : ProgramWait {
            attribute :>> programId = 1; attribute :>> branchId = 3; attribute :>> incarnation = 2;
            attribute :>> generation = 1; attribute :>> cutId = 4; attribute :>> waitId = 7;
        }
        item liveB : ProgramWait {
            attribute :>> programId = 2; attribute :>> branchId = 9; attribute :>> incarnation = 1;
            attribute :>> generation = 1; attribute :>> cutId = 4; attribute :>> waitId = 7;
        }
        attribute retired : Boolean = AcceptMetalRetirement(1,0,5,1,0,5,true,true);
        attribute firstB : Boolean = AdoptProgramRow(SameProgramWait(liveB,liveB),retired,true,true);
        firstB and not AdoptProgramRow(SameProgramWait(oldA,newA),retired,true,true) and
            not AdoptProgramRow(SameProgramWait(oldA,liveB),retired,true,true) and
            not AdoptProgramRow(true,retired,true,not firstB) and
            not AcceptMetalRetirement(1,0,5,1,0,6,true,true)
    }
    calc def StopAtProgramBoundary {
        doc /* A ready host effect, an outstanding GPU wait, insufficient reservation, a short verification grant and a missing lowering take different routes. */
        return : Boolean;
        ChooseWorkRoute(true,ModelPhase::decode,0,1,true) == WorkRoute::handleEffect and
            ChooseWorkRoute(false,ModelPhase::decode,1,1,true) == WorkRoute::park and
            ChooseWorkRoute(true,ModelPhase::prefill,12,0,true) == WorkRoute::waitCapacity and
            NativeInputCount(ModelPhase::prefill,12,4) == 4 and NativeInputCount(ModelPhase::prefill,4,12) == 4 and
            NativeInputCount(ModelPhase::decode,4,4) == 1 and
            NativeInputCount(ModelPhase::draftVerification,7,7) == 7 and
            ChooseWorkRoute(true,ModelPhase::draftVerification,7,4,true) == WorkRoute::scalarTarget and
            ChooseWorkRoute(true,ModelPhase::decode,1,1,false) == WorkRoute::scalarTarget
    }
}
