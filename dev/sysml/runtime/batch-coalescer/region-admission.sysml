// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RegionAdmission {
    private import ScalarValues::*;
    private import BranchIdentity::*;
    private import InferenceRegion::*;
    private import ProgramBranchOwner::ProgramWait;
    private import ProgramBranchOwner::SameProgramWait;
    private import ProgramBranchOwner::BoundedDrawForEveryStream;
    private import ClauseReads::MaskDependencies;
    private import ClauseReads::SameMaskDependencies;
    private import ParkedPrefix::DeviceTableBinding;

    calc def SyntaxRowSaving {
        in privateWork : Integer; in rowBindWork : Integer; return : Integer;
        if privateWork > rowBindWork ? privateWork-rowBindWork else 0
    }
    calc def BuildSharedSyntax {
        doc /* Both quotes concern qualified routes. Include lookup, construction, scope and fan-out in the corresponding prices. Select only rows with strictly positive saving. A tie keeps the private route. */
        in totalSaving : Integer; in setupWork : Integer; in protectedService : Boolean; return : Boolean;
        protectedService and setupWork >= 0 and totalSaving > setupWork
    }
    calc def MayWaitForSyntax {
        doc /* Inclusive uniform control turns. privateBound runs from dispatch through the protected row's local flush and includes earlier FIFO work and actor turns. Reserve those resources before admitting shared work. */
        in now : Integer; in due : Integer; in privateBound : Integer; in calendarHeld : Boolean;
        in workersHeld : Boolean; return : Boolean;
        workersHeld and calendarHeld and now >= 0 and privateBound >= 0 and now+7+privateBound <= due
    }
    calc def SyntaxBindFits {
        in now : Integer; in due : Integer; in bindThroughFlush : Integer; return : Boolean;
        now >= 0 and bindThroughFlush >= 0 and now+bindThroughFlush <= due
    }
    enum def WorkRoute { enum park; enum handleEffect; enum waitCapacity; enum scalarTarget; enum nativeRow; }
    private calc def MatchPushOrdinals {
        in offers : ProgramWait[0..*] ordered nonunique; in reports : Integer[0..*] ordered nonunique;
        in physical : ProgramWait[0..*] ordered nonunique; in i : Integer; in filled : Integer;
        return : Boolean;
        if i > reports->SequenceFunctions::size() ? filled == physical->SequenceFunctions::size()
        else if reports#(i) == -1 ? MatchPushOrdinals(offers,reports,physical,i+1,filled)
        else if reports#(i) != filled or filled >= physical->SequenceFunctions::size() ? false
        else SameProgramWait(offers#(i),physical#(filled+1)) and MatchPushOrdinals(offers,reports,physical,i+1,filled+1)
    }
    calc def ValidDecodePreparation {
        doc /* For an ordinary one-step decode the coalescer starts from an empty native batch. A refused push leaves the row count unchanged. The submitted directory then goes through normal entry, state, credit and budget admission at its actual width. */
        in offers : ProgramWait[0..*] ordered nonunique; in reports : Integer[0..*] ordered nonunique;
        in physical : ProgramWait[0..*] ordered nonunique; in nativeRows : Integer;
        return : Boolean;
        if nativeRows < 1 or nativeRows != physical->SequenceFunctions::size() or
            offers->SequenceFunctions::size() != reports->SequenceFunctions::size() ? false
        else MatchPushOrdinals(offers,reports,physical,1,0)
    }
    calc def WaveFitsDeadline {
        doc /* Absolute times from one clock. Bound through the sealed cut, including the coalescer turn and FIFO retirement; a blocked socket has a separate progress condition. Applies to a protected route with available credits. */
        in wake : Integer; in actorLag : Integer; in slotFree : Integer; in deviceFree : Integer;
        in olderRetired : Integer; in pack : Integer; in deviceCost : Integer; in adopt : Integer; in deadline : Integer;
        return : Boolean;
        wake >= 0 and actorLag >= 0 and slotFree >= 0 and deviceFree >= 0 and olderRetired >= 0 and
          pack >= 0 and deviceCost >= 0 and adopt >= 0 and
          wake+actorLag+pack+deviceCost+adopt <= deadline and slotFree+actorLag+pack+deviceCost+adopt <= deadline and
          deviceFree+deviceCost+adopt <= deadline and olderRetired+adopt <= deadline
    }
    calc def FitsBehindOneMetalCommand {
        doc /* The second slot, destination and B's host turns are reserved. The older command precedes B on the shared device queue. Host FIFO retirement is local to its context instance. olderHostBound may be unknown for a foreign context. */
        in reserve : Integer; in wake : Integer; in actorLag : Integer; in olderGpu : Integer;
        in olderInstance : Integer; in ownerInstance : Integer; in olderHostBound : Integer;
        in pack : Integer; in gpu : Integer; in adopt : Integer; in deadline : Integer;
        return : Boolean;
        reserve >= 0 and olderGpu >= 0 and ownerInstance > 0 and olderInstance > 0 and
            (olderInstance != ownerInstance or olderHostBound >= reserve+olderGpu) and
            WaveFitsDeadline(wake,actorLag,reserve,reserve+olderGpu,
                if olderInstance == ownerInstance ? olderHostBound else reserve,pack,gpu,adopt,deadline)
    }
    item def HeadServiceReservation {
        doc /* Bounds for this protected actor turn. Device time belongs to the entire wave running the selected entry at the proposed shape. */
        attribute wake : Integer; attribute actorLag : Integer; attribute slotFree : Integer;
        attribute deviceFree : Integer; attribute olderRetired : Integer; attribute adopt : Integer; attribute deadline : Integer;
    }
    calc def MeetsHeadReservation {
        in item reservation : HeadServiceReservation; in packBound : Integer; in deviceBound : Integer;
        return : Boolean;
        WaveFitsDeadline(reservation.wake,reservation.actorLag,reservation.slotFree,reservation.deviceFree,
            reservation.olderRetired,packBound,deviceBound,reservation.adopt,reservation.deadline)
    }
    calc def MayMixForkWithPeer {
        doc /* For a common run followed by two leaf inputs, count each projected node once. Evaluate after protecting B's mask, result and stream credit. The pack and device prices include outstanding page preparation and scatter destinations. The existing peer calendar accounts for earlier GPU work and actor retirement. */
        in item peer : HeadServiceReservation; in item scatterPlan : CausalChunkLowering::ForkScatterEntry;
        in start : Integer; in common : Integer; in pageTokens : Integer;
        in treeRows : Integer; in peerRows : Integer; in capacity : Integer;
        in sameRoot : Boolean; in qualifiedRows : Boolean; in bothGranted : Boolean;
        in pack : Integer; in wholeDevice : Integer; return : Boolean;
        attribute copies : Integer = CausalChunkLowering::ExtraForkStores(start,common,pageTokens);
        treeRows == common+2 and peerRows > 0 and CausalChunkLowering::CoversForkScatter(scatterPlan,copies) and
            SharedAttentionRules::MayVerifyPrefixTree(treeRows,capacity-peerRows,sameRoot,qualifiedRows,
                scatterPlan.recoverableCuts,bothGranted) and MeetsHeadReservation(peer,pack,wholeDevice)
    }
    calc def PricedProducerFits {
        in item window : HeadServiceReservation; in item headBinary : FusedRegionBackend::HeadExecutable;
        in item graph : ExecutionLineage::ProducerGraph; in item book : FusedRegionBackend::ProducerPrices;
        in left : Integer[0..*] ordered nonunique; in right : Integer[0..*] ordered nonunique; in selected : Integer[0..*];
        return : Boolean;
        attribute host : Integer = FusedRegionBackend::ProducerCost(graph,book,left,right,selected,false,1,0);
        attribute gpu : Integer = FusedRegionBackend::ProducerCost(graph,book,left,right,selected,true,1,0);
        headBinary.producerCut->SequenceFunctions::size() == 1 and headBinary.producerCut == FusedRegionBackend::ProducerCut::graphInputs and
            InferenceRegion::SameLoadedModel(book.model,headBinary.model) and InferenceRegion::SameLoadedModel(graph.model,headBinary.model) and
            book.graphRev == graph.revision and book.binaryId == headBinary.binaryId and book.packedRows == headBinary.packedRows and
            (headBinary.packedRows == 1 or headBinary.packedRows == 2) and headBinary.packBound >= 0 and headBinary.deviceBound > 0 and host >= 0 and gpu >= 0 and
            MeetsHeadReservation(window,headBinary.packBound+host,headBinary.deviceBound+gpu)
    }
    calc def StagedCrewFitsBoard {
        doc /* Reserve the review worker until retirement or charge the row scope's bounded drain. A negative drain means its exit has no time bound. The existing adoption allowance covers callback, worker service and owner turns. */
        in item window : HeadServiceReservation; in charged : Integer; in width : Integer; in crewGranted : Boolean; in reservedCalendar : Boolean;
        in build : Integer; in visible : Integer; in gap : Integer; in drain : Integer; in pack : Integer; in gpu : Integer;
        in slotFree : Integer; in deviceFree : Integer; in olderRetired : Integer; in maskPublished : Boolean;
        return : Boolean;
        attribute minRetireAge : Integer = 3; // completed mask scan, fence observation and FIFO retirement
        attribute credit : Integer = if charged+width < 7 ? 0 else if drain < 0 ? -1 else if drain <= minRetireAge ? 0 else drain-minRetireAge;
        reservedCalendar and crewGranted and charged >= 0 and width > 0 and charged+width <= 7 and build >= 0 and visible >= 0 and
            gap > 0 and window.actorLag == 8*gap and window.wake >= 0 and window.adopt >= 0 and credit >= 0 and
            WaveFitsDeadline(if maskPublished ? window.wake else window.wake+build+visible+9*gap,window.actorLag,slotFree,deviceFree,
                olderRetired,pack,gpu,window.adopt+credit,window.deadline)
    }
    calc def StagedCrewFits {
        in item window : HeadServiceReservation; in charged : Integer; in width : Integer; in crewGranted : Boolean; in reservedCalendar : Boolean;
        in build : Integer; in visible : Integer; in gap : Integer; in drain : Integer; in pack : Integer; in gpu : Integer;
        return : Boolean;
        StagedCrewFitsBoard(window,charged,width,crewGranted,reservedCalendar,build,visible,gap,drain,pack,gpu,
            window.slotFree,window.deviceFree,window.olderRetired,false)
    }
    calc def CrewFitsAfterReplay {
        doc /* peer.wake is the common grant time. A has one submit-ready slot. The other slot's release is either bounded by peer.slotFree or unknown. peer.deviceFree and peer.olderRetired include earlier FIFO work. Reserve B's next submit position. */
        in item peer : HeadServiceReservation; in otherReleaseBounded : Boolean;
        in handoff : Integer; in replayGpu : Integer; in notice : Integer;
        in charged : Integer; in replayCrew : Integer; in peerCrew : Integer;
        in build : Integer; in visible : Integer; in gap : Integer; in drain : Integer;
        in pack : Integer; in gpu : Integer; in crewsGranted : Boolean; in calendarReserved : Boolean; in maskPublished : Boolean;
        return : Boolean;
        attribute submitted : Integer = peer.wake+handoff;
        attribute device : Integer = (if submitted >= peer.deviceFree ? submitted else peer.deviceFree)+replayGpu;
        attribute seen : Integer = device+notice+9*gap;
        attribute retired : Integer = (if seen >= peer.olderRetired ? seen else peer.olderRetired)+9*gap;
        attribute free : Integer = if otherReleaseBounded and peer.slotFree <= retired ? peer.slotFree else retired;
        attribute slot : Integer = if submitted >= free ? submitted else free;
        handoff >= 0 and replayGpu >= 0 and notice >= 0 and charged >= 0 and replayCrew >= 0 and
            peer.deviceFree >= 0 and peer.olderRetired >= 0 and (not otherReleaseBounded or peer.slotFree >= 0) and
            StagedCrewFitsBoard(peer,charged+replayCrew,peerCrew,crewsGranted,calendarReserved,build,visible,
                gap,drain,pack,gpu,slot,device,retired,maskPublished)
    }
    item def ReplayServiceWindow {
        item peer : HeadServiceReservation;
        attribute otherReleaseBounded : Boolean; attribute crewsGranted : Boolean; attribute calendarReserved : Boolean;
        attribute handoff : Integer; attribute replayGpu : Integer; attribute notice : Integer;
        attribute charged : Integer; attribute replayCrew : Integer; attribute peerCrew : Integer;
        attribute build : Integer; attribute visible : Integer; attribute gap : Integer; attribute drain : Integer;
    }
    calc def ReplayCatalogFits {
        doc /* Specification over all support counts. Lean's prefix scan checks the equivalent condition in policy order. The peer clock is absolute and each first match contributes its own pair of costs. */
        in entries : FusedRegionBackend::HeadExecutable[0..*] ordered nonunique;
        in item active : LoadedModelBinding; in expr : Integer; in policy : Integer; in width : Integer;
        in low : Integer; in high : Integer; in published : Boolean; in item w : ReplayServiceWindow; return : Boolean;
        if low < 1 or high < low or high > width ? false else
            (low..high)->ControlFunctions::forAll { in n : Integer;
                attribute i : Integer = RegionSelection::FirstSingletonEntry(entries,active,expr,policy,width,n,1);
                if i == 0 ? false else CrewFitsAfterReplay(w.peer,w.otherReleaseBounded,w.handoff,w.replayGpu,
                    w.notice,w.charged,w.replayCrew,w.peerCrew,w.build,w.visible,w.gap,w.drain,
                    entries#(i).packBound,entries#(i).deviceBound,w.crewsGranted,w.calendarReserved,published)
            }
    }
    calc def SpanFitsPeer {
        doc /* Inspect qualified lengths individually. The reserved peer can use a shorter mixed shape or its independently qualified single-row entry. Include remaining host preparation and the entire device command in the peer's bound. */
        in item peer : HeadServiceReservation; in pack : Integer; in gpu : Integer; in steps : Integer;
        in reservedPositions : Integer; in liveResults : Boolean; in isolatedWriteLease : Boolean;
        return : Boolean;
        steps > 0 and reservedPositions >= steps+1 and liveResults and isolatedWriteLease and MeetsHeadReservation(peer,pack,gpu)
    }
    calc def FitsSampledDeadline {
        doc /* Use facts available before issue for this binding and shape. A fixed certified total can qualify one word. A generator-specific certificate may instead bound the number of examined words. Each word charge includes a worker opportunity and its bounded work. The other adoption costs include shard lookup, review, transfer and sealing. */
        in item reservation : HeadServiceReservation; in pack : Integer; in gpu : Integer;
        in wordRange : Integer; in totalKnownAtIssue : Boolean; in fixedTotal : Integer;
        in certifiedWords : Integer; in wordTurnBound : Integer;
        return : Boolean;
        attribute words : Integer = if totalKnownAtIssue and BoundedDrawForEveryStream(wordRange,fixedTotal)
            ? 1 else certifiedWords;
        wordRange > 0 and (not totalKnownAtIssue or (fixedTotal > 0 and fixedTotal <= wordRange)) and
            words > 0 and wordTurnBound > 0 and reservation.adopt >= 0 and
            WaveFitsDeadline(reservation.wake,reservation.actorLag,reservation.slotFree,reservation.deviceFree,
                reservation.olderRetired,pack,gpu,reservation.adopt+words*wordTurnBound,reservation.deadline)
    }
    enum def MaskPlacement { enum defer; enum staged; enum direct; }
    item def MaskServiceCost {
        attribute build : Integer; attribute submitTail : Integer; attribute gpu : Integer; attribute adopt : Integer;
    }
    calc def FirstIndependentSlot {
        doc /* Absolute time through a held reservation for B. Minus one means that the slot has no independent release bound. */
        in a : Integer; in b : Integer; return : Integer;
        if a < 0 ? b else if b < 0 or a <= b ? a else b
    }
    calc def ChooseMaskPlacement {
        in ready : Integer; in slotA : Integer; in slotB : Integer; in deviceFree : Integer; in olderRetired : Integer;
        in controlLag : Integer; in deadline : Integer; in workersGranted : Boolean; in directQualified : Boolean;
        in item directCost : MaskServiceCost; in item stageCost : MaskServiceCost; return : MaskPlacement;
        attribute slot : Integer = FirstIndependentSlot(slotA,slotB);
        attribute startDirect : Integer = if ready >= slot ? ready else slot;
        if ready < 0 or slot < 0 or not workersGranted ? MaskPlacement::defer
        else if directQualified and directCost.build >= 0 and WaveFitsDeadline(startDirect+directCost.build,controlLag,slot,deviceFree,
            olderRetired,directCost.submitTail,directCost.gpu,directCost.adopt,deadline) ? MaskPlacement::direct
        else if stageCost.build >= 0 and WaveFitsDeadline(ready+stageCost.build,controlLag,slot,deviceFree,
            olderRetired,stageCost.submitTail,stageCost.gpu,stageCost.adopt,deadline) ? MaskPlacement::staged else MaskPlacement::defer
    }
    enum def HeadPacking { enum defer; enum together; enum priorityOnly; enum peerOnly; enum twoTickets; }
    calc def ChooseHeadPacking {
        doc /* Each pair check refers to the same two-row binary. Singleton checks use separate one-row catalog lookups. Priority is the ready row holding the service reservation. */
        in freeSlots : Integer; in commonA : Boolean; in commonB : Boolean;
        in prioritySingle : Boolean; in peerSingle : Boolean;
        return : HeadPacking;
        if freeSlots <= 0 ? HeadPacking::defer
        else if commonA and commonB ? HeadPacking::together
        else if prioritySingle and peerSingle and freeSlots >= 2 ? HeadPacking::twoTickets
        else if prioritySingle ? HeadPacking::priorityOnly
        else if peerSingle ? HeadPacking::peerOnly else HeadPacking::defer
    }
    calc def PromptOperandFits {
        doc /* Zero-based position in the accepted immutable vector. residentCount covers the already qualified prefix. A prefill command ends before the final prompt token. Only the first decode consumes that final token. */
        in tokenCount : Integer; in residentCount : Integer; in position : Integer; in firstDecode : Boolean;
        return : Boolean;
        residentCount >= 0 and residentCount < tokenCount and
            (if firstDecode ? residentCount == tokenCount-1 and position == residentCount
             else position >= residentCount and position < tokenCount-1)
    }
    item def StructuredRowKey :> ProgramWait {
        attribute executablePlan : Integer;
        attribute requiredHeadOrder : Integer;
        attribute selectorPolicyId : Integer;
        attribute rootVersion : Integer;
        attribute predecessorStep : Integer;
        item maskSource : MaskDependencies;
    }
    item def PeerHeadReservation {
        doc /* Frozen in the actor's grant. The ordered catalog records the qualification decision for this row. Hold executable handles for its reachable first matches through submit or revocation. */
        item row : StructuredRowKey; item model : LoadedModelBinding;
        ref catalog : FusedRegionBackend::HeadExecutable[0..*] ordered nonunique;
        attribute physicalRows : Integer; attribute low : Integer; attribute high : Integer;
    }
    calc def SameStructuredRow {
        in item submitted : StructuredRowKey; in item current : StructuredRowKey;
        return : Boolean;
        SameProgramWait(submitted,current) and submitted.executablePlan == current.executablePlan and
          submitted.requiredHeadOrder == current.requiredHeadOrder and
          submitted.selectorPolicyId == current.selectorPolicyId and
          submitted.rootVersion == current.rootVersion and submitted.predecessorStep == current.predecessorStep and
          SameMaskDependencies(submitted.maskSource,current.maskSource)
    }
    calc def AdmitStructuredDecode {
        doc /* Offers may be combined for one qualified plan or split across up to two tickets. Each included row has its own result cell and KV writer. A full unrelated stream is omitted. FIFO fence retirement can proceed independently of HTTP. */
        in outstanding : Integer; in familyQualified : Boolean; in prefixReady : Boolean;
        in currentMask : Boolean; in ownsChunk : Boolean; in privateResultAndState : Boolean;
        return : Boolean;
        outstanding >= 0 and outstanding < 2 and familyQualified and prefixReady and currentMask and
            ownsChunk and privateResultAndState
    }
    calc def ChooseWorkRoute {
        in runnable : Boolean;
        in modelPhase : ModelPhase;
        in knownBeforeBoundary : Integer;
        in grantedInputs : Integer;
        in supported : Boolean;
        return : WorkRoute;
        if not runnable ? WorkRoute::park
        else if knownBeforeBoundary == 0 ? WorkRoute::handleEffect
        else if grantedInputs <= 0 ? WorkRoute::waitCapacity
        else if not supported or NativeInputCount(modelPhase, knownBeforeBoundary, grantedInputs) == 0 ? WorkRoute::scalarTarget
        else WorkRoute::nativeRow
    }
    item def BranchWork :> ProgramWait {
        doc /* An actor offers one outstanding wait. The grant covers this row's exclusive output and device/KV capacity and its share of the batch input budget. Concurrent rows have disjoint writable extents. */
        item invocation : RegionInvocation;
        attribute runnable : Boolean;
        attribute grantedInputs : Integer;
        attribute supported : Boolean;
        attribute route : WorkRoute = ChooseWorkRoute(runnable, invocation.plan.modelPhase,
            invocation.knownBeforeBoundary, grantedInputs, supported);
        attribute nativeInputs : Integer = if route == WorkRoute::nativeRow ?
            NativeInputCount(invocation.plan.modelPhase, invocation.knownBeforeBoundary, grantedInputs) else 0;
    }
    calc def CompatibleRows {
        doc /* Each key is resolved for this execution device and resident weight instance. Distinct validated branch leases may address unrelated pages. */
        in leftRoute : WorkRoute;
        in rightRoute : WorkRoute;
        in leftKey : Integer;
        in rightKey : Integer;
        return : Boolean;
        leftRoute == WorkRoute::nativeRow and rightRoute == WorkRoute::nativeRow and leftKey == rightKey
    }
    calc def PairFitsTarget {
        in rowSlots : Integer;
        in inputBudget : Integer;
        in firstInputs : Integer;
        in secondInputs : Integer;
        in targetSupportsPairShape : Boolean;
        return : Boolean;
        rowSlots >= 2 and firstInputs > 0 and secondInputs > 0 and
            firstInputs + secondInputs <= inputBudget and targetSupportsPairShape
    }
    action def PackTwoRows {
        doc /* A two-row projection of continuous batching, after both owners delegate their reservations. Freeze this ordered row map before submit. */
        in item leftWork : BranchWork;
        in item rightWork : BranchWork;
        in rowSlots : Integer;
        in inputBudget : Integer;
        in targetSupportsPairShape : Boolean;
        out item firstRow : BranchWork = leftWork;
        out item secondRow : BranchWork = rightWork;
        assert constraint { CompatibleRows(leftWork.route, rightWork.route,
            leftWork.invocation.plan.executableId, rightWork.invocation.plan.executableId)
            and leftWork.invocation.plan.modelPhase == rightWork.invocation.plan.modelPhase
            and not SameBranchInstance(leftWork.branchId, leftWork.incarnation, rightWork.branchId, rightWork.incarnation)
            and PairFitsTarget(rowSlots, inputBudget, leftWork.nativeInputs, rightWork.nativeInputs, targetSupportsPairShape) }
    }
    item def CurrentDecodeInput {
        doc /* Values observed under the branch's current grant. Position equals the exclusive KV end on this dense, unpadded decode path. Sampling state is per branch. */
        item work : BranchWork;
        item tableRoot : DeviceTableBinding;
        attribute pendingToken : Integer;
        attribute kvEnd : Integer;
        attribute maskState : Integer[0..1];
        attribute rngState : Integer[0..1];
        assert constraint { kvEnd >= 0 and work.invocation.plan.modelPhase == ModelPhase::decode and
            SameBranchInstance(work.branchId,work.incarnation,tableRoot.owner.branchId,tableRoot.owner.incarnation) }
    }
    item def DecodePairBinding {
        doc /* Dense decode has one input and one output slice per row. Bind row-local mask and RNG state through the same ordered inputs. The substrate derives slot mappings and attention metadata for this geometry. */
        item rowZero : CurrentDecodeInput;
        item rowOne : CurrentDecodeInput;
        attribute tokens : Integer[2] ordered nonunique = (rowZero.pendingToken,rowOne.pendingToken);
        attribute positions : Integer[2] ordered nonunique = (rowZero.kvEnd,rowOne.kvEnd);
        attribute causalLengths : Integer[2] ordered nonunique = (rowZero.kvEnd + 1,rowOne.kvEnd + 1);
        attribute rootBindings : Integer[2] ordered nonunique = (rowZero.tableRoot.bindingId,rowOne.tableRoot.bindingId);
        item outputZeroFor : ProgramWait = rowZero.work;
        item outputOneFor : ProgramWait = rowOne.work;
    }
    action def FreezeDecodePair {
        doc /* Before submit freeze the current order on idle or separately versioned backing. */
        out item frozen : DecodePairBinding;
        action pack : PackTwoRows;
        bind pack.firstRow = frozen.rowZero.work;
        bind pack.secondRow = frozen.rowOne.work;
    }

    calc def CanGrantMergeSlice {
        doc /* One owner carrier and seven worker permits. The reservation covers B's next runnable stage; if B must start all three mask shards together, reserve three. */
        in used : Integer; in protectedPeer : Integer; in quantum : Integer; return : Boolean;
        used >= 0 and protectedPeer >= 1 and quantum > 0 and used+protectedPeer+1 <= 7
    }
    calc def MayOfferWinnerOverlay {
        doc /* Price the complete pre-return wave against B's calendar, plus the worst accepted cut against A's deadline. The caller owns all backing, bounded interfering transfers, and promised slice service. */
        in item peer : HeadServiceReservation; in rows : Integer; in capacity : Integer;
        in certified : Boolean; in prepared : Boolean; in pack : Integer; in device : Integer;
        in retiredBy : Integer; in mergeAndPublish : Integer; in mergeService : Boolean; in ownerDue : Integer;
        return : Boolean;
        rows > 0 and rows <= capacity and certified and prepared and pack >= 0 and device > 0 and retiredBy >= 0 and
          MeetsHeadReservation(peer,pack,device) and
          retiredBy >= peer.olderRetired and retiredBy >= peer.deviceFree+device and
          retiredBy >= peer.slotFree+peer.actorLag+pack+device and retiredBy >= peer.wake+peer.actorLag+pack+device and
          mergeAndPublish >= 0 and mergeService and retiredBy+mergeAndPublish <= ownerDue
    }
}
