// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ParkedPrefix {
    private import ScalarValues::*;
    private import SequenceFunctions::size;
    private import BranchIdentity::*;
    private import HostKvCustody::HostKvLease;

    item def ParkedKv :> HostKvLease {
        item owner : BranchInstanceKey;
        attribute prefixEnd : Integer;
        item parkedRoot : DeviceTableBinding[0..1];
        doc /* Exclusive end of the materialized prefix. Its identity includes the exact tokens and positions, weights, adapter and KV-producing numeric configuration. The logical lease can outlive its device binding. */
        assert constraint { prefixEnd >= 0 and (parkedRoot->size() == 0 or
            SameBranchInstance(owner.branchId,owner.incarnation,parkedRoot.owner.branchId,parkedRoot.owner.incarnation)) }
    }
    item def DeviceTableBinding :> HostKvLease {
        doc /* Immutable resident row handle including arena, device, ABI, table backing and mapping version. Holding the root keeps its page references live. */
        item owner : BranchInstanceKey;
        attribute bindingId : Integer;
    }
    enum def PrefixRoute { enum reuseRoot; enum rebindPages; enum restoreCopy; enum replaySuffix; }
    item def BlockPrefixEdit {
        doc /* Issued while constructing the new immutable root. child begins with the first kept full page generations of parent. The old pins stay with their original ticket. */
        item parent : ExecutionLineage::FullBlockView; item child : ExecutionLineage::FullBlockView;
        attribute kept : Integer;
    }
    calc def ValidPrefixEdit {
        in item edit : BlockPrefixEdit; in item expected : ExecutionLineage::FullBlockView;
        return : Boolean;
        ExecutionLineage::SameBlockView(edit.parent,expected) and edit.child.domainId == edit.parent.domainId and
            edit.kept >= 0 and edit.kept <= edit.parent.extent and edit.kept <= edit.child.extent
    }
    calc def CanRenewComparison {
        doc /* Strict bounds include the first unequal page on BOTH parents. An edit ending at the previous mismatch can change it. In that case resume the comparison from min(oldDepth, leftKept, rightKept). */
        in item old : ExecutionLineage::AnchorComparison; in item a : BlockPrefixEdit; in item b : BlockPrefixEdit;
        return : Boolean;
        ValidPrefixEdit(a,old.anchor) and ValidPrefixEdit(b,old.member) and a.child.domainId == b.child.domainId and
            old.depth >= 0 and old.depth < a.kept and old.depth < b.kept
    }
    private calc def MatchPromptFrom {
        in saved : Integer[0..*] ordered nonunique; in ids : Integer[0..*] ordered nonunique;
        in pos : Integer; return : Integer;
        if pos > saved->size() or pos >= ids->size() ? pos-1
        else if saved#(pos) != ids#(pos) ? pos-1 else MatchPromptFrom(saved,ids,pos+1)
    }
    calc def ReusablePromptTokens {
        doc /* saved is the exact visible resident state history. Compare the weights, adapters, state law, positions, layout and live arena generation before counting IDs. The adopted prompt's last ID belongs to first decode. LocatePrefix qualifies the backing and write lease separately. */
        in exactStateOrigin : Boolean; in saved : Integer[0..*] ordered nonunique;
        in ids : Integer[0..*] ordered nonunique; return : Integer;
        if exactStateOrigin ? MatchPromptFrom(saved,ids,1) else 0
    }
    calc def LocatePrefix {
        in samePrefix : Boolean;
        in exactPagesResident : Boolean;
        in samePublishedRoot : Boolean;
        in exactBackingCopy : Boolean;
        return : PrefixRoute;
        if not samePrefix ? PrefixRoute::replaySuffix
        else if exactPagesResident ? (if samePublishedRoot ? PrefixRoute::reuseRoot else PrefixRoute::rebindPages)
        else if exactBackingCopy ? PrefixRoute::restoreCopy else PrefixRoute::replaySuffix
    }
    action def CheckParkedPrefix {
        in item lease : ParkedKv;
        in samePrefix : Boolean;
        in exactPagesResident : Boolean;
        in samePublishedRoot : Boolean;
        in exactBackingCopy : Boolean;
        out route : PrefixRoute = LocatePrefix(samePrefix, exactPagesResident, samePublishedRoot, exactBackingCopy);
        assert constraint { not samePublishedRoot or (exactPagesResident and lease.parkedRoot->size() == 1) }
        doc /* Recurrent-state checks the authoritative tier and mapping at admission. Rebind and restore publish a current root. Replay starts at the longest currently certified prefix (possibly zero). Every path needs a new exclusive grant before writing. */
    }
}
