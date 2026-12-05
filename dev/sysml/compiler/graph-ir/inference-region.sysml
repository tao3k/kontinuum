// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package InferenceRegion {
    private import ScalarValues::*;
    item def FirstKvEntry {
        doc /* Immutable instruction and operands retained by the home for
           an admitted private wait. The timeout binding supplies scope and generation. */
        attribute planRevision : Integer; attribute entryPc : Integer; attribute effectOrdinal : Integer;
        attribute pathRoot : Integer; attribute logicalPage : Integer; attribute valueOffset : Integer;
    }
    calc def CanLowerFirstKvEntry {
        in preparedCapture : Boolean; in operandsFrozen : Boolean; in pureThroughRead : Boolean;
        in allNativeLandingsJoinOnly : Boolean; return : Boolean;
        preparedCapture and operandsFrozen and pureThroughRead and allNativeLandingsJoinOnly
    }
    calc def SameFirstKvEntry {
        in item a : FirstKvEntry; in item b : FirstKvEntry; return : Boolean;
        a.planRevision==b.planRevision and a.entryPc==b.entryPc and a.effectOrdinal==b.effectOrdinal and
          a.pathRoot==b.pathRoot and a.logicalPage==b.logicalPage and a.valueOffset==b.valueOffset
    }
    calc def CertifiedCausalLookback {
        doc /* The registered hidden-row transfer proves locality for the
           effective mask and a fixed numerical execution. Form 1 is a causal
           window counting self; form 2 is full causal. A missing proof or
           an unsupported operator has no transfer descriptor. */
        in form : Integer; in window : Integer; in length : Integer;
        in provedLocality : Boolean; in pointwiseKV : Boolean; return : Integer;
        if length <= 0 or not provedLocality or not pointwiseKV ? -1
        else if form == 1 and window >= 1 ? window-1 else if form == 2 ? length-1 else -1
    }
    item def PeerCutUses {
        doc /* Resource IDs are normalized alias classes at one bound plan and invocation. The peer dependency closure includes state, terminal status, grammar, sampling and the effect sink. Child effects include writes, revocation and failure propagation. Shared immutable reads may appear in both stages. */
        attribute complete : Boolean; attribute peerDependsOn : Integer[0..*];
        attribute childMayChange : Integer[0..*]; attribute jointCommit : Boolean;
    }
    item def SelectedChildUse {
        doc /* SSA values at the exact decode occurrence. The selected original ID feeds both the next embedding and the immutable descriptor lookup. The first body's updated state feeds the second. A required intermediate host observation ends this region. */
        attribute firstId : Integer; attribute embeddingId : Integer; attribute lookupId : Integer;
        attribute firstStateOut : Integer; attribute childStateIn : Integer;
        attribute closedUses : Boolean; attribute rootOp : Integer; attribute childOp : Integer;
        attribute hostTurnsAfter : Integer[0..*];
    }
    calc def CanCrossDecodeInterval {
        in rootOp : Integer; in childOp : Integer; in hostTurnsAfter : Integer[0..*]; return : Boolean;
        rootOp >= 0 and rootOp < childOp and hostTurnsAfter->ControlFunctions::forAll { in op : Integer; op < rootOp or op >= childOp }
    }
    calc def SelectedChildOperands {
        in item ports : SelectedChildUse; return : Boolean;
        ports.closedUses and CanCrossDecodeInterval(ports.rootOp,ports.childOp,ports.hostTurnsAfter) and ports.firstId == ports.embeddingId and
            ports.firstId == ports.lookupId and ports.firstStateOut == ports.childStateIn
    }
    item def RecurrentUpdateUse {
        doc /* Normalized use at one persistent update. driverOperand identifies the complete ordered operand tuple at its SSA definition. codecId fixes its exact numerical representation. */
        attribute graphRev : Integer; attribute updateNode : Integer; attribute driverOperand : Integer;
        attribute codecId : Integer; attribute completeTuple : Boolean;
    }
    item def CategoricalPolicy {
        doc /* POO resolves the policy identity from the mask and score-to-mass semantics, canonical token order, generator, word range and replay convention. Bind the actual stream and cursor per invocation. */
        attribute policyId : Integer;
        attribute wordRange : Integer;
    }
    item def MaskedMassUse {
        doc /* Complete SSA use scan for projection followed by mask, eligible row maximum and the declared mass table. The policy identity covers the score-word decoder, distance rule and table entries. */
        attribute revision : Integer; attribute hiddenInput : Integer; attribute scorePort : Integer;
        attribute consumedScore : Integer; attribute maskInput : Integer; attribute massOutput : Integer;
        attribute policyId : Integer; attribute projectionOrder : Integer;
        attribute completePrivateUse : Boolean; attribute maskBeforeRowMaximum : Boolean;
        attribute completeHiddenUses : Boolean; attribute hiddenExported : Boolean; attribute hiddenReaders : Integer[0..*];
    }

    item def RegionContract {
        doc /* Interned semantics for one normalized region. operationId covers ordered data dependencies and effects. representationId covers tensor encoding, numeric policy, shape regime and layout. dispatchId covers the backend binary and ABI. */
        attribute operationId : Integer;
        attribute stateLawId : Integer;
        attribute representationId : Integer;
        attribute dispatchId : Integer;
    }
    item def LoadedModelBinding {
        doc /* The loader resolves exact artifacts. graphPlanId includes lowering, regime, target and state layout. tokenizerDomainId includes tokenizer revision, output-head width, ID mapping and control policy. weightsId includes adapters and scales. */
        attribute graphPlanId : Integer;
        attribute tokenizerDomainId : Integer;
        attribute weightsId : Integer;
    }
    item def LoadedOperandTable {
        doc /* The format adapter resolves immutable weight views for this load. Each value identifies the complete operand in the qualified representation, including scales. Table slots are one-based. */
        item model : LoadedModelBinding;
        attribute values : Integer[0..*] ordered nonunique;
    }
    item def RegionOccurrence {
        item contract : RegionContract;
        doc /* Graph IR maps local weight ports to this load's table slots in operand order. Repeated occurrences can read different slots. */
        attribute slots : Integer[0..*] ordered nonunique;
    }
    item def BoundPartition {
        item model : LoadedModelBinding;
        ref occurrences : RegionOccurrence[0..*] ordered nonunique;
    }
    calc def SameLoadedModel {
        in item issued : LoadedModelBinding; in item current : LoadedModelBinding;
        return : Boolean;
        issued.graphPlanId == current.graphPlanId and issued.tokenizerDomainId == current.tokenizerDomainId and
            issued.weightsId == current.weightsId
    }
    item def SourceRuleUse {
        doc /* Graph IR instantiates a registered lowering law on one POO source occurrence. sourceKey includes the operation, actual operand ports, attributes, numerical and state semantics. qualified covers applicability to this load and the law for these exact emitted operations, including effects. */
        item model : LoadedModelBinding;
        attribute sourceKey : Integer;
        attribute qualified : Boolean;
        attribute irOffset : Integer;
        attribute emitted : Integer[0..*] ordered nonunique;
    }
    calc def MatchesExpansion {
        in item application : SourceRuleUse; in irOps : Integer[0..*] ordered nonunique;
        in expectedOffset : Integer;
        return : Boolean;
        attribute n : Integer = application.emitted->SequenceFunctions::size();
        if expectedOffset < 0 or application.irOffset != expectedOffset or
            expectedOffset+n > irOps->SequenceFunctions::size() ? false else if n == 0 ? true else
            (1..n)->ControlFunctions::forAll { in j : Integer;
                application.emitted#(j) == irOps#(expectedOffset+j) }
    }
    calc def SourceLoweringChecked {
        doc /* POO supplies source occurrences in validated dependency and effect order. Check each rule at its ordinal and consume the emitted IR contiguously. An empty expansion requires a qualified identity effect. */
        in item loaded : LoadedModelBinding;
        in sourceKeys : Integer[0..*] ordered nonunique;
        in uses : SourceRuleUse[0..*] ordered nonunique;
        in irOps : Integer[0..*] ordered nonunique;
        return : Boolean;
        attribute n : Integer = sourceKeys->SequenceFunctions::size();
        if uses->SequenceFunctions::size() != n ? false else if n == 0 ? irOps->SequenceFunctions::size() == 0 else
            (1..n)->ControlFunctions::forAll { in i : Integer;
                item u : SourceRuleUse = uses#(i);
                attribute offset : Integer = if i == 1 ? 0 else uses#(i-1).irOffset + uses#(i-1).emitted->SequenceFunctions::size();
                SameLoadedModel(u.model,loaded) and u.qualified and u.sourceKey == sourceKeys#(i) and
                    MatchesExpansion(u,irOps,offset) and
                    (i != n or offset+u.emitted->SequenceFunctions::size() == irOps->SequenceFunctions::size())
            }
    }
    item def PlanStageKeys {
        doc /* Resolved dependencies of the normalized graph, admission rules and physical recipe. Include weight identity in any stage that specializes on weight values. Per-load tensor binding is checked even when all three stages can be reused. */
        attribute semanticId : Integer;
        attribute rulesId : Integer;
        attribute targetId : Integer;
    }
    enum def ModelPhase { enum prefill; enum decode; enum draftVerification; }
    enum def HostBoundary { enum publishToken; enum requestTool; enum chooseBranch; enum obtainMask; enum yieldBudget; }
    item def ProjectionWeight {
        doc /* Graph IR resolves the matrix operand of this projection at this revision. decodeId identifies the numerical function from the declared source representation to a weight word, including rounding. */
        attribute tensorId : Integer; attribute rows : Integer; attribute columns : Integer; attribute decodeId : Integer;
    }
    item def CheckedBinary32Greedy {
        doc /* A selectable ModelSpec policy. Mask first. Any eligible NaN rejects this row. Otherwise order binary32 numerically, including infinities and subnormals. Both zero signs tie. Equal scores select the smaller token ID. Empty support has a distinct outcome. */
        attribute policyId : Integer;
    }
    item def MaskedHeadUses {
        doc /* Graph IR normalizes the adjacent projection and greedy read to SSA port IDs. The scan resolves input ports in source order and enumerates readers of the score vector, including graph outputs and external observations. */
        attribute graphRev : Integer;
        item weight : ProjectionWeight;
        attribute hiddenInput : Integer;
        attribute projectionPort : Integer;
        attribute greedyInput : Integer;
        attribute greedyNode : Integer;
        attribute readerIds : Integer[0..*];
        attribute exportedScores : Boolean;
        attribute adjacentProjectionGreedy : Boolean;
        attribute scopedAndComplete : Boolean;
    }
    item def RopeScatterRegion {
        doc /* Normalized one-head FP32 pair region. The spec revision binds weights, theta, bias, coordinate pairing and arithmetic policy. SSA inputs name the rotated K result and original projected V. The effect index covers observers of Q/K scratch and the ordered KV store. */
        attribute specRevision : Integer;
        attribute graphRevision : Integer;
        attribute headDim : Integer;
        attribute qHeads : Integer;
        attribute kvHeads : Integer;
        attribute fullFp32Profile : Boolean;
        attribute rotatedK : Integer;
        attribute scatterK : Integer;
        attribute projectedV : Integer;
        attribute scatterV : Integer;
        attribute factsComplete : Boolean;
        attribute hiddenUses : Integer;
        attribute interveningEffects : Integer;
    }
    item def RegionTemplate {
        doc /* Interned identity for a lowered model graph, weights and adapter revision, numeric profile, phase, target device/ABI, KV format and supported shape and sampling/mask family. Equal keys permit the same native entry point. Each invocation still binds its own current inputs. */
        attribute executableId : Integer;
        attribute modelPhase : ModelPhase;
    }
    item def ServicePlanKey {
        doc /* Projection of a lowered plan at the serving ABI. executableId identifies the compiled revision, familyId the normalized graph/weights/numeric family and factsId the Ascent selection revision. dispatchId interns backend, op, weight/activation dtype, determinism and ABI revision. layoutId identifies the physical state layout. */
        attribute executableId : Integer;
        attribute familyId : Integer;
        attribute factsId : Integer;
        attribute dispatchId : Integer;
        attribute layoutId : Integer;
        attribute mixedPath : Boolean;
    }
    calc def NativeInputCount {
        doc /* Count known input positions on one row up to the next host decision. A decode consumes its pending token. A verified draft consumes its pending token and the entire admitted proposal. A short grant may split prefill. Zero leaves the work with its owner. */
        in modelPhase : ModelPhase;
        in knownBeforeBoundary : Integer;
        in grantedInputs : Integer;
        return : Integer;
        if knownBeforeBoundary <= 0 or grantedInputs <= 0 ? 0
        else if modelPhase == ModelPhase::decode ? 1
        else if modelPhase == ModelPhase::draftVerification and grantedInputs < knownBeforeBoundary ? 0
        else if grantedInputs < knownBeforeBoundary ? grantedInputs else knownBeforeBoundary
    }
    item def RegionInvocation {
        item plan : RegionTemplate;
        attribute nextBoundary : HostBoundary;
        attribute knownBeforeBoundary : Integer;
        assert constraint { knownBeforeBoundary >= 0 }
    }
    item def MixedRegionFamily {
        doc /* Proposed POO target manifest and lowering for one decode sequence plus a causally ordered prefill chunk on another sequence. For k prefill inputs the native call has two sequences, 1+k token positions and independent KV extents. Intermediate chunks return an A cursor; final chunks also return A's next-token logits. B always has a decode output. */
        attribute familyId : Integer;
        attribute isolatedCausalAttention : Boolean;
        attribute rowLocalOutputs : Boolean;
        attribute supportsDecodeAndPrefill : Boolean;
    }
    item def LastLayerUses {
        doc /* Versioned def-use and effect scan at a dense causal layer. otherHiddenRows names every additional observer of a post-attention hidden row, e.g. a debug output or checkpoint. A future operator with another persistent effect needs its own law. */
        attribute familyId : Integer; attribute factsId : Integer;
        attribute finalLayer : Boolean; attribute completeUses : Boolean;
        attribute kvDependsOnlyOnLayerInput : Boolean; attribute tailOnlyProducesHidden : Boolean;
        attribute otherHiddenRows : Integer[0..*];
    }

    calc def SamePhysicalParent {
        doc /* Producer identity interns authorized input closure, operator, model,
           adapter, positions, numeric contract and execution island in this wave.
           The compiler must expose independent legal materialization boundaries. */
        in firstId : Integer; in otherId : Integer; in closedReads : Boolean;
        in sameShareDomain : Boolean; in oneEvaluationLive : Boolean; return : Boolean;
        firstId >= 0 and firstId == otherId and closedReads and sameShareDomain and oneEvaluationLive
    }
}
