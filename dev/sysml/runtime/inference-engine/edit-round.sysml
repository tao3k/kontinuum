// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package EditRoundOwner {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import MetalRetirement::SameMetalSubmission;
    private import EditVerifier::*;
    private import ClauseResumption::ClaimedResume;
    private import BranchIdentity::BranchInstanceKey;

    enum def EditWriter { enum branchActor; enum deviceCommand; enum noWriter; }
    calc def EditWriteAuthority {
        in live : Boolean;
        in parked : Boolean;
        in hasUnretiredWriter : Boolean;
        return : EditWriter;
        if hasUnretiredWriter ? EditWriter::deviceCommand
        else if live and not parked ? EditWriter::branchActor else EditWriter::noWriter
    }
    item def EditWriterCustody :> BranchInstanceKey {
        doc /* Actor-owned record, observed by the serial mailbox handler. A submitted device writer keeps only its original extent. Parking publishes no host writer; waking an actor never retires a device command. */
        attribute generation : Integer;
        attribute live : Boolean;
        attribute parked : Boolean;
        item unretiredWriter : EditFlight[0..1];
        attribute authority : EditWriter = EditWriteAuthority(live, parked, unretiredWriter->size() == 1);
        assert constraint { unretiredWriter->size() == 0 or
            (unretiredWriter.work.branchId == branchId and unretiredWriter.work.incarnation == incarnation) }
    }
    enum def EditPhase { enum fresh; enum submitted; enum ready; enum consumed; }
    enum def EditRoute { enum submit; enum waitForCapacity; enum waitForRows; enum useRows; enum ignore; enum recoverState; }
    calc def SameEditFlight {
        in item delivered : EditFlight;
        in item expected : EditFlight;
        return : Boolean;
        delivered.work == expected.work and
            SameMetalSubmission(delivered.submission.queueInstance, delivered.submission.slotId,
                delivered.submission.submitEpoch, expected.submission.queueInstance,
                expected.submission.slotId, expected.submission.submitEpoch)
    }
    action def ParkSubmittedWriter {
        doc /* Atomic owner handoff at submit. Completion is serialized through the mailbox even when the device finishes before the thread yields. */
        in item running : EditWriterCustody;
        in item flight : EditFlight;
        out item suspended : EditWriterCustody;
        bind running.branchId = suspended.branchId;
        bind running.incarnation = suspended.incarnation;
        bind running.generation = suspended.generation;
        bind suspended.unretiredWriter = flight;
        assert constraint { running.authority == EditWriter::branchActor and running.generation == flight.work.generation
            and suspended.live and suspended.parked }
    }
    action def FinishSubmittedWriter {
        doc /* Native retirement consumed the full ticket and released its one root reference. A stale notice leaves custody intact. The branch stays parked until a live mailbox dispatch. Failure follows the same pin lifetime. */
        in item suspended : EditWriterCustody;
        in item retiredFlight : EditFlight;
        in firstNativeRetirement : Boolean;
        out item afterFence : EditWriterCustody;
        bind suspended.branchId = afterFence.branchId;
        bind suspended.incarnation = afterFence.incarnation;
        bind suspended.generation = afterFence.generation;
        bind suspended.live = afterFence.live;
        bind suspended.parked = afterFence.parked;
        attribute releaseWriter : Boolean = firstNativeRetirement and suspended.unretiredWriter->size() == 1
            and SameEditFlight(suspended.unretiredWriter, retiredFlight);
        assert constraint { if releaseWriter ? afterFence.unretiredWriter->size() == 0
            else afterFence.unretiredWriter == suspended.unretiredWriter }
    }
    action def RecordEditCompletion {
        doc /* On delivery the actor looks up the original wait. Only its first successful, matching retirement can set ready and enqueue a wake. Native retirement owns device pins independently. */
        in phase : EditPhase;
        in currentLiveWait : Boolean;
        in item boundFlight : EditFlight[0..1];
        in item delivered : EditRows;
        attribute keepRows : Boolean = phase == EditPhase::submitted and currentLiveWait
            and boundFlight->size() == 1 and SameEditFlight(delivered.flight, boundFlight);
        out nextPhase : EditPhase = if keepRows ? EditPhase::ready else phase;
        out item retained : EditRows[0..1];
        assert constraint { (retained->size() == 1) == keepRows }
        assert constraint { retained->size() == 0 or retained == delivered }
    }
    calc def RouteEditRound {
        in phase : EditPhase;
        in currentLiveWait : Boolean;
        in originalRows : Boolean;
        in usableKv : Boolean;
        return : EditRoute;
        if not currentLiveWait or phase == EditPhase::consumed ? EditRoute::ignore
        else if phase == EditPhase::fresh ? (if usableKv ? EditRoute::submit else EditRoute::recoverState)
        else if phase == EditPhase::submitted ? EditRoute::waitForRows
        else if not originalRows ? EditRoute::ignore
        else if not usableKv ? EditRoute::recoverState
        else EditRoute::useRows
    }
    action def ServiceEditWait {
        doc /* The branch actor owns phase per frozen work item. currentLiveWait requires this branch incarnation, generation, cut and wait to still own the resume permit. Fresh to submitted reserves before enqueue. The matching completion changes submitted to ready. UseRows consumes the wait once in the same owner decision as adopting the accepted extent. */
        in item work : EditBlock;
        in item custody : EditWriterCustody;
        in item availableWindow : PreparedEditWindow[0..1];
        in phase : EditPhase;
        in currentLiveWait : Boolean;
        in item boundFlight : EditFlight[0..1];
        in item available : EditRows[0..1];
        in usableKv : Boolean;
        attribute originalRows : Boolean = available->size() == 1 and boundFlight->size() == 1
            and boundFlight.work == work and SameEditFlight(available.flight, boundFlight);
        attribute waitRoute : EditRoute = RouteEditRound(phase, currentLiveWait, originalRows, usableKv);
        attribute canWrite : Boolean = custody.authority == EditWriter::branchActor and
            custody.branchId == work.branchId and custody.incarnation == work.incarnation and custody.generation == work.generation;
        attribute route : EditRoute = if (waitRoute == EditRoute::submit or waitRoute == EditRoute::useRows) and not canWrite
            ? EditRoute::ignore else if waitRoute == EditRoute::submit and
            (availableWindow->size() == 0 or availableWindow.work != work)
            ? EditRoute::waitForCapacity else waitRoute;
        out nextPhase : EditPhase = if route == EditRoute::submit ? EditPhase::submitted
            else if route == EditRoute::useRows ? EditPhase::consumed else phase;
        out item toVerify : EditBlock[0..1];
        out item toUse : PreparedEditWindow[0..1];
        out item toAccept : EditRows[0..1];
        out item grant : ClaimedResume[0..1];
        assert constraint { (toVerify->size() == 1) == (route == EditRoute::submit) }
        assert constraint { toVerify->size() == 0 or toVerify == work }
        assert constraint { toUse->size() == toVerify->size() and (toUse->size() == 0 or toUse == availableWindow) }
        assert constraint { (toAccept->size() == 1) == (route == EditRoute::useRows) }
        assert constraint { toAccept->size() == 0 or toAccept == available }
        assert constraint { grant->size() == toAccept->size() }
        assert constraint {
            grant->size() == 0 or (grant.branchId == work.branchId and grant.incarnation == work.incarnation
                and grant.cutId == work.cutId and grant.generation == work.generation and grant.ticketId == work.waitId)
        }
    }
    calc def EmittedEditTokens {
        in matchedDrafts : Integer;
        in outputLimit : Integer;
        return : Integer;
        if matchedDrafts + 1 < outputLimit ? matchedDrafts + 1 else outputLimit
    }
    calc def MatchedEditPrefix {
        in draft : Integer[0..*] ordered nonunique;
        in predictions : Integer[1..*] ordered nonunique;
        in matched : Integer;
        return : Integer;
        if matched >= draft->size() ? matched
        else if draft#(matched + 1) != predictions#(matched + 1) ? matched
        else MatchedEditPrefix(draft, predictions, matched + 1)
    }
    calc def VerifiedReturnCount {
        doc /* Completed causal greedy forward, before the request's EOS or length policy. One word per fed input is required. Zero means unusable. The word after the matched drafts is either a correction or a bonus. */
        in draft : Integer[0..*] ordered nonunique; in predictions : Integer[0..*] ordered nonunique;
        return : Integer;
        if predictions->size() != draft->size()+1 ? 0
        else MatchedEditPrefix(draft,predictions,0)+1
    }
    action def AcceptEditRows {
        doc /* Raw codeedit replay uses a fixed output budget. Keep the consecutive matches and the target correction or bonus, truncated to the remaining budget. */
        in item rows : EditRows;
        out matchedDrafts : Integer;
        out emitted : Integer;
        out lastEmitted : Integer;
        assert constraint { matchedDrafts + 1 == VerifiedReturnCount(rows.flight.work.draft,rows.argmax) }
        assert constraint { emitted == EmittedEditTokens(matchedDrafts, rows.flight.work.remaining) }
        assert constraint { lastEmitted == rows.argmax#(emitted) }
    }
}
