// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XL (Wave-22 / Defects M39a-M39e):
// Pin-Safe Zero-FFI Still-Arena Lifecycle, Exception-Safe Lock/FD Reclamation,
// 32-Bit Synthetic Address Isolation, Checked SHM Slab-Ring Transactions &
// ADR-0203 CLOS-MOP Engine Integration.

package StillArenaAndShmRingLifecycleArchitecture {
  private import ScalarValues::*;

  // ============================================================================
  // Requirements (REQ-SASR-1 .. REQ-SASR-5)
  // ============================================================================

  requirement def ReqExactOnceCloseAndZeroUaf {
    doc /* REQ-SASR-1 (M39a): Closing a still-arena slot MUST transition an
         * atomic closed flag 0->1 via acquire-release CAS before removing the
         * slot from the registry and draining its slot mutex to close any
         * file descriptor exact-once. Every in-flight arena op MUST re-verify
         * open status after acquiring the slot mutex, eliminating closed-slot
         * UAF and double-close FD-reuse races. */
  }

  requirement def ReqExceptionSafeLockAndFdReclamation {
    doc /* REQ-SASR-2 (M39b): Every registry mutex, slot mutex, ordered two-slot
         * mutex pair, POSIX flock acquisition, and file-create FileDevice
         * MUST be guarded by unwind-protect. Mode-1 file creation MUST verify
         * exact-write completion and close+unlink on failure or exception so
         * zero locks, zero flocks, and zero file descriptors ever leak. */
  }

  requirement def ReqStrictSyntheticAddressIsolation {
    doc /* REQ-SASR-3 (M39c): Synthetic arena addresses (id << 32 | off) MUST
         * enforce arena size <= +arena-max-bytes+ (0xFFFFC000, strictly < 2^32)
         * across all open modes and reject unknown open modes or out-of-bounds
         * offsets, guaranteeing zero 32-bit offset wraparound into adjacent
         * arena identifiers. */
  }

  requirement def ReqCrossProcessFlockAndCheckedShmRing {
    doc /* REQ-SASR-4 (M39d): File-backed still-arena-copy-u8 MUST acquire
         * unwind-protected POSIX flock (LOCK_SH for read, LOCK_EX for write or
         * memset) consistent with atomic-u64. ShmSlabRing operations MUST
         * reject closed handles, verify copy-u8/memcpy status before sealing
         * or returning read lengths, abort unsealed batch slots on partial
         * failure, and validate attached header data-offset geometry. */
  }

  requirement def ReqTrackedArenaClosMopAndContracts {
    doc /* REQ-SASR-5 (M39e): StillArenaOps MUST expose typed zero-Any slot
         * structs, non-digit liveness diagnostics, and an ADR-0203
         * defmethod/tracked StillArenaEngine. prototype for PostBandwidth and
         * ColdNovelty regime dispatch with zero C/FFI imports. */
  }

  // ============================================================================
  // Structural Architecture
  // ============================================================================

  part def ExactOnceStillArenaRegistry {
    attribute pageBytes : Integer = 16384;
    attribute maxArenaBytes : Integer = 4294950912;
    attribute idShiftBits : Integer = 32;
    attribute atomicCasCloseFlag : Boolean = true;
    attribute postLockClosedRecheck : Boolean = true;
  }

  part def ExceptionSafeLockAndFlockGuard {
    attribute unwindProtectMutex : Boolean = true;
    attribute unwindProtectTwoLockOrder : Boolean = true;
    attribute unwindProtectPosixFlock : Boolean = true;
    attribute checkedFileCreateRollback : Boolean = true;
  }

  part def CheckedShmSlabRingEngine {
    attribute closedHandleGuard : Boolean = true;
    attribute checkedPayloadTransferBeforeSeal : Boolean = true;
    attribute zeroLeakBatchAbort : Boolean = true;
    attribute validatedAttachHeaderGeometry : Boolean = true;
  }

  part def StillArenaAndShmRingSubstrate {
    part registry : ExactOnceStillArenaRegistry;
    part lockGuard : ExceptionSafeLockAndFlockGuard;
    part ringEngine : CheckedShmSlabRingEngine;

    attribute zeroFfi : Boolean = true;
    attribute zeroAnyContracts : Boolean = true;
    attribute trackedClosMopRegistered : Boolean = true;
  }

  // ============================================================================
  // Verification Bindings
  // ============================================================================

  verification def VerifyStillArenaAndShmRingLifecycle {
    subject substrate : StillArenaAndShmRingSubstrate;

    objective {
      verify requirement rOne : ReqExactOnceCloseAndZeroUaf;
      verify requirement rTwo : ReqExceptionSafeLockAndFdReclamation;
      verify requirement rThree : ReqStrictSyntheticAddressIsolation;
      verify requirement rFour : ReqCrossProcessFlockAndCheckedShmRing;
      verify requirement rFive : ReqTrackedArenaClosMopAndContracts;
    }
  }
}
