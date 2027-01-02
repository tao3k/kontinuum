// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package PolicyPanel {
    private import ScalarValues::*;
    private import Kontinuum::*;
    requirement def ExactPolicyPanel :> KontinuumInvariant {
        doc /* Deliver one greedy token per authorized policy on one sealed
        logit row. Two distinct ordered maxima certify the best untouched ID
        for one edit. Gather the raw score for each edited ID. Bind arithmetic,
        tie order, bias semantics and the observer before selecting a kernel.
        Use the producer fence and a lease, copy or evaluated gathers before
        the device slot is overwritten. Check publication at the branch owner.
        Multi-token reuse requires the entire next producer state to agree. */
    }
    calc def Admits {
        in finiteRow : Boolean; in vocab : Integer; in edits : Integer;
        in exactPolicy : Boolean; in onlyGreedyId : Boolean;
        in versionScopedAndRetained : Boolean; return : Boolean;
        finiteRow and vocab >= 2 and edits == 1 and exactPolicy and
            onlyGreedyId and versionScopedAndRetained
    }
    calc def Winner {
        doc /* Integer priorities encode score order including the ID tie
        break for eligible tokens. The banned ID ranks below any survivor. */
        in leaderId : Integer; in backupId : Integer; in edit : Integer;
        in firstRank : Integer; in secondRank : Integer; in changedRank : Integer;
        return : Integer;
        if edit == leaderId ?
            (if changedRank > secondRank ? edit else backupId)
        else (if changedRank > firstRank ? edit else leaderId)
    }
    calc def ReachesTen {
        in common : Integer; in referenceCost : Integer; in sharedCost : Integer;
        return : Boolean;
        common >= 0 and referenceCost >= 0 and sharedCost >= 0 and
        common+sharedCost > 0 and referenceCost >= 9*common+10*sharedCost
    }
    calc def MayPlanReport {
        in oneAuthorizedVectorObserver : Boolean; in independentlyVisibleEffects : Boolean;
        in descriptorQualified : Boolean; return : Boolean;
        oneAuthorizedVectorObserver and not independentlyVisibleEffects and descriptorQualified
    }
    calc def ThresholdCertificate {
        doc /* Index zero means bias -99. The upper limit denotes unreachable.
        Boundary observations come from the dense oracle at the same row. */
        in answer : Integer; in limit : Integer; in monotonePredicate : Boolean;
        in winsAtAnswer : Boolean; in losesAtPrevious : Boolean; return : Boolean;
        limit > 0 and answer >= 0 and answer <= limit and monotonePredicate and
        (answer == limit or winsAtAnswer) and (answer == 0 or losesAtPrevious)
    }
    requirement def ScopedThresholdReport :> KontinuumInvariant {
        doc /* Publish to the live single report owner at most once. A result
        byte from 0 to 200 encodes the least winning integer bias plus 99,
        including the unreachable sentinel. Its observer asks whether a
        particular target wins. Bind target order, scope, row equivalence,
        domain, rounding and tie order separately from the result bytes.
        A caller observing the alternate winner needs additional information. */
    }
    calc def CanAnswerProbe {
        in targetCovered : Boolean; in sameObserver : Boolean;
        in authorizedAtRead : Boolean; in certifiedRowAndPolicy : Boolean;
        in bias : Integer; in code : Integer; return : Boolean;
        targetCovered and sameObserver and authorizedAtRead and certifiedRowAndPolicy and
        bias >= -99 and bias <= 100 and code >= 0 and code <= 200
    }
    calc def WinsAtBias {
        in code : Integer; in bias : Integer; return : Boolean;
        CanAnswerProbe(true,true,true,true,bias,code) and code <= bias+99
    }
    requirement def ConditionalLabelReport :> KontinuumInvariant {
        doc /* A report contains ordered conditional probabilities over nonempty
        sets of distinct named token IDs at a fixed position. Co-membership
        connects the sets. Within a component the observer reads score
        differences. A bridge or global mass requires new evidence. A privately
        retained residual for new IDs requires the complete requested layer
        boundary, an owned copy after the fence, a qualified output head and
        matching input, weights, adapter, positions and numerical revision.
        The caller receives only the authorized results. */
    }
    calc def CanSkipFinalTail {
        in wantsLogits : Boolean; in savesResidual : Boolean; return : Boolean;
        not wantsLogits and not savesResidual
    }
    calc def CanUseResidual {
        in completeAtFence : Boolean; in owned : Boolean; in sameProducer : Boolean;
        in qualifiedHead : Boolean; in liveGrant : Boolean; return : Boolean;
        completeAtFence and owned and sameProducer and qualifiedHead and liveGrant
    }
    calc def RetentionFits {
        doc /* Depth 0 permits direct reads, depth 1 permits head replay and
        depth 2 permits running the transformer again. Byte budgets cover the
        persistent private value for one position between questions. */
        in needsAnyId : Boolean; in coversAnyId : Boolean; in payload : Integer;
        in budget : Integer; in depth : Integer; in maxDepth : Integer; return : Boolean;
        (not needsAnyId or coversAnyId) and payload >= 0 and payload <= budget and
            depth >= 0 and depth <= maxDepth
    }
    calc def ConditionalCoordinates {
        in ids : Integer; in components : Integer; return : Integer;
        ids - components
    }
    requirement def GlobalLabelReport :> KontinuumInvariant {
        doc /* Each response is a named token's log probability against the
        original full vocabulary. A retained row, or a qualified head and
        owned residual, can supply the numerator. A cached log partition must
        match the same input position, weights, head revision, vocabulary,
        score transforms, temperature and reduction arithmetic. Lazy capture
        withholds global scores until normalization completes. */
    }
    calc def MayReadGlobal {
        in qualifiedScore : Boolean; in completePartition : Boolean;
        in sameRowAndMath : Boolean; in liveGrant : Boolean; return : Boolean;
        qualifiedScore and completePartition and sameRowAndMath and liveGrant
    }
    requirement def SingleEditGlobalReport :> KontinuumInvariant {
        doc /* Each policy acts independently on the same finite score row
        at temperature one. Change one raw score by a qualified bias or ban
        its ID. Store the original partition, one deterministic leader ID and
        a separately evaluated partition over all other IDs. Restore the
        changed and requested scores. A leader edit uses the saved tail. A
        different edit removes at most half the original mass. A self-ban
        returns negative infinity. Qualify numerical error against a new
        dense normalization under the same edit before admitting a backend. */
    }
    calc def MayReadSingleEdit {
        in mayReadOriginal : Boolean; in vocab : Integer; in edits : Integer;
        in tailBoundToLeader : Boolean; in qualifiedEditMath : Boolean; return : Boolean;
        mayReadOriginal and vocab >= 2 and edits == 1 and tailBoundToLeader and qualifiedEditMath
    }
    requirement def FirstLayoutRead :> KontinuumInvariant {
        doc /* A previously unbound query names ordered original token IDs.
        Index the original head, borrow a bounded interval and scatter, or
        copy selected weight rows into private storage. Bind the actual
        ordered mapping, head family, revision and arithmetic. Preserve
        duplicate outputs. Scratch for unnamed interval cells requires an
        appropriate scope. An invalid replacement invalidates the old binding.
        Prices compare qualified plans for one batch shape and lifetime. */
    }
    calc def MayBorrowInterval {
        in idsValid : Boolean; in span : Integer; in capacity : Integer;
        in sameHeadAndScope : Boolean; in privateHolesAllowed : Boolean; return : Boolean;
        idsValid and span > 0 and span <= capacity and sameHeadAndScope and privateHolesAllowed
    }
    calc def PackPays {
        in extraSetup : Integer; in perUseSaving : Integer; in uses : Integer;
        in sameShapeAndPrices : Boolean; return : Boolean;
        sameShapeAndPrices and extraSetup >= 0 and perUseSaving > 0 and uses > 0 and
            extraSetup <= uses*perUseSaving
    }
    requirement def IncrementalOutputLayout :> KontinuumInvariant {
        doc /* A serialized worker binds original token IDs to physical slots.
        Each submitted read owns its output order until it retires. A pure
        mapping edit can advance a generation during that read. Editing the
        existing payload requires retirement. Validate the complete edit
        against the owner, current generation, old IDs, unique slots and
        bounds before the first write. Publish only under a live report grant.
        Price a receipt supplied by a producer separately from discovering
        slot changes from a complete ordered list. */
    }
    calc def MayApplyLayoutEdit {
        in liveGrant : Boolean; in currentOwnerAndVersion : Boolean;
        in validEditsAndMap : Boolean; in editCount : Integer;
        in width : Integer; in retired : Boolean; return : Boolean;
        liveGrant and currentOwnerAndVersion and validEditsAndMap and
            width > 0 and editCount >= 0 and editCount <= width and
            (editCount == 0 or retired)
    }
    calc def WindowColumnBound {
        doc /* All observed generations descend through the same edit history.
        A private union covers every requested ID using at most the seed
        width plus all intervening writes. Inputs count rows and writes. */
        in seedWidth : Integer; in totalWrites : Integer; return : Integer;
        seedWidth + totalWrites
    }
    requirement def TeacherPositionReport :> KontinuumInvariant {
        doc /* A score-only request supplies tokenized input and an ordered
        list of candidate IDs at each target position. Position zero has no
        predecessor. An empty entry returns no scores. Preserve duplicates
        and bind the output to the document, media, producer and report
        incarnation. A named global probability uses the partition from
        the same causal row and numerical contract. A two-label relative
        score needs only the difference of its two logits. Complete or
        withhold the requested report without appending a generated token. */
    }
    calc def MayReturnTeacherRow {
        in target : Integer; in inputLength : Integer; in producer : Integer;
        in candidates : Integer; in boundAndOrdered : Boolean;
        in wantsGlobal : Boolean; in hasRowPartition : Boolean;
        in generatedTokens : Integer; return : Boolean;
        target >= 0 and target < inputLength and candidates >= 0 and
            boundAndOrdered and generatedTokens == 0 and
            (candidates == 0 or (target > 0 and producer == target-1 and
             (not wantsGlobal or hasRowPartition)))
    }
    requirement def StableJointChoice :> KontinuumInvariant {
        doc /* Only the winning input index is observable. Bind a common
        producer, the actual scored token paths including termination policy,
        a nonincreasing extension score and caller-order ties. An earlier
        retained prefix covers a later candidate. A sole survivor decides
        the index before allocating a sequence. Recheck the grant on return. */
    }
    calc def MayOmitChoice {
        in winnerOnly : Boolean; in sameProducer : Boolean; in jointScore : Boolean;
        in qualifiedMath : Boolean; in scoredPrefix : Boolean; in earlier : Boolean;
        return : Boolean;
        winnerOnly and sameProducer and jointScore and qualifiedMath and scoredPrefix and earlier
    }
    requirement def BoundedImagePageRank :> KontinuumInvariant {
        doc /* In a fixed-point late-interaction scorer, each box contains
        every patch coordinate of the bound page revision. Sum per-query-token
        box ceilings to bound the page score. Skip a page only against an
        exact kth incumbent with the requested tie order and a live report
        scope. Bind encoder, preprocessing, scales, accumulator and mask.
        A changed box or an unqualified floating bound requires exact scoring. */
    }
    requirement def ExactPageAndPatchRefinement :> KontinuumInvariant {
        doc /* A producer binds the corpus, page generation, query embedding,
        active rows and arithmetic contract. A full inventory of upper and
        lower page bounds supplies a kth lower bound. Keep equality until
        the final page-ID tie break. Within surviving pages rescore every
        possible patch maximum on original coordinates. Sum the exact row
        maxima and return exact scores and ordered original page IDs. */
    }
    calc def DropPage {
        in boundRevision : Integer; in requestRevision : Integer;
        in completePages : Boolean; in upper : Integer; in kthLower : Integer;
        return : Boolean;
        boundRevision == requestRevision and completePages and upper < kthLower
    }
    calc def KeepPatch {
        in approx : Integer; in bestApprox : Integer; in radius : Integer;
        return : Boolean;
        radius >= 0 and approx >= bestApprox - 2 * radius
    }
    requirement def SharedImagePageScan :> KontinuumInvariant {
        doc /* Each ready request supplies its own ordered token interval, page
        IDs and report grant. Share a numerical projection only within one
        permitted scope, snapshot and arithmetic. A list upper bound below
        the larger of the token witness and residual obligation omits that
        list on winning pages. Revalidate the live lane before publication.
        Price first and last completion independently. */
    }
    requirement def RevisedImagePageAnswer :> KontinuumInvariant {
        doc /* Retain an exact ordered prefix for the parent corpus and the
        same query, arithmetic, scope and public ID order. A writer supplies
        the complete delta to the requested child. Remove old changed IDs,
        score new versions or prove they lose, and merge. Recheck reserve
        capacity before every revision and recheck the grant on delivery. */
    }
    calc def CanRepairPageRank {
        in boundQueryAndScope : Boolean; in boundEdit : Boolean; in complete : Boolean;
        in retained : Integer; in k : Integer; in changed : Integer; return : Boolean;
        boundQueryAndScope and boundEdit and complete and k > 0 and changed >= 0 and retained >= k + changed
    }
    calc def MeetsOldFloor {
        in readyK : Boolean; in boundDelta : Boolean; in score : Integer;
        in oldTail : Integer; in publicId : Integer; in oldId : Integer; return : Boolean;
        readyK and boundDelta and (score > oldTail or (score == oldTail and publicId <= oldId))
    }
    calc def DropPosting {
        in current : Boolean; in complete : Boolean; in upper : Integer;
        in witness : Integer; in kth : Integer; in otherCeilings : Integer;
        return : Boolean;
        current and complete and (upper < witness or upper < kth - otherCeilings)
    }
    calc def AdmitPageLane {
        in sameScope : Boolean; in sameRevision : Boolean; in qualifiedMath : Boolean;
        in ready : Boolean; in ownSlice : Boolean; in liveGrant : Boolean;
        return : Boolean;
        sameScope and sameRevision and qualifiedMath and ready and ownSlice and liveGrant
    }
    requirement def ScopedVisualReport :> KontinuumInvariant {
        doc /* An immutable encoder input is specific to an observation and its
        complete receptive field. A whole-page token after global attention
        requires the whole input or a separately proved sufficient statistic.
        Independent crops have their own geometry and numeric contract.
        Validate the current edition, reader and grant when delivering. Admit one
        numeric demand per shared key only after a sealed miss with a live reader. */
    }
    calc def MayPublishVisual {
        in completeView : Boolean; in sameGeometry : Boolean; in sameWeights : Boolean;
        in sameMath : Boolean; in currentScope : Boolean; in liveRead : Boolean;
        return : Boolean;
        completeView and sameGeometry and sameWeights and sameMath and currentScope and liveRead
    }
    calc def NeedsVisualEncoder {
        doc /* Snapshot status is -1 for unresolved, 0 for missing, 1 for ready. */
        in liveDemand : Boolean; in status : Integer; return : Boolean;
        liveDemand and status == 0
    }
    calc def AuditVisualRead {
        return : Boolean;
        NeedsVisualEncoder(true,0) and not NeedsVisualEncoder(false,0) and
        not NeedsVisualEncoder(true,-1) and not NeedsVisualEncoder(true,1) and
        MayPublishVisual(true,true,true,true,true,true) and
        not MayPublishVisual(false,true,true,true,true,true) and
        not MayPublishVisual(true,false,true,true,true,true) and
        not MayPublishVisual(true,true,false,true,true,true) and
        not MayPublishVisual(true,true,true,false,true,true) and
        not MayPublishVisual(true,true,true,true,false,true) and
        not MayPublishVisual(true,true,true,true,true,false)
    }
    requirement def RankedHistoryRead :> KontinuumInvariant {
        doc /* At a sealed demand cut publish the writer's last value for each
        public key. Reuse a ranking only within its current scope and arithmetic
        when every demanded column agrees and either the kth score is positive
        or the eligible ID set agrees. Qualify the reader incarnation again on
        delivery. For patch edits preserve multiplicities of clipped maxima. */
    }
    calc def MayPublishRankHistory {
        in sameScope : Boolean; in sameMath : Boolean; in closedCut : Boolean;
        in columns : Boolean; in floor : Integer; in sameMembers : Boolean;
        in liveGrant : Boolean; return : Boolean;
        sameScope and sameMath and closedCut and columns and floor >= 0 and
            (floor > 0 or sameMembers) and liveGrant
    }
    calc def MayStartRankTimer {
        in sameGeneration : Boolean; in dirty : Boolean; in timerReady : Boolean;
        in foregroundWaiting : Boolean; return : Boolean;
        sameGeneration and dirty and timerReady and not foregroundWaiting
    }
    calc def AuditRankHistory {
        return : Boolean;
        MayStartRankTimer(true,true,true,false) and not MayStartRankTimer(false,true,true,false) and
        not MayStartRankTimer(true,false,true,false) and not MayStartRankTimer(true,true,false,false) and
        not MayStartRankTimer(true,true,true,true) and
        MayPublishRankHistory(true,true,true,true,1,false,true) and
        MayPublishRankHistory(true,true,true,true,0,true,true) and
        not MayPublishRankHistory(true,true,true,true,0,false,true) and
        not MayPublishRankHistory(false,true,true,true,1,true,true) and
        not MayPublishRankHistory(true,false,true,true,1,true,true) and
        not MayPublishRankHistory(true,true,false,true,1,true,true) and
        not MayPublishRankHistory(true,true,true,false,1,true,true) and
        not MayPublishRankHistory(true,true,true,true,1,true,false)
    }
    calc def AuditPageRanking {
        return : Boolean;
        AuditVisualRead() and AuditRankHistory() and
        MeetsOldFloor(true,true,8,8,1,2) and not MeetsOldFloor(true,true,8,8,3,2) and
        not MeetsOldFloor(false,true,9,8,1,2) and not MeetsOldFloor(true,false,9,8,1,2) and
        CanRepairPageRank(true,true,true,6,5,1) and not CanRepairPageRank(true,true,true,5,5,1) and
        not CanRepairPageRank(false,true,true,6,5,1) and not CanRepairPageRank(true,false,true,6,5,1) and
        not CanRepairPageRank(true,true,false,6,5,1) and not CanRepairPageRank(true,true,true,6,5,-1) and
        DropPosting(true,true,3,2,10,6) and DropPosting(true,true,3,4,10,9) and
        not DropPosting(true,true,4,2,10,6) and not DropPosting(false,true,3,2,10,6) and
        not DropPosting(true,false,3,2,10,6) and
        AdmitPageLane(true,true,true,true,true,true) and not AdmitPageLane(false,true,true,true,true,true) and
        not AdmitPageLane(true,false,true,true,true,true) and not AdmitPageLane(true,true,false,true,true,true) and
        not AdmitPageLane(true,true,true,false,true,true) and not AdmitPageLane(true,true,true,true,false,true) and
        not AdmitPageLane(true,true,true,true,true,false) and
        DropPage(3,3,true,7,8) and not DropPage(3,3,true,8,8) and
        not DropPage(3,4,true,7,8) and not DropPage(3,3,false,7,8) and
        KeepPatch(3,7,2) and KeepPatch(4,7,2) and not KeepPatch(2,7,2) and
        not KeepPatch(7,7,-1)
    }
    calc def LosesAtFrontier {
        doc /* Costs increase with extension. Use one as the denominator for
        a sum, or the final scored token count for a mean. Both scores must
        refer to the same qualified comparison and a completed incumbent. */
        in incumbentCost : Integer; in prefixCost : Integer;
        in incumbentLength : Integer; in finalLength : Integer;
        in earlierIncumbent : Boolean; return : Boolean;
        incumbentCost >= 0 and prefixCost >= 0 and incumbentLength > 0 and finalLength > 0 and
            (incumbentCost * finalLength < prefixCost * incumbentLength or
            (incumbentCost * finalLength == prefixCost * incumbentLength and earlierIncumbent))
    }
    calc def Audit {
        return : Boolean;
        AuditPageRanking() and
        LosesAtFrontier(3,4,1,1,true) and not LosesAtFrontier(3,4,1,2,true) and
        LosesAtFrontier(3,3,1,1,true) and not LosesAtFrontier(3,3,1,1,false) and
        not LosesAtFrontier(3,4,1,0,true) and not LosesAtFrontier(3,4,0,1,true) and
        MayOmitChoice(true,true,true,true,true,true) and
        not MayOmitChoice(false,true,true,true,true,true) and not MayOmitChoice(true,false,true,true,true,true) and
        not MayOmitChoice(true,true,false,true,true,true) and not MayOmitChoice(true,true,true,false,true,true) and
        not MayOmitChoice(true,true,true,true,false,true) and not MayOmitChoice(true,true,true,true,true,false) and
        MayReturnTeacherRow(0,9,-1,0,true,true,false,0) and MayReturnTeacherRow(3,9,2,3,true,true,true,0) and
        MayReturnTeacherRow(3,9,2,2,true,false,false,0) and not MayReturnTeacherRow(0,9,-1,1,true,true,true,0) and
        not MayReturnTeacherRow(3,9,3,3,true,true,true,0) and not MayReturnTeacherRow(3,9,2,3,true,true,false,0) and
        not MayReturnTeacherRow(3,9,2,3,false,true,true,0) and not MayReturnTeacherRow(3,9,2,3,true,true,true,1) and
        not MayReturnTeacherRow(9,9,8,0,true,false,false,0) and not MayReturnTeacherRow(3,9,2,-1,true,false,false,0) and
        WindowColumnBound(64,0)==64 and WindowColumnBound(64,7)==71 and
        WindowColumnBound(64,56)==120 and WindowColumnBound(64,448)==512 and
        MayApplyLayoutEdit(true,true,true,0,64,false) and MayApplyLayoutEdit(true,true,true,64,64,true) and
        not MayApplyLayoutEdit(true,true,true,1,64,false) and not MayApplyLayoutEdit(false,true,true,0,64,true) and
        not MayApplyLayoutEdit(true,false,true,0,64,true) and not MayApplyLayoutEdit(true,true,false,1,64,true) and
        not MayApplyLayoutEdit(true,true,true,-1,64,true) and not MayApplyLayoutEdit(true,true,true,65,64,true) and
        not MayApplyLayoutEdit(true,true,true,0,0,true) and
        MayBorrowInterval(true,127,128,true,true) and not MayBorrowInterval(true,129,128,true,true) and
        not MayBorrowInterval(false,8,128,true,true) and not MayBorrowInterval(true,8,128,false,true) and
        not MayBorrowInterval(true,8,128,true,false) and PackPays(12,3,4,true) and
        not PackPays(12,3,3,true) and not PackPays(12,0,8,true) and not PackPays(12,3,4,false) and
        MayDeliverPosition(true,true,true,true,true) and not MayDeliverPosition(false,true,true,true,true) and
        not MayDeliverPosition(true,false,true,true,true) and not MayDeliverPosition(true,true,false,true,true) and
        not MayDeliverPosition(true,true,true,false,true) and not MayDeliverPosition(true,true,true,true,false) and
        ReadyProjection(0,8,true)==0 and ReadyProjection(3,8,true)==1 and
        ReadyProjection(8,8,true)==2 and ReadyProjection(8,8,false)==1 and
        MayReadSingleEdit(true,2,1,true,true) and not MayReadSingleEdit(true,1,1,true,true) and
        not MayReadSingleEdit(true,2,2,true,true) and not MayReadSingleEdit(true,2,1,false,true) and
        not MayReadSingleEdit(false,2,1,true,true) and not MayReadSingleEdit(true,2,1,true,false) and
        MayReadGlobal(true,true,true,true) and not MayReadGlobal(true,false,true,true) and
        not MayReadGlobal(true,true,false,true) and not MayReadGlobal(false,true,true,true) and
        not MayReadGlobal(true,true,true,false) and
        CanSkipFinalTail(false,false) and not CanSkipFinalTail(false,true) and
        not CanSkipFinalTail(true,false) and not CanSkipFinalTail(true,true) and
        CanUseResidual(true,true,true,true,true) and not CanUseResidual(false,true,true,true,true) and
        not CanUseResidual(true,false,true,true,true) and not CanUseResidual(true,true,false,true,true) and
        not CanUseResidual(true,true,true,false,true) and not CanUseResidual(true,true,true,true,false) and
        RetentionFits(true,true,3584,4096,1,1) and not RetentionFits(true,true,3584,3583,1,1) and
        not RetentionFits(true,false,36,4096,0,1) and not RetentionFits(true,true,607744,4096,0,1) and
        RetentionFits(false,false,36,36,0,0) and not RetentionFits(true,true,0,4096,2,1) and
        ConditionalCoordinates(7,2)==5 and ConditionalCoordinates(7,1)==6 and
        Admits(true,2,1,true,true,true) and not Admits(true,2,2,true,true,true) and
        not Admits(true,2,1,false,true,true) and not Admits(true,2,1,true,false,true) and
        not Admits(true,2,1,true,true,false) and not Admits(false,2,1,true,true,true) and
        Winner(0,1,0,9,8,0)==1 and Winner(0,1,2,9,8,12)==2 and Winner(0,1,2,9,8,7)==0 and
        WinsAtBias(0,-99) and WinsAtBias(199,100) and not WinsAtBias(200,100) and
        not WinsAtBias(107,7) and WinsAtBias(107,8) and
        not CanAnswerProbe(true,true,true,true,-100,0) and not CanAnswerProbe(true,false,true,true,0,5) and
        not CanAnswerProbe(true,true,false,true,0,5) and not CanAnswerProbe(true,true,true,false,0,5) and
        MayPlanReport(true,false,true) and not MayPlanReport(true,true,true) and
        not MayPlanReport(false,false,true) and not MayPlanReport(true,false,false) and
        ThresholdCertificate(0,200,true,true,false) and ThresholdCertificate(200,200,true,false,true) and
        not ThresholdCertificate(50,200,true,true,false) and not ThresholdCertificate(50,200,false,true,true) and
        ReachesTen(100,910,1) and not ReachesTen(100,909,1) and not ReachesTen(0,0,0)
    }
    dependency derives from kontinuumEngine::compilerPlane::ascentScheduler to ExactPolicyPanel;
    dependency verifiesGlobal from kontinuumEngine::verificationPlane::conditionalLabelProof to GlobalLabelReport;
    requirement def CrossPositionGlobalReport :> KontinuumInvariant {
        doc /* Group positions within one trusted scratch scope and qualified
        output-head family. Bind the owned residual and log partition per
        position. Scatter only requested IDs in their declared order. Check
        the current grant and incarnation at publication. A prebound rectangle
        may run when every lane is ready. A partial cohort can submit its
        ready lanes independently in the same command. */
    }
    calc def MayDeliverPosition {
        in sameScopeAndFamily : Boolean; in laneAndColumns : Boolean;
        in ownPartition : Boolean; in liveEpoch : Boolean; in qualifiedMath : Boolean;
        return : Boolean;
        sameScopeAndFamily and laneAndColumns and ownPartition and liveEpoch and qualifiedMath
    }
    calc def ReadyProjection {
        in ready : Integer; in width : Integer; in qualifiedRectangle : Boolean; return : Integer;
        if ready <= 0 or ready > width ? 0 else
            (if ready == width and qualifiedRectangle ? 2 else 1)
    }
    dependency verifiesVisualRead from kontinuumEngine::verificationPlane::visionEditionsProof to ScopedVisualReport;
    dependency verifiesRankHistory from kontinuumEngine::verificationPlane::rankHistoryProof to RankedHistoryRead;
    dependency verifiesRevisionReserve from kontinuumEngine::verificationPlane::pageMaxSimProof to RevisedImagePageAnswer;
    dependency verifiesSharedPageScan from kontinuumEngine::verificationPlane::pageMaxSimProof to SharedImagePageScan;
    dependency verifiesPageRefinement from kontinuumEngine::verificationPlane::pageMaxSimProof to ExactPageAndPatchRefinement;
    dependency verifiesPageBound from kontinuumEngine::verificationPlane::choicePrefixProof to BoundedImagePageRank;
    dependency verifiesChoice from kontinuumEngine::verificationPlane::choicePrefixProof to StableJointChoice;
    dependency verifiesTeacherRow from kontinuumEngine::verificationPlane::conditionalLabelProof to TeacherPositionReport;
    dependency verifiesLayoutEdits from kontinuumEngine::verificationPlane::conditionalLabelProof to IncrementalOutputLayout;
    dependency verifiesFirstLayout from kontinuumEngine::verificationPlane::conditionalLabelProof to FirstLayoutRead;
    dependency verifiesPositions from kontinuumEngine::verificationPlane::conditionalLabelProof to CrossPositionGlobalReport;
    dependency verifiesEditMass from kontinuumEngine::verificationPlane::conditionalLabelProof to SingleEditGlobalReport;
    dependency verifiesConditional from kontinuumEngine::verificationPlane::conditionalLabelProof to ConditionalLabelReport;
    dependency verifiesObservation from kontinuumEngine::verificationPlane::policyPanelProof to ScopedThresholdReport;
    dependency verifies from kontinuumEngine::verificationPlane::policyPanelProof to ExactPolicyPanel;
}
