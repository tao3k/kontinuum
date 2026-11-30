// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package EngineVerification {
    private import ScalarValues::*;
    private import InferenceRegion::*;
    private import RegionSelection::LegalRopeScatter;
    private import RegionSelection::CoversRegionContract;
    private import RegionSelection::CoversPartition;
    private import RegionSelection::RegionChoice;
    private import RegionSelection::QualifiedRegion;
    private import RegionSelection::WeightOperandMode;
    private import FusedRegionBackend::*;
    private import CaptureReplay::CanReplay;
    private import MetalRetirement::AcceptMetalRetirement;
    private import ProgramBranchOwner::AdoptProgramRow;
    private import Kontinuum::kontinuumEngine;
    private import KontinuumRequirements::modelParametricExecution;
    private import KontinuumRequirements::controlAndActorAtomicity;
    private import ClauseResumption::OneShotCellState;
    private import ClauseResumption::PrevalidatedOneShotNextState;
    private import ClauseResumption::PrevalidatedOneShotMayJump;
    private import ClauseResumption::StepOneShotPromote;
    private import ClauseResumption::PromotedReplayHasBranchAuthority;
    private import ThreadActorWake::NurseryRefillAllowed;
    private import ThreadActorWake::ActorNurseryCancelZeroOrphans;
    private import ThreadActorWake::DirectReplyCompletionSafe;

    private import SharedAttentionRules::TwoForecastRows;
    private import SharedAttentionRules::RowsThroughConsumerCuts;
    private import SharedAttentionRules::MayVerifyPrefixTree;
    private import EditRoundOwner::MatchedEditPrefix;
    private import EditRoundOwner::VerifiedReturnCount;

    calc def BudgetedTreeBoundary {
        attribute sharedIds : Integer = MatchedEditPrefix((1,0,0),(1,2,3),0);
        attribute three : Integer = TwoForecastRows(3,3,3,sharedIds);
        attribute four : Integer = TwoForecastRows(4,3,3,sharedIds);
        return : Boolean;
        sharedIds == 1 and three == 4 and four == 6 and
            RowsThroughConsumerCuts(2,4,3,3,sharedIds) == 4 and
            RowsThroughConsumerCuts(0,4,3,3,sharedIds) == 4 and
            RowsThroughConsumerCuts(3,4,3,3,sharedIds) == 5 and
            MayVerifyPrefixTree(RowsThroughConsumerCuts(3,4,3,3,sharedIds),6-1,true,true,true,true) and
            not MayVerifyPrefixTree(four,6-1,true,true,true,true) and
            RowsThroughConsumerCuts(3,5,3,3,sharedIds) == -1 and
            VerifiedReturnCount((1,0,0),(1,2,9,9)) == 2 and
            TwoForecastRows(1,3,3,sharedIds) == 1 and TwoForecastRows(2,3,3,sharedIds) == 2 and
            TwoForecastRows(4,3,3,3) == 4 and TwoForecastRows(5,3,3,1) == -1 and
            MayVerifyPrefixTree(three,4,true,true,true,true) and
            not MayVerifyPrefixTree(four,4,true,true,true,true) and
            not MayVerifyPrefixTree(three,4,true,false,true,true) and
            not MayVerifyPrefixTree(three,4,true,true,false,true) and
            not MayVerifyPrefixTree(three,4,true,true,true,false)
    }

    calc def SampledFamilyBoundary {
        attribute stalled : Integer = RegionAdmission::DrawSpillCells(8,7,2,true);
        attribute peer : Integer = RegionAdmission::DrawSpillCells(8,0,2,true);
        return : Boolean;
        SharedAttentionRules::ShareSampleMass(true,true,true,false,true) and
        SharedAttentionRules::ShareSampleMass(true,true,false,true,true) and
        not SharedAttentionRules::ShareSampleMass(true,true,false,false,true) and
        not SharedAttentionRules::ShareSampleMass(true,false,true,false,true) and
        FusedRegionBackend::RotatedMassRank(2,4,0,true) == 4 and
        FusedRegionBackend::RotatedMassRank(2,4,5,true) == 3 and
        FusedRegionBackend::RotatedMassRank(2,4,0,false) == -1 and
        ProgramBranchOwner::PreviewCoversSupportedTotals(8,4,2) and
        not ProgramBranchOwner::PreviewCoversSupportedTotals(8,5,2) and
        not ProgramBranchOwner::PreviewCoversSupportedTotals(8,0,0) and
        RegionAdmission::FitsPairOfDraws(stalled,peer,1) and
        not RegionAdmission::FitsPairOfDraws(stalled,peer,0) and peer == 0 and
        RegionAdmission::DrawSpillCells(8,0,2,false) == -1 and
        ProgramBranchOwner::OwnsSampleDelta(true,11,11,0,0,2) and
        not ProgramBranchOwner::OwnsSampleDelta(true,11,22,0,0,2)
    }

    calc def SparseSlotBoundary {
        attribute scan : Integer = ThreadActorWake::PreviousServiceTurn(
            RegionAdmission::LatestCohortRoute(47,0,25,1,5,1,0,2),2,8,1);
        attribute growCount : Integer = SparseSlot::WordStores(3,2,true,10,10);
        attribute warmTail : Integer = SparseSlot::WordStores(130,130,true,20,20);
        attribute unknownTail : Integer = SparseSlot::WordStores(130,130,false,20,20);
        return : Boolean;
        scan == 18 and growCount == 1 and warmTail == 0 and unknownTail == 1 and
            SharedAttentionRules::PermuteCandidateIds(true,true,true,true,true) and
            not SharedAttentionRules::PermuteCandidateIds(true,true,true,false,true) and
            not SharedAttentionRules::PermuteCandidateIds(true,false,true,true,true) and
            SparseSlot::MayRepair(9,9,true,true,true,true) and
            not SparseSlot::MayRepair(8,9,true,true,true,true) and
            not SparseSlot::MayRepair(9,9,true,true,true,false) and
            SparseSlot::WordStores(130,130,true,99,20) == 1 and
            SparseSlot::RowFits(5,6,2,2048,49152,24) and not SparseSlot::RowFits(5,6,2,2048,40960,24) and
            SparseSlot::MayRepair(8,8,true,true,true,true) and not SparseSlot::MayRepair(7,8,true,true,true,true) and
            not SparseSlot::MayRepair(8,8,true,true,true,false) and
            MixedAdmission::TimelySparseLayout(true,true,true,(1,1+growCount+warmTail,4,1),(0,0,1,0),4,13,1,scan) and
            not MixedAdmission::TimelySparseLayout(true,true,true,(1,1+growCount+unknownTail,4,1),(0,0,1,0),4,13,1,scan) and
            not MixedAdmission::TimelySparseLayout(true,true,false,(1,2,4,1),(0,0,1,0),4,13,1,scan) and
            SparseSlot::MayRecycle(1,0,7,1,0,7,true,true,true) and
            not SparseSlot::MayRecycle(1,0,6,1,0,7,true,true,true) and
            not SparseSlot::MayRecycle(1,0,7,1,0,7,true,true,false)
    }

    calc def TreeMaskServiceBoundary {
        item nearRow : ClauseReads::ForecastMaskSupport { attribute :>> postingsView=1; attribute :>> complete=true;
            attribute :>> checkpoint=2; attribute :>> acceptedClasses=(0,3); }
        item farRow : ClauseReads::ForecastMaskSupport { attribute :>> postingsView=1; attribute :>> complete=true;
            attribute :>> checkpoint=3; attribute :>> acceptedClasses=(0,3); }
        item reload : ClauseReads::ForecastMaskSupport { attribute :>> postingsView=2; attribute :>> complete=true;
            attribute :>> checkpoint=3; attribute :>> acceptedClasses=(0,3); }
        attribute pairLast : Integer = RegionAdmission::LatestCohortRoute(47,0,25,1,5,1,0,2);
        attribute soloLast : Integer = RegionAdmission::LatestCohortRoute(47,0,25,1,2,1,0,2);
        attribute lastScan : Integer = ThreadActorWake::PreviousServiceTurn((if pairLast < soloLast ? pairLast else soloLast),2,8,1);
        return : Boolean;
        SharedAttentionRules::ShareForecastMask(nearRow,farRow) and
            not SharedAttentionRules::ShareForecastMask(nearRow,reload) and lastScan == 18 and
            ThreadActorWake::ForecastMasksFit(3,4,13,1,2,lastScan) and
            not ThreadActorWake::ForecastMasksFit(5,4,13,0,2,lastScan) and
            ThreadActorWake::ForecastMasksFit(5,1,16,0,2,lastScan) and
            not ThreadActorWake::ForecastMasksFit(3,1,16,1,2,lastScan) and
            SharedAttentionRules::CoversForecastMasks((10,20,30,30,10),(1,2,3,3,4),(10,20,30,10)) and
            not SharedAttentionRules::CoversForecastMasks((10,20,30,30,10),(1,2,3,4,4),(10,20,30,10)) and
            ThreadActorWake::MaskLaneBookingFits((1,1,4,1),(0,0,1,0),4,13,1,lastScan) and
            ThreadActorWake::CanLandFamilyNotice(22,22,7,7,true,true,true,true,false) and
            not ThreadActorWake::CanLandFamilyNotice(33,22,8,7,true,true,true,true,false) and
            not ThreadActorWake::CanLandFamilyNotice(22,22,7,7,true,false,true,true,false) and
            not ThreadActorWake::CanLandFamilyNotice(22,22,7,7,true,true,true,true,true) and
            not ThreadActorWake::MaskLaneBookingFits((1,1,4,1),(0,0,1,0),4,13,1,lastScan-1) and
            not ThreadActorWake::MaskLaneBookingFits((1,1,4,1),(0,0,1,0),5,13,1,lastScan)
    }

    calc def PagedTreeBoundary {
        item peer : RegionAdmission::HeadServiceReservation {
            attribute :>> wake = 0; attribute :>> actorLag = 1; attribute :>> slotFree = 0; attribute :>> deviceFree = 2;
            attribute :>> olderRetired = 2; attribute :>> adopt = 1; attribute :>> deadline = 8;
        }
        item peerSix : RegionAdmission::HeadServiceReservation {
            attribute :>> wake = 0; attribute :>> actorLag = 1; attribute :>> slotFree = 0; attribute :>> deviceFree = 2;
            attribute :>> olderRetired = 2; attribute :>> adopt = 1; attribute :>> deadline = 9;
        }
        item direct : CausalChunkLowering::ForkScatterEntry {
            attribute :>> availableCopies = 0; attribute :>> originalPositions = true; attribute :>> pinnedPaths = true;
            attribute :>> scatterVisible = true; attribute :>> sameNumerics = true; attribute :>> recoverableCuts = true;
        }
        item replicate : CausalChunkLowering::ForkScatterEntry {
            attribute :>> availableCopies = 2; attribute :>> originalPositions = true; attribute :>> pinnedPaths = true;
            attribute :>> scatterVisible = true; attribute :>> sameNumerics = true; attribute :>> recoverableCuts = true;
        }
        attribute rows : Integer = TwoForecastRows(3,3,3,1);
        return : Boolean;
        CausalChunkLowering::ExtraForkStores(16,2,16) == 2 and CausalChunkLowering::ExtraForkStores(30,2,16) == 0 and
            CausalChunkLowering::ExtraForkStores(31,2,16) == 1 and CausalChunkLowering::ExtraForkStores(7,29,16) == 4 and
            CausalChunkLowering::ExtraForkStores(8,0,16) == 0 and CausalChunkLowering::ExtraForkStores(0,2,0) == -1 and
            RegionAdmission::MayMixForkWithPeer(peer,direct,30,2,16,rows,1,5,true,true,true,1,5) and
            not RegionAdmission::MayMixForkWithPeer(peer,direct,31,2,16,rows,1,5,true,true,true,1,5) and
            RegionAdmission::MayMixForkWithPeer(peerSix,replicate,31,2,16,rows,1,5,true,true,true,1,6) and
            not RegionAdmission::MayMixForkWithPeer(peer,replicate,31,2,16,rows,1,5,true,true,true,1,6) and
            not RegionAdmission::MayMixForkWithPeer(peer,replicate,30,2,16,rows,1,4,true,true,true,1,5) and
            not RegionAdmission::MayMixForkWithPeer(peer,replicate,30,2,16,2,1,4,true,true,true,1,5) and
            not RegionAdmission::MayMixForkWithPeer(peer,replicate,30,2,16,rows,1,5,true,true,false,1,5)
    }

    calc def CanBindModelPlan {
        in item issued : LoadedModelBinding; in item loaded : LoadedModelBinding;
        in loweringChecked : Boolean; in orderedCover : Boolean; in everyRegionQualified : Boolean;
        return : Boolean;
        SameLoadedModel(issued,loaded) and loweringChecked and orderedCover and everyRegionQualified
    }
    action def BindModelPlan {
        doc /* The loader checks artifact decoding and reference lowering. The registry supplies per-region output, effect and frame laws. The compiler covers the dependency-ordered reference schedule exactly and binds the regions to this load. */
        in item issued : LoadedModelBinding; in item loaded : LoadedModelBinding;
        in loweringChecked : Boolean; in orderedCover : Boolean; in everyRegionQualified : Boolean;
        out executable : Boolean = CanBindModelPlan(issued,loaded,loweringChecked,orderedCover,everyRegionQualified);
    }
    calc def BindModelPartition {
        doc /* The lowering adapter certifies this load. Graph IR certifies that flattening these nonempty blocks yields the complete normalized schedule. Ascent supplies the choices for this particular partition. */
        in item issued : LoadedModelBinding; in item loaded : LoadedModelBinding;
        in loweringChecked : Boolean; in orderedCover : Boolean;
        in item required : BoundPartition; in item table : LoadedOperandTable;
        in choices : RegionChoice[0..*] ordered nonunique;
        return : Boolean;
        CanBindModelPlan(issued,loaded,loweringChecked,orderedCover,CoversPartition(loaded,required,table,choices))
    }
    calc def BindSourceGraph {
        doc /* The loader binds the actual artifacts. Graph IR checks the source expansion. orderedCover certifies that the required backend blocks flatten to these same irOps, including ports and effects. Ascent checks each offered entry. */
        in item issued : LoadedModelBinding; in item loaded : LoadedModelBinding;
        in sourceKeys : Integer[0..*] ordered nonunique; in applications : SourceRuleUse[0..*] ordered nonunique;
        in irOps : Integer[0..*] ordered nonunique; in orderedCover : Boolean;
        in item required : BoundPartition; in item table : LoadedOperandTable; in choices : RegionChoice[0..*] ordered nonunique;
        return : Boolean;
        BindModelPartition(issued,loaded,SourceLoweringChecked(loaded,sourceKeys,applications,irOps),orderedCover,required,table,choices)
    }
    enum def PlanDepth { enum logical; enum admitted; enum recipe; }
    enum def StartupWork { enum rebuild; enum admitAndLower; enum lowerOnly; enum bindOnly; }
    calc def SelectStartupWork {
        doc /* The loader authenticates the stored stages. Graph IR owns the logical graph, Ascent owns region admission, and the backend owns the recipe. Every path still binds local handles to the current load. */
        in item saved : PlanStageKeys; in item live : PlanStageKeys;
        in depth : PlanDepth; in soundImage : Boolean;
        return : StartupWork;
        if not soundImage or live.semanticId != saved.semanticId ? StartupWork::rebuild
        else if live.rulesId != saved.rulesId or depth == PlanDepth::logical ? StartupWork::admitAndLower
        else if live.targetId != saved.targetId or depth != PlanDepth::recipe ? StartupWork::lowerOnly
        else StartupWork::bindOnly
    }
    calc def PlanStartupBoundary {
        return : Boolean;
        item original : PlanStageKeys {
            attribute :>> semanticId = 1; attribute :>> rulesId = 2; attribute :>> targetId = 3;
        }
        item newSemantics : PlanStageKeys {
            attribute :>> semanticId = 4; attribute :>> rulesId = 2; attribute :>> targetId = 3;
        }
        item newRules : PlanStageKeys {
            attribute :>> semanticId = 1; attribute :>> rulesId = 4; attribute :>> targetId = 3;
        }
        item newTarget : PlanStageKeys {
            attribute :>> semanticId = 1; attribute :>> rulesId = 2; attribute :>> targetId = 4;
        }
        SelectStartupWork(original,original,PlanDepth::recipe,false) == StartupWork::rebuild and
        SelectStartupWork(original,newSemantics,PlanDepth::recipe,true) == StartupWork::rebuild and
        SelectStartupWork(original,newRules,PlanDepth::recipe,true) == StartupWork::admitAndLower and
        SelectStartupWork(original,newTarget,PlanDepth::recipe,true) == StartupWork::lowerOnly and
        SelectStartupWork(original,original,PlanDepth::logical,true) == StartupWork::admitAndLower and
        SelectStartupWork(original,original,PlanDepth::admitted,true) == StartupWork::lowerOnly and
        SelectStartupWork(original,original,PlanDepth::recipe,true) == StartupWork::bindOnly
    }
    calc def ModelSubstitution {
        return : Boolean;
        item ordinary : QualifiedRegion {
            attribute :>> operationId = 1; attribute :>> stateLawId = 1;
            attribute :>> representationId = 3; attribute :>> dispatchId = 5;
            attribute :>> weightMode = WeightOperandMode::loadAtExecution;
        }
        item recurrent : QualifiedRegion {
            attribute :>> operationId = 2; attribute :>> stateLawId = 2;
            attribute :>> representationId = 3; attribute :>> dispatchId = 5;
            attribute :>> weightMode = WeightOperandMode::loadAtExecution;
        }
        item specialized : QualifiedRegion {
            attribute :>> operationId = 2; attribute :>> stateLawId = 2;
            attribute :>> representationId = 3; attribute :>> dispatchId = 6;
            attribute :>> weightMode = WeightOperandMode::embeddedInEntry;
            attribute :>> embeddedPorts = 1; attribute :>> embeddedValues = 71;
        }
        item twoConstants : QualifiedRegion {
            attribute :>> operationId = 2; attribute :>> stateLawId = 2;
            attribute :>> representationId = 3; attribute :>> dispatchId = 7;
            attribute :>> weightMode = WeightOperandMode::embeddedInEntry;
            attribute :>> embeddedPorts = (2,1); attribute :>> embeddedValues = (90,71);
        }
        item loadedA : LoadedModelBinding {
            attribute :>> graphPlanId = 1; attribute :>> tokenizerDomainId = 2; attribute :>> weightsId = 3;
        }
        item loadedB : LoadedModelBinding {
            attribute :>> graphPlanId = 1; attribute :>> tokenizerDomainId = 2; attribute :>> weightsId = 4;
        }
        item hybrid : LoadedModelBinding {
            attribute :>> graphPlanId = 2; attribute :>> tokenizerDomainId = 2; attribute :>> weightsId = 4;
        }
        item a : RegionChoice {
            item :>> candidate = ordinary; attribute :>> operandBoundsChecked = true;
            attribute :>> addressAndEffectGuards = true;
        }
        item r : RegionChoice {
            item :>> candidate = recurrent; attribute :>> operandBoundsChecked = true;
            attribute :>> addressAndEffectGuards = true;
        }
        item tableA : LoadedOperandTable { item :>> model = loadedA; attribute :>> values = (71,80); }
        item tableB : LoadedOperandTable { item :>> model = loadedB; attribute :>> values = (71,90); }
        item changed : LoadedModelBinding {
            attribute :>> graphPlanId = 1; attribute :>> tokenizerDomainId = 2; attribute :>> weightsId = 5;
        }
        item tableC : LoadedOperandTable { item :>> model = changed; attribute :>> values = (72,90); }
        item tableH : LoadedOperandTable { item :>> model = hybrid; attribute :>> values = (71,90); }
        item op : RegionOccurrence { item :>> contract = ordinary; attribute :>> slots = 1; }
        item cell : RegionOccurrence { item :>> contract = recurrent; attribute :>> slots = 2; }
        item direct : RegionOccurrence { item :>> contract = specialized; attribute :>> slots = (1,2); }
        item swapped : RegionOccurrence { item :>> contract = specialized; attribute :>> slots = (2,1); }
        item missing : RegionOccurrence { item :>> contract = specialized; attribute :>> slots = (3,1); }
        item pairUse : RegionOccurrence { item :>> contract = twoConstants; attribute :>> slots = (1,2); }
        item scheduleH : BoundPartition { item :>> model = hybrid; ref :>> occurrences = (op,cell,op); }
        item scheduleA : BoundPartition { item :>> model = loadedA; ref :>> occurrences = direct; }
        item scheduleB : BoundPartition { item :>> model = loadedB; ref :>> occurrences = direct; }
        item scheduleC : BoundPartition { item :>> model = changed; ref :>> occurrences = direct; }
        item repeated : BoundPartition { item :>> model = loadedB; ref :>> occurrences = (direct,swapped); }
        item fixedCell : RegionChoice {
            item :>> candidate = specialized; attribute :>> operandBoundsChecked = true; attribute :>> addressAndEffectGuards = true;
        }
        item pair : SourceRuleUse {
            item :>> model = hybrid; attribute :>> sourceKey = 7; attribute :>> qualified = true;
            attribute :>> irOffset = 0; attribute :>> emitted = (10,20);
        }
        item single : SourceRuleUse {
            item :>> model = hybrid; attribute :>> sourceKey = 8; attribute :>> qualified = true;
            attribute :>> irOffset = 2; attribute :>> emitted = 10;
        }
        BindSourceGraph(hybrid,hybrid,(7,8),(pair,single),(10,20,10),true,scheduleH,tableH,(a,r,a)) and
            not BindSourceGraph(hybrid,hybrid,(7,9),(pair,single),(10,20,10),true,scheduleH,tableH,(a,r,a)) and
            not SourceLoweringChecked(hybrid,(7,8),pair,(10,20,10)) and
            not SourceLoweringChecked(hybrid,(7,8),(pair,single),(20,10,10)) and
            not SourceLoweringChecked(hybrid,(7,8),(pair,single),(10,20,10,10)) and
            not SourceLoweringChecked(loadedB,(7,8),(pair,single),(10,20,10)) and
            not BindModelPartition(hybrid,hybrid,true,true,scheduleH,tableH,(r,a,a)) and
            not BindModelPartition(hybrid,hybrid,true,true,scheduleH,tableH,(a,r)) and
            not BindModelPartition(hybrid,hybrid,true,false,scheduleH,tableH,(a,r,a)) and
            BindModelPartition(loadedA,loadedA,true,true,scheduleA,tableA,fixedCell) and
            BindModelPartition(loadedB,loadedB,true,true,scheduleB,tableB,fixedCell) and
            not BindModelPartition(changed,changed,true,true,scheduleC,tableC,fixedCell) and
            not BindModelPartition(changed,changed,true,true,scheduleC,tableA,fixedCell) and
            not BindModelPartition(loadedA,loadedB,true,true,scheduleB,tableB,fixedCell) and
            not BindModelPartition(loadedB,loadedB,true,true,scheduleA,tableB,fixedCell) and
            not BindModelPartition(loadedB,loadedB,true,true,scheduleB,tableA,fixedCell) and
            not BindModelPartition(loadedB,loadedB,true,true,repeated,tableB,(fixedCell,fixedCell)) and
            not CoversRegionContract(specialized,missing,tableB,true,true) and
            CoversRegionContract(twoConstants,pairUse,tableB,true,true) and
            not CoversRegionContract(twoConstants,pairUse,tableC,true,true) and
            not CoversRegionContract(ordinary,op,tableB,false,true) and
            not BindModelPartition(loadedB,loadedB,false,true,scheduleB,tableB,fixedCell)
    }
    dependency compilationChecksCoverage from BindModelPartition to modelParametricExecution;
    dependency sourceRulesDischargeLowering from BindSourceGraph to modelParametricExecution;
    dependency substitutionExercisesCoverage from ModelSubstitution to modelParametricExecution;
    action def AdmitFusedRegion {
        in item region : RopeScatterRegion;
        in item qualification : KernelQualification;
        in specRev : Integer; in graphRev : Integer;
        in planKey : Integer; in dispatchKey : Integer;
        in rootCurrent : Boolean; in completeOperands : Boolean; in inBounds : Boolean; in exclusive : Boolean;
        out issue : Boolean = LegalRopeScatter(region,specRev,graphRev) and
            CanBindRegion(qualification,planKey,dispatchKey,rootCurrent,completeOperands,inBounds,exclusive);
    }
    dependency graphOwner from RopeScatterRegion to kontinuumEngine::compilerPlane::graphIr;
    dependency ruleOwner from LegalRopeScatter to kontinuumEngine::compilerPlane::extensionRegistry;
    dependency binaryOwner from KernelQualification to kontinuumEngine::kernelPlane::substrate;
    dependency submitOwner from AdmitFusedRegion to kontinuumEngine::runtimePlane::batchCoalescer;

    calc def MayAdoptResult {
        in retired : Boolean; in success : Boolean; in sameWaitPlanRoot : Boolean;
        in branchLive : Boolean; in oneShot : Boolean; in originalOutputSlice : Boolean;
        return : Boolean;
        AdoptProgramRow(sameWaitPlanRoot,retired and success and originalOutputSlice,branchLive,oneShot)
    }
    dependency publisher from MayAdoptResult to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency adoptionChecksBinding from MayAdoptResult to modelParametricExecution;
    calc def FusionDecisions {
        return : Boolean;
        item region : RopeScatterRegion {
            attribute :>> specRevision = 1; attribute :>> graphRevision = 4; attribute :>> headDim = 2;
            attribute :>> qHeads = 1; attribute :>> kvHeads = 1; attribute :>> fullFp32Profile = true;
            attribute :>> rotatedK = 10; attribute :>> scatterK = 10;
            attribute :>> projectedV = 5; attribute :>> scatterV = 5;
            attribute :>> hiddenUses = 0; attribute :>> interveningEffects = 0; attribute :>> factsComplete = true;
        }
        item evidence : KernelQualification {
            attribute :>> planKey = 4; attribute :>> dispatchKey = 6; attribute :>> wordLaws = true;
            attribute :>> addressLaws = true; attribute :>> exactWriteCoverage = true;
        }
        attribute fifoHeadReady : Boolean = true;
        attribute retired : Boolean = fifoHeadReady and AcceptMetalRetirement(1,0,2,1,0,2,true,true);
        LegalRopeScatter(region,1,4) and not LegalRopeScatter(region,1,5) and
        CanBindRegion(evidence,4,6,true,true,true,true) and not CanBindRegion(evidence,4,7,true,true,true,true) and
        not CanBindRegion(evidence,4,6,true,false,true,true) and not CanBindRegion(evidence,4,6,true,true,true,false) and
        MayAdoptResult(retired,true,true,true,true,true) and not MayAdoptResult(retired,true,false,true,true,true) and
        not MayAdoptResult(retired,true,true,true,true,false) and
        not MayAdoptResult(retired,false,true,true,true,true) and not AcceptMetalRetirement(1,0,2,1,0,3,true,true)
    }
    calc def MayLaunchSuccessor {
        doc /* A host worker prepares a mask from immutable state. The owner accepts its result for the current facts/wait/token step. B can use another slot during this work with a ready input and disjoint writable state. */
        in slotAvailable : Boolean; in operandsReady : Boolean;
        in writesIsolated : Boolean; in requiresOwnerResult : Boolean; in currentOwnerResult : Boolean;
        return : Boolean;
        slotAvailable and operandsReady and writesIsolated and (not requiresOwnerResult or currentOwnerResult)
    }
    calc def IndependentWave {
        return : Boolean;
        MayLaunchSuccessor(true,true,true,false,false) and not MayLaunchSuccessor(true,true,true,true,false) and
        MayLaunchSuccessor(true,true,true,true,true) and not MayLaunchSuccessor(true,true,false,false,true)
    }
    dependency successorOwner from MayLaunchSuccessor to kontinuumEngine::runtimePlane::batchCoalescer;
    dependency captureOwner from CanReplay to kontinuumEngine::kernelPlane::tilePipeline;

    calc def CaptureDecisions {
        return : Boolean;
        CanReplay(4,4,true,true,true,true,true,false) and
        not CanReplay(4,5,true,true,true,true,true,false) and
        not CanReplay(4,4,true,true,false,true,true,false) and
        not CanReplay(4,4,true,true,true,false,true,false) and
        not CanReplay(4,4,true,false,true,true,true,false) and
        not CanReplay(4,4,false,true,true,true,true,false) and
        not CanReplay(4,4,true,true,true,true,false,false) and
        not CanReplay(4,4,true,true,true,true,true,true)
    }

    calc def WinnerPageBoundary {
        item peer : RegionAdmission::HeadServiceReservation {
            attribute :>> wake = 0; attribute :>> actorLag = 0; attribute :>> slotFree = 0;
            attribute :>> deviceFree = 0; attribute :>> olderRetired = 0; attribute :>> adopt = 1; attribute :>> deadline = 8;
        }
        attribute commonIds : Integer = MatchedEditPrefix((1,0,0),(1,2,3),0);
        attribute treeRows : Integer = TwoForecastRows(3,3,3,commonIds);
        attribute qualified : Boolean = CausalChunkLowering::QualifiesWinnerOverlay(true,true,true,true);
        attribute supported : Boolean = MayVerifyPrefixTree(treeRows,4,true,qualified,true,true);
        return : Boolean;
        EditKvPages::EagerForkPositions(29,2,16) == 28 and EditKvPages::WinnerForkPositions(29,2,16,3,true) == 14 and
        EditKvPages::WinnerForkPositions(29,2,16,2,true) == 13 and EditKvPages::WinnerForkPositions(29,2,16,0,true) == 0 and
        EditKvPages::EagerForkPositions(30,2,16) == 14 and EditKvPages::WinnerForkPositions(30,2,16,3,true) == 14 and
        not CausalChunkLowering::QualifiesWinnerOverlay(true,true,false,true) and supported and
        not MayVerifyPrefixTree(treeRows,4,false,qualified,true,true) and
        RegionAdmission::MayOfferWinnerOverlay(peer,treeRows+1,5,supported,true,0,6,6,28,true,40) and
        not RegionAdmission::MayOfferWinnerOverlay(peer,treeRows+1,5,supported,true,0,6,6,28,true,30) and
        not RegionAdmission::MayOfferWinnerOverlay(peer,treeRows+1,5,supported,true,0,6,6,28,false,40) and
        not RegionAdmission::MayOfferWinnerOverlay(peer,treeRows+1,5,supported,false,0,6,6,28,true,40) and
        RegionAdmission::CanGrantMergeSlice(5,1,1) and not RegionAdmission::CanGrantMergeSlice(5,3,1) and
        EditKvPages::MaySettleWinner(true,true,0,true,false) and not EditKvPages::MaySettleWinner(true,true,1,true,false) and
        not EditKvPages::MaySettleWinner(false,true,0,false,true) and not EditKvPages::MaySettleWinner(true,false,0,true,false)
    }

    calc def AdmitPhysicalTreeRows {
        doc /* Backend-to-backend equality composes with the serial entry's own refinement of the loaded ModelSpec under this grant's permitted words. */
        in rows : Integer; in budget : Integer; in sharedRoot : Boolean; in physical : Boolean;
        in sourceRefinesModel : Boolean; in recoverable : Boolean; in resources : Boolean; return : Boolean;
        MayVerifyPrefixTree(rows,budget,sharedRoot,physical and sourceRefinesModel,recoverable,resources)
    }
    calc def OrderedTreeTileBoundary {
        item ticket : MetalRetirement::MetalSubmissionKey {
            attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> submitEpoch = 4;
        }
        item oldTicket : MetalRetirement::MetalSubmissionKey {
            attribute :>> queueInstance = 1; attribute :>> slotId = 0; attribute :>> submitEpoch = 3;
        }
        item grant : FlashRowPacking::OrderedTileGrant {
            item :>> ticket = EngineVerification::OrderedTreeTileBoundary::ticket;
            attribute :>> footprint = 7; attribute :>> originalDispatch = 9; attribute :>> selectedDispatch = 10;
            attribute :>> successorDispatch = 11; attribute :>> stableSource = true; attribute :>> sameWordOperations = true;
            attribute :>> phasedReadsOrdered = true; attribute :>> sharedQueryImagesAgree = true; attribute :>> sameUntouchedBackground = true; attribute :>> successorRepairCovered = true; attribute :>> exclusiveFirstAppend = true;
        }
        item peer : RegionAdmission::HeadServiceReservation {
            attribute :>> wake = 0; attribute :>> actorLag = 0; attribute :>> slotFree = 0; attribute :>> deviceFree = 0;
            attribute :>> olderRetired = 0; attribute :>> adopt = 1; attribute :>> deadline = 13;
        }
        attribute edges : Boolean = SharedAttentionRules::CoversTileOrder(29,2,16,(30),(31));
        attribute physical : Boolean = FlashRowPacking::CoversPhysicalTile(grant,ticket,7,9,10,11,edges);
        attribute cost : Integer = 6 + 2 + 4*SharedAttentionRules::RequiredTileCuts(29,2,16,(30));
        return : Boolean;
        physical and cost == 12 and EditKvPages::RepairExclusiveAppendLane(30,31,16,false) and
        not EditKvPages::RepairExclusiveAppendLane(30,30,16,false) and not EditKvPages::RepairExclusiveAppendLane(30,32,16,false) and
        not EditKvPages::RepairExclusiveAppendLane(30,31,16,true) and SharedAttentionRules::RequiredTileCuts(30,2,16,(31)) == 0 and
        not SharedAttentionRules::CoversTileOrder(29,2,16,(30),(32)) and
        not FlashRowPacking::CoversPhysicalTile(grant,oldTicket,7,9,10,11,edges) and
        not FlashRowPacking::CoversPhysicalTile(grant,ticket,7,9,10,12,edges) and
        not AdmitPhysicalTreeRows(4,4,true,physical,false,true,true) and
        RegionAdmission::MayOfferWinnerOverlay(peer,5,5,AdmitPhysicalTreeRows(4,4,true,physical,true,true,true),true,0,cost,cost,28,true,40) and
        not RegionAdmission::MayOfferWinnerOverlay(peer,5,5,physical,true,0,cost,cost,30,true,40)
    }

    calc def ControlAtomicBoundary {
        doc /* Verifies delimited control, atomic one-shot, thread nursery, and actor completion boundary laws: pre-CAS barrier preservation, absorbing consumed state, promoted replay non-authority, zero-active nursery absorption, zero-orphan cancel, and DirectReplyPeer ABA late-reply safety. */
        return : Boolean;
        PrevalidatedOneShotNextState(OneShotCellState::live,true,true) == OneShotCellState::live and
        not PrevalidatedOneShotMayJump(OneShotCellState::live,true,true) and
        PrevalidatedOneShotNextState(OneShotCellState::live,false,false) == OneShotCellState::live and
        PrevalidatedOneShotNextState(OneShotCellState::live,false,true) == OneShotCellState::consumed and
        PrevalidatedOneShotMayJump(OneShotCellState::live,false,true) and
        not PrevalidatedOneShotMayJump(OneShotCellState::consumed,false,true) and
        StepOneShotPromote(OneShotCellState::live) == OneShotCellState::multishot and
        StepOneShotPromote(OneShotCellState::consumed) == OneShotCellState::consumed and
        PrevalidatedOneShotMayJump(OneShotCellState::multishot,false,true) and
        PromotedReplayHasBranchAuthority(OneShotCellState::live,true,true,true) and
        not PromotedReplayHasBranchAuthority(OneShotCellState::multishot,true,true,true) and
        NurseryRefillAllowed(1,1) and not NurseryRefillAllowed(0,1) and
        ActorNurseryCancelZeroOrphans(true,0,0,true) and
        not ActorNurseryCancelZeroOrphans(true,1,0,true) and
        not ActorNurseryCancelZeroOrphans(true,0,1,true) and
        DirectReplyCompletionSafe(true,true,false,true) and
        not DirectReplyCompletionSafe(true,true,true,true) and
        not DirectReplyCompletionSafe(true,true,false,false)
    }
    dependency controlBoundaryDischargesSafety from ControlAtomicBoundary to controlAndActorAtomicity;
}
