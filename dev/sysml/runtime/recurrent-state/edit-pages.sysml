// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package EditKvPages {
    private import ScalarValues::*;
    private import SequenceFunctions::*;
    private import ControlFunctions::forAll;
    private import HostKvCustody::HostKvLease;
    private import BranchIdentity::BranchInstanceKey;

    calc def VisibleSlots {
        in length : Integer;
        in width : Integer;
        in pageIndex : Integer;
        return : Integer;
        if length <= pageIndex * width ? 0
        else if length >= (pageIndex + 1) * width ? width
        else length - pageIndex * width
    }
    calc def FitsVisibleMap {
        in length : Integer;
        in width : Integer;
        in count : Integer;
        return : Boolean;
        width > 0 and length >= 0 and (if length == 0 ? count == 0
            else (count - 1) * width < length and length <= count * width)
    }
    item def EditArena {
        doc /* Bounded native storage shared by requests with compatible device, page layout and KV precision. The grant allocator serializes changes to the free-slab count. */
        attribute width : Integer;
        attribute slabBytes : Integer;
        attribute slabCount : Integer;
        attribute kvBudgetBytes : Integer;
        assert constraint { width > 0 and slabBytes > 0 and slabCount > 0 and slabCount * slabBytes <= kvBudgetBytes }
    }
    item def EditPageView :> HostKvLease {
        doc /* Active mapping for a model state with appendable paged KV and a prefix cursor. Page IDs name live physical slabs. The last page exposes only VisibleSlots entries. The allocator and in-flight readers may hold additional storage. */
        item arena : EditArena;
        attribute width : Integer;
        bind width = arena.width;
        attribute visibleLength : Integer;
        attribute pageIds : Integer[0..*] ordered;
        assert constraint { FitsVisibleMap(visibleLength, width, pageIds->size()) }
    }
    item def ResidentEditTable :> HostKvLease {
        doc /* A retained native page-table version owns every mapped slab, including bounded private spare capacity. A device reference to this root keeps the table backing and all those slabs alive. Mapping changes require a new version; storage reuse requires quiescence. Logical valid length belongs to EditPageView. */
        item arena : EditArena;
        item owner : BranchInstanceKey;
        item executionProfile;
        item tableStorage;
        attribute rowId : Integer;
        attribute version : Integer;
        attribute rowCapacity : Integer;
        attribute spareLimit : Integer;
        attribute pageIds : Integer[0..*] ordered;
        assert constraint { rowCapacity >= pageIds->size() and arena.slabCount >= pageIds->size() and spareLimit >= 0 }
    }
    action def OpenEmptyEditCache {
        doc /* Start a cold request in an already allocated pool. No physical pages are owned by this empty view. Prefill will produce the first decode cursor. */
        in item pool : EditArena;
        out item emptyView : EditPageView;
        bind emptyView.arena = pool;
        assert constraint { emptyView.visibleLength == 0 }
    }
    calc def SameLeadingPages {
        in leftIds : Integer[0..*] ordered;
        in rightIds : Integer[0..*] ordered;
        in count : Integer;
        return : Boolean;
        if count < 0 or count > leftIds->size() or count > rightIds->size() ? false
        else if count == 0 ? true
        else leftIds->subsequence(1, count) == rightIds->subsequence(1, count)
    }
    calc def ExtendsEditPages {
        doc /* Source has a retained exact prefix. Complete pages retain their IDs. On first write to a protected partial tail, the writer copies its live slots before extending the new slab. An exclusively writable tail keeps its ID. */
        in baseIds : Integer[0..*] ordered;
        in baseLength : Integer;
        in writtenIds : Integer[0..*] ordered;
        in width : Integer;
        in protectedTail : Boolean;
        return : Boolean;
        if not FitsVisibleMap(baseLength, width, baseIds->size()) or writtenIds->size() < baseIds->size() ? false
        else if baseLength == baseIds->size() * width ? SameLeadingPages(baseIds, writtenIds, baseIds->size())
        else SameLeadingPages(baseIds, writtenIds, baseIds->size() - 1) and
            (if protectedTail ? writtenIds->excludes(baseIds#(baseIds->size()))
             else baseIds#(baseIds->size()) == writtenIds#(baseIds->size()))
    }
    calc def TailRowsToCopy {
        doc /* FP16 paged GQA. Only valid K and V rows of a protected partial last page need transferring to a new slab. */
        in length : Integer;
        in width : Integer;
        in pageCount : Integer;
        in protectedTail : Boolean;
        return : Integer;
        if not protectedTail or pageCount == 0 or length == pageCount * width ? 0
        else VisibleSlots(length, width, pageCount - 1)
    }
    calc def CanReserveEditWindow {
        in length : Integer;
        in inputs : Integer;
        in width : Integer;
        in oldPages : Integer;
        in windowPages : Integer;
        in protectedTail : Boolean;
        in availableSlabs : Integer;
        return : Boolean;
        inputs > 0 and FitsVisibleMap(length, width, oldPages) and
            FitsVisibleMap(length + inputs, width, windowPages) and
            availableSlabs >= windowPages - oldPages +
                (if TailRowsToCopy(length, width, oldPages, protectedTail) > 0 ? 1 else 0)
    }
    calc def FreshEditSlabs {
        in activePages : Integer;
        in windowPages : Integer;
        in carriedSpareCount : Integer;
        in copyRows : Integer;
        return : Integer;
        windowPages - activePages - carriedSpareCount + (if copyRows > 0 ? 1 else 0)
    }
    calc def CarryMatchesWindow {
        doc /* Only the same already-owned consecutive spare IDs can reduce the grant from the free pool. Page indices in subsequence are one-based. */
        in oldIds : Integer[0..*] ordered;
        in plannedIds : Integer[0..*] ordered;
        in activePages : Integer;
        in carried : Integer;
        return : Boolean;
        if activePages < 0 or carried < 0 or activePages + carried > oldIds->size()
            or activePages + carried > plannedIds->size() ? false
        else if carried == 0 ? true
        else oldIds->subsequence(activePages + 1, activePages + carried) ==
            plannedIds->subsequence(activePages + 1, activePages + carried)
    }
    item def EditWriteWindow {
        doc /* One native reservation. Capacity is not readable KV. Recurrent-state grants a single writer only after atomically securing all needed idle slabs and the write right. Any reader, checkpoint or incompatible device pin protects the partial tail. A stale grant cannot be used for another branch. */
        item baseView : EditPageView;
        item priorTable : ResidentEditTable;
        item commandTable : ResidentEditTable;
        bind priorTable.arena = baseView.arena;
        bind commandTable.arena = priorTable.arena;
        bind commandTable.owner = priorTable.owner;
        bind commandTable.executionProfile = priorTable.executionProfile;
        attribute carriedSpareCount : Integer;
        attribute inputCount : Integer;
        attribute protectedTail : Boolean;
        attribute availableAtGrant : Integer;
        attribute availableAfterGrant : Integer;
        attribute pageIds : Integer[1..*] ordered;
        attribute copyRows : Integer = TailRowsToCopy(baseView.visibleLength,
            baseView.width, baseView.pageIds->size(), protectedTail);
        attribute freshSlabs : Integer = FreshEditSlabs(baseView.pageIds->size(), pageIds->size(), carriedSpareCount, copyRows);
        attribute firstFreshIndex : Integer = baseView.pageIds->size() + carriedSpareCount + 1;
        assert constraint {
            (if firstFreshIndex > pageIds->size() ? true else
                pageIds->subsequence(firstFreshIndex, pageIds->size())->forAll {
                    in slabId : Integer; priorTable.pageIds->excludes(slabId)
                }) and
            (copyRows == 0 or priorTable.pageIds->excludes(pageIds#(baseView.pageIds->size())))
        }
        assert constraint {
            SameLeadingPages(baseView.pageIds, priorTable.pageIds, baseView.pageIds->size()) and
            priorTable.pageIds->size() - baseView.pageIds->size() <= priorTable.spareLimit and
            CarryMatchesWindow(priorTable.pageIds, pageIds, baseView.pageIds->size(), carriedSpareCount) and
            SameLeadingPages(pageIds, commandTable.pageIds, pageIds->size()) and
            commandTable.pageIds->size() <= pageIds->size() + commandTable.spareLimit and
            (commandTable.pageIds->size() == pageIds->size() or
                CarryMatchesWindow(priorTable.pageIds, commandTable.pageIds, pageIds->size(),
                    commandTable.pageIds->size() - pageIds->size()))
        }
        assert constraint {
            commandTable.pageIds == priorTable.pageIds or commandTable.version != priorTable.version
        }
        assert constraint {
            availableAtGrant <= baseView.arena.slabCount - priorTable.pageIds->size() and
            availableAfterGrant == availableAtGrant - freshSlabs and availableAfterGrant >= 0
        }
        assert constraint {
            CanReserveEditWindow(baseView.visibleLength, inputCount, baseView.width,
                baseView.pageIds->size(), pageIds->size(), protectedTail, availableAtGrant + carriedSpareCount)
            and ExtendsEditPages(baseView.pageIds, baseView.visibleLength, pageIds, baseView.width, protectedTail)
        }
    }
    calc def IsInPlaceCut {
        in writtenIds : Integer[0..*] ordered;
        in writtenEnd : Integer;
        in keptIds : Integer[0..*] ordered;
        in keptEnd : Integer;
        in width : Integer;
        return : Boolean;
        keptEnd <= writtenEnd and FitsVisibleMap(writtenEnd, width, writtenIds->size()) and
            FitsVisibleMap(keptEnd, width, keptIds->size()) and
            SameLeadingPages(writtenIds, keptIds, keptIds->size())
    }

    calc def EagerForkPositions {
        doc /* Per layer, copy live old tail slots into a fresh canonical page and duplicate old or newly projected slots up to the fork on its second ordinary page. */
        in start : Integer; in common : Integer; in width : Integer; return : Integer;
        if start < 0 or common < 0 or width <= 0 ? -1 else start % width + (start+common) % width
    }
    calc def WinnerForkPositions {
        doc /* Pinned immutable parent and exclusive trunk. An aligned full alternate page transfers by handle. A partial cut before the alternate consumes only trunk state. */
        in start : Integer; in common : Integer; in width : Integer; in kept : Integer; in alternate : Boolean;
        return : Integer;
        if start < 0 or common < 0 or width <= 0 or kept < 0 or kept > common+1 ? -1
        else if kept == 0 ? 0 else start % width + (if alternate and kept > common and (start+common) % width != 0 ? 1 else 0)
    }
    item def WinnerPageLease {
        item waitBinding : ProgramBranchOwner::ProgramWait;
        item original : MetalRetirement::MetalSubmissionKey;
        attribute sourceRoot : Integer; attribute exclusiveRoot : Integer; attribute allocationGeneration : Integer;
    }
    calc def SameWinnerLease {
        in item expected : WinnerPageLease; in item received : WinnerPageLease; return : Boolean;
        ProgramBranchOwner::SameProgramWait(expected.waitBinding,received.waitBinding) and
          MetalRetirement::SameMetalSubmission(expected.original.queueInstance,expected.original.slotId,expected.original.submitEpoch,
            received.original.queueInstance,received.original.slotId,received.original.submitEpoch) and
          expected.sourceRoot == received.sourceRoot and expected.exclusiveRoot == received.exclusiveRoot and
          expected.allocationGeneration == received.allocationGeneration
    }
    calc def MaySettleWinner {
        doc /* Settling a revoked lease releases only its borrowed references. Publication additionally requires a successful original result, live owner and a complete certified cut at landing. */
        in sameLease : Boolean; in originalFence : Boolean; in outstandingSlices : Integer;
        in revoked : Boolean; in completeOwnerCut : Boolean; return : Boolean;
        sameLease and originalFence and outstandingSlices == 0 and (revoked or completeOwnerCut)
    }
    action def SettleWinnerLease {
        in item issued : WinnerPageLease; in item receipt : WinnerPageLease;
        in originalFence : Boolean; in outstandingSlices : Integer; in currentOwner : Boolean;
        in revoked : Boolean; in certifiedCutComplete : Boolean;
        attribute same : Boolean = SameWinnerLease(issued,receipt);
        out settled : Boolean = MaySettleWinner(same,originalFence,outstandingSlices,
            revoked or not currentOwner,currentOwner and certifiedCutComplete);
        out installed : Boolean = settled and currentOwner and not revoked and certifiedCutComplete;
        out discarded : Boolean = settled and not installed;
    }
    calc def RepairExclusiveAppendLane {
        doc /* Full physical tile of the ordinary first append. The caller owns exclusive next write, a qualified serial seed and its pin, and a witness of equality for any skipped word. The write covers cursor itself. */
        in cursor : Integer; in position : Integer; in width : Integer; in sameEncodedWord : Boolean;
        return : Boolean;
        if width < 1 or cursor < 0 ? false else
            cursor < position and position < cursor - (cursor % width) + width and not sameEncodedWord
    }

    calc def MayWriteSlabInPlace {
        doc /* A sealed shared directory owns a leaf even if the native leaf
           count is one. A writer detaches into its own overlay. A private
           writable page also requires a current exclusive access lease. */
        in sealedLeaf : Boolean; in directRefs : Integer; in exclusiveLease : Boolean; return : Boolean;
        not sealedLeaf and directRefs == 1 and exclusiveLease
    }
    calc def MayDetachDirectoryPages {
        in exactGeneration : Boolean; in activeLease : Boolean; in otherBranches : Integer;
        in parkedHolders : Integer; in deviceHolders : Integer; return : Boolean;
        exactGeneration and activeLease and otherBranches == 0 and parkedHolders == 0 and deviceHolders == 0
    }
    calc def PageTableSegment {
        doc /* Logical block within this frozen row. -1 is invisible, 0 shared base, 1 private suffix,
           2 the optional row-local prefix exception. The row token cursor still guards partial pages. */
        in block : Integer; in visible : Integer; in baseLength : Integer; in tailLength : Integer;
        in exceptionIndex : Integer; return : Integer;
        if block < 0 or block >= visible or visible > baseLength+tailLength or baseLength < 0 or tailLength < 0 or
          exceptionIndex < -1 or exceptionIndex >= baseLength ? -1
        else if block >= baseLength ? 1 else if block == exceptionIndex ? 2 else 0
    }
    calc def CanPublishDetachedRow {
        doc /* The actor compares branch incarnation and expected revision under its owner turn.
           Fresh physical storage is disjoint from all live pins. Visibility includes completion
           of the copy, and no outstanding writer may still change the source. */
        in expectedBranchVersion : Boolean; in freshRecordAndSlab : Boolean; in addressRepresentable : Boolean;
        in sourceReadOnly : Boolean; in sourceCompletedVisible : Boolean; in copyVisible : Boolean;
        return : Boolean;
        expectedBranchVersion and freshRecordAndSlab and addressRepresentable and
          (sourceReadOnly or sourceCompletedVisible) and copyVisible
    }
}
