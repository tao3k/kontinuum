// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GraphKv {
    private import ScalarValues::*;
    private import SequenceFunctions::*;
    private import ControlFunctions::forAll;
    private import GraphIrSnapshots::GraphSnapshot;
    private import InferenceBranch::ClauseCheckpoint;
    private import BranchIdentity::BranchInstanceKey;
    private import Kontinuum::kontinuumEngine;

    item def PageVersion {
        doc /* Identity within a runtime instance. A new allocation of a slot has a new generation. */
        attribute arenaId : Integer;
        attribute slotId : Integer;
        attribute allocationGeneration : Integer;
    }
    item def KvRootVersion {
        doc /* An immutable descriptor. Each reference denotes the canonical page version in its arena. */
        attribute rootId : Integer;
        attribute version : Integer;
        ref item covers : PageVersion[0..*];
    }
    item def CutRoots {
        ref item cut : ClauseCheckpoint;
        ref item anchorRoot : KvRootVersion;
        ref item roots : KvRootVersion[1..*];
        assert constraint { roots->includes(anchorRoot) }
    }
    item def SubmissionLease {
        doc /* Key is unique over the issuer lifetime, including any delayed notice. A Metal adapter can key by queue instance, slot and submit epoch. Rows carry their own branch and generation when a command is batched. */
        attribute issuerIncarnation : Integer;
        attribute submissionId : Integer;
        ref item leases : KvRootVersion[1..*];
    }
    calc def MaySpendFirstTimeoutRead {
        doc /* The recurrent-state owner gates the first KV bind/read/submit.
           The retained Completion carries Timeout(key). The actor presents
           the published path and a pinned, currently usable page generation.
           Consuming the one-shot admission is part of accepting that read. */
        in item held : ThreadActorWake::TimeoutWaitKey; in item request : ThreadActorWake::TimeoutWaitKey;
        in item leaseKey : ThreadActorWake::TimeoutWaitKey;
        in completed : Boolean; in unused : Boolean; in authorizedRoot : Integer;
        in liveRoot : Integer; in leaseRoot : Integer; in leasePage : Integer;
        in residentPage : Integer; return : Boolean;
        completed and unused and ThreadActorWake::SameTimeoutWait(held,request) and
            ThreadActorWake::SameTimeoutWait(held,leaseKey) and authorizedRoot>=0 and
            liveRoot==authorizedRoot and leaseRoot==liveRoot and leasePage>=0 and leasePage==residentPage
    }
    calc def HomeFirstReadStep {
        doc /* 2 posted, 3 original accepted command with a retained page
           pin, 4 original command has executed its load, 5 result visible.
           Operation 1 belongs to the KV owner, 2 to the issuing backend
           command's private execution, 3 to its completion collector. */
        in stage : Integer; in operation : Integer; in sameEffect : Boolean; in maySpend : Boolean;
        in originalCommand : Boolean; in pinMatches : Boolean; return : Integer;
        if not sameEffect ? stage
        else if stage==2 and operation==1 and maySpend ? 3
        else if stage==3 and operation==2 and originalCommand and pinMatches ? 4
        else if stage==4 and operation==3 and originalCommand ? 5 else stage
    }
    calc def SameIssue {
        in a : SubmissionLease; in b : SubmissionLease;
        return : Boolean;
        a.issuerIncarnation == b.issuerIncarnation and a.submissionId == b.submissionId
    }
    item def CustodyView {
        doc /* Immutable observation of serialized physical state at the resource owner. All roots and page references in one view are canonical and generation qualified. */
        attribute observationVersion : Integer;
        ref item live : SubmissionLease[0..*];
        assert constraint { live->forAll { in a : SubmissionLease;
            live->forAll { in b : SubmissionLease; not SameIssue(a,b) or a == b } } }
    }
    calc def HoldsAt {
        in observed : CustodyView; in p : PageVersion;
        return : Boolean;
        not (observed.live->forAll { in t : SubmissionLease;
            t.leases->forAll { in r : KvRootVersion; r.covers->excludes(p) } })
    }
    action def RetireOne {
        doc /* The substrate has correlated the notice to its immutable submission key. Cancellation by a branch does not supply a completion. All other holds persist. */
        in item beforeView : CustodyView;
        in item notice : SubmissionLease;
        in completed : Boolean;
        out item afterView : CustodyView;
        attribute changes : Boolean = completed and not (beforeView.live->forAll {
            in t : SubmissionLease; not SameIssue(t,notice) });
        assert constraint { afterView.observationVersion == beforeView.observationVersion + (if changes ? 1 else 0) }
        assert constraint { beforeView.live->forAll { in t : SubmissionLease;
            afterView.live->includes(t) == (not completed or not SameIssue(t,notice)) } }
        assert constraint { afterView.live->forAll { in t : SubmissionLease; beforeView.live->includes(t) } }
    }
    action def AdmitRecovery {
        doc /* ASCENT ranks admitted profiles using the observed headroom and service envelope. At dispatch the resource owner checks the same live version and atomically reserves the union or retries. The actor separately checks its revision, incarnation, generation, effect and commit cursor before adoption. */
        in item evaluated : CustodyView; in item currentView : CustodyView;
        in item checkpoint : CutRoots; in item owner : BranchInstanceKey;
        in item kept : KvRootVersion[0..*]; in item scratch : PageVersion[0..*];
        in item occupied : PageVersion[0..*]; in budgetPages : Integer;
        in retainCut : Boolean; in stillAuthorized : Boolean;
        assert constraint { kept->forAll { in r : KvRootVersion; checkpoint.roots->includes(r) } }
        assert constraint { kept->includes(checkpoint.anchorRoot) and
            (if retainCut ? checkpoint.roots->forAll { in r : KvRootVersion; kept->includes(r) }
             else kept->size() == 1) }
        assert constraint { scratch->forAll { in p : PageVersion; not HoldsAt(evaluated,p) and
            kept->forAll { in r : KvRootVersion; r.covers->excludes(p) } } }
        assert constraint { kept->forAll { in r : KvRootVersion;
            r.covers->forAll { in p : PageVersion; occupied->includes(p) } } }
        assert constraint { evaluated.live->forAll { in t : SubmissionLease;
            t.leases->forAll { in r : KvRootVersion; r.covers->forAll { in p : PageVersion; occupied->includes(p) } } } }
        assert constraint { scratch->forAll { in p : PageVersion; occupied->includes(p) } }
        assert constraint { occupied->forAll { in p : PageVersion; scratch->includes(p) or HoldsAt(evaluated,p)
            or not (kept->forAll { in r : KvRootVersion; r.covers->excludes(p) }) } }
        out admitted : Boolean = evaluated == currentView and stillAuthorized and
            occupied->size() <= budgetPages;
    }
    calc def WorstWaitWins {
        in replayNow : Integer; in firstOrder : Integer; in oppositeOrder : Integer;
        return : Boolean;
        firstOrder < replayNow and oppositeOrder < replayNow
    }
    calc def CanResumeC4Prefix {
        doc /* The state owner attests the resident backing at this cut, its live scope,
           numeric/position binding and access rights. Compare full-prompt tokenizer
           outputs. Positive cuts leave one requested input pending for this ABI. */
        in resident : Integer[0..*] ordered nonunique; in requested : Integer[0..*] ordered nonunique;
        in cut : Integer; in liveBoundStateAtCut : Boolean; return : Boolean;
        if not liveBoundStateAtCut or cut <= 0 or cut >= requested->size() or cut > resident->size()
        ? false else (1..cut)->forAll { in i : Integer; resident#(i) == requested#(i) }
    }
    calc def SlotEditPageKind {
        doc /* Dense KV, zero-based page, pinned fork, positive remaining suffix.
           0 shares a complete old page, 1 detaches a partly valid shared page
           on first write, 2 allocates a fresh page. -1 is outside the request. */
        in page : Integer; in width : Integer; in cut : Integer; in total : Integer; return : Integer;
        if page < 0 or width <= 0 or cut < 0 or cut >= total or page*width >= total ? -1
        else if (page+1)*width <= cut ? 0 else if page*width < cut ? 1 else 2
    }
    calc def SealedResidualCut {
        doc /* A qualified tokenizer supplies a sealed stable prefix count
           and matching residual token count at the two exact suffix cursors.
           Custody checks the donor, grant and numeric bindings. Zero means
           this offer supplies no reusable rows. Keep one pending input. */
        in boundAndLive : Boolean; in seamProved : Boolean;
        in anchor : Integer; in residual : Integer; in donorExtent : Integer; in wanted : Integer;
        return : Integer;
        if not (boundAndLive and seamProved) or wanted<=0 or donorExtent<0 or anchor<0 or
            residual<0 or anchor+residual>wanted ? 0
        else if donorExtent<=anchor+residual and donorExtent<wanted ? donorExtent
        else if anchor+residual>=wanted ? wanted-1 else anchor+residual
    }
    calc def CanBindLayerRepair {
        doc /* A continuation requests the complete new KV image and a final
           hidden row. Bind all advertised clean rows under a live source lease,
           reserve changed pages for COW, and expose the new root only under the
           current branch grant. An unavailable optional hidden checkpoint is
           resolved as a miss before planning. */
        in tokenFrame : Boolean; in certifiedOperators : Boolean; in sameNumericBinding : Boolean;
        in residentDonorLease : Boolean; in cowBudget : Boolean; in currentGrant : Boolean;
        return : Boolean;
        tokenFrame and certifiedOperators and sameNumericBinding and residentDonorLease and
            cowBudget and currentGrant
    }
    calc def MayAttachStructuralKV {
        doc /* Bind the absolute positions, operator, numeric and model
           versions. Dense decoder history or a registered local/independent
           producer footprint covers all numerical reads. Check the physical
           generation, visibility and scope under current branch custody. */
        in sameTokens : Boolean; in sameProducerBinding : Boolean; in sameReads : Boolean;
        in liveAuthorized : Boolean; return : Boolean;
        sameTokens and sameProducerBinding and sameReads and liveAuthorized
    }
    item def ArchiveCut {
        doc /* Read-only evidence across the engine. The application publishes an immutable manifest for a causally closed cut after its graph chunks are complete. Event watermarks are log positions, independent of device completion order. */
        ref item head : GraphSnapshot;
        attribute applicationSchema : String;
        attribute archiveId : String;
        attribute runtimeIncarnation : Integer;
        attribute custodyVersion : Integer;
        attribute producerWatermarks : Integer[1..*] ordered;
        attribute producerIds : Integer[1..*] ordered;
        attribute effectCursor : Integer;
        attribute outputCursor : Integer;
        attribute chunkManifestDigest : String;
        assert constraint { producerIds->size() == producerWatermarks->size() }
    }
    dependency registerClosure from CutRoots to kontinuumEngine::runtimePlane::recurrentState;
    dependency publishEvidence from ArchiveCut to kontinuumEngine::compilerPlane::graphIr;
    dependency rankCandidate from WorstWaitWins to kontinuumEngine::compilerPlane::ascentScheduler;
    dependency reserveAtOwner from AdmitRecovery to kontinuumEngine::runtimePlane::recurrentState;
    dependency correlateCompletion from RetireOne to kontinuumEngine::kernelPlane::substrate;

    item def IssuedPageLease {
        item issuer : ThreadActorWake::PoolIssuer; attribute serial : Integer;
        doc /* Exact original record supplies work, row and page generations.
           binding denotes this immutable record in the scoped receipt namespace. */
        attribute ticketBinding : Integer;
    }
    calc def RetireAfterRestart {
        doc /* 0 refuses or awaits evidence, 1 proposes a return of the stored
           pages, 2 acknowledges a settled original without releasing again.
           A proposal needs a current owner turn and successful root CAS. */
        in currentPool : Integer; in verifiedTerminal : Boolean;
        in item recorded : IssuedPageLease; in item notice : IssuedPageLease;
        in live : Boolean; in settled : Boolean; return : Integer;
        if not verifiedTerminal or recorded.issuer.pool != currentPool or
            not ThreadActorWake::SamePoolIssuer(recorded.issuer,notice.issuer) or
            recorded.serial != notice.serial or recorded.ticketBinding != notice.ticketBinding or live == settled ? 0
        else if live ? 1 else 2
    }
    calc def CanForgetOriginalReceipt {
        doc /* Native collector reads the published pool directory. The settled lease retains the
           original ticket and page generations after native record credit is returned. */
        in currentPool : Integer; in ready : Boolean; in item ledger : IssuedPageLease;
        in item receipt : IssuedPageLease; in rootLive : Boolean; in rootDone : Boolean; return : Boolean;
        RetireAfterRestart(currentPool,ready,ledger,receipt,rootLive,rootDone) == 2
    }

    calc def BindAttentionEvidence {
        doc /* The interned key binds the complete query group, positions, masks, bias,
           model, layer, original dispatch, scope and word layout. The owner holds the
           published donor through its native ticket and checks the current actor grant. */
        in journalCurrent : Boolean; in savedKey : Integer; in demandedKey : Integer;
        in retained : Boolean; in authorized : Boolean; return : Boolean;
        journalCurrent and retained and authorized and savedKey >= 0 and savedKey == demandedKey
    }

    calc def KeepIdleRegion {
        doc /* One optional materialized result in a stable sharing domain. Mandatory
           ticket holds survive cache eviction. When no hold exists, the state owner
           can keep the entry only if it has room and the next rent stays below refill. */
        in mandatoryHolds : Integer; in room : Boolean; in paid : Integer;
        in nextRent : Integer; in refill : Integer; return : Boolean;
        mandatoryHolds > 0 or (mandatoryHolds == 0 and room and paid >= 0 and
            nextRent >= 0 and refill > 0 and paid + nextRent < refill)
    }

    calc def OptionalPlacementPages {
        doc /* Reservations are disjoint physical pages, including peak scratch and
           original in-flight holds. A negative result rejects this wave. */
        in capacity : Integer; in fixedPages : Integer; in peakScratch : Integer; return : Integer;
        if capacity < 0 or fixedPages < 0 or peakScratch < 0 or capacity < fixedPages + peakScratch
            ? -1 else capacity - fixedPages - peakScratch
    }

    calc def LeaseTickFits {
        doc /* Per tick of the combined calendar. Charge distinct physical generations,
           original ticket holds through retirement, peak scratch and fanout service.
           Fixed and selected page classes are disjoint. */
        in pages : Integer; in fixedPages : Integer; in peakScratch : Integer;
        in selectedPages : Integer; in handoffs : Integer; in bookedHandoffs : Integer;
        return : Boolean;
        selectedPages >= 0 and OptionalPlacementPages(pages,fixedPages,peakScratch) >= selectedPages
            and handoffs >= 0 and bookedHandoffs >= handoffs
    }
}
