// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package FlashRowPacking {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import EditKvPages::FitsVisibleMap;
    private import MetalRetirement::MetalSubmissionKey;
    private import MetalRetirement::SameMetalSubmission;
    enum def AttentionFamily { enum registered; enum compactCow8Group; }
    enum def Staging { enum cow8; enum singleRow; }
    calc def FirstDynamicBlock {
        doc /* First logical block in this split at or beyond the all-row cut. If active, the seed must resolve the actual original row's physical page. E1 seeds in its final Q pass when split >= cut, or in the last static iteration otherwise. */
        in split : Integer; in cut : Integer; return : Integer;
        if split < 0 or split >= 8 or cut < 0 ? -1 else cut+(split+8-(cut%8))%8
    }
    item def FlashDispatch {
        doc /* dispatchId resolves both PSOs, target/compiler, function constants and ABI. helperMath binds Q conversion, score scale, MMA, max/sum and rescaling. mergeMath binds the ordered two-pass merge and inactive split test. */
        attribute dispatchId : Integer; attribute target : Integer; attribute staging : Staging;
        attribute queryRows : Integer; attribute dim : Integer; attribute headsPerKV : Integer;
        attribute pageTokens : Integer; attribute halfKV : Boolean; attribute helperMath : Integer; attribute mergeMath : Integer;
    }
    item def FlashPairEvidence {
        item original : FlashDispatch; item compact : FlashDispatch;
        attribute checkedOriginal : Integer; attribute checkedCompact : Integer;
        attribute operatorWordsQualified : Boolean; attribute tileReadLeaseQualified : Boolean;
        attribute maskedPaddingRefines : Boolean; attribute scratchMapQualified : Boolean;
    }
    calc def QualifiedFlashPair {
        doc /* This proof covers a single original group and a compact group or one independent subgroup per query. A grouped compact override needs qualification for that exact width. Live dispatch IDs come from the admitted reference and selected recipes. */
        in item pair : FlashPairEvidence; in liveOriginal : Integer; in liveCompact : Integer;
        in originalRows : Integer; in compactRows : Integer;
        return : Boolean;
        item a : FlashDispatch = pair.original; item b : FlashDispatch = pair.compact;
        originalRows > 2 and originalRows <= 8 and compactRows > 0 and compactRows <= 2 and
            a.staging == Staging::cow8 and a.queryRows == originalRows and b.queryRows == compactRows and
            a.dispatchId == liveOriginal and b.dispatchId == liveCompact and
            pair.checkedOriginal == liveOriginal and pair.checkedCompact == liveCompact and
            a.target == b.target and a.halfKV and b.halfKV and a.pageTokens == 16 and b.pageTokens == 16 and
            (a.dim == 64 or a.dim == 128) and b.dim == a.dim and a.headsPerKV >= 1 and
            a.headsPerKV <= 8 and b.headsPerKV == a.headsPerKV and a.helperMath == b.helperMath and a.mergeMath == b.mergeMath and
            pair.operatorWordsQualified and pair.tileReadLeaseQualified and pair.maskedPaddingRefines and pair.scratchMapQualified
    }
    calc def StagedSlabs {
        doc /* Count per layer and KV head over the selected B/A rows. commonBlocks counts matching active physical slabs at the same logical block index. */
        in firstBlocks : Integer; in secondBlocks : Integer; in commonBlocks : Integer; in route : Staging;
        return : Integer;
        if firstBlocks < 1 or secondBlocks < 0 or commonBlocks < 0 or commonBlocks > firstBlocks or commonBlocks > secondBlocks ? -1
        else firstBlocks+secondBlocks-(if route == Staging::cow8 ? commonBlocks else 0)
    }
    item def FrozenTileReads {
        doc /* Exact live page prefixes for B and the demanded A query, in the same pinned arena and generation domain. readSetId binds both roots, positions and ordered handles. Absent A uses position -1. */
        attribute readSetId : Integer; attribute bRoot : Integer; attribute aRoot : Integer;
        attribute bPos : Integer; attribute aPos : Integer;
        attribute bPages : Integer[1..*] ordered nonunique; attribute aPages : Integer[0..*] ordered nonunique;
    }
    item def FlashReadGrant {
        doc /* A live invocation witness. The pin and ordering cover every physically staged K/V lane of this layer/head through its last read. A provider establishes the padding law under the values permitted by this grant. */
        item ticket : MetalSubmissionKey;
        attribute readSetId : Integer; attribute compactDispatch : Integer;
        attribute wholeTilesHeld : Boolean; attribute allReadsOrdered : Boolean; attribute paddingPremiseMet : Boolean;
    }
    calc def HoldsFlashTiles {
        in item grant : FlashReadGrant; in item frozen : FrozenTileReads; in dispatchId : Integer; in item issued : MetalSubmissionKey;
        return : Boolean;
        SameMetalSubmission(grant.ticket.queueInstance,grant.ticket.slotId,grant.ticket.submitEpoch,
            issued.queueInstance,issued.slotId,issued.submitEpoch) and grant.readSetId == frozen.readSetId and
            grant.compactDispatch == dispatchId and grant.wholeTilesHeld and grant.allReadsOrdered and grant.paddingPremiseMet
    }
    calc def MatchingBlocks {
        in item frozen : FrozenTileReads; in count : Integer;
        return : Integer;
        if count <= 0 ? 0 else MatchingBlocks(frozen,count-1) +
            (if frozen.bPages#(count) == frozen.aPages#(count) ? 1 else 0)
    }
    calc def ReadSetStagings {
        in item frozen : FrozenTileReads; in route : Staging;
        return : Integer;
        attribute b : Integer = frozen.bPages->size(); attribute a : Integer = frozen.aPages->size();
        if frozen.bPos < 0 or frozen.aPos < -1 or not FitsVisibleMap(frozen.bPos+1,16,b) or
            not FitsVisibleMap(frozen.aPos+1,16,a) ? -1
        else StagedSlabs(b,a,MatchingBlocks(frozen,if a < b ? a else b),route)
    }

    item def OrderedTileGrant {
        doc /* Same source and candidate helper for the qualified operation. The read set names all layer/head page generations including the physical serial background. Pins cover any seed captures, gathers and promised successor repair. The directory remains exclusive through its first append. */
        item ticket : MetalSubmissionKey;
        attribute footprint : Integer; attribute originalDispatch : Integer; attribute selectedDispatch : Integer;
        attribute successorDispatch : Integer; attribute stableSource : Boolean; attribute sameWordOperations : Boolean;
        attribute phasedReadsOrdered : Boolean; attribute sharedQueryImagesAgree : Boolean; attribute sameUntouchedBackground : Boolean;
        attribute successorRepairCovered : Boolean; attribute exclusiveFirstAppend : Boolean;
    }
    calc def CoversPhysicalTile {
        in item grant : OrderedTileGrant; in item issue : MetalSubmissionKey; in footprint : Integer;
        in source : Integer; in selected : Integer; in successor : Integer; in allEdgesCovered : Boolean; return : Boolean;
        SameMetalSubmission(grant.ticket.queueInstance,grant.ticket.slotId,grant.ticket.submitEpoch,
            issue.queueInstance,issue.slotId,issue.submitEpoch) and
          grant.footprint == footprint and grant.originalDispatch == source and grant.selectedDispatch == selected and
          grant.successorDispatch == successor and grant.stableSource and grant.sameWordOperations and
          grant.phasedReadsOrdered and grant.sharedQueryImagesAgree and grant.sameUntouchedBackground and allEdgesCovered and grant.successorRepairCovered and grant.exclusiveFirstAppend
    }

    calc def SplitReplayTileCalls {
        doc /* The length and checkpoint refer to iterations in one native strided split.
           An end word needs the exact final encoding. An interior word needs the full
           qualified intermediate state at the original precision and iteration boundary. */
        in length : Integer; in firstDirty : Integer; in savedAt : Integer;
        in wordQualified : Boolean; return : Integer;
        if length < 0 or firstDirty < 0 or firstDirty > length ? -1
        else if wordQualified and savedAt >= 0 and savedAt <= firstDirty ? length - savedAt
        else length
    }
}
