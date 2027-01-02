// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XLI (Wave-23 / Defects M40a-M40e):
// Atomic EMMU Slab Arena Lifecycle, Persistent pt-seg COW Conservation,
// Atomic Sequence Adopt, Race-Free SSM Sole-Owner Borrow & ADR-0203 CLOS-MOP.

package EmmuSlabArenaCowAndSsmBorrowArchitecture {
  private import ScalarValues::*;

  // ============================================================================
  // Requirements (REQ-ESAC-1 .. REQ-ESAC-5)
  // ============================================================================

  requirement def ReqAtomicArenaDestroyAndCheckedSlabIo {
    doc /* REQ-ESAC-1 (M40a): Destroying an EMMU slab arena MUST claim an
         * atomic closed-b flag 0->1 exact-once via acquire-release swap, drain
         * arena.mu via zero-closure unwind-protect to detach backing memory
         * and child SSM pool, and invoke teardown callbacks outside arena.mu.
         * Every slab alloc/retain/release/read/write/copy MUST check closed-b,
         * enforce buffer bounds, and roll back newly allocated blocks on
         * backing write failure using a zero-alloc zero-u8 slab buffer. */
  }

  requirement def ReqExactOnceSeqReleaseAdoptAndLockConsistentFork {
    doc /* REQ-ESAC-2 (M40b): emmu-seq-release-all! MUST atomically claim a
         * sequence released-b flag exact-once under arena.mu and run external
         * free callbacks outside arena.mu. emmu-seq-adopt! MUST reject self-
         * adoption and released dst/src endpoints, swapping ownership and
         * releasing old dst refs atomically under arena.mu. emmu-seq-fork and
         * emmu-seq-fork-prefix MUST inspect parent state inside arena.mu and
         * verify SSM slot retain status before exposing child handles. */
  }

  requirement def ReqLockAtomicCowAndCheckedCopyRollback {
    doc /* REQ-ESAC-3 (M40c): emmu-seq-ensure-writable-block! and
         * emmu-seq-ensure-writable-ssm-slot! MUST execute prefix detach,
         * OOM-rollback growth, refcount==1 sole-owner check, COW allocation,
         * and checked backing copy atomically under strict arena.mu -> ssm.mu
         * lock order, rolling back newly allocated blocks on copy failure so
         * forked siblings are never mutated in place and zero blocks leak. */
  }

  requirement def ReqAtomicSoleOwnerSsmBorrowAndLockedAttach {
    doc /* REQ-ESAC-4 (M40d): emmu-seq-take-sole-ssm-slot! and
         * emmu-seq-restore-ssm-slot! MUST reject self-transfer, cross-arena
         * mismatches, closed arenas, and released sequences, executing the
         * sole-owner rc==1 verification and ownership move atomically under
         * arena.mu -> ssm.mu. emmu-arena-attach-ssm-pool! MUST swap pools
         * under arena.mu only when the prior pool has zero live slots. */
  }

  requirement def ReqValidatedAssembleRefcountCapAndTrackedClosMop {
    doc /* REQ-ESAC-5 (M40e): emmu-seq-assemble-from-blocks MUST verify that
         * every candidate block id is in-bounds and live (rc > 0) under
         * arena.mu before moving ownership. Refcount retention MUST enforce
         * an explicit s32 upper bound (+max-slab-refcount+). The module MUST
         * split cleanly under 800L per file (emmu-slab-storage.ss +
         * emmu-slab-arena.ss), eliminate hot-path lock closures, and register
         * an ADR-0203 defmethod/tracked EmmuSlabArenaEngine. prototype. */
  }

  // ============================================================================
  // Structural Architecture
  // ============================================================================

  part def AtomicEmmuSlabStorage {
    attribute pageAlignBytes : Integer = 16384;
    attribute maxSlabRefcount : Integer = 1073741823;
    attribute atomicCasDestroyFlag : Boolean = true;
    attribute zeroAllocZeroFillBuffer : Boolean = true;
    attribute unwindProtectArenaMutex : Boolean = true;
    attribute strictIoBoundsValidation : Boolean = true;
  }

  part def PersistentPtSegCowSequencePlane {
    attribute atomicSeqReleaseFlag : Boolean = true;
    attribute lockConsistentForkAndPrefix : Boolean = true;
    attribute atomicAdoptRejectsSelfAndReleased : Boolean = true;
    attribute lockAtomicCowWithCopyRollback : Boolean = true;
    attribute validatedAssemblePrefixLiveness : Boolean = true;
  }

  part def DecoupledSsmSoleOwnerBorrowPlane {
    attribute strictParentBeforePoolLockOrder : Boolean = true;
    attribute sameArenaAndDistinctSeqGuard : Boolean = true;
    attribute atomicSoleOwnerRcCheckAndMove : Boolean = true;
    attribute lockedSsmPoolAttachSwap : Boolean = true;
  }

  part def EmmuSlabArenaCowAndSsmSubstrate {
    part storage : AtomicEmmuSlabStorage;
    part sequences : PersistentPtSegCowSequencePlane;
    part ssmBorrow : DecoupledSsmSoleOwnerBorrowPlane;

    attribute zeroFfi : Boolean = true;
    attribute zeroAnyContracts : Boolean = true;
    attribute maxFileLinesEnforced : Integer = 800;
    attribute trackedClosMopRegistered : Boolean = true;
  }

  // ============================================================================
  // Verification Bindings
  // ============================================================================

  verification def VerifyEmmuSlabArenaSafety {
    subject substrate : EmmuSlabArenaCowAndSsmSubstrate;

    objective {
      verify requirement rOne : ReqAtomicArenaDestroyAndCheckedSlabIo;
      verify requirement rTwo : ReqExactOnceSeqReleaseAdoptAndLockConsistentFork;
      verify requirement rThree : ReqLockAtomicCowAndCheckedCopyRollback;
      verify requirement rFour : ReqAtomicSoleOwnerSsmBorrowAndLockedAttach;
      verify requirement rFive : ReqValidatedAssembleRefcountCapAndTrackedClosMop;
    }
  }
}
