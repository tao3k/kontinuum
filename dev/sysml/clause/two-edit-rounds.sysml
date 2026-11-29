// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ConsecutiveEditRounds {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import EditKvPages::*;
    private import EditKvCursor::*;
    private import EditVerifier::*;
    private import EditRoundOwner::*;
    private import CodeEditHandoff::*;
    private import MetalEditRows::*;
    private import MetalRetirement::SameMetalSubmission;

    action def CompletedResidentDecode {
        doc /* Successful serialized projection. Each mailbox activation observes current custody, including device retirement before adoption. */
        in item work : EditBlock;
        in item window : PreparedEditWindow;
        in item lastPublication : PublishedEditRow;
        out item publication : PublishedEditRow;
        out item cursor : EditCursor;
        action publishRow : PublishResidentEditRow;
        action issue : CodeEditRound;
        action parkWriter : ParkSubmittedWriter;
        action finishWriter : FinishSubmittedWriter;
        action deliver : DeliverEditCompletion;
        action consume : CodeEditRound;
        bind lastPublication = publishRow.previous;
        bind publication = publishRow.requested;
        bind publication.tableRoot = window.commandTable;
        bind work = window.work;
        bind work = issue.proposal;
        bind window = issue.availableWindow;
        assert constraint { issue.phaseAtService == EditPhase::fresh and issue.issuedFlight->size() == 1 }
        bind issue.custodyAtService = parkWriter.running;
        flow from issue.issuedFlight to parkWriter.flight;
        flow from parkWriter.suspended to finishWriter.suspended;
        flow from issue.rowsForDelivery.flight to finishWriter.retiredFlight;
        assert constraint { finishWriter.firstNativeRetirement }
        flow from issue.rowsForDelivery to deliver.rowsForDelivery;
        bind issue.issuedFlight = deliver.originalFlight;
        bind issue.nextPhase = deliver.phaseAtDelivery;
        flow from deliver.retainedRows to consume.retainedRows;
        bind deliver.nextPhase = consume.phaseAtService;
        bind issue.issuedFlight = consume.originalFlight;
        bind work = consume.proposal;
        bind finishWriter.afterFence.branchId = consume.custodyAtService.branchId;
        bind finishWriter.afterFence.incarnation = consume.custodyAtService.incarnation;
        bind finishWriter.afterFence.generation = consume.custodyAtService.generation;
        bind finishWriter.afterFence.live = consume.custodyAtService.live;
        bind finishWriter.afterFence.unretiredWriter = consume.custodyAtService.unretiredWriter;
        assert constraint { not consume.custodyAtService.parked }
        bind cursor = consume.acceptedCursor;
        assert constraint { consume.nextPhase == EditPhase::consumed }
        first publishRow then issue;
        first finishWriter then deliver;
    }
    action def TwoDecodesAfterPrefill {
        doc /* Handoff of the final prefill cursor followed by two adjacent target rounds. Root equality across the cut is the capacity-retention path. A changed binding falls back to publishing the new map. */
        in item prefillCursor : EditCursor;
        in item prefillPublication : PublishedEditRow;
        out item finalCursor : EditCursor;
        action roundOne : CompletedResidentDecode;
        action roundTwo : CompletedResidentDecode;
        bind prefillCursor = roundOne.work.inputCursor;
        bind prefillPublication = roundOne.lastPublication;
        bind prefillPublication.tableRoot = roundOne.window.priorTable;
        flow from roundOne.cursor to roundTwo.work.inputCursor;
        flow from roundOne.publication to roundTwo.lastPublication;
        bind roundOne.window.commandTable = roundTwo.window.priorTable;
        bind finalCursor = roundTwo.cursor;
        assert constraint {
            roundOne.work.branchId == roundTwo.work.branchId and roundOne.work.incarnation == roundTwo.work.incarnation
            and roundOne.work.waitId != roundTwo.work.waitId and
            not SameMetalSubmission(roundOne.issue.issuedFlight.submission.queueInstance, roundOne.issue.issuedFlight.submission.slotId,
                roundOne.issue.issuedFlight.submission.submitEpoch, roundTwo.issue.issuedFlight.submission.queueInstance,
                roundTwo.issue.issuedFlight.submission.slotId, roundTwo.issue.issuedFlight.submission.submitEpoch)
        }
    }
    calc def ExpandedMetalTableEntries {
        doc /* Count page IDs written by the current per-token table loop for one sequence and a contiguous interval of fed positions. Each token on page index i copies i+1 IDs. */
        in startPos : Integer;
        in endPos : Integer;
        in width : Integer;
        in pageCount : Integer;
        return : Integer;
        if pageCount <= 0 ? 0 else
            pageCount * (VisibleSlots(endPos, width, pageCount - 1) - VisibleSlots(startPos, width, pageCount - 1))
            + ExpandedMetalTableEntries(startPos, endPos, width, pageCount - 1)
    }
    calc def Edit00SecondWindow {
        doc /* Width four. The last page of the first verification remains private capacity after 13 -> 9. The second verification feeds the correction and three drafts. */
        return : Boolean;
        attribute prefillIds : Integer[2] ordered = (41,42);
        attribute reservedIds : Integer[4] ordered = (41,42,73,74);
        attribute keptIds : Integer[3] ordered = (41,42,73);
        attribute firstEnd : Integer = 6 + EmittedEditTokens(MatchedEditPrefix((11,22,33,44,55,66),(11,22,27,44,55,66,77),0),7);
        attribute secondEnd : Integer = firstEnd + EmittedEditTokens(MatchedEditPrefix((81,82,83),(81,82,83,84),0),4);
        firstEnd == 9 and secondEnd == 13 and
            IsInPlaceCut(reservedIds, 13, keptIds, firstEnd, 4) and
            ExtendsEditPages(keptIds, firstEnd, reservedIds, 4, false) and
            CarryMatchesWindow(reservedIds, reservedIds, keptIds->size(), 1) and
            FreshEditSlabs(2, 4, 0, 0) == 2 and FreshEditSlabs(3, 4, 1, 0) == 0 and
            TableEntriesToPublish(prefillIds, reservedIds, false, true) == 2 and
            TableEntriesToPublish(reservedIds, reservedIds, true, false) == 0 and
            ExpandedMetalTableEntries(6, 13, 4, 4) == 20 and ExpandedMetalTableEntries(9, 13, 4, 4) == 13 and
            EditWriteAuthority(true,true,true) == EditWriter::deviceCommand and
            EditWriteAuthority(true,true,false) == EditWriter::noWriter and
            EditWriteAuthority(true,false,false) == EditWriter::branchActor
    }
    calc def Edit00ReuseBoundaries {
        return : Boolean;
        not CarryMatchesWindow((41,42,73,74),(41,42,73,85),3,1) and
            FreshEditSlabs(3,4,0,0) == 1 and FreshEditSlabs(3,4,1,TailRowsToCopy(9,4,3,true)) == 1 and
            TableEntriesToPublish((41,42,73,74),(41,42,73,74),false,false) == 4 and
            TableEntriesToPublish((41,42,73,74),(41,42,85,74),false,true) == 4 and
            TableEntriesToPublish((41,42),(41,42,73,74),false,false) == 4 and
            EditWriteAuthority(false,true,true) == EditWriter::deviceCommand and
            EditWriteAuthority(false,false,false) == EditWriter::noWriter and
            not SameMetalSubmission(1,0,7,1,0,8)
    }
}
