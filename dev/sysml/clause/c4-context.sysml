// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package C4ContextClause {
    private import ScalarValues::*;
    private import GraphIrSnapshots::*;
    private import GraphKv::CanResumeC4Prefix;
    private import InheritedQuery::*;
    private import GraphKvCachePolicy::*;
    private import GraphKv::SlotEditPageKind;

    item vllmZeroHitObservation {
        doc /* vLLM team, V1 alpha report, 2025-01-27, section 3. Throughput
           with prefix caching enabled versus disabled in the zero-hit run.
           https://vllm.ai/blog/2025-01-27-v1-alpha-release */
        attribute hitPercent : Integer = 0;
        attribute throughputDropPercentExclusiveUpper : Integer = 1;
    }
    item sglangHitRateObservation {
        doc /* SGLang authors, section 6 and figure 13. Cached prompt tokens
           over prompt tokens across their workloads. The relative result
           compares achieved with offline optimal hit rates on those workloads.
           https://arxiv.org/pdf/2312.07104 */
        attribute minimumReportedPercent : Integer = 50;
        attribute maximumReportedPercent : Integer = 99;
        attribute reportedAveragePercentOfOptimal : Integer = 96;
    }
    calc def UpstreamAlignedHit {
        doc /* A fresh ordinary request has a compatible, published, resident
           prefix of eligible rows, after the pending-input cap. The unitary
           vLLM path and classic SGLang radix path align to their configured
           match grain. -1 indicates missing qualification. */
        in eligible : Integer; in grain : Integer; return : Integer;
        if eligible<0 or grain<=0 ? -1 else eligible-(eligible % grain)
    }
    calc def ContinuationPressureChoice {
        doc /* A's committed result releases B. A new timeout clause can make
           either next. Keep one scratch arena for the selected request in
           all arms. The D boundaries count distinct private causal suffixes. */
        return : Boolean;
        item scope : ThreadActorWake::AgentReadScope { attribute :>> branch=7; attribute :>> incarnation=1;
            attribute :>> epoch=4; attribute :>> topologyRevision=10; attribute :>> selector=2; }
        attribute firstA : Boolean = FirstRetentionRead(true,true,true,0);
        attribute fortySlots : Integer = 7*8-16;
        firstA and not FirstRetentionRead(true,true,true,1) and not FirstRetentionRead(true,false,true,0) and
            not FirstRetentionRead(true,true,false,0) and not FirstRetentionRead(false,true,true,0) and
            ThreadActorWake::MayUseFirstReadAtPressure(scope,scope,3,3,firstA,true) and
            not ThreadActorWake::MayUseFirstReadAtPressure(scope,scope,3,4,firstA,true) and
            not ThreadActorWake::MayUseFirstReadAtPressure(scope,scope,3,3,firstA,false) and
            ForecastPrivatePages(1,1)==3 and ForecastPrivatePages(8,7)==4 and ForecastPrivatePages(9,7)==5 and
            10*4<=43 and 10*4>27 and 10*4>23 and 10*4<=43-3 and 10*4>43-4 and
            4*10<=fortySlots and 4*11>fortySlots and
            43*13-fortySlots<40*13 and 43*14-fortySlots>=40*14
    }
    calc def PressureCoverageVerdict {
        doc /* Fourteen exchangeable families, one next read per cut. 2 is
           guaranteed across missing receipts, 1 is unresolved, 0 is ruled
           out even optimistically. -1 means no usable pressure-cut census.
           Counts are disjoint. Shared work is measured in ordinary target rows. */
        in censusComplete : Boolean; in singles : Integer; in pairs : Integer;
        in hedges : Integer; in misses : Integer; in missingReceipts : Integer;
        in sharedRows : Integer; return : Integer;
        attribute n : Integer = singles+pairs+hedges+misses+missingReceipts;
        attribute spent : Integer = 1330*pairs+2530*hedges+2730*misses+63*sharedRows;
        if not censusComplete or n<=0 or singles<0 or pairs<0 or hedges<0 or misses<0 or
            missingReceipts<0 or sharedRows<0 ? -1
        else if spent>n ? 0 else if spent+2730*missingReceipts<=n ? 2 else 1
    }
    calc def TimerBeforePathPublication {
        doc /* CONTENT_REV=2, receipt=1. P=20 still excludes the timeout,
           Q=28 admits reader 8. Serial 4 reserved this timeout while
           P was still live. A fired waiter can remain runnable in P. */
        return : Boolean;
        item wait8 : ThreadActorWake::TimeoutWaitKey { attribute :>> poolScope=2; attribute :>> branchId=8;
            attribute :>> actorGeneration=1; attribute :>> waitGeneration=9; }
        item late8 : ThreadActorWake::TimeoutWaitKey { attribute :>> poolScope=2; attribute :>> branchId=8;
            attribute :>> actorGeneration=1; attribute :>> waitGeneration=8; }
        attribute pathP : Boolean = ThreadActorWake::MayEvictOnIndexedPaths(20,20,20,1,true);
        ThreadActorWake::MayUseQuietTimeoutCut(pathP,3,3,false) and
            ThreadActorWake::MayArmIndependentTimeout(wait8,wait8,true,3,4) and
            not ThreadActorWake::MayArmIndependentTimeout(wait8,late8,true,3,4) and
            ThreadActorWake::WonTimeoutDelivery(0)==1 and ThreadActorWake::WonTimeoutDelivery(1)==2 and
            ThreadActorWake::WonTimeoutDelivery(4)==0 and ThreadActorWake::WonTimeoutDelivery(3)==0 and
            not ThreadActorWake::MayUseQuietTimeoutCut(pathP,3,4,true) and
            not ThreadActorWake::MayUseQuietTimeoutCut(pathP,4,4,true) and
            not GraphKv::MaySpendFirstTimeoutRead(wait8,wait8,wait8,true,true,28,20,20,1,1) and
            not GraphKv::MaySpendFirstTimeoutRead(wait8,wait8,wait8,false,true,28,28,28,1,1) and
            not GraphKv::MaySpendFirstTimeoutRead(wait8,wait8,late8,true,true,28,28,28,1,1) and
            not GraphKv::MaySpendFirstTimeoutRead(wait8,wait8,wait8,true,true,28,28,28,1,2) and
            GraphKv::MaySpendFirstTimeoutRead(wait8,wait8,wait8,true,true,28,28,28,2,2) and
            not GraphKv::MaySpendFirstTimeoutRead(wait8,wait8,wait8,true,false,28,28,28,2,2)
    }
    calc def ParkedTimeoutHomeTakeover {
        return : Boolean;
        item w : ThreadActorWake::TimeoutWaitKey { attribute :>> poolScope=2; attribute :>> branchId=8;
            attribute :>> actorGeneration=1; attribute :>> waitGeneration=9; }
        item old : ThreadActorWake::TimeoutWaitKey { attribute :>> poolScope=2; attribute :>> branchId=8;
            attribute :>> actorGeneration=1; attribute :>> waitGeneration=8; }
        attribute readyPhase : Integer = ThreadActorWake::TimeoutHomeStep(w,w,12,12,4,true,0,true);
        attribute takenPhase : Integer = ThreadActorWake::TimeoutHomeStep(w,w,12,12,4,true,readyPhase,true);
        attribute firstLap : Integer = ThreadActorWake::CowWatchProbeBound(3,2,0,2,2);
        ThreadActorWake::TimeoutHomeStep(w,w,12,12,4,false,0,true)==0 and
          ThreadActorWake::TimeoutHomeStep(w,w,12,12,2,true,0,true)==0 and
          ThreadActorWake::TimeoutHomeStep(w,old,12,12,4,true,0,true)==0 and
          ThreadActorWake::TimeoutHomeStep(w,w,12,11,4,true,0,false)==0 and
          readyPhase==1 and ThreadActorWake::TimeoutHomeStep(w,w,12,12,4,true,readyPhase,false)==1 and
          takenPhase==2 and ThreadActorWake::TimeoutHomeStep(w,w,12,12,4,true,takenPhase,false)==2 and
          firstLap==9 and firstLap+3*(2+1)==18 and
          not GraphKv::MaySpendFirstTimeoutRead(w,w,w,true,true,28,20,20,1,1) and
          GraphKv::MaySpendFirstTimeoutRead(w,w,w,true,true,28,28,28,2,2)
    }
    calc def SwitchWithoutParkReceipt {
        doc /* #8 and the timer can stop. Home projects custody from the word.
           0/1/2 for the home slot mean reserved/ready/taken. */
        return : Boolean;
        item w : ThreadActorWake::TimeoutWaitKey { attribute :>> poolScope=2; attribute :>> branchId=8;
            attribute :>> actorGeneration=1; attribute :>> waitGeneration=9; }
        item old : ThreadActorWake::TimeoutWaitKey { attribute :>> poolScope=2; attribute :>> branchId=8;
            attribute :>> actorGeneration=1; attribute :>> waitGeneration=8; }
        attribute parkedWord : Integer = ThreadActorWake::ParkTransferWord(w,w,12,12,0,0,0,true);
        attribute lateTimer : Integer = ThreadActorWake::ParkTransferWord(w,w,12,12,parkedWord,1,1,true);
        attribute earlyTimer : Integer = ThreadActorWake::ParkTransferWord(w,w,12,12,0,0,1,true);
        attribute readySlot : Integer = ThreadActorWake::HomeOnParkTransferWord(w,w,12,12,lateTimer,0,true);
        attribute takenSlot : Integer = ThreadActorWake::HomeOnParkTransferWord(w,w,12,12,lateTimer,readySlot,true);
        parkedWord==1 and lateTimer==5 and earlyTimer==4 and readySlot==1 and takenSlot==2 and
          ThreadActorWake::ParkTransferWord(w,w,12,12,0,0,0,false)==0 and
          ThreadActorWake::ParkTransferWord(w,w,12,12,parkedWord,0,1,true)==parkedWord and
          ThreadActorWake::ParkTransferWord(w,w,12,12,lateTimer,0,0,true)==lateTimer and
          ThreadActorWake::HomeOnParkTransferWord(w,w,12,12,earlyTimer,0,true)==0 and
          ThreadActorWake::HomeOnParkTransferWord(w,w,12,12,2,0,true)==0 and
          ThreadActorWake::HomeOnParkTransferWord(w,old,12,11,lateTimer,0,true)==0 and
          ThreadActorWake::HomeOnParkTransferWord(w,w,12,12,lateTimer,takenSlot,false)==2 and
          not GraphKv::MaySpendFirstTimeoutRead(w,w,w,true,true,28,20,20,1,1)
    }
    calc def TakenBeforeInvoke {
        return : Boolean;
        item w : ThreadActorWake::TimeoutWaitKey { attribute :>> poolScope=2; attribute :>> branchId=8;
            attribute :>> actorGeneration=1; attribute :>> waitGeneration=9; }
        item original : ThreadActorWake::TakenCellBinding { item :>> waitKey = w;
            attribute :>> homeId=4; attribute :>> ordinal=12; attribute :>> cellId=71; }
        item reused : ThreadActorWake::TakenCellBinding { item :>> waitKey = w;
            attribute :>> homeId=4; attribute :>> ordinal=13; attribute :>> cellId=72; }
        attribute takenSlot : Integer = ThreadActorWake::HomeOnParkTransferWord(w,w,12,12,5,1,true);
        attribute bound : Boolean = ThreadActorWake::MayResolveTakenCell(original,original,takenSlot,true,4);
        attribute helperWon : Boolean = ThreadActorWake::WinsTakenCellInvoke(bound,true,0);
        takenSlot==2 and bound and helperWon and
          not ThreadActorWake::MayResolveTakenCell(original,original,takenSlot,false,4) and
          not ThreadActorWake::MayResolveTakenCell(original,original,takenSlot,true,7) and
          not ThreadActorWake::MayResolveTakenCell(reused,original,takenSlot,true,4) and
          not ThreadActorWake::WinsTakenCellInvoke(bound,false,0) and
          not ThreadActorWake::WinsTakenCellInvoke(bound,true,1) and
          not ThreadActorWake::EntersTakenActivation(false,22,11,false) and
          not ThreadActorWake::EntersTakenActivation(helperWon,22,11,false) and
          ThreadActorWake::EntersTakenActivation(helperWon,22,22,false) and
          not ThreadActorWake::EntersTakenActivation(helperWon,22,22,true) and
          not GraphKv::MaySpendFirstTimeoutRead(w,w,w,true,true,28,20,20,1,1) and
          GraphKv::MaySpendFirstTimeoutRead(w,w,w,true,true,28,28,28,2,2)
    }
    calc def ConsumedWinnerHomeRead {
        doc /* An infinite execution finishes if each persistent stage receives
           the corresponding home, KV owner, original command or collector
           service. This condition requires no turn for the native winner. */
        return : Boolean;
        item w : ThreadActorWake::TimeoutWaitKey { attribute :>> poolScope=2; attribute :>> branchId=8;
            attribute :>> actorGeneration=1; attribute :>> waitGeneration=9; }
        item bound : ThreadActorWake::TakenCellBinding { item :>> waitKey=w; attribute :>> homeId=4;
            attribute :>> ordinal=12; attribute :>> cellId=79; }
        item frozenEntry : InferenceRegion::FirstKvEntry { attribute :>> planRevision=3; attribute :>> entryPc=8;
            attribute :>> effectOrdinal=0; attribute :>> pathRoot=28; attribute :>> logicalPage=2; attribute :>> valueOffset=3; }
        item other : InferenceRegion::FirstKvEntry { attribute :>> planRevision=3; attribute :>> entryPc=8;
            attribute :>> effectOrdinal=1; attribute :>> pathRoot=28; attribute :>> logicalPage=2; attribute :>> valueOffset=3; }
        attribute sealedEntry : Boolean = InferenceRegion::CanLowerFirstKvEntry(true,true,true,true);
        attribute matching : Boolean = ThreadActorWake::MayResolveTakenCell(bound,bound,2,true,4) and
            InferenceRegion::SameFirstKvEntry(frozenEntry,frozenEntry);
        attribute pending : Integer = ThreadActorWake::PublishConsumedHomeEntry(sealedEntry,matching,true,true,0);
        attribute posted : Integer = ThreadActorWake::RecordHomeEntryTimeout(pending,matching,true);
        attribute atP : Boolean = GraphKv::MaySpendFirstTimeoutRead(w,w,w,true,true,28,20,20,1,1);
        attribute atQ : Boolean = GraphKv::MaySpendFirstTimeoutRead(w,w,w,true,true,28,28,28,2,2);
        attribute accepted : Integer = GraphKv::HomeFirstReadStep(posted,1,matching,atQ,false,false);
        attribute ran : Integer = GraphKv::HomeFirstReadStep(accepted,2,matching,false,true,true);
        sealedEntry and not InferenceRegion::CanLowerFirstKvEntry(true,true,true,false) and
          not InferenceRegion::SameFirstKvEntry(frozenEntry,other) and pending==1 and
          ThreadActorWake::PublishConsumedHomeEntry(false,matching,true,true,0)==0 and
          ThreadActorWake::PublishConsumedHomeEntry(sealedEntry,matching,true,false,0)==0 and
          ThreadActorWake::PublishConsumedHomeEntry(sealedEntry,matching,true,true,pending)==pending and
          ThreadActorWake::RecordHomeEntryTimeout(pending,matching,false)==1 and posted==2 and
          ThreadActorWake::RecordHomeEntryTimeout(posted,matching,true)==posted and
          GraphKv::HomeFirstReadStep(posted,1,matching,atP,false,false)==posted and accepted==3 and
          GraphKv::HomeFirstReadStep(accepted,2,matching,false,false,true)==accepted and
          GraphKv::HomeFirstReadStep(accepted,2,matching,false,true,false)==accepted and ran==4 and
          GraphKv::HomeFirstReadStep(ran,2,matching,false,true,true)==ran and
          GraphKv::HomeFirstReadStep(ran,3,matching,false,true,true)==5
    }
    calc def HomeReadAfterSlotReuse {
        return : Boolean;
        item oldCmd : MetalRetirement::MetalSubmissionKey { attribute :>> queueInstance=9;
            attribute :>> slotId=0; attribute :>> submitEpoch=41; }
        item newCmd : MetalRetirement::MetalSubmissionKey { attribute :>> queueInstance=9;
            attribute :>> slotId=0; attribute :>> submitEpoch=42; }
        item oldRow : MetalRetirement::ReceiptRow { item :>> command=oldCmd; attribute :>> ordinal=0;
            attribute :>> maskVersion=5; attribute :>> attempt=1; }
        item newRow : MetalRetirement::ReceiptRow { item :>> command=newCmd; attribute :>> ordinal=0;
            attribute :>> maskVersion=5; attribute :>> attempt=1; }
        attribute success : MetalRetirement::CommandObservation = MetalRetirement::CommandObservation::succeeded;
        attribute sealedWord : MetalRetirement::HeadEvidence =
          MetalRetirement::AcquireFirstReadResult(true,true,oldRow,oldRow,success,true,6,6,true);
        attribute pending : MetalRetirement::HeadEvidence = MetalRetirement::HeadEvidence::pending;
        sealedWord==MetalRetirement::HeadEvidence::hasResult and
          MetalRetirement::AcquireFirstReadResult(true,true,oldRow,newRow,success,true,6,6,true)==pending and
          MetalRetirement::AcquireFirstReadResult(true,true,oldRow,oldRow,success,true,6,7,true)==pending and
          MetalRetirement::AcquireFirstReadResult(true,true,oldRow,oldRow,success,true,6,6,false)==pending and
          MetalRetirement::AcquireFirstReadResult(true,true,oldRow,oldRow,success,false,6,6,true)==pending and
          MetalRetirement::AcquireFirstReadResult(false,true,oldRow,oldRow,success,true,6,6,true)==pending and
          MetalRetirement::AcquireFirstReadResult(true,true,oldRow,oldRow,MetalRetirement::CommandObservation::failed,
            false,6,7,false)==MetalRetirement::HeadEvidence::hasFailure and
          MetalRetirement::AcquireFirstReadResult(true,false,oldRow,oldRow,MetalRetirement::CommandObservation::failed,
            false,6,7,false)==pending and
          not MetalRetirement::CanReleaseReadResult(sealedWord,true,false) and
          not MetalRetirement::CanReleaseReadResult(sealedWord,false,true) and
          MetalRetirement::CanReleaseReadResult(sealedWord,true,true)
    }
    calc def SilentPathRegistrationAudit {
        return : Boolean;
        item e8 : PathAppendRecord { attribute :>> parentRoot=20; attribute :>> childRoot=28;
            attribute :>> occurrenceId=1; attribute :>> family=8; attribute :>> pathBody=71; }
        item sibling : PathAppendRecord { attribute :>> parentRoot=20; attribute :>> childRoot=29;
            attribute :>> occurrenceId=1; attribute :>> family=9; attribute :>> pathBody=71; }
        attribute head : Integer = ActivatePathAppend(20,e8);
        attribute patched : Integer = PathPostingRepair(true,20,head,true,e8,e8);
        attribute warmCost : Integer = IndexMaintenanceCost(0,1,1,1,1,1,0,1,1,1,1,1,0);
        attribute startupCost : Integer = IndexMaintenanceCost(14,1,1,1,1,1,0,1,1,1,1,1,0);
        head==28 and ActivatePathAppend(29,e8)==29 and patched==2 and
            PathPostingRepair(true,head,head,false,e8,e8)==1 and
            PathPostingRepair(false,20,head,true,e8,e8)==0 and
            PathPostingRepair(true,20,head,false,e8,e8)==0 and
            PathPostingRepair(true,20,head,true,e8,sibling)==0 and
            PathPostingRepair(true,19,head,true,e8,e8)==0 and
            OrgFirstReadCount(2,1,false,true,2+1,14)==3 and
            ThreadActorWake::MayEvictOnIndexedPaths(head,head,head,patched,true) and
            not ThreadActorWake::MayEvictOnIndexedPaths(20,head,20,1,true) and
            not ThreadActorWake::MayEvictOnIndexedPaths(head,head,head,patched,false) and
            warmCost==5 and startupCost==19 and MaintainedTriplePays(1,0,warmCost,1) and
            not MaintainedTriplePays(1,0,startupCost,1) and
            MaintainedTriplePays(1,0,219,21) and not MaintainedTriplePays(1,0,220,21) and
            not MaintainedTriplePays(1,1,160,21)
    }
    calc def GeneratedOrgFrontierAudit {
        return : Boolean;
        item owner : ThreadActorWake::PoolIssuer { attribute :>> pool=1; attribute :>> actorId=2;
            attribute :>> incarnation=7; }
        attribute changed : Integer = ResolvedOrgContentRevision(2,true,true);
        attribute direct : Integer = DirectPathMembers(2,2,0,3)+DirectPathMembers(12,2,1,0);
        OrgFirstReadCount(1,1,false,true,direct,14)==14 and
            OrgFirstReadCount(changed,1,false,true,direct,14)==2 and
            OrgFirstReadCount(changed,1,false,true,direct+1,14)==3 and
            OrgFirstReadCount(changed,1,true,true,direct,14)==14 and
            OrgFirstReadCount(changed,2,false,true,direct,14)==14 and
            OrgFirstReadCount(changed,1,false,false,direct,14) == -1 and
            OrgFirstReadCount(ResolvedOrgContentRevision(2,false,true),1,false,true,direct,14) == -1 and
            ThreadActorWake::CanFinishRetentionRepair(true,3,4) and
            not ThreadActorWake::CanFinishRetentionRepair(true,4,4) and
            not ThreadActorWake::CanFinishRetentionRepair(false,3,4) and
            ThreadActorWake::MayPlaceFrontierAtCut(owner,owner,17,18,4,4,true,
                ThreadActorWake::SameOrgSupportAtAdoption(2,2,1,1,4,4)) and
            not ThreadActorWake::SameOrgSupportAtAdoption(2,2,1,2,4,4) and
            not ThreadActorWake::SameOrgSupportAtAdoption(2,2,1,1,4,5) and
            not ThreadActorWake::MayPlaceFrontierAtCut(owner,owner,19,18,4,4,true,true) and
            GeneratedPairPays(1,0,119,7) and not GeneratedPairPays(1,0,120,7) and
            not GeneratedPairPays(0,0,1,7) and not GeneratedPairPays(1,1,100,7)
    }
    calc def FrontierEvidenceAudit {
        return : Boolean;
        item owner : ThreadActorWake::PoolIssuer { attribute :>> pool=1; attribute :>> actorId=2;
            attribute :>> incarnation=7; }
        attribute pairKnown : Boolean = RetentionFrontier(14,2,2,true,true,0);
        pairKnown and not RetentionFrontier(14,2,2,true,true,1) and
            not RetentionFrontier(14,2,1,true,true,0) and
            ThreadActorWake::MayPlaceFrontierAtCut(owner,owner,17,18,4,4,true,pairKnown) and
            not ThreadActorWake::MayPlaceFrontierAtCut(owner,owner,19,18,4,4,true,pairKnown) and
            not ThreadActorWake::MayPlaceFrontierAtCut(owner,owner,17,18,4,5,true,pairKnown) and
            PressureCoverageVerdict(true,1329,1,0,0,0,0)==2 and
            PressureCoverageVerdict(true,1328,1,0,0,0,0)==0 and
            PressureCoverageVerdict(true,2529,0,1,0,0,0)==2 and
            PressureCoverageVerdict(true,2728,0,0,0,1,0)==1 and
            PressureCoverageVerdict(true,2729,0,0,0,1,0)==2 and
            PressureCoverageVerdict(true,63,0,0,0,0,1)==2 and
            PressureCoverageVerdict(false,5000,0,0,0,0,0) == -1
    }
    calc def UpstreamDocumentOrderComparison {
        doc /* Source pins: vLLM c5cd1ed2d526c29a7aa179348c014bc1c1f0bd89
           and SGLang 2800baa29705614c459de217df489b11d13da70b. Assume a
           backend supporting the chosen grain. Hybrid multi-group hits need
           an actual reconciled hit. Session references affect eviction. */
        return : Boolean;
        attribute common : Integer = 55;
        attribute total : Integer = 59;
        attribute blockHit : Integer = UpstreamAlignedHit(common,8);
        attribute tokenHit : Integer = UpstreamAlignedHit(common,1);
        attribute liveHit : Integer = GraphKv::SealedResidualCut(true,true,53,2,59,total);
        total-blockHit==11 and total-tokenHit==4 and total-liveHit==4 and tokenHit==liveHit and
            total-blockHit < 10*(total-liveHit) and
            GraphKv::SealedResidualCut(true,true,53,2,48,total)==blockHit and
            UpstreamAlignedHit(0,8)==0 and UpstreamAlignedHit(common,0) == -1 and
            total-19==10*(total-liveHit) and total-20<10*(total-liveHit) and
            total-UpstreamAlignedHit(16,8)>=10*(total-liveHit) and
            total-UpstreamAlignedHit(24,8)<10*(total-liveHit)
    }
    calc def SharedDocumentOrderMove {
        doc /* Review moves past two visible Runtime tasks. The peer's top-1
           stays valid and its top-2 changes. The old live tail contains the
           first 55 tokens of the new 59-token history. */
        return : Boolean;
        item fromParser : SharedOrgContext::SubtreeCut { attribute :>> ancestors=(0,1); attribute :>> pathPermitted=true; }
        item toRuntime : SharedOrgContext::SubtreeCut { attribute :>> ancestors=(0,2); attribute :>> pathPermitted=true; }
        attribute cut : Integer = SharedOrgContext::DocumentSpliceThreshold(true,1,3,2,true,true);
        attribute granted : Integer = SharedOrgContext::DocumentSpliceThreshold(true,1,3,2,false,true);
        attribute revoked : Integer = SharedOrgContext::DocumentSpliceThreshold(true,1,3,0,true,false);
        attribute emptyBand : Integer = SharedOrgContext::DocumentSpliceThreshold(true,1,3,0,true,true);
        attribute stale : Integer = SharedOrgContext::DocumentSpliceThreshold(false,1,3,2,true,true);
        SharedOrgContext::DocumentScopeCandidate(fromParser,toRuntime,0,false) and
            not SharedOrgContext::MoveTouchesScope(fromParser,toRuntime,0,false) and
            not SharedOrgContext::DocumentScopeCandidate(fromParser,toRuntime,4,true) and
            cut==1 and DocumentLimitAction(cut,1)==0 and DocumentLimitAction(cut,2)==1 and
            granted==3 and DocumentLimitAction(granted,3)==0 and DocumentLimitAction(granted,4)==1 and
            revoked==1 and emptyBand == -1 and DocumentLimitAction(emptyBand,20)==0 and
            DocumentLimitAction(stale,1)==2 and GraphKv::SealedResidualCut(true,true,53,2,59,59)==55 and
            GraphKv::SealedResidualCut(true,true,53,2,48,59)==48 and
            GraphKv::SealedResidualCut(true,true,53,6,59,59)==58 and
            GraphKv::SealedResidualCut(true,false,53,2,59,59)==0 and
            GraphKv::SealedResidualCut(false,true,53,2,59,59)==0 and
            GraphKv::SlotEditPageKind(5,8,55,59)==0 and GraphKv::SlotEditPageKind(6,8,55,59)==1 and
            GraphKv::SlotEditPageKind(7,8,55,59)==2
    }
    calc def SharedSubtreeMove {
        return : Boolean;
        item parser : SharedOrgContext::SubtreeCut { attribute :>> ancestors=(0,1); attribute :>> pathPermitted=true; }
        item runtime : SharedOrgContext::SubtreeCut { attribute :>> ancestors=(0,2); attribute :>> pathPermitted=true; }
        item denied : SharedOrgContext::SubtreeCut { attribute :>> ancestors=(0,2); attribute :>> pathPermitted=false; }
        not SharedOrgContext::MoveTouchesScope(parser,runtime,0,false) and
            SharedOrgContext::MoveTouchesScope(parser,runtime,1,false) and
            SharedOrgContext::MoveTouchesScope(parser,runtime,2,false) and
            not SharedOrgContext::MoveTouchesScope(parser,runtime,4,true) and
            SharedOrgContext::MoveTouchesScope(parser,denied,0,false) and
            SharedOrgContext::MoveTouchesScope(parser,denied,4,true) and
            not SharedOrgContext::MoveTouchesScope(parser,denied,2,false) and
            SubtreeTopKAction(true,true,false,false)==0 and SubtreeTopKAction(true,true,true,true)==1 and
            SubtreeTopKAction(true,true,true,false)==2 and SubtreeTopKAction(true,false,false,true)==2 and
            SubtreeTopKAction(false,true,false,true)==2
    }
    calc def SharedContextBatch {
        doc /* Same root for both peers; same page may feed both while their
           current grants permit it. The internal union is never an issued
           recipient view. */
        return : Boolean;
        item root : SharedOrgContext::ContextCut { attribute :>> contextId=9; attribute :>> revision=10; }
        item a : SharedOrgContext::PeerView { ref item :>> cut = root; attribute :>> peer=7; attribute :>> incarnation=1;
            attribute :>> grantEpoch=1; attribute :>> projection=4; attribute :>> rights=(1,4); }
        item b : SharedOrgContext::PeerView { ref item :>> cut = root; attribute :>> peer=8; attribute :>> incarnation=2;
            attribute :>> grantEpoch=1; attribute :>> projection=4; attribute :>> rights=(3,4); }
        item revoked : SharedOrgContext::PeerView { ref item :>> cut = root; attribute :>> peer=7; attribute :>> incarnation=1;
            attribute :>> grantEpoch=2; attribute :>> projection=4; attribute :>> rights=(1); }
        SharedOrgContext::MayDeliver(a,a,4,true) and SharedOrgContext::MayDeliver(b,b,4,true) and
            not SharedOrgContext::MayDeliver(a,b,4,true) and not SharedOrgContext::MayDeliver(a,revoked,4,true) and
            not SharedOrgContext::MayDeliver(a,a,3,true) and not SharedOrgContext::MayDeliver(b,b,4,false) and
            SharedOrgContext::ChangedPeerCount(2,true,false)==1 and
            SharedOrgContext::ChangedPeerCount(1,true,false)==0 and WaveRefills(2,94)==126 and WaveRefills(94,2)==1506 and WaveRefills(48,48)==816 and
            WaveRefills(0,96)==-1
    }
    calc def ProjectTopologyRetention {
        doc /* Scope is issued before the pressure decision. Revalidation at
           the next read precedes adopting any resident KV generation. A late
           scope may select only pages still resident or separately restored. */
        return : Boolean;
        item grant : ThreadActorWake::AgentReadScope { attribute :>> branch=7; attribute :>> incarnation=2;
            attribute :>> epoch=1; attribute :>> topologyRevision=9; attribute :>> selector=3; }
        item revised : ThreadActorWake::AgentReadScope { attribute :>> branch=7; attribute :>> incarnation=2;
            attribute :>> epoch=2; attribute :>> topologyRevision=10; attribute :>> selector=3; }
        ThreadActorWake::SameReadScope(grant,grant) and not ThreadActorWake::SameReadScope(grant,revised) and
            ScopeCoverPages(16,96,8,28)==112 and ScopeCoverPages(16,96,8,29)==120 and
            ScopeCoverPages(16,96,1,112)==112 and
            GraphKv::MayAttachStructuralKV(true,true,true,true) and
            not GraphKv::MayAttachStructuralKV(true,true,false,true) and
            not GraphKv::MayAttachStructuralKV(true,true,true,false)
    }
    calc def StructuralSearchBoundary {
        doc /* A clean signature-only query retains its ordered answer after
           a body edit. An empty Org query touched by a new member or a
           directory from the wrong parent requires refresh. The same token
           span may feed different dense histories. */
        return : Boolean;
        KeepStructuralAnswer(true,true,true,false) and
            not KeepStructuralAnswer(true,true,true,true) and
            not KeepStructuralAnswer(true,true,false,false) and
            not KeepStructuralAnswer(true,false,true,false) and
            not KeepStructuralAnswer(false,true,true,false) and
            GraphKv::MayAttachStructuralKV(true,true,true,true) and
            not GraphKv::MayAttachStructuralKV(true,true,false,true) and
            not GraphKv::MayAttachStructuralKV(true,true,true,false) and
            not GraphKv::MayAttachStructuralKV(false,true,true,true) and
            GraphKvCachePolicy::PrefixAnchorAllowed(997,997,1000,true,true,true) and
            not GraphKvCachePolicy::PrefixAnchorAllowed(998,997,1000,true,true,true) and
            not GraphKvCachePolicy::PrefixAnchorAllowed(997,997,1000,true,false,true)
    }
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
    calc def LayerRepairBoundary {
        doc /* Fixed-position edit 53 of 72, four layers of width three.
           KV widths are 1,3,5,7. The final demanded hidden row 71 lies outside
           all four cones. The reverse pass still needs its input unless a
           matching hidden checkpoint supplies it. */
        return : Boolean;
        attribute lookback : Integer = InferenceRegion::CertifiedCausalLookback(1,3,72,true,true);
        attribute d1 : Integer = DirtyHiddenWidth(19,1,lookback);
        attribute d2 : Integer = DirtyHiddenWidth(19,d1,2);
        attribute d3 : Integer = DirtyHiddenWidth(19,d2,2);
        attribute d4 : Integer = DirtyHiddenWidth(19,d3,2);
        InferenceRegion::CertifiedCausalLookback(2,0,72,true,true) == 71 and
            InferenceRegion::CertifiedCausalLookback(1,3,72,false,true) == -1 and
            InferenceRegion::CertifiedCausalLookback(1,3,72,true,false) == -1 and
            d1 == 3 and d2 == 5 and d3 == 7 and d4 == 9 and
            1+d1+d2+d3 == 16 and DirtyHiddenWidth(19,d1,71) == 19 and
            NeedLowerHidden(false,true,false,false) and not NeedLowerHidden(false,true,false,true) and
            NeedLowerHidden(false,true,true,true) and NeedLowerHidden(true,false,false,true) and
            GraphKv::CanBindLayerRepair(true,true,true,true,true,true) and
            not GraphKv::CanBindLayerRepair(false,true,true,true,true,true) and
            not GraphKv::CanBindLayerRepair(true,true,true,false,true,true) and
            not GraphKv::CanBindLayerRepair(true,true,true,true,true,false)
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
           A carrier announcement only contributes after the fan-out resize commit.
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

    calc def NonPrefixReplayBoundary {
        attribute published : Boolean = GraphIrSnapshots::CoversAttentionEdit(10,12,10,12,true);
        attribute granted : Boolean = GraphKv::BindAttentionEvidence(published,7,7,true,true);
        attribute clean : Integer = GraphKvCachePolicy::EarliestSplitCut(8,2,1,3);
        attribute dirty : Integer = GraphKvCachePolicy::EarliestSplitCut(8,1,1,3);
        return : Boolean;
        granted and clean == 8 and dirty == 3 and
            not GraphIrSnapshots::CoversAttentionEdit(10,12,10,11,true) and
            not GraphIrSnapshots::CoversAttentionEdit(10,12,10,12,false) and
            not GraphKv::BindAttentionEvidence(published,7,8,true,true) and
            not GraphKv::BindAttentionEvidence(published,7,7,false,true) and
            not GraphKv::BindAttentionEvidence(published,7,7,true,false) and
            FlashRowPacking::SplitReplayTileCalls(8,clean,8,granted) == 0 and
            FlashRowPacking::SplitReplayTileCalls(8,dirty,8,granted) == 8 and
            FlashRowPacking::SplitReplayTileCalls(8,dirty,3,granted) == 5 and
            FlashRowPacking::SplitReplayTileCalls(8,dirty,3,false) == 8 and
            HybridStateRecovery::CanApplyBlockTransition(true,true,true,true,true) and
            not HybridStateRecovery::CanApplyBlockTransition(true,true,true,false,true) and
            not HybridStateRecovery::CanApplyBlockTransition(true,true,true,true,false)
    }

    calc def MarlinRetrievalBoundary {
        doc /* Each ID abbreviates an exact full token page at a stable position.
           Page four denotes the pending input. Read keys 1,2,3 bind tokens,
           positions and operator. Key 4 carries the earlier causal history. */
        return : Boolean;
        attribute bound : Boolean = GraphIrSnapshots::CoversAttentionEdit(40,41,40,41,true);
        attribute retainRows : Boolean = SharedOrgContext::RetainRankedView(2,2,1,3,(2,2),(4,5),bound);
        item pointwise : InheritedQuery::StateRegionReads {
            attribute :>> producerBinding=7; attribute :>> readKeys=(1,2,3);
            attribute :>> localityCertified=true; }
        item contextual : InheritedQuery::StateRegionReads {
            attribute :>> producerBinding=8; attribute :>> readKeys=(1,2,3,4);
            attribute :>> localityCertified=true; }
        attribute projected : Boolean = GraphKvCachePolicy::MayRetainStateRegion(pointwise,7,retainRows,(4));
        item source : SharedOrgContext::SyntaxProjection {
            attribute :>> parserBinding=5; attribute :>> pathTerm=71; attribute :>> selectedValue=7;
            attribute :>> sourceCut=40; attribute :>> byteStart=12; }
        item moved : SharedOrgContext::SyntaxProjection {
            attribute :>> parserBinding=5; attribute :>> pathTerm=71; attribute :>> selectedValue=7;
            attribute :>> sourceCut=41; attribute :>> byteStart=12+36; }
        item sibling : SharedOrgContext::SyntaxProjection {
            attribute :>> parserBinding=5; attribute :>> pathTerm=72; attribute :>> selectedValue=7;
            attribute :>> sourceCut=41; attribute :>> byteStart=12; }
        attribute baselineRows : Integer = 64 * 256;
        attribute regionalCost : Integer = 256 + 128 + 64 * 8;
        10 * regionalCost <= baselineRows and SharedOrgContext::SameSyntaxProjection(source,moved,true) and
            not SharedOrgContext::SameSyntaxProjection(source,sibling,true) and
            not SharedOrgContext::SameSyntaxProjection(source,moved,false) and retainRows and not SharedOrgContext::RetainRankedView(2,2,1,3,(1,2),(2,5),bound) and
            not SharedOrgContext::RetainRankedView(2,1,1,3,(2),(4),bound) and
            not SharedOrgContext::RetainRankedView(2,2,1,3,(2),(4),false) and
            CanResumeC4Prefix((7,8,3,1),(7,8,3,2),3,true) and
            not CanResumeC4Prefix((7,8,3,1),(15,8,3,2),1,true) and
            not CanResumeC4Prefix((99,8,3,1),(15,8,3,2),1,true) and
            projected and not GraphKvCachePolicy::MayRetainStateRegion(contextual,8,retainRows,(4)) and
            GraphKv::BindAttentionEvidence(projected,7,7,true,true) and
            not GraphKv::BindAttentionEvidence(projected,7,7,true,false) and
            GraphKvCachePolicy::PreferFirstRetrievalProbe(2,1,6,1) and
            not GraphKvCachePolicy::PreferFirstRetrievalProbe(1,2,1,6)
    }

    calc def SharedContextDemandBuffer {
        doc /* A -> B -> A are three publications of one structural Org cut.
           POO binds projection and visibility, ASCENT qualifies its complete inputs.
           A remains in one completed buffer while B has no observing continuation. */
        return : Boolean;
        attribute sameAtReturn : Boolean = GraphKv::BindAttentionEvidence(true,10,10,true,true);
        attribute liveAfterCheapGap : Boolean = GraphKv::KeepIdleRegion(0,true,2,2,8);
        GraphKvCachePolicy::ContextReadAction(0,true,false,false,false) == 0 and
            GraphKvCachePolicy::ContextReadAction(1,true,false,false,false) == 4 and
            GraphKvCachePolicy::ContextReadAction(64,true,false,true,true) == 2 and
            GraphKvCachePolicy::ContextReadAction(1,true,false,true,false) == 3 and
            GraphKvCachePolicy::ContextReadAction(64,true,sameAtReturn and liveAfterCheapGap,false,false) == 1 and
            GraphKvCachePolicy::ContextReadAction(1,false,true,false,false) == 5 and
            not GraphKv::KeepIdleRegion(0,true,5,4,8) and
            not GraphKv::KeepIdleRegion(0,false,0,0,8) and
            GraphKv::KeepIdleRegion(1,false,5,4,8)
    }

    calc def SharedPlacementBoundary {
        return : Boolean;
        attribute budget : Integer = GraphKv::OptionalPlacementPages(5,2,1);
        attribute share : Boolean = InferenceRegion::SamePhysicalParent(17,17,true,true,true);
        attribute holdBothLeaves : Integer = 12 + GraphKvCachePolicy::SharedParentCharge(0,false,240);
        attribute holdOtherAndLeaf : Integer = 1 + GraphKvCachePolicy::SharedParentCharge(1,false,240);
        attribute holdOtherAndParent : Integer = 2 + GraphKvCachePolicy::SharedParentCharge(2,true,240);
        GraphKvCachePolicy::ClosePlacementParent(true,0,true) and
            not GraphKvCachePolicy::ClosePlacementParent(true,1,true) and
            not GraphKvCachePolicy::ClosePlacementParent(false,0,true) and
            GraphKvCachePolicy::SkipExactPlacement(2,1,1) and
            not GraphKvCachePolicy::SkipExactPlacement(241,1,1) and
            share and budget == 2 and holdBothLeaves == 12 and holdOtherAndLeaf == 241 and
            holdOtherAndParent == 2 and GraphKvCachePolicy::SharedParentCharge(2,false,240) == 240 and
            GraphKvCachePolicy::RetentionMinimum(budget,3,true,1,240,0,2) == 241 and
            GraphKvCachePolicy::RetentionMinimum(budget,1,true,1,240,0,2) == 2 and
            GraphKvCachePolicy::RetentionMinimum(budget,1,false,1,240,0,2) == 241 and
            not InferenceRegion::SamePhysicalParent(17,18,true,true,true) and
            not InferenceRegion::SamePhysicalParent(17,17,true,false,true) and
            not InferenceRegion::SamePhysicalParent(17,17,true,true,false) and
            GraphKv::OptionalPlacementPages(2,1,2) < 0
    }

    calc def SharedReadWindowBoundary {
        return : Boolean;
        attribute qualified : Boolean = InferenceRegion::SamePhysicalParent(17,17,true,true,true);
        attribute enough : Boolean = GraphKv::LeaseTickFits(6,2,1,3,4,4);
        attribute original : Boolean = GraphKv::BindAttentionEvidence(true,17,17,true,true);
        qualified and enough and original and
            GraphKvCachePolicy::ReadWitnessGap(15,16,true) and
            not GraphKvCachePolicy::ReadWitnessGap(16,16,true) and
            not GraphKvCachePolicy::ReadWitnessGap(15,16,false) and
            GraphKvCachePolicy::WindowHandoff(9,12,6,10) == 9 and
            GraphKvCachePolicy::WindowHandoff(11,12,6,10) == -1 and
            GraphKvCachePolicy::WindowHandoff(7,8,9,12) == -1 and
            GraphKvCachePolicy::DenseWindowBudget(64,12,3,4) and
            not GraphKvCachePolicy::DenseWindowBudget(64,11,3,4) and
            not GraphKv::LeaseTickFits(6,2,1,4,4,4) and not GraphKv::LeaseTickFits(6,2,1,3,5,4) and
            ThreadActorWake::MayIssueReadWindow(2,1,3,3,1,4,7,7,enough,qualified) and
            not ThreadActorWake::MayIssueReadWindow(3,1,3,3,1,4,7,7,enough,qualified) and
            not ThreadActorWake::MayIssueReadWindow(2,1,3,3,1,4,7,8,enough,qualified) and
            not GraphKv::BindAttentionEvidence(true,17,18,true,true) and
            not GraphKv::BindAttentionEvidence(true,17,17,true,false)
    }

    calc def ProfilePricedWindowBoundary {
        return : Boolean;
        attribute longValue : Integer = InferenceProfilePricing::QuotePrice(1,0,10,10,10,9);
        attribute compactValue : Integer = InferenceProfilePricing::QuotePrice(2,2,5,10,10,9);
        attribute shortValue : Integer = InferenceProfilePricing::QuotePrice(4,0,1,10,10,9);
        attribute approved : Boolean = InferenceProfilePricing::MayPublishPrice(4,4,2,9,true,true,7,7);
        approved and not InferenceProfilePricing::MayPublishPrice(5,4,2,9,true,true,7,7) and
            not InferenceProfilePricing::MayPublishPrice(4,4,2,9,true,true,7,8) and
            GraphKvCachePolicy::CanReusePriceRegion(9,6,13,true,true,true) and
            not GraphKvCachePolicy::CanReusePriceRegion(14,6,13,true,true,true) and
            not GraphKvCachePolicy::CanReusePriceRegion(9,6,13,true,true,false) and
            longValue == 100 and compactValue == 85 and shortValue == 49 and
            GraphKvCachePolicy::PriceEdgeBound(0,85,longValue) and
            GraphKvCachePolicy::PriceEdgeBound(0,85,compactValue) and
            GraphKvCachePolicy::PriceEdgeBound(0,49,shortValue) and
            GraphKvCachePolicy::PriceEdgeBound(49,85,shortValue) and
            not GraphKvCachePolicy::PriceEdgeBound(0,85,45) and
            GraphKv::LeaseTickFits(4,2,1,1,1,1) and not GraphKv::LeaseTickFits(4,2,1,2,1,1) and
            ThreadActorWake::MayIssueReadWindow(0,1,1,1,1,2,8,8,true,approved) and
            not ThreadActorWake::MayIssueReadWindow(0,1,1,1,1,2,7,8,true,approved)
    }
}
