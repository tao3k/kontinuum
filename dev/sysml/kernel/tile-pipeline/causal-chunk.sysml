// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package CausalChunkLowering {
    private import ScalarValues::*;
    private import FlashRowPacking::*;
    item def PagedCell {
        doc /* One layer, arena and KV format per check. A pinned root binds a complete row-local page table. page is the physical block selected from that table at floor(position / pageTokens). */
        attribute root : Integer; attribute position : Integer; attribute page : Integer;
    }
    item def SelectedTailEntry {
        doc /* One qualified device binary and ABI at the declared family, target and math profile. evidenceBinaryId identifies the binary examined for packed versus reference arithmetic and gather/return layout. Classify attentionFamily and both dispatch IDs from the resolved executable recipes. */
        attribute familyId : Integer; attribute binaryId : Integer; attribute evidenceBinaryId : Integer;
        attribute kvRows : Integer; attribute queryRows : Integer;
        attribute sameObservedWordOrder : Boolean; attribute usesOriginalQueryPositions : Boolean;
        attribute returnsInSelectedOrder : Boolean;
        attribute attentionFamily : AttentionFamily;
        attribute originalAttentionDispatch : Integer; attribute compactAttentionDispatch : Integer;
        item flashPair : FlashPairEvidence[0..1];
    }
    calc def CoversSelectedTail {
        in item kernelEntry : SelectedTailEntry; in selectedBinary : Integer; in expectedFamily : Integer;
        in kvCount : Integer; in queryCount : Integer;
        return : Boolean;
        kvCount >= queryCount and queryCount > 0 and kernelEntry.binaryId == selectedBinary and
            kernelEntry.evidenceBinaryId == selectedBinary and kernelEntry.familyId == expectedFamily and
            kernelEntry.kvRows == kvCount and kernelEntry.queryRows == queryCount and
            kernelEntry.sameObservedWordOrder and kernelEntry.usesOriginalQueryPositions and kernelEntry.returnsInSelectedOrder and
            (if kernelEntry.attentionFamily == AttentionFamily::compactCow8Group ?
                kernelEntry.flashPair->SequenceFunctions::size() == 1 and QualifiedFlashPair(kernelEntry.flashPair,
                    kernelEntry.originalAttentionDispatch,kernelEntry.compactAttentionDispatch,kvCount,queryCount) else true)
    }
    calc def ExtraForkStores {
        doc /* Two private children at start+common. Each common projected K/V in their divergent block needs one extra destination per layer. All preceding blocks can share one page. Resident-prefix setup is priced separately. */
        in start : Integer; in common : Integer; in pageTokens : Integer; return : Integer;
        if start < 0 or common < 0 or pageTokens <= 0 ? -1 else
            if (start+common) % pageTokens < common ? (start+common) % pageTokens else common
    }
    item def ForkScatterEntry {
        doc /* Applies to the exact compiled scatter, page views and attention binary for the offered shape. A multi-destination scatter broadcasts the same encoded K/V word, including the same rounding. */
        attribute availableCopies : Integer;
        attribute originalPositions : Boolean; attribute pinnedPaths : Boolean;
        attribute scatterVisible : Boolean; attribute sameNumerics : Boolean;
        attribute recoverableCuts : Boolean;
    }
    calc def CoversForkScatter {
        in item provider : ForkScatterEntry; in copies : Integer; return : Boolean;
        copies >= 0 and provider.availableCopies >= copies and provider.originalPositions and provider.pinnedPaths and
            provider.scatterVisible and provider.sameNumerics and provider.recoverableCuts
    }
    calc def SafeWriterAtRead {
        in item writer : PagedCell; in item reader : PagedCell; in pageTokens : Integer;
        return : Boolean;
        if pageTokens <= 0 ? false else writer.position >= 0 and reader.position >= 0 and writer.page >= 0 and reader.page >= 0 and
            ((writer.page == reader.page and writer.position % pageTokens == reader.position % pageTokens) ==
             (writer.root == reader.root and writer.position == reader.position))
    }
    calc def LayerReadyForQueries {
        doc /* reads enumerates the causal prefix of each demanded query. A conflicting writer also conflicts with its own required read when that write has an observer. Require write/write isolation independently, including undemanded positions. */
        in item writes : PagedCell[1..*] ordered; in item reads : PagedCell[1..*] ordered nonunique;
        in rows : Integer; in pageTokens : Integer; in exactBindings : Boolean; in scatterVisible : Boolean;
        return : Boolean;
        rows > 0 and writes->SequenceFunctions::size() == rows and pageTokens > 0 and exactBindings and scatterVisible and
            (1..rows)->ControlFunctions::forAll { in i : Integer;
                item w : PagedCell = writes#(i);
                w.page >= 0 and w.position >= 0 and
                (1..reads->SequenceFunctions::size())->ControlFunctions::forAll { in j : Integer;
                    SafeWriterAtRead(w,reads#(j),pageTokens) } and
                (1..rows)->ControlFunctions::forAll { in j : Integer;
                    item other : PagedCell = writes#(j);
                    i == j or ((other.root != w.root or other.position != w.position) and
                        (other.page != w.page or other.position % pageTokens != w.position % pageTokens))
                }
            }
    }

    calc def QualifiesWinnerOverlay {
        doc /* Applies to the actual segmented verifier and the ordinary successor on the adopted directory. Full tile reads require addressable padding and an inactive-lane arithmetic contract; a cursor bound alone covers only logical reads. */
        in exactShapeAndWords : Boolean; in causalOrder : Boolean; in inactiveLanesQualified : Boolean;
        in allStatesRecoverable : Boolean; return : Boolean;
        exactShapeAndWords and causalOrder and inactiveLanesQualified and allStatesRecoverable
    }
}
