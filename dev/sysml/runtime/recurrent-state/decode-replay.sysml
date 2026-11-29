// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package DecodeReplay {
    private import ScalarValues::*;
    item def PrivateReplayPosition {
        attribute storageId : Integer; attribute generation : Integer;
        attribute logOffset : Integer; attribute pendingId : Integer;
    }
    calc def MatchesPrivatePrefix {
        in item issued : PrivateReplayPosition; in item live : PrivateReplayPosition;
        in issuedIds : Integer[0..*] ordered nonunique; in remainingIds : Integer[0..*] ordered nonunique;
        return : Boolean;
        attribute n : Integer = issuedIds->SequenceFunctions::size();
        if n == 0 or n > remainingIds->SequenceFunctions::size() ? false else
            issued.storageId == live.storageId and issued.generation == live.generation and
            issued.logOffset == live.logOffset and issued.pendingId == live.pendingId and
            (1..n)->ControlFunctions::forAll { in i : Integer; issuedIds#(i) == remainingIds#(i) }
    }
    calc def MatchesReplayOperands {
        doc /* Model-state replay from an earlier compatible anchor. Each body consumes the previously pending operand. The last logged selection becomes the pending operand of the recovered state. */
        in startPosition : Integer; in anchorPending : Integer; in logIds : Integer[0..*] ordered nonunique;
        in consumed : Integer[0..*] ordered nonunique; in endPosition : Integer; in endPending : Integer;
        return : Boolean;
        attribute n : Integer = logIds->SequenceFunctions::size();
        if startPosition < 0 or anchorPending < 0 or endPosition != startPosition+n or consumed->SequenceFunctions::size() != n ? false
        else if n == 0 ? endPending == anchorPending
        else endPending == logIds#(n) and (1..n)->ControlFunctions::forAll { in i : Integer;
            logIds#(i) >= 0 and consumed#(i) == (if i == 1 ? anchorPending else logIds#(i-1))
        }
    }
}
