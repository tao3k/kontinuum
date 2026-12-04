// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package GraphKvCachePolicy {
    private import ScalarValues::*;
    item def CacheEvidenceCut {
        doc /* Interned scope binds the receiver, model, tokenizer, numeric and position
           policies. The temporal cut binds the admitted lens, source generation,
           explicit parent closure and as-of boundary. */
        attribute scope : Integer; attribute ruleId : Integer;
        attribute revision : Integer; attribute temporalCut : Integer;
        attribute ownerEpoch : Integer;
    }
    calc def SameEvidenceCut {
        in item a : CacheEvidenceCut; in item b : CacheEvidenceCut; return : Boolean;
        a.scope == b.scope and a.ruleId == b.ruleId and a.revision == b.revision and
            a.temporalCut == b.temporalCut and a.ownerEpoch == b.ownerEpoch
    }
    requirement def RevisionRecoveryCut {
        doc /* Bind each demanded observation to the actual primitive operand closure.
           A donated value needs a complete numerical binding and a readable sealed
           incarnation. A resume also needs the correct addressed receipts, commit
           cursor, replay inputs and rights, with room for its temporary state.
           Acquire the new reference while the old holder still protects the page.
           Only the matching terminal ticket or a proven writer fence retires its hold.
           The outcome at a later tool return is unavailable at this cut. */
    }
    calc def MayAdoptRecoveryMaterial {
        in exactValue : Boolean; in currentGrant : Boolean; in sameGeneration : Boolean;
        in immutableReady : Boolean; in atomicAcquire : Boolean; return : Boolean;
        exactValue and currentGrant and sameGeneration and immutableReady and atomicAcquire
    }
    calc def MayDropRecoveryPages {
        doc /* For one proposed set and one complete surviving recipe. Held includes
           all other branch and device references. Resident counts the physical union. */
        in anyHeld : Boolean; in recipeSurvives : Boolean; in resident : Integer;
        in scratch : Integer; in capacity : Integer; return : Boolean;
        not anyHeld and recipeSurvives and resident >= 0 and scratch >= 0 and resident + scratch <= capacity
    }
    calc def KeepAtLastRead {
        doc /* Compare future work after the hook has fired. A conservative admission
           can substitute a supported lower bound on late reads for the cohort. */
        in reads : Integer; in pending : Integer; in rebuild : Integer; in qualifiedRead : Integer;
        in claimAndRent : Integer; return : Boolean;
        pending > 0 and reads >= 0 and reads <= pending and rebuild >= qualifiedRead
            and qualifiedRead >= 0 and claimAndRent >= 0 and
            reads * (rebuild - qualifiedRead) > pending * claimAndRent
    }
    requirement def ResidualDispatch {
        doc /* The immutable plan resolves IDs to original numerical bindings and
           addressed effects. Coverage certifies the promised observation within
           that plan at one atomic cut. Each settled ID belongs to the demand set
           exactly once. A summary identifies outstanding work only. Uncertain
           external effects return to the owner for reconciliation. Handoff
           installs the exact residual against the current authoritative epoch. */
    }
    calc def ResidualEvidenceRoute {
        doc /* 0 refresh authority without submitting, 1 decode and validate
           up to two IDs, 2 use an authoritative full difference. A failed
           short decode also requires the full difference and its budget. */
        in sameSeal : Boolean; in closedSubset : Boolean; in distinctIds : Boolean;
        in completeCut : Boolean; in remaining : Integer; return : Integer;
        if not sameSeal or not closedSubset or not distinctIds or not completeCut or remaining < 0 ? 0
        else if remaining <= 2 ? 1 else 2
    }
    calc def InstallResidual {
        in samePlan : Boolean; in ownerGrant : Boolean; in atomic : Boolean;
        in seedEpoch : Integer; in ownerEpoch : Integer; return : Boolean;
        samePlan and ownerGrant and atomic and seedEpoch >= 0 and seedEpoch == ownerEpoch
    }
    calc def ResidualOwnerCheaper {
        doc /* Supply a supported lower bound on irreparable gaps to use this
           as a prospective decision. The fixture prices are work units. */
        in subsequentCuts : Integer; in gaps : Integer; return : Boolean;
        subsequentCuts >= 0 and gaps >= 0 and gaps <= subsequentCuts
            and 10 + 2*subsequentCuts < 88*gaps
    }
    requirement def StructuralObserverDelta {
        doc /* Source and target are a protected pair. A task-local pure observer
           can consume an authorized, versioned contradiction. An addressed
           publication requires the original current capture and receipt.
           A changed-key notification index has a complete subscription cut.
           A missed owner or subscription update requires reconciliation. */
    }
    calc def MayPrepareCrossRepoRejection {
        in scopedMetadata : Boolean; in currentGrants : Boolean; in sameCommonDir : Boolean;
        in privatePureCheckpoint : Boolean; return : Boolean;
        scopedMetadata and currentGrants and sameCommonDir and privatePureCheckpoint
    }
    calc def UseChangedKeySubscriptions {
        in completeCut : Boolean; in sameScope : Boolean; in booleansOnly : Boolean;
        in guardsStable : Boolean; return : Boolean;
        completeCut and sameScope and booleansOnly and guardsStable
    }
    calc def BuySubscriberPostings {
        doc /* Costs cover the same horizon, visits, output and deadline. */
        in buildAndUpkeep : Integer; in visits : Integer; in packedCost : Integer;
        in nativeBest : Integer; return : Boolean;
        buildAndUpkeep >= 0 and visits >= 0 and buildAndUpkeep + visits < packedCost
            and buildAndUpkeep + visits < nativeBest
    }
    requirement def ConditionalResumePreparation {
        doc /* Bind a nonempty possible address family, observation, grant,
           source revision and arithmetic plan. Pure checkpoints may be
           prepared for every still possible numerical branch. The final
           addressed receipt, including cancellation, controls publication.
           Count one copy of each actually shared producer. Validate
           update lineage before admitting a shape for a newer cut. */
    }
    calc def MayUseUniformStage {
        in completeFamily : Boolean; in currentCut : Boolean; in pureBinding : Boolean;
        in members : Integer; in ones : Integer; return : Boolean;
        completeFamily and currentCut and pureBinding and members > 0 and
            (ones == 0 or ones == members)
    }
    calc def MayAwaitClass {
        doc /* Two disjoint tails behind a completed common prefix. Earlier
           advances are per-tail, after the fork and at legal checkpoints. */
        in requiredPerTail : Integer; in leftDone : Integer; in rightDone : Integer;
        in slotsLeft : Integer; return : Boolean;
        requiredPerTail >= 0 and leftDone >= 0 and leftDone <= requiredPerTail and
            rightDone >= 0 and rightDone <= requiredPerTail and slotsLeft >= 0 and
            2*requiredPerTail <= leftDone + rightDone + slotsLeft
    }
    calc def UniformInterval {
        doc /* Ordinals and complete qualified stage bindings belong to a
           single sealed cut. edge is the first change at or after lo;
           -1 denotes an authoritative end of the index. */
        in certified : Boolean; in lo : Integer; in hi : Integer;
        in edge : Integer; return : Boolean;
        certified and lo >= 0 and hi >= lo and (edge == -1 or edge >= hi)
    }
    calc def BuyConditionalIndex {
        doc /* Fixture tariff. Use guaranteed uniform waves, upper bounds on
           maintenance cost and a lower bound for an equally timely native check. */
        in waves : Integer; in uniformFloor : Integer; in edits : Integer;
        in nativeFee : Integer; return : Boolean;
        waves >= 0 and uniformFloor >= 0 and uniformFloor <= waves and edits >= 0 and nativeFee >= 0 and
            64 + 2*edits + waves < 18*uniformFloor and 64 + 2*edits + waves < nativeFee*waves
    }
    requirement def CodedContinuationDelivery {
        doc /* A candidate edge binds one receiver's surviving authorized
           side-page incarnation to a demand at a sealed plan cut. Hold
           those pages and destinations until the appropriate fences.
           Admit disclosure of every value derivable at each recipient.
           Charge every traversed edge and certify individual deadlines.
           Ordered numerical operands and addressed effect receipts remain
           with the original observer. A remote projection requires a pure
           binding to every observation still possible after its reply. */
    }
    calc def AdmitCodedDelivery {
        doc /* A whole-group certificate includes current immutable side
           reads, staging space, per-leg deadlines and grants on derivable
           values. Compare complete costs with the cheapest feasible route. */
        in pinnedBasis : Boolean; in readableClosure : Boolean;
        in feasibleSchedule : Boolean; in boundObservers : Boolean;
        in candidateWork : Integer; in bestAlternative : Integer; return : Boolean;
        pinnedBasis and readableClosure and feasibleSchedule and boundObservers
            and candidateWork >= 0 and candidateWork < bestAlternative
    }
    calc def BuyDeliveryIndex {
        doc /* Compare raw delivery and qualified on-demand discovery on the
           same waves. lookupFee is a supported cost floor for the alternative. */
        in waves : Integer; in guaranteedPairs : Integer; in lookupFee : Integer; return : Boolean;
        waves >= 0 and guaranteedPairs >= 0 and guaranteedPairs <= waves and lookupFee >= 0
            and 18 + 2*waves < 8*guaranteedPairs and 18 + 2*waves < lookupFee*waves
    }
    requirement def EarlyContinuationSignal {
        doc /* Bind an immutable producer observation to its plan cut, grant,
           generation and validity interval. The message and the receiver's
           own information select one early action valid for every remaining
           outcome, including cancellation. A signal only permits staging
           authorized reads. The original ordered consumer and addressed
           effect require independent readiness and current custody.
           For a single required early read, derive legal page choices from
           the complete observation cell. A two-choice table certificate
           binds the disjoint matched edges and coverage of every cell.
           Fanout shares a source observation. Each subscriber must resolve
           its own page incarnation, grant, destination and service slot. */
    }
    calc def FitsEarlySignalOutcome {
        doc /* Apply to every outcome compatible with the two visible views.
           All early reads finish before reveal and wrong pages are then
           evictable. Pins count other non-evictable destinations. */
        in issued : Integer; in needed : Integer; in hits : Integer;
        in wasteCap : Integer; in ready : Integer; in reveal : Integer;
        in due : Integer; in ioTime : Integer; in pins : Integer; in slots : Integer;
        return : Boolean;
        hits >= 0 and hits <= issued and hits <= needed and issued - hits <= wasteCap
            and ioTime > 0 and ready >= 0 and ready + issued * ioTime <= reveal
            and reveal + (needed - hits) * ioTime <= due and pins >= 0
            and pins + issued <= slots and pins + needed <= slots
    }
    calc def PreferEarlySignal {
        doc /* Conservative prospective decision with incremental all-in prices.
           extraReads and savedPageTicks are lower bounds against the best
           feasible incumbent. Equality leaves the incumbent in place. */
        in totalSignals : Integer; in setup : Integer; in perSignal : Integer;
        in extraReads : Integer; in pagePrice : Integer; in savedPageTicks : Integer;
        in rent : Integer; return : Boolean;
        totalSignals >= 0 and setup >= 0 and perSignal >= 0 and extraReads >= 0
            and pagePrice >= 0 and savedPageTicks >= 0 and rent >= 0
            and setup + totalSignals * perSignal < extraReads * pagePrice + savedPageTicks * rent
    }
    requirement def EarlyPhysicalReadSet {
        doc /* Bound physical identities include producer, generation, block and
           read authority. Model-native selection fixes the ordered numerical
           operands. Before a continuation resolves, an early read is guaranteed
           useful only if every feasible successor needs the missing page.
           Preserve visibility, reference lifetime and the original numerical order. */
    }
    calc def MeetsReadDeadline {
        doc /* Equal-sized missing pages on a single lane. Each slot represents
           one completed read into a reserved destination. Peak and overlap use
           the same complete family of possible outcomes. */
        in overlap : Integer; in peak : Integer; in earlySlots : Integer; in lateSlots : Integer;
        return : Boolean;
        overlap >= 0 and overlap <= peak and earlySlots >= 0 and lateSlots >= 0
            and peak <= lateSlots + (if overlap < earlySlots ? overlap else earlySlots)
    }
    item def RenderJournal {
        doc /* Authoritative complete writes to the renderer's immutable input cells.
           A legend scoped to binding gives 0 for ordered ancestors, 1 for N's
           opening literal, 2 for the version and remainder of the rendering. */
        attribute bindingId : Integer; attribute parentId : Integer; attribute currentId : Integer;
        attribute complete : Boolean; attribute writes : Integer[0..*] ordered;
    }
    calc def MayRetainStateRegion {
        in item region : InheritedQuery::StateRegionReads; in producerBinding : Integer;
        in qualifiedCompleteDelta : Boolean; in writes : Integer[0..*] ordered;
        return : Boolean;
        qualifiedCompleteDelta and region.localityCertified and region.producerBinding == producerBinding and
            writes->ControlFunctions::forAll { in k : Integer;
                not region.readKeys->SequenceFunctions::includes(k) }
    }
    calc def RetainedTokenCut {
        in item journal : RenderJournal;
        in bindingId : Integer; in parentId : Integer; in currentId : Integer;
        in hasStemRow : Boolean; in hasAncestorRow : Boolean; return : Integer;
        doc /* Rows bind the old target and donor, exact token count, sealed tokenizer
           state, and an addressable donor suffix. Counts specialize the Lean fixture.
           The new target cursor is supplied by its structural render slice. */
        if not journal.complete or journal.bindingId != bindingId or journal.parentId != parentId or
            journal.currentId != currentId or journal.writes->SequenceFunctions::includes(0) ? 0
        else if hasStemRow and not journal.writes->SequenceFunctions::includes(1) ? 53
        else if hasAncestorRow ? 50 else 0
    }
    calc def DonorAllowed {
        doc /* Single closed choice: 0 cold, 1 A, 2 old B. A positive offer
           requires complete supporting facts, a current cut and owner admission
           for that donor. Multiple feasible choices may have distinct costs. */
        in candidate : Integer; in item observed : CacheEvidenceCut; in item current : CacheEvidenceCut;
        in closedSupport : Boolean; in aLive : Boolean; in bLive : Boolean; return : Boolean;
        candidate == 0 or (closedSupport and SameEvidenceCut(observed,current) and
            ((candidate == 1 and aLive) or (candidate == 2 and bLive)))
    }

    calc def DirtyHiddenWidth {
        doc /* Rows start at the single certified edit. incoming is the width
           of this layer's dirty KV projection. The effective causal mask has
           lookback preceding rows plus self. Full causal uses total-1. */
        in remaining : Integer; in incoming : Integer; in lookback : Integer; return : Integer;
        if remaining <= 0 or incoming <= 0 or incoming > remaining or lookback < 0 ? -1
        else if incoming + lookback >= remaining ? remaining else incoming + lookback
    }
    calc def NeedLowerHidden {
        doc /* One position in the reverse pass. Rebuilding the local KV
           projection or evaluating the query/residual requires the input row. */
        in dirtyKV : Boolean; in upperWants : Boolean; in dirtyOutput : Boolean;
        in hasBoundHidden : Boolean; return : Boolean;
        dirtyKV or (upperWants and (dirtyOutput or not hasBoundHidden))
    }
    calc def FirstRetentionRead {
        doc /* ASCENT works on the complete set of bound alternative clauses
           at the pressure cut. A legal witness reaches the proposed read
           first. Withholding it gives a reachable, closed set containing
           zero other candidate reads. Unknown coverage takes the hedge. */
        in completeCut : Boolean; in candidateFirstWitness : Boolean;
        in withheldClosureChecked : Boolean; in rivalReadsInClosure : Integer; return : Boolean;
        completeCut and candidateFirstWitness and withheldClosureChecked and rivalReadsInClosure==0
    }
    calc def ForecastPrivatePages {
        doc /* A and B have five private pages after their shared prefix.
           For one next read, minimize weighted row work. Break cost ties
           in favor of the split with smaller worst loss. */
        in weightA : Integer; in weightB : Integer; return : Integer;
        if weightB<0 or weightA<weightB or weightA+weightB==0 ? -1
        else if weightA==weightB ? 3 else if 7*weightA>8*weightB ? 5 else 4
    }
    calc def RetentionFrontier {
        doc /* Withhold every proposed member's first read in the complete
           current rulebook. Validate a reachable closed set containing no
           outsider read. witnessedMembers counts distinct scoped frontier
           members with a legal first-read witness. Peers on one donor family
           count once. The complete inventory partitions members and outsiders. */
        in candidates : Integer; in members : Integer; in witnessedMembers : Integer;
        in completeCut : Boolean; in checkedClosure : Boolean; in outsideReads : Integer;
        return : Boolean;
        members>0 and members<=candidates and witnessedMembers==members and
            completeCut and checkedClosure and outsideReads==0
    }
    calc def DirectPathMembers {
        doc /* One disjoint class of equal pre-read paths at registration.
           Positions start at one; zero denotes no such op. A publication
           before a wait discharges it. Merge duplicate families across
           alternatives before publishing the posting root. */
        in families : Integer; in firstRead : Integer; in firstWait : Integer;
        in firstPublish : Integer; return : Integer;
        if families<0 or firstRead<0 or firstWait<0 or firstPublish<0 ? -1
        else if firstRead==0 ? 0 else if firstWait==0 or firstRead<firstWait or
            (firstPublish>0 and firstPublish<firstWait) ? families else 0
    }
    calc def OrgFirstReadCount {
        doc /* Registration compiles paths up to first KV read. direct counts
           distinct unguarded families, including independent alternatives.
           A current or independently publishable manifest enables the rest.
           Incomplete inventory returns -1. The warm path selects posting roots. */
        in revision : Integer; in receiptFor : Integer; in externalPublisher : Boolean;
        in completeRoots : Boolean; in direct : Integer; in total : Integer; return : Integer;
        if not completeRoots or revision<0 or receiptFor<0 or direct<0 or direct>total ? -1
        else if externalPublisher or revision==receiptFor ? total else direct
    }
    calc def PathPostingRepair {
        doc /* 0 requires full reconstruction or the ordinary hedge. 1 reuses
           a proven current index, including duplicate delivery. 2 applies
           one validated append, retaining existing alternative support.
           The base proof originates in enumeration or checked appends.
           Entry data may come from the root store even with no notification. */
        in coveredBase : Boolean; in base : Integer; in target : Integer;
        in entryAvailable : Boolean; in item sealed : GraphIrSnapshots::PathAppendRecord;
        in item offered : GraphIrSnapshots::PathAppendRecord; return : Integer;
        if not coveredBase or base<0 or target<0 ? 0 else if base==target ? 1
        else if entryAvailable and sealed.parentRoot==base and sealed.childRoot==target and
            GraphIrSnapshots::SamePathAppend(sealed,offered) ? 2 else 0
    }
    calc def IndexMaintenanceCost {
        doc /* Price actual traffic over the interval. A delayed duplicate
           can incur another probe but no second applied alternative.
           other includes the CONTENT_REV repair, retries and queue costs. */
        in initialPaths : Integer; in appends : Integer; in entryTime : Integer;
        in probes : Integer; in applied : Integer; in checks : Integer; in rebuiltPaths : Integer;
        in pathPrice : Integer; in publishPrice : Integer; in retentionPrice : Integer;
        in probePrice : Integer; in checkPrice : Integer; in other : Integer; return : Integer;
        if initialPaths<0 or appends<0 or entryTime<0 or probes<0 or applied<0 or checks<0 or
            rebuiltPaths<0 or pathPrice<0 or publishPrice<0 or retentionPrice<0 or probePrice<0 or
            checkPrice<0 or other<0 ? -1
        else (initialPaths+applied+rebuiltPaths)*pathPrice+appends*publishPrice+
            entryTime*retentionPrice+probes*probePrice+checks*checkPrice+other
    }
    calc def MaintainedTriplePays {
        doc /* Expected priced rows under matched uniform rotation. Maintenance
           and late costs include every attempted registration, also those
           that never produce an eligible eviction. */
        in good : Integer; in escape : Integer; in lifecycleCost : Integer; in rowCost : Integer;
        return : Boolean;
        good>=0 and escape>=0 and lifecycleCost>=0 and rowCost>0 and
            21*lifecycleCost+60*escape*rowCost<220*good*rowCost
    }
    calc def GeneratedPairPays {
        doc /* Expected total resource cost under the 14-family rotation.
           proofCost includes initial registration, repairs, checks and late
           delivery. miss counts adopted pairs escaping to a zero-private-row
           outsider. An unused proof earns zero. Ties take the hedge. */
        in wins : Integer; in miss : Integer; in proofCost : Integer; in rowCost : Integer; return : Boolean;
        wins>=0 and miss>=0 and proofCost>=0 and rowCost>0 and
            7*proofCost+20*miss*rowCost<120*wins*rowCost
    }
    calc def WaveRefills {
        doc /* One fill per qualified producer generation in each wave.
           Mixed has 64 Parser readers and one Runtime reader. Fifteen equally
           weighted alternatives have one Runtime reader. The two-page floor
           per trunk and all shared pages are already reserved. */
        in parser : Integer; in runtime : Integer; return : Integer;
        if parser < 2 or runtime < 2 or parser+runtime > 96 ? -1
        else (96-parser)+16*(96-runtime)
    }
    calc def ScopeCoverPages {
        doc /* Equal disjoint module trunks over an already qualified common
           prefix. General paths use the union of their first target blocks.
           The target in this specialization ends within the module trunk. */
        in commonPages : Integer; in modulePages : Integer; in modules : Integer; in target : Integer;
        return : Integer;
        if commonPages < 0 or modulePages < 0 or modules <= 0 or
            target < 0 or target > commonPages+modulePages ? -1
        else if target <= commonPages ? target else commonPages+modules*(target-commonPages)
    }
    calc def PrefixAnchorAllowed {
        doc /* The lower bound on all changed token-block positions is the
           minimum of the complete dirty span starts and the common length.
           An anchor denotes the number of preceding blocks. */
        in anchor : Integer; in firstDirty : Integer; in commonLength : Integer;
        in coveredWrites : Boolean; in boundSeamsAndOrder : Boolean; in liveRoot : Boolean;
        return : Boolean;
        coveredWrites and boundSeamsAndOrder and liveRoot and
            anchor >= 0 and anchor <= firstDirty and firstDirty <= commonLength
    }
    calc def KeepStructuralAnswer {
        doc /* The installed dependencies include predicate memberships,
           former absences, ordering frontiers and selected fields. Source
           owners publish writes on this exact parent to child transition.
           Duplicate postings nominate one live demand. */
        in sameBoundQuery : Boolean; in completeDelta : Boolean;
        in indexAtParent : Boolean; in touchedRead : Boolean; return : Boolean;
        sameBoundQuery and completeDelta and indexAtParent and not touchedRead
    }
    calc def SubtreeTopKAction {
        doc /* 0 carries the structural ranked IDs, 1 repairs from disjoint
           governed child summaries, 2 refreshes. Coverage identifies the
           exact cut pair, ownership path, live postings and remaining writes.
           The receiver checks its current grant separately at delivery. */
        in completeCoverage : Boolean; in stableRankAndProjection : Boolean;
        in touched : Boolean; in haveChildSummaries : Boolean; return : Integer;
        if not (completeCoverage and stableRankAndProjection) ? 2
        else if not touched ? 0 else if haveChildSummaries ? 1 else 2
    }
    calc def DocumentLimitAction {
        doc /* For each bound scope, predicate, document order and grant
           projection, seek the limit buckets strictly above the threshold.
           0 retains the ordered occurrence IDs, 1 repairs, 2 refreshes. */
        in threshold : Integer; in requestedLimit : Integer; return : Integer;
        if requestedLimit<0 or threshold < -1 ? 2
        else if threshold >= 0 and requestedLimit > threshold ? 1 else 0
    }
    calc def MarlinEvidenceKvAdmitted {
        doc /* Bridges Marlin's dual-digest evidence chain (`evidence-chain.ss`)
           into Kontinuum Graph-KV: M1 structural claims ignore content-only
           comment/whitespace drift when `structuralClean` holds, while DE01
           negative-domain expansion, ATMS total-justification loss, stale
           fencing epoch, or untrusted taint reject KV reuse fail-closed. */
        in isM1 : Boolean; in structuralClean : Boolean;
        in contentSensitive : Boolean; in contentClean : Boolean;
        in negDomainExpanded : Boolean; in atmsSurviving : Boolean;
        in sameEpoch : Boolean; in untrustedTainted : Boolean; return : Boolean;
        isM1 and structuralClean and (not contentSensitive or contentClean) and
            not negDomainExpanded and atmsSurviving and sameEpoch and not untrustedTainted
    }
    calc def NonPrefixKvAdmitted {
        doc /* Explicitly gates non-prefix KV reuse after an earlier edit at
           `editPos < segPos` by the loaded ModelSpec attention contract:
           contract 0 = denseCausal (forbidden), 1 = localWindow (`lookback`),
           2 = certified dagCertified (`ancestorsClean`, Tree-RoPE + DAG mask). */
        in contractKind : Integer; in ancestorsClean : Boolean;
        in lookback : Integer; in editPos : Integer; in segPos : Integer;
        in sameTokensAndBinding : Boolean; in liveAuthorized : Boolean; return : Boolean;
        sameTokensAndBinding and liveAuthorized and
            (if segPos < editPos ? true
             else if segPos == editPos ? false
             else if contractKind == 0 ? false
             else if contractKind == 1 ? (editPos + lookback < segPos)
             else if contractKind == 2 ? ancestorsClean
             else false)
    }
    item def EventParent {
        doc /* Source-issued edge in the finite temporal lens. Ranks certify
           acyclicity. The edge supplies the actual parent relationship. */
        attribute scope : Integer; attribute childId : Integer; attribute parentId : Integer;
        attribute childRank : Integer; attribute parentRank : Integer;
    }
    calc def TwoEditSupport {
        doc /* Specialization of the Lean closed-cut/path test to the two
           edges required for an origin donor and two ordered publications.
           The caller supplies rows projected through the current lens. */
        in item current : CacheEvidenceCut; in previousId : Integer; in origin : Integer;
        in item recent : EventParent; in item prior : EventParent; return : Boolean;
        recent.scope == current.scope and prior.scope == current.scope and
            recent.childId == current.temporalCut and recent.parentId == previousId and
            prior.childId == previousId and prior.parentId == origin and
            recent.childRank > recent.parentRank and recent.parentRank == prior.childRank and
            prior.childRank > prior.parentRank
    }
    item def ChoiceProjection {
        doc /* One immutable projection issued for this cut. The offer producer
           publishes one route per donor ID. The budget producer publishes
           the IDs allowed by the current resource policy. */
        item atCut : CacheEvidenceCut;
        attribute version : Integer;
        attribute ids : Integer[0..*] ordered;
    }
    item def DonorRoute {
        attribute donorId : Integer; attribute backing : Integer;
        attribute generation : Integer; attribute tokenCount : Integer;
    }
    calc def DusaMaySelect {
        in item current : CacheEvidenceCut; in item offers : ChoiceProjection;
        in item budget : ChoiceProjection; in donorId : Integer; return : Boolean;
        SameEvidenceCut(current,offers.atCut) and SameEvidenceCut(current,budget.atCut) and
            offers.ids->SequenceFunctions::includes(donorId) and budget.ids->SequenceFunctions::includes(donorId)
    }
    calc def AdoptChoice {
        doc /* Live route is the owner's current row for this ID, supplied under
           the same custody operation as pin/adoption. An old proposal alone
           cannot grant access to a backing. */
        in item current : CacheEvidenceCut; in item offers : ChoiceProjection;
        in item budget : ChoiceProjection; in item decisionCut : CacheEvidenceCut;
        in seenOffers : Integer; in seenBudget : Integer;
        in item picked : DonorRoute; in item live : DonorRoute; return : Boolean;
        SameEvidenceCut(current,decisionCut) and seenOffers == offers.version and
            seenBudget == budget.version and DusaMaySelect(current,offers,budget,picked.donorId) and
            picked.donorId == live.donorId and picked.backing == live.backing and
            picked.generation == live.generation and picked.tokenCount == live.tokenCount
    }

    calc def EarliestSplitCut {
        doc /* Fold over every certified physical tile edit, starting at the length of this
           split. The plan has already converted the tile to its native split and ordinal. */
        in cut : Integer; in splitId : Integer; in editSplit : Integer; in editOffset : Integer;
        return : Integer;
        if cut < 0 or splitId < 0 or editSplit < 0 or editOffset < 0 ? -1
        else if splitId == editSplit and editOffset < cut ? editOffset else cut
    }

    calc def PreferFirstRetrievalProbe {
        doc /* Immutable authorized candidate metadata. Both orders evaluate the same
           conjunction. Counts refer to candidates surviving the common earlier
           checks. The runtime still rechecks the current grant on delivery. */
        in firstCost : Integer; in secondCost : Integer;
        in failFirst : Integer; in failSecond : Integer; return : Boolean;
        firstCost >= 0 and secondCost >= 0 and failFirst >= 0 and failSecond >= 0 and
            firstCost * failSecond <= secondCost * failFirst
    }

    calc def ContextReadAction {
        doc /* One exact operator projection in one shared Org Context. Count current
           authorized reads at the observation boundary. The branch owner retries a
           blocked read after retirement. Codes denote dormant, reuse, join, wait,
           cold issue and authoritative re-resolution, respectively. */
        in authorizedReads : Integer; in qualifiedKey : Boolean; in resident : Boolean;
        in occupied : Boolean; in matchingFlight : Boolean; return : Integer;
        if authorizedReads < 0 ? -1 else if authorizedReads == 0 ? 0
        else if not qualifiedKey ? 5 else if resident ? 1
        else if occupied ? (if matchingFlight ? 2 else 3) else 4
    }

    calc def SharedParentCharge {
        doc /* Count demanded distinct physical leaf misses after admission. One
           qualified shared parent rebuild serves every miss reading that parent. */
        in missedConsumers : Integer; in retained : Boolean; in refill : Integer; return : Integer;
        if missedConsumers < 0 or refill < 0 ? -1
        else if retained or missedConsumers == 0 ? 0 else refill
    }
    calc def RetentionMinimum {
        doc /* One row of the exact solver. The miss tail already includes this
           region's parent read bits. The hold tail has the original need set
           and the residual capacity after paying the candidate's physical pages. */
        in budget : Integer; in pages : Integer; in qualified : Boolean;
        in missWork : Integer; in missTail : Integer; in holdWork : Integer; in holdTail : Integer;
        return : Integer;
        if budget < 0 or pages < 0 or missWork < 0 or missTail < 0 or holdWork < 0 or holdTail < 0 ? -1
        else if qualified and pages <= budget and holdWork + holdTail < missWork + missTail
            ? holdWork + holdTail else missWork + missTail
    }

    calc def ClosePlacementParent {
        doc /* The complete consumer index covers the sealed admission wave. Close
           only after the final possible reader and charge using the incoming need bit. */
        in sealedConsumers : Boolean; in readersRemaining : Integer;
        in parentPriced : Boolean; return : Boolean;
        sealedConsumers and readersRemaining == 0 and parentPriced
    }
    calc def SkipExactPlacement {
        doc /* relaxedFloor is the proven feasible-cost lower bound. Incremental
           solver cost uses a lower bound for a guaranteed skip decision. */
        in incumbent : Integer; in relaxedFloor : Integer; in solverFloor : Integer;
        return : Boolean;
        incumbent >= 0 and relaxedFloor >= 0 and solverFloor >= 0 and
            incumbent <= relaxedFloor + solverFloor
    }

    calc def WindowHandoff {
        doc /* Earliest usable handoff under both closed intervals. -1 means no overlap. */
        in releaseTick : Integer; in due : Integer; in readyBy : Integer; in validThrough : Integer;
        return : Integer;
        if releaseTick < 0 or readyBy < 0 or releaseTick > due or readyBy > validThrough
            or readyBy > due or releaseTick > validThrough ? -1
        else if releaseTick > readyBy ? releaseTick else readyBy
    }
    calc def DenseWindowBudget {
        doc /* One committed read per turn of one qualified physical producer.
           Each regular opportunity is independently and jointly serviceable. */
        in reads : Integer; in maxWait : Integer; in extraLeaseTicks : Integer;
        in builds : Integer; return : Boolean;
        reads >= 0 and maxWait >= 0 and extraLeaseTicks >= 0 and builds >= 0 and
            reads <= builds * (maxWait + extraLeaseTicks + 1)
    }

    calc def ReadWitnessGap {
        doc /* The left read has an eligible offer. The maximum covers all legally
           available offers ready by its deadline on the sealed calendar. */
        in maximumExpiry : Integer; in followingRelease : Integer; in sealedCalendar : Boolean;
        return : Boolean;
        sealedCalendar and maximumExpiry >= 0 and followingRelease > maximumExpiry
    }

    calc def PriceEdgeBound {
        doc /* Check every offer on the complete sealed calendar. Prefix zero and
           monotonicity are checked separately. Read indices bind to one ordered basis. */
        in firstPotential : Integer; in lastPotential : Integer; in price : Integer;
        return : Boolean;
        firstPotential >= 0 and lastPotential >= firstPotential and price >= 0 and
            lastPotential <= firstPotential + price
    }
    calc def CanReusePriceRegion {
        doc /* An admitted plan has optimality certificates at both endpoints of
           this one-dimensional price interval. Every other resolved policy value,
           physical resource vector and feasible alternative is fixed by the seal. */
        in rent : Integer; in lowerRent : Integer; in upperRent : Integer;
        in samePlan : Boolean; in bothCertified : Boolean; in sameProblem : Boolean;
        return : Boolean;
        lowerRent >= 0 and lowerRent <= rent and rent <= upperRent and
            samePlan and bothCertified and sameProblem
    }
}
