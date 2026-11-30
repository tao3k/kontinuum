// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package FusedRegionBackend {
    private import ScalarValues::*;
    private import InferenceRegion::LoadedModelBinding;
    private import InferenceRegion::SameLoadedModel;
    item def SelectedChildEntry {
        doc /* Qualification of this binary for the load, shape and numeric policy. Both dependent phases execute under one fence. The selected ID and state become visible before embedding, table lookup and the second body. Keep private state recoverable at both offsets. */
        attribute signature : Integer; attribute orderedIdAndState : Boolean; attribute exactHeadAndBody : Boolean;
        attribute missesReturnPrefix : Boolean; attribute isolatedCuts : Boolean; attribute originalRowMap : Boolean;
    }
    calc def CanRunSelectedChild {
        in item binary : SelectedChildEntry; in signature : Integer; return : Boolean;
        binary.signature == signature and binary.orderedIdAndState and binary.exactHeadAndBody and
            binary.missesReturnPrefix and binary.isolatedCuts and binary.originalRowMap
    }
    calc def RotatedMassRank {
        doc /* Physical order is hi followed by lo. Serial order is lo followed by hi. Totals refer to this row's eligible peak and original IDs. A negative return declines the route. */
        in lo : Integer; in hi : Integer; in acceptedRank : Integer; in certifiedRotation : Boolean; return : Integer;
        if not certifiedRotation or lo < 0 or hi < 0 or acceptedRank < 0 or acceptedRank >= lo+hi ? -1
        else if acceptedRank < lo ? hi+acceptedRank else acceptedRank-lo
    }
    item def MassImageQualification {
        doc /* Capability for a bound entry and packing shape. Include mass rows and shard summaries in the byte bound. Ordered shards cover the post-mask integer vector with qualified conversion, nonnegative weights and checked sums. */
        item model : LoadedModelBinding;
        attribute binaryId : Integer; attribute policyId : Integer; attribute packedRows : Integer;
        attribute returnsMassImage : Boolean; attribute exactOrderedMasses : Boolean; attribute rowByteBound : Integer;
        attribute gathersAllowedOnly : Boolean;
        doc /* The following fields qualify a gather entry. The projection order includes the arithmetic and representation. The integer accumulator covers every intermediate shard and row sum. */
        attribute projectionOrder : Integer; attribute canonicalIds : Boolean; attribute eligibleRowPeak : Boolean;
        attribute candidateLimit : Integer; attribute maxEntryMass : Integer; attribute accumulatorMax : Integer;
        attribute levelDecoderQualified : Boolean; attribute loadedTableMatches : Boolean;
        attribute stateOnlyRowQualified : Boolean; attribute zeroGapMass : Integer;
    }
    enum def ProducerCut { enum residentHidden; enum graphInputs; }
    item def HeadExecutable {
        doc /* Immutable catalog record from the backend qualifier. The expression identity includes ordered operations, conversions and rounding. Row count is the actual dispatch shape. */
        item model : LoadedModelBinding;
        item scoreReduction : CheckedScoreReduction[0..1];
        item weightView : ProjectionWeightView::MatrixView;
        attribute producerCut : ProducerCut[0..1];
        attribute binaryId : Integer;
        attribute expressionId : Integer;
        attribute packedRows : Integer;
        attribute candidateOnly : Boolean;
        attribute maxCandidates : Integer;
        attribute packBound : Integer;
        attribute deviceBound : Integer;
    }
    item def CheckedScoreReduction {
        doc /* Qualification of the selector on arbitrary binary32 words for this target executable and result ABI. The enclosing head binds the projection to each load. rawClassification covers both NaN signs and payload classes. qualifiedMerge covers every lane and the final return word. */
        attribute binaryId : Integer; attribute policyId : Integer;
        attribute rawClassification : Boolean; attribute qualifiedMerge : Boolean; attribute signedWordPerRow : Boolean;
    }
    enum def GreedyWordFormat { enum signedTokenId; enum orderedCleanSubset; enum guardedPair; enum guardedFields; }
    calc def GuardPairStates {
        in n : Integer; in m : Integer; return : Integer;
        1+n+m+2*n*m
    }
    private calc def GuardFieldRadix {
        in n : Integer; in stride : Integer; return : Integer;
        if stride > n ? stride else GuardFieldRadix(n,2*stride)
    }
    calc def CanEncodeGuardPair {
        in format : GreedyWordFormat; in n : Integer; in m : Integer; in qualified : Boolean; return : Boolean;
        qualified and n > 0 and m > 0 and n < 2147483648 and m < 2147483648 and
            ((format == GreedyWordFormat::guardedPair and GuardPairStates(n,m) <= 2147483648) or
                (format == GreedyWordFormat::guardedFields and 2*GuardFieldRadix(n,1)*GuardFieldRadix(m,1) <= 2147483648))
    }
    calc def RankedWordStates {
        doc /* Ordered distinct non-NaN IDs drawn from an immutable dictionary. Zero denotes an empty valid list. The binary classifies both NaN signs before ordering by score and original token ID. */
        in n : Integer; return : Integer;
        if n < 0 or n > 13 ? -1 else if n == 0 ? 1 else 1+n*RankedWordStates(n-1)
    }
    calc def CanEncodeRankedWord {
        in format : GreedyWordFormat; in n : Integer; in qualifiedBinary : Boolean; return : Boolean;
        format == GreedyWordFormat::orderedCleanSubset and qualifiedBinary and n >= 0 and n <= 12
    }
    enum def HeadLayout { enum packedRows; enum broadcastRows; enum unionScores; }
    calc def HiddenRow {
        in layout : HeadLayout; in ordinal : Integer; return : Integer;
        if layout == HeadLayout::packedRows ? ordinal else 0
    }
    calc def SingleProjectionWork {
        in layout : HeadLayout; in rows : Integer; return : Boolean;
        rows > 0 and HiddenRow(layout,rows-1) == 0 and (rows == 1 or layout == HeadLayout::unionScores)
    }
    calc def NativeSparseHiddenFits {
        doc /* Source path through final RMSNorm and the packed F16/Q4 sparse head. Physical cells are float hidden words. These shape guards cover row addressing and full column groups. Numeric and selector qualification are separate. */
        in rows : Integer; in columns : Integer; in availableCells : Integer; in groupWidth : Integer; return : Boolean;
        if groupWidth != 4 and groupWidth != 32 ? false else
            rows > 0 and columns > 0 and columns <= 4294967040 and rows*columns <= 4294967296 and rows*columns <= availableCells and
            columns % groupWidth == 0
    }
    calc def HeadOperandBoundary {
        return : Boolean;
        NativeSparseHiddenFits(2,32,64,4) and NativeSparseHiddenFits(2,32,64,32) and
            not NativeSparseHiddenFits(2,32,32,4) and not NativeSparseHiddenFits(2,35,70,4) and
            not NativeSparseHiddenFits(2,36,72,32) and not NativeSparseHiddenFits(2,2147483680,4294967360,32) and
            not NativeSparseHiddenFits(1,4294967044,4294967044,4) and
            not SingleProjectionWork(HeadLayout::packedRows,2) and not SingleProjectionWork(HeadLayout::broadcastRows,2) and
            SingleProjectionWork(HeadLayout::unionScores,2)
    }
    item def SharedProjectionExecutable {
        doc /* This proposal is offered only on a qualified cohort. Its physical entry becomes available to the commit under this grant. Bounds include gathering, scratch and per-row reduction through the signed return ABI. A proposal that also computes hidden must cover its producer work in the admitted service budget. */
        item headBinary : HeadExecutable;
        attribute headLayout : HeadLayout;
        attribute unionCapacity : Integer;
        attribute exactRawWords : Boolean; attribute independentSelectors : Boolean;
    }
    item def ProducerNodePrice {
        doc /* Per occurrence on the exact binary and shape. Ordinals 1 to 4 denote representative execution, client execution, client borrow and independent singleton. Negative or missing entries are unqualified. Zero is an explicit bound. */
        attribute resultPort : Integer;
        attribute pack : Integer[0..4] ordered nonunique; attribute gpu : Integer[0..4] ordered nonunique;
    }
    item def ProducerPrices {
        doc /* Per-command qualification for one host packing phase followed by one FIFO device phase. Each price bounds the assigned work in its allowed context. Remaining work and overhead belong to the head entry. */
        item model : LoadedModelBinding; attribute graphRev : Integer; attribute binaryId : Integer; attribute packedRows : Integer;
        item rates : ProducerNodePrice[0..*] ordered;
    }
    calc def RateAt {
        in item row : ProducerNodePrice; in roleIndex : Integer; in onDevice : Boolean; return : Integer;
        if roleIndex < 1 ? -1 else if onDevice ?
            (if roleIndex > row.gpu->SequenceFunctions::size() ? -1 else row.gpu#(roleIndex))
        else (if roleIndex > row.pack->SequenceFunctions::size() ? -1 else row.pack#(roleIndex))
    }
    calc def ProducerStepCost {
        in item row : ProducerNodePrice; in rows : Integer; in borrow : Boolean; in onDevice : Boolean; return : Integer;
        attribute primary : Integer = RateAt(row,if rows == 1 ? 4 else 1,onDevice);
        attribute other : Integer = if rows == 1 ? 0 else RateAt(row,if borrow ? 3 else 2,onDevice);
        if primary < 0 or other < 0 or (rows != 1 and rows != 2) ? -1 else primary+other
    }
    calc def ProducerCost {
        in item graph : ExecutionLineage::ProducerGraph; in item book : ProducerPrices;
        in left : Integer[0..*] ordered nonunique; in right : Integer[0..*] ordered nonunique;
        in selected : Integer[0..*]; in onDevice : Boolean; in index : Integer; in total : Integer; return : Integer;
        attribute n : Integer = graph.nodes->SequenceFunctions::size();
        attribute activeRow : Boolean = index >= 1 and index <= n and n == book.rates->SequenceFunctions::size();
        attribute borrow : Boolean = if not activeRow or book.packedRows != 2 ? false else
            selected->SequenceFunctions::includes(graph.nodes#(index).resultPort) and
            ExecutionLineage::SameProducerValue(graph,left,right,graph.nodes#(index).resultPort,index);
        attribute cost : Integer = if activeRow ? ProducerStepCost(book.rates#(index),book.packedRows,borrow,onDevice) else -1;
        if n != book.rates->SequenceFunctions::size() or index < 1 or index > n+1 or total < 0 ? -1 else
        if index == n+1 ? total else if cost < 0 or graph.nodes#(index).resultPort != book.rates#(index).resultPort ? -1 else
            ProducerCost(graph,book,left,right,selected,onDevice,index+1,total+cost)
    }
    calc def CoversCandidateUnion {
        doc /* The mask owners supply exact unique candidate IDs for each row. Each physical score must occur once and every requested ID must have a score. */
        in a : Integer[0..*]; in b : Integer[0..*]; in scored : Integer[0..*] ordered nonunique;
        in width : Integer; in capacity : Integer; return : Boolean;
        attribute n : Integer = scored->SequenceFunctions::size();
        if n < 1 or n > capacity ? false else a->SequenceFunctions::size() > 0 and b->SequenceFunctions::size() > 0 and
            a->ControlFunctions::forAll { in t : Integer; scored->SequenceFunctions::includes(t) } and
            b->ControlFunctions::forAll { in t : Integer; scored->SequenceFunctions::includes(t) } and
            scored->ControlFunctions::forAll { in t : Integer; t >= 0 and t < width and
                (a->SequenceFunctions::includes(t) or b->SequenceFunctions::includes(t)) } and
            (1..n)->ControlFunctions::forAll { in i : Integer;
                (1..n)->ControlFunctions::forAll { in j : Integer; i == j or scored#(i) != scored#(j) } }
    }
    calc def HeadPolicyFits {
        in item head : HeadExecutable; in item active : LoadedModelBinding;
        in requiredPolicyId : Integer; in vocab : Integer; return : Boolean;
        SameLoadedModel(head.model,active) and
            (if requiredPolicyId == 0 ? head.scoreReduction->SequenceFunctions::isEmpty()
             else requiredPolicyId > 0 and head.scoreReduction->SequenceFunctions::size() == 1 and
                 head.scoreReduction.binaryId == head.binaryId and head.scoreReduction.policyId == requiredPolicyId and
                 vocab > 0 and vocab <= 2147483648 and head.scoreReduction.rawClassification and
                 head.scoreReduction.qualifiedMerge and head.scoreReduction.signedWordPerRow)
    }
    item def ForcedSpanEntry {
        doc /* Evidence for one physical shape. Preserve all body-state writes, the peer return and a valid private state view at every adoptable offset. An append-KV backend can supply cursor-limited views. Overwritten recurrent state requires retained intermediate images or a separately qualified recovery route. */
        item model : LoadedModelBinding;
        attribute binaryId : Integer; attribute policyId : Integer; attribute spanLength : Integer;
        attribute peerRows : Integer; attribute protectedOutputOrdinal : Integer;
        attribute exactBodyAndPeer : Boolean; attribute recoverablePrefixes : Boolean;
        attribute packBound : Integer; attribute gpuBound : Integer;
    }
    item def HybridSpanEntry :> ForcedSpanEntry {
        doc /* A specialization for a packed command that records one exact recurrence driver per position. The actor supplies a qualified cell anchor at span entry. The fixed byte stride includes alignment and all recurrence inputs required at one position. Device timing covers these stores. */
        attribute clippedKvExact : Boolean; attribute driversExact : Boolean; attribute replayUpdateExact : Boolean;
        attribute driverPositions : Integer; attribute driverStride : Integer;
        attribute :>> recoverablePrefixes = spanLength > 0 and clippedKvExact and driversExact and replayUpdateExact and
            driverPositions >= spanLength and driverStride > 0;
    }
    calc def CoversHeadRow {
        in item headBinary : HeadExecutable; in item active : LoadedModelBinding;
        in packedRows : Integer; in requiredOrder : Integer; in candidates : Integer;
        return : Boolean;
        SameLoadedModel(headBinary.model,active) and packedRows > 0 and headBinary.packedRows == packedRows and
            headBinary.expressionId == requiredOrder and headBinary.packBound >= 0 and headBinary.deviceBound > 0 and candidates > 0 and
            (not headBinary.candidateOnly or candidates <= headBinary.maxCandidates)
    }
    item def KernelQualification {
        doc /* Issued for a specific binary, ABI, operation, numeric mode and state layout. Word laws cover bias, rotate and KV conversion. Address laws and trace coverage account for all scratch and slab writes, including preservation outside the footprint. */
        attribute planKey : Integer;
        attribute dispatchKey : Integer;
        attribute wordLaws : Boolean;
        attribute addressLaws : Boolean;
        attribute exactWriteCoverage : Boolean;
    }
    calc def CanBindRegion {
        in item evidence : KernelQualification;
        in planKey : Integer;
        in dispatchKey : Integer;
        in frozenRootMatches : Boolean;
        in completeFrozenOperands : Boolean;
        in rangesInBounds : Boolean;
        in exclusiveDisjointWrites : Boolean;
        return : Boolean;
        evidence.planKey == planKey and evidence.dispatchKey == dispatchKey and
        evidence.wordLaws and evidence.addressLaws and evidence.exactWriteCoverage and
        frozenRootMatches and completeFrozenOperands and rangesInBounds and exclusiveDisjointWrites
    }
}
