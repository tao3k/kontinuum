// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package C4ContextClause {
    private import ScalarValues::*;
    private import GraphIrSnapshots::*;
    private import GraphKv::CanResumeC4Prefix;
    private import InheritedQuery::*;
    private import GraphKvCachePolicy::*;
    private import GraphKv::SlotEditPageKind;

    calc def BeyondPrefixGraphKvBoundary {
        doc /* Verifies Marlin dual-digest/DE01/ATMS KV admission, ModelSpec
           non-prefix attention gating (denseCausal, localWindow, dagCertified),
           and cross-plane Epoch CAS / Structural Semantic Router / Zombie-KV
           custody boundaries without duplicating Lean algebra. */
        return : Boolean;
        GraphKvCachePolicy::MarlinEvidenceKvAdmitted(true,true,false,false,false,true,true,false) and
            not GraphKvCachePolicy::MarlinEvidenceKvAdmitted(true,true,true,false,false,true,true,false) and
            not GraphKvCachePolicy::MarlinEvidenceKvAdmitted(true,true,false,true,true,true,true,false) and
            not GraphKvCachePolicy::MarlinEvidenceKvAdmitted(true,true,false,true,false,false,true,false) and
            not GraphKvCachePolicy::MarlinEvidenceKvAdmitted(true,true,false,true,false,true,false,false) and
            not GraphKvCachePolicy::MarlinEvidenceKvAdmitted(true,true,false,true,false,true,true,true) and
            not GraphKvCachePolicy::NonPrefixKvAdmitted(0,true,0,2,50,true,true) and
            GraphKvCachePolicy::NonPrefixKvAdmitted(1,true,4,2,7,true,true) and
            not GraphKvCachePolicy::NonPrefixKvAdmitted(1,true,4,2,6,true,true) and
            GraphKvCachePolicy::NonPrefixKvAdmitted(2,true,0,2,50,true,true) and
            not GraphKvCachePolicy::NonPrefixKvAdmitted(2,false,0,2,50,true,true) and
            GraphKvEpochAndRouter::UnifiedSystemBoundary()
    }

    calc def BatchedReturnWithSharedPrefix {
        doc /* Pool 4 can settle multiple exclusive leases while a continuation
           still keeps its shared directory. The last directory release transfers
           leaf holds to the arena. An independently pinned leaf remains live. */
        return : Boolean;
        item cmd : MetalRetirement::MetalSubmissionKey {
            attribute :>> queueInstance = 9; attribute :>> slotId = 0; attribute :>> submitEpoch = 41; }
        item reused : MetalRetirement::MetalSubmissionKey {
            attribute :>> queueInstance = 9; attribute :>> slotId = 0; attribute :>> submitEpoch = 42; }
        attribute pin = MetalRetirement::MayShareDirectoryPin(cmd,cmd,true,true);
        pin and not MetalRetirement::MayShareDirectoryPin(cmd,reused,true,true) and
            not MetalRetirement::MayShareDirectoryPin(cmd,cmd,false,true) and
            RegionAdmission::FitsRetirementPrefix(3,7,2,9,true,true) and
            RegionAdmission::FitsRetirementPrefix(1,3,2,9,true,true) and
            not RegionAdmission::FitsRetirementPrefix(4,9,2,9,true,true) and
            not RegionAdmission::FitsRetirementPrefix(3,7,2,9,true,false) and
            not EditKvPages::MayWriteSlabInPlace(true,1,true) and EditKvPages::MayWriteSlabInPlace(false,1,true) and
            not EditKvPages::MayDetachDirectoryPages(true,true,0,1,0) and
            not EditKvPages::MayDetachDirectoryPages(true,true,0,0,1) and
            EditKvPages::MayDetachDirectoryPages(true,true,0,0,0)
    }

    calc def ParkedAdmissionUnderHotCarrier {
        doc /* The original record remains held at the native owner. Attach the
           protected home FIFO dispatch to the finite two-queue merge turn. */
        return : Boolean;
        ThreadActorWake::CanParkPoolReceiver(true,true,true,7,7,false,false,false) and
            not ThreadActorWake::CanParkPoolReceiver(true,true,true,7,7,true,false,false) and
            not ThreadActorWake::CanParkPoolReceiver(true,true,true,7,7,false,true,false) and
            not ThreadActorWake::CanParkPoolReceiver(true,true,true,7,7,false,false,true) and
            not ThreadActorWake::CanParkPoolReceiver(true,true,true,7,8,false,false,false) and
            not ThreadActorWake::CanParkPoolReceiver(true,true,false,7,7,false,false,false) and
            ThreadActorWake::ClaimPoolActivation(true,8,8,false,true) and
            not ThreadActorWake::ClaimPoolActivation(true,8,7,false,true) and
            not ThreadActorWake::ClaimPoolActivation(true,8,8,true,true) and
            ThreadActorWake::RouteGambitFiber(false,0,5) == ThreadActorWake::FiberQueue::homeGlobal and
            ThreadActorWake::HomeGlobalDispatchTicks(31,0) == 1 and
            ThreadActorWake::HomeGlobalDispatchTicks(0,2) == 96 and
            RegionAdmission::TwoLaneFreshVisitBound(0) == 2
    }

    calc def TwoNativeQueuesOnePool {
        return : Boolean;
        item cold : MetalRetirement::ReceiptRow {
            item :>> command { attribute :>> queueInstance = 9; attribute :>> slotId = 0; attribute :>> submitEpoch = 41; }
            attribute :>> ordinal = 0; attribute :>> maskVersion = 5; attribute :>> attempt = 1; }
        item hot : MetalRetirement::ReceiptRow {
            item :>> command { attribute :>> queueInstance = 10; attribute :>> slotId = 0; attribute :>> submitEpoch = 41; }
            attribute :>> ordinal = 0; attribute :>> maskVersion = 5; attribute :>> attempt = 1; }
        item owner : ThreadActorWake::PoolActivation { attribute :>> pool = 4; attribute :>> actorId = 12;
            attribute :>> incarnation = 4; attribute :>> endpoint = 71; }
        item parent : RegionAdmission::PublicationStamp { attribute :>> revision = 3; attribute :>> descriptor = 71; }
        item next : RegionAdmission::PublicationStamp { attribute :>> revision = 4; attribute :>> descriptor = 100; }
        attribute auth = ThreadActorWake::MayRunPoolTurn(true,owner,owner);
        attribute localReady = MetalRetirement::CanExportNextDrained(true,true,cold,cold,9,0,1);
        attribute hotTurn = RegionAdmission::OtherReceiptLane(0);
        attribute coldTurn = RegionAdmission::OtherReceiptLane(hotTurn);
        attribute imported = RegionAdmission::CanCommitMergeVisit(auth,2,2,coldTurn,0,0,0,false,localReady);
        localReady and not MetalRetirement::CanExportNextDrained(true,true,cold,hot,9,0,1) and
            RegionAdmission::CanCommitMergeVisit(auth,0,0,0,0,0,0,true,false) and
            RegionAdmission::CanCommitMergeVisit(auth,1,1,hotTurn,1,0,0,false,
                MetalRetirement::CanExportNextDrained(true,true,hot,hot,10,0,1)) and
            imported and not RegionAdmission::CanCommitMergeVisit(auth,3,2,coldTurn,0,0,0,false,localReady) and
            not RegionAdmission::CanCommitMergeVisit(auth,2,2,coldTurn,1,0,0,false,true) and
            RegionAdmission::CanSponsorPoolDraft(auth,imported,parent,parent) and
            not RegionAdmission::CanSponsorPoolDraft(auth,imported,parent,next) and
            not RegionAdmission::CanSponsorPoolDraft(auth,false,parent,parent) and
            RegionAdmission::TwoLaneFreshVisitBound(0) == 2 and RegionAdmission::TwoLaneFreshVisitBound(2) == 6 and
            RegionAdmission::RetirementPublicationBound(0,true) == 2
    }

    calc def MultipleReadyRetirements {
        doc /* Older A and B precede cold serial 2. A late native drain appends in
           the same pool namespace. The previous two-snapshot owner CAS still gates each write. */
        return : Boolean;
        attribute a : Integer = MetalRetirement::FirstReadyOrdinal(true,true,0,37);
        attribute b : Integer = MetalRetirement::FirstReadyOrdinal(true,true,0,a);
        attribute cold : Integer = MetalRetirement::FirstReadyOrdinal(true,true,0,b);
        attribute late : Integer = MetalRetirement::FirstReadyOrdinal(true,true,0,cold);
        MetalRetirement::FirstReadyOrdinal(true,true,cold,late) == cold and
            MetalRetirement::FirstReadyOrdinal(true,false,0,late) == 0 and
            RegionAdmission::OldestReadyOriginal(true,a,(b,cold,late,a)) and
            RegionAdmission::OldestReadyOriginal(true,b,(cold,late,b)) and
            RegionAdmission::OldestReadyOriginal(true,cold,(late,cold)) and
            not RegionAdmission::OldestReadyOriginal(true,late,(late,cold)) and
            not RegionAdmission::OldestReadyOriginal(false,cold,(late,cold)) and
            RegionAdmission::RetirementRankFits(3,4,4) and
            not RegionAdmission::RetirementRankFits(4,4,4) and
            RegionAdmission::RetirementPublicationBound(2,false) == 3 and
            RegionAdmission::RetirementPublicationBound(2,true) == 4
    }

    calc def HotWriterRetiresColdTicket {
        return : Boolean;
        item cold : GraphKv::IssuedPageLease {
            item :>> issuer { attribute :>> pool = 4; attribute :>> actorId = 12; attribute :>> incarnation = 3; }
            attribute :>> serial = 2; attribute :>> ticketBinding = 81; }
        item owner : ThreadActorWake::PoolActivation { attribute :>> pool = 4; attribute :>> actorId = 12;
            attribute :>> incarnation = 4; attribute :>> endpoint = 71; }
        item cut : RegionAdmission::PublicationStamp { attribute :>> revision = 3; attribute :>> descriptor = 71; }
        item hot : RegionAdmission::PublicationStamp { attribute :>> revision = 4; attribute :>> descriptor = 100; }
        item paid : RegionAdmission::PublicationStamp { attribute :>> revision = 5; attribute :>> descriptor = 42; }
        attribute allowed : Boolean = ThreadActorWake::MayRunPoolTurn(true,owner,owner);
        attribute nativeReady : Boolean = MetalRetirement::CanReadForSettlement(true,true);
        attribute pre = RegionAdmission::SelectPoolWrite(true,0);
        attribute post = RegionAdmission::SelectPoolWrite(true,GraphKv::RetireAfterRestart(4,nativeReady,cold,cold,true,false));
        attribute handled = RegionAdmission::SelectPoolWrite(true,GraphKv::RetireAfterRestart(4,nativeReady,cold,cold,false,true));
        attribute firstCas : Boolean = RegionAdmission::CanInstallChild(allowed,owner,owner,cut,cut,hot);
        attribute staleCas : Boolean = RegionAdmission::CanInstallChild(allowed,owner,owner,cut,hot,paid);
        attribute freshCas : Boolean = RegionAdmission::CanInstallChild(allowed,owner,owner,hot,hot,paid);
        pre == RegionAdmission::PoolWriteChoice::requested and
            post == RegionAdmission::PoolWriteChoice::retireOriginal and handled == pre and
            RegionAdmission::CanPublishPoolChoice(pre,pre,cut,cut,firstCas) and
            not RegionAdmission::CanPublishPoolChoice(post,post,cut,cut,staleCas) and
            not RegionAdmission::CanPublishPoolChoice(pre,pre,cut,hot,freshCas) and
            not RegionAdmission::CanPublishPoolChoice(post,pre,hot,hot,freshCas) and
            not RegionAdmission::CanPublishPoolChoice(RegionAdmission::SelectPoolWrite(false,0),pre,hot,hot,freshCas) and
            RegionAdmission::CanPublishPoolChoice(post,post,hot,hot,freshCas)
    }

    calc def LostMetalReceipt {
        doc /* Cold ticket 2. The actor loses its only hint before settling. A successor scans the
           acquired pool inventory by original issuer. The native slot may already serve epoch 42.
           The collector consults the published pool root even when the CAS acknowledgement is lost. */
        return : Boolean;
        item original : GraphKv::IssuedPageLease {
            item :>> issuer { attribute :>> pool = 4; attribute :>> actorId = 12; attribute :>> incarnation = 3; }
            attribute :>> serial = 2; attribute :>> ticketBinding = 81; }
        item newIssue : GraphKv::IssuedPageLease {
            item :>> issuer { attribute :>> pool = 4; attribute :>> actorId = 12; attribute :>> incarnation = 4; }
            attribute :>> serial = 2; attribute :>> ticketBinding = 81; }
        item submitted : MetalRetirement::ReceiptRow {
            item :>> command { attribute :>> queueInstance = 9; attribute :>> slotId = 0; attribute :>> submitEpoch = 41; }
            attribute :>> ordinal = 0; attribute :>> maskVersion = 5; attribute :>> attempt = 1; }
        item rebound : MetalRetirement::ReceiptRow {
            item :>> command { attribute :>> queueInstance = 9; attribute :>> slotId = 0; attribute :>> submitEpoch = 42; }
            attribute :>> ordinal = 0; attribute :>> maskVersion = 5; attribute :>> attempt = 1; }
        attribute cell : Boolean = MetalRetirement::ReserveReceipt(true,true,true);
        attribute captured : Boolean = MetalRetirement::SealReceipt(cell,submitted,submitted,MetalRetirement::CommandObservation::succeeded);
        attribute ready : Boolean = MetalRetirement::CanReadForSettlement(captured,true);
        cell and not MetalRetirement::ReserveReceipt(true,true,false) and captured and ready and
            MetalRetirement::SealReceipt(cell,submitted,submitted,MetalRetirement::CommandObservation::failed) and
            not MetalRetirement::SealReceipt(cell,submitted,submitted,MetalRetirement::CommandObservation::running) and
            not MetalRetirement::SealReceipt(cell,submitted,rebound,MetalRetirement::CommandObservation::succeeded) and
            not MetalRetirement::CanReadForSettlement(captured,false) and
            GraphKv::RetireAfterRestart(4,ready,original,original,true,false) == 1 and
            not GraphKv::CanForgetOriginalReceipt(4,ready,original,original,true,false) and
            not GraphKv::CanForgetOriginalReceipt(4,false,original,original,false,true) and
            not GraphKv::CanForgetOriginalReceipt(4,ready,original,newIssue,false,true) and
            GraphKv::CanForgetOriginalReceipt(4,ready,original,original,false,true)
    }

    calc def PoolIssuerRestart {
        return : Boolean;
        item old : ThreadActorWake::PoolActivation { attribute :>> pool = 4; attribute :>> actorId = 12;
            attribute :>> incarnation = 3; attribute :>> endpoint = 70; }
        item replacement : ThreadActorWake::PoolActivation { attribute :>> pool = 4; attribute :>> actorId = 12;
            attribute :>> incarnation = 4; attribute :>> endpoint = 71; }
        item contender : ThreadActorWake::PoolActivation { attribute :>> pool = 4; attribute :>> actorId = 12;
            attribute :>> incarnation = 4; attribute :>> endpoint = 72; }
        item parent : RegionAdmission::PublicationStamp { attribute :>> revision = 2; attribute :>> descriptor = 2; }
        item installed : RegionAdmission::PublicationStamp { attribute :>> revision = 3; attribute :>> descriptor = 5; }
        item otherChild : RegionAdmission::PublicationStamp { attribute :>> revision = 3; attribute :>> descriptor = 6; }
        item original : GraphKv::IssuedPageLease {
            item :>> issuer { attribute :>> pool = 4; attribute :>> actorId = 12; attribute :>> incarnation = 3; }
            attribute :>> serial = 2; attribute :>> ticketBinding = 81; }
        item rebadged : GraphKv::IssuedPageLease {
            item :>> issuer { attribute :>> pool = 4; attribute :>> actorId = 12; attribute :>> incarnation = 4; }
            attribute :>> serial = 2; attribute :>> ticketBinding = 81; }
        attribute canReplace : Boolean = ThreadActorWake::MayPrepareReplacement(true,4,old,old,replacement);
        RegionAdmission::CanInstallReplacement(canReplace,parent,parent,installed,91,91) and
            not RegionAdmission::CanInstallReplacement(canReplace,parent,parent,installed,91,92) and
            not ThreadActorWake::MayPrepareReplacement(false,4,old,old,replacement) and
            not ThreadActorWake::MayPrepareReplacement(true,4,old,replacement,contender) and
            not RegionAdmission::CanInstallReplacement(canReplace,parent,installed,otherChild,91,91) and
            ThreadActorWake::MayRunPoolTurn(true,replacement,replacement) and
            not ThreadActorWake::MayRunPoolTurn(true,old,replacement) and
            not ThreadActorWake::MayRunPoolTurn(true,contender,replacement) and
            GraphKv::RetireAfterRestart(4,true,original,original,true,false) == 1 and
            GraphKv::RetireAfterRestart(4,true,original,original,false,true) == 2 and
            GraphKv::RetireAfterRestart(4,true,original,rebadged,true,false) == 0 and
            GraphKv::RetireAfterRestart(4,false,original,original,true,false) == 0
    }

    calc def TwoCarrierPageReturn {
        doc /* One original retirement publishes the second page. Both carriers
           read the funded parent. Swap owner mailbox order to choose either child.
           Re-read the authoritative stamp again if the failure reply was delayed. */
        return : Boolean;
        item owner : ThreadActorWake::PoolIssuer { attribute :>> pool = 4;
            attribute :>> actorId = 12; attribute :>> incarnation = 3; }
        item previousOwner : ThreadActorWake::PoolIssuer { attribute :>> pool = 4;
            attribute :>> actorId = 12; attribute :>> incarnation = 2; }
        item funded : RegionAdmission::PublicationStamp { attribute :>> revision = 1; attribute :>> descriptor = 1; }
        item a : RegionAdmission::PublicationStamp { attribute :>> revision = 2; attribute :>> descriptor = 2; }
        item b : RegionAdmission::PublicationStamp { attribute :>> revision = 2; attribute :>> descriptor = 3; }
        item later : RegionAdmission::PublicationStamp { attribute :>> revision = 3; attribute :>> descriptor = 4; }
        attribute authorized : Boolean = ThreadActorWake::MayPublishPool(true,owner,owner);
        not ThreadActorWake::MayPublishPool(false,owner,owner) and
            not ThreadActorWake::MayPublishPool(true,previousOwner,owner) and
            RegionAdmission::CanInstallChild(authorized,owner,owner,funded,funded,a) and
            RegionAdmission::CanInstallChild(authorized,owner,owner,funded,funded,b) and
            not RegionAdmission::CanInstallChild(authorized,owner,owner,funded,a,b) and
            not RegionAdmission::CanInstallChild(authorized,owner,owner,funded,b,a) and
            not RegionAdmission::CanInstallChild(authorized,owner,previousOwner,funded,funded,a) and
            not RegionAdmission::SameStamp(a,b) and
            RegionAdmission::CanInstallChild(authorized,owner,owner,a,a,later) and
            not RegionAdmission::CanInstallChild(authorized,owner,owner,b,a,later)
    }

    calc def PhaseShardService {
        doc /* Eight-token slabs. One old two-page prefill and a hot home that
           remains ready. Check the exact edit reservation, the one-page return
           race and a service withdrawal with an outstanding owner wait. */
        return : Boolean;
        item onePage : RegionAdmission::ShardResources {
            attribute :>> host = 6; attribute :>> device = 10;
            attribute :>> slots = 3; attribute :>> pages = 1; }
        item twoPages : RegionAdmission::ShardResources {
            attribute :>> host = 6; attribute :>> device = 10;
            attribute :>> slots = 3; attribute :>> pages = 2; }
        item cpuOnly : RegionAdmission::ShardResources {
            attribute :>> host = 1; attribute :>> device = 0;
            attribute :>> slots = 0; attribute :>> pages = 0; }
        item chunk : RegionAdmission::ShardResources {
            attribute :>> host = 2; attribute :>> device = 5;
            attribute :>> slots = 1; attribute :>> pages = 2; }
        item decodeSlack : RegionAdmission::ShardResources {
            attribute :>> host = 1; attribute :>> device = 2;
            attribute :>> slots = 1; attribute :>> pages = 0; }
        item openPage : RegionAdmission::ShardResources {
            attribute :>> host = 1; attribute :>> device = 2;
            attribute :>> slots = 1; attribute :>> pages = 1; }
        item delivery : RegionAdmission::ShardResources {
            attribute :>> host = 1; attribute :>> device = 0;
            attribute :>> slots = 0; attribute :>> pages = 0; }
        item retiring : ThreadActorWake::SurvivingCarrier {
            attribute :>> committed = true; attribute :>> retiring = true;
            attribute :>> certifiedHomes = (10,20); }
        item survivor : ThreadActorWake::SurvivingCarrier {
            attribute :>> committed = true; attribute :>> retiring = false;
            attribute :>> certifiedHomes = (20); }
        EditKvPages::CanReserveEditWindow(7,8,8,1,2,true,2) and
            not EditKvPages::CanReserveEditWindow(7,8,8,1,2,true,1) and
            EditKvPages::CanReserveEditWindow(7,1,8,1,1,false,0) and
            not EditKvPages::CanReserveEditWindow(8,1,8,1,2,false,0) and
            not RegionAdmission::ShardHeadFits(onePage,chunk,true,true,2) and
            not RegionAdmission::ShardHeadFits(onePage,openPage,true,false,2) and
            RegionAdmission::ShardHeadFits(onePage,decodeSlack,true,false,2) and
            RegionAdmission::ShardHeadFits(twoPages,chunk,true,true,2) and
            RegionAdmission::ShardHeadFits(cpuOnly,delivery,true,false,2) and
            not RegionAdmission::ShardHeadFits(cpuOnly,delivery,false,false,2) and
            not ThreadActorWake::ColdVisitDue(1,1) and ThreadActorWake::ColdVisitDue(1,2) and
            not ThreadActorWake::MayWithdrawCarriers(true,(20),retiring) and
            ThreadActorWake::MayWithdrawCarriers(true,(20),(retiring,survivor)) and
            not ThreadActorWake::MayWithdrawCarriers(false,(20),survivor)
    }

    calc def ElasticRegionService {
        doc /* Different measurements for successive phases of one logical home.
           A carrier announcement only contributes after the SMP resize commit.
           Incarnations and prepared output cells survive a service reduction. */
        return : Boolean;
        item partialRoster : ThreadActorWake::OwnerServiceWindow {
            attribute :>> targetVisits = 200; attribute :>> reservedTicks = 12;
            attribute :>> worstVisitTicks = 3; attribute :>> deliveryCredits = 40; }
        item grown : ThreadActorWake::OwnerServiceWindow {
            attribute :>> targetVisits = 200; attribute :>> reservedTicks = 24;
            attribute :>> worstVisitTicks = 3; attribute :>> deliveryCredits = 40; }
        item backpressured : ThreadActorWake::OwnerServiceWindow {
            attribute :>> targetVisits = 200; attribute :>> reservedTicks = 24;
            attribute :>> worstVisitTicks = 3; attribute :>> deliveryCredits = 0; }
        item later : ThreadActorWake::OwnerServiceWindow {
            attribute :>> targetVisits = 200; attribute :>> reservedTicks = 12;
            attribute :>> worstVisitTicks = 6; attribute :>> deliveryCredits = 40; }
        ThreadActorWake::OwnerVisitsFit(partialRoster,4) and not ThreadActorWake::OwnerVisitsFit(partialRoster,5) and
            ThreadActorWake::OwnerVisitsFit(grown,8) and not ThreadActorWake::OwnerVisitsFit(grown,9) and
            not ThreadActorWake::OwnerVisitsFit(backpressured,1) and ThreadActorWake::OwnerVisitsFit(later,2) and
            not ThreadActorWake::OwnerVisitsFit(later,3) and not RegionAdmission::NewProducerIssuesFit(grown,30,0,20,1) and
            ThreadActorWake::MayClaimActorWait(4,4,ThreadActorWake::DirectReplyCompletionSafe(true,true,false,true),true,true,false) and
            not ThreadActorWake::MayClaimActorWait(4,4,ThreadActorWake::DirectReplyCompletionSafe(true,false,false,true),true,true,false) and
            not ClauseResumption::CanAdoptAfterResume(true,true,true,false)
    }

    calc def InteriorStateReuse {
        doc /* A position-local producer reads a span's token IDs, positions
           and resolved operator. A contextual producer also reads history (3).
           Read IDs in this witness belong to the operator source namespace. */
        return : Boolean;
        item pointwise : StateRegionReads { attribute :>> producerBinding = 7;
            attribute :>> readKeys = (0,1,2); attribute :>> localityCertified = true; }
        item contextual : StateRegionReads { attribute :>> producerBinding = 8;
            attribute :>> readKeys = (0,1,2,3); attribute :>> localityCertified = true; }
        MayRetainStateRegion(pointwise,7,true,(3)) and not MayRetainStateRegion(contextual,8,true,(3)) and
            not MayRetainStateRegion(pointwise,7,true,(1,3)) and not MayRetainStateRegion(pointwise,7,true,(2)) and
            not MayRetainStateRegion(pointwise,8,true,(3)) and not MayRetainStateRegion(pointwise,7,false,(3))
    }

    calc def SecondEditTokenCursor {
        return : Boolean;
        item payload : RenderJournal { attribute :>> bindingId = 7; attribute :>> parentId = 11;
            attribute :>> currentId = 12; attribute :>> complete = true; attribute :>> writes = (2); }
        item wholeN : RenderJournal { attribute :>> bindingId = 7; attribute :>> parentId = 11;
            attribute :>> currentId = 12; attribute :>> complete = true; attribute :>> writes = (1,2); }
        item changedAncestor : RenderJournal { attribute :>> bindingId = 7; attribute :>> parentId = 11;
            attribute :>> currentId = 12; attribute :>> complete = true; attribute :>> writes = (0,2); }
        item partial : RenderJournal { attribute :>> bindingId = 7; attribute :>> parentId = 11;
            attribute :>> currentId = 12; attribute :>> complete = false; attribute :>> writes = (2); }
        RetainedTokenCut(payload,7,11,12,true,true) == 53 and
            RetainedTokenCut(wholeN,7,11,12,true,true) == 50 and
            RetainedTokenCut(changedAncestor,7,11,12,true,true) == 0 and
            RetainedTokenCut(partial,7,11,12,true,true) == 0 and
            RetainedTokenCut(payload,7,10,12,true,true) == 0 and
            RetainedTokenCut(payload,8,11,12,true,true) == 0 and
            RetainedTokenCut(payload,7,11,12,false,true) == 50
    }

    calc def TwoSlotEditChoices {
        return : Boolean;
        item headOne : CacheEvidenceCut { attribute :>> scope = 1; attribute :>> ruleId = 7;
            attribute :>> revision = 2; attribute :>> temporalCut = 11; attribute :>> ownerEpoch = 4; }
        item second : CacheEvidenceCut { attribute :>> scope = 1; attribute :>> ruleId = 7;
            attribute :>> revision = 3; attribute :>> temporalCut = 12; attribute :>> ownerEpoch = 4; }
        item oldOffers : ChoiceProjection { item :>> atCut = headOne;
            attribute :>> version = 31; attribute :>> ids = (0,1,2); }
        item newOffers : ChoiceProjection { item :>> atCut = second;
            attribute :>> version = 32; attribute :>> ids = (0,1,2); }
        item budget : ChoiceProjection { item :>> atCut = second;
            attribute :>> version = 42; attribute :>> ids = (0,1,2); }
        item reduced : ChoiceProjection { item :>> atCut = second;
            attribute :>> version = 43; attribute :>> ids = (0,1); }
        item b : DonorRoute { attribute :>> donorId = 2; attribute :>> backing = 22;
            attribute :>> generation = 6; attribute :>> tokenCount = 53; }
        item recycled : DonorRoute { attribute :>> donorId = 2; attribute :>> backing = 22;
            attribute :>> generation = 7; attribute :>> tokenCount = 53; }
        item edge11 : EventParent { attribute :>> scope = 1; attribute :>> childId = 11;
            attribute :>> parentId = 10; attribute :>> childRank = 1; attribute :>> parentRank = 0; }
        item edge12 : EventParent { attribute :>> scope = 1; attribute :>> childId = 12;
            attribute :>> parentId = 11; attribute :>> childRank = 2; attribute :>> parentRank = 1; }
        item other : EventParent { attribute :>> scope = 1; attribute :>> childId = 12;
            attribute :>> parentId = 10; attribute :>> childRank = 2; attribute :>> parentRank = 0; }
        TwoEditSupport(second,11,10,edge12,edge11) and not TwoEditSupport(second,11,10,other,edge11) and
            DusaMaySelect(second,newOffers,budget,2) and not DusaMaySelect(second,oldOffers,budget,2) and
            not AdoptChoice(second,newOffers,budget,headOne,31,41,b,b) and
            AdoptChoice(second,newOffers,budget,second,32,42,b,b) and
            not AdoptChoice(second,newOffers,budget,second,32,42,b,recycled) and
            not AdoptChoice(second,newOffers,reduced,second,32,43,b,b)
    }

    calc def SlotEditChoiceAndPages {
        doc /* B edits N.width at generation two. Lean computes cuts 53 and 51
           against distinct live donors for the same 72-token stream. */
        return : Boolean;
        item old : CacheEvidenceCut { attribute :>> scope = 1; attribute :>> ruleId = 1;
            attribute :>> revision = 1; attribute :>> temporalCut = 10; attribute :>> ownerEpoch = 1; }
        item now : CacheEvidenceCut { attribute :>> scope = 1; attribute :>> ruleId = 1;
            attribute :>> revision = 2; attribute :>> temporalCut = 11; attribute :>> ownerEpoch = 1; }
        DonorAllowed(2,now,now,true,true,true) and DonorAllowed(1,now,now,true,true,false) and
            not DonorAllowed(2,old,now,true,true,true) and not DonorAllowed(2,now,now,true,true,false) and
            not DonorAllowed(1,now,now,false,true,true) and DonorAllowed(0,old,now,false,false,false) and
            SlotEditPageKind(5,8,53,72) == 0 and SlotEditPageKind(6,8,53,72) == 1 and
            SlotEditPageKind(7,8,53,72) == 2 and SlotEditPageKind(8,8,53,72) == 2 and
            SlotEditPageKind(9,8,53,72) == -1 and SlotEditPageKind(6,8,48,72) == 2
    }

    calc def InheritedReceiverBoundary {
        return : Boolean;
        item maskA : SlotProgram { attribute :>> domainId = 1; attribute :>> keyId = 3;
            attribute :>> semanticsId = 4; attribute :>> complete = true; attribute :>> contributors = (10); }
        item maskB : SlotProgram { attribute :>> domainId = 1; attribute :>> keyId = 3;
            attribute :>> semanticsId = 4; attribute :>> complete = true; attribute :>> contributors = (10); }
        item changed : SlotProgram { attribute :>> domainId = 1; attribute :>> keyId = 3;
            attribute :>> semanticsId = 4; attribute :>> complete = true; attribute :>> contributors = (11,10); }
        SameOpenSlot(maskA,maskB) and not MayReuseSlotValue(maskA,maskB,false) and
            MayReuseSlotValue(maskA,maskB,true) and not SameOpenSlot(maskA,changed)
    }

    calc def OrderAndStateBoundary {
        doc /* The compiler can reuse a checked order after an unrelated publication.
           Gerbil schedules a ready request with its original input binding. The
           recurrent-state owner still checks tokens and a live state at the cut. */
        return : Boolean;
        item oldHead : GraphSnapshot {
            attribute :>> scopeId = 1; attribute :>> ruleProgramId = 2; attribute :>> revision = 7; }
        item newHead : GraphSnapshot {
            attribute :>> scopeId = 1; attribute :>> ruleProgramId = 2; attribute :>> revision = 8; }
        attribute orderHit : Boolean = MayReuseC4Order(oldHead,newHead,(51,52,53),(51,52,53),true);
        attribute warm : Integer[5] ordered nonunique = (0,3,4,1,7);
        attribute canonical : Integer[5] ordered nonunique = (0,1,3,4,7);
        orderHit and not MayReuseC4Order(oldHead,newHead,(51,52,53),(51,53,52),true) and
            not MayReuseC4Order(oldHead,newHead,(51,52,53),(51,52,53),false) and
            not MayReuseC4Order(oldHead,newHead,(51,52,53),(51,52),true) and
            CanResumeC4Prefix(warm,canonical,1,true) and not CanResumeC4Prefix(warm,canonical,4,true) and
            CanResumeC4Prefix(warm,warm,4,true) and not CanResumeC4Prefix(warm,warm,5,true) and
            not CanResumeC4Prefix(warm,warm,4,false)
    }
}
