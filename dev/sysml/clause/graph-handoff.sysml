// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GraphClauseHandoff {
    private import BranchIdentity::*;
    private import GraphIrSnapshots::*;
    private import AscentClauseSelection::*;
    private import HostKvCustody::*;
    private import MetalRetirement::*;
    private import ThreadActorWake::*;
    private import InferenceBranch::*;
    private import ClauseResumption::*;
    private import ClauseFullEvaluation::*;
    private import Kontinuum::KontinuumInvariant;

    action def ReconcileGraphClause {
        doc /* Optional workflow for a suspended clause which follows changing graph facts. The indexed selector and full evaluator each post an independent mailbox message. Each delivery starts a new branch actor turn with fresh cursor, head and pending work. */
        in item preparedChange : GraphChange;
        in item headAtPublication : GraphSnapshot;
        in item selectedCursor : ClauseRevisionCursor;
        in item owner : BranchAuthority;
        in item cursorAtInstall : ClauseRevisionCursor;
        in item headAtInstall : GraphSnapshot;
        in item pendingAtDelivery : FullEvaluation[0..1];
        out item pendingAfterDelivery : FullEvaluation[0..1];
        in item headAtClaim : GraphSnapshot;
        in item cursorAtClaim : ClauseRevisionCursor;
        in item bindingAtClaim : VerificationTicket[0..1];
        in permitAtClaim : ScalarValues::Boolean;
        in item headAtAppend : GraphSnapshot;
        in item cursorAtAppend : ClauseRevisionCursor;
        in item bindingAtAppend : VerificationTicket[0..1];
        in item submission : VerificationTicket;
        in item outstanding : MetalSubmissionRecord;
        out item replacementWork : RepairReservation[0..1];
        action publishGraph : PublishPooSnapshot;
        action classifyReads : SelectClauseObservations;
        item indexed : ImpactNotice { attribute :>> fromFullEvaluation = false; }
        action postIndexed send indexed to owner;
        action receiveImpact accept delivered : ImpactNotice;
        action route : RouteClauseImpact;
        action fullEvaluation : EvaluateClauseFully;
        action postFull send fullEvaluation.reply to owner;
        action installVerdict : InstallClauseDecision;
        action callback : SignalGpuCompletion;
        action retireFence : RetireGpuFence;
        action wakeWorker : RouteFiberWake;
        action claimResult : ClaimClauseResume;
        action invokeSuffix : ResumeClauseContinuation;
        action checkAppend : AuthorizeTicketUse;
        bind owner = installVerdict.owner;
        bind owner = claimResult.check.owner;
        bind owner = checkAppend.owner;
        bind preparedChange = publishGraph.prepared;
        bind headAtPublication = publishGraph.authoritativeBase;
        flow from publishGraph.published to classifyReads.published;
        bind selectedCursor = classifyReads.query;
        bind classifyReads.impact = indexed.report;
        first classifyReads then postIndexed;
        flow from receiveImpact.delivered to route.notice;
        bind owner = route.owner;
        bind cursorAtInstall = route.cursor;
        bind headAtInstall = route.head;
        bind pendingAtDelivery = route.pending;
        bind pendingAfterDelivery = route.pendingAfter;
        flow from route.dispatch to fullEvaluation.work;
        first fullEvaluation then postFull;
        flow from route.installable to installVerdict.impact;
        bind cursorAtInstall = installVerdict.liveCursor;
        bind headAtInstall = installVerdict.authoritativeHead;
        bind replacementWork = installVerdict.replacement;
        bind submission.submissionKey = callback.submittedKey;
        bind outstanding = retireFence.outstanding;
        flow from callback.notice to retireFence.notice;
        flow from retireFence.completedTicket to wakeWorker.target;
        flow from wakeWorker.runnable to claimResult.runnable;
        bind headAtClaim = claimResult.check.authoritativeHead;
        bind cursorAtClaim = claimResult.check.currentCursor;
        bind bindingAtClaim = claimResult.check.boundTicket;
        bind permitAtClaim = claimResult.permitAvailable;
        flow from retireFence.completedTicket to claimResult.check.completedTicket;
        flow from installVerdict.nextCursor to claimResult.installed;
        flow from claimResult.claim to invokeSuffix.claim;
        first invokeSuffix then checkAppend;
        flow from retireFence.completedTicket to checkAppend.completedTicket;
        bind cursorAtAppend = checkAppend.currentCursor;
        bind bindingAtAppend = checkAppend.boundTicket;
        bind headAtAppend = checkAppend.authoritativeHead;
    }
    action def CancelGraphClause {
        doc /* The Gerbil mailbox may deliver the receipt produced at close or by ReturnRevokedCpuBorrow later, including a replay after rebind. Host detach and device retirement may finish in either order. */
        in item owner : BranchAuthority;
        in item cursorAtCancel : ClauseRevisionCursor;
        in item custodyAtCancel : BranchCpuCustody;
        out item receiptAtClose : CpuQuiescence[0..1];
        out item pendingAfterRevocation : FullEvaluation[0..1];
        assert constraint { pendingAfterRevocation->SequenceFunctions::size() == 0 }
        action reconcile : ReconcileGraphClause;
        action revokePermit : RevokeBranch;
        action acknowledge : AcknowledgeCpuQuiescence;
        action receiveReceipt accept deliveredReceipt : CpuQuiescence;
        action resolveReceipt : ResolveCpuReceipt;
        action releaseHost : DrainHostKv;
        bind owner = reconcile.owner;
        bind owner = revokePermit.owner;
        bind cursorAtCancel = revokePermit.liveCursor;
        bind custodyAtCancel = revokePermit.custody;
        flow from revokePermit.closedCustody to acknowledge.custody;
        flow from revokePermit.revoked to acknowledge.revoked;
        bind receiptAtClose = acknowledge.acknowledgment;
        flow from receiveReceipt.deliveredReceipt to resolveReceipt.acknowledgment;
        flow from resolveReceipt.record to releaseHost.custodyAtDelivery;
        flow from receiveReceipt.deliveredReceipt to releaseHost.acknowledgment;
    }

    item def Submitted;
    item def CurrentFence;
    item def ObsoleteFence;
    item def Claimed;
    item def ClausePublished;
    state def TicketLifecycle {
        entry; then fresh;
        state fresh;
        state inFlight;
        state ready;
        state consumed;
        state published;
        state retired;
        transition first fresh accept Submitted then inFlight;
        transition first inFlight accept CurrentFence then ready;
        transition first inFlight accept ObsoleteFence then retired;
        transition first ready accept Claimed then consumed;
        transition first consumed accept ClausePublished then published;
    }
    dependency ticketFollowsLifecycle from VerificationTicket to TicketLifecycle;

    requirement <'REQ-GRAPH-HANDOFF'> graphOrderedClauseHandoff : 'KontinuumInvariant' {
        doc /* POO publication fences claims and commits immediately. Ascent selects from the cut's certified base to the published head. Gerbil installs a complete current decision once. Keep preserves the ticket and refreshes reads. Repair replaces the generation and reserves one work key. Fence retirement is independent of clearance. */
    }
    requirement <'REQ-CANCEL-CUSTODY'> cancellationCustody : 'KontinuumInvariant' {
        doc /* Revocation closes all resume and publication permits for the branch. Host safe-drain and device retirement debit each named retain once. A slab can be reused after its last holder releases it. */
    }

    dependency handoffDefinesFlow from graphOrderedClauseHandoff to ReconcileGraphClause;
    dependency cancelRefinesGraphHandoff from graphOrderedClauseHandoff to CancelGraphClause;
    dependency cancelNamesOwners from cancellationCustody to CancelGraphClause;
    dependency graphHandoffUsesTicket from graphOrderedClauseHandoff to TicketLifecycle;
}
