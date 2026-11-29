// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package EditVerifier {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import EditKvCursor::EditCursor;
    private import EditKvPages::*;
    private import MetalRetirement::MetalSubmissionKey;
    private import BranchIdentity::BranchInstanceKey;

    item def EditBlock :> BranchInstanceKey {
        doc /* Immutable per-wait request within this runtime. The owner freezes the exact input cursor, ordered draft IDs, greedy selection policy, stop rules and remaining output budget. */
        attribute generation : Integer;
        attribute cutId : Integer;
        attribute waitId : Integer;
        item inputCursor : EditCursor;
        attribute draft : Integer[1..*] ordered nonunique;
        attribute remaining : Integer;
        assert constraint { remaining > 0 }
    }
    item def PreparedEditWindow :> EditWriteWindow {
        item work : EditBlock;
        bind baseView = work.inputCursor.prefixLease;
        bind priorTable.executionProfile = work.inputCursor.executionProfile;
        assert constraint { priorTable.owner.branchId == work.branchId and priorTable.owner.incarnation == work.incarnation }
        assert constraint { inputCount == work.draft->size() + 1 }
    }
    item def EditCommandPin {
        doc /* One native strong reference per distinct root in this command. The root transitively owns its exact table backing and page IDs. Retire this ticket before releasing its reference, even after actor cancellation. */
        item tableRoot : ResidentEditTable;
        item ticket : MetalSubmissionKey;
    }
    item def EditFlight {
        item work : EditBlock;
        item reservation : PreparedEditWindow;
        bind reservation.work = work;
        item submission : MetalSubmissionKey;
        item pin : EditCommandPin;
        bind pin.tableRoot = reservation.commandTable;
        bind pin.ticket = submission;
    }
    item def EditRows {
        doc /* Successful row binding retained at retirement. Row zero predicts draft[0] after feeding the pending token. The final row predicts the bonus token. The branch has a retain on the tentative KV tail. */
        item flight : EditFlight;
        attribute argmax : Integer[1..*] ordered nonunique;
        item verifiedTail : EditPageView;
        bind verifiedTail.pageIds = flight.reservation.pageIds;
        bind verifiedTail.arena = flight.work.inputCursor.prefixLease.arena;
        bind verifiedTail.width = flight.work.inputCursor.prefixLease.width;
        assert constraint { argmax->size() == flight.work.draft->size() + 1 }
        assert constraint { verifiedTail.visibleLength == flight.work.inputCursor.kvLength + argmax->size() }
    }
    action def VerifyEditBlock {
        doc /* One target verification round under the bound causal, greedy decode plan. Submit [pendingToken, draft...] on a private writable extension. Compare each original row only after successful completion of this submission. */
        in item work : EditBlock;
        in item window : PreparedEditWindow;
        out item flight : EditFlight;
        out item rows : EditRows[0..1];
        bind work = flight.work;
        bind window = flight.reservation;
        assert constraint { rows->size() == 0 or rows.flight == flight }
    }
}
