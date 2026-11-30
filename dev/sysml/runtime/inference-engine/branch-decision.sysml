// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package InferenceBranch {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import BranchIdentity::*;
    private import GraphIrSnapshots::*;
    private import ClauseReads::*;
    private import AscentClauseSelection::*;
    private import HostKvCustody::*;
    private import MetalRetirement::*;
    private import ClauseResumption::*;
    private import Kontinuum::KontinuumInvariant;

    item def BranchAuthority :> BranchInstanceKey {
        doc /* Shared serialization domain for one branch incarnation. Each operation reads live state at its own linearization point. */
    }

    item def ClauseRevisionCursor :> ClauseObservationQuery {
        attribute branchLive : Boolean;
    }

    item def ClauseCheckpoint :> BranchInstanceKey {
        attribute cutId : Integer;
        attribute branchGeneration : Integer;
        item controlContext;       // Gerbil prompt, suspended suffix and marks
        item modelPrefix;          // configuration, exact tokens, KV cursor and pending input
        item checkpointLease : HostKvLease;
        item decoderContext;       // incremental lexer/parser and sampling cursor
        item factSnapshot : DependencyFootprint;
        item outputBoundary;       // last committed clause and effect receipt references
    }
    calc def SameLogicalCut {
        in controlCut : Integer;
        in modelCut : Integer;
        in decoderCut : Integer;
        return : Boolean;
        controlCut == modelCut and modelCut == decoderCut
    }

    enum def ClauseDecision { enum ignoreReport; enum evaluateFully; enum keepCut; enum repairCut; }
    item def RepairReservation :> BranchInstanceKey {
        doc /* Work reserved by the branch actor at the compatible cut for one replacement generation. */
        attribute cutId : Integer;
        attribute generation : Integer;
        item target : GraphSnapshot;
    }
    calc def DecideClauseImpact {
        in currentInterval : Boolean;
        in observation : ObservationChange;
        return : ClauseDecision;
        if not currentInterval ? ClauseDecision::ignoreReport
        else if observation == ObservationChange::incomplete ? ClauseDecision::evaluateFully
        else if observation == ObservationChange::unchanged ? ClauseDecision::keepCut
        else ClauseDecision::repairCut
    }
    action def InstallClauseDecision {
        doc /* The Runtime.inference-engine branch actor compares and installs in one serialized operation. Full evaluation leaves the old cut pending. Keep preserves the wait and ticket. Repair reserves one replacement at the last compatible cut. */
        in item owner : BranchAuthority;
        in item impact : ClauseImpact;
        in item liveCursor : ClauseRevisionCursor;
        in item authoritativeHead : GraphSnapshot;
        out decision : ClauseDecision;
        out item nextCursor : ClauseRevisionCursor[0..1];
        out item replacement : RepairReservation[0..1];
        attribute matchesIdentity : Boolean =
            SameBranchInstance(owner.branchId, owner.incarnation, liveCursor.branchId, liveCursor.incarnation)
            and SameBranchInstance(impact.branchId, impact.incarnation, liveCursor.branchId, liveCursor.incarnation)
            and impact.cutId == liveCursor.cutId and impact.branchGeneration == liveCursor.generation
            and SameSnapshot(impact.evaluatedFrom, liveCursor.certifiedAt) and SameSnapshot(impact.evaluatedAt, authoritativeHead);
        assert constraint {
            decision == DecideClauseImpact(MatchesPendingInterval(impact.evaluatedFrom.revision,
                liveCursor.certifiedAt.revision, impact.evaluatedAt.revision, authoritativeHead.revision,
                matchesIdentity, liveCursor.branchLive), impact.observation)
        }
        assert constraint {
            (nextCursor->size() == 1) == MayInstallGraphDecision(impact.evaluatedFrom.revision,
                liveCursor.certifiedAt.revision, impact.evaluatedAt.revision, authoritativeHead.revision,
                matchesIdentity, impact.observation != ObservationChange::incomplete, liveCursor.branchLive)
        }
        assert constraint {
            nextCursor->size() == 0 or (nextCursor.branchLive and SameSnapshot(nextCursor.certifiedAt, authoritativeHead) and
                nextCursor.boundReads == impact.refreshedReads and
                SameBranchInstance(nextCursor.branchId, nextCursor.incarnation, liveCursor.branchId, liveCursor.incarnation))
        }
        assert constraint {
            (decision != ClauseDecision::keepCut or (nextCursor.generation == liveCursor.generation and nextCursor.cutId == liveCursor.cutId))
                and (decision != ClauseDecision::repairCut or nextCursor.generation == liveCursor.generation + 1)
        }
        assert constraint {
            (replacement->size() == 1) == (decision == ClauseDecision::repairCut)
        }
        assert constraint {
            replacement->size() == 0 or (
                SameBranchInstance(replacement.branchId, replacement.incarnation, nextCursor.branchId, nextCursor.incarnation)
                and replacement.cutId == nextCursor.cutId and replacement.generation == nextCursor.generation
                and SameSnapshot(replacement.target, nextCursor.certifiedAt))
        }
    }

    action def RevokeBranch {
        doc /* At the same branch authority decision, revoke resume and commit and close CPU borrow admission for this incarnation. Previously admitted users retain access through unwind. */
        in item owner : BranchAuthority;
        in item liveCursor : ClauseRevisionCursor;
        in item custody : BranchCpuCustody;
        out item revoked : Revocation;
        out item closedCustody : BranchCpuCustody;
        assert constraint {
            closedCustody.admissionClosed and closedCustody.hostAttached == custody.hostAttached
                and closedCustody.outstandingIds == custody.outstandingIds
                and SameBranchInstance(owner.branchId, owner.incarnation, custody.branchId, custody.incarnation)
                and SameBranchInstance(revoked.branchId, revoked.incarnation, custody.branchId, custody.incarnation)
                and SameBranchInstance(closedCustody.branchId, closedCustody.incarnation, custody.branchId, custody.incarnation)
        }
    }
    action def AuthorizeTicketUse {
        doc /* At claim and again at append, match the original result row's branch instance, submission key, ticketId, cut and generation to the live binding and check the then-current head. Preserve the original binding with the payload. */
        in item owner : BranchAuthority;
        in item completedTicket : VerificationTicket;
        in item currentCursor : ClauseRevisionCursor;
        in item authoritativeHead : GraphSnapshot;
        in item boundTicket : VerificationTicket[0..1];
        out permitted : Boolean;
        assert constraint {
            permitted == (boundTicket->size() == 1 and
                SameBranchInstance(owner.branchId, owner.incarnation, currentCursor.branchId, currentCursor.incarnation) and
                SameBranchInstance(completedTicket.branchId, completedTicket.incarnation, currentCursor.branchId, currentCursor.incarnation) and
                completedTicket.cutId == currentCursor.cutId and completedTicket.branchGeneration == currentCursor.generation and
                SameTicketBinding(completedTicket, boundTicket) and currentCursor.branchLive and SameSnapshot(currentCursor.certifiedAt, authoritativeHead))
        }
    }
    calc def SameTicketBinding {
        in row : VerificationTicket;
        in expected : VerificationTicket;
        return : Boolean;
        SameBranchInstance(row.branchId, row.incarnation, expected.branchId, expected.incarnation)
            and row.cutId == expected.cutId and row.branchGeneration == expected.branchGeneration
            and row.ticketId == expected.ticketId and SameSnapshot(row.submittedAt, expected.submittedAt)
            and SameMetalSubmission(row.submissionKey.queueInstance, row.submissionKey.slotId, row.submissionKey.submitEpoch,
                expected.submissionKey.queueInstance, expected.submissionKey.slotId, expected.submissionKey.submitEpoch)
    }
    action def ClaimClauseResume {
        doc /* The wake routes the worker. Only the branch owner can issue the grant, after checking live graph clearance and consuming this wait's one-shot permit. */
        in item runnable : BranchInstanceKey;
        in item installed : ClauseRevisionCursor;
        in permitAvailable : Boolean;
        action check : AuthorizeTicketUse;
        out item claim : ClaimedResume[0..1];
        assert constraint {
            (claim->size() == 1) == (check.permitted and permitAvailable and
                SameBranchInstance(runnable.branchId, runnable.incarnation, check.owner.branchId, check.owner.incarnation) and
                SameBranchInstance(installed.branchId, installed.incarnation, check.currentCursor.branchId, check.currentCursor.incarnation) and
                installed.cutId == check.currentCursor.cutId and installed.generation == check.currentCursor.generation)
        }
        assert constraint {
            claim->size() == 0 or (
                SameBranchInstance(claim.branchId, claim.incarnation, check.completedTicket.branchId, check.completedTicket.incarnation)
                and claim.cutId == check.completedTicket.cutId and claim.generation == check.completedTicket.branchGeneration
                and claim.ticketId == check.completedTicket.ticketId)
        }
    }

    item def HeadAdvanced;
    item def KeepInstalled;
    item def RepairInstalled;
    item def BranchRevoked;
    state def GraphClearance {
        entry; then certified;
        state certified;
        state awaitingDecision;
        state revoked;
        transition first certified accept HeadAdvanced then awaitingDecision;
        transition first awaitingDecision accept HeadAdvanced then awaitingDecision;
        transition first awaitingDecision accept KeepInstalled then certified;
        transition first awaitingDecision accept RepairInstalled then certified;
        transition first certified accept BranchRevoked then revoked;
        transition first awaitingDecision accept BranchRevoked then revoked;
    }

    calc def MatchesPendingInterval {
        in decisionBase : Integer;
        in certifiedRevision : Integer;
        in decisionTarget : Integer;
        in publishedRevision : Integer;
        in identityMatches : Boolean;
        in branchLive : Boolean;
        return : Boolean;
        branchLive and identityMatches and decisionBase == certifiedRevision and
            decisionTarget == publishedRevision and decisionBase < decisionTarget
    }
    calc def MayInstallGraphDecision {
        in decisionBase : Integer;
        in certifiedRevision : Integer;
        in decisionTarget : Integer;
        in publishedRevision : Integer;
        in identityMatches : Boolean;
        in selectionComplete : Boolean;
        in branchLive : Boolean;
        return : Boolean;
        selectionComplete and MatchesPendingInterval(decisionBase, certifiedRevision, decisionTarget,
            publishedRevision, identityMatches, branchLive)
    }
    calc def TicketHasGraphClearance {
        in certifiedRevision : Integer;
        in publishedRevision : Integer;
        in ticketMatchesLiveCut : Boolean;
        in branchLive : Boolean;
        return : Boolean;
        branchLive and ticketMatchesLiveCut and certifiedRevision == publishedRevision
    }
    calc def MayPublishClause {
        in sameCut : Boolean;
        in liveGeneration : Boolean;
        in factsCurrent : Boolean;
        in targetAccepted : Boolean;
        in clauseValid : Boolean;
        return : Boolean;
        sameCut and liveGeneration and factsCurrent and targetAccepted and clauseValid
    }
    requirement <'REQ-CONT-CUT'> coherentClauseCapture : 'KontinuumInvariant' {
        doc /* Capture the delimited Scheme suffix and the owned inference state at one logical clause boundary. The branch owner publishes the bundle only after all retains succeed. */
    }
    requirement <'REQ-CONT-PUBLISH'> conditionalClausePublication : 'KontinuumInvariant' {
        doc /* A one-shot resume consumes a branch permit. The branch owner checks MayPublishClause again at publication. Published output and external receipts survive rollback. */
    }

    item checkpoint : ClauseCheckpoint[0..*];
    item revisionCursor : ClauseRevisionCursor[0..*];
    dependency captureUsesCutAgreement from coherentClauseCapture to SameLogicalCut;
    dependency installationUsesGuard from InstallClauseDecision to MayInstallGraphDecision;
    dependency ticketUseChecksHead from AuthorizeTicketUse to TicketHasGraphClearance;
    dependency ownerSelectsBranchAction from InstallClauseDecision to DecideClauseImpact;
    dependency cursorFollowsClearance from ClauseRevisionCursor to GraphClearance;
    dependency publicationUsesGuards from conditionalClausePublication to MayPublishClause;
}
