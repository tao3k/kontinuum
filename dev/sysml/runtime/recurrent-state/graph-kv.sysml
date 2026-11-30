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
    calc def SameIssue {
        in a : SubmissionLease; in b : SubmissionLease;
        return : Boolean;
        a.issuerIncarnation == b.issuerIncarnation and a.submissionId == b.submissionId
    }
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
}
