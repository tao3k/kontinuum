// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package DriverTape {
    private import ScalarValues::*;
    private import SequenceFunctions::includes;
    private import MetalRetirement::MetalSubmissionKey;
    private import MetalRetirement::SameMetalSubmission;

    item def DriverStore {
        doc /* Physical columns form one encoded driver. Port IDs identify SSA definitions at the recurrent update, including the version before any destructive register reuse. The binary qualifier checks encoding, update and exact stores. */
        attribute binaryId : Integer; attribute graphRev : Integer; attribute updateNode : Integer;
        attribute sourceOperand : Integer; attribute loweredUpdatePort : Integer; attribute storePort : Integer;
        attribute codecId : Integer; attribute payloadWords : Integer;
    }
    item def TapeLayout {
        doc /* Byte capacity and exclusive address limit count from the resource base. ownerIds are full interned source identities in original command order. Keep the table through the last borrower. */
        item ticket : MetalSubmissionKey;
        attribute allocationId : Integer; attribute generation : Integer;
        attribute baseBytes : Integer; attribute strideBytes : Integer; attribute capacityBytes : Integer;
        attribute addressLimit : Integer;
        attribute ownerIds : Integer[0..*] ordered nonunique;
        attribute kept : Integer[0..*];
    }
    calc def CountKept {
        in owners : Integer[0..*] ordered nonunique; in kept : Integer[0..*]; in n : Integer;
        return : Integer;
        if n < 0 or n > owners->SequenceFunctions::size() ? -1 else if n == 0 ? 0
            else CountKept(owners,kept,n-1) + (if kept->includes(owners#(n)) ? 1 else 0)
    }
    calc def FitsLayout {
        in item layout : TapeLayout; in words : Integer; in recordLimit : Integer; return : Boolean;
        attribute n : Integer = CountKept(layout.ownerIds,layout.kept,layout.ownerIds->SequenceFunctions::size());
        attribute endBytes : Integer = layout.baseBytes+n*layout.strideBytes;
        layout.baseBytes >= 0 and layout.baseBytes%4 == 0 and words > 0 and
            layout.strideBytes >= 4*words and layout.strideBytes%4 == 0 and n <= recordLimit and
            endBytes <= layout.capacityBytes and endBytes <= layout.addressLimit
    }
    calc def MatchesDriver {
        doc /* sourceOrdinal and recordOrdinal are zero based. branchOffset counts earlier positions of the same branch within this command. */
        in item layout : TapeLayout; in ownerId : Integer; in sourceOrdinal : Integer; in branchOffset : Integer;
        in recordOrdinal : Integer; in recordBaseBytes : Integer; return : Boolean;
        if sourceOrdinal < 0 or sourceOrdinal >= layout.ownerIds->SequenceFunctions::size() ? false else
            layout.ownerIds#(sourceOrdinal+1) == ownerId and layout.kept->includes(ownerId) and
            CountKept(layout.ownerIds,ownerId,sourceOrdinal) == branchOffset and
            CountKept(layout.ownerIds,layout.kept,sourceOrdinal) == recordOrdinal and
            recordBaseBytes == layout.baseBytes + recordOrdinal*layout.strideBytes
    }
    calc def HoldsOriginalStorage {
        in item frozen : TapeLayout; in item original : MetalSubmissionKey;
        in resource : Integer; in currentGeneration : Integer; in exactBorrowLive : Boolean;
        return : Boolean;
        SameMetalSubmission(frozen.ticket.queueInstance,frozen.ticket.slotId,frozen.ticket.submitEpoch,
            original.queueInstance,original.slotId,original.submitEpoch) and frozen.allocationId == resource and
            frozen.generation == currentGeneration and exactBorrowLive
    }
}
