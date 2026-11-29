// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CodeEditHandoff {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import Kontinuum::kontinuumEngine;
    private import EditRoundOwner::*;
    private import EditKvCursor::*;
    private import EditKvPages::*;
    private import EditVerifier::*;
    private import ThreadActorWake::RouteFiberWake;
    private import ClauseResumption::ResumeClauseContinuation;

    calc def Edit00MismatchExample {
        doc /* Relative to a page boundary near the rename. Six slots precede the pending input. The third draft ID is the first differing piece of total. IDs, page width and alignment are illustrative. */
        return : Boolean;
        attribute draft : Integer[6] ordered nonunique = (11,22,33,44,55,66);
        attribute predictions : Integer[7] ordered nonunique = (11,22,27,44,55,66,77);
        attribute matched : Integer = MatchedEditPrefix(draft, predictions, 0);
        attribute emitted : Integer = EmittedEditTokens(matched, 7);
        attribute keptEnd : Integer = 6 + emitted;
        attribute writtenEnd : Integer = 6 + predictions->size();
        matched == 2 and predictions#(emitted) == 27 and keptEnd == 9 and
            ExtendsEditPages((41,42), 6, (41,72,73,74), 4, true) and
            IsInPlaceCut((41,72,73,74), writtenEnd, (41,72,73), keptEnd, 4) and
            VisibleSlots(keptEnd, 4, 2) == 1 and VisibleSlots(keptEnd, 4, 3) == 0
    }

    calc def StepCVerificationBoundary {
        doc /* Each successful scalar or linear speculative call supplies exactly K+1 rows. A full hit includes the bonus; the next forward feeds it at the new exclusive cursor. */
        return : Boolean;
        attribute draft : Integer[2] ordered nonunique = (11,22);
        attribute hit : Integer[3] ordered nonunique = (11,22,77);
        attribute miss : Integer[3] ordered nonunique = (11,27,77);
        attribute nh : Integer = VerifiedReturnCount(draft,hit);
        attribute nm : Integer = VerifiedReturnCount(draft,miss);
        nh == 3 and hit#(nh) == 77 and nm == 2 and miss#(nm) == 27 and
            VerifiedReturnCount(draft,(8,22,77)) == 1 and VerifiedReturnCount((),7) == 1 and
            VerifiedReturnCount(draft,(11,22)) == 0 and VerifiedReturnCount(draft,(11,22,77,88)) == 0
    }

    action def CodeEditRound {
        doc /* C starts from the same usable prefix, nonempty text proposal and target cursor as B. A proposal miss takes a plain decode step outside this action. The actor reads the wait record on each activation. Issue once on fresh. On ready, consume the retained rows and resume after the submit. */
        in item proposal : EditBlock;
        in item custodyAtService : EditWriterCustody;
        in item availableWindow : PreparedEditWindow[0..1];
        in phaseAtService : EditPhase;
        in currentLiveWait : Boolean;
        in usableKv : Boolean;
        in item originalFlight : EditFlight[0..1];
        in item retainedRows : EditRows[0..1];
        out nextPhase : EditPhase;
        out item issuedFlight : EditFlight[0..1];
        out item rowsForDelivery : EditRows[0..1];
        out item acceptedCursor : EditCursor[0..1];
        action service : ServiceEditWait;
        action evaluateDraft : VerifyEditBlock[0..1];
        action reduceRows : AcceptEditRows[0..1];
        action adopt : AdoptEditPrefix[0..1];
        action resumeEdit : ResumeClauseContinuation[0..1];
        bind proposal = service.work;
        bind custodyAtService = service.custody;
        bind availableWindow = service.availableWindow;
        bind phaseAtService = service.phase;
        bind currentLiveWait = service.currentLiveWait;
        bind usableKv = service.usableKv;
        bind originalFlight = service.boundFlight;
        bind retainedRows = service.available;
        bind nextPhase = service.nextPhase;
        assert constraint { evaluateDraft->size() == service.toVerify->size() }
        assert constraint { reduceRows->size() == service.toAccept->size()
            and adopt->size() == reduceRows->size() and resumeEdit->size() == service.grant->size() }
        flow from service.toVerify to evaluateDraft.work;
        flow from service.toUse to evaluateDraft.window;
        bind issuedFlight = evaluateDraft.flight;
        bind rowsForDelivery = evaluateDraft.rows;
        flow from service.toAccept to reduceRows.rows;
        flow from reduceRows.rows.flight.work.inputCursor to adopt.before;
        flow from reduceRows.rows.verifiedTail to adopt.verifiedTail;
        flow from reduceRows.rows.flight.work.draft to adopt.draft;
        flow from reduceRows.emitted to adopt.emitted;
        flow from reduceRows.lastEmitted to adopt.lastEmitted;
        bind acceptedCursor = adopt.resultCursor;
        flow from service.grant to resumeEdit.claim;
        first adopt then resumeEdit;
    }

    action def DeliverEditCompletion {
        doc /* A successful device completion arrives independently of servicing. Resolve the wait's phase and bound flight at delivery. The actor stores retainedRows and nextPhase before the scheduler wakes it for CodeEditRound. */
        in item rowsForDelivery : EditRows;
        in phaseAtDelivery : EditPhase;
        in currentLiveWait : Boolean;
        in item originalFlight : EditFlight[0..1];
        out nextPhase : EditPhase;
        out item retainedRows : EditRows[0..1];
        action recordRows : RecordEditCompletion;
        action wake : RouteFiberWake[0..1];
        bind rowsForDelivery = recordRows.delivered;
        bind phaseAtDelivery = recordRows.phase;
        bind currentLiveWait = recordRows.currentLiveWait;
        bind originalFlight = recordRows.boundFlight;
        bind nextPhase = recordRows.nextPhase;
        bind retainedRows = recordRows.retained;
        assert constraint { wake->size() == retainedRows->size() }
        flow from recordRows.retained.flight.work to wake.target;
    }

    dependency actorOwnsEditRound from ServiceEditWait to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency actorRetainsEditRows from RecordEditCompletion to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency substrateComputesTargetRows from VerifyEditBlock to kontinuumEngine::kernelPlane::substrate;
    dependency actorAcceptsDraft from AcceptEditRows to kontinuumEngine::runtimePlane::inferenceEngine;
    dependency recurrentStateOwnsAcceptedTail from AdoptEditPrefix to kontinuumEngine::runtimePlane::recurrentState;
    dependency schedulerRoutesEditWake from RouteFiberWake to kontinuumEngine::runtimePlane::threadScheduler;
    dependency continuationOwnsEditSuffix from ResumeClauseContinuation to kontinuumEngine::runtimePlane::continuation;
}
