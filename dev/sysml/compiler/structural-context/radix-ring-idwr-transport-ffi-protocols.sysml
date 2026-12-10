// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0175 (56th Session Package):
//   Wave-4 Complete Zero-Legacy FFI Excision (-53 FFI: 771 -> 718, 0 duplicates,
//   0 new FFI, 0 legacy shims, 8 legacy C/H/CBMC files physically deleted including
//   both csrc/core/scheduler.c and csrc/core/idwr_router.c, 0 pure- prefixes).

package KontinuumZeroLegacyRadixRingIdwrTransportFfiProtocols {
    private import ScalarValues::*;

    requirement def RadixPrefixCacheZeroLegacyReq {
        doc /* Radix prefix-cache (8 FFI) migrated to native Scheme O(1) hash table with saturating TTL pin guard and exact slab refcount conservation; csrc/core/scheduler.c physically deleted. */
    }

    requirement def EpochContinuationRingZeroLegacyReq {
        doc /* Epoch-pinned continuation command ring (7 FFI) migrated to native Scheme u64vector ring buffer; kont_ring_* deleted from csrc/core/arena.c. */
    }

    requirement def SingleFlightMerkleTransportZeroLegacyReq {
        doc /* Merkle KV SHA-256 chain, composite single-flight key, pluggable transport driver selector, and host platform name (6 FFI) migrated to native Gerbil :std/crypto/digest, :std/crypto/hmac, and :std/vector/u8vector; csrc/core/single_flight_and_transport.c, csrc/include/kont_single_flight.h, and csrc/core/merkle_kv_chain.c physically deleted. */
    }

    requirement def IdwrControlPlaneZeroLegacyReq {
        doc /* All 14 IDWR control-plane routing, option-tree, early-exit, prefetch, parasitic-halt, Brier/Top1, 5-lane governor, and witness pack/unpack FFI + static C shims migrated to native Scheme; csrc/core/idwr_router.c (700L) physically deleted and permanently forbidden. */
    }

    requirement def PlatformCatalogZeroLegacyReq {
        doc /* Static host/backend catalog, format/backend parsers, DAG FNV-64 digest, KV/MLA slot geometry, host page bytes, and microbench loops (18 FFI) migrated to native Scheme with 0 FFI overhead and 0 redundant pure- naming prefixes. */
    }

    part def WaveFourBoundaryContract {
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

    calc def WaveFourBoundaryValid {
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
            (excisedFfi >= 53) and
            (afterFfi < 720) and
            (newFfi == 0) and
            (duplicateFfi == 0) and
            (legacyShims == 0) and
            (deletedLegacyFiles >= 8) and
            (forbiddenBoundaryFilesAdded >= 5) and
            (purePrefixedFiles == 0) and
            (metalDirFiles <= 67) and
            (metalKernelVoidHits == 0) and
            (dualFrameworkHits == 0);
    }

    calc def Audit {
        return ok : Boolean =
            // Positive witness: exact ADR-0175 Wave-4 zero-legacy excision (771 -> 718, -53 FFI, -8 files, 0 pure-* files)
            WaveFourBoundaryValid(771, 718, 53, 0, 0, 0, 8, 5, 0, 67, 0, 0) and
            // Negative witness 1: rejects any new FFI introduced during excision
            not WaveFourBoundaryValid(771, 718, 53, 1, 0, 0, 8, 5, 0, 67, 0, 0) and
            // Negative witness 2: rejects duplicate c-kont-* FFI bindings
            not WaveFourBoundaryValid(771, 718, 53, 0, 1, 0, 8, 5, 0, 67, 0, 0) and
            // Negative witness 3: rejects leaving legacy shims behind
            not WaveFourBoundaryValid(771, 718, 53, 0, 0, 1, 8, 5, 0, 67, 0, 0) and
            // Negative witness 4: rejects redundant pure- prefixed module filenames
            not WaveFourBoundaryValid(771, 718, 53, 0, 0, 0, 8, 5, 1, 67, 0, 0) and
            // Negative witness 5: rejects exceeding Metal directory file cap or hardcoded kernel void
            not WaveFourBoundaryValid(771, 718, 53, 0, 0, 0, 8, 5, 0, 68, 0, 0) and
            // Negative witness 6: rejects forbidden terminology or missing boundary locks
            not WaveFourBoundaryValid(771, 718, 53, 0, 0, 0, 8, 4, 0, 67, 0, 1);
    }
}
