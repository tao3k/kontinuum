// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ExecutionLineage {
    private import ScalarValues::*;

    item def FullBlockView {
        doc /* The ID resolves an immutable ordered page-generation vector in one arena, plan, layer/head and visibility domain. The extent counts fully readable slabs only. POO publishes the view before the compiler compares rows. */
        attribute domainId : Integer; attribute viewId : Integer; attribute generation : Integer; attribute extent : Integer;
    }
    item def TerminalCut {
        doc /* POO interns the residual value before the terminal layer and the ordered visible state after this row's state write. The plan and region bind loaded weights, the position policy, arithmetic schedule, normalization and head. Identities resolve to immutable values within one protection domain. A replay additionally needs access to their bytes. */
        item model : InferenceRegion::LoadedModelBinding;
        attribute domain : Integer; attribute region : Integer; attribute position : Integer;
        attribute residualValue : Integer; attribute visibleState : Integer;
    }
    calc def SameTerminalCut {
        in item a : TerminalCut; in item b : TerminalCut; return : Boolean;
        InferenceRegion::SameLoadedModel(a.model,b.model) and a.domain >= 0 and a.domain == b.domain and
            a.region >= 0 and a.region == b.region and a.position >= 0 and a.position == b.position and
            a.residualValue >= 0 and a.residualValue == b.residualValue and
            a.visibleState >= 0 and a.visibleState == b.visibleState
    }
    calc def SameBlockView {
        in item a : FullBlockView; in item b : FullBlockView; return : Boolean;
        a.domainId == b.domainId and a.viewId == b.viewId and a.generation == b.generation and
            a.extent >= 0 and a.extent == b.extent
    }
    item def AnchorComparison {
        doc /* Producer-issued exact longest common initial run of the two immutable views. */
        item anchor : FullBlockView; item member : FullBlockView; attribute depth : Integer;
    }

    item def PrefixRead {
        doc /* POO interns the complete ordered slice of generation-tagged slab handles with the occupied range, visibility policy and read revision. Descendants can have different current roots. The plan binds weights, adapter, layout and position transformation. A handle is valid only while its original storage is pinned. */
        attribute domainId : Integer;
        attribute planId : Integer;
        attribute arenaId : Integer;
        attribute sliceVersion : Integer;
        attribute firstBlock : Integer;
        attribute fullBlocks : Integer;
        attribute layerId : Integer;
        attribute kvHead : Integer;
    }
    item def AttentionUse {
        doc /* Per demand edge. Wait identity includes the runtime, branch incarnation, generation and wait. Inputs identify the query, exact private KV history, absolute positions, masks and all declared reads. Numeric profile includes the target and reduction schedule. */
        item span : PrefixRead;
        attribute familyId : Integer;
        attribute waitId : Integer;
        attribute inputRevision : Integer;
        attribute numericId : Integer;
        attribute pure : Boolean;
    }
    item def ProducerNode {
        doc /* One normalized SSA result on this exact plan. The registry qualifies its ordered operands, attributes, numbers and purity. Opaque, incomplete and state-writing entries have replayable false. */
        attribute resultPort : Integer; attribute operands : Integer[0..*] ordered nonunique;
        attribute replayable : Boolean;
    }
    item def ProducerGraph {
        doc /* The compiler supplies the validated SSA prefix before the projection, in definition order. The input list is unique. A sealed state value can enter as an immutable input. */
        item model : InferenceRegion::LoadedModelBinding;
        attribute revision : Integer; attribute inputs : Integer[0..*] ordered;
        item nodes : ProducerNode[0..*] ordered;
    }
    calc def SameInputValue {
        doc /* POO receipts use graph input order and share one version namespace per load, port and protection domain. A negative revision denotes a missing receipt. */
        in ports : Integer[0..*] ordered; in left : Integer[0..*] ordered nonunique;
        in right : Integer[0..*] ordered nonunique; in requestedPort : Integer; return : Boolean;
        attribute n : Integer = ports->SequenceFunctions::size();
        if left->SequenceFunctions::size() != n or right->SequenceFunctions::size() != n or not ports->SequenceFunctions::includes(requestedPort) ? false else
            (1..n)->ControlFunctions::forAll { in i : Integer; ports#(i) != requestedPort or (left#(i) >= 0 and left#(i) == right#(i)) }
    }
    calc def SameProducerValue {
        in item graph : ProducerGraph; in left : Integer[0..*] ordered nonunique;
        in right : Integer[0..*] ordered nonunique; in requestedPort : Integer; in prefixLength : Integer; return : Boolean;
        if prefixLength < 0 or prefixLength > graph.nodes->SequenceFunctions::size() ? false else
        if prefixLength == 0 ? SameInputValue(graph.inputs,left,right,requestedPort) else
        if graph.nodes#(prefixLength).resultPort != requestedPort ? SameProducerValue(graph,left,right,requestedPort,prefixLength-1) else
            graph.nodes#(prefixLength).replayable and graph.nodes#(prefixLength).operands->ControlFunctions::forAll {
                in operand : Integer; SameProducerValue(graph,left,right,operand,prefixLength-1) }
    }
    calc def ProducerSliceBoundary {
        return : Boolean;
        item loaded : InferenceRegion::LoadedModelBinding;
        item mix : ProducerNode { attribute :>> resultPort = 4; attribute :>> operands = (1,0); attribute :>> replayable = true; }
        item effect : ProducerNode { attribute :>> resultPort = 5; attribute :>> operands = (1,2); attribute :>> replayable = false; }
        item hidden : ProducerNode { attribute :>> resultPort = 7; attribute :>> operands = (4,2); attribute :>> replayable = true; }
        item consumer : ProducerNode { attribute :>> resultPort = 8; attribute :>> operands = (4,5); attribute :>> replayable = true; }
        item graph : ProducerGraph {
            item :>> model = loaded; attribute :>> revision = 6; attribute :>> inputs = (0,1,2,3); item :>> nodes = (mix,effect,hidden,consumer);
        }
        SameProducerValue(graph,(8,66,12,3),(8,66,12,9),7,3) and
            not SameProducerValue(graph,(8,66,12,3),(8,66,13,3),7,3) and
            SameProducerValue(graph,(8,66,12,3),(8,66,13,3),4,3) and
            not SameProducerValue(graph,(8,66,12,3),(8,193,12,3),7,3) and
            not SameProducerValue(graph,(8,66,-1,3),(8,66,-1,3),7,3) and
            not SameProducerValue(graph,(8,66,12,3),(8,66,12,3),5,3) and
            not SameProducerValue(graph,(8,66,12,3),(8,66,12,3),8,4)
    }
    item def ProjectionRead {
        doc /* The producer version identifies the SSA value and its frozen dependencies. A resident invocation binds it to held bytes. A fresh invocation names the reserved destination generation for that value before execution. The backend orders its first write before projection in the same command. Compare the sharing domain, view and generation at issue. */
        item model : InferenceRegion::LoadedModelBinding;
        attribute sharingDomain : Integer; attribute producerVersion : Integer; attribute allocationId : Integer; attribute generation : Integer;
        attribute offset : Integer; attribute columns : Integer; attribute hiddenPort : Integer;
        attribute scorePort : Integer; attribute weightViewId : Integer; attribute expressionId : Integer;
    }
    calc def SameProjectionRead {
        in item a : ProjectionRead; in item b : ProjectionRead; return : Boolean;
        InferenceRegion::SameLoadedModel(a.model,b.model) and a.sharingDomain == b.sharingDomain and a.producerVersion == b.producerVersion and
            a.allocationId == b.allocationId and a.generation == b.generation and a.offset >= 0 and a.offset == b.offset and
            a.columns > 0 and a.columns == b.columns and a.hiddenPort == b.hiddenPort and a.scorePort == b.scorePort and
            a.weightViewId == b.weightViewId and a.expressionId == b.expressionId
    }
    calc def SamePrefixRead {
        in item a : PrefixRead; in item b : PrefixRead;
        return : Boolean;
        a.domainId == b.domainId and a.planId == b.planId and a.arenaId == b.arenaId and
        a.sliceVersion == b.sliceVersion and a.firstBlock == b.firstBlock and a.fullBlocks > 0 and
        a.fullBlocks == b.fullBlocks and a.layerId == b.layerId and a.kvHead == b.kvHead
    }

    enum def CowInstruction { enum forkCopy; enum continuePath; enum joinSubmit; }
    calc def TailHandleInstruction {
        doc /* At a reached tail operand the existing page authority classifies the write.
           The continuation interpreter issues a producer only on the executed detach path.
           A direct write retains its separate data-readiness contract. */
        in writesTail : Boolean; in mustDetach : Boolean; return : CowInstruction;
        if writesTail and mustDetach ? CowInstruction::forkCopy else CowInstruction::continuePath
    }
}
