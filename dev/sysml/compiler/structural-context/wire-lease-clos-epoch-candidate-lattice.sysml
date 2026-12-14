/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * SysML v2 Structural Architecture: Exclusive Wire-Ring Borrow Leases,
 * Lock-Free Atomic-Epoch CLOS Dispatch, and Canonical Prewarm Candidate Lattice.
 */
package WireLeaseClosEpochCandidateLattice {
    private import ScalarValues::*;

    part def ExclusiveWireRingLease {
        attribute borrowPrimitive : String = "still-wire-ring-try-borrow-slot!";
        attribute releasePrimitive : String = "still-wire-ring-release-slot!";
        attribute unborrowedAcquireExports : Integer = 0;
        attribute releaseOnOverflow : Boolean = true;
    }

    part def LockFreeAtomicEpochClosDispatch {
        attribute hotPathDispatch : String = "clos-gen-cache-call-fast!";
        attribute coldPathSync : String = "clos-gen-cache-sync!";
        attribute trackedMethodMacro : String = "defmethod/tracked";
        attribute reflectiveHotCallExports : Integer = 0;
    }

    part def CanonicalPrewarmCandidateLattice {
        attribute tupleArity : Integer = 3;
        attribute legacyPairCoercions : Integer = 0;
        attribute failClosedOnMalformed : Boolean = true;
    }

    part def WireLeaseClosEpochLatticeClosure {
        part wireLease : ExclusiveWireRingLease;
        part closEpoch : LockFreeAtomicEpochClosDispatch;
        part candidateLattice : CanonicalPrewarmCandidateLattice;
        attribute acyclicDagSccs : Integer = 0;
    }
}
