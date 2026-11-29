// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ClauseResumption {
    private import ScalarValues::*;
    private import BranchIdentity::*;

    item def ClaimedResume :> BranchInstanceKey {
        doc /* Issued by the branch owner on a successful one-shot claim for this wait. */
        attribute cutId : Integer;
        attribute generation : Integer;
        attribute ticketId : Integer;
    }
    action def ResumeClauseContinuation {
        doc /* Consume this claim once to invoke its captured suffix under the existing Gerbil continuation protocol. */
        in item claim : ClaimedResume;
    }
    calc def CanAdoptAfterResume {
        doc /* Claim precedes the one-shot CAS. A winding after-thunk can raise after consumption. Only successful target entry restores the composed marks, handlers and caller barrier and permits the owner to apply a still-current row. */
        in claimed : Boolean; in wonOneShot : Boolean; in enteredTarget : Boolean; in stillCurrent : Boolean;
        return : Boolean;
        claimed and wonOneShot and enteredTarget and stillCurrent
    }
}
