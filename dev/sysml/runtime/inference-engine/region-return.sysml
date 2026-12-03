// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProgramBranchOwner {
    private import ScalarValues::*;
    private import BranchIdentity::*;
    enum def GreedyReturn { enum discard; enum reviewToken; enum emptySupport; enum invalidScore; enum malformed; }
    calc def ClassifyGreedyWord {
        doc /* One actor turn after successful FIFO retirement. An old incarnation, consumed wait or obsolete plan cannot mutate the row. A short vector fails every still-current row before reading any ordinal. Failure abandons only the current unsealed cut. */
        in ownsOriginal : Boolean; in fullVector : Boolean; in width : Integer; in allowedCount : Integer;
        in chosenAllowed : Boolean; in word : Integer; return : GreedyReturn;
        if not ownsOriginal ? GreedyReturn::discard
        else if not fullVector or width <= 0 or width > 2147483648 or allowedCount < 0 or allowedCount > width ? GreedyReturn::malformed
        else if allowedCount == 0 and word == -1 ? GreedyReturn::emptySupport
        else if allowedCount > 0 and word == -2 ? GreedyReturn::invalidScore
        else if allowedCount > 0 and chosenAllowed and word >= 0 and word < width ? GreedyReturn::reviewToken
        else GreedyReturn::malformed
    }
    calc def AcceptRandomWord {
        in word : Integer; in wordRange : Integer; in totalMass : Integer;
        return : Boolean;
        if totalMass <= 0 or totalMass > wordRange ? false
        else word >= 0 and word < wordRange - wordRange % totalMass
    }
    calc def BoundedDrawForEveryStream {
        doc /* Exact rejection sampling over a nonempty alphabet. A divisible total admits every word in one attempt. Otherwise the word source needs its own bound for a hard deadline. */
        in wordRange : Integer; in totalMass : Integer;
        return : Boolean;
        if totalMass <= 0 or totalMass > wordRange ? false else wordRange % totalMass == 0
    }
    calc def OwnsSampleDelta {
        doc /* Each word examined advances only the draw job's scratch cursor. The candidate carries the whole consumed range into token review. Stream identity includes the replayable generator binding. */
        in samePolicyAndImage : Boolean; in originalStream : Integer; in liveStream : Integer;
        in start : Integer; in liveCursor : Integer; in finish : Integer;
        return : Boolean;
        samePolicyAndImage and originalStream == liveStream and start >= 0 and start == liveCursor and finish > start
    }

    item def ProgramWait :> BranchInstanceKey {
        doc /* Actor-issued identity within one runtime. A new effect wait gets a fresh waitId even if the branch and cut stay the same. */
        attribute programId : Integer;
        attribute generation : Integer;
        attribute cutId : Integer;
        attribute waitId : Integer;
    }
    calc def SameProgramWait {
        in item bound : ProgramWait;
        in item current : ProgramWait;
        return : Boolean;
        bound.programId == current.programId and
            SameBranchInstance(bound.branchId, bound.incarnation, current.branchId, current.incarnation) and
            bound.generation == current.generation and bound.cutId == current.cutId and bound.waitId == current.waitId
    }
    item def SealedDecodeMark :> BranchInstanceKey {
        doc /* Published atomically with an authorized cut. historyId denotes the logical model state at this position even if recovery allocates new physical storage. policySnapshot binds the token, grammar and fact revisions used for this seal. */
        item model : InferenceRegion::LoadedModelBinding;
        attribute sealId : Integer; attribute historyId : Integer; attribute inputPosition : Integer;
        attribute pendingId : Integer; attribute parser : Integer; attribute policySnapshot : Integer;
    }
    calc def SameSealedMark {
        in item wanted : SealedDecodeMark; in item recovered : SealedDecodeMark; return : Boolean;
        SameBranchInstance(wanted.branchId,wanted.incarnation,recovered.branchId,recovered.incarnation) and
            InferenceRegion::SameLoadedModel(wanted.model,recovered.model) and wanted.sealId == recovered.sealId and
            wanted.historyId == recovered.historyId and wanted.inputPosition == recovered.inputPosition and
            wanted.pendingId == recovered.pendingId and wanted.parser == recovered.parser and
            wanted.policySnapshot == recovered.policySnapshot
    }
    calc def AdoptProgramRow {
        in matchingWait : Boolean;
        in retainedSuccessfulRow : Boolean;
        in branchLive : Boolean;
        in permitAvailable : Boolean;
        return : Boolean;
        matchingWait and retainedSuccessfulRow and branchLive and permitAvailable
    }
    calc def StateAfterReceipt {
        doc /* Both state handles identify versioned images. Consuming a stale inbox receipt or releasing its own device retain cannot replace the state on the actor's current instance. */
        in item issued : ProgramWait; in item current : ProgramWait;
        in qualifiedReceipt : Boolean; in live : Boolean; in permit : Boolean;
        in currentState : Integer; in returnedState : Integer; return : Integer;
        if AdoptProgramRow(SameProgramWait(issued,current),qualifiedReceipt,live,permit) ? returnedState else currentState
    }
    action def ClaimToolReply {
        doc /* One serial branch-actor turn. Only a matching live tool wait can deliver this payload to its one-shot continuation. The next GPU wait is minted separately. */
        in item issued : ProgramWait;
        in item current : ProgramWait;
        in branchLive : Boolean;
        in permitAvailable : Boolean;
        out claimed : Boolean = SameProgramWait(issued,current) and branchLive and permitAvailable;
        out remainingPermit : Boolean = permitAvailable and not claimed;
    }
    item def ToolSuffixCursor {
        doc /* Actor state after consuming a tool reply. fedInputs records accepted model inputs since prefixEnd, across any prefill chunks. A control-only reply can carry the old pending token with zero fed inputs. */
        item toolWait : ProgramWait;
        attribute prefixEnd : Integer;
        attribute fedInputs : Integer[0..*] ordered nonunique;
        attribute pendingToken : Integer[0..1];
    }
    action def ResolveProgramRow {
        doc /* Actor mailbox transition for a row retained by the substrate. Consuming the permit and adopting this result are one owner decision. A failed command wakes the error handler separately. */
        in item originalWait : ProgramWait;
        in item currentWait : ProgramWait;
        in retainedSuccessfulRow : Boolean;
        in branchLive : Boolean;
        in permitAvailable : Boolean;
        out adopted : Boolean = AdoptProgramRow(SameProgramWait(originalWait, currentWait),
            retainedSuccessfulRow, branchLive, permitAvailable);
        out remainingPermit : Boolean = permitAvailable and not adopted;
    }
    calc def HasChunkCell {
        doc /* Each streaming branch owns one byte-bounded cut cell from the first masked decode until verified bytes are fully written. The same reservation carries tentative pieces across steps. A failed cut discards only its tentative data and renews the attempt identity. */
        in reservedByThisCut : Boolean; in sealedOrWriting : Boolean; in freeCells : Integer;
        return : Boolean;
        not sealedOrWriting and (if reservedByThisCut ? freeCells == 0 else freeCells == 1)
    }
    calc def MaySealChunk {
        in liveOwner : Boolean; in currentResult : Boolean; in held : Boolean;
        in atCut : Boolean; in grammarAndContractAccepted : Boolean;
        return : Boolean;
        liveOwner and currentResult and held and atCut and grammarAndContractAccepted
    }

    calc def PreviewCoversSupportedTotals {
        doc /* A replayable preview begins at this wait's live cursor. For every supported mass in 1..R, some preview word is accepted exactly when the minimum word lies below floor(R/2)+1. The provider consumes the first admissible word in stream order. */
        in wordRange : Integer; in previewMinimum : Integer; in wordCount : Integer; return : Boolean;
        wordCount > 0 and wordRange > 0 and previewMinimum >= 0 and 2*previewMinimum <= wordRange
    }
}
