// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package StructuredServingBatch {
    private import ScalarValues::*;
    private import ThreadActorWake::*;
    private import ClauseReads::AdoptStructuredMask;
    private import ClauseReads::AcquiredShardMask;
    private import ClauseReads::UsableGreedyMask;
    private import ClauseReads::TokenPieceReview;
    private import ClauseReads::SamePieceInput;
    private import ClauseReads::CanStagePiece;
    private import TokenizerByteView::*;
    private import InferenceRegion::LoadedModelBinding;
    private import InferenceRegion::SameLoadedModel;
    private import RegionAdmission::StructuredRowKey;
    private import RegionAdmission::PromptOperandFits;
    private import RegionAdmission::SameStructuredRow;
    private import RegionSelection::ChooseGreedyHead;
    private import FusedRegionBackend::HeadExecutable;
    private import FusedRegionBackend::CoversHeadRow;
    private import RegionAdmission::HeadPacking;
    private import RegionAdmission::HeadServiceReservation;
    private import RegionAdmission::MeetsHeadReservation;
    private import RegionAdmission::CrewFitsAfterReplay;
    private import RegionAdmission::FitsSampledDeadline;
    private import RegionAdmission::ChooseHeadPacking;
    private import RegionAdmission::MaskPlacement;
    private import RegionAdmission::MaskServiceCost;
    private import RegionAdmission::ChooseMaskPlacement;
    private import RegionSelection::LegalSparseHead;
    private import ProjectionWeightView::*;
    private import InferenceRegion::MaskedHeadUses;
    private import RegionSelection::GreedyHead;
    private import MetalRetirement::SameMetalSubmission;
    private import MetalRetirement::MetalSubmissionKey;
    private import MetalDenseMask::*;
    private import RegionAdmission::AdmitStructuredDecode;
    private import ProgramBranchOwner::*;
    private import StreamWriter::*;
    private import MetalRetirement::AcceptMetalRetirement;
    private import Kontinuum::kontinuumEngine;
    private import InferenceRegion::CategoricalPolicy;
    private import FusedRegionBackend::MassImageQualification;
    private import RegionSelection::CanIssueMassImage;
    private import RegionSelection::LegalTableGather;
    private import RegionSelection::GatheredRowsFit;
    private import RegionSelection::CanOmitSingletonHead;
    private import RegionSelection::HiddenOnlyFeedsProjection;
    private import InferenceRegion::MaskedMassUse;
    private import ClauseResumption::CanAdoptAfterResume;
    private import RankedTokenizerRules::AdmitRankPipeline;
    private import ParkedPrefix::ReusablePromptTokens;
    private import RegionAdmission::PreferSharedTokenizer;

    calc def RankedPromptBoundary {
        return : Boolean;
        item bc : MergeRank { attribute :>> priority = 0; attribute :>> leftId = 98; attribute :>> rightId = 99; attribute :>> outputId = 170; }
        item ab : MergeRank { attribute :>> priority = 1; attribute :>> leftId = 97; attribute :>> rightId = 98; attribute :>> outputId = 171; }
        item abc : MergeRank { attribute :>> priority = 2; attribute :>> leftId = 97; attribute :>> rightId = 170; attribute :>> outputId = 172; }
        item bad : MergeRank { attribute :>> priority = 0; attribute :>> leftId = 171; attribute :>> rightId = 99; attribute :>> outputId = 172; }
        attribute ok : Boolean = AdmitRankPipeline((bc,ab,abc));
        CanResumePlainChunk(ok,true,true,true,true,3,3) and not AdmitRankPipeline((bad,ab)) and
            CanRestartNativeMerge(ok,0,(true,true,false),(true,true,false)) and
            not CanRestartNativeMerge(ok,1,(true,true,false),(true,true,false)) and
            not CanRestartNativeMerge(ok,0,(true,true,false),(true,false,true)) and
            MayLatchPromptCut(4,4,true,true) and not MayLatchPromptCut(3,4,true,true) and
            not MayLatchPromptCut(4,4,true,false) and JoinedPreviousCrew(4,4,true,true,true) and
            not AdmitRankPipeline((ab,bc)) and not CanResumePlainChunk(ok,true,false,true,true,3,3) and
            not CanResumePlainChunk(ok,false,true,true,true,3,3) and not CanResumePlainChunk(ok,true,true,true,true,3,2) and
            ReusablePromptTokens(true,(122,122,171),(122,122,172,55)) == 2 and
            ReusablePromptTokens(true,(122,122,171),(122,122,171,120,55)) == 3 and
            ReusablePromptTokens(true,(122,122,171),(122,122,171)) == 2 and
            ReusablePromptTokens(false,(122,122,171),(122,122,171,120,55)) == 0 and
            PreferSharedTokenizer(ok,true,345,24,320,345) and not PreferSharedTokenizer(ok,true,345,24,321,345) and
            PreferSharedTokenizer(ok,true,138,108,29,138) and not PreferSharedTokenizer(ok,true,138,108,30,138) and
            not PreferSharedTokenizer(ok,false,138,108,0,138) and not PreferSharedTokenizer(ok,true,138,108,1,108)
    }

    action def PreparePrompt {
        doc /* Grant a nursery worker and job-owned scratch against immutable tables. The result must pass AdoptPrompt before it enables prefill or first decode. */
        in activeWorkers : Integer; in ownsEncodeBuffers : Boolean;
        out mayEncode : Boolean = GrantStructuredWorkers(activeWorkers,1,ownsEncodeBuffers);
    }
    calc def AdoptPrompt {
        doc /* Serialized Gerbil actor turn. Freeze the complete ID sequence before the nursery releases its borrow. The actor consumes the matching live encode wait once. The coalescer reads operands from the adopted vector at their original row and position. */
        in item reply : PromptEncodeJob; in item waiting : PromptEncodeJob; in item activeModel : LoadedModelBinding;
        in waitingForEncode : Boolean; in qualifiedProvider : Boolean; in complete : Boolean;
        in ownsThroughFreeze : Boolean; in tokenCount : Integer;
        return : Boolean;
        waitingForEncode and SameLoadedModel(waiting.model,activeModel) and SameEncodeJob(reply,waiting) and
            CompletePromptVector(qualifiedProvider,complete,ownsThroughFreeze,tokenCount)
    }
    calc def PromptOperandMatches {
        in item prompt : FrozenPrompt; in item planned : PromptEncodeJob;
        in residentCount : Integer; in position : Integer; in firstDecode : Boolean; in actualId : Integer;
        return : Boolean;
        if SameEncodeJob(prompt.origin,planned) and
            PromptOperandFits(prompt.ids->SequenceFunctions::size(),residentCount,position,firstDecode)
            ? actualId == prompt.ids#(position+1) else false
    }
    calc def PromptAdmissionBoundary {
        return : Boolean;
        item loaded : LoadedModelBinding {
            attribute :>> graphPlanId = 1; attribute :>> tokenizerDomainId = 2; attribute :>> weightsId = 3;
        }
        item waiting : PromptEncodeJob {
            item :>> model = loaded; attribute :>> inputId = 4; attribute :>> policyId = 5;
            attribute :>> rowId = 0; attribute :>> incarnation = 6; attribute :>> leaseId = 9;
        }
        item old : PromptEncodeJob {
            item :>> model = loaded; attribute :>> inputId = 4; attribute :>> policyId = 5;
            attribute :>> rowId = 0; attribute :>> incarnation = 6; attribute :>> leaseId = 8;
        }
        item vector : FrozenPrompt { item :>> origin = waiting; attribute :>> ids = (7,7,2); }
        AdoptPrompt(waiting,waiting,loaded,true,true,true,true,3) and
            not AdoptPrompt(old,waiting,loaded,true,true,true,true,3) and
            not AdoptPrompt(waiting,waiting,loaded,false,true,true,true,3) and
            not AdoptPrompt(waiting,waiting,loaded,true,true,false,true,3) and
            not AdoptPrompt(waiting,waiting,loaded,true,true,true,false,3) and
            PromptOperandFits(3,0,1,false) and not PromptOperandFits(3,0,2,false) and
            not PromptOperandFits(3,1,2,true) and PromptOperandFits(3,2,2,true) and
            not PromptOperandFits(1,0,0,false) and PromptOperandFits(1,0,0,true) and
            PromptOperandMatches(vector,waiting,0,1,false,7) and PromptOperandMatches(vector,waiting,2,2,true,2) and
            not PromptOperandMatches(vector,old,2,2,true,2) and not PromptOperandMatches(vector,waiting,2,2,true,7)
    }
    action def PrepareStructuredRow {
        in otherWorkers : Integer; in crewWidth : Integer; in shards : Integer; in privateRanges : Boolean; in independentControl : Boolean;
        in freshMaskLeaseHeld : Boolean; in initialFlags : Integer;
        in item requested : StructuredRowKey; in item image : TokenizerImage;
        in physicalRows : Integer; in exactSlotCoverage : Boolean; in scopeRetained : Boolean;
        in promptAndGrammarKnown : Boolean; in hasReservation : Boolean; in sealedOrWriting : Boolean; in freeCells : Integer;
        out issueWorkers : Boolean = freshMaskLeaseHeld and initialFlags == 0 and scopeRetained and CanBindImage(image,requested.maskSource.tokenizerRevision,
            requested.maskSource.emissionContext,physicalRows,exactSlotCoverage) and
            promptAndGrammarKnown and HasChunkCell(hasReservation,sealedOrWriting,freeCells) and
            GrantMaskCrew(otherWorkers,crewWidth,shards,privateRanges,independentControl);
    }
    calc def CanStageThreeRanges {
        in item cost : MaskCrewCost; in width : Integer; in item window : HeadServiceReservation;
        in charged : Integer; in independent : Boolean; in isolated : Boolean; in reservedCalendar : Boolean;
        in visible : Integer; in gap : Integer; in drain : Integer; in pack : Integer; in gpu : Integer; return : Boolean;
        cost.width == width and RegionAdmission::StagedCrewFits(window,charged,width,GrantMaskCrew(charged,width,3,isolated,independent),reservedCalendar,
            ThreeRangeTime(cost),visible,gap,drain,pack,gpu)
    }
    calc def SmallestMaskCrew {
        in item one : MaskCrewCost; in item two : MaskCrewCost; in item three : MaskCrewCost; in item window : HeadServiceReservation;
        in charged : Integer; in independent : Boolean; in isolated : Boolean; in reservedCalendar : Boolean;
        in visible : Integer; in gap : Integer; in drain : Integer; in pack : Integer; in gpu : Integer; return : Integer;
        if CanStageThreeRanges(one,1,window,charged,independent,isolated,reservedCalendar,visible,gap,drain,pack,gpu) ? 1
        else if CanStageThreeRanges(two,2,window,charged,independent,isolated,reservedCalendar,visible,gap,drain,pack,gpu) ? 2
        else if CanStageThreeRanges(three,3,window,charged,independent,isolated,reservedCalendar,visible,gap,drain,pack,gpu) ? 3 else 0
    }
    action def PrepareTimedThreeRangeRow {
        action row : PrepareStructuredRow;
        in item one : MaskCrewCost; in item two : MaskCrewCost; in item three : MaskCrewCost;
        in item window : HeadServiceReservation;
        in visible : Integer; in gap : Integer; in drain : Integer; in pack : Integer; in gpu : Integer;
        in reservedCalendar : Boolean;
        attribute selectedWidth : Integer = SmallestMaskCrew(one,two,three,window,row.otherWorkers,row.independentControl,
            row.privateRanges,reservedCalendar,visible,gap,drain,pack,gpu);
        attribute logicalRanges : Integer = 3;
        bind row.shards = logicalRanges;
        bind row.crewWidth = selectedWidth;
    }
    calc def MayRenewRow {
        doc /* Called for a live adopted predecessor on the protected worker turn. A tentative token carries its own reserved output cell. A sealed predecessor needs its original write drain. Both routes need the previous crew's join and a new feasible grant. */
        in liveAdopted : Boolean; in previousJoined : Boolean; in sealedCut : Boolean;
        in heldCutCredit : Boolean; in originalCutDrained : Boolean; in feasibleGrant : Boolean;
        return : Boolean;
        liveAdopted and previousJoined and feasibleGrant and (if sealedCut ? originalCutDrained else heldCutCredit)
    }
    action def RenewStructuredRow {
        in item predecessor : StructuredRowKey; in item acknowledged : StructuredRowKey;
        in originalScope : Integer; in reportedScope : Integer; in allExited : Boolean; in joinAcknowledged : Boolean;
        in drainReceipt : CutDrainReceipt[0..1];
        in liveAdopted : Boolean; in sealedCut : Boolean;
        in heldCutCredit : Boolean; in feasibleGrant : Boolean;
        attribute joined : Boolean = JoinedPreviousCrew(originalScope,reportedScope,SameStructuredRow(predecessor,acknowledged),allExited,joinAcknowledged);
        attribute drained : Boolean = if drainReceipt->SequenceFunctions::size() == 1 ?
            DrainedOriginalCut(drainReceipt#(1),predecessor.branchId,predecessor.incarnation,predecessor.predecessorStep+1) else false;
        doc /* The writer latches the drain at successful operation retirement. The worker gate samples both receipts in either order. feasibleGrant includes protected worker, state, result, slot and route reservations for the successor. */
        out mayStart : Boolean = MayRenewRow(liveAdopted,joined,sealedCut,heldCutCredit,drained,feasibleGrant);
    }
    calc def RenewalInterval {
        in ownerBudget : Integer; in joinBudget : Integer; in writerBudget : Integer; in gap : Integer;
        return : Integer;
        if ownerBudget < 0 or joinBudget < 0 or writerBudget < 0 or gap <= 0 ? -1
        else (if ownerBudget+writerBudget >= joinBudget ? ownerBudget+writerBudget else joinBudget)+9*gap
    }
    calc def CutRenewalBound {
        doc /* The contract decoder authorizes a cut after the given number of tentative positions and one sealing position. Each tentative position carries its reserved cell across the join. Only the sealing position incurs the writer wait. */
        in tentativeCount : Integer; in ownerBudget : Integer; in joinBudget : Integer;
        in visits : Integer; in gap : Integer; return : Integer;
        if tentativeCount < 0 or visits <= 0 or ownerBudget < 0 or joinBudget < 0 or gap <= 0 ? -1
        else tentativeCount*RenewalInterval(ownerBudget,joinBudget,0,gap) +
            RenewalInterval(ownerBudget,joinBudget,(16*visits+1)*gap,gap)
    }
    calc def StreamRenewalBoundary {
        return : Boolean;
        attribute visits : Integer = WriterVisitBound(12,6,1,2,1);
        attribute flushTicks : Integer = (16*visits+1);
        visits == 3 and WriterVisitBound(0,6,1,0,1) == 1 and WriterVisitBound(13,6,1,2,1) == -1 and
            WriterVisitBound(11,6,1,3,1) == -1 and WriterVisitBound(12,6,1,2,0) == -1 and
            RenewalInterval(89,13,0,1) == 98 and RenewalInterval(89,13,flushTicks,1) == 147 and
            CutRenewalBound(1,89,13,visits,1) == 245 and CutRenewalBound(0,89,13,visits,1) == 147 and
            CutRenewalBound(2,89,13,visits,1) == 343 and CutRenewalBound(1,89,13,-1,1) == -1 and
            RenewalInterval(89,160,flushTicks,1) == 169 and
            JoinedPreviousCrew(2,2,true,true,true) and not JoinedPreviousCrew(2,1,true,true,true) and
            not JoinedPreviousCrew(2,2,false,true,true) and not JoinedPreviousCrew(2,2,true,true,false) and
            MayRenewRow(true,true,false,true,false,true) and MayRenewRow(true,true,true,false,true,true) and
            not MayRenewRow(true,false,true,false,true,true) and not MayRenewRow(true,true,true,true,false,true) and
            not MayRenewRow(true,true,false,false,true,true) and not MayRenewRow(true,true,true,false,true,false)
    }
    calc def TerminalPostBoundary {
        return : Boolean;
        EndFits(10,24) and not EndFits(10,23) and EndFits(0,14) and
            CanBeginEnd(true,0,0,false,true,true) and CanBeginEnd(true,4,4,true,false,true) and
            not CanBeginEnd(true,4,2,false,false,true) and not CanBeginEnd(false,4,4,true,false,true) and
            not CanBeginEnd(true,4,4,true,false,false) and
            NextEndTurn(false,true,false,false) == EndTurn::waitForData and
            NextEndTurn(true,true,false,false) == EndTurn::writeReceipt and
            NextEndTurn(true,true,true,false) == EndTurn::writeDone and
            NextEndTurn(true,false,false,false) == EndTurn::writeDone and
            NextEndTurn(true,true,true,true) == EndTurn::retired and
            MaySettleEndImage(ImageKind::finalReceipt,ImageKind::finalReceipt,true,true,true,true,10,10) and
            not MaySettleEndImage(ImageKind::doneMarker,ImageKind::finalReceipt,true,true,true,true,14,14) and
            MaySettleEndImage(ImageKind::doneMarker,ImageKind::doneMarker,true,true,true,true,14,14) and
            not MaySettleEndImage(ImageKind::doneMarker,ImageKind::doneMarker,true,true,true,true,12,14)
    }
    calc def MaskCrewBoundary {
        item one : MaskCrewCost { attribute :>> width = 1; attribute :>> dispatchDelay = 0;
            attribute :>> firstRange = 5; attribute :>> secondRange = 5; attribute :>> thirdRange = 5; }
        item two : MaskCrewCost { attribute :>> width = 2; attribute :>> dispatchDelay = 0;
            attribute :>> firstRange = 5; attribute :>> secondRange = 5; attribute :>> thirdRange = 5; }
        item three : MaskCrewCost { attribute :>> width = 3; attribute :>> dispatchDelay = 0;
            attribute :>> firstRange = 5; attribute :>> secondRange = 5; attribute :>> thirdRange = 5; }
        item window : HeadServiceReservation {
            attribute :>> wake = 0; attribute :>> actorLag = 8; attribute :>> slotFree = 0; attribute :>> deviceFree = 0;
            attribute :>> olderRetired = 0; attribute :>> adopt = 56; attribute :>> deadline = 89; }
        item later : HeadServiceReservation {
            attribute :>> wake = 0; attribute :>> actorLag = 8; attribute :>> slotFree = 0; attribute :>> deviceFree = 0;
            attribute :>> olderRetired = 0; attribute :>> adopt = 56; attribute :>> deadline = 94; }
        return : Boolean;
        ThreeRangeTime(one) == 15 and ThreeRangeTime(two) == 10 and ThreeRangeTime(three) == 5 and
            SmallestMaskCrew(one,two,three,window,5,true,true,true,0,1,0,4,2) == 2 and
            SmallestMaskCrew(one,two,three,window,5,true,true,true,0,1,-1,4,2) == 0 and
            SmallestMaskCrew(one,two,three,window,5,true,true,true,0,1,4,4,2) == 0 and
            SmallestMaskCrew(one,two,three,window,5,true,true,true,0,1,3,4,2) == 2 and
            SmallestMaskCrew(one,two,three,later,5,true,true,true,0,1,-1,4,2) == 1 and
            SmallestMaskCrew(one,two,three,later,7,true,true,true,0,1,0,4,2) == 0 and
            SmallestMaskCrew(one,two,three,later,5,false,true,true,0,1,0,4,2) == 0 and
            SmallestMaskCrew(one,two,three,later,5,true,true,false,0,1,0,4,2) == 0
    }
    item def SparseHeadEvidence {
        item useFacts : MaskedHeadUses;
        item model : LoadedModelBinding;
        item row : StructuredRowKey;
        attribute requestedHidden : Integer; attribute requestedToken : Integer;
        attribute referenceReduction : Integer; attribute entryReduction : Integer;
        attribute completeColumns : Boolean; item weightRead : ReadQualification;
        attribute weightLeaseHeldThroughFence : Boolean;
        attribute originalMaskReceipts : Boolean; attribute qualifiedBinary : Boolean; attribute binaryId : Integer;
    }
    calc def QualifySparseHead {
        in item evidence : SparseHeadEvidence; in item currentModel : LoadedModelBinding;
        in item currentRow : StructuredRowKey; in activeGraph : Integer; in item headBinary : HeadExecutable;
        return : Boolean;
        evidence.referenceReduction == currentRow.requiredHeadOrder and evidence.entryReduction == headBinary.expressionId and
            evidence.binaryId == headBinary.binaryId and SameLoadedModel(evidence.model,currentModel) and SameStructuredRow(evidence.row,currentRow) and
            LegalSparseHead(evidence.useFacts,activeGraph,evidence.requestedHidden,evidence.requestedToken,
                evidence.referenceReduction,evidence.entryReduction,evidence.completeColumns) and
            ReadableProjection(evidence.useFacts.weight,headBinary.weightView,evidence.weightRead,currentModel.weightsId,
                headBinary.binaryId,evidence.weightLeaseHeldThroughFence) and evidence.originalMaskReceipts and evidence.qualifiedBinary
    }
    calc def RowCanUseHead {
        in item headBinary : HeadExecutable[0..1]; in item sparseProof : SparseHeadEvidence[0..1];
        in item model : LoadedModelBinding; in item currentRow : StructuredRowKey;
        in activeGraph : Integer; in actualRows : Integer; in candidates : Integer;
        return : Boolean;
        headBinary->SequenceFunctions::size() == 1 and
            CoversHeadRow(headBinary,model,actualRows,currentRow.requiredHeadOrder,candidates) and
            (not headBinary.candidateOnly or (sparseProof->SequenceFunctions::size() == 1 and
                QualifySparseHead(sparseProof,model,currentRow,activeGraph,headBinary)))
    }
    item def ProducerSource {
        doc /* On a resident cut the actor holds the immutable view. A graph-input route pins the SSA inputs read by the scheduled body, including inputs to private writes. For a shared fresh result both waits name one version. The original ticket owns its producer writes and retains its backing. The device-order reservation covers all reads through the last consumer. */
        item row : StructuredRowKey; item readView : ExecutionLineage::ProjectionRead;
        attribute inputRevisions : Integer[0..*] ordered nonunique;
        attribute inputsPinned : Boolean; attribute outputReserved : Boolean; attribute immutableReadHeld : Boolean;
    }
    item def ProjectionDemand :> ProducerSource {
        item proof : SparseHeadEvidence;
        attribute ids : Integer[0..*]; attribute exactMaskAdopted : Boolean;
    }
    action def AdmitSharedProjection {
        doc /* The coalescer checks two ready rows before commit. A pre-existing held view goes directly to projection. Deriving a new hidden once requires both waits' input receipts on the loaded SSA prefix. Each candidate list comes from the row's acquired exact mask. Charge the whole binary on the protected peer's calendar. Freeze both logical result ordinals and independent state destinations under the original ticket. */
        in item a : StructuredRowKey; in item b : StructuredRowKey; in item active : LoadedModelBinding;
        in item useA : ProjectionDemand; in item useB : ProjectionDemand;
        in item binary : FusedRegionBackend::SharedProjectionExecutable; in graphRev : Integer;
        in deriveHiddenOnce : Boolean; in item producerGraph : ExecutionLineage::ProducerGraph[0..1];
        in item prices : FusedRegionBackend::ProducerPrices[0..1]; in selected : Integer[0..*];
        in item scratch : HiddenScratch::Reservation[0..1]; in item directory : HiddenScratch::Directory;
        in item original : MetalSubmissionKey;
        in scored : Integer[0..*] ordered nonunique; in separateStateAndCutCredits : Boolean;
        in item window : HeadServiceReservation;
        attribute sourceFits : Boolean = if deriveHiddenOnce ?
            (useA.inputsPinned and useB.inputsPinned and useA.outputReserved and useB.outputReserved and
             scratch->SequenceFunctions::size() == 1 and
             HiddenScratch::CanReserve(scratch,original,useA.readView,binary.headBinary.binaryId,directory) and
             not useA.immutableReadHeld and not useB.immutableReadHeld and prices->SequenceFunctions::size() == 1 and producerGraph->SequenceFunctions::size() == 1 and
             producerGraph.revision == graphRev and (producerGraph.inputs->SequenceFunctions::includes(useA.readView.hiddenPort) or
             selected->SequenceFunctions::includes(useA.readView.hiddenPort)) and
             ExecutionLineage::SameProducerValue(producerGraph,useA.inputRevisions,useB.inputRevisions,useA.readView.hiddenPort,producerGraph.nodes->SequenceFunctions::size()) and
             RegionAdmission::PricedProducerFits(window,binary.headBinary,producerGraph,prices,useA.inputRevisions,useB.inputRevisions,selected))
            else (binary.headBinary.producerCut == FusedRegionBackend::ProducerCut::residentHidden and
             useA.immutableReadHeld and useB.immutableReadHeld and not useA.outputReserved and not useB.outputReserved and
             MeetsHeadReservation(window,binary.headBinary.packBound,binary.headBinary.deviceBound));
        out eligible : Boolean = not SameProgramWait(a,b) and separateStateAndCutCredits and sourceFits and
            SameStructuredRow(useA.row,a) and SameStructuredRow(useB.row,b) and
            useA.exactMaskAdopted and useB.exactMaskAdopted and ExecutionLineage::SameProjectionRead(useA.readView,useB.readView) and
            RegionSelection::MatchesProjectionProducer(useA.readView,useA.proof.useFacts,binary) and
            RegionSelection::MatchesProjectionProducer(useB.readView,useB.proof.useFacts,binary) and
            RowCanUseHead(binary.headBinary,useA.proof,active,a,graphRev,2,useA.ids->SequenceFunctions::size()) and
            RowCanUseHead(binary.headBinary,useB.proof,active,b,graphRev,2,useB.ids->SequenceFunctions::size()) and
            a.selectorPolicyId > 0 and a.selectorPolicyId == b.selectorPolicyId and
            FusedRegionBackend::HeadPolicyFits(binary.headBinary,active,a.selectorPolicyId,binary.headBinary.weightView.rows) and
            FusedRegionBackend::CoversCandidateUnion(useA.ids,useB.ids,scored,binary.headBinary.weightView.rows,binary.unionCapacity);
    }
    action def ChooseProtectedProjection {
        doc /* One coalescer turn. A peer waiting for stream credit supplies no pair proposal. Check B's admitted singleton against the same deadline and current row even when no peer mask exists. */
        in pair : AdmitSharedProjection[0..1];
        in item priority : StructuredRowKey; in item active : LoadedModelBinding; in item window : HeadServiceReservation;
        in item solo : HeadExecutable[0..1]; in item soloProof : SparseHeadEvidence[0..1];
        in item soloGraph : ExecutionLineage::ProducerGraph[0..1]; in item soloPrices : FusedRegionBackend::ProducerPrices[0..1];
        in item soloSource : ProducerSource[0..1];
        in item soloScratch : HiddenScratch::Reservation[0..1]; in item original : MetalSubmissionKey;
        in item directory : HiddenScratch::Directory;
        in freeSlots : Integer; in priorityReady : Boolean; in graphRev : Integer; in countB : Integer; in width : Integer;
        attribute shared : Boolean = pair->SequenceFunctions::size() == 1 and pair.eligible and
            SameStructuredRow(pair.b,priority) and SameLoadedModel(pair.active,active) and pair.window == window and
            (not pair.deriveHiddenOnce or (pair.directory == directory and
                SameMetalSubmission(pair.original.queueInstance,pair.original.slotId,pair.original.submitEpoch,
                    original.queueInstance,original.slotId,original.submitEpoch)));
        attribute singleFits : Boolean = solo->SequenceFunctions::size() == 1 and soloSource->SequenceFunctions::size() == 1 and
            SameStructuredRow(soloSource.row,priority) and priority.selectorPolicyId > 0 and
            FusedRegionBackend::HeadPolicyFits(solo,active,priority.selectorPolicyId,width) and
            RowCanUseHead(solo,soloProof,active,priority,graphRev,1,countB) and
            (if soloSource.immutableReadHeld ? (not soloSource.outputReserved and solo.producerCut == FusedRegionBackend::ProducerCut::residentHidden and
                 SameLoadedModel(soloSource.readView.model,active) and soloSource.readView.expressionId == solo.expressionId and
                 soloSource.readView.weightViewId == solo.weightView.descriptorId and soloSource.readView.columns == solo.weightView.columns and FeasibleProtectedHead(solo,window))
             else (soloSource.inputsPinned and soloSource.outputReserved and soloScratch->SequenceFunctions::size() == 1 and
                 HiddenScratch::CanReserve(soloScratch,original,soloSource.readView,solo.binaryId,directory) and
                 soloGraph->SequenceFunctions::size() == 1 and soloGraph.revision == graphRev and
                 soloPrices->SequenceFunctions::size() == 1 and RegionAdmission::PricedProducerFits(window,solo,soloGraph,soloPrices,
                     soloSource.inputRevisions,(),())));
        out route : HeadPacking = ChooseHeadPacking(freeSlots,priorityReady,shared,priorityReady and singleFits,false);
    }
    calc def PricedLocalCutFits {
        doc /* Apply on an authorized cut of the protected stream. writerQualified binds the progress profile to the original connection, operation and frame. The queue window bounds adoption. The external deadline also covers the writer's reserved visits. */
        in item window : HeadServiceReservation; in item headBinary : HeadExecutable;
        in item graph : ExecutionLineage::ProducerGraph; in item book : FusedRegionBackend::ProducerPrices;
        in left : Integer[0..*] ordered nonunique; in right : Integer[0..*] ordered nonunique; in selected : Integer[0..*];
        in writerQualified : Boolean; in visits : Integer; in gap : Integer; in localDue : Integer; return : Boolean;
        writerQualified and visits > 0 and gap > 0 and window.deadline+(16*visits+1)*gap <= localDue and
            RegionAdmission::PricedProducerFits(window,headBinary,graph,book,left,right,selected)
    }
    calc def ProducerBudgetBoundary {
        return : Boolean;
        item loaded : LoadedModelBinding { attribute :>> graphPlanId = 71; attribute :>> weightsId = 5; attribute :>> tokenizerDomainId = 8; }
        item mix : ExecutionLineage::ProducerNode { attribute :>> resultPort = 4; attribute :>> operands = (1,0); attribute :>> replayable = true; }
        item updateState : ExecutionLineage::ProducerNode { attribute :>> resultPort = 5; attribute :>> operands = (2,1); attribute :>> replayable = false; }
        item hidden : ExecutionLineage::ProducerNode { attribute :>> resultPort = 7; attribute :>> operands = (4,2); attribute :>> replayable = true; }
        item graph : ExecutionLineage::ProducerGraph {
            item :>> model = loaded; attribute :>> revision = 6; attribute :>> inputs = (0,1,2);
            item :>> nodes = (mix,updateState,hidden);
        }
        item firstRate : FusedRegionBackend::ProducerNodePrice { attribute :>> resultPort = 4; attribute :>> pack = (0,0,0,0); attribute :>> gpu = (1,1,0,1); }
        item writeRate : FusedRegionBackend::ProducerNodePrice { attribute :>> resultPort = 5; attribute :>> pack = (0,0,-1,0); attribute :>> gpu = (1,1,-1,1); }
        item hiddenRate : FusedRegionBackend::ProducerNodePrice { attribute :>> resultPort = 7; attribute :>> pack = (0,0,1,0); attribute :>> gpu = (1,1,0,1); }
        item pairBook : FusedRegionBackend::ProducerPrices { item :>> model = loaded; attribute :>> graphRev = 6;
            attribute :>> binaryId = 901; attribute :>> packedRows = 2; item :>> rates = (firstRate,writeRate,hiddenRate); }
        item soloBook : FusedRegionBackend::ProducerPrices { item :>> model = loaded; attribute :>> graphRev = 6;
            attribute :>> binaryId = 902; attribute :>> packedRows = 1; item :>> rates = (firstRate,writeRate,hiddenRate); }
        item fresh : HeadExecutable { item :>> model = loaded; attribute :>> binaryId = 901; attribute :>> packedRows = 2;
            attribute :>> producerCut = FusedRegionBackend::ProducerCut::graphInputs; attribute :>> packBound = 1; attribute :>> deviceBound = 1; }
        item solo : HeadExecutable { item :>> model = loaded; attribute :>> binaryId = 902; attribute :>> packedRows = 1;
            attribute :>> producerCut = FusedRegionBackend::ProducerCut::graphInputs; attribute :>> packBound = 1; attribute :>> deviceBound = 1; }
        item turn : HeadServiceReservation { attribute :>> wake = 5; attribute :>> actorLag = 1; attribute :>> slotFree = 3;
            attribute :>> deviceFree = 5; attribute :>> olderRetired = 9; attribute :>> adopt = 2; attribute :>> deadline = 15; }
        item busy : HeadServiceReservation { attribute :>> wake = 5; attribute :>> actorLag = 1; attribute :>> slotFree = 3;
            attribute :>> deviceFree = 12; attribute :>> olderRetired = 16; attribute :>> adopt = 2; attribute :>> deadline = 18; }
        item calendar : HeadServiceReservation { attribute :>> wake = 5; attribute :>> actorLag = 8; attribute :>> slotFree = 0;
            attribute :>> deviceFree = 0; attribute :>> olderRetired = 0; attribute :>> adopt = 53; attribute :>> deadline = 73; }
        attribute inputs : Integer[3] ordered nonunique = (0,1,2);
        attribute visits : Integer = WriterVisitBound(12,6,1,2,1);
        FusedRegionBackend::ProducerCost(graph,pairBook,inputs,inputs,(4,7),false,1,0) == 1 and
            FusedRegionBackend::ProducerCost(graph,pairBook,inputs,inputs,(4,7),true,1,0) == 4 and
            RegionAdmission::PricedProducerFits(turn,fresh,graph,pairBook,inputs,inputs,(4,7)) and
            not RegionAdmission::PricedProducerFits(turn,fresh,graph,pairBook,inputs,inputs,7) and
            not RegionAdmission::PricedProducerFits(busy,fresh,graph,pairBook,inputs,inputs,(4,7)) and
            RegionAdmission::PricedProducerFits(busy,solo,graph,soloBook,inputs,(),()) and
            not RegionAdmission::PricedProducerFits(turn,solo,graph,pairBook,inputs,(),()) and
            PricedLocalCutFits(calendar,fresh,graph,pairBook,inputs,inputs,(4,7),true,visits,1,122) and
            not PricedLocalCutFits(calendar,fresh,graph,pairBook,inputs,inputs,(4,7),true,visits,1,121) and
            not PricedLocalCutFits(calendar,fresh,graph,pairBook,inputs,inputs,(4,7),false,visits,1,122)
    }
    calc def SharedProjectionBoundary {
        return : Boolean;
        item loaded : LoadedModelBinding { attribute :>> graphPlanId = 2; attribute :>> weightsId = 5; attribute :>> tokenizerDomainId = 8; }
        item producer : ExecutionLineage::ProjectionRead {
            item :>> model = loaded; attribute :>> sharingDomain = 3; attribute :>> producerVersion = 21; attribute :>> allocationId = 8; attribute :>> generation = 5;
            attribute :>> offset = 0; attribute :>> columns = 1; attribute :>> hiddenPort = 7; attribute :>> scorePort = 9;
            attribute :>> weightViewId = 18; attribute :>> expressionId = 1;
        }
        item reused : ExecutionLineage::ProjectionRead {
            item :>> model = loaded; attribute :>> sharingDomain = 3; attribute :>> producerVersion = 21; attribute :>> allocationId = 8; attribute :>> generation = 6;
            attribute :>> offset = 0; attribute :>> columns = 1; attribute :>> hiddenPort = 7; attribute :>> scorePort = 9;
            attribute :>> weightViewId = 18; attribute :>> expressionId = 1;
        }
        item originalKey : MetalSubmissionKey { attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> submitEpoch = 1; }
        item stale : MetalSubmissionKey { attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> submitEpoch = 0; }
        item span : HiddenScratch::DeviceUse { attribute :>> backing = 7; attribute :>> baseCell = 16; attribute :>> count = 4;
            attribute :>> orderScope = 1; attribute :>> firstStore = 0; attribute :>> storesDone = 1;
            attribute :>> firstLoad = 1; attribute :>> loadsDone = 2; }
        item claim : HiddenScratch::Reservation { item :>> ticket = originalKey; item :>> readView = producer; item :>> physical = span;
            attribute :>> cellsPerColumn = 4; attribute :>> binaryId = 901; attribute :>> directoryEpoch = 2; attribute :>> qualified = true; }
        item shortSpan : HiddenScratch::Reservation { item :>> ticket = originalKey; item :>> readView = producer; item :>> physical = span;
            attribute :>> cellsPerColumn = 8; attribute :>> binaryId = 901; attribute :>> directoryEpoch = 2; attribute :>> qualified = true; }
        item free : HiddenScratch::Directory { item :>> others = (); attribute :>> orderEvidence = HiddenScratch::EvidenceKind::certifiedWindows; attribute :>> epoch = 2; attribute :>> coverageChecked = true; }
        item changed : HiddenScratch::Directory { item :>> others = (); attribute :>> orderEvidence = HiddenScratch::EvidenceKind::certifiedWindows; attribute :>> epoch = 3; attribute :>> coverageChecked = true; }
        item conflict : HiddenScratch::Directory { item :>> others = span; attribute :>> orderEvidence = HiddenScratch::EvidenceKind::certifiedWindows; attribute :>> epoch = 2; attribute :>> coverageChecked = true; }
        item unknown : HiddenScratch::Directory { item :>> others = (); attribute :>> orderEvidence = HiddenScratch::EvidenceKind::certifiedWindows; attribute :>> epoch = 2; attribute :>> coverageChecked = false; }
        ExecutionLineage::SameProjectionRead(producer,producer) and not ExecutionLineage::SameProjectionRead(producer,reused) and
            HiddenScratch::CanReserve(claim,originalKey,producer,901,free) and
            FusedRegionBackend::SingleProjectionWork(FusedRegionBackend::HeadLayout::packedRows,1) and
            not FusedRegionBackend::SingleProjectionWork(FusedRegionBackend::HeadLayout::packedRows,2) and
            not FusedRegionBackend::SingleProjectionWork(FusedRegionBackend::HeadLayout::broadcastRows,2) and
            FusedRegionBackend::SingleProjectionWork(FusedRegionBackend::HeadLayout::unionScores,2) and
            not HiddenScratch::CanReserve(shortSpan,originalKey,producer,901,free) and
            not HiddenScratch::CanReserve(claim,originalKey,producer,901,changed) and
            not HiddenScratch::CanReserve(claim,originalKey,producer,901,unknown) and not HiddenScratch::CanReserve(claim,originalKey,producer,901,conflict) and
            not HiddenScratch::CanReserve(claim,stale,producer,901,free) and not HiddenScratch::CanReserve(claim,originalKey,reused,901,free) and
            not HiddenScratch::CanReserve(claim,originalKey,producer,900,free) and
            RegionAdmission::WaveFitsDeadline(5,1,3,5,9,2,5,2,15) and not RegionAdmission::WaveFitsDeadline(6,1,3,5,9,2,5,2,15) and
            RegionAdmission::WaveFitsDeadline(6,1,3,5,9,1,4,2,15) and
            FusedRegionBackend::CoversCandidateUnion((0,1,66,193),(0,1,193),(0,1,66,193),256,4) and
            not FusedRegionBackend::CoversCandidateUnion((0,1,66,193),(0,1,193),(0,1,66,193),256,3) and
            not FusedRegionBackend::CoversCandidateUnion((0,1,66,193),(0,1,193),(0,1,193),256,4) and
            not FusedRegionBackend::CoversCandidateUnion((0,1,66,193),(0,1,193),(0,1,66,193,193),256,5) and
            not FusedRegionBackend::CoversCandidateUnion((0,1,193),(0,1,193),(0,1,66,193),256,4)
    }
    action def IssueStructuredWave {
        in item issuedModel : LoadedModelBinding; in item activeModel : LoadedModelBinding;
        in item compiledFor : StructuredRowKey; in item requested : StructuredRowKey;
        in item headBinary : HeadExecutable; in packedRows : Integer;
        in item issuedMaskCell : MaskCellLease; in item retainedMaskCell : MaskCellLease;
        in previouslyAdoptedCurrentMask : Boolean; in hintTaken : Boolean; in collectionTurn : Integer; in reservedScanTurn : Integer;
        in acquiredFlags : Integer; in shards : Integer; in releaseAcquireQualified : Boolean; in maskLeaseHeld : Boolean;
        in maskWords : Integer; in physicalRows : Integer; in allowedCount : Integer; in allBitsEligible : Boolean; in allEligiblePresent : Boolean;
        in inflight : Integer; in admittedPlan : Boolean; in activeGraph : Integer; in item sparseEvidence : SparseHeadEvidence[0..1]; in selectedHead : GreedyHead; in prefixReady : Boolean; in reservedChunk : Boolean;
        in privateResultAndState : Boolean;
        out eligible : Boolean = AdmitStructuredDecode(inflight,SameLoadedModel(issuedModel,activeModel) and admittedPlan and selectedHead != GreedyHead::decline and
            FusedRegionBackend::HeadPolicyFits(headBinary,activeModel,requested.selectorPolicyId,physicalRows) and
            RowCanUseHead(headBinary,sparseEvidence,activeModel,requested,activeGraph,packedRows,allowedCount) and
            headBinary.candidateOnly == (selectedHead == GreedyHead::sparseGather),prefixReady,
            SameStructuredRow(compiledFor,requested) and UsableGreedyMask(maskWords,physicalRows,allowedCount,allBitsEligible,allEligiblePresent) and
            SameMaskCell(issuedMaskCell,retainedMaskCell) and maskLeaseHeld and
            (previouslyAdoptedCurrentMask or CollectStoredResult(hintTaken,collectionTurn,reservedScanTurn,AcquiredShardMask(acquiredFlags,shards,releaseAcquireQualified))),reservedChunk,privateResultAndState);
        doc /* Row eligibility survives a full queue. CommitPreparedDenseWave checks a late packed copy. CommitDirectDenseWave rechecks the frozen row order and the preparation lease of a directly written slot. */
    }
    action def ReturnCheckedGreedyRow {
        doc /* Read the original frozen table on a successful decode command. A fault in a live row releases its tentative chunk and returns that actor to its sealed frontier. Earlier flushed bytes and the sibling's wait have their own ownership. */
        in item issuedModel : LoadedModelBinding; in item liveModel : LoadedModelBinding;
        in item originalHead : HeadExecutable;
        in item original : StructuredRowKey; in item waiting : StructuredRowKey;
        in item ticket : MetalSubmissionKey; in item retired : MetalSubmissionKey;
        in live : Boolean; in oneShot : Boolean; in successfulDecodeRetirement : Boolean;
        in expectedRows : Integer; in returnedRows : Integer; in ordinal : Integer; in retainedOrdinal : Integer;
        in width : Integer; in allowedCount : Integer; in chosenAllowed : Boolean; in word : Integer;
        attribute owns : Boolean = AdoptProgramRow(SameLoadedModel(issuedModel,liveModel) and SameStructuredRow(original,waiting) and
            original.selectorPolicyId > 0 and FusedRegionBackend::HeadPolicyFits(originalHead,issuedModel,original.selectorPolicyId,width),
            successfulDecodeRetirement and SameMetalSubmission(ticket.queueInstance,ticket.slotId,ticket.submitEpoch,
                retired.queueInstance,retired.slotId,retired.submitEpoch) and retainedOrdinal == ordinal and
            ordinal >= 0 and ordinal < expectedRows,live,oneShot);
        out disposition : GreedyReturn = ClassifyGreedyWord(owns,returnedRows == expectedRows,width,allowedCount,chosenAllowed,word);
        out releaseTentativeCut : Boolean = disposition == GreedyReturn::emptySupport or
            disposition == GreedyReturn::invalidScore or disposition == GreedyReturn::malformed;
        out sendToReviewer : Boolean = disposition == GreedyReturn::reviewToken;
    }
    calc def ChooseRetiredHeadAtVisit {
        doc /* At the first eligible client visit, match the immutable producer receipt and the client's independent post-body state. The turn budget includes a checked miss and same-turn fallback. Protected peer turns, capacity and any absolute deadline have separate reservations. */
        in prior : Integer[0..*]; in fresh : Integer[0..*] ordered; in winner : Integer;
        in item frozen : ExecutionLineage::ProjectionRead; in item live : ExecutionLineage::ProjectionRead;
        in item original : MetalSubmissionKey; in item reported : MetalSubmissionKey;
        in originalOrdinal : Integer; in reportedOrdinal : Integer; in checkedMasks : Boolean;
        in receiptReady : Boolean; in currentWaitAndChild : Boolean; in creditsAndTurn : Boolean;
        in localCost : Integer; in pack : Integer; in gpu : Integer; in soloPack : Integer; in soloGpu : Integer;
        return : SharedAttentionRules::LateGreedy;
        attribute candidate : SharedAttentionRules::LateGreedy = SharedAttentionRules::LateGreedyChoice(prior,fresh,winner,
            ExecutionLineage::SameProjectionRead(frozen,live),checkedMasks,checkedMasks);
        attribute originOK : Boolean = originalOrdinal >= 0 and reportedOrdinal == originalOrdinal and
            MetalRetirement::SameMetalSubmission(original.queueInstance,original.slotId,original.submitEpoch,
                reported.queueInstance,reported.slotId,reported.submitEpoch);
        if not (receiptReady and currentWaitAndChild and creditsAndTurn and originOK) or
            not RegionAdmission::PriceHeadWithoutQueueForecast(candidate == SharedAttentionRules::LateGreedy::returnedId,localCost,pack,gpu,soloPack,soloGpu) ?
            SharedAttentionRules::LateGreedy::ordinary else candidate
    }
    enum def FamilyHeadAction { enum independent; enum localVerdict; enum readSealed; enum joinReplay; enum issueReplay; }
    calc def FamilyHeadVisit {
        doc /* The family actor serializes issue/join/publication in one non-evicted generation. Receipt matches the original successful ticket, ordinal, score policy and support. Each subscriber rechecks its own live child and wait on landing. A pending ticket owns its pins until retirement, including after the last subscriber leaves. */
        in item producer : ExecutionLineage::TerminalCut; in item client : ExecutionLineage::TerminalCut;
        in prior : Integer[0..*]; in winner : Integer; in fresh : Integer[0..*] ordered;
        in checkedReceipt : Boolean; in pureTail : Boolean; in ownLiveChild : Boolean; in booked : Boolean;
        in valueSealed : Boolean; in pinnedRecipe : Boolean; in originalInFlight : Boolean;
        return : FamilyHeadAction;
        if not (checkedReceipt and pureTail and ownLiveChild and booked and ExecutionLineage::SameTerminalCut(producer,client)) ?
            FamilyHeadAction::independent else
        if SharedAttentionRules::MemoWord(prior,winner,fresh) != -3 ? FamilyHeadAction::localVerdict else
        if valueSealed ? FamilyHeadAction::readSealed else if not pinnedRecipe ? FamilyHeadAction::independent else
        if originalInFlight ? FamilyHeadAction::joinReplay else FamilyHeadAction::issueReplay
    }
    calc def AdmitRankTransfer {
        in dictionary : Integer[0..*] ordered; in upper : Integer[0..*] ordered;
        in width : Integer; in format : FusedRegionBackend::GreedyWordFormat; in qualified : Boolean; in sameRead : Boolean;
        in checkedTokenOnly : Boolean; in upperSound : Boolean; in bookedThroughRetirement : Boolean;
        in base : Integer; in source : Integer; in scratch : Integer; in saved : Integer;
        in peerPeak : Integer; in cap : Integer; return : Boolean;
        FusedRegionBackend::CanEncodeRankedWord(format,dictionary->SequenceFunctions::size(),qualified) and
            SharedAttentionRules::CoveredByRankedWord(dictionary,upper,width,checkedTokenOnly,upperSound,sameRead) and
            bookedThroughRetirement and RegionAdmission::FitsRankTransfer(base,source,scratch,saved,peerPeak,cap)
    }
    calc def CanConsumeGuardPair {
        doc /* The typed return is qualified and comes from the original row ordinal and ticket. The consuming actor still owns its child, wait, and stream credit. completeSyntax attests the full original-ID and byte-transition read set. */
        in item source : ExecutionLineage::TerminalCut; in item current : ExecutionLineage::TerminalCut;
        in item issued : ClauseReads::TerminalGuardPlan; in item rule : ClauseReads::TerminalGuardPlan;
        in item oldSyntax : ClauseReads::MaskDependencies; in item newSyntax : ClauseReads::MaskDependencies;
        in oldDomain : Integer; in newDomain : Integer; in oldByteReads : Integer; in newByteReads : Integer;
        in n : Integer; in m : Integer; in format : FusedRegionBackend::GreedyWordFormat;
        in completeSyntax : Boolean; in boundReturn : Boolean; in checkedGreedy : Boolean; in liveOwnerAndCredit : Boolean; return : Boolean;
        ExecutionLineage::SameTerminalCut(source,current) and SharedAttentionRules::SameGuardClasses(issued,rule) and
            ClauseReads::CanShareSyntax(oldSyntax,newSyntax,oldDomain,newDomain,oldByteReads,newByteReads,completeSyntax) and
            FusedRegionBackend::CanEncodeGuardPair(format,n,m,boundReturn) and checkedGreedy and liveOwnerAndCredit
    }
    calc def GuardPairCanIssue {
        doc /* The originally qualified gather covers both disjoint nonempty classes. The publisher books construction including dictionary, two reductions, packing and original retirement before the peer grant. base includes the immutable ordered dictionaries and all common leases. Evaluate each physical pool at allocator granularity. */
        in bothFunded : Boolean; in producerStart : Integer; in producerBound : Integer; in peerGrant : Integer;
        in base : Integer; in source : Integer; in scratch : Integer; in peerPeak : Integer; in capacity : Integer;
        return : Boolean;
        bothFunded and producerStart >= 0 and producerBound >= 0 and producerStart+producerBound <= peerGrant and
            RegionAdmission::FitsRankTransfer(base,source,scratch,1,peerPeak,capacity)
    }
    calc def GuardPairBoundary {
        return : Boolean;
        item load : LoadedModelBinding { attribute :>> graphPlanId=4; attribute :>> tokenizerDomainId=8; attribute :>> weightsId=5; }
        item cut : ExecutionLineage::TerminalCut { item :>> model=load; attribute :>> domain=3; attribute :>> region=9;
            attribute :>> position=1; attribute :>> residualValue=6; attribute :>> visibleState=7; }
        item appended : ExecutionLineage::TerminalCut { item :>> model=load; attribute :>> domain=3; attribute :>> region=9;
            attribute :>> position=2; attribute :>> residualValue=6; attribute :>> visibleState=8; }
        item a : ClauseReads::MaskDependencies { attribute :>> tokenizerRevision=1; attribute :>> emissionContext=4;
            attribute :>> grammarRevision=3; attribute :>> lrState=0; attribute :>> factRevision=5; }
        item b : ClauseReads::MaskDependencies { attribute :>> tokenizerRevision=1; attribute :>> emissionContext=4;
            attribute :>> grammarRevision=3; attribute :>> lrState=0; attribute :>> factRevision=6; }
        item rule : ClauseReads::TerminalGuardPlan { attribute :>> form=ClauseReads::TerminalGuardForm::twoWholeClasses;
            attribute :>> terminalProgram=1; attribute :>> orderedClasses=8; }
        item splitRule : ClauseReads::TerminalGuardPlan { attribute :>> form=ClauseReads::TerminalGuardForm::perToken;
            attribute :>> terminalProgram=2; attribute :>> orderedClasses=8; }
        attribute fmt : FusedRegionBackend::GreedyWordFormat = FusedRegionBackend::GreedyWordFormat::guardedPair;
        FusedRegionBackend::GuardPairStates(16,16) == 545 and GuardPairCanIssue(true,2,5,7,39,4,2,12,52) and
            not GuardPairCanIssue(true,2,6,7,39,4,2,12,52) and not GuardPairCanIssue(false,2,5,7,39,4,2,12,52) and
            not RegionAdmission::FitsRankTransfer(39,4,2,2,12,52) and
            CanConsumeGuardPair(cut,cut,rule,rule,a,b,256,256,0,0,16,16,fmt,true,true,true,true) and
            not CanConsumeGuardPair(cut,appended,rule,rule,a,b,256,256,0,0,16,16,fmt,true,true,true,true) and
            not CanConsumeGuardPair(cut,cut,rule,splitRule,a,b,256,256,0,0,16,16,fmt,true,true,true,true) and
            not CanConsumeGuardPair(cut,cut,rule,rule,a,b,256,256,5,6,16,16,fmt,true,true,true,true) and
            not CanConsumeGuardPair(cut,cut,rule,rule,a,b,256,256,0,0,16,16,fmt,true,true,true,false) and
            not CanConsumeGuardPair(cut,cut,rule,rule,a,b,256,256,0,0,16,16,fmt,false,true,true,true) and
            not FusedRegionBackend::CanEncodeGuardPair(fmt,32768,32768,true) and
            FusedRegionBackend::CanEncodeGuardPair(FusedRegionBackend::GreedyWordFormat::guardedFields,16,16,true) and
            FusedRegionBackend::CanEncodeGuardPair(fmt,16384,32768,true) and
            not FusedRegionBackend::CanEncodeGuardPair(FusedRegionBackend::GreedyWordFormat::guardedFields,16384,32768,true)
    }
    calc def RankedPeerBoundary {
        return : Boolean;
        attribute kind : FusedRegionBackend::GreedyWordFormat = FusedRegionBackend::GreedyWordFormat::orderedCleanSubset;
        AdmitRankTransfer((193,1,66),(1,66),256,kind,true,true,true,true,true,12,4,2,1,10,23) and
        not AdmitRankTransfer((193,1,66),(1),193,kind,true,true,true,true,true,12,4,2,1,10,23) and
        not AdmitRankTransfer((193,1,66),(2),256,kind,true,true,true,true,true,12,4,2,1,10,23) and
        not AdmitRankTransfer((193,1,66),(1),256,FusedRegionBackend::GreedyWordFormat::signedTokenId,true,true,true,true,true,12,4,2,1,10,23) and
        not RegionAdmission::FitsRankTransfer(12,8,3,1,1,23) and
        not RegionAdmission::FitsRankTransfer(12,4,0,3,10,23) and
        RegionAdmission::RankedPeerRowsFit(23,8,1,9,12,4,2,1,9,23) and
        not RegionAdmission::RankedPeerRowsFit(23,8,1,10,12,4,2,1,9,23) and
        FusedRegionBackend::RankedWordStates(3) == 16 and FusedRegionBackend::RankedWordStates(12) == 1302061345 and
        FusedRegionBackend::RankedWordStates(13) > 2147483648
    }
    calc def TerminalFamilyBoundary {
        return : Boolean;
        item loaded : LoadedModelBinding { attribute :>> graphPlanId = 4; attribute :>> tokenizerDomainId = 8; attribute :>> weightsId = 5; }
        item cut : ExecutionLineage::TerminalCut { item :>> model = loaded; attribute :>> domain = 3; attribute :>> region = 9;
            attribute :>> position = 1; attribute :>> residualValue = 6; attribute :>> visibleState = 7; }
        item other : ExecutionLineage::TerminalCut { item :>> model = loaded; attribute :>> domain = 3; attribute :>> region = 9;
            attribute :>> position = 1; attribute :>> residualValue = 6; attribute :>> visibleState = 8; }
        item singleton : SharedAttentionRules::CompletedMask { attribute :>> ids = (1); }
        item unseen : SharedAttentionRules::CompletedMask { attribute :>> ids = (2); }
        SharedAttentionRules::MayDropHeadBackup((0,1),0,singleton,true) and
        CanLandFamilyNotice(30,30,5,5,true,true,true,true,false) and
        not CanLandFamilyNotice(30,30,7,5,true,true,true,true,false) and
        not CanLandFamilyNotice(30,30,5,5,true,false,true,true,false) and
        SharedAttentionRules::CoveredMaskInterval((0,1,2),0,(0),(0,1,2),true) and
        SharedAttentionRules::CoveredMaskInterval((0,1,2),0,(),(0,2),true) and
        not SharedAttentionRules::CoveredMaskInterval((0,1,2),0,(),(0,1,2),true) and
        not SharedAttentionRules::MayDropHeadBackup((0,1),0,(singleton,unseen),true) and
        FamilyHeadVisit(cut,cut,(0,1),0,(1),true,true,true,true,false,false,false) == FamilyHeadAction::localVerdict and
        FamilyHeadVisit(cut,cut,(0,1),0,(0,2),true,true,true,true,false,true,false) == FamilyHeadAction::issueReplay and
        FamilyHeadVisit(cut,cut,(0,1),0,(0,2),true,true,true,true,false,true,true) == FamilyHeadAction::joinReplay and
        FamilyHeadVisit(cut,cut,(0,1),0,(0,2),true,true,true,true,true,false,false) == FamilyHeadAction::readSealed and
        FamilyHeadVisit(cut,other,(0,1),0,(1),true,true,true,true,true,false,false) == FamilyHeadAction::independent and
        FamilyHeadVisit(cut,cut,(0,1),0,(1),true,true,false,true,true,false,false) == FamilyHeadAction::independent
    }
    calc def LateMaskBoundary {
        return : Boolean;
        item loaded : LoadedModelBinding { attribute :>> graphPlanId = 4; attribute :>> tokenizerDomainId = 8; attribute :>> weightsId = 5; }
        item readView : ExecutionLineage::ProjectionRead {
            item :>> model = loaded; attribute :>> sharingDomain = 3; attribute :>> producerVersion = 7; attribute :>> allocationId = 2;
            attribute :>> generation = 4; attribute :>> offset = 0; attribute :>> columns = 1; attribute :>> hiddenPort = 7;
            attribute :>> scorePort = 19; attribute :>> weightViewId = 5; attribute :>> expressionId = 18; }
        attribute same : Boolean = ExecutionLineage::SameProjectionRead(readView,readView);
        item origin : MetalSubmissionKey { attribute :>> queueInstance = 3; attribute :>> slotId = 0; attribute :>> submitEpoch = 7; }
        item nextTicket : MetalSubmissionKey { attribute :>> queueInstance = 3; attribute :>> slotId = 0; attribute :>> submitEpoch = 8; }
        ChooseRetiredHeadAtVisit((0,1,66,193),(0,1,193),193,readView,readView,origin,origin,0,0,true,true,true,true,3,3,2,2,4) == SharedAttentionRules::LateGreedy::returnedId and
        ChooseRetiredHeadAtVisit((0,1,193),(0,1,66,193),193,readView,readView,origin,origin,0,0,true,true,true,true,3,3,2,2,4) == SharedAttentionRules::LateGreedy::residual and
        ChooseRetiredHeadAtVisit((0,1,66,193),(0,1,193),193,readView,readView,origin,nextTicket,0,0,true,true,true,true,3,3,2,2,4) == SharedAttentionRules::LateGreedy::ordinary and
        ChooseRetiredHeadAtVisit((0,1,66,193),(0,1,193),193,readView,readView,origin,origin,0,1,true,true,true,true,3,3,2,2,4) == SharedAttentionRules::LateGreedy::ordinary and
        SharedAttentionRules::LateGreedyChoice((0,1,66,193),(0,1,193),193,same,true,true) == SharedAttentionRules::LateGreedy::returnedId and
        SharedAttentionRules::LateGreedyChoice((0,1,193),(0,1,66,193),193,same,true,true) == SharedAttentionRules::LateGreedy::residual and
        SharedAttentionRules::LateGreedyChoice((0,1,66,193),(0,1,193),66,same,true,true) == SharedAttentionRules::LateGreedy::ordinary and
        SharedAttentionRules::LateGreedyChoice((0,1,193),(0,1,193),-2,same,true,true) == SharedAttentionRules::LateGreedy::ordinary and
        SharedAttentionRules::LateGreedyChoice((0,1,193),(0,1,193),193,same,false,true) == SharedAttentionRules::LateGreedy::ordinary and
        RegionAdmission::PriceHeadWithoutQueueForecast(true,3,3,2,2,4) and
        RegionAdmission::PriceHeadWithoutQueueForecast(false,3,3,2,2,4) and
        not RegionAdmission::PriceHeadWithoutQueueForecast(false,3,1,5,2,4) and
        not RegionAdmission::PriceHeadWithoutQueueForecast(true,7,3,2,2,4)
    }
    calc def CheckedScoreBoundary {
        return : Boolean;
        item loaded : LoadedModelBinding { attribute :>> graphPlanId = 4; attribute :>> tokenizerDomainId = 6; attribute :>> weightsId = 7; }
        item fineTuned : LoadedModelBinding { attribute :>> graphPlanId = 4; attribute :>> tokenizerDomainId = 6; attribute :>> weightsId = 12; }
        item requiredPolicy : InferenceRegion::CheckedBinary32Greedy { attribute :>> policyId = 15; }
        item proof : FusedRegionBackend::CheckedScoreReduction {
            attribute :>> binaryId = 8; attribute :>> policyId = 15;
            attribute :>> rawClassification = true; attribute :>> qualifiedMerge = true; attribute :>> signedWordPerRow = true;
        }
        item before : HeadExecutable { item :>> model = loaded; item :>> scoreReduction = proof; attribute :>> binaryId = 8; }
        item rebound : HeadExecutable { item :>> model = fineTuned; item :>> scoreReduction = proof; attribute :>> binaryId = 8; }
        item plain : HeadExecutable { item :>> model = fineTuned; item :>> scoreReduction = (); attribute :>> binaryId = 5; }
        item otherBinary : HeadExecutable { item :>> model = fineTuned; item :>> scoreReduction = proof; attribute :>> binaryId = 9; }
        FusedRegionBackend::HeadPolicyFits(before,loaded,requiredPolicy.policyId,2147483648) and
            FusedRegionBackend::HeadPolicyFits(rebound,fineTuned,requiredPolicy.policyId,4) and
            FusedRegionBackend::HeadPolicyFits(plain,fineTuned,0,4) and
            not FusedRegionBackend::HeadPolicyFits(plain,fineTuned,requiredPolicy.policyId,4) and
            not FusedRegionBackend::HeadPolicyFits(before,fineTuned,requiredPolicy.policyId,4) and
            not FusedRegionBackend::HeadPolicyFits(otherBinary,fineTuned,requiredPolicy.policyId,4) and
            not FusedRegionBackend::HeadPolicyFits(rebound,fineTuned,16,4) and
            not FusedRegionBackend::HeadPolicyFits(rebound,fineTuned,0,4) and
            not FusedRegionBackend::HeadPolicyFits(before,loaded,requiredPolicy.policyId,2147483649) and
            ClassifyGreedyWord(true,true,2147483648,1,true,2147483647) == GreedyReturn::reviewToken and
            ClassifyGreedyWord(true,true,4,1,true,0) == GreedyReturn::reviewToken and
            ClassifyGreedyWord(true,true,4,1,false,-2) == GreedyReturn::invalidScore and
            ClassifyGreedyWord(true,true,4,0,false,-1) == GreedyReturn::emptySupport and
            ClassifyGreedyWord(true,true,4,1,false,-1) == GreedyReturn::malformed and
            ClassifyGreedyWord(true,true,4,1,false,0) == GreedyReturn::malformed and
            ClassifyGreedyWord(true,false,4,1,true,0) == GreedyReturn::malformed and
            ClassifyGreedyWord(false,false,4,1,false,-2) == GreedyReturn::discard
    }
    item def DenseRowCopy {
        item copiedFor : StructuredRowKey;
        item submission : MetalSubmissionKey;
        attribute ordinal : Integer; attribute sourceWords : Integer; attribute destinationWord : Integer;
        attribute copiedWords : Integer; attribute hasMask : Boolean;
        attribute wordsResource : Integer; attribute flagsResource : Integer;
        attribute sourceLeaseHeldThroughCopy : Boolean;
        attribute readerOrderedAfterAcquire : Boolean;
    }
    calc def CommitPreparedDenseWave {
        doc /* The ordered table contains the dense rows admitted by IssueStructuredWave. Each witness records a completed copy and flag store before commit. Metal binds the named resources on the same device. Allocate disjoint resources for concurrently live slots. */
        in item table : StructuredRowKey[1..*] ordered;
        in item copies : DenseRowCopy[0..*] ordered; in item image : DenseSlotBinding;
        in item reserved : MetalSubmissionKey; in admittedVocab : Integer;
        return : Boolean;
        attribute rows : Integer = table->SequenceFunctions::size();
        image.vocabRows == admittedVocab and SameMetalSubmission(reserved.queueInstance,reserved.slotId,reserved.submitEpoch,
            image.submission.queueInstance,image.submission.slotId,image.submission.submitEpoch) and
            DenseSlotFits(rows,image.vocabRows,image.strideWords,image.wordsBytes,image.flagsBytes) and
            image.sharedStorage and image.exclusiveUntilRetirement and image.wordsResource != image.flagsResource and
            copies->SequenceFunctions::size() == rows and (1..rows)->ControlFunctions::forAll { in i : Integer;
                item c : DenseRowCopy = copies#(i);
                c.ordinal == i-1 and DenseCopyFits(c.ordinal,rows,image.strideWords,c.sourceWords,c.destinationWord,c.copiedWords,c.hasMask) and
                    SameStructuredRow(c.copiedFor,table#(i)) and c.sourceLeaseHeldThroughCopy and c.readerOrderedAfterAcquire and
                    SameMetalSubmission(c.submission.queueInstance,c.submission.slotId,c.submission.submitEpoch,
                        image.submission.queueInstance,image.submission.slotId,image.submission.submitEpoch) and
                    c.wordsResource == image.wordsResource and c.flagsResource == image.flagsResource
            }
    }
    item def DirectRowPublication {
        item lease : MaskPreparationKey; item grantedFor : StructuredRowKey;
        attribute spanWords : Integer; attribute firstWords : Integer[1..*] ordered nonunique;
        attribute storedWords : Integer[1..*] ordered nonunique; attribute issuedOrdinal : Integer;
        attribute acquiredFlags : Integer; attribute releaseChainQualified : Boolean;
        attribute submitReadsOrdered : Boolean; attribute allFinalWordsIncludingZero : Boolean;
        attribute hasMask : Boolean;
    }
    calc def CommitDirectDenseWave {
        doc /* Freeze the slot, row order, plan and dense binary before the nursery writes. Recheck the ordinary row eligibility at commit. A protected singleton also owns the next commit turn. The fence takes custody only after all workers' last physical accesses. */
        in item admitted : StructuredRowKey[1..*] ordered; in item reports : DirectRowPublication[1..*] ordered;
        in item held : MaskPreparationKey; in item image : DenseSlotBinding;
        in admittedVocab : Integer; in preparedBinary : Integer; in item currentHead : HeadExecutable;
        in ownsCommitTurn : Boolean; in lastCommitted : Integer; in outstandingWriters : Integer;
        return : Boolean;
        attribute rows : Integer = admitted->SequenceFunctions::size();
        ownsCommitTurn and outstandingWriters == 0 and preparedBinary == currentHead.binaryId and
          not currentHead.candidateOnly and currentHead.packedRows == rows and
          image.vocabRows == admittedVocab and DenseSlotFits(rows,image.vocabRows,image.strideWords,image.wordsBytes,image.flagsBytes) and
          CanTransferPreparation(held,image,lastCommitted) and reports->SequenceFunctions::size() == rows and
          (1..rows)->ControlFunctions::forAll { in i : Integer;
            item r : DirectRowPublication = reports#(i);
            SamePreparation(r.lease,held) and SameStructuredRow(r.grantedFor,admitted#(i)) and r.issuedOrdinal == i-1 and
              r.hasMask and r.submitReadsOrdered and r.allFinalWordsIncludingZero and
              AcquiredShardMask(r.acquiredFlags,r.firstWords->SequenceFunctions::size(),r.releaseChainQualified) and
              CompleteShardRanges(r.issuedOrdinal,image.strideWords,r.spanWords,r.firstWords,r.storedWords)
          }
    }
    calc def PeerMaskFallback {
        doc /* Compute before granting a peer the other whole slot. Hold the surviving singleton's row, slot offer, recipe, worker/stream credits and commit turn. The original owner can withdraw this offer before grant. After grant it revokes the exact preparation and drains outstanding CPU borrows. An unrelated preparation may remain parked through its own safe point. */
        in foreignWorkers : Integer; in peerWorkers : Integer; in ownWorkers : Integer; in otherSlot : Integer;
        in ready : Integer; in deviceFree : Integer; in olderRetired : Integer; in gap : Integer; in deadline : Integer;
        in directQualified : Boolean; in item directCost : MaskServiceCost; in item stageCost : MaskServiceCost;
        return : MaskPlacement;
        if gap <= 0 or foreignWorkers < 0 or peerWorkers <= 0 ? MaskPlacement::defer else
          ChooseMaskPlacement(ready,-1,otherSlot,deviceFree,olderRetired,8*gap,deadline,
            GrantStructuredWorkers(foreignWorkers+peerWorkers,ownWorkers,true),directQualified,directCost,stageCost)
    }
    action def RetainStructuredRow {
        doc /* On the FIFO head's authentic completion the queue transfers each row's binding and output to its pre-reserved cell. The slot is then reusable while workers check the retained rows. A failed command also retires but produces no successful row. */
        in headOfQueue : Boolean; in originalFenceAccepted : Boolean; in success : Boolean;
        in reservedRowCell : Boolean;
        out retire : Boolean = headOfQueue and originalFenceAccepted;
        out storedSuccessfulRow : Boolean = retire and success and reservedRowCell;
    }
    action def ResolveStructuredCut {
        in item issuedModel : LoadedModelBinding; in item activeModel : LoadedModelBinding;
        in storedSuccessfulRow : Boolean; in item originalRow : StructuredRowKey; in item currentRow : StructuredRowKey;
        in retainedQueue : Integer; in retainedSlot : Integer; in retainedEpoch : Integer; in retainedOrdinal : Integer;
        in workerQueue : Integer; in workerSlot : Integer; in workerEpoch : Integer; in workerOrdinal : Integer;
        in scopedImageGeneration : Integer; in reviewerImageGeneration : Integer;
        in liveOwner : Boolean; in oneShot : Boolean;
        in chunkHeld : Boolean; in atCut : Boolean; in retainedToken : Integer;
        in item review : TokenPieceReview; in sealedCheckpoint : Integer; in stagedBytes : Integer; in payloadLimit : Integer;
        out ownsReview : Boolean = AdoptProgramRow(SameLoadedModel(issuedModel,activeModel) and SameStructuredRow(originalRow,currentRow),storedSuccessfulRow and
            SameMetalSubmission(workerQueue,workerSlot,workerEpoch,retainedQueue,retainedSlot,retainedEpoch) and
            workerOrdinal == retainedOrdinal and reviewerImageGeneration == scopedImageGeneration and
            SamePieceInput(review,retainedToken,currentRow.maskSource.lrState),liveOwner,oneShot);
        out adopt : Boolean = ownsReview and chunkHeld and CanStagePiece(review,stagedBytes,payloadLimit,atCut);
        out rollBackCut : Boolean = ownsReview and chunkHeld and not adopt;
        out seal : Boolean = MaySealChunk(liveOwner,adopt,chunkHeld,atCut,review.permitsCut);
        out liveCheckpoint : Integer = if adopt ? review.successor else if rollBackCut ? sealedCheckpoint else currentRow.maskSource.lrState;
        out nextSealedCheckpoint : Integer = if seal ? liveCheckpoint else sealedCheckpoint;
    }
    action def ReviewCheckedGreedyCut {
        doc /* The submit table freezes the original row, consumed operand and child destination together. Its authentic retirement retains both projections through the actor turn. The actor rechecks the wait after worker review and installs the next pending ID and state version together. */
        action returned : ReturnCheckedGreedyRow;
        action cut : ResolveStructuredCut;
        in item expectedChild : MetalRetirement::DecodeStateLease;
        in item actualChild : MetalRetirement::DecodeStateLease;
        in item reportedChildRow : StructuredRowKey;
        in childRows : Integer; in retainedThroughReview : Boolean;
        bind expectedChild.ticket = returned.ticket;
        bind expectedChild.ordinal = returned.ordinal;
        attribute pairReady : Boolean = returned.sendToReviewer and
            CanPairDecodeState(expectedChild,actualChild,SameStructuredRow(returned.original,reportedChildRow),
                returned.expectedRows,childRows,retainedThroughReview);
        bind cut.storedSuccessfulRow = pairReady;
        bind cut.retainedToken = returned.word;
        bind cut.issuedModel = returned.issuedModel;
        bind cut.originalRow = returned.original;
        bind cut.retainedQueue = returned.ticket.queueInstance;
        bind cut.retainedSlot = returned.ticket.slotId;
        bind cut.retainedEpoch = returned.ticket.submitEpoch;
        bind cut.retainedOrdinal = returned.ordinal;
        out installTokenAndState : Boolean = cut.adopt;
    }
    calc def CanPairDecodeState {
        in item expected : MetalRetirement::DecodeStateLease; in item actual : MetalRetirement::DecodeStateLease;
        in sameIssuedRow : Boolean; in issuedRows : Integer; in returnedRows : Integer; in retained : Boolean;
        return : Boolean;
        retained and sameIssuedRow and issuedRows == returnedRows and expected.ordinal < issuedRows and
            MetalRetirement::SameDecodeStateLease(expected,actual)
    }
    calc def CanInstallSealedRecovery {
        in item saved : SealedDecodeMark; in item currentSeal : SealedDecodeMark; in item material : SealedDecodeMark;
        in item original : ProgramWait; in item recovery : ProgramWait; in item current : ProgramWait;
        in originalRevoked : Boolean; in stateQualified : Boolean; in credit : Boolean; in live : Boolean; in wonPermit : Boolean;
        return : Boolean;
        originalRevoked and SameSealedMark(saved,currentSeal) and SameSealedMark(saved,material) and
            BranchIdentity::SameBranchInstance(saved.branchId,saved.incarnation,original.branchId,original.incarnation) and
            BranchIdentity::SameBranchInstance(saved.branchId,saved.incarnation,recovery.branchId,recovery.incarnation) and
            recovery.programId == original.programId and recovery.waitId != original.waitId and
            SameProgramWait(recovery,current) and stateQualified and credit and live and wonPermit
    }
    action def RecoverRejectedGreedyCut {
        doc /* The failed private cut revokes the original wait immediately. Model-state custody may return an independently recovered image later. The branch actor installs it only into its own fresh live recovery wait. The writer retains its separate credit until settlement. */
        action verdict : ReviewCheckedGreedyCut;
        in item saved : SealedDecodeMark; in item currentSeal : SealedDecodeMark; in item material : SealedDecodeMark;
        in item recoveryWait : ProgramWait; in item currentWait : ProgramWait;
        in sameCertifiedState : Boolean; in cutCreditAvailable : Boolean; in recoveryLive : Boolean; in wonPermit : Boolean;
        out revokeOriginal : Boolean = verdict.cut.rollBackCut;
        out install : Boolean = saved.parser == verdict.cut.sealedCheckpoint and SameLoadedModel(saved.model,verdict.cut.activeModel) and
            CanInstallSealedRecovery(saved,currentSeal,material,verdict.cut.currentRow,recoveryWait,currentWait,
                revokeOriginal,sameCertifiedState,cutCreditAvailable,recoveryLive,wonPermit);
    }
    action def AdmitPrivateReplay {
        doc /* A's replay and B's protected singleton are separate submissions. POO binds B's tokenizer descriptor and source snapshot. Ascent supplies entries in policy order after graph and effect qualification for this row. The owner retains the first-match entries and the row together when issuing A. */
        in item loaded : LoadedModelBinding; in item recipeFor : LoadedModelBinding;
        in qualifiedSlice : Boolean; in replaySlotAndPeerTurn : Boolean; in privateLeasesLive : Boolean;
        in count : Integer; in remaining : Integer; in item window : RegionAdmission::ReplayServiceWindow;
        in item peerLoad : LoadedModelBinding; in item evidenceLoad : LoadedModelBinding;
        in item currentRow : StructuredRowKey; in item evidenceRow : StructuredRowKey;
        in entries : HeadExecutable[0..*] ordered nonunique; in peerCutCredit : Boolean; in peerScanArmed : Boolean;
        in item image : TokenizerImage; in exactSlotCoverage : Boolean; in vocab : Integer;
        in maskPublished : Boolean; in maskWords : Integer; in allowedCount : Integer;
        in allBitsEligible : Boolean; in allEligiblePresent : Boolean;
        in item witness : TokenPieceReview[0..1]; in mappedContent : Boolean;
        out item retained : RegionAdmission::PeerHeadReservation[0..1];
        attribute supportKnown : Boolean = if maskPublished ?
            UsableGreedyMask(maskWords,vocab,allowedCount,allBitsEligible,allEligiblePresent)
            else peerScanArmed and witness->SequenceFunctions::size() == 1 and mappedContent and
                witness.tokenId >= 0 and witness.tokenId < vocab and witness.completePieceAccepted and
                witness.predecessor == currentRow.maskSource.lrState;
        out issue : Boolean = SameLoadedModel(loaded,recipeFor) and qualifiedSlice and replaySlotAndPeerTurn and
            privateLeasesLive and peerCutCredit and supportKnown and count > 0 and count <= remaining and
            SameLoadedModel(peerLoad,evidenceLoad) and SameStructuredRow(currentRow,evidenceRow) and currentRow.executablePlan == peerLoad.graphPlanId and
            CanBindImage(image,currentRow.maskSource.tokenizerRevision,currentRow.maskSource.emissionContext,vocab,exactSlotCoverage) and
            RegionAdmission::ReplayCatalogFits(entries,peerLoad,currentRow.requiredHeadOrder,currentRow.selectorPolicyId,
                vocab,if maskPublished ? allowedCount else 1,if maskPublished ? allowedCount else vocab,maskPublished,window);
        assert constraint { (retained->SequenceFunctions::size() == 1) == issue }
        assert constraint { not issue or (retained.row == currentRow and retained.model == peerLoad and
            retained.catalog == entries and retained.physicalRows == vocab and
            retained.low == (if maskPublished ? allowedCount else 1) and retained.high == (if maskPublished ? allowedCount else vocab)) }
    }
    action def UseReservedSingleton {
        doc /* At the owner turn the retained capability belongs to the original row and load. On submission the command takes the chosen executable and the row reservation is spent. Revoking this wait releases its reservation. A's device borrows follow its own ticket. */
        in item held : RegionAdmission::PeerHeadReservation; in item live : StructuredRowKey; in item active : LoadedModelBinding;
        in count : Integer; in heldForWait : Boolean; in currentMaskAdopted : Boolean;
        out chosenIndex : Integer = if heldForWait and currentMaskAdopted and SameStructuredRow(held.row,live) and
            SameLoadedModel(held.model,active) and 1 <= held.low and held.low <= count and count <= held.high and
            held.high <= held.physicalRows ? RegionSelection::FirstSingletonEntry(held.catalog,active,
                live.requiredHeadOrder,live.selectorPolicyId,held.physicalRows,count,1) else 0;
    }
    enum def ReplayDisposition { enum hold; enum releaseOnly; enum advanceAndRelease; }
    calc def ReplayHeadDisposition {
        in item notice : MetalSubmissionKey; in item original : MetalSubmissionKey;
        in atFifoHead : Boolean; in completed : Boolean; in firstRetirement : Boolean;
        in success : Boolean; in liveRecovery : Boolean; in scopeMatches : Boolean;
        return : ReplayDisposition;
        if not atFifoHead or not AcceptMetalRetirement(notice.queueInstance,notice.slotId,notice.submitEpoch,
            original.queueInstance,original.slotId,original.submitEpoch,completed,firstRetirement) ? ReplayDisposition::hold
        else if success and liveRecovery and scopeMatches ? ReplayDisposition::advanceAndRelease
        else ReplayDisposition::releaseOnly
    }
    action def RetirePrivateReplay {
        doc /* The substrate records a durable callback against its original command. On first FIFO retirement it releases that command's borrow, even after cancellation or a failed operation. Private state can advance on that same turn. RecoverRejectedGreedyCut separately authorizes public installation. */
        in item notice : MetalSubmissionKey; in item original : MetalSubmissionKey;
        in item issuedWait : ProgramWait; in item liveWait : ProgramWait;
        in item issuedSeal : SealedDecodeMark; in item liveSeal : SealedDecodeMark; in item activeModel : LoadedModelBinding;
        in item issued : DecodeReplay::PrivateReplayPosition; in item live : DecodeReplay::PrivateReplayPosition;
        in issuedIds : Integer[0..*] ordered nonunique; in remainingIds : Integer[0..*] ordered nonunique;
        in atFifoHead : Boolean; in completed : Boolean; in firstRetirement : Boolean;
        in success : Boolean; in liveRecovery : Boolean;
        out disposition : ReplayDisposition = ReplayHeadDisposition(notice,original,atFifoHead,completed,
            firstRetirement,success,liveRecovery,SameSealedMark(issuedSeal,liveSeal) and
            SameLoadedModel(issuedSeal.model,activeModel) and SameProgramWait(issuedWait,liveWait) and
            DecodeReplay::MatchesPrivatePrefix(issued,live,issuedIds,remainingIds));
    }
    calc def PrivateReplayWriteAvailable {
        doc /* For a private image that the actor will mutate in place. Custody supplies the count of outstanding original device borrows and joins for every CPU scope still holding this generation. */
        in remainingIds : Integer; in deviceBorrows : Integer; in scopeJoins : Boolean[0..*];
        return : Boolean;
        remainingIds == 0 and deviceBorrows == 0 and
            scopeJoins->ControlFunctions::forAll { in joined : Boolean; joined }
    }
    action def InstallWritableReplay {
        in item saved : SealedDecodeMark; in item currentSeal : SealedDecodeMark; in item material : SealedDecodeMark;
        in item original : ProgramWait; in item recovery : ProgramWait; in item current : ProgramWait;
        in originalRevoked : Boolean; in stateQualified : Boolean; in credit : Boolean; in liveRecovery : Boolean; in wonPermit : Boolean;
        in remainingIds : Integer; in deviceBorrows : Integer; in scopeJoins : Boolean[0..*];
        out install : Boolean = PrivateReplayWriteAvailable(remainingIds,deviceBorrows,scopeJoins) and
            CanInstallSealedRecovery(saved,currentSeal,material,original,recovery,current,originalRevoked,stateQualified,credit,liveRecovery,wonPermit);
    }
    calc def ReplayRetirementBoundary {
        return : Boolean;
        item old : MetalSubmissionKey { attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> submitEpoch = 2; }
        item fresh : MetalSubmissionKey { attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> submitEpoch = 4; }
        item pos : DecodeReplay::PrivateReplayPosition {
            attribute :>> storageId = 6; attribute :>> generation = 4; attribute :>> logOffset = 1; attribute :>> pendingId = 193;
        }
        item reused : DecodeReplay::PrivateReplayPosition {
            attribute :>> storageId = 6; attribute :>> generation = 5; attribute :>> logOffset = 1; attribute :>> pendingId = 193;
        }
        PrivateReplayWriteAvailable(0,0,JoinedPreviousCrew(4,4,true,true,true)) and
            not PrivateReplayWriteAvailable(0,0,(true,JoinedPreviousCrew(4,3,true,true,true))) and
            not PrivateReplayWriteAvailable(0,1,true) and not PrivateReplayWriteAvailable(1,0,true) and
            ReplayHeadDisposition(old,fresh,true,true,true,true,true,true) == ReplayDisposition::hold and
            ReplayHeadDisposition(fresh,fresh,false,true,true,true,true,true) == ReplayDisposition::hold and
            ReplayHeadDisposition(fresh,fresh,true,true,false,true,true,true) == ReplayDisposition::hold and
            ReplayHeadDisposition(fresh,fresh,true,true,true,true,false,true) == ReplayDisposition::releaseOnly and
            ReplayHeadDisposition(fresh,fresh,true,true,true,false,true,true) == ReplayDisposition::releaseOnly and
            ReplayHeadDisposition(fresh,fresh,true,true,true,true,true,
                DecodeReplay::MatchesPrivatePrefix(pos,reused,(2,2),(2,2,3))) == ReplayDisposition::releaseOnly and
            not DecodeReplay::MatchesPrivatePrefix(pos,pos,(2,3),(3,2)) and
            ReplayHeadDisposition(fresh,fresh,true,true,true,true,true,
                DecodeReplay::MatchesPrivatePrefix(pos,pos,(2,2),(2,2,3))) == ReplayDisposition::advanceAndRelease
    }
    calc def ReplayWindowBoundary {
        return : Boolean;
        item peer : HeadServiceReservation {
            attribute :>> wake = 0; attribute :>> actorLag = 8; attribute :>> slotFree = 0;
            attribute :>> deviceFree = 0; attribute :>> olderRetired = 0;
            attribute :>> adopt = 56; attribute :>> deadline = 89;
        }
        CrewFitsAfterReplay(peer,true,2,9,4,3,2,2,10,0,1,3,4,2,true,true,false) and
            not CrewFitsAfterReplay(peer,true,2,10,4,3,2,2,10,0,1,3,4,2,true,true,false) and
            not CrewFitsAfterReplay(peer,false,2,6,4,3,2,2,10,0,1,3,4,2,true,true,false) and
            not CrewFitsAfterReplay(peer,true,2,6,95,3,2,2,10,0,1,3,4,2,true,true,false) and
            not CrewFitsAfterReplay(peer,true,2,6,4,4,2,2,10,0,1,3,4,2,true,true,false)
    }
    calc def ReplayCatalogBoundary {
        return : Boolean;
        item original : LoadedModelBinding {
            attribute :>> graphPlanId = 5; attribute :>> tokenizerDomainId = 3; attribute :>> weightsId = 1;
        }
        item tuned : LoadedModelBinding {
            attribute :>> graphPlanId = 5; attribute :>> tokenizerDomainId = 3; attribute :>> weightsId = 2;
        }
        item sparse : HeadExecutable {
            item :>> model = original; attribute :>> binaryId = 11; attribute :>> expressionId = 7;
            attribute :>> packedRows = 1; attribute :>> candidateOnly = true; attribute :>> maxCandidates = 2;
            attribute :>> packBound = 4; attribute :>> deviceBound = 2;
        }
        item dense : HeadExecutable {
            item :>> model = original; attribute :>> binaryId = 12; attribute :>> expressionId = 7;
            attribute :>> packedRows = 1; attribute :>> candidateOnly = false; attribute :>> maxCandidates = 0;
            attribute :>> packBound = 1; attribute :>> deviceBound = 5;
        }
        item rebound : HeadExecutable {
            item :>> model = tuned; attribute :>> binaryId = 12; attribute :>> expressionId = 7;
            attribute :>> packedRows = 1; attribute :>> candidateOnly = false; attribute :>> maxCandidates = 0;
            attribute :>> packBound = 1; attribute :>> deviceBound = 5;
        }
        item slow : HeadExecutable {
            item :>> model = original; attribute :>> binaryId = 13; attribute :>> expressionId = 7;
            attribute :>> packedRows = 1; attribute :>> candidateOnly = true; attribute :>> maxCandidates = 1;
            attribute :>> packBound = 8; attribute :>> deviceBound = 1;
        }
        item w : RegionAdmission::ReplayServiceWindow {
            item :>> peer { attribute :>> wake = 0; attribute :>> actorLag = 8; attribute :>> slotFree = 0;
                attribute :>> deviceFree = 0; attribute :>> olderRetired = 0; attribute :>> adopt = 56; attribute :>> deadline = 89; }
            attribute :>> otherReleaseBounded = true; attribute :>> crewsGranted = true; attribute :>> calendarReserved = true;
            attribute :>> handoff = 2; attribute :>> replayGpu = 9; attribute :>> notice = 4;
            attribute :>> charged = 2; attribute :>> replayCrew = 2; attribute :>> peerCrew = 3;
            attribute :>> build = 10; attribute :>> visible = 0; attribute :>> gap = 1; attribute :>> drain = 3;
        }
        RegionAdmission::ReplayCatalogFits((sparse,dense,slow),original,7,0,4,1,4,false,w) and
            not RegionAdmission::ReplayCatalogFits((slow,dense),original,7,0,4,1,4,false,w) and
            not RegionAdmission::ReplayCatalogFits(sparse,original,7,0,4,1,4,false,w) and
            RegionAdmission::ReplayCatalogFits(sparse,original,7,0,4,2,2,true,w) and
            not RegionAdmission::ReplayCatalogFits(dense,tuned,7,0,4,1,4,false,w) and
            RegionAdmission::ReplayCatalogFits(rebound,tuned,7,0,4,1,4,false,w)
    }
    calc def CutRecoveryBoundary {
        return : Boolean;
        item loaded : LoadedModelBinding { attribute :>> graphPlanId = 4; attribute :>> tokenizerDomainId = 6; attribute :>> weightsId = 7; }
        item mark : SealedDecodeMark {
            item :>> model = loaded; attribute :>> branchId = 0; attribute :>> incarnation = 2;
            attribute :>> sealId = 3; attribute :>> historyId = 11; attribute :>> inputPosition = 7;
            attribute :>> pendingId = 2; attribute :>> parser = 3; attribute :>> policySnapshot = 10;
        }
        item stale : SealedDecodeMark {
            item :>> model = loaded; attribute :>> branchId = 0; attribute :>> incarnation = 1;
            attribute :>> sealId = 3; attribute :>> historyId = 11; attribute :>> inputPosition = 7;
            attribute :>> pendingId = 2; attribute :>> parser = 3; attribute :>> policySnapshot = 10;
        }
        item previous : ProgramWait {
            attribute :>> branchId = 0; attribute :>> incarnation = 2; attribute :>> programId = 4;
            attribute :>> generation = 1; attribute :>> cutId = 3; attribute :>> waitId = 7;
        }
        item recovery : ProgramWait {
            attribute :>> branchId = 0; attribute :>> incarnation = 2; attribute :>> programId = 4;
            attribute :>> generation = 2; attribute :>> cutId = 3; attribute :>> waitId = 8;
        }
        CanInstallSealedRecovery(mark,mark,mark,previous,recovery,recovery,true,true,true,true,true) and
            not CanInstallSealedRecovery(mark,mark,stale,previous,recovery,recovery,true,true,true,true,true) and
            not CanInstallSealedRecovery(mark,stale,mark,previous,recovery,recovery,true,true,true,true,true) and
            not CanInstallSealedRecovery(mark,mark,mark,previous,recovery,previous,true,true,true,true,true) and
            not CanInstallSealedRecovery(mark,mark,mark,previous,recovery,recovery,true,true,true,false,true) and
            not CanInstallSealedRecovery(mark,mark,mark,previous,recovery,recovery,true,true,true,true,false) and
            not CanInstallSealedRecovery(mark,mark,mark,previous,recovery,recovery,true,false,true,true,true) and
            DecodeReplay::MatchesReplayOperands(5,1,(193,2),(1,193),7,2) and
            not DecodeReplay::MatchesReplayOperands(5,1,(193,2),(193,2),7,2) and
            not DecodeReplay::MatchesReplayOperands(5,1,(193,2),(1,193),7,193) and
            PossibleCloseOffset(12,7,5,7) and PossibleCloseOffset(12,7,5,12) and
            not PossibleCloseOffset(12,7,3,12) and not MayDrainCut(true,true,false,true,12,12)
    }
    calc def DecodeFeedbackBoundary {
        return : Boolean;
        item issued : MetalSubmissionKey { attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> submitEpoch = 4; }
        item old : MetalSubmissionKey { attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> submitEpoch = 3; }
        item child : MetalRetirement::DecodeStateLease {
            item :>> ticket = issued; attribute :>> ordinal = 0; attribute :>> generation = 9;
            attribute :>> inputPosition = 3; attribute :>> inputId = 1;
        }
        item peer : MetalRetirement::DecodeStateLease {
            item :>> ticket = issued; attribute :>> ordinal = 1; attribute :>> generation = 9;
            attribute :>> inputPosition = 3; attribute :>> inputId = 1;
        }
        item late : MetalRetirement::DecodeStateLease {
            item :>> ticket = old; attribute :>> ordinal = 0; attribute :>> generation = 9;
            attribute :>> inputPosition = 3; attribute :>> inputId = 1;
        }
        CanPairDecodeState(child,child,true,2,2,true) and not CanPairDecodeState(child,peer,true,2,2,true) and
            not CanPairDecodeState(child,late,true,2,2,true) and not CanPairDecodeState(child,child,false,2,2,true) and
            not CanPairDecodeState(child,child,true,2,1,true) and not CanPairDecodeState(child,child,true,2,2,false)
    }
    action def IssueSampledHead {
        doc /* Conjoin the ordinary row and slot grants with an immutable mass image per admitted row. This destination survives retirement while a bounded nursery job scans the private word stream. */
        in item policy : CategoricalPolicy; in item massBinary : MassImageQualification; in item loaded : LoadedModelBinding;
        in rows : Integer; in binaryId : Integer; in reservedBytesPerRow : Integer;
        in independentOfSlot : Boolean; in allRowAndSlotGrants : Boolean;
        in hardDeadline : Boolean; in item budget : HeadServiceReservation;
        in pack : Integer; in gpu : Integer; in fixedTotalKnown : Boolean; in fixedTotal : Integer;
        in certifiedWords : Integer; in wordTurnBound : Integer;
        in item useFacts : MaskedMassUse; in graphRevision : Integer; in hidden : Integer; in maskPort : Integer; in resultPort : Integer;
        in currentMaskReceipts : Boolean; in minCount : Integer; in maxCount : Integer;
        in reservedRowCount : Integer; in noDynamicHiddenDemand : Boolean;
        attribute fixedRow : Boolean = reservedRowCount >= minCount and reservedRowCount <= maxCount and
            CanOmitSingletonHead(massBinary,currentMaskReceipts,reservedRowCount,
                HiddenOnlyFeedsProjection(useFacts) and noDynamicHiddenDemand) and
            massBinary.zeroGapMass <= policy.wordRange;
        out stateOnlyForReservedRow : Boolean = issue and fixedRow;
        out issue : Boolean = allRowAndSlotGrants and (not hardDeadline or
            FitsSampledDeadline(budget,pack,gpu,policy.wordRange,fixedTotalKnown or fixedRow,
                if fixedRow ? massBinary.zeroGapMass else fixedTotal,certifiedWords,wordTurnBound)) and
            (not massBinary.gathersAllowedOnly or (LegalTableGather(useFacts,massBinary,graphRevision,hidden,maskPort,resultPort) and
                GatheredRowsFit(massBinary,currentMaskReceipts,minCount,maxCount))) and
            CanIssueMassImage(massBinary,policy,loaded,rows,binaryId,reservedBytesPerRow,independentOfSlot);
    }
    action def RetainSingletonBody {
        doc /* A state-only row names its original state update. On success build the one-bin draw from the frozen mask ID and zero-gap mass. SampleWordTurn still consumes entropy and ApplySampledCut still checks review and landing. */
        action fence : RetainStructuredRow;
        in stateOnlyExpected : Boolean; in gotStateUpdate : Boolean; in liveWaitExpectsBody : Boolean;
        in item issued : MetalSubmissionKey; in item reported : MetalSubmissionKey;
        in issuedOrdinal : Integer; in reportedOrdinal : Integer;
        in item expected : StructuredRowKey; in item reportedRow : StructuredRowKey; in item live : StructuredRowKey;
        out makeHostBin : Boolean = fence.storedSuccessfulRow and stateOnlyExpected and gotStateUpdate and liveWaitExpectsBody and
            SameMetalSubmission(issued.queueInstance,issued.slotId,issued.submitEpoch,reported.queueInstance,reported.slotId,reported.submitEpoch) and
            issuedOrdinal >= 0 and issuedOrdinal == reportedOrdinal and SameStructuredRow(expected,reportedRow) and
            SameStructuredRow(expected,live);
    }
    action def SampleWordTurn {
        doc /* A one-word nursery turn borrows the private image. The receipt consumes its original borrow even if the branch was cancelled. Reuse waits for the last reader. The actor's live and sealed RNG heads change only in ApplySampledCut. */
        in activeWorkers : Integer; in liveJob : Boolean; in privateImageAvailable : Boolean;
        out mayClaim : Boolean = liveJob and GrantStructuredWorkers(activeWorkers,1,privateImageAvailable);
        in originalBorrowOutstanding : Boolean; in sameBorrow : Boolean; in jobStillCurrent : Boolean;
        in expectedScratch : Integer; in currentScratch : Integer; in word : Integer; in wordRange : Integer; in mass : Integer;
        out releaseBorrow : Boolean = originalBorrowOutstanding and sameBorrow;
        attribute usable : Boolean = releaseBorrow and jobStillCurrent and expectedScratch == currentScratch and
            currentScratch >= 0 and word >= 0 and word < wordRange and mass > 0 and mass <= wordRange;
        out candidate : Boolean = usable and AcceptRandomWord(word,wordRange,mass);
        out yieldForAnotherWord : Boolean = usable and not candidate;
        out nextScratch : Integer = if usable ? currentScratch+1 else currentScratch;
    }
    action def ApplySampledCut {
        doc /* A serialized branch turn adopts ID, parser and random cursor together. A successful tentative ID advances the live cursor. A cut seals both, and an owned review rejection restores both. Stale notices leave the heads intact. */
        action cut : ResolveStructuredCut;
        in validRetainedSample : Boolean; in samePolicyAndImage : Boolean;
        in originalStream : Integer; in liveStream : Integer;
        in start : Integer; in finish : Integer; in liveCursor : Integer; in sealedCursor : Integer;
        in effectWait : Boolean; in wonOneShot : Boolean; in enteredTarget : Boolean; in currentAtLanding : Boolean;
        attribute currentSample : Boolean = validRetainedSample and
            (not effectWait or CanAdoptAfterResume(true,wonOneShot,enteredTarget,currentAtLanding)) and
            OwnsSampleDelta(samePolicyAndImage,originalStream,liveStream,start,liveCursor,finish);
        bind cut.storedSuccessfulRow = currentSample;
        out nextLiveCursor : Integer = if cut.adopt ? finish else if cut.rollBackCut ? sealedCursor else liveCursor;
        out nextSealedCursor : Integer = if cut.seal ? nextLiveCursor else sealedCursor;
    }
    calc def SampledRowBoundary {
        return : Boolean;
        item loaded : LoadedModelBinding { attribute :>> graphPlanId = 3; attribute :>> tokenizerDomainId = 4; attribute :>> weightsId = 5; }
        item policy : CategoricalPolicy { attribute :>> policyId = 7; attribute :>> wordRange = 8; }
        item budget : HeadServiceReservation {
            attribute :>> wake = 1; attribute :>> actorLag = 1; attribute :>> slotFree = 0; attribute :>> deviceFree = 0;
            attribute :>> olderRetired = 0; attribute :>> adopt = 3; attribute :>> deadline = 12;
        }
        item sampled : MassImageQualification {
            item :>> model = loaded;
            attribute :>> gathersAllowedOnly = false;
            attribute :>> policyId = 7; attribute :>> binaryId = 9; attribute :>> packedRows = 2;
            attribute :>> returnsMassImage = true; attribute :>> exactOrderedMasses = true; attribute :>> rowByteBound = 32;
        }
        CanIssueMassImage(sampled,policy,loaded,2,9,32,true) and
            not CanIssueMassImage(sampled,policy,loaded,2,9,31,true) and not CanIssueMassImage(sampled,policy,loaded,2,9,32,false) and
            AcceptRandomWord(5,8,6) and not AcceptRandomWord(6,8,6) and not AcceptRandomWord(7,8,6) and
            not AcceptRandomWord(1,8,0) and not AcceptRandomWord(1,8,9) and
            BoundedDrawForEveryStream(8,4) and not BoundedDrawForEveryStream(8,6) and
            FitsSampledDeadline(budget,1,4,8,true,4,0,2) and not FitsSampledDeadline(budget,1,4,8,true,6,0,2) and
            not FitsSampledDeadline(budget,1,4,8,true,9,1,2) and FitsSampledDeadline(budget,1,4,8,true,6,2,1) and
            not FitsSampledDeadline(budget,1,4,8,false,4,0,2) and not FitsSampledDeadline(budget,1,4,8,true,4,0,3) and
            OwnsSampleDelta(true,11,11,0,0,2) and not OwnsSampleDelta(true,11,22,0,0,2) and
            not OwnsSampleDelta(true,11,11,0,2,2) and not OwnsSampleDelta(false,11,11,0,0,2)
    }
    calc def SampledGatherBoundary {
        return : Boolean;
        item source : MaskedMassUse {
            attribute :>> revision = 8; attribute :>> hiddenInput = 1; attribute :>> scorePort = 2; attribute :>> consumedScore = 2;
            attribute :>> maskInput = 3; attribute :>> massOutput = 4; attribute :>> policyId = 18;
            attribute :>> projectionOrder = 9; attribute :>> completePrivateUse = true; attribute :>> maskBeforeRowMaximum = true;
            attribute :>> completeHiddenUses = true; attribute :>> hiddenExported = false; attribute :>> hiddenReaders = 2;
        }
        item target : MassImageQualification {
            attribute :>> gathersAllowedOnly = true; attribute :>> policyId = 18; attribute :>> projectionOrder = 9;
            attribute :>> levelDecoderQualified = true; attribute :>> loadedTableMatches = true;
            attribute :>> stateOnlyRowQualified = true; attribute :>> zeroGapMass = 4;
            attribute :>> canonicalIds = true; attribute :>> eligibleRowPeak = true; attribute :>> candidateLimit = 4;
            attribute :>> maxEntryMass = 4; attribute :>> accumulatorMax = 12;
        }
        private attribute pairFits : Boolean = GatheredRowsFit(target,true,2,4);
        private attribute bFits : Boolean = GatheredRowsFit(target,true,2,2);
        private attribute aFits : Boolean = GatheredRowsFit(target,true,4,4);
        LegalTableGather(source,target,8,1,3,4) and not LegalTableGather(source,target,8,1,1,4) and
            not LegalTableGather(source,target,7,1,3,4) and GatheredRowsFit(target,true,1,3) and
            not GatheredRowsFit(target,true,1,4) and not GatheredRowsFit(target,false,1,3) and
            not GatheredRowsFit(target,true,0,2) and ChooseHeadPacking(1,pairFits,pairFits,bFits,aFits) == HeadPacking::priorityOnly and
            HiddenOnlyFeedsProjection(source) and CanOmitSingletonHead(target,true,1,true) and not CanOmitSingletonHead(target,true,2,true) and
            not CanOmitSingletonHead(target,false,1,true) and not CanOmitSingletonHead(target,true,1,false) and
            BoundedDrawForEveryStream(8,target.zeroGapMass) and not BoundedDrawForEveryStream(10,target.zeroGapMass)
    }
    action def CheckRetainedRow {
        doc /* Workers detokenize the row and compute LR/POO verdicts from the frozen predecessor. A reserved actor mailbox cell holds the verdict while the worker returns its permit. Only ResolveStructuredCut can publish. */
        in retainedOriginalRow : Boolean; in ownsResultCell : Boolean; in activeWorkers : Integer;
        out mayCheck : Boolean = retainedOriginalRow and GrantStructuredWorkers(activeWorkers,1,ownsResultCell);
    }
    action def SettleStreamWrite {
        in item issued : LocalWriteOp; in item reported : LocalWriteOp;
        in pending : Boolean; in live : Boolean; in flushOK : Boolean; in frameBytes : Integer;
        out returnLiveCredit : Boolean = MayDrainCut(pending,SameLocalWrite(issued,reported),
            live,flushOK,issued.byteOffset,frameBytes);
    }
    dependency schedulerOwner from PrepareStructuredRow to kontinuumEngine::runtimePlane::threadScheduler;
    dependency imageOwner from CanBindImage to kontinuumEngine::kernelPlane::substrate;
    dependency grammarOwner from AdoptStructuredMask to kontinuumEngine::compilerPlane::contractDecoder;
    dependency publicationOwner from AcquiredShardMask to kontinuumEngine::compilerPlane::contractDecoder;
    dependency workerLeaseOwner from MayRecycleMaskCell to kontinuumEngine::runtimePlane::threadScheduler;
    dependency waveOwner from IssueStructuredWave to kontinuumEngine::runtimePlane::batchCoalescer;
    dependency stagedDenseRows from CommitPreparedDenseWave to IssueStructuredWave;
    dependency denseImageOwner from DenseSlotFits to kontinuumEngine::kernelPlane::substrate;
    dependency directMaskRanges from CommitDirectDenseWave to CompleteShardRanges;
    dependency directEligibility from CommitDirectDenseWave to IssueStructuredWave;
    dependency protectedSlotBudget from PeerMaskFallback to ChooseMaskPlacement;
    dependency fenceOwner from AcceptMetalRetirement to kontinuumEngine::kernelPlane::substrate;
    dependency retainedRowOwner from RetainStructuredRow to kontinuumEngine::kernelPlane::substrate;
    dependency streamOwner from ResolveStructuredCut to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency writerReturn from SettleStreamWrite to kontinuumEngine::runtimePlane::inferenceEngine;

    calc def TokenizerViewBoundary {
        return : Boolean;
        item img : TokenizerImage {
            attribute :>> revision = 7; attribute :>> emissionContext = 2;
            attribute :>> storageGeneration = 12; attribute :>> physicalRows = 6;
        }
        CanBindImage(img,7,2,6,true) and not CanBindImage(img,7,3,6,true) and not CanBindImage(img,7,2,6,false) and
            SpanFits(6,0,6) and not SpanFits(5,2,6) and LegacyTextExact(true,2,2,true) and
            not LegacyTextExact(true,3,1,true) and not LegacyTextExact(true,2,2,false) and not LegacyTextExact(false,0,0,true) and
            not CanDropTokenizerScope(true,1,false) and not CanDropTokenizerScope(true,0,true) and
            not CanDropTokenizerScope(false,0,false) and CanDropTokenizerScope(true,0,false) and
            not CanReclaimImage(false,1) and not CanReclaimImage(true,0) and CanReclaimImage(false,0)
    }
    calc def TokenPieceBoundary {
        return : Boolean;
        item partial : TokenPieceReview {
            attribute :>> tokenId = 193; attribute :>> predecessor = 0; attribute :>> successor = 2;
            attribute :>> emitted = (91,49); attribute :>> completePieceAccepted = true; attribute :>> permitsCut = false;
        }
        item closeArray : TokenPieceReview {
            attribute :>> tokenId = 3; attribute :>> predecessor = 2; attribute :>> successor = 4;
            attribute :>> emitted = (50,93); attribute :>> completePieceAccepted = true; attribute :>> permitsCut = true;
        }
        SamePieceInput(partial,193,0) and not SamePieceInput(partial,1,0) and not SamePieceInput(partial,193,3) and
            CanStagePiece(partial,0,4,false) and not CanStagePiece(partial,0,4,true) and
            CanStagePiece(closeArray,2,4,true) and not CanStagePiece(closeArray,2,3,true)
    }

    action def AdoptSyntaxTable {
        doc /* The published table supplies immutable (original ID, reached state) entries. Only the current owner with a live subscription may materialize a mask in private words. Publishing a syntax table authorizes neither a GPU commit nor an SSE write. */
        in item producer : ClauseReads::MaskDependencies; in item issued : StructuredRowKey; in item current : StructuredRowKey;
        in item notice : SyntaxSubscription; in item active : SyntaxSubscription;
        in fromDomain : Integer; in toDomain : Integer; in producerReads : Integer; in rowReads : Integer;
        in covered : Boolean; in published : Boolean; in privateWords : Boolean; in liveActorGrant : Boolean;
        in now : Integer; in due : Integer; in bindThroughFlush : Integer;
        out canBind : Boolean = published and privateWords and liveActorGrant and RegionAdmission::SyntaxBindFits(now,due,bindThroughFlush) and
            OwnsSyntaxSubscription(notice,active,SameStructuredRow(issued,current)) and
            ClauseReads::CanShareSyntax(producer,current.maskSource,fromDomain,toDomain,producerReads,rowReads,covered);
    }
    calc def CanLandSelectedChild {
        doc /* The issued grant binds both positions and their state views. After rechecking the full row wait on the owner turn, compare the retained phase-one ID and selected ordinal. A successful byte verdict applies to the same emitted ID. */
        in item issued : MetalSubmissionKey; in item receipt : MetalSubmissionKey;
        in retainedParent : Integer; in returnedParent : Integer; in expectedOrdinal : Integer; in returnedOrdinal : Integer;
        in ownerWaitAndCredit : Boolean; in retired : Boolean; in reviewed : Boolean; return : Boolean;
        ownerWaitAndCredit and retired and reviewed and retainedParent >= 0 and retainedParent == returnedParent and
            expectedOrdinal >= 0 and expectedOrdinal == returnedOrdinal and
            SameMetalSubmission(receipt.queueInstance,receipt.slotId,receipt.submitEpoch,issued.queueInstance,issued.slotId,issued.submitEpoch)
    }
    calc def LastPermitBoundary {
        return : Boolean;
        item feedback : WorkerAppointment { attribute :>> cost=3; attribute :>> releaseTurn=0; attribute :>> latestFinish=5; }
        item earlier : WorkerAppointment { attribute :>> cost=3; attribute :>> releaseTurn=0; attribute :>> latestFinish=3; }
        item child : WorkerAppointment { attribute :>> cost=2; attribute :>> releaseTurn=11; attribute :>> latestFinish=14; }
        item reviewB : WorkerAppointment { attribute :>> cost=2; attribute :>> releaseTurn=0; attribute :>> latestFinish=2; }
        item mask3 : WorkerAppointment { attribute :>> cost=2; attribute :>> releaseTurn=4; attribute :>> latestFinish=7; }
        item review3 : WorkerAppointment { attribute :>> cost=1; attribute :>> releaseTurn=12; attribute :>> latestFinish=15; }
        item mask4 : WorkerAppointment { attribute :>> cost=2; attribute :>> releaseTurn=16; attribute :>> latestFinish=18; }
        item review4 : WorkerAppointment { attribute :>> cost=1; attribute :>> releaseTurn=21; attribute :>> latestFinish=22; }
        HasSharedWorkerAndWriter(5,true) and not HasSharedWorkerAndWriter(6,true) and not HasSharedWorkerAndWriter(5,false) and
            RegionAdmission::RangeYieldImproves(1,2,1,0,0,JoinedPreviousCrew(8,8,true,true,true)) and
            not RegionAdmission::RangeYieldImproves(1,2,1,0,0,JoinedPreviousCrew(8,8,true,true,false)) and
            not RegionAdmission::RangeYieldImproves(1,2,1,0,1,true) and
            RegionAdmission::EarliestWorkerPrefix((feedback,child),(reviewB,mask3,review3,mask4,review4),2,5,11,12) == 22 and
            RegionAdmission::EarliestWorkerPrefix((earlier,child),(reviewB,mask3,review3,mask4,review4),2,5,11,12) == -1
    }
    calc def PeerPrefixBoundary {
        return : Boolean;
        item oldWait : ProgramBranchOwner::ProgramWait { attribute :>> programId=1; attribute :>> branchId=3;
            attribute :>> incarnation=1; attribute :>> generation=1; attribute :>> cutId=4; attribute :>> waitId=7; }
        item rebound : ProgramBranchOwner::ProgramWait { attribute :>> programId=1; attribute :>> branchId=3;
            attribute :>> incarnation=2; attribute :>> generation=1; attribute :>> cutId=4; attribute :>> waitId=7; }
        item independent : InferenceRegion::PeerCutUses { attribute :>> complete=true;
            attribute :>> peerDependsOn=(2,4,6); attribute :>> childMayChange=(7,8); attribute :>> jointCommit=false; }
        item sharedFault : InferenceRegion::PeerCutUses { attribute :>> complete=true;
            attribute :>> peerDependsOn=(2,4,6); attribute :>> childMayChange=(7,6); attribute :>> jointCommit=false; }
        item joint : InferenceRegion::PeerCutUses { attribute :>> complete=true;
            attribute :>> peerDependsOn=(2,4,6); attribute :>> childMayChange=(7,8); attribute :>> jointCommit=true; }
        item root : MetalSubmissionKey { attribute :>> queueInstance=1; attribute :>> slotId=0; attribute :>> submitEpoch=5; }
        item child : MetalSubmissionKey { attribute :>> queueInstance=1; attribute :>> slotId=1; attribute :>> submitEpoch=6; }
        attribute safeReads : Boolean = MetalRetirement::QualifiedChildBorrow((3,8),(1,8),(8));
        attribute splitOK : Boolean = SharedAttentionRules::IndependentPeerCut(independent) and
            MetalRetirement::SplitDecodeFences(root,child,true,true,safeReads);
        splitOK and ProgramBranchOwner::StateAfterReceipt(oldWait,oldWait,true,true,true,41,52) == 52 and
            ProgramBranchOwner::StateAfterReceipt(oldWait,rebound,true,true,true,41,52) == 41 and
            not SharedAttentionRules::IndependentPeerCut(sharedFault) and not SharedAttentionRules::IndependentPeerCut(joint) and
            not MetalRetirement::QualifiedChildBorrow((3,8),(1,8),(1)) and
            not MetalRetirement::SplitDecodeFences(root,root,true,true,safeReads) and
            RegionAdmission::AdmitPeerSplit(2,true,splitOK,1,3,4,1,2,3,5,1,6,14,10) and
            RegionAdmission::HostChildEarliest(3,5,4,1) > 10 and RegionAdmission::HostChildEarliest(3,1,4,1) < 10 and
            not RegionAdmission::AdmitPeerSplit(1,true,splitOK,1,3,4,1,2,3,5,1,6,14,10) and
            not RegionAdmission::AdmitPeerSplit(2,true,splitOK,1,3,4,3,2,3,5,1,6,16,12)
    }
    calc def SelectedChildBoundary {
        return : Boolean;
        item ports : InferenceRegion::SelectedChildUse { attribute :>> firstId=13; attribute :>> embeddingId=13;
            attribute :>> lookupId=13; attribute :>> firstStateOut=15; attribute :>> childStateIn=15;
            attribute :>> closedUses=true; attribute :>> rootOp=4; attribute :>> childOp=8; attribute :>> hostTurnsAfter=(2,8); }
        item binary : FusedRegionBackend::SelectedChildEntry { attribute :>> signature=8; attribute :>> orderedIdAndState=true;
            attribute :>> exactHeadAndBody=true; attribute :>> missesReturnPrefix=true; attribute :>> isolatedCuts=true; attribute :>> originalRowMap=true; }
        item loose : HeadServiceReservation { attribute :>> wake=0; attribute :>> actorLag=0; attribute :>> slotFree=0;
            attribute :>> deviceFree=0; attribute :>> olderRetired=0; attribute :>> adopt=2; attribute :>> deadline=9; }
        item tight : HeadServiceReservation { attribute :>> wake=0; attribute :>> actorLag=0; attribute :>> slotFree=0;
            attribute :>> deviceFree=0; attribute :>> olderRetired=0; attribute :>> adopt=2; attribute :>> deadline=7; }
        attribute graphOK : Boolean = SharedAttentionRules::LegalSelectedChild(ports,true,true,true,true,true);
        attribute binaryOK : Boolean = FusedRegionBackend::CanRunSelectedChild(binary,8);
        item submitted : MetalSubmissionKey { attribute :>> queueInstance=1; attribute :>> slotId=0; attribute :>> submitEpoch=5; }
        item reused : MetalSubmissionKey { attribute :>> queueInstance=1; attribute :>> slotId=0; attribute :>> submitEpoch=6; }
        graphOK and binaryOK and not FusedRegionBackend::CanRunSelectedChild(binary,9) and
            not InferenceRegion::CanCrossDecodeInterval(4,8,(3,4)) and not InferenceRegion::CanCrossDecodeInterval(4,8,(2,7)) and
            CanLandSelectedChild(submitted,submitted,193,193,2,2,true,true,true) and
            not CanLandSelectedChild(submitted,reused,193,193,2,2,true,true,true) and
            not CanLandSelectedChild(submitted,submitted,193,1,2,2,true,true,true) and
            not CanLandSelectedChild(submitted,submitted,193,193,2,1,true,true,true) and
            not SharedAttentionRules::LegalSelectedChild(ports,true,true,false,true,true) and
            not SharedAttentionRules::LegalSelectedChild(ports,true,true,true,false,true) and
            SharedAttentionRules::LegalSelectedChild(ports,true,true,false,false,false) and
            RegionAdmission::ChooseChildRoute(loose,3,3,true,true,graphOK,binaryOK,true,2,3,5,7) == RegionAdmission::ChildRoute::selected and
            RegionAdmission::ChooseChildRoute(tight,5,3,true,true,graphOK,binaryOK,true,2,3,5,7) == RegionAdmission::ChildRoute::eager and
            RegionAdmission::ChooseChildRoute(tight,3,3,true,true,graphOK,binaryOK,true,2,3,5,7) == RegionAdmission::ChildRoute::firstWave and
            RegionAdmission::ChooseChildRoute(loose,5,3,true,false,graphOK,binaryOK,true,2,3,5,7) == RegionAdmission::ChildRoute::peer
    }
    calc def SharedSyntaxBoundary {
        return : Boolean;
        item a : ClauseReads::MaskDependencies { attribute :>> tokenizerRevision=1; attribute :>> emissionContext=4;
            attribute :>> grammarRevision=3; attribute :>> lrState=0; attribute :>> factRevision=6; }
        item b : ClauseReads::MaskDependencies { attribute :>> tokenizerRevision=1; attribute :>> emissionContext=4;
            attribute :>> grammarRevision=3; attribute :>> lrState=0; attribute :>> factRevision=5; }
        item old : SyntaxSubscription { attribute :>> slot=0; attribute :>> epoch=2; attribute :>> serial=4; }
        item again : SyntaxSubscription { attribute :>> slot=0; attribute :>> epoch=2; attribute :>> serial=5; }
        ClauseReads::CanShareSyntax(a,b,256,256,0,0,true) and not ClauseReads::SameMaskDependencies(a,b) and
            not ClauseReads::CanShareSyntax(a,b,256,256,6,5,true) and not ClauseReads::CanShareSyntax(a,b,255,256,0,0,true) and
            OwnsSyntaxSubscription(again,again,true) and not OwnsSyntaxSubscription(old,again,true) and not OwnsSyntaxSubscription(again,again,false) and
            not RecycleSyntaxSlot(0,false) and not RecycleSyntaxSlot(1,true) and RecycleSyntaxSlot(0,true) and
            RegionAdmission::BuildSharedSyntax(2*RegionAdmission::SyntaxRowSaving(10,5)+RegionAdmission::SyntaxRowSaving(2,5),8,true) and
            not RegionAdmission::BuildSharedSyntax(5,8,true) and not RegionAdmission::BuildSharedSyntax(10,8,false) and
            RegionAdmission::MayWaitForSyntax(0,25,15,true,GrantStructuredWorkers(4,3,true)) and
            not RegionAdmission::MayWaitForSyntax(0,25,15,true,GrantStructuredWorkers(5,3,true)) and
            NextServiceTurn(25-15-7,2,8) == 10 and
            RegionAdmission::SyntaxBindFits(10,25,15) and not RegionAdmission::SyntaxBindFits(10,25,16)
    }
    calc def EightCoreBatch {
        return : Boolean;
        UsableGreedyMask(2,73,1,true,true) and
        VisitStructuredGate(15,7,true) and not VisitStructuredGate(16,7,true) and
        GrantStructuredWorkers(0,2,true) and GrantStructuredWorkers(4,3,true) and
        not GrantStructuredWorkers(4,4,true) and not GrantStructuredWorkers(0,1,false) and
        CollectStoredResult(true,1,2,AdoptStructuredMask(true,3,3)) and
        not AdoptStructuredMask(true,2,3) and not AdoptStructuredMask(false,3,3) and
        AdmitStructuredDecode(1,true,true,true,true,true) and not AdmitStructuredDecode(2,true,true,true,true,true)
    }
    calc def MaskNotificationBoundary {
        doc /* A holds the tail reservation at position zero. B's final shard is durable. After B's failed offer, only an independent scan can see its mask until the sequence changes. A second example has an outstanding consumer claim. */
        return : Boolean;
        HintOfferFull(1,0) and not CanReadHint(0,0) and
        HintOfferFull(1,1) and CanReadHint(0,1) and not CanReadHint(1,1) and
        not HintOfferFull(1,2) and not CanReadHint(1,2) and
        not CollectStoredResult(false,1,2,true) and not CollectStoredResult(false,2,-1,true) and
        CollectStoredResult(false,2,2,AdoptStructuredMask(true,3,3)) and
        not CollectStoredResult(false,2,2,AdoptStructuredMask(true,2,3)) and
        not CollectStoredResult(false,2,2,AdoptStructuredMask(false,3,3)) and
        not GrantStructuredWorkers(5,3,true) and GrantStructuredWorkers(1,3,true)
    }
    calc def ShardPublicationBoundary {
        return : Boolean;
        item oldLease : MaskCellLease { attribute :>> addressId = 11; attribute :>> epoch = 1; }
        item newLease : MaskCellLease { attribute :>> addressId = 11; attribute :>> epoch = 2; }
        AcquiredShardMask(15,4,true) and AcquiredShardMask(7,3,true) and
        not AcquiredShardMask(3,3,true) and not AcquiredShardMask(15,3,true) and
        not AcquiredShardMask(7,3,false) and not AcquiredShardMask(0,0,true) and
        SameMaskCell(newLease,newLease) and not SameMaskCell(oldLease,newLease) and
        not MayRecycleMaskCell(true,1,0,0) and not MayRecycleMaskCell(true,0,1,0) and
        not MayRecycleMaskCell(true,0,0,1) and not MayRecycleMaskCell(false,0,0,0) and
        MayRecycleMaskCell(true,0,0,0)
    }
    calc def DenseCopyBoundary {
        return : Boolean;
        DenseSlotFits(2,73,2,32,8) and not DenseSlotFits(2,73,1,32,8) and
            not DenseSlotFits(2,73,2,31,8) and not DenseSlotFits(2,73,2,32,7) and
            not DenseSlotFits(4,2147483647,33554432,1073741824,16) and
            DenseCopyFits(1,2,2,2,2,2,true) and DenseCopyFits(0,2,2,3,0,2,true) and
            not DenseCopyFits(1,2,2,1,2,2,true) and not DenseCopyFits(1,2,2,2,0,2,true) and
            not DenseCopyFits(1,2,2,2,2,1,true) and not DenseCopyFits(0,2,2,2,0,2,false)
    }
    calc def DirectMaskBoundary {
        return : Boolean;
        item d : MaskServiceCost { attribute :>> build = 12; attribute :>> submitTail = 1; attribute :>> gpu = 2; attribute :>> adopt = 56; }
        item s : MaskServiceCost { attribute :>> build = 12; attribute :>> submitTail = 4; attribute :>> gpu = 2; attribute :>> adopt = 56; }
        CompleteShardRanges(1,4,2,(4,6,8),(2,2,0)) and not CompleteShardRanges(1,4,2,(4,5,8),(2,2,0)) and
          not CompleteShardRanges(1,4,2,(4,6,8),(2,1,0)) and
          PeerMaskFallback(0,4,3,0,0,0,0,1,82,true,d,s) == MaskPlacement::direct and
          PeerMaskFallback(0,4,3,10,0,0,0,1,82,true,d,s) == MaskPlacement::staged and
          PeerMaskFallback(0,4,3,10,0,0,0,1,81,true,d,s) == MaskPlacement::defer and
          PeerMaskFallback(1,4,3,0,0,0,0,1,82,true,d,s) == MaskPlacement::defer and
          PeerMaskFallback(0,4,3,-1,0,0,0,1,82,true,d,s) == MaskPlacement::defer
    }
    calc def FullStreamIsolation {
        return : Boolean;
        not HasChunkCell(false,true,0) and HasChunkCell(false,false,1) and HasChunkCell(true,false,0) and
        not HasChunkCell(false,false,0) and MaySealChunk(true,true,true,true,true) and
        not MaySealChunk(true,true,true,false,true) and not MaySealChunk(true,true,true,true,false)
    }
    calc def LocalWriterIsolation {
        return : Boolean;
        item flush : LocalWriteOp {
            attribute :>> branchId = 1; attribute :>> incarnation = 3; attribute :>> connectionEpoch = 11;
            attribute :>> cutEnd = 2; attribute :>> operationId = 5; attribute :>> byteOffset = 4;
        }
        item stale : LocalWriteOp {
            attribute :>> branchId = 1; attribute :>> incarnation = 3; attribute :>> connectionEpoch = 11;
            attribute :>> cutEnd = 2; attribute :>> operationId = 4; attribute :>> byteOffset = 4;
        }
        item receipt : CutDrainReceipt {
            item :>> issued = flush; item :>> reported = flush;
            attribute :>> pendingAtReceipt = true; attribute :>> liveAtReceipt = true;
            attribute :>> flushOK = true; attribute :>> frameBytes = 4;
        }
        VisitStreamWriter(7,0) and not VisitStreamWriter(7,1) and VisitStreamWriter(15,1) and
            VisitStreamWriter(31,1) and MayDrainCut(true,SameLocalWrite(flush,flush),true,true,4,4) and
            not MayDrainCut(true,SameLocalWrite(flush,stale),true,true,4,4) and
            not MayDrainCut(true,true,true,true,1,4) and not MayDrainCut(true,true,true,false,4,4) and
            not MayDrainCut(true,true,false,true,4,4) and not MayDrainCut(false,true,true,true,4,4) and
            DrainedOriginalCut(receipt,1,3,2) and not DrainedOriginalCut(receipt,1,3,4) and
            not DrainedOriginalCut(receipt,1,4,2) and not CanDiscardImage(true,false) and CanDiscardImage(true,true)
    }
    calc def FrozenRows {
        return : Boolean;
        item bound : StructuredRowKey {
            attribute :>> programId = 1; attribute :>> branchId = 0; attribute :>> incarnation = 2;
            attribute :>> generation = 2; attribute :>> cutId = 1; attribute :>> waitId = 5;
            attribute :>> executablePlan = 7; attribute :>> requiredHeadOrder = 11; attribute :>> selectorPolicyId = 0; attribute :>> rootVersion = 1; attribute :>> predecessorStep = 1;
            item :>> maskSource {
                attribute :>> tokenizerRevision = 3; attribute :>> emissionContext = 0; attribute :>> grammarRevision = 2;
                attribute :>> lrState = 1; attribute :>> factRevision = 5;
            }
        }
        item stale : StructuredRowKey {
            attribute :>> programId = 1; attribute :>> branchId = 0; attribute :>> incarnation = 2;
            attribute :>> generation = 2; attribute :>> cutId = 1; attribute :>> waitId = 5;
            attribute :>> executablePlan = 7; attribute :>> requiredHeadOrder = 11; attribute :>> selectorPolicyId = 0; attribute :>> rootVersion = 1; attribute :>> predecessorStep = 1;
            item :>> maskSource {
                attribute :>> tokenizerRevision = 3; attribute :>> emissionContext = 0; attribute :>> grammarRevision = 2;
                attribute :>> lrState = 1; attribute :>> factRevision = 4;
            }
        }
        item image : DenseSlotBinding {
            item :>> submission { attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> submitEpoch = 7; }
            attribute :>> wordsResource = 20; attribute :>> flagsResource = 21;
            attribute :>> wordsBytes = 32; attribute :>> flagsBytes = 8;
            attribute :>> strideWords = 2; attribute :>> vocabRows = 73;
            attribute :>> sharedStorage = true; attribute :>> exclusiveUntilRetirement = true;
        }
        item oldTicket : MetalSubmissionKey { attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> submitEpoch = 6; }
        item zero : DenseRowCopy {
            item :>> copiedFor = bound; item :>> submission = image.submission;
            attribute :>> ordinal = 0; attribute :>> sourceWords = 2; attribute :>> destinationWord = 0;
            attribute :>> copiedWords = 2; attribute :>> hasMask = true;
            attribute :>> wordsResource = 20; attribute :>> flagsResource = 21;
            attribute :>> sourceLeaseHeldThroughCopy = true; attribute :>> readerOrderedAfterAcquire = true;
        }
        item one : DenseRowCopy {
            item :>> copiedFor = stale; item :>> submission = image.submission;
            attribute :>> ordinal = 1; attribute :>> sourceWords = 2; attribute :>> destinationWord = 2;
            attribute :>> copiedWords = 2; attribute :>> hasMask = true;
            attribute :>> wordsResource = 20; attribute :>> flagsResource = 21;
            attribute :>> sourceLeaseHeldThroughCopy = true; attribute :>> readerOrderedAfterAcquire = true;
        }
        item pre : MaskPreparationKey {
            attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> generation = 12;
            attribute :>> wordsResource = 20; attribute :>> flagsResource = 21;
        }
        item head : HeadExecutable {
            attribute :>> binaryId = 24; attribute :>> packedRows = 1; attribute :>> candidateOnly = false;
        }
        item directRow : DirectRowPublication {
            item :>> grantedFor = bound; item :>> lease = pre;
            attribute :>> spanWords = 1; attribute :>> firstWords = (0,1,2); attribute :>> storedWords = (1,1,0);
            attribute :>> issuedOrdinal = 0; attribute :>> acquiredFlags = 7; attribute :>> releaseChainQualified = true;
            attribute :>> submitReadsOrdered = true; attribute :>> allFinalWordsIncludingZero = true; attribute :>> hasMask = true;
        }
        CommitDirectDenseWave(bound,directRow,pre,image,73,24,head,true,6,0) and
            not CommitDirectDenseWave(stale,directRow,pre,image,73,24,head,true,6,0) and
            not CommitDirectDenseWave(bound,directRow,pre,image,73,24,head,false,6,0) and
            not CommitDirectDenseWave(bound,directRow,pre,image,73,24,head,true,5,0) and
            not CommitDirectDenseWave(bound,directRow,pre,image,73,24,head,true,6,1) and
            not CommitDirectDenseWave(bound,directRow,pre,image,73,31,head,true,6,0) and
        CommitPreparedDenseWave((bound,stale),(zero,one),image,image.submission,73) and
            not CommitPreparedDenseWave((bound,stale),zero,image,image.submission,73) and
            not CommitPreparedDenseWave((stale,bound),(zero,one),image,image.submission,73) and
            not CommitPreparedDenseWave((bound,stale),(one,zero),image,image.submission,73) and
            not CommitPreparedDenseWave((bound,stale),(zero,one),image,oldTicket,73) and
            not CommitPreparedDenseWave((bound,stale),(zero,one),image,image.submission,74) and
        SameStructuredRow(bound,bound) and not SameStructuredRow(bound,stale) and
            UsableGreedyMask(2,73,1,true,true) and not UsableGreedyMask(2,73,0,true,true) and
            not UsableGreedyMask(1,73,1,true,true) and not UsableGreedyMask(2,73,1,false,true) and
            not UsableGreedyMask(2,73,1,true,false) and SameMetalSubmission(1,0,7,1,0,7) and
            not SameMetalSubmission(1,0,5,1,0,7)
    }
    calc def ChooseMetalForwardPacking {
        doc /* A and B have individually qualified executable and resource offers. A common binary may carry both rows only in the same admitted forward context. Slots count the available shared service budget. */
        in item priority : MetalRetirement::ForwardContext; in item peer : MetalRetirement::ForwardContext;
        in slots : Integer; in commonBinaryAndRowGuards : Boolean; in prioritySolo : Boolean; in peerSolo : Boolean;
        return : HeadPacking;
        ChooseHeadPacking(slots,commonBinaryAndRowGuards,MetalRetirement::SameForwardContext(priority,peer),prioritySolo,peerSolo)
    }
    enum def CollectMode { enum waitForOwner; enum drainOnly; enum copyOriginal; }
    item def SubmittedDecodeRows {
        doc /* Immutable ticket and ordered actor waits retained at issue after ValidDecodePreparation and admission of the actual shape. */
        item ticket : MetalSubmissionKey;
        ref owners : ProgramWait[1..*] ordered nonunique;
    }
    item def RevokedDecodeRow {
        doc /* Authenticated actor acknowledgement that its original wait has irrevocably lost publication authority. */
        item ticket : MetalSubmissionKey; attribute ordinal : Integer; item owner : ProgramWait;
    }
    calc def AllDecodeWaitsRevoked {
        in item rows : SubmittedDecodeRows; in receipts : RevokedDecodeRow[0..*] ordered nonunique;
        return : Boolean;
        attribute n : Integer = rows.owners->SequenceFunctions::size();
        if n < 1 ? false else (1..n)->ControlFunctions::forAll { in i : Integer;
            not receipts->ControlFunctions::forAll { in ack : RevokedDecodeRow;
                not (ack.ordinal == i-1 and SameProgramWait(ack.owner,rows.owners#(i)) and
                    SameMetalSubmission(ack.ticket.queueInstance,ack.ticket.slotId,ack.ticket.submitEpoch,
                        rows.ticket.queueInstance,rows.ticket.slotId,rows.ticket.submitEpoch)) } }
    }
    calc def CollectMetalForward {
        doc /* The retirement owner claims only its context's FIFO head. When every consumer is revoked or execution failed, it passes a null host batch. A live successful row waits for its own buffer lease. The actor checks the retained row and wait after copy. */
        in item issued : MetalRetirement::HostTokenLease; in item offered : MetalRetirement::HostTokenLease;
        in item reported : MetalSubmissionKey; in item rows : SubmittedDecodeRows;
        in complete : Boolean; in unclaimedHead : Boolean; in success : Boolean;
        in receipts : RevokedDecodeRow[0..*] ordered nonunique; in exclusive : Boolean;
        return : CollectMode;
        if not SameMetalSubmission(reported.queueInstance,reported.slotId,reported.submitEpoch,
            rows.ticket.queueInstance,rows.ticket.slotId,rows.ticket.submitEpoch) or
            not AcceptMetalRetirement(reported.queueInstance,reported.slotId,reported.submitEpoch,
            issued.ticket.queueInstance,issued.ticket.slotId,issued.ticket.submitEpoch,complete,unclaimedHead) ? CollectMode::waitForOwner
        else if not success or AllDecodeWaitsRevoked(rows,receipts) ? CollectMode::drainOnly
        else if MetalRetirement::CanCopyRetiredWords(issued,offered,reported,rows.owners->SequenceFunctions::size(),exclusive) ? CollectMode::copyOriginal
        else CollectMode::waitForOwner
    }
    calc def ForwardContextBoundary {
        return : Boolean;
        item m : LoadedModelBinding { attribute :>> graphPlanId = 4; attribute :>> tokenizerDomainId = 1; attribute :>> weightsId = 5; }
        item tune : LoadedModelBinding { attribute :>> graphPlanId = 4; attribute :>> tokenizerDomainId = 1; attribute :>> weightsId = 6; }
        item a : MetalRetirement::ForwardContext { item :>> model = m; attribute :>> instanceId = 11; attribute :>> arenaId = 7; }
        item b : MetalRetirement::ForwardContext { item :>> model = tune; attribute :>> instanceId = 12; attribute :>> arenaId = 7; }
        item foreignLoad : MetalRetirement::ForwardContext { item :>> model = tune; attribute :>> instanceId = 11; attribute :>> arenaId = 7; }
        item ta : MetalSubmissionKey { attribute :>> queueInstance = 11; attribute :>> slotId = 0; attribute :>> submitEpoch = 1; }
        item tb : MetalSubmissionKey { attribute :>> queueInstance = 12; attribute :>> slotId = 0; attribute :>> submitEpoch = 1; }
        item buf : MetalRetirement::HostTokenLease { item :>> ticket = tb; attribute :>> allocationId = 8;
            attribute :>> generation = 3; attribute :>> capacityWords = 2; }
        item recycled : MetalRetirement::HostTokenLease { item :>> ticket = tb; attribute :>> allocationId = 8;
            attribute :>> generation = 4; attribute :>> capacityWords = 2; }
        item rowA : ProgramWait { attribute :>> programId = 1; attribute :>> branchId = 1; attribute :>> incarnation = 2;
            attribute :>> generation = 1; attribute :>> cutId = 1; attribute :>> waitId = 3; }
        item rowB : ProgramWait { attribute :>> programId = 1; attribute :>> branchId = 2; attribute :>> incarnation = 2;
            attribute :>> generation = 1; attribute :>> cutId = 1; attribute :>> waitId = 3; }
        item packed : SubmittedDecodeRows { item :>> ticket = tb; ref :>> owners = (rowA,rowB); }
        item ackA : RevokedDecodeRow { item :>> ticket = tb; attribute :>> ordinal = 0; item :>> owner = rowA; }
        item ackB : RevokedDecodeRow { item :>> ticket = tb; attribute :>> ordinal = 1; item :>> owner = rowB; }
        item foreign : RevokedDecodeRow { item :>> ticket = ta; attribute :>> ordinal = 1; item :>> owner = rowB; }
        ChooseMetalForwardPacking(a,a,1,true,true,true) == HeadPacking::together and
            ChooseMetalForwardPacking(b,a,2,true,true,true) == HeadPacking::twoTickets and
            ChooseMetalForwardPacking(b,a,1,true,true,true) == HeadPacking::priorityOnly and
            not MetalRetirement::SameForwardContext(a,foreignLoad) and
            RegionAdmission::FitsBehindOneMetalCommand(0,0,1,4,11,12,-1,1,3,2,9) and
            not RegionAdmission::FitsBehindOneMetalCommand(0,0,1,5,11,12,-1,1,3,2,9) and
            not RegionAdmission::FitsBehindOneMetalCommand(0,0,1,4,12,12,20,1,3,2,9) and
            MetalRetirement::CanCopyRetiredWords(buf,buf,tb,2,true) and
            not MetalRetirement::CanCopyRetiredWords(buf,buf,ta,2,true) and
            not MetalRetirement::CanCopyRetiredWords(buf,recycled,tb,2,true) and
            not MetalRetirement::CanCopyRetiredWords(buf,buf,tb,3,true) and
            not MetalRetirement::CanCopyRetiredWords(buf,buf,tb,1,false) and
            RegionAdmission::ValidDecodePreparation((rowA,rowB),(-1,0),rowB,1) and
            RegionAdmission::ValidDecodePreparation((rowA,rowB),(0,1),packed.owners,2) and
            not RegionAdmission::ValidDecodePreparation((rowA,rowB),(0,0),packed.owners,2) and
            not RegionAdmission::ValidDecodePreparation((rowA,rowB),(-1,0),rowA,1) and
            not RegionAdmission::ValidDecodePreparation((rowA,rowB),(-1,0),rowB,2) and
            CollectMetalForward(buf,buf,tb,packed,true,true,true,(),true) == CollectMode::copyOriginal and
            CollectMetalForward(buf,buf,tb,packed,true,true,true,(ackA,ackA,foreign),true) == CollectMode::copyOriginal and
            CollectMetalForward(buf,recycled,tb,packed,true,true,true,ackA,true) == CollectMode::waitForOwner and
            CollectMetalForward(buf,recycled,tb,packed,true,true,true,(ackA,ackB),false) == CollectMode::drainOnly and
            CollectMetalForward(buf,buf,tb,packed,true,true,false,(),true) == CollectMode::drainOnly and
            CollectMetalForward(buf,buf,ta,packed,true,true,false,(ackA,ackB),false) == CollectMode::waitForOwner and
            CollectMetalForward(buf,buf,tb,packed,true,false,true,(),true) == CollectMode::waitForOwner
    }
    calc def WeightReadBoundary {
        return : Boolean;
        item activeLoad : LoadedModelBinding {
            attribute :>> graphPlanId = 7; attribute :>> tokenizerDomainId = 3; attribute :>> weightsId = 12;
        }
        item requested : StructuredRowKey {
            attribute :>> programId = 1; attribute :>> branchId = 1; attribute :>> incarnation = 2;
            attribute :>> generation = 1; attribute :>> cutId = 1; attribute :>> waitId = 3;
            attribute :>> executablePlan = 7; attribute :>> requiredHeadOrder = 11; attribute :>> selectorPolicyId = 0; attribute :>> rootVersion = 1; attribute :>> predecessorStep = 0;
            item :>> maskSource { attribute :>> tokenizerRevision = 3; attribute :>> emissionContext = 0;
                attribute :>> grammarRevision = 2; attribute :>> lrState = 1; attribute :>> factRevision = 5; }
        }
        item binary : HeadExecutable {
            item :>> model = activeLoad;
            attribute :>> binaryId = 42; attribute :>> expressionId = 11; attribute :>> packedRows = 2;
            attribute :>> candidateOnly = true; attribute :>> maxCandidates = 2; attribute :>> packBound = 1; attribute :>> deviceBound = 2;
            item :>> weightView { attribute :>> descriptorId = 3; attribute :>> weightsId = 12; attribute :>> tensorId = 4;
                attribute :>> allocationId = 9; attribute :>> generation = 3;
                attribute :>> packing = WeightPacking::split32; attribute :>> rows = 2; attribute :>> columns = 32;
                attribute :>> blocksPerRow = 1; attribute :>> baseBytes = 16; attribute :>> extentBytes = 36;
                attribute :>> capacity = 52; attribute :>> addressLimit = 64; }
        }
        item evidence : SparseHeadEvidence {
            item :>> model = activeLoad; item :>> row = requested;
            item :>> useFacts { attribute :>> graphRev = 2; attribute :>> hiddenInput = 6; attribute :>> projectionPort = 7;
                attribute :>> greedyInput = 7; attribute :>> greedyNode = 8; attribute :>> readerIds = (8);
                attribute :>> exportedScores = false; attribute :>> adjacentProjectionGreedy = true; attribute :>> scopedAndComplete = true;
                item :>> weight { attribute :>> tensorId = 4; attribute :>> rows = 2; attribute :>> columns = 32; attribute :>> decodeId = 1; } }
            item :>> weightRead { attribute :>> descriptorId = 3; attribute :>> allocationId = 9; attribute :>> generation = 3;
                attribute :>> weightsId = 12; attribute :>> binaryId = 42; attribute :>> decodeId = 1;
                attribute :>> referenceDecodeId = 1; attribute :>> usedPairsExact = false;
                attribute :>> sourceBytesExact = true; attribute :>> addressLaw = true; }
            attribute :>> requestedHidden = 6; attribute :>> requestedToken = 8; attribute :>> referenceReduction = 11;
            attribute :>> entryReduction = 11; attribute :>> completeColumns = true; attribute :>> weightLeaseHeldThroughFence = true;
            attribute :>> originalMaskReceipts = true; attribute :>> qualifiedBinary = true; attribute :>> binaryId = 42;
        }
        item checkedPairs : ReadQualification {
            attribute :>> descriptorId = 3; attribute :>> allocationId = 9; attribute :>> generation = 3;
            attribute :>> weightsId = 12; attribute :>> binaryId = 43; attribute :>> decodeId = 2;
            attribute :>> referenceDecodeId = 1; attribute :>> usedPairsExact = true;
            attribute :>> sourceBytesExact = true; attribute :>> addressLaw = true;
        }
        item floatSource : InferenceRegion::ProjectionWeight {
            attribute :>> tensorId = 4; attribute :>> rows = 2; attribute :>> columns = 32; attribute :>> decodeId = 2;
        }
        item recycled : MatrixView {
            attribute :>> descriptorId = 3; attribute :>> weightsId = 12; attribute :>> tensorId = 4;
            attribute :>> allocationId = 9; attribute :>> generation = 4; attribute :>> packing = WeightPacking::split32;
            attribute :>> rows = 2; attribute :>> columns = 32; attribute :>> blocksPerRow = 1;
            attribute :>> baseBytes = 16; attribute :>> extentBytes = 36; attribute :>> capacity = 52; attribute :>> addressLimit = 64;
        }
        RowCanUseHead(binary,evidence,activeLoad,requested,2,2,2) and
            ReadableProjection(evidence.useFacts.weight,binary.weightView,checkedPairs,12,43,true) and
            not ReadableProjection(evidence.useFacts.weight,binary.weightView,checkedPairs,12,42,true) and
            not ReadableProjection(floatSource,binary.weightView,evidence.weightRead,12,42,true) and
            not ReadableProjection(evidence.useFacts.weight,recycled,evidence.weightRead,12,42,true) and
            not ReadableProjection(evidence.useFacts.weight,binary.weightView,evidence.weightRead,13,42,true) and
            not ReadableProjection(evidence.useFacts.weight,binary.weightView,evidence.weightRead,12,42,false)
    }
    calc def SparseHeadLowering {
        return : Boolean;
        item scoreUse : MaskedHeadUses {
            attribute :>> graphRev = 2; attribute :>> hiddenInput = 6; attribute :>> projectionPort = 7; attribute :>> greedyInput = 7;
            attribute :>> greedyNode = 8; attribute :>> readerIds = (8);
            attribute :>> exportedScores = false; attribute :>> adjacentProjectionGreedy = true; attribute :>> scopedAndComplete = true;
        }
        LegalSparseHead(scoreUse,2,6,8,11,11,true) and not LegalSparseHead(scoreUse,2,9,8,11,11,true) and not LegalSparseHead(scoreUse,3,6,8,11,11,true) and
            not LegalSparseHead(scoreUse,2,6,8,11,12,true) and not LegalSparseHead(scoreUse,2,6,8,11,11,false)
    }
    calc def FeasibleProtectedHead {
        in item headBinary : HeadExecutable[0..1]; in item budget : HeadServiceReservation[0..1];
        return : Boolean;
        headBinary->SequenceFunctions::size() == 1 and (budget->SequenceFunctions::size() == 0 or
            MeetsHeadReservation(budget,headBinary.packBound,headBinary.deviceBound))
    }
    action def PackStructuredHeads {
        doc /* The owner supplies readiness from its mask, prefix, chunk and state checks. The pair uses a single immutable head executable. Both solo offers are tested again at shape one. Submitting the peer separately needs a spare capacity grant consistent with the priority reservation. IssueStructuredWave binds each admitted row and its complete sparse evidence at the chosen shape. */
        in item active : LoadedModelBinding;
        in item common : HeadExecutable[0..1]; in item soloB : HeadExecutable[0..1]; in item soloA : HeadExecutable[0..1];
        in item pairProofB : SparseHeadEvidence[0..1]; in item pairProofA : SparseHeadEvidence[0..1];
        in item soloProofB : SparseHeadEvidence[0..1]; in item soloProofA : SparseHeadEvidence[0..1];
        in activeGraph : Integer;
        in item priority : StructuredRowKey; in item peer : StructuredRowKey;
        in item priorityBudget : HeadServiceReservation[0..1];
        in priorityEligible : Boolean; in peerEligible : Boolean;
        in peerSingleGrant : Boolean;
        in priorityCount : Integer; in peerCount : Integer; in freeSlots : Integer;
        out decision : HeadPacking = ChooseHeadPacking(freeSlots,
            priorityEligible and FeasibleProtectedHead(common,priorityBudget) and RowCanUseHead(common,pairProofB,active,priority,activeGraph,2,priorityCount),
            peerEligible and RowCanUseHead(common,pairProofA,active,peer,activeGraph,2,peerCount),
            priorityEligible and FeasibleProtectedHead(soloB,priorityBudget) and RowCanUseHead(soloB,soloProofB,active,priority,activeGraph,1,priorityCount),
            peerEligible and peerSingleGrant and RowCanUseHead(soloA,soloProofA,active,peer,activeGraph,1,peerCount));
    }
    calc def MixedHeadOrders {
        return : Boolean;
        item headBinary : HeadExecutable {
            item :>> model {
                attribute :>> weightsId = 1; attribute :>> graphPlanId = 5; attribute :>> tokenizerDomainId = 3;
            }
            attribute :>> binaryId = 51; attribute :>> expressionId = 11;
            attribute :>> packedRows = 2; attribute :>> candidateOnly = true; attribute :>> maxCandidates = 3; attribute :>> packBound = 2; attribute :>> deviceBound = 5;
        }
        item budget : HeadServiceReservation {
            attribute :>> wake = 5; attribute :>> actorLag = 1; attribute :>> slotFree = 3; attribute :>> deviceFree = 5;
            attribute :>> olderRetired = 9; attribute :>> adopt = 2; attribute :>> deadline = 15;
        }
        FeasibleProtectedHead(headBinary,budget) and not MeetsHeadReservation(budget,2,6) and
            CoversHeadRow(headBinary,headBinary.model,2,11,3) and not CoversHeadRow(headBinary,headBinary.model,2,12,3) and
            not CoversHeadRow(headBinary,headBinary.model,1,11,3) and not CoversHeadRow(headBinary,headBinary.model,2,11,4) and
            ChooseHeadPacking(1,true,true,false,false) == HeadPacking::together and
            ChooseHeadPacking(2,true,false,true,true) == HeadPacking::twoTickets and
            ChooseHeadPacking(1,true,false,true,true) == HeadPacking::priorityOnly and
            ChooseHeadPacking(2,true,false,false,true) == HeadPacking::peerOnly and
            ChooseHeadPacking(0,true,true,true,true) == HeadPacking::defer
    }
    calc def SparseBatchBoundary {
        return : Boolean;
        ChooseGreedyHead(true,1,2048,2048,true,true) == GreedyHead::sparseGather and
        ChooseGreedyHead(true,3,2049,2048,true,true) == GreedyHead::denseMasked and
        ChooseGreedyHead(true,0,3,2048,true,true) == GreedyHead::decline and
        ChooseGreedyHead(false,1,2,2048,true,true) == GreedyHead::decline and
        ChooseGreedyHead(true,1,2,2048,true,false) == GreedyHead::denseMasked and
        ChooseGreedyHead(true,1,2049,2048,false,true) == GreedyHead::decline
    }
}
