// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ForcedDecodeSpan {
    private import ScalarValues::*;
    private import ClauseReads::*;
    private import InferenceRegion::*;
    private import FusedRegionBackend::*;
    private import RegionSelection::*;
    private import RegionAdmission::*;
    private import MetalRetirement::*;
    private import StructuredServingBatch::RetainStructuredRow;
    private import StructuredServingBatch::ApplySampledCut;

    action def IssueForcedSpan {
        doc /* Gerbil freezes the shadow path under the original wait. Ascent binds one qualified binary for the full physical shape and the exact table policy. Retain the normalized policy and mask evidence for every offset until adoption or discard. */
        in steps : ForcedTokenStep[1..*] ordered nonunique; in wait : Integer; in position : Integer; in parser : Integer;
        in lastInput : Integer; in item spanBinary : ForcedSpanEntry; in item loaded : LoadedModelBinding;
        in item policy : CategoricalPolicy; in item head : MassImageQualification; in item uses : MaskedMassUse;
        in graphRevision : Integer; in hidden : Integer; in maskPort : Integer; in resultPort : Integer;
        in binaryId : Integer; in peerOrdinal : Integer; in item reservation : HeadServiceReservation;
        in bodyPositions : Integer; in distinctOutputCredits : Boolean; in privateState : Boolean;
        in item captured : StructuredRowKey; in item currentRow : StructuredRowKey; in item capturedModel : LoadedModelBinding;
        in liveOwner : Boolean; in noOtherDynamicDemand : Boolean; in workersAndSlotsReserved : Boolean;
        in predictionBytes : Integer; in byteRoom : Integer; in authorizedInput : Integer; in writeCursor : Integer;
        attribute n : Integer = steps->SequenceFunctions::size();
        out issue : Boolean = liveOwner and workersAndSlotsReserved and SameStructuredRow(captured,currentRow) and
            SameLoadedModel(capturedModel,loaded) and wait == captured.waitId and parser == captured.maskSource.lrState and
            position == writeCursor and lastInput == authorizedInput and predictionBytes >= 0 and byteRoom >= predictionBytes and
            ValidForcedSteps(steps,wait,position,parser,lastInput) and
            CoversForcedSpan(spanBinary,loaded,policy,binaryId,n,peerOrdinal) and SameLoadedModel(head.model,loaded) and
            head.policyId == policy.policyId and head.binaryId == spanBinary.binaryId and head.packedRows == n+1 and
            LegalTableGather(uses,head,graphRevision,hidden,maskPort,resultPort) and
            CanOmitSingletonHead(head,true,1,HiddenOnlyFeedsProjection(uses) and noOtherDynamicDemand) and
            head.zeroGapMass <= policy.wordRange and SpanFitsPeer(reservation,spanBinary.packBound,spanBinary.gpuBound,n,
                bodyPositions,distinctOutputCredits,privateState);
    }
    calc def OwnsSpanOffset {
        in successfulOriginalRetirement : Boolean; in sameTicket : Boolean; in liveWait : Boolean;
        in sameBindingAndPredecessor : Boolean; in expectedOffset : Integer; in reportedOffset : Integer;
        in expectedOrdinal : Integer; in reportedOrdinal : Integer; in length : Integer;
        return : Boolean;
        successfulOriginalRetirement and sameTicket and liveWait and sameBindingAndPredecessor and
            expectedOffset >= 0 and expectedOffset < length and reportedOffset == expectedOffset and
            expectedOrdinal >= 0 and reportedOrdinal == expectedOrdinal
    }
    action def ReplayForcedOffset {
        doc /* FIFO retirement transfers the private body once. A serialized successor turn must still own this offset, its frozen row and the live continuation. The peer retains its own result. A suspended draw keeps its scratch cursor; a failed review rolls back the previously staged offsets to the sealed cut. */
        action fence : RetainStructuredRow; action sample : ApplySampledCut;
        in item issued : MetalSubmissionKey; in item returned : MetalSubmissionKey;
        in currentWait : Boolean; in currentBinding : Boolean; in originalOrdinal : Integer; in ordinal : Integer;
        in nextOffset : Integer; in offset : Integer; in length : Integer; in privateViewAvailable : Boolean;
        in item stepRecord : ForcedTokenStep; in item actualReview : TokenPieceReview; in drawReturned : Boolean;
        in base : Integer; in sealedPosition : Integer; in liveEnd : Integer; in pendingOperand : Integer;
        attribute owns : Boolean = OwnsSpanOffset(fence.storedSuccessfulRow,
            SameMetalSubmission(issued.queueInstance,issued.slotId,issued.submitEpoch,returned.queueInstance,returned.slotId,returned.submitEpoch),
            currentWait,currentBinding,nextOffset,offset,originalOrdinal,ordinal,length) and liveEnd == base+nextOffset and
            stepRecord.position == liveEnd and stepRecord.inputId == pendingOperand and stepRecord.parser == sample.cut.currentRow.maskSource.lrState;
        item checkedReview : TokenPieceReview {
            attribute :>> tokenId = actualReview.tokenId; attribute :>> predecessor = actualReview.predecessor;
            attribute :>> successor = actualReview.successor; attribute :>> emitted = actualReview.emitted;
            attribute :>> permitsCut = actualReview.permitsCut;
            attribute :>> completePieceAccepted = actualReview.completePieceAccepted and actualReview.successor == stepRecord.successor;
        }
        bind sample.cut.review = checkedReview;
        bind sample.cut.retainedToken = stepRecord.outputId;
        bind sample.cut.atCut = stepRecord.atCut;
        attribute retainedDraw : Boolean = owns and privateViewAvailable and drawReturned;
        bind sample.validRetainedSample = retainedDraw;
        out nextReadableEnd : Integer = if sample.cut.adopt ? base+offset+1
            else if sample.cut.rollBackCut ? sealedPosition else liveEnd;
    }
    calc def SpanBoundary {
        return : Boolean;
        item startStep : ForcedTokenStep { attribute :>> wait = 9; attribute :>> position = 12; attribute :>> parser = 0;
            attribute :>> inputId = 70; attribute :>> outputId = 0; attribute :>> successor = 1;
            attribute :>> purePreview = true; attribute :>> complete = true; attribute :>> count = 1;
            attribute :>> atCut = false; attribute :>> stopAfter = false; }
        item second : ForcedTokenStep { attribute :>> wait = 9; attribute :>> position = 13; attribute :>> parser = 1;
            attribute :>> inputId = 0; attribute :>> outputId = 1; attribute :>> successor = 2;
            attribute :>> purePreview = true; attribute :>> complete = true; attribute :>> count = 1;
            attribute :>> atCut = true; attribute :>> stopAfter = true; }
        item budget : HeadServiceReservation { attribute :>> wake = 0; attribute :>> actorLag = 1; attribute :>> slotFree = 0;
            attribute :>> deviceFree = 0; attribute :>> olderRetired = 0; attribute :>> adopt = 1; attribute :>> deadline = 6; }
        ValidForcedSteps((startStep,second),9,12,0,70) and not ValidForcedSteps((startStep,second),9,12,0,0) and
            not ValidForcedSteps((second,startStep),9,13,1,0) and not ValidForcedSteps((startStep,second),8,12,0,70) and
            SpanFitsPeer(budget,1,3,2,3,true,true) and not SpanFitsPeer(budget,1,4,2,3,true,true) and
            not SpanFitsPeer(budget,1,3,2,2,true,true) and
            OwnsSpanOffset(true,true,true,true,1,1,2,2,2) and not OwnsSpanOffset(false,true,true,true,1,1,2,2,2) and
            not OwnsSpanOffset(true,true,true,true,1,0,2,2,2) and not OwnsSpanOffset(true,true,true,true,1,1,2,1,2)
    }
}
