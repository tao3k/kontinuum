// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ClauseResumption {
    private import ScalarValues::*;
    private import BranchIdentity::*;

    enum def OneShotCellState {
        doc /* Lock-free SRFI-230 3-state one-shot continuation cell matching Lean Srfi226LockFreeOneShotRefinement and EffectUnwindAndMultishotFreezeRefinement. */
        enum live;
        enum consumed;
        enum multishot;
    }

    item def ClaimedResume :> BranchInstanceKey {
        doc /* Issued by the branch owner on a successful one-shot claim for this wait. */
        attribute cutId : Integer;
        attribute generation : Integer;
        attribute ticketId : Integer;
    }
    action def ResumeClauseContinuation {
        doc /* Consume this claim once to invoke its captured suffix under the SRFI-226 delimited continuation protocol. */
        in item claim : ClaimedResume;
    }
    calc def CanAdoptAfterResume {
        doc /* Claim precedes the one-shot CAS. A winding after-thunk can raise after consumption. Only successful target entry restores the composed marks, handlers and caller barrier and permits the owner to apply a still-current row. */
        in claimed : Boolean; in wonOneShot : Boolean; in enteredTarget : Boolean; in stillCurrent : Boolean;
        return : Boolean;
        claimed and wonOneShot and enteredTarget and stillCurrent
    }
    calc def PrevalidatedOneShotNextState {
        doc /* Phase C51 Theorem 4 (Srfi226BarrierFullExtentAndOneshotPrecheckRefinement): barrierBlocked and promptActive MUST be checked BEFORE transitioning live -> consumed so rejected invocations leave a live one-shot strictly live. */
        in current : OneShotCellState; in barrierBlocked : Boolean; in promptActive : Boolean;
        return : OneShotCellState;
        if current == OneShotCellState::consumed ? OneShotCellState::consumed
        else if barrierBlocked or not promptActive ? current
        else if current == OneShotCellState::live ? OneShotCellState::consumed
        else OneShotCellState::multishot
    }
    calc def PrevalidatedOneShotMayJump {
        in current : OneShotCellState; in barrierBlocked : Boolean; in promptActive : Boolean;
        return : Boolean;
        current != OneShotCellState::consumed and not barrierBlocked and promptActive
    }
    calc def StepOneShotPromote {
        doc /* Explicit COW promotion (live -> multishot). Consumed is strictly absorbing (Srfi226LockFreeOneShot.consumed_is_absorbing). */
        in current : OneShotCellState;
        return : OneShotCellState;
        if current == OneShotCellState::consumed ? OneShotCellState::consumed
        else OneShotCellState::multishot
    }
    calc def PromotedReplayHasBranchAuthority {
        doc /* GambitActorHandoff.promoted_replay_has_no_branch_authority: a promoted multishot cell may fork COW continuations but cannot commit a single-wait branch turn without a fresh live claim. */
        in cell : OneShotCellState; in ownerMatch : Boolean; in bindingMatch : Boolean; in notRevoked : Boolean;
        return : Boolean;
        cell == OneShotCellState::live and ownerMatch and bindingMatch and notRevoked
    }
}
