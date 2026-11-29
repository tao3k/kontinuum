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
