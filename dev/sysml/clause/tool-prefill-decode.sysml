// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ToolPrefillDecode {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import SequenceFunctions::subsequence;
    private import InferenceRegion::*;
    private import RegionSelection::*;
    private import CausalChunkLowering::*;
    private import FlashRowPacking::*;
    private import MixedAdmission::*;
    private import RegionAdmission::*;
    private import BranchIdentity::SameBranchInstance;
    private import ParkedPrefix::DeviceTableBinding;
    private import ProgramBranchOwner::ProgramWait;
    private import MetalRetirement::MetalSubmissionKey;
    private import MetalRetirement::MixedResultLease;
    private import MetalRetirement::MixedValueKind;
    private import MetalRetirement::FitsMixedPayload;
    private import MetalRetirement::AcceptMetalRetirement;
    private import ProgramBranchOwner::SameProgramWait;
    private import ProgramBranchOwner::AdoptProgramRow;
    private import ClauseResumption::CanAdoptAfterResume;
    private import Kontinuum::kontinuumEngine;

    calc def AdmitHeadObservation {
        doc /* A occupies the older slot, B the younger. Each original command has a certified terminal/visibility bound and private result custody. The timer books at most one native observation on a fence turn within the eight-permit service reservation. */
        in item effects : InferenceRegion::PeerCutUses;
        in olderDeviceFree : Integer; in aSubmit : Integer; in bSubmit : Integer;
        in aGpu : Integer; in aVisibility : Integer; in bGpu : Integer; in bVisibility : Integer;
        in start : Integer; in lastB : Integer; in oneProbeFits : Boolean; in qualifiedVisibility : Boolean;
        return : Boolean;
        attribute aDone : Integer = (if olderDeviceFree > aSubmit ? olderDeviceFree else aSubmit)+aGpu;
        attribute bDone : Integer = (if aDone > bSubmit ? aDone else bSubmit)+bGpu;
        olderDeviceFree >= 0 and aSubmit >= 0 and bSubmit >= aSubmit and aGpu >= 0 and bGpu >= 0 and
            SharedAttentionRules::IndependentPeerCut(effects) and aVisibility >= 0 and bVisibility >= 0 and oneProbeFits and qualifiedVisibility and
            TwoRetirementsFit(start,lastB,aDone+aVisibility,bDone+bVisibility,4,8)
    }
    calc def HeadObservationBoundary {
        return : Boolean;
        item separate : InferenceRegion::PeerCutUses { attribute :>> complete=true; attribute :>> jointCommit=false;
            attribute :>> peerDependsOn=(2,4,6); attribute :>> childMayChange=(7,8); }
        item sharedFailure : InferenceRegion::PeerCutUses { attribute :>> complete=true; attribute :>> jointCommit=false;
            attribute :>> peerDependsOn=(2,4,6); attribute :>> childMayChange=(7,6); }
        item a : MetalSubmissionKey { attribute :>> queueInstance=7; attribute :>> slotId=0; attribute :>> submitEpoch=1; }
        item reused : MetalSubmissionKey { attribute :>> queueInstance=7; attribute :>> slotId=0; attribute :>> submitEpoch=3; }
        attribute ok : MetalRetirement::CommandObservation = MetalRetirement::CommandObservation::succeeded;
        attribute bad : MetalRetirement::CommandObservation = MetalRetirement::CommandObservation::failed;
        attribute oneProbeFits : Boolean = ThreadActorWake::ControlTurnBudget(0,1,1,0) <= 1;
        MetalRetirement::ObserveOriginalHead(a,a,101,101,true,ok,true) == MetalRetirement::HeadEvidence::hasResult and
            MetalRetirement::ObserveOriginalHead(a,a,101,101,true,ok,false) == MetalRetirement::HeadEvidence::pending and
            MetalRetirement::ObserveOriginalHead(a,a,101,101,true,bad,false) == MetalRetirement::HeadEvidence::hasFailure and
            MetalRetirement::ObserveOriginalHead(reused,a,103,101,true,ok,true) == MetalRetirement::HeadEvidence::pending and
            AdmitHeadObservation(separate,0,0,3,6,2,8,1,2,3,oneProbeFits,true) and
            ThreadActorWake::ControlTurnBudget(0,2,1,0) > 1 and
            ProbeDue(3,0,2,true,false) and ProbeDue(3,1,3,true,false) and
            not ProbeDue(3,1,2,true,false) and not ProbeDue(3,0,2,true,true) and
            not ProbeDue(3,1,3,false,false) and
            ThreadActorWake::TailNoticeCleanupElidable(true,1,4,1,4,0,0) and
            not ThreadActorWake::TailNoticeCleanupElidable(true,1,5,1,4,0,0) and
            not AdmitHeadObservation(sharedFailure,0,0,3,6,2,8,1,2,3,true,true) and
            not AdmitHeadObservation(separate,0,0,3,6,2,8,1,3,3,true,true) and
            not AdmitHeadObservation(separate,0,0,3,6,15,8,1,2,3,true,true) and
            not AdmitHeadObservation(separate,0,0,3,6,2,8,15,2,3,true,true) and
            not AdmitHeadObservation(separate,0,0,3,6,2,8,1,2,3,false,true)
    }

    action def DecideToolBatch {
        in item selection : MixedSelection;
        in aFamilyId : Integer;
        in bFamilyId : Integer;
        in factsId : Integer;
        in item budget : DecodeBudget;
        in remainingA : Integer;
        in receiptReserved : Boolean;
        in requiredFinalBytes : Integer; in reservedFinalBytes : Integer;
        in singletonEligible : Boolean;
        assert constraint { remainingA >= 0 }
        out grantA : Integer = if aFamilyId == bFamilyId ?
            LargestAdmittedChunk(selection,aFamilyId,factsId,budget,remainingA,
                ToolReturnLimit(remainingA,receiptReserved,requiredFinalBytes,reservedFinalBytes)) else 0;
        out dispatch : Dispatch = RouteDispatch(budget,grantA,singletonEligible);
        out grantB : Integer = if dispatch == Dispatch::mixed or dispatch == Dispatch::decodeOnly ? 1 else 0;
    }
    action def SubmitMixedToolChunk {
        doc /* Successful mixed dispatch for dense causal attention. Freeze B first, then contiguous A inputs. Each query reads just its own prefix up through its position. Retirement permits independent actor deliveries. */
        action admission : DecideToolBatch;
        in item b : CurrentDecodeInput;
        in item bOffer : MixedBranchOffer;
        in item a : MixedBranchOffer;
        bind b.work = bOffer;
        bind admission.bFamilyId = bOffer.mixedFamilyId;
        bind admission.aFamilyId = a.mixedFamilyId;
        in item aRoot : DeviceTableBinding;
        in aStart : Integer;
        in knownSuffix : Integer[1..*] ordered nonunique;
        out item ticket : MetalSubmissionKey;
        assert constraint { admission.dispatch == Dispatch::mixed and admission.grantB == 1 and
            admission.remainingA == knownSuffix->size() and a.invocation.plan.modelPhase == ModelPhase::prefill and
            a.invocation.knownBeforeBoundary == admission.remainingA and a.runnable and a.grantedInputs >= admission.grantA and
            b.work.runnable and b.work.grantedInputs >= 1 and
            SameBranchInstance(a.branchId,a.incarnation,aRoot.owner.branchId,aRoot.owner.incarnation) and
            not SameBranchInstance(a.branchId,a.incarnation,b.work.branchId,b.work.incarnation) }
        out requestRoots : Integer[2] ordered nonunique = (b.tableRoot.bindingId,aRoot.bindingId);
        out bPosition : Integer = b.kvEnd;
        out acceptedInputsOnSuccess : Integer[1..*] ordered nonunique = knownSuffix->subsequence(1,admission.grantA);
        out queryOffsets : Integer[3] ordered = (0,1,1 + admission.grantA);
        out bSourceOrdinal : Integer = 0;
        out item bOutputFor : ProgramWait = b.work;
        out item aReceiptFor : ProgramWait = a;
        out aAcceptedEndOnSuccess : Integer = aStart + admission.grantA;
        out aNeedsNextToken : Boolean = admission.grantA == admission.remainingA;
        out aSourceOrdinal : Integer[0..1];
        assert constraint { if aNeedsNextToken ? aSourceOrdinal == admission.grantA else aSourceOrdinal->size() == 0 }
    }
    calc def MixedWritePositions {
        in item writes : PagedCell[1..*] ordered;
        in bRoot : Integer; in bPos : Integer; in aRoot : Integer; in aStart : Integer; in grantA : Integer;
        return : Boolean;
        grantA > 0 and writes->size() == grantA+1 and bRoot != aRoot and
            writes#(1).root == bRoot and writes#(1).position == bPos and
            (1..grantA)->ControlFunctions::forAll { in j : Integer;
                item w : PagedCell = writes#(j+1); w.root == aRoot and w.position == aStart+j-1 }
    }
    action def SubmitSelectedTail {
        doc /* Optional mixed lowering. Charge its actual cost to B's budget. Keep scatter and all earlier layers at full active width. Query completion, result copies and branch publication use original row identity under the same ticket. */
        action mixed : SubmitMixedToolChunk;
        in item uses : LastLayerUses; in item tailWrites : PagedCell[1..*] ordered;
        in item tailReads : PagedCell[1..*] ordered nonunique; in pageTokens : Integer;
        in exactFrozenBindings : Boolean; in scatterVisible : Boolean;
        in item kernelEntry : SelectedTailEntry; in selectedBinary : Integer;
        in item frozenTiles : FrozenTileReads[0..1]; in remainingBTicks : Integer; in liveCostContext : Integer;
        in item flashQuote : FlashServiceQuote[0..1];
        in item tileGrant : FlashReadGrant[0..1];
        assert constraint { CoversSelectedTail(kernelEntry,selectedBinary,mixed.admission.aFamilyId,1+mixed.admission.grantA,
                if mixed.aNeedsNextToken ? 2 else 1) and
            (if kernelEntry.attentionFamily == AttentionFamily::compactCow8Group ?
                flashQuote->size() == 1 and frozenTiles->size() == 1 and tileGrant->size() == 1 and
                    HoldsFlashTiles(tileGrant,frozenTiles,kernelEntry.compactAttentionDispatch,mixed.ticket) and
                    frozenTiles.bRoot == mixed.b.tableRoot.bindingId and
                    frozenTiles.aRoot == mixed.aRoot.bindingId and frozenTiles.bPos == mixed.bPosition and
                    frozenTiles.aPos == (if mixed.aNeedsNextToken ? mixed.aStart+mixed.admission.grantA-1 else -1) and
                    FlashMeetsBudget(flashQuote,kernelEntry.flashPair.compact,frozenTiles,liveCostContext,remainingBTicks) else true) and
            CanSelectFinalQueries(uses,mixed.admission.aFamilyId,mixed.admission.factsId,mixed.admission.grantA,mixed.admission.remainingA) and
            MixedWritePositions(tailWrites,mixed.b.tableRoot.bindingId,mixed.bPosition,mixed.aRoot.bindingId,mixed.aStart,mixed.admission.grantA) and
            LayerReadyForQueries(tailWrites,tailReads,1+mixed.admission.grantA,pageTokens,exactFrozenBindings,scatterVisible) }
        out sourceOrdinals : Integer[1..2] ordered = if mixed.aNeedsNextToken ? (0,mixed.admission.grantA) else 0;
    }
    action def ResolveMixedResult {
        doc /* Retire into the command's retained destinations. The actor can consume A's bounded extent/hidden receipt and B's candidate independently. The candidate enters structured review before an external cut. */
        action issued : SubmitSelectedTail;
        in item lease : MixedResultLease; bind lease.ticket = issued.mixed.ticket;
        bind lease.hiddenBytes = issued.mixed.admission.reservedFinalBytes;
        in item notice : MetalSubmissionKey; in destinationGeneration : Integer;
        in completedAtFifoHead : Boolean; in firstRetirement : Boolean; in succeeded : Boolean;
        in returned : MixedValueKind[0..*] ordered nonunique;
        in item currentA : ProgramWait; in item currentB : ProgramWait;
        in aLive : Boolean; in bLive : Boolean; in aPermit : Boolean; in bPermit : Boolean;
        in aPlanAndRootCurrent : Boolean; in bPlanAndRootCurrent : Boolean;
        in aWonOneShot : Boolean; in aEnteredTarget : Boolean; in aCurrentAtLanding : Boolean;
        out retired : Boolean = destinationGeneration == lease.destinationGeneration and
            AcceptMetalRetirement(notice.queueInstance,notice.slotId,notice.submitEpoch,lease.ticket.queueInstance,
                lease.ticket.slotId,lease.ticket.submitEpoch,completedAtFifoHead,firstRetirement);
        attribute retained : Boolean = retired and succeeded and FitsMixedPayload(lease,issued.mixed.aNeedsNextToken,
            issued.mixed.admission.requiredFinalBytes,returned);
        out sendBToReview : Boolean = AdoptProgramRow(SameProgramWait(issued.mixed.bOutputFor,currentB) and bPlanAndRootCurrent,
            retained,bLive,bPermit);
        attribute claimA : Boolean = AdoptProgramRow(SameProgramWait(issued.mixed.aReceiptFor,currentA) and aPlanAndRootCurrent,
            retained,aLive,aPermit);
        out advanceA : Boolean = CanAdoptAfterResume(claimA,aWonOneShot,aEnteredTarget,aCurrentAtLanding);
        out aAcceptedEnd : Integer[0..1]; out aHiddenReturnOrdinal : Integer[0..1];
        assert constraint { (if advanceA ? aAcceptedEnd == issued.mixed.aAcceptedEndOnSuccess else aAcceptedEnd->size() == 0)
            and (if advanceA and issued.mixed.aNeedsNextToken ? aHiddenReturnOrdinal == 1 else aHiddenReturnOrdinal->size() == 0) }
    }
    calc def MixedReturnBoundary {
        return : Boolean;
        item room : MixedResultLease {
            attribute :>> tokenCells = 1; attribute :>> hiddenBytes = 4;
        }
        ToolReturnLimit(3,true,4,4) == 3 and ToolReturnLimit(3,true,4,3) == 2 and
            ToolReturnLimit(1,true,4,3) == 0 and ToolReturnLimit(3,false,4,4) == 0 and
            FitsMixedPayload(room,false,4,MixedValueKind::selectedToken) and
            FitsMixedPayload(room,true,4,(MixedValueKind::selectedToken,MixedValueKind::finalHidden)) and
            not FitsMixedPayload(room,true,5,(MixedValueKind::selectedToken,MixedValueKind::finalHidden)) and
            not FitsMixedPayload(room,true,4,(MixedValueKind::finalHidden,MixedValueKind::selectedToken)) and
            not FitsMixedPayload(room,false,4,(MixedValueKind::selectedToken,MixedValueKind::finalHidden)) and
            not CanAdoptAfterResume(true,true,false,true) and not CanAdoptAfterResume(true,true,true,false)
    }
    calc def SelectiveTailBoundary {
        return : Boolean;
        item ordinary : LastLayerUses {
            attribute :>> familyId = 8; attribute :>> factsId = 9; attribute :>> finalLayer = true;
            attribute :>> completeUses = true; attribute :>> kvDependsOnlyOnLayerInput = true;
            attribute :>> tailOnlyProducesHidden = true; attribute :>> otherHiddenRows = 0;
        }
        item observed : LastLayerUses {
            attribute :>> familyId = 8; attribute :>> factsId = 9; attribute :>> finalLayer = true;
            attribute :>> completeUses = true; attribute :>> kvDependsOnlyOnLayerInput = true;
            attribute :>> tailOnlyProducesHidden = true; attribute :>> otherHiddenRows = 1;
        }
        item b : PagedCell { attribute :>> root = 52; attribute :>> position = 21; attribute :>> page = 3; }
        item a : PagedCell { attribute :>> root = 41; attribute :>> position = 13; attribute :>> page = 1; }
        item aliased : PagedCell { attribute :>> root = 41; attribute :>> position = 13; attribute :>> page = 3; }
        item firstA : PagedCell { attribute :>> root = 41; attribute :>> position = 12; attribute :>> page = 1; }
        item lastA : PagedCell { attribute :>> root = 41; attribute :>> position = 14; attribute :>> page = 1; }
        item full : SelectedTailEntry {
            attribute :>> familyId = 8; attribute :>> binaryId = 23; attribute :>> evidenceBinaryId = 23;
            attribute :>> attentionFamily = AttentionFamily::registered;
            attribute :>> originalAttentionDispatch = 21; attribute :>> compactAttentionDispatch = 22;
            attribute :>> kvRows = 4; attribute :>> queryRows = 2; attribute :>> sameObservedWordOrder = true;
            attribute :>> usesOriginalQueryPositions = true; attribute :>> returnsInSelectedOrder = true;
        }
        CanSelectFinalQueries(ordinary,8,9,3,3) and CanSelectFinalQueries(ordinary,8,9,2,3) and
            not CanSelectFinalQueries(observed,8,9,3,3) and not CanSelectFinalQueries(ordinary,8,10,3,3) and
            LayerReadyForQueries((b,a),(a,b),2,8,true,true) and
            not LayerReadyForQueries((b,aliased),(b,a),2,8,true,true) and
            not LayerReadyForQueries((b,a),(aliased,b),2,8,true,true) and
            not LayerReadyForQueries((b,a),(a,b),2,8,true,false) and not SafeWriterAtRead(a,aliased,8) and
            MixedWritePositions((b,firstA,a,lastA),52,21,41,12,3) and
            not MixedWritePositions((b,firstA,lastA,a),52,21,41,12,3) and
            CoversSelectedTail(full,23,8,4,2) and not CoversSelectedTail(full,23,8,3,1) and
            not CoversSelectedTail(full,24,8,4,2)
    }
    calc def FlashTailBoundary {
        return : Boolean;
        item grouped : FlashDispatch {
            attribute :>> dispatchId = 40; attribute :>> staging = Staging::cow8; attribute :>> queryRows = 4;
            attribute :>> dim = 64; attribute :>> target = 1; attribute :>> headsPerKV = 7;
            attribute :>> halfKV = true; attribute :>> pageTokens = 16; attribute :>> helperMath = 6; attribute :>> mergeMath = 7;
        }
        item single : FlashDispatch {
            attribute :>> dispatchId = 41; attribute :>> staging = Staging::singleRow; attribute :>> queryRows = 2;
            attribute :>> dim = 64; attribute :>> target = 1; attribute :>> headsPerKV = 7;
            attribute :>> halfKV = true; attribute :>> pageTokens = 16; attribute :>> helperMath = 6; attribute :>> mergeMath = 7;
        }
        item pair : FlashPairEvidence {
            item :>> original = grouped; item :>> compact = single;
            attribute :>> checkedOriginal = 40; attribute :>> checkedCompact = 41;
            attribute :>> operatorWordsQualified = true; attribute :>> tileReadLeaseQualified = true;
            attribute :>> maskedPaddingRefines = true; attribute :>> scratchMapQualified = true;
        }
        item executable : SelectedTailEntry {
            attribute :>> familyId = 8; attribute :>> binaryId = 23; attribute :>> evidenceBinaryId = 23;
            attribute :>> kvRows = 4; attribute :>> queryRows = 2; attribute :>> sameObservedWordOrder = true;
            attribute :>> usesOriginalQueryPositions = true; attribute :>> returnsInSelectedOrder = true;
            attribute :>> attentionFamily = AttentionFamily::compactCow8Group; attribute :>> originalAttentionDispatch = 40;
            attribute :>> compactAttentionDispatch = 41; item :>> flashPair = pair;
        }
        item longQuote : FlashServiceQuote {
            attribute :>> dispatchId = 41; attribute :>> readSetId = 17; attribute :>> shapeRows = 2;
            attribute :>> fixedTicks = 10; attribute :>> ticksPerStaging = 1; attribute :>> bounded = true; attribute :>> costContext = 31;
        }
        item longReads : FrozenTileReads {
            attribute :>> readSetId = 17; attribute :>> bRoot = 52; attribute :>> aRoot = 41;
            attribute :>> bPos = 149; attribute :>> aPos = 142;
            attribute :>> bPages = (0,1,2,3,4,5,6,7,92,93); attribute :>> aPages = (0,1,2,3,4,5,6,7,81);
        }
        item shortReads : FrozenTileReads {
            attribute :>> readSetId = 18; attribute :>> bRoot = 52; attribute :>> aRoot = 41;
            attribute :>> bPos = 21; attribute :>> aPos = 14;
            attribute :>> bPages = (92,93); attribute :>> aPages = 81;
        }
        item issued : MetalSubmissionKey {
            attribute :>> queueInstance = 2; attribute :>> slotId = 0; attribute :>> submitEpoch = 12;
        }
        item nextIssue : MetalSubmissionKey {
            attribute :>> queueInstance = 2; attribute :>> slotId = 0; attribute :>> submitEpoch = 13;
        }
        item grant : FlashReadGrant {
            item :>> ticket = issued; attribute :>> readSetId = 17; attribute :>> compactDispatch = 41;
            attribute :>> wholeTilesHeld = true; attribute :>> allReadsOrdered = true; attribute :>> paddingPremiseMet = true;
        }
        CoversSelectedTail(executable,23,8,4,2) and not QualifiedFlashPair(pair,40,42,4,2) and
            ReadSetStagings(shortReads,Staging::cow8) == 3 and ReadSetStagings(shortReads,Staging::singleRow) == 3 and
            ReadSetStagings(longReads,Staging::cow8) == 11 and ReadSetStagings(longReads,Staging::singleRow) == 19 and
            FlashMeetsBudget(longQuote,single,longReads,31,29) and not FlashMeetsBudget(longQuote,single,longReads,31,28) and
            not FlashMeetsBudget(longQuote,single,shortReads,31,29) and not FlashMeetsBudget(longQuote,single,longReads,32,29) and
            HoldsFlashTiles(grant,longReads,41,issued) and not HoldsFlashTiles(grant,longReads,41,nextIssue) and
            not HoldsFlashTiles(grant,shortReads,41,issued)
    }
    dependency describeMixedTarget from MixedRegionFamily to kontinuumEngine::compilerPlane::graphIr;
    dependency admitMixedRegime from MixedShapeAdmitted to kontinuumEngine::compilerPlane::extensionRegistry;
    dependency grantInputPositions from DecideToolBatch to kontinuumEngine::runtimePlane::batchCoalescer;
    dependency executeFrozenChunk from SubmitMixedToolChunk to kontinuumEngine::kernelPlane::substrate;

    action def CompleteServiceRound {
        doc /* Successful retirement projection for a continuously ready B with an admitted singleton. The mixed candidate comes from the ordinary admission decision. The fallback needs a current A singleton including the correct final/partial output and budget for the following B. Recheck the staged epoch and consume the original ticket once. */
        in item prior : ServiceLedger;
        in skipLimit : Integer;
        action ordinary : DecideToolBatch;
        bind ordinary.remainingA = prior.remainingA;
        in legalSoloA : Boolean;
        in prefillCostBound : Integer;
        in followingDecodeCostBound : Integer;
        in availableSlack : Integer;
        in stagedEpoch : Integer;
        in matchingSuccessfulRetirement : Boolean;
        in soloFinalBytes : Integer;
        attribute safeSoloPair : Boolean = legalSoloA and prefillCostBound + followingDecodeCostBound <= availableSlack and
            ToolReturnLimit(prior.remainingA,ordinary.receiptReserved,soloFinalBytes,ordinary.reservedFinalBytes) >= 1;
        attribute solo : Boolean = GiveSoloPrefill(prior.remainingA,prior.skippedA,skipLimit,ordinary.grantA,safeSoloPair);
        out aGrant : Integer = if solo ? 1 else ordinary.grantA;
        out bGrant : Integer = if solo ? 0 else 1;
        out item following : ServiceLedger;
        attribute accepted : Boolean = matchingSuccessfulRetirement and stagedEpoch == prior.epoch;
        assert constraint { skipLimit > 0 and prior.skippedA <= skipLimit and ordinary.singletonEligible and ordinary.grantB == 1 and
            prefillCostBound >= 0 and followingDecodeCostBound >= 0 and availableSlack >= 0 }
        assert constraint { following.remainingA == prior.remainingA - (if accepted ? aGrant else 0) and
            following.servedB == prior.servedB + (if accepted ? bGrant else 0) and
            following.epoch == prior.epoch + (if accepted ? 1 else 0) and
            following.skippedA == (if accepted ? NextSkipped(prior.remainingA,aGrant,prior.skippedA,skipLimit) else prior.skippedA) }
    }
    action def ConsecutiveServiceRounds {
        doc /* Re-evaluate offers, KV grants and slack on each dispatch. Only the ledger and profile threshold carry to the next round. */
        action earlier : CompleteServiceRound;
        action later : CompleteServiceRound;
        flow from earlier.following to later.prior;
        bind earlier.skipLimit = later.skipLimit;
        first earlier then later;
    }
    calc def SoloOnlyRounds {
        doc /* Successful-round trace with B continuously ready, no mixed lowering and a safe standalone pair in every round. */
        in remainingA : Integer;
        in skippedA : Integer;
        in skipLimit : Integer;
        return : Integer;
        attribute grantA : Integer = if GiveSoloPrefill(remainingA,skippedA,skipLimit,0,true) ? 1 else 0;
        if remainingA <= 0 or skipLimit <= 0 ? 0 else
            1 + SoloOnlyRounds(remainingA - grantA,NextSkipped(remainingA,grantA,skippedA,skipLimit),skipLimit)
    }
    calc def CarryPrefillCredit {
        return : Boolean;
        attribute firstSkip : Integer = NextSkipped(3,0,0,2);
        attribute due : Integer = NextSkipped(3,0,firstSkip,2);
        firstSkip == 1 and due == 2 and NextSkipped(3,0,due,2) == due and
            not GiveSoloPrefill(3,firstSkip,2,0,true) and GiveSoloPrefill(3,due,2,0,true) and
            not GiveSoloPrefill(3,due,2,1,true) and not GiveSoloPrefill(3,due,2,0,false) and
            NextSkipped(3,1,due,2) == 0 and not GiveSoloPrefill(2,0,2,0,true) and SoloOnlyRounds(3,0,2) == 9
    }

    calc def ThreePlusOne {
        return : Boolean;
        item selected : MixedSelection {
            item :>> family {
                attribute :>> familyId = 17; attribute :>> supportsDecodeAndPrefill = true;
                attribute :>> isolatedCausalAttention = true; attribute :>> rowLocalOutputs = true;
            }
            attribute :>> factsId = 4;
            attribute :>> partialChunks = (1,2); attribute :>> finalChunks = 3;
        }
        item room : DecodeBudget {
            attribute :>> bReady = true; attribute :>> bGrant = true;
            attribute :>> requestSlots = 2; attribute :>> inputBudget default = 4;
            attribute :>> writableA = 3; attribute :>> timelyChunks default = (1,2,3);
        }
        item tight : DecodeBudget {
            attribute :>> bReady = true; attribute :>> bGrant = true;
            attribute :>> requestSlots = 2; attribute :>> inputBudget = 3;
            attribute :>> writableA = 3; attribute :>> timelyChunks = (1,2,3);
        }
        item deadline : DecodeBudget {
            attribute :>> bReady = true; attribute :>> bGrant = true;
            attribute :>> requestSlots = 2; attribute :>> inputBudget = 4;
            attribute :>> writableA = 3; attribute :>> timelyChunks = 1;
        }
        attribute full : Integer = LargestAdmittedChunk(selected,17,4,room,3,3);
        attribute chunk : Integer = LargestAdmittedChunk(selected,17,4,tight,3,3);
        full == 3 and chunk == 2 and LargestAdmittedChunk(selected,17,4,deadline,3,3) == 1 and
            RouteDispatch(room,full,true) == Dispatch::mixed and
            LargestAdmittedChunk(selected,17,5,room,3,3) == 0 and RouteDispatch(room,0,true) == Dispatch::decodeOnly
    }
}
