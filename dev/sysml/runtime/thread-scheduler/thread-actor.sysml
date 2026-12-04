// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ThreadActorWake {
    private import ScalarValues::*;
    private import BranchIdentity::*;
    private import ControlFunctions::forAll;
    private import ControlFunctions::exists;
    private import SequenceFunctions::includes;

    item def AgentReadScope {
        doc /* Explicit entry by the external agent. A grant binds the next
           topology read until selection, revocation or re-entry. The exact
           file, figure or symbol can remain unresolved. */
        attribute branch : Integer; attribute incarnation : Integer;
        attribute epoch : Integer; attribute topologyRevision : Integer;
        attribute selector : Integer;
    }
    calc def SameReadScope {
        in item held : AgentReadScope; in item current : AgentReadScope; return : Boolean;
        held.branch == current.branch and held.incarnation == current.incarnation and
            held.epoch == current.epoch and held.topologyRevision == current.topologyRevision and
            held.selector == current.selector
    }
    calc def MayUseFirstReadAtPressure {
        doc /* The admission actor compares its current sealed plan and scope
           with the ASCENT evidence before placing resident donor pages. The
           allocation gives no right to publish tokens or delay a ready peer. */
        in item issued : AgentReadScope; in item current : AgentReadScope;
        in issuedPlan : Integer; in currentPlan : Integer; in checkedFirst : Boolean;
        in cutStillOpen : Boolean; return : Boolean;
        checkedFirst and cutStillOpen and issuedPlan==currentPlan and SameReadScope(issued,current)
    }
    item def PoolIssuer {
        attribute pool : Integer; attribute actorId : Integer; attribute incarnation : Integer;
    }
    calc def SamePoolIssuer {
        in item a : PoolIssuer; in item b : PoolIssuer; return : Boolean;
        a.pool == b.pool and a.actorId == b.actorId and a.incarnation == b.incarnation
    }
    calc def CanFinishRetentionRepair {
        doc /* Use a remaining open interval at the same owner clock. A finite
           bound covers C4, ASCENT, queue delay, delivery and the actor turn.
           Equality allows eviction to win. The actual owner still checks
           all dependency roots and adoption order at placement. */
        in boundedService : Boolean; in bound : Integer; in remaining : Integer; return : Boolean;
        boundedService and bound>=0 and bound<remaining
    }
    calc def MayPlaceFrontierAtCut {
        doc /* The pool owner orders acceptance and eviction in its own serial
           history. Acceptance binds this pool incarnation, plan revision and
           the governed donor generations in the frontier. Producer timestamps
           and receipt arrival after eviction cannot establish prior adoption. */
        in item issuer : PoolIssuer; in item current : PoolIssuer;
        in acceptSerial : Integer; in evictionSerial : Integer;
        in proofPlan : Integer; in currentPlan : Integer; in memberScopesCurrent : Boolean;
        in frontierChecked : Boolean; return : Boolean;
        SamePoolIssuer(issuer,current) and acceptSerial>=0 and evictionSerial>acceptSerial and
            proofPlan==currentPlan and memberScopesCurrent and frontierChecked
    }
    calc def MayEvictOnIndexedPaths {
        doc /* Gerbil conditionally publishes the placement against the
           authority that orders effective paths. The live arguments are
           read at eviction linearization. A sampled root or actor-local
           mailbox watermark cannot close the validation-to-eviction race.
           A timer that can add an independent reader also requires the
           pre-arm fence check in MayUseQuietTimeoutCut. */
        in sampledPathRoot : Integer; in effectivePathRoot : Integer;
        in indexedRoot : Integer; in repairMode : Integer; in otherCutBindingsCurrent : Boolean;
        return : Boolean;
        (repairMode==1 or repairMode==2) and indexedRoot>=0 and sampledPathRoot==indexedRoot and
            effectivePathRoot==indexedRoot and otherCutBindingsCurrent
    }
    item def TimeoutWaitKey {
        attribute poolScope : Integer; attribute branchId : Integer;
        attribute actorGeneration : Integer; attribute waitGeneration : Integer;
    }
    calc def SameTimeoutWait {
        in item x : TimeoutWaitKey; in item y : TimeoutWaitKey; return : Boolean;
        x.poolScope==y.poolScope and x.branchId==y.branchId and
            x.actorGeneration==y.actorGeneration and x.waitGeneration==y.waitGeneration
    }
    calc def MayArmIndependentTimeout {
        doc /* Before exposing the handle, the pool custodian publishes the
           scoped wait, its control continuation and a changed fence serial.
           The callback then runs without consulting the path root. */
        in item held : TimeoutWaitKey; in item request : TimeoutWaitKey;
        in recorded : Boolean; in previousSerial : Integer; in reservedSerial : Integer; return : Boolean;
        recorded and previousSerial>=0 and reservedSerial>previousSerial and SameTimeoutWait(held,request)
    }
    calc def WonTimeoutDelivery {
        doc /* C102 waiter CAS. 1 means self-return on park, 2 means the
           parked fk is owed a payload and home wake, 0 means no new claim. */
        in priorEst : Integer; return : Integer;
        if priorEst==0 ? 1 else if priorEst==1 ? 2 else 0
    }
    calc def MayUseQuietTimeoutCut {
        doc /* At eviction publication the pool also compares this pre-arm
           fence. Pending independent reads take the ordinary hedge. */
        in pathCheck : Boolean; in sampledSerial : Integer; in currentSerial : Integer;
        in pendingIndependentWait : Boolean; return : Boolean;
        pathCheck and sampledSerial>=0 and sampledSerial==currentSerial and not pendingIndependentWait
    }
    calc def TimeoutHomeStep {
        doc /* Protected waits have a frozen timeout payload and indexed home slot.
           Custody evidence can be an explicit scheduler receipt after relinquishment
           or the ParkTransferWord terminal recording irrevocable park. Both callback and home may link the
           tagged reserved slot. Only a later home dispatch can take it.
           0 reserved, 1 ready, 2 taken. Physical reuse changes the ordinal. */
        in item occupant : TimeoutWaitKey; in item sample : TimeoutWaitKey;
        in ordinal : Integer; in sampledOrdinal : Integer;
        in waiterState : Integer; in releasedParkReceiptMatches : Boolean;
        in phase : Integer; in homeVisit : Boolean; return : Integer;
        if ordinal<0 or ordinal!=sampledOrdinal or not SameTimeoutWait(occupant,sample) or
            waiterState!=4 or not releasedParkReceiptMatches ? phase
        else if phase==0 ? 1 else if phase==1 and homeVisit ? 2 else phase
    }
    calc def ParkTransferWord {
        doc /* Atomic tagged wait cell. Only an admitted, rooted, frozen private
           one-shot, drained of #8 effects, with a certified carrier-only success
           tail (including exceptional exits) may use park operation 0. Timeout
           is operation 1, normal claim 2. Switching and reporting leave the
           word alone. The original C102 timeout 4 has two concrete origins. */
        in item occupant : TimeoutWaitKey; in item sample : TimeoutWaitKey;
        in ordinal : Integer; in sampledOrdinal : Integer; in word : Integer;
        in expectedWord : Integer; in op : Integer; in prepared : Boolean;
        return : Integer;
        if not SameTimeoutWait(occupant,sample) or ordinal<0 or ordinal!=sampledOrdinal or word!=expectedWord ? word
        else if op==0 and prepared and word==0 ? 1
        else if op==1 and word==0 ? 4 else if op==1 and word==1 ? 5
        else if op==2 and word==0 ? 3 else if op==2 and word==1 ? 2 else word
    }
    calc def HomeOnParkTransferWord {
        doc /* The acquire of the same generation-tagged word is the evidence.
           The home visit does not depend on observing the carrier PC or an ACK. */
        in item occupant : TimeoutWaitKey; in item sample : TimeoutWaitKey;
        in ordinal : Integer; in sampledOrdinal : Integer; in word : Integer;
        in slotPhase : Integer; in homeVisit : Boolean; return : Integer;
        TimeoutHomeStep(occupant,sample,ordinal,sampledOrdinal,
            if word==5 ? 4 else word,word==5,slotPhase,homeVisit)
    }
    item def TakenCellBinding {
        doc /* Pinned home-directory binding present through take. The cell
           owns the private, unpromotable one-shot. Index reuse gives the
           replacement a new binding and preserves existing reference pins. */
        item waitKey : TimeoutWaitKey;
        attribute homeId : Integer; attribute ordinal : Integer; attribute cellId : Integer;
    }
    calc def MayResolveTakenCell {
        in item active : TakenCellBinding; in item offered : TakenCellBinding;
        in slotPhase : Integer; in retained : Boolean; in callerHome : Integer; return : Boolean;
        retained and slotPhase==2 and active.homeId==callerHome and active.homeId==offered.homeId and
            active.ordinal==offered.ordinal and active.cellId==offered.cellId and
            SameTimeoutWait(active.waitKey,offered.waitKey)
    }
    calc def WinsTakenCellInvoke {
        doc /* currentCellState is the value compared by the invoke CAS at
           the pinned cell, after validating this caller's context. */
        in bound : Boolean; in contextAllowed : Boolean; in currentCellState : Integer; return : Boolean;
        bound and contextAllowed and currentCellState==0
    }
    calc def EntersTakenActivation {
        doc /* casReturnLive is held at the successful invocation's private
           return PC. Frame identity includes dispatch incarnation. */
        in casReturnLive : Boolean; in winnerFrame : Integer;
        in runningFrame : Integer; in entered : Boolean; return : Boolean;
        casReturnLive and winnerFrame==runningFrame and not entered
    }
    calc def PublishConsumedHomeEntry {
        doc /* The consumed state belongs to the pinned private invocation
           cell. Its preinstalled home slot is also the indexed pending
           request. A late native landing and a different home carrier both
           attempt this same CAS. Stage 0 sealed, 1 pending, 2 posted. */
        in installedBeforeConsume : Boolean; in sameBindingAndPlan : Boolean;
        in homeAuthorized : Boolean; in consumed : Boolean; in stage : Integer; return : Integer;
        if installedBeforeConsume and sameBindingAndPlan and homeAuthorized and consumed and stage==0 ? 1 else stage
    }
    calc def RecordHomeEntryTimeout {
        doc /* A visit to the same pending slot posts or observes its sticky
           Timeout completion. A helper can repeat the visit after a pause. */
        in stage : Integer; in sameEntry : Boolean; in timeoutPosted : Boolean; return : Integer;
        if stage==1 and sameEntry and timeoutPosted ? 2 else stage
    }
    calc def SameOrgSupportAtAdoption {
        doc /* These immutable roots include known absences and alternate
           publication routes. A single Org revision is insufficient to bind
           a proof if a manifest receipt or a continuation path can change. */
        in proofOrg : Integer; in currentOrg : Integer; in proofReceipt : Integer;
        in currentReceipt : Integer; in proofPaths : Integer; in currentPaths : Integer;
        return : Boolean;
        proofOrg>=0 and proofReceipt>=0 and proofPaths>=0 and proofOrg==currentOrg and
            proofReceipt==currentReceipt and proofPaths==currentPaths
    }
    calc def MayPublishPool {
        doc /* The router supplies authenticated running actor context. Carrier
           identity, a message's sender field and the reply Completion confer no issue right. */
        in actorTurn : Boolean; in item running : PoolIssuer; in item owner : PoolIssuer;
        return : Boolean; actorTurn and SamePoolIssuer(running,owner)
    }

    item def PoolActivation :> PoolIssuer {
        doc /* Concrete LocalActor receive endpoint authenticated by Gerbil. */
        attribute endpoint : Integer;
    }
    calc def SameActivation {
        in item a : PoolActivation; in item b : PoolActivation; return : Boolean;
        SamePoolIssuer(a,b) and a.endpoint == b.endpoint
    }
    calc def MayRunPoolTurn {
        in actorTurn : Boolean; in item running : PoolActivation; in item current : PoolActivation;
        return : Boolean; actorTurn and SameActivation(running,current)
    }
    calc def CanParkPoolReceiver {
        doc /* After registering this exact wait, acquire both retained heads,
           the imported debt and the event sequence. The final armed-to-park
           transition must still own this generation; a concurrent claim wins. */
        in registered : Boolean; in sameWait : Boolean; in armed : Boolean;
        in oldSeq : Integer; in seenSeq : Integer; in unreadA : Boolean;
        in unreadB : Boolean; in unpaidHead : Boolean; return : Boolean;
        registered and sameWait and armed and oldSeq == seenSeq and
            not (unreadA or unreadB or unpaidHead)
    }
    calc def ClaimPoolActivation {
        doc /* Both a producer observing the registered receiver and a receiver
           observing the retained work coalesce onto the same ready entry. */
        in currentOwner : Boolean; in activeGen : Integer; in observedGen : Integer;
        in alreadyClaimed : Boolean; in observed : Boolean; return : Boolean;
        currentOwner and activeGen == observedGen and not alreadyClaimed and observed
    }
    calc def HomeGlobalDispatchTicks {
        doc /* From the link on a qualified carrier with a continuing tick phase.
           Later arrivals are FIFO successors. Measures dispatch boundaries. */
        in tick : Integer; in olderRunnable : Integer; return : Integer;
        if tick < 0 or olderRunnable < 0 ? -1 else 32 * olderRunnable + 32 - (tick % 32)
    }
    calc def MayPrepareReplacement {
        doc /* Supervisor role is scoped to a stable physical pool. A delayed restart
           intent names its original predecessor even when the supervisor retries. */
        in supervisorTurn : Boolean; in supervisorPool : Integer; in item expected : PoolActivation;
        in item current : PoolActivation; in item successor : PoolActivation; return : Boolean;
        supervisorTurn and supervisorPool == current.pool and SameActivation(expected,current) and
            successor.pool == current.pool and successor.actorId == current.actorId and
            successor.incarnation == current.incarnation+1 and successor.endpoint != current.endpoint
    }

    calc def ColdVisitDue {
        doc /* Distinct ready homes keep their seniority when bypassed. A winner
           with more ready work and new homes enter at the tail. Count decisions
           whose residual offer fits this cold head on an actual owner route. */
        in homesAhead : Integer; in fittingDecisions : Integer; return : Boolean;
        homesAhead >= 0 and fittingDecisions > homesAhead
    }

    item def SurvivingCarrier {
        attribute committed : Boolean; attribute retiring : Boolean;
        attribute certifiedHomes : Integer[0..*];
    }
    calc def MayWithdrawCarriers {
        doc /* The fence covers new registrations and the inventory covers
           parked, notified and winding waits. Project each full wait binding
           to its immutable home only for this route coverage test. */
        in sealedInventory : Boolean; in pendingHomes : Integer[0..*];
        in item carriers : SurvivingCarrier[0..*]; return : Boolean;
        sealedInventory and pendingHomes->forAll { in h : Integer;
            carriers->exists { in c : SurvivingCarrier;
                c.committed and not c.retiring and c.certifiedHomes->includes(h) } }
    }

    item def CowJoinWaitKey {
        doc /* scopeId interns the full packing attempt. Wait generations do not repeat
           within this actor incarnation. Each wait reserves one deliverable home entry. */
        attribute scopeId : Integer; attribute incarnation : Integer;
        attribute homeId : Integer; attribute generation : Integer;
    }
    enum def CowWaitPhase { enum preparing; enum armed; enum parked; enum claimed; enum homeLinked; enum spent; }
    calc def SameCowJoinWait {
        in item a : CowJoinWaitKey; in item b : CowJoinWaitKey; return : Boolean;
        a.scopeId == b.scopeId and a.incarnation == b.incarnation and a.homeId == b.homeId and
          a.generation == b.generation
    }
    calc def MayParkCowJoin {
        doc /* The receiver has saved and surrendered its continuation. Recheck after registration
           against the owner turn's consumed work revision. Conditional park must still own armed. */
        in item expected : CowJoinWaitKey; in item live : CowJoinWaitKey; in phase : CowWaitPhase;
        in homeCreditReserved : Boolean; in consumed : Integer; in observed : Integer;
        in nextOrdinal : Integer; in tailOrdinal : Integer; in repairs : Integer; return : Boolean;
        homeCreditReserved and 0 <= nextOrdinal and nextOrdinal <= tailOrdinal and repairs >= 0 and
          CanParkPoolReceiver(true,SameCowJoinWait(expected,live),phase == CowWaitPhase::armed,
            consumed,observed,nextOrdinal < tailOrdinal,repairs > 0,false)
    }
    calc def MayClaimCowJoin {
        in item observed : CowJoinWaitKey; in item live : CowJoinWaitKey;
        in phase : CowWaitPhase; return : Boolean;
        SameCowJoinWait(observed,live) and ClaimPoolActivation(true,live.generation,observed.generation,
          not (phase == CowWaitPhase::armed or phase == CowWaitPhase::parked),true)
    }
    item def CowWakeOffer {
        doc /* Pinned saved activation. A timer accepted by a live independent shard carries this
           exact offer. The callback may reserve on an eligible wait even before the publisher. */
        item waitKey : CowJoinWaitKey; attribute nodeId : Integer;
    }
    item def CowHomeSlot {
        item offer : CowWakeOffer; attribute ordinal : Integer;
    }
    enum def CowHomeSlotPhase { enum reserved; enum readable; enum taken; }
    calc def SameCowWakeOffer {
        in item a : CowWakeOffer; in item b : CowWakeOffer; return : Boolean;
        SameCowJoinWait(a.waitKey,b.waitKey) and a.nodeId == b.nodeId
    }
    enum def CowTimerMode { enum checking; enum entering; enum sleeping; enum detaching; enum stopped; }
    calc def CowTimerReceiveLimit {
        doc /* Absolute cutoff captured at the last locked check before receive.
           -1 denotes no cap or no heap deadline. Positive span is a per-shard policy. */
        in checkedAt : Integer; in span : Integer; in heapDeadline : Integer; return : Integer;
        if span < 0 ? heapDeadline else
          if heapDeadline < 0 or checkedAt + span < heapDeadline ? checkedAt + span else heapDeadline
    }
    item def CowTimerObservation {
        attribute shardId : Integer; attribute incarnation : Integer;
        attribute mode : CowTimerMode; attribute lockReleased : Boolean;
        attribute savedDeadline : Integer; attribute observedTime : Integer; attribute mailboxToken : Boolean;
    }
    calc def CowTimerCanRun {
        doc /* Service on the addressed shard uses the receiver's saved absolute deadline. */
        in item obs : CowTimerObservation; in shardId : Integer; in incarnation : Integer; return : Boolean;
        obs.shardId == shardId and obs.incarnation == incarnation and
          (obs.mode == CowTimerMode::checking or obs.mode == CowTimerMode::detaching or
            ((obs.mode == CowTimerMode::entering or obs.mode == CowTimerMode::sleeping) and
              (obs.mailboxToken or (obs.savedDeadline >= 0 and obs.savedDeadline <= obs.observedTime))))
    }
    calc def CowTimerCanInspect {
        doc /* The existing spinlocked inbox requires acquisition after the receiver runs. */
        in item obs : CowTimerObservation; in shardId : Integer; in incarnation : Integer; return : Boolean;
        obs.lockReleased and CowTimerCanRun(obs,shardId,incarnation)
    }
    item def CowTimerCandidate {
        item offer : CowWakeOffer; attribute shardId : Integer; attribute incarnation : Integer;
        attribute nodeId : Integer; attribute nextId : Integer; attribute deadline : Integer;
    }
    calc def CowTimerCasPublished {
        doc /* The input candidate is fully initialized immutable shared storage.
           returnedHead is historical evidence of the strong SRFI-230 pointer CAS.
           The shard acquires the published node without reading the publisher's return. */
        in item candidate : CowTimerCandidate; in item original : CowWakeOffer;
        in shardId : Integer; in incarnation : Integer; in sampledHead : Integer;
        in returnedHead : Integer; return : Boolean;
        SameCowWakeOffer(candidate.offer,original) and candidate.shardId == shardId and
          candidate.incarnation == incarnation and candidate.deadline >= 0 and
          candidate.nodeId >= 0 and sampledHead >= 0 and candidate.nodeId != sampledHead and
          candidate.nextId == sampledHead and returnedHead == sampledHead
    }
    calc def CowTimerExchangeOwns {
        doc /* A single consumer exchanges a fresh rooted empty marker for the actual
           head. A preliminary peek may have seen a different immutable object. The
           live identity set specifies the allocator's freshness law, including every
           pinned old sample. It is not a runtime inventory to enumerate. */
        in item obs : CowTimerObservation; in shardId : Integer; in incarnation : Integer;
        in actualHead : Integer; in returnedHead : Integer; in freshMarker : Integer;
        in liveObjectIds : Integer[0..*]; return : Boolean;
        CowTimerCanRun(obs,shardId,incarnation) and actualHead >= 0 and
          returnedHead == actualHead and freshMarker >= 0 and freshMarker != actualHead and
          not liveObjectIds->includes(freshMarker)
    }
    item def CowWakeAlarm {
        item offer : CowWakeOffer; attribute deadline : Integer;
        attribute shardStarted : Boolean; attribute admitted : Boolean;
        attribute shardId : Integer; attribute incarnation : Integer; item observation : CowTimerObservation;
        attribute live : Boolean; attribute firing : Boolean;
    }
    calc def CowTimerFiredFromCut {
        doc /* Nodes and tails are the ordered reads from the immutable heap, beginning
           at the exchange return. The last node must be the exact published alarm. */
        in returnedHead : Integer; in nodes : Integer[1..*] ordered nonunique;
        in tails : Integer[1..*] ordered nonunique; in item candidate : CowTimerCandidate;
        in item alarm : CowWakeAlarm; in now : Integer; return : Boolean;
        attribute n : Integer = nodes->SequenceFunctions::size();
        if n < 1 or n != tails->SequenceFunctions::size() ? false else
          nodes#(1) == returnedHead and nodes#(n) == candidate.nodeId and tails#(n) == candidate.nextId and
          (if n == 1 ? true else (1..(n-1))->ControlFunctions::forAll { in j : Integer; tails#(j) == nodes#(j+1) }) and
          SameCowWakeOffer(candidate.offer,alarm.offer) and alarm.shardId == candidate.shardId and
          alarm.incarnation == candidate.incarnation and alarm.deadline == candidate.deadline and
          now >= candidate.deadline and alarm.firing
    }
    item def CowTimerWatch {
        doc /* The addressed shard owns a pinned binding in a fixed-size roster for
           this epoch. scopeId identifies its retained seal directory and row ledger.
           The canonical absolute deadline is fixed when the owner admits the wait. */
        attribute shardId : Integer; attribute epoch : Integer; attribute index : Integer;
        attribute leaseTag : Integer; item offer : CowWakeOffer;
        attribute consumed : Integer; attribute deadline : Integer;
    }
    item def CowAdmissionIntent {
        doc /* Home-owned FIFO record. The shard epoch fixes the registered lane
           order. Only the home publishes its tail. Only the shard advances its head. */
        attribute shardId : Integer; attribute epoch : Integer; attribute ordinal : Integer;
        item offer : CowWakeOffer; attribute consumed : Integer; attribute deadline : Integer;
    }
    calc def CowAdmissionPosted {
        in item intent : CowAdmissionIntent; in publisherHome : Integer;
        in shardId : Integer; in epoch : Integer; in oldTail : Integer;
        in publishedTail : Integer; in freshWait : Boolean; return : Boolean;
        freshWait and publisherHome == intent.offer.waitKey.homeId and intent.shardId == shardId and
          intent.epoch == epoch and intent.ordinal == oldTail and oldTail >= 0 and
          publishedTail == oldTail+1 and intent.deadline >= 0 and intent.consumed >= 0
    }
    calc def CowAdmissionProbe {
        doc /* Inspect one lane per step while one valid vacancy is held. A sampled
           nonempty head stays selected until its grant wins or its cancellation is observed. */
        in lanes : Integer; in cursor : Integer; in vacancyHeld : Boolean; in alreadySelected : Boolean;
        in head : Integer; in acquiredTail : Integer; in afterCursor : Integer; in selectedLane : Integer;
        return : Boolean;
        lanes > 0 and cursor >= 0 and cursor < lanes and vacancyHeld and not alreadySelected and
          head >= 0 and head <= acquiredTail and
          afterCursor == (if cursor+1 == lanes ? 0 else cursor+1) and
          selectedLane == (if head < acquiredTail ? cursor else -1)
    }
    calc def CowAdmissionMayBind {
        in item intent : CowAdmissionIntent; in item old : CowTimerWatch; in item assigned : CowTimerWatch;
        in selectedHome : Integer; in sampledHead : Integer; in nowHead : Integer;
        in item returned : CowTimerWatch; in acked : Boolean; in taken : Boolean; in grantCellMatched : Boolean; return : Boolean;
        grantCellMatched and acked and taken and old.shardId == returned.shardId and old.epoch == returned.epoch and
          old.index == returned.index and old.leaseTag == returned.leaseTag and SameCowWakeOffer(old.offer,returned.offer) and
          selectedHome == intent.offer.waitKey.homeId and sampledHead == nowHead and sampledHead == intent.ordinal and
          intent.shardId == old.shardId and intent.epoch == old.epoch and assigned.shardId == old.shardId and
          assigned.epoch == old.epoch and assigned.index == old.index and assigned.leaseTag != old.leaseTag and
          SameCowWakeOffer(assigned.offer,intent.offer) and assigned.consumed == intent.consumed and
          assigned.deadline == intent.deadline
    }
    enum def CowIntentDecision { enum pending; enum cancelled; enum awarded; }
    item def CowAdmissionPick {
        item intent : CowAdmissionIntent; attribute seat : Integer; attribute leaseTag : Integer;
        attribute returnSerial : Integer;
    }
    calc def SameCowAdmissionIntent {
        in item a : CowAdmissionIntent; in item b : CowAdmissionIntent; return : Boolean;
        a.shardId == b.shardId and a.epoch == b.epoch and a.ordinal == b.ordinal and
          SameCowWakeOffer(a.offer,b.offer) and a.consumed == b.consumed and a.deadline == b.deadline
    }
    calc def SameCowAdmissionPick {
        in item a : CowAdmissionPick; in item b : CowAdmissionPick; return : Boolean;
        SameCowAdmissionIntent(a.intent,b.intent) and a.seat == b.seat and a.leaseTag == b.leaseTag and
          a.returnSerial == b.returnSerial
    }
    calc def CowCancelWon {
        in item owner : CowJoinWaitKey; in item addressed : CowAdmissionIntent; in item msg : CowAdmissionIntent;
        in prior : CowIntentDecision; return : Boolean;
        SameCowJoinWait(owner,addressed.offer.waitKey) and SameCowAdmissionIntent(addressed,msg) and
          prior == CowIntentDecision::pending
    }
    calc def CowCanInstallAward {
        in item headPick : CowAdmissionPick; in item sample : CowAdmissionPick;
        in item stored : CowAdmissionPick; in cell : CowIntentDecision; return : Boolean;
        cell == CowIntentDecision::awarded and SameCowAdmissionPick(headPick,sample) and SameCowAdmissionPick(stored,sample)
    }
    calc def CowSkipCancelledHead {
        in item headPick : CowAdmissionPick; in item sample : CowAdmissionPick; in cell : CowIntentDecision;
        in fence : Integer; in afterHead : Integer; in afterSeat : Integer; in afterReturn : Integer;
        in keepLane : Boolean; return : Boolean;
        SameCowAdmissionPick(headPick,sample) and cell == CowIntentDecision::cancelled and
          sample.intent.ordinal >= 0 and sample.intent.ordinal < fence and afterHead == sample.intent.ordinal+1 and
          afterSeat == sample.seat and afterReturn == sample.returnSerial and keepLane == (afterHead < fence)
    }
    calc def CowAdmissionReturnBound {
        in lanes : Integer; in cursor : Integer; in targetLane : Integer; in olderAtHome : Integer;
        return : Integer;
        if lanes <= 0 or cursor < 0 or cursor >= lanes or targetLane < 0 or targetLane >= lanes or olderAtHome < 0
          ? -1 else (if cursor <= targetLane ? targetLane-cursor else lanes-cursor+targetLane)+1+olderAtHome*lanes
    }
    calc def CowWatchBindingAllowsPark {
        doc /* The shard owner acknowledges the exact registration before conditional
           park. A full roster leaves a new wait in admission. Existing arm, credit,
           backlog and recheck rules still apply. */
        in item w : CowTimerWatch; in item waiting : CowWakeOffer; in shard : Integer;
        in epoch : Integer; in width : Integer; in liveTag : Integer; in consumed : Integer;
        in ownerAck : Boolean; return : Boolean;
        ownerAck and SameCowWakeOffer(w.offer,waiting) and w.shardId == shard and w.epoch == epoch and
          w.index >= 0 and w.index < width and w.leaseTag == liveTag and w.deadline >= 0 and
          w.consumed == consumed
    }
    calc def CowWatchWorkDue {
        in item w : CowTimerWatch; in item waiting : CowWakeOffer; in item obs : CowTimerObservation;
        in visitedIndex : Integer; in liveTag : Integer; in scopeId : Integer;
        in sealTail : Integer; in rowPaid : Boolean; return : Boolean;
        CowTimerCanRun(obs,w.shardId,w.epoch) and SameCowWakeOffer(w.offer,waiting) and
          visitedIndex == w.index and liveTag == w.leaseTag and scopeId == w.offer.waitKey.scopeId and
          w.deadline <= obs.observedTime and sealTail >= 0 and
          w.consumed < sealTail + (if rowPaid ? 1 else 0)
    }
    calc def CowWatchProbeBound {
        doc /* Qualified shard quanta to visit target. Each probe advances the retained
           cursor and resets left to quota. Only a hot service unit may decrement left.
           A hot arrival alone cannot change either field. Invalid cuts return -1. */
        in width : Integer; in quota : Integer; in pos : Integer; in target : Integer;
        in left : Integer; return : Integer;
        if width <= 0 or quota < 0 or pos < 0 or pos >= width or target < 0 or
           target >= width or left < 0 or left > quota ? -1 else
          (if pos <= target ? target-pos else width-pos+target) * (quota+1) + left+1
    }
    calc def CowWatchQuantum {
        doc /* A qualified shard service either spends hot allowance or probes one index.
           A Ready probe includes an opportunity for one bounded home-help step. */
        in width : Integer; in quota : Integer; in pos : Integer; in left : Integer;
        in probing : Boolean; in afterPos : Integer; in afterLeft : Integer; return : Boolean;
        width > 0 and quota >= 0 and pos >= 0 and pos < width and left >= 0 and left <= quota and
          (if probing ? afterPos == (if pos+1 < width ? pos+1 else 0) and afterLeft == quota
           else left > 0 and afterPos == pos and afterLeft == left-1)
    }
    calc def CowWatchCanHelp {
        doc /* After strong CAS on the addressed seat, a successful adopter and
           anyone reading the same Ready descriptor help the original home slot. */
        in item w : CowTimerWatch; in item alarm : CowWakeAlarm; in liveTag : Integer;
        in liveIndex : Integer; in cellReady : Boolean; return : Boolean;
        cellReady and w.leaseTag == liveTag and w.index == liveIndex and
          w.shardId == alarm.shardId and w.epoch == alarm.incarnation and
          SameCowWakeOffer(w.offer,alarm.offer) and w.deadline == alarm.deadline and alarm.firing
    }
    calc def CowWakeBackupCovers {
        doc /* An admitted live alarm needs a path through the receiving shard. A callback
           that already owns this exact fired offer has completed the inbox handoff. */
        in item ticket : CowWakeOffer; in item alarm : CowWakeAlarm; return : Boolean;
        SameCowWakeOffer(ticket,alarm.offer) and alarm.deadline >= 0 and alarm.shardStarted and
          alarm.admitted and (alarm.firing or (alarm.live and
            CowTimerCanInspect(alarm.observation,alarm.shardId,alarm.incarnation)))
    }
    calc def SameCowHomeSlot {
        in item a : CowHomeSlot; in item b : CowHomeSlot; return : Boolean;
        SameCowWakeOffer(a.offer,b.offer) and a.ordinal == b.ordinal
    }
    calc def MayReserveCowHomeSlot {
        doc /* After eligibility and timer acceptance, publish one immutable home root binding this
           wait to the next ordinal, its reserved cell and one pending credit. A loser looks up the
           full binding. The reserved cell is discoverable but cannot dispatch an actor. */
        in item slot : CowHomeSlot; in item registered : CowWakeOffer; in item backup : CowWakeAlarm;
        in phase : CowWaitPhase;
        in consumedRevision : Integer; in offeredRevision : Integer;
        in priorOrdinal : Integer; in actualTail : Integer; return : Boolean;
        CowWakeBackupCovers(slot.offer,backup) and SameCowWakeOffer(slot.offer,registered) and
          MayClaimCowJoin(slot.offer.waitKey,registered.waitKey,phase) and consumedRevision < offeredRevision and
          priorOrdinal == -1 and slot.ordinal == actualTail and actualTail >= 0
    }
    calc def MayLinkCowHomeSlot {
        doc /* The successful tagged CAS makes the preinitialized occupant runnable at this FIFO
           position. Both helpers execute this same transition. No second tail or credit advance. */
        in item sample : CowHomeSlot; in item actual : CowHomeSlot; in phase : CowHomeSlotPhase;
        return : Boolean;
        SameCowHomeSlot(sample,actual) and phase == CowHomeSlotPhase::reserved
    }
    calc def MayAcceptCowHomeSlot {
        doc /* A helper may finish the worker-parker handoff even if the node was already dequeued. */
        in item sample : CowHomeSlot; in item actual : CowHomeSlot; in phase : CowHomeSlotPhase;
        in parkerCompleted : Boolean; return : Boolean;
        SameCowHomeSlot(sample,actual) and phase != CowHomeSlotPhase::reserved and parkerCompleted
    }
    calc def MayReuseCowHomeCell {
        in phase : CowHomeSlotPhase; in receiptRetained : Boolean;
        in oldOrdinal : Integer; in nextOrdinal : Integer; return : Boolean;
        phase == CowHomeSlotPhase::taken and receiptRetained and nextOrdinal > oldOrdinal
    }
    calc def CowPublicationFindsWait {
        doc /* Sampling a later generation after dispatch is legal. A publisher only owes
           a handoff for a wait that has yet to consume this particular work revision.
           A previously claimed eligible wait still needs its scheduler receipt. */
        in phase : CowWaitPhase; in consumed : Integer; in published : Integer; return : Boolean;
        consumed < published and (phase == CowWaitPhase::armed or phase == CowWaitPhase::parked or
          phase == CowWaitPhase::claimed)
    }
    calc def CowJoinReadyEntries {
        doc /* The home FIFO contains the activation only after enqueue. Retain a runnable
           after a bounded turn if real backlog remains. A parked wait occupies no runnable entry. */
        in phase : CowWaitPhase; return : Integer; if phase == CowWaitPhase::homeLinked ? 1 else 0
    }
    item def OwnerServiceWindow {
        doc /* Per logical home and phase, for the duration of this offer.
           reservedTicks sums disjoint residual slices of distinct created,
           initialized and rooted carriers. Credits back private delivery
           capacity. Existing waits and tickets retain their issuing identity. */
        attribute targetVisits : Integer; attribute reservedTicks : Integer;
        attribute worstVisitTicks : Integer; attribute deliveryCredits : Integer;
    }
    calc def OwnerVisitsFit {
        in item w : OwnerServiceWindow; in visits : Integer; return : Boolean;
        visits >= 0 and w.worstVisitTicks > 0 and visits <= w.targetVisits and
            visits*w.worstVisitTicks <= w.reservedTicks and visits <= w.deliveryCredits
    }

    action def RouteFiberWake {
        doc /* Carry the branch instance through a notification. A Gerbil Completion, an actor envelope and an explicitly fiber-backed wait have different delivery paths. This action preserves identity; the target still needs an owner turn. */
        in item target : BranchInstanceKey;
        out item runnable : BranchInstanceKey;
        bind target = runnable;
    }
    enum def FiberQueue { enum localLifo; enum homeGlobal; }
    calc def MayLatchPromptCut {
        doc /* One shared nursery producer owns its generation through join. A subscriber may cancel independently. Publish to a pre-reserved family cell before attempting a bounded ready hint. The branch owner still authenticates its own live wait at adoption. */
        in issued : Integer; in current : Integer; in scopeLive : Boolean; in cellEmpty : Boolean;
        return : Boolean;
        issued == current and scopeLive and cellEmpty
    }
    calc def RouteGambitFiber {
        doc /* The parked fiber-k supplies its immutable home scheduler on both routes. External callbacks have no local carrier. */
        in hasCarrier : Boolean; in carrierScheduler : Integer; in homeScheduler : Integer;
        return : FiberQueue;
        if hasCarrier and carrierScheduler == homeScheduler ? FiberQueue::localLifo else FiberQueue::homeGlobal
    }
    calc def MayClaimActorWait {
        doc /* Direct delivery requires a published payload on the issued reply cell. Mailbox delivery requires a selected protocol and request sequence. The branch actor checks its current wait and the row receipt on either route. */
        in caller : Integer; in owner : Integer; in authenticDelivery : Boolean;
        in currentWaitAndRow : Boolean; in permitLive : Boolean; in cancelled : Boolean;
        return : Boolean;
        caller == owner and authenticDelivery and currentWaitAndRow and permitLive and not cancelled
    }
    calc def GrantStructuredWorkers {
        doc /* Eight runnable host permits for this batch. One control permit services completions, row adoption and fair submission. Count a last-shard worker through return from its notification call, including a pending sequence publication or waiter signal. Parked IO and GPU waits return their host permits. */
        in active : Integer; in requested : Integer; in exclusiveStorage : Boolean;
        return : Boolean;
        exclusiveStorage and active >= 0 and requested > 0 and active + requested <= 7
    }
    item def WorkerAppointment {
        doc /* One nonpreemptible borrowed-worker task on a particular actor wait. The coalescer derives release and latest finish from the issued service offer. */
        attribute releaseTurn : Integer; attribute cost : Integer; attribute latestFinish : Integer;
    }
    calc def HasSharedWorkerAndWriter {
        doc /* Reserve one control permit, a bounded per-stream writer turn and a worker shared by the two actor chains. otherLeases includes older unjoined crews. A prior tokenizer appointment on the shared worker is charged in PlaceOneWorker. */
        in otherLeases : Integer; in writerReserved : Boolean; return : Boolean;
        otherLeases >= 0 and writerReserved and GrantStructuredWorkers(otherLeases+1,1,true)
    }
    calc def PlaceOneWorker {
        doc /* Half-open intervals. The caller has one actual worker after charging the control permit and other live scopes. A prior tokenizer reservation occupies this worker from busyStart through busyEnd exclusive. Return -1 on refusal. */
        in ready : Integer; in item job : WorkerAppointment; in busyStart : Integer; in busyEnd : Integer; return : Integer;
        attribute start : Integer = if ready >= job.releaseTurn ? ready else job.releaseTurn;
        attribute finish : Integer = if start+job.cost <= busyStart or start >= busyEnd ? start+job.cost else busyEnd+job.cost;
        if ready < 0 or job.cost <= 0 or job.releaseTurn < 0 or busyStart < 0 or busyEnd <= busyStart or finish > job.latestFinish ? -1 else finish
    }
    item def SyntaxSubscription {
        doc /* An independently owned producer occupies (slot, epoch). Every attach allocates a new serial even if the same program wait reattaches to that producer. */
        attribute slot : Integer; attribute epoch : Integer; attribute serial : Integer;
    }
    calc def OwnsSyntaxSubscription {
        in item reply : SyntaxSubscription; in item pending : SyntaxSubscription; in currentRowWait : Boolean;
        return : Boolean;
        currentRowWait and reply.slot == pending.slot and reply.epoch == pending.epoch and reply.serial == pending.serial
    }
    calc def RecycleSyntaxSlot {
        in subscribers : Integer; in originalScopeExited : Boolean; return : Boolean;
        subscribers == 0 and originalScopeExited
    }
    calc def GrantMaskCrew {
        doc /* The row-owned caller participates as worker zero and joins its helpers. Reserve the requested width through physical exit. Control scans and FIFO retirement have an independent owner. */
        in active : Integer; in width : Integer; in ranges : Integer; in isolated : Boolean; in independentControl : Boolean;
        return : Boolean;
        width <= ranges and independentControl and GrantStructuredWorkers(active,width,isolated)
    }
    calc def JoinedPreviousCrew {
        doc /* The held original nursery scope owns the reservation until physical exit of its last participant and acknowledgement of its join. A receipt stays latched across owner and writer turns. */
        in originalScope : Integer; in reportedScope : Integer; in sameOriginalRow : Boolean;
        in allExited : Boolean; in joinAcknowledged : Boolean; return : Boolean;
        originalScope == reportedScope and sameOriginalRow and allExited and joinAcknowledged
    }
    item def MaskCrewCost {
        doc /* Bounds for this width. Each of three ordered, single-range claims covers its traversal, stores, release and opportunity to claim again while work remains. The elected final notifier can exit later. */
        attribute width : Integer; attribute dispatchDelay : Integer;
        attribute firstRange : Integer; attribute secondRange : Integer; attribute thirdRange : Integer;
    }
    calc def ThreeRangeTime {
        in item cost : MaskCrewCost; return : Integer;
        attribute a : Integer = cost.firstRange; attribute b : Integer = cost.secondRange; attribute c : Integer = cost.thirdRange;
        attribute firstDone : Integer = if a <= b ? a else b;
        attribute lastPair : Integer = if a >= b ? a else b;
        if cost.dispatchDelay < 0 or a < 0 or b < 0 or c < 0 ? -1
        else if cost.width == 1 ? cost.dispatchDelay+a+b+c
        else if cost.width == 2 ? cost.dispatchDelay+(if lastPair >= firstDone+c ? lastPair else firstDone+c)
        else if cost.width == 3 ? cost.dispatchDelay+(if lastPair >= c ? lastPair else c) else -1
    }
    calc def CanDropTokenizerScope {
        doc /* One retain covers a row's mask nursery and its selected-token reviewer. Cancellation ends publication authority. A detached child keeps its permit and byte borrow until its matching completion. */
        in ownerFinished : Boolean; in pendingShards : Integer; in reviewerBorrowing : Boolean;
        return : Boolean;
        ownerFinished and pendingShards == 0 and not reviewerBorrowing
    }
    item def MaskCellLease {
        doc /* Stable storage shared by one issued row's disjoint shard slices and its completion word. Reallocation at the same address increments the epoch after all borrowers retire. */
        attribute addressId : Integer; attribute epoch : Integer;
    }
    calc def SameMaskCell {
        in item issued : MaskCellLease; in item current : MaskCellLease; return : Boolean;
        issued.addressId == current.addressId and issued.epoch == current.epoch
    }
    calc def MayRecycleMaskCell {
        doc /* Detach cancels adoption. Hold the original word and slices until the last writer's RMW, every host reader and every original device ticket have retired. */
        in detached : Boolean; in outstandingWriters : Integer; in hostReaders : Integer; in deviceTickets : Integer;
        return : Boolean;
        detached and outstandingWriters == 0 and hostReaders == 0 and deviceTickets == 0
    }
    calc def CollectStoredResult {
        doc /* A consumed hint and the independent reserved scan turn each initiate an acquire read of both admitted row cells. Run the timed scan without waiting on channel receive or producer progress. The caller checks the current binding before using the complete result. */
        in hintTaken : Boolean; in controlTurn : Integer; in reservedScanTurn : Integer; in durableRowComplete : Boolean;
        return : Boolean;
        (hintTaken or (controlTurn == reservedScanTurn and VisitStructuredGate(controlTurn,2,true))) and durableRowComplete
    }
    calc def CanReadHint {
        doc /* Open, compiled Gerbil capacity-one ring with decoded head position. A successful producer tail CAS precedes the sequence publication seen here. */
        in head : Integer; in slotSeq : Integer; return : Boolean;
        head >= 0 and slotSeq == 2*head+1
    }
    calc def HintOfferFull {
        in tail : Integer; in slotSeq : Integer; return : Boolean;
        tail >= 0 and slotSeq >= 0 and slotSeq < 2*tail
    }
    calc def VisitStructuredGate {
        doc /* A sufficient scheduler for the isolated batch cycles through worker admission, worker return, mask collection, submission, fence, retirement, owner verdict and IO. Readiness persists until service. Each visit is nonblocking. */
        in controlTurn : Integer; in gateIndex : Integer; in latchedReady : Boolean;
        return : Boolean;
        controlTurn >= 0 and gateIndex >= 0 and gateIndex < 8 and controlTurn % 8 == gateIndex and latchedReady
    }
    calc def VisitStreamWriter {
        doc /* For this two-stream batch the control actor alternates the two connections on its IO turn. A blocked writer yields without taking the other connection's turn. */
        in controlTurn : Integer; in row : Integer;
        return : Boolean;
        VisitStructuredGate(controlTurn,7,true) and
            ((row == 0 and controlTurn % 16 == 7) or (row == 1 and controlTurn % 16 == 15))
    }
    calc def NextServiceTurn {
        doc /* First inclusive control turn on a persistent ready cell. Inputs are nonnegative turn indices on the uniform calendar used by the executable witness. A completed turn publishes by the next boundary. */
        in readyTurn : Integer; in gateIndex : Integer; in rotation : Integer;
        return : Integer;
        readyTurn + (gateIndex + rotation - readyTurn % rotation) % rotation
    }
    calc def PreviousServiceTurn {
        doc /* Invert an inclusive visit on a uniform clock. Completion has a one-turn tail and issue starts on the reserved turn. A negative result means no visit fits. */
        in due : Integer; in phase : Integer; in rotation : Integer; in tail : Integer; return : Integer;
        if rotation <= 0 or phase < 0 or phase >= rotation or tail < 0 or due < phase+tail ? -1
        else due-tail-((due-tail-phase) % rotation)
    }
    calc def CanInspectCohortReceipt {
        doc /* Reserve bounded owner work even if the pair fails its final check and the same turn commits B alone. The mandatory solo path already has a separate permit and entry. */
        in limit : Integer; in prior : Integer; in lookup : Integer; in guardCost : Integer;
        in pairChoice : Integer; in soloChoice : Integer; return : Boolean;
        prior >= 0 and lookup >= 0 and guardCost >= 0 and pairChoice >= 0 and soloChoice >= 0 and
        prior+lookup+guardCost+pairChoice <= limit and prior+lookup+guardCost+soloChoice <= limit
    }
    calc def ControlTurnBudget {
        doc /* Nonnegative certified bounds. Include carrier dispatch and GC delay, bounded inspection of admitted work, and remaining inline work until yield. */
        in dispatchTime : Integer; in maxInspections : Integer; in perInspection : Integer; in body : Integer;
        return : Integer;
        dispatchTime + maxInspections*perInspection + body
    }
    calc def VisitRowOwner {
        doc /* One verdict owner can use the control permit at gate six. Alternate the two actors even when the other row stays ready. The grant covers actual owner execution. */
        in controlTurn : Integer; in row : Integer;
        return : Boolean;
        VisitStructuredGate(controlTurn,6,true) and
            ((row == 0 and controlTurn % 16 == 6) or (row == 1 and controlTurn % 16 == 14))
    }
    calc def CanSpendOwnerTurn {
        doc /* C62 live modal region on the logical tc executing this serialized actor. The caller separately matches the entire wait and timing receipt. Planner publication grants no branch capability. */
        in liveRegion : Boolean; in ownerTc : Integer; in callerTc : Integer;
        in currentLiveWait : Boolean; return : Boolean;
        liveRegion and ownerTc == callerTc and currentLiveWait
    }
    calc def CanLandFamilyNotice {
        doc /* A C63 parallel context may carry marks and tail handlers to a clean replay worker. Its prompt stack stays local. After notice delivery the landing actor checks its logical tc, complete current row/wait and own one-shot. */
        in currentActor : Integer; in ownerActor : Integer; in callerTc : Integer; in ownerTc : Integer;
        in authentic : Boolean; in currentRowWait : Boolean; in regionLive : Boolean; in oneShotLive : Boolean;
        in cancelled : Boolean; return : Boolean;
        CanSpendOwnerTurn(regionLive,ownerTc,callerTc,currentRowWait) and
            MayClaimActorWait(currentActor,ownerActor,authentic,currentRowWait,oneShotLive,cancelled)
    }
    calc def NurseryRefillAllowed {
        doc /* Phase C49 Theorem 1 (NurseryCasCloseContinuableFinallyAndParkerSeqRefinement): non-zero refill CAS succeeds iff active > 0. Once active == 0 (teardown complete), refill is strictly absorbing and spawns zero orphans. */
        in active : Integer; in delta : Integer;
        return : Boolean;
        active > 0 and delta > 0
    }
    calc def ActorNurseryCancelZeroOrphans {
        doc /* Unified N:M ActorNursery teardown: cancellation drains every sibling in ActorNursery-tgroup (survivingThreads == 0), reclaims off-heap COW slabs (liveSlabsAfter == 0), and keeps in-flight device pins intact until fence retirement (GambitActorHandoff.suspend_or_unwind_with_kernel_in_flight). */
        in cancelled : Boolean; in survivingThreads : Integer; in liveSlabsAfter : Integer; in devicePinsPreserved : Boolean;
        return : Boolean;
        cancelled and survivingThreads == 0 and liveSlabsAfter == 0 and devicePinsPreserved
    }
    calc def DirectReplyCompletionSafe {
        doc /* Zero-hop DirectReplyPeer actor-call / actor-call-async ABA late-reply safety: a reply settles the caller's Completion iff protocol and seqno match and the Completion has not been abandoned via completion-try-abandon!, while SRFI-226 actor-context marks survive cross-processor suspension. */
        in protocolMatch : Boolean; in seqnoMatch : Boolean; in abandoned : Boolean; in actorContextPreserved : Boolean;
        return : Boolean;
        protocolMatch and seqnoMatch and not abandoned and actorContextPreserved
    }

    calc def MayIssueReadWindow {
        doc /* The serialized home owns the saved continuation and its timer epoch.
           The booked issue turn includes bounded carrier and owner service. */
        in visibleAt : Integer; in dispatchBound : Integer; in issueAt : Integer;
        in currentTurn : Integer; in coldBound : Integer; in readyBy : Integer;
        in savedEpoch : Integer; in liveEpoch : Integer; in booked : Boolean;
        in currentRead : Boolean; return : Boolean;
        visibleAt >= 0 and dispatchBound >= 0 and coldBound >= 0 and
            visibleAt + dispatchBound <= issueAt and issueAt == currentTurn and
            issueAt + coldBound <= readyBy and savedEpoch >= 0 and savedEpoch == liveEpoch
            and booked and currentRead
    }
}
