// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0179 (57th Session Package):
//   Wave-5 Complete Zero-Legacy FFI Excision (-41 FFI: 718 -> 677, cumulative -342
//   from 1019, 0 duplicates, 0 new FFI, 0 legacy shims, 13 legacy C/H/CBMC files
//   physically deleted, 8 deleted C/H files permanently locked in boundary gate,
//   0 pure- filename prefixes).

package KontinuumZeroLegacyEmmuSmtProfileBundleFfiProtocols {
    private import ScalarValues::*;

    requirement def EmmuArenaEscapeGhostZeroLegacyReq {
        doc /* Dual-Plane EMMU Arena, 128-bit Ghost-Resonance Scan, Anti-Trap Firewall, SRFI-226 Virtual Capabilities, Expert-VM Routing Sketch, and Closed-Loop Escape-Velocity Orchestrator (20 FFI) migrated to native Scheme runtime/emmu-kv/epistemic-arena.ss; csrc/core/emmu.c, csrc/core/emmu_escape.c, csrc/include/kont_emmu.h, and csrc/include/kont_emmu_escape.h physically deleted and permanently forbidden. */
    }

    requirement def SpecMemoTreeH21ZeroLegacyReq {
        doc /* Algebraic Speculative Memo-Tree Index (H19) and Neuro-Symbolic Byte-DFA x Graft Cascade Compactor (H21) (10 FFI across SMT and SPSC memo/H21 bridge) migrated to native Scheme O(1) hash-table index runtime/emmu-kv/spec-memo-index.ss; csrc/core/spec_memo_tree.c and csrc/include/kont_spec_memo_tree.h physically deleted and permanently forbidden. */
    }

    requirement def ProfileBundleAtomicZeroLegacyReq {
        doc /* Atomic Double-Buffered Profile Bundle Validator, Ticket-Pinned Registry, and O(1) Rollback (9 FFI) migrated to native Scheme runtime/substrate-bridge/profile-bundle.ss; csrc/core/profile_bundle.c and csrc/include/kont_profile_bundle.h physically deleted and permanently forbidden. */
    }

    requirement def MiscThreadBucketBitsetBenchZeroLegacyReq {
        doc /* Non-hardware host thread bucket and dead bitset microbench wrapper (2 FFI) excised cleanly to native Gambit Scheme. */
    }

    part def WaveFiveBoundaryContract {
        attribute beforeFfi : Integer;
        attribute afterFfi : Integer;
        attribute excisedFfi : Integer;
        attribute newFfi : Integer;
        attribute duplicateFfi : Integer;
        attribute legacyShims : Integer;
        attribute deletedLegacyFiles : Integer;
        attribute forbiddenBoundaryFilesAdded : Integer;
        attribute purePrefixedFiles : Integer;
        attribute metalDirFiles : Integer;
        attribute metalKernelVoidHits : Integer;
        attribute dualFrameworkHits : Integer;
    }

    calc def WaveFiveBoundaryValid {
        in beforeFfi : Integer;
        in afterFfi : Integer;
        in excisedFfi : Integer;
        in newFfi : Integer;
        in duplicateFfi : Integer;
        in legacyShims : Integer;
        in deletedLegacyFiles : Integer;
        in forbiddenBoundaryFilesAdded : Integer;
        in purePrefixedFiles : Integer;
        in metalDirFiles : Integer;
        in metalKernelVoidHits : Integer;
        in dualFrameworkHits : Integer;
        return ok : Boolean =
            (beforeFfi - excisedFfi == afterFfi) and
            (excisedFfi >= 41) and
            (afterFfi < 680) and
            (newFfi == 0) and
            (duplicateFfi == 0) and
            (legacyShims == 0) and
            (deletedLegacyFiles >= 13) and
            (forbiddenBoundaryFilesAdded >= 8) and
            (purePrefixedFiles == 0) and
            (metalDirFiles <= 67) and
            (metalKernelVoidHits == 0) and
            (dualFrameworkHits == 0);
    }

    calc def Audit {
        return ok : Boolean =
            // Positive witness: exact ADR-0179 Wave-5 zero-legacy excision (718 -> 677, -41 FFI, -13 files, +8 boundary locks, 0 pure-* files)
            WaveFiveBoundaryValid(718, 677, 41, 0, 0, 0, 13, 8, 0, 67, 0, 0) and
            // Negative witness 1: rejects any new FFI introduced during excision
            not WaveFiveBoundaryValid(718, 677, 41, 1, 0, 0, 13, 8, 0, 67, 0, 0) and
            // Negative witness 2: rejects duplicate c-kont-* FFI bindings
            not WaveFiveBoundaryValid(718, 677, 41, 0, 1, 0, 13, 8, 0, 67, 0, 0) and
            // Negative witness 3: rejects leaving legacy shims behind
            not WaveFiveBoundaryValid(718, 677, 41, 0, 0, 1, 13, 8, 0, 67, 0, 0) and
            // Negative witness 4: rejects redundant pure- prefixed module filenames
            not WaveFiveBoundaryValid(718, 677, 41, 0, 0, 0, 13, 8, 1, 67, 0, 0) and
            // Negative witness 5: rejects exceeding Metal directory file cap or hardcoded kernel void
            not WaveFiveBoundaryValid(718, 677, 41, 0, 0, 0, 13, 8, 0, 68, 0, 0) and
            // Negative witness 6: rejects forbidden terminology or missing boundary locks
            not WaveFiveBoundaryValid(718, 677, 41, 0, 0, 0, 13, 7, 0, 67, 0, 1);
    }
}
