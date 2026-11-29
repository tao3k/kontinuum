// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RegionSelection {
    private import ScalarValues::*;
    private import FusedRegionBackend::MassImageQualification;
    private import FusedRegionBackend::ForcedSpanEntry;
    private import DriverTape::DriverStore;
    calc def SingletonSupportLimit {
        doc /* For an ordered catalog already qualified for this row's IR and effects, compute the largest positive support size served by this greedy entry. Zero excludes it. */
        in item headBinary : FusedRegionBackend::HeadExecutable; in item active : InferenceRegion::LoadedModelBinding;
        in expr : Integer; in policy : Integer; in width : Integer; return : Integer;
        if width < 1 or not FusedRegionBackend::HeadPolicyFits(headBinary,active,policy,width) or
            not FusedRegionBackend::CoversHeadRow(headBinary,active,1,expr,1) ? 0
        else if headBinary.candidateOnly and headBinary.maxCandidates < width ? headBinary.maxCandidates else width
    }
    calc def FirstSingletonEntry {
        doc /* Index in the issued policy order. Zero means the loaded catalog has no executable entry for this cardinality. */
        in entries : FusedRegionBackend::HeadExecutable[0..*] ordered nonunique;
        in item active : InferenceRegion::LoadedModelBinding; in expr : Integer; in policy : Integer;
        in width : Integer; in count : Integer; in index : Integer; return : Integer;
        if count <= 0 or count > width or index < 1 or index > entries->SequenceFunctions::size() ? 0
        else if count <= SingletonSupportLimit(entries#(index),active,expr,policy,width) ? index
        else FirstSingletonEntry(entries,active,expr,policy,width,count,index+1)
    }
    enum def ArchiveRoute { enum refuse; enum noArchive; enum recordDrivers; }
    calc def DriverRoute {
        doc /* For the current bound wave, Graph IR and the actor supply complete recovery demands. A candidate may record additional rows. A separately qualified no-archive entry can run with the archive pool fully borrowed. */
        in owners : Integer[0..*] ordered nonunique; in required : Integer[0..*]; in kept : Integer[0..*];
        in demandComplete : Boolean; return : ArchiveRoute;
        if not demandComplete or not owners->ControlFunctions::forAll { in o : Integer;
            not required->SequenceFunctions::includes(o) or kept->SequenceFunctions::includes(o) } ? ArchiveRoute::refuse
        else if DriverTape::CountKept(owners,kept,owners->SequenceFunctions::size()) == 0 ? ArchiveRoute::noArchive
        else ArchiveRoute::recordDrivers
    }
    calc def LegalDriverStore {
        in item useFacts : RecurrentUpdateUse; in item candidate : DriverStore;
        in revision : Integer; in binaryId : Integer; in loweredOperandAndUpdateQualified : Boolean;
        return : Boolean;
        useFacts.completeTuple and useFacts.graphRev == revision and candidate.graphRev == revision and
            candidate.binaryId == binaryId and candidate.updateNode == useFacts.updateNode and
            candidate.sourceOperand == useFacts.driverOperand and candidate.storePort == candidate.loweredUpdatePort and
            candidate.codecId == useFacts.codecId and candidate.payloadWords > 0 and loweredOperandAndUpdateQualified
    }
    calc def CoversForcedSpan {
        in item spanBinary : ForcedSpanEntry; in item loaded : LoadedModelBinding; in item policy : CategoricalPolicy;
        in activeBinary : Integer; in spanLength : Integer; in peerOrdinal : Integer;
        return : Boolean;
        SameLoadedModel(spanBinary.model,loaded) and spanBinary.binaryId == activeBinary and spanBinary.policyId == policy.policyId and
            spanLength > 0 and spanBinary.spanLength == spanLength and spanBinary.peerRows == 1 and
            spanBinary.protectedOutputOrdinal == peerOrdinal and peerOrdinal >= 0 and peerOrdinal <= spanLength and
            spanBinary.exactBodyAndPeer and spanBinary.recoverablePrefixes
    }
    calc def LegalTableGather {
        doc /* Compile once per bound graph, policy and binary. CompletePrivateUse includes defined operands, a single observed mass consumer and every exported or intermediate score read. */
        in item useFacts : MaskedMassUse; in item binary : MassImageQualification;
        in revision : Integer; in hidden : Integer; in maskPort : Integer; in resultPort : Integer;
        return : Boolean;
        binary.gathersAllowedOnly and useFacts.completePrivateUse and useFacts.maskBeforeRowMaximum and
            useFacts.revision == revision and useFacts.hiddenInput == hidden and useFacts.maskInput == maskPort and
            maskPort != hidden and maskPort != useFacts.scorePort and useFacts.consumedScore == useFacts.scorePort and
            useFacts.massOutput == resultPort and useFacts.policyId == binary.policyId and
            useFacts.projectionOrder == binary.projectionOrder and binary.levelDecoderQualified and binary.loadedTableMatches and
            binary.canonicalIds and binary.eligibleRowPeak
    }
    calc def GatheredRowsFit {
        doc /* Check the actual masks of every row at admission. Use the largest count for the capacity and overflow checks. */
        in item binary : MassImageQualification; in currentMaskReceipts : Boolean;
        in minCount : Integer; in maxCount : Integer;
        return : Boolean;
        currentMaskReceipts and minCount > 0 and maxCount >= minCount and maxCount <= binary.candidateLimit and
            binary.maxEntryMass >= 0 and maxCount*binary.maxEntryMass <= binary.accumulatorMax
    }
    calc def CanOmitSingletonHead {
        doc /* The issued entry can update all persistent state and other rows' hidden outputs. A demand scan for this cell confirms that the head is the final hidden's sole consumer. The resolver freezes the ID and table entry zero in the descriptor. */
        in item binary : MassImageQualification; in liveMask : Boolean; in idCount : Integer;
        in noOtherHiddenUse : Boolean;
        return : Boolean;
        binary.gathersAllowedOnly and binary.eligibleRowPeak and binary.loadedTableMatches and
            binary.stateOnlyRowQualified and noOtherHiddenUse and liveMask and idCount == 1 and
            binary.zeroGapMass > 0 and binary.zeroGapMass <= binary.maxEntryMass
    }
    calc def HiddenOnlyFeedsProjection {
        in item useFacts : MaskedMassUse;
        return : Boolean;
        useFacts.completeHiddenUses and not useFacts.hiddenExported and useFacts.hiddenReaders->size() == 1 and
            useFacts.hiddenReaders->includes(useFacts.scorePort)
    }
    calc def CanIssueMassImage {
        in item massBinary : MassImageQualification; in item policy : CategoricalPolicy; in item loaded : LoadedModelBinding;
        in rows : Integer; in binaryId : Integer; in privateBytes : Integer; in independentOfSlot : Boolean;
        return : Boolean;
        SameLoadedModel(massBinary.model,loaded) and massBinary.binaryId == binaryId and massBinary.policyId == policy.policyId and
            massBinary.packedRows == rows and rows > 0 and policy.wordRange > 0 and
            massBinary.returnsMassImage and massBinary.exactOrderedMasses and massBinary.rowByteBound > 0 and
            privateBytes >= massBinary.rowByteBound and independentOfSlot
    }
    enum def GreedyHead { enum decline; enum denseMasked; enum sparseGather; }
    calc def ChooseGreedyHead {
        doc /* Select among qualified masked paths for a nonempty batch. Worker counts saturate at sparseLimit + 1. A row above the limit keeps its full dense mask. An empty or malformed row can be removed and the remaining wave evaluated again. */
        in masksWellFormed : Boolean; in minAllowed : Integer; in maxAllowed : Integer; in sparseLimit : Integer;
        in denseQualified : Boolean; in sparseQualified : Boolean;
        return : GreedyHead;
        if not masksWellFormed or minAllowed <= 0 or maxAllowed < minAllowed ? GreedyHead::decline
        else if sparseQualified and maxAllowed <= sparseLimit ? GreedyHead::sparseGather
        else if denseQualified ? GreedyHead::denseMasked else GreedyHead::decline
    }
    private import InferenceRegion::*;
    private import SequenceFunctions::includes;
    private import SequenceFunctions::size;
    calc def LegalSparseHead {
        doc /* The reduction identity interns the ordered tree, primitive rounding and contraction profile. Columns must cover the hidden dimension exactly once. Changes to shape, graph or numerical policy require a matching qualification. */
        in item useFacts : MaskedHeadUses; in activeGraph : Integer;
        in requestedHidden : Integer; in requestedToken : Integer;
        in sourceReduction : Integer; in backendReduction : Integer;
        in completeColumns : Boolean;
        return : Boolean;
        useFacts.graphRev == activeGraph and useFacts.scopedAndComplete and useFacts.adjacentProjectionGreedy and
            useFacts.hiddenInput == requestedHidden and useFacts.greedyNode == requestedToken and
            useFacts.projectionPort == useFacts.greedyInput and useFacts.readerIds->size() == 1 and
            useFacts.readerIds->includes(useFacts.greedyNode) and not useFacts.exportedScores and
            completeColumns and sourceReduction == backendReduction
    }
    calc def MatchesProjectionProducer {
        in item readView : ExecutionLineage::ProjectionRead; in item facts : MaskedHeadUses;
        in item binary : FusedRegionBackend::SharedProjectionExecutable; return : Boolean;
        SameLoadedModel(readView.model,binary.headBinary.model) and readView.hiddenPort == facts.hiddenInput and
            readView.scorePort == facts.projectionPort and readView.columns == facts.weight.columns and
            readView.weightViewId == binary.headBinary.weightView.descriptorId and readView.expressionId == binary.headBinary.expressionId and
            binary.headBinary.candidateOnly and binary.headBinary.packedRows == 2 and binary.exactRawWords and binary.independentSelectors and
            FusedRegionBackend::SingleProjectionWork(binary.headLayout,binary.headBinary.packedRows)
    }
    enum def WeightOperandMode { enum loadAtExecution; enum embeddedInEntry; }
    item def QualifiedRegion :> RegionContract {
        attribute weightMode : WeightOperandMode;
        attribute embeddedPorts : Integer[0..*] ordered nonunique;
        attribute embeddedValues : Integer[0..*] ordered nonunique;
    }
    calc def CoversRegionContract {
        doc /* Check the binary's embedded values against the current occurrence's independently resolved operands. The loader authenticates the table and Graph IR authenticates the port map. */
        in item evidence : QualifiedRegion; in item useSite : RegionOccurrence; in item table : LoadedOperandTable;
        in operandBoundsChecked : Boolean; in addressAndEffectGuards : Boolean;
        return : Boolean;
        attribute n : Integer = evidence.embeddedPorts->size();
        if not operandBoundsChecked or not addressAndEffectGuards or evidence.operationId != useSite.contract.operationId or
            evidence.stateLawId != useSite.contract.stateLawId or evidence.representationId != useSite.contract.representationId or
            evidence.dispatchId != useSite.contract.dispatchId or n != evidence.embeddedValues->size() or
            not useSite.slots->ControlFunctions::forAll { in s : Integer; s >= 1 and s <= table.values->size() } ? false
        else if evidence.weightMode == WeightOperandMode::loadAtExecution ? n == 0
        else if n == 0 ? false else (1..n)->ControlFunctions::forAll { in i : Integer;
            attribute p : Integer = evidence.embeddedPorts#(i);
            if p < 1 or p > useSite.slots->size() ? false else table.values#(useSite.slots#(p)) == evidence.embeddedValues#(i) }
    }
    item def RegionChoice {
        doc /* One candidate with shape, address and effect guards discharged for this occurrence. */
        item candidate : QualifiedRegion;
        attribute operandBoundsChecked : Boolean; attribute addressAndEffectGuards : Boolean;
    }
    calc def CoversPartition {
        doc /* Ascent reads both artifacts under the admitted binding. Each occurrence can reuse a binary whose static operands agree at that site. */
        in item loaded : LoadedModelBinding; in item required : BoundPartition; in item table : LoadedOperandTable;
        in choices : RegionChoice[0..*] ordered nonunique;
        return : Boolean;
        attribute n : Integer = required.occurrences->size();
        if not SameLoadedModel(loaded,required.model) or not SameLoadedModel(loaded,table.model) or
            choices->size() != n ? false else if n == 0 ? true else
            (1..n)->ControlFunctions::forAll { in i : Integer;
                item c : RegionChoice = choices#(i);
                CoversRegionContract(c.candidate,required.occurrences#(i),table,c.operandBoundsChecked,c.addressAndEffectGuards)
            }
    }
    calc def LegalRopeScatter {
        in item region : RopeScatterRegion;
        in specRev : Integer;
        in graphRev : Integer;
        return : Boolean;
        region.factsComplete and region.specRevision == specRev and region.graphRevision == graphRev and
        region.fullFp32Profile and region.qHeads == 1 and region.kvHeads == 1 and
        region.headDim > 0 and region.headDim % 2 == 0 and region.rotatedK == region.scatterK and
        region.projectedV == region.scatterV and region.hiddenUses == 0 and region.interveningEffects == 0
    }

    item def SelectionRegime {
        doc /* familyId identifies the POO graph and numerical profile, including weights, adapter, target ABI and shape family. factsId identifies the selection inputs and policy revision, including device, determinism, KV tier, manifests, costs and evidence. Rows is the concrete proposed batch size. */
        attribute familyId : Integer;
        attribute factsId : Integer;
        attribute modelPhase : ModelPhase;
        attribute rows : Integer;
        assert constraint { rows > 0 }
    }
    item def SelectedRegion {
        doc /* Proposed cache record for the registry's Ascent gate and cost selection. The executable handle is resolved by the tile backend. */
        item regime : SelectionRegime;
        item executable : RegionTemplate;
        bind regime.modelPhase = executable.modelPhase;
    }
    item def RegisteredServiceEvidence :> ServicePlanKey {
        doc /* Registry record for one lowering. Backend qualification covers the fixed service cost profile and partial/final outputs. The layout law covers disjoint dense, width-eight pages with the admitted copy bound. Both limits include the endpoint. */
        attribute denseWidthEight : Boolean;
        attribute unitServiceQualified : Boolean;
        attribute maxALength : Integer;
        attribute maxBPosition : Integer;
    }
    calc def CoversServicePlan {
        in item record : RegisteredServiceEvidence;
        in item current : ServicePlanKey;
        in finalALength : Integer;
        in lastBPosition : Integer;
        return : Boolean;
        record.executableId == current.executableId and record.familyId == current.familyId and
        record.factsId == current.factsId and record.dispatchId == current.dispatchId and
        record.layoutId == current.layoutId and record.mixedPath == current.mixedPath and
        record.denseWidthEight and record.unitServiceQualified and
        finalALength <= record.maxALength and lastBPosition <= record.maxBPosition
    }
    calc def CoversRegime {
        in item cached : SelectionRegime;
        in item needed : SelectionRegime;
        return : Boolean;
        cached.familyId == needed.familyId and cached.factsId == needed.factsId and
            cached.modelPhase == needed.modelPhase and cached.rows == needed.rows
    }
    item def MixedSelection {
        doc /* For the shared numerical/target family, facts and exactly two sequences. Each entry is an explicitly admitted usable lowering for B:1 and A:k (ordered B,A). The two sets distinguish the output contract, including whether A needs final logits. */
        item family : MixedRegionFamily;
        attribute factsId : Integer;
        attribute partialChunks : Integer[0..*];
        attribute finalChunks : Integer[0..*];
    }
    calc def CanSelectFinalQueries {
        doc /* B owns original ordinal zero. A owns ordinals 1..k. The last A row has an output consumer only when the grant completes the suffix. Each ordinal not selected must have no other live hidden observer. All positions still write both K and V. */
        in item uses : LastLayerUses; in activeFamily : Integer; in currentFacts : Integer;
        in k : Integer; in remaining : Integer;
        return : Boolean;
        k > 0 and k <= remaining and uses.familyId == activeFamily and uses.factsId == currentFacts and
            uses.finalLayer and uses.completeUses and uses.kvDependsOnlyOnLayerInput and uses.tailOnlyProducesHidden and
            uses.otherHiddenRows->ControlFunctions::forAll { in row : Integer; row == 0 or (k == remaining and row == k) }
    }
    calc def MixedShapeAdmitted {
        in item selection : MixedSelection;
        in requiredFamilyId : Integer;
        in currentFactsId : Integer;
        in k : Integer;
        in remainingA : Integer;
        return : Boolean;
        k > 0 and k <= remainingA and selection.family.familyId == requiredFamilyId and
            selection.factsId == currentFactsId and selection.family.supportsDecodeAndPrefill and
            selection.family.isolatedCausalAttention and selection.family.rowLocalOutputs and
            (if k == remainingA ? selection.finalChunks->includes(k) else selection.partialChunks->includes(k))
    }
}
