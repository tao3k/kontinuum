// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package StreamWriter {
    private import ScalarValues::*;
    private import BranchIdentity::*;

    item def LocalWriteOp :> BranchInstanceKey {
        doc /* The HTTP adapter freezes the encoded image and serializes writes for this connection. Each suffix write or flush receives a fresh operation number, even after a would-block at the same offset. */
        attribute connectionEpoch : Integer;
        attribute cutEnd : Integer;
        attribute operationId : Integer;
        attribute byteOffset : Integer;
    }
    calc def SameLocalWrite {
        in item issued : LocalWriteOp; in item reported : LocalWriteOp;
        return : Boolean;
        SameBranchInstance(issued.branchId,issued.incarnation,reported.branchId,reported.incarnation) and
            issued.connectionEpoch == reported.connectionEpoch and issued.cutEnd == reported.cutEnd and
            issued.operationId == reported.operationId and issued.byteOffset == reported.byteOffset
    }
    calc def MayDrainCut {
        doc /* The single outstanding operation returns a successful local flush for the entire frozen byte image. Only the matching live owner advances its sent cursor and returns its cut credit. */
        in pending : Boolean; in matching : Boolean; in live : Boolean; in flushOK : Boolean;
        in byteOffset : Integer; in frameBytes : Integer;
        return : Boolean;
        pending and matching and live and flushOK and byteOffset == frameBytes and frameBytes >= 0
    }
    enum def ImageKind { enum dataCut; enum finalReceipt; enum doneMarker; }
    item def StreamEnd :> BranchInstanceKey {
        doc /* Reserved separately from the last cut. The serialized owner seals this record once with the final committed cursor, reason and optional framed receipt. */
        attribute connectionEpoch : Integer; attribute finalCut : Integer; attribute reason : String;
        attribute receiptBytes : Integer; attribute reservedBytes : Integer;
    }
    calc def EndFits {
        in receiptBytes : Integer; in reservedBytes : Integer; return : Boolean;
        receiptBytes >= 0 and receiptBytes+14 <= reservedBytes
    }
    calc def CanBeginEnd {
        doc /* sameOwner binds the live branch instance, connection and final frontier. A virgin stream has never issued data. The writer finishes any keepalive before adopting this image. */
        in sameOwner : Boolean; in finalCut : Integer; in sent : Integer; in flushedData : Boolean;
        in virgin : Boolean; in writerIdle : Boolean; return : Boolean;
        sameOwner and writerIdle and sent == finalCut and finalCut >= 0 and (flushedData or (virgin and finalCut == 0))
    }
    enum def EndTurn { enum waitForData; enum writeReceipt; enum writeDone; enum retired; }
    calc def NextEndTurn {
        doc /* The connection owner latches each successful original image flush. Writing resumes the outstanding image at its known suffix offset. */
        in authorized : Boolean; in hasReceipt : Boolean; in receiptFlushed : Boolean; in doneFlushed : Boolean;
        return : EndTurn;
        if not authorized ? EndTurn::waitForData else if doneFlushed ? EndTurn::retired else
            if hasReceipt and not receiptFlushed ? EndTurn::writeReceipt else EndTurn::writeDone
    }
    calc def MaySettleEndImage {
        in expected : ImageKind; in reported : ImageKind; in sameOperation : Boolean;
        in pending : Boolean; in live : Boolean; in flushOK : Boolean; in offset : Integer; in frameBytes : Integer;
        return : Boolean;
        expected != ImageKind::dataCut and expected == reported and
            MayDrainCut(pending,sameOperation,live,flushOK,offset,frameBytes)
    }
    item def CutDrainReceipt {
        doc /* Latched when the writer retires the matching operation. The original scope can acknowledge its join on a later turn. */
        item issued : LocalWriteOp; item reported : LocalWriteOp;
        attribute pendingAtReceipt : Boolean; attribute liveAtReceipt : Boolean;
        attribute flushOK : Boolean; attribute frameBytes : Integer;
    }
    calc def DrainedOriginalCut {
        in item receipt : CutDrainReceipt; in branchId : Integer; in incarnation : Integer; in cutEnd : Integer;
        return : Boolean;
        receipt.issued.branchId == branchId and receipt.issued.incarnation == incarnation and receipt.issued.cutEnd == cutEnd and
            MayDrainCut(receipt.pendingAtReceipt,SameLocalWrite(receipt.issued,receipt.reported),receipt.liveAtReceipt,
                receipt.flushOK,receipt.issued.byteOffset,receipt.frameBytes)
    }
    calc def CanDiscardImage {
        doc /* On cancellation the per-connection adapter first prevents new IO and then waits for every writer borrow to end. A quiescent discarded image carries no delivery receipt. */
        in closedForWrites : Boolean; in writerQuiescent : Boolean;
        return : Boolean;
        closedForWrites and writerQuiescent
    }
    calc def PossibleCloseOffset {
        doc /* Ghost observation after the original write has quiesced. The adapter knew the starting offset and offered only this suffix. Failure can hide acceptance of the whole offer, including the final delimiter. */
        in frameBytes : Integer; in knownOffset : Integer; in offered : Integer; in sinkOffset : Integer;
        return : Boolean;
        knownOffset >= 0 and offered >= 0 and knownOffset+offered <= frameBytes and
            knownOffset <= sinkOffset and sinkOffset <= knownOffset+offered
    }
    calc def WriterVisitBound {
        doc /* The framed byte bound includes SSE framing. Each block of K visits to this writer accepts Q bytes or finishes the remaining suffix. After exhaustion L visits cover a successful matching local flush. Check the supplied ceiling quotient by multiplication. A negative result declines the timed offer. */
        in frameCap : Integer; in quantum : Integer; in blockVisits : Integer;
        in blockCount : Integer; in flushVisits : Integer;
        return : Integer;
        if frameCap < 0 or quantum <= 0 or blockVisits <= 0 or blockCount < 0 or flushVisits <= 0 or
            blockCount*quantum < frameCap or (blockCount > 0 and (blockCount-1)*quantum >= frameCap) ? -1
        else blockCount*blockVisits+flushVisits
    }
}
