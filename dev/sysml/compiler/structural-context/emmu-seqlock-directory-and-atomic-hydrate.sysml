// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXIX (Wave-21 / Defects M38a-M38e):
// ARM64-Fenced Tombstone-Free EMMU Directory, Single-Pass Atomic Hydration,
// Exact-Once Probationary Graduation & Typed ShortCircuitEmmu Architecture.

package EmmuSeqlockDirectoryAndAtomicHydrateArchitecture {
  private import ScalarValues::*;

  // ============================================================================
  // Requirements (REQ-ESDH-1 .. REQ-ESDH-5)
  // ============================================================================

  requirement def ReqArmSeqlockFencing {
    doc /* REQ-ESDH-1 (M38a): Every slot and flat-directory seqlock writer MUST
         * issue an ARM64 release fence after publishing odd sequence parity and
         * before mutating payload words; every lock-free reader MUST issue an
         * ARM64 acquire fence after reading payload words and before reading s2,
         * guaranteeing zero weak-memory torn reads under Actor-Fanout GAMBOPT=p4. */
  }

  requirement def ReqTombstoneFreeBackwardShiftDir {
    doc /* REQ-ESDH-2 (M38b): Revoking or overwriting an EMMU slab slot MUST
         * atomically delete the bound EVA key from the flat still open-addressed
         * directory via Knuth Algorithm R backward-shift deletion under one
         * critical section, preserving probe chains with zero tombstones, zero
         * directory saturation under churn, and zero ghost L1->L2 fault bypasses. */
  }

  requirement def ReqSinglePassAtomicSlabHydrate {
    doc /* REQ-ESDH-3 (M38c): Cold-start and hot-reload slab hydration MUST
         * perform single-pass per-slot ARM64-fenced seqlock transitions and an
         * atomic directory rebuild under one directory seqlock hold, while
         * clearing stale warm-residuals and nvme-evicted entries and supporting
         * dual-generation A/B PackStore candidate fallback. */
  }

  requirement def ReqExactOnceProbationaryGraduation {
    doc /* REQ-ESDH-4 (M38d): Probationary upward compilation graduation (N >= 3)
         * MUST compute transitionedNow strictly inside the locked seqlock write
         * critical section so concurrent Actors observe exact-once graduation
         * counting and counterexample-fenced NVMe residual eviction. */
  }

  requirement def ReqTypedLockFreeStateAndActiveBytes {
    doc /* REQ-ESDH-5 (M38e): ShortCircuitEmmu MUST store hot runtime fields in a
         * final typed struct (zero hash-table probe on hot L0 translate), derive
         * active-bytes strictly from exact atomic dirCount * 128 (zero RMW
         * drift), and register ADR-0203 defmethod/tracked CLOS-MOP methods. */
  }

  // ============================================================================
  // Structural Architecture
  // ============================================================================

  part def ArmSeqlockSlabCellEngine {
    attribute cellWords : Integer = 16;
    attribute cellBytes : Integer = 128;
    attribute writerReleaseFence : Boolean = true;
    attribute readerAcquireFence : Boolean = true;
    attribute maxSeqlockRetries : Integer = 8;
  }

  part def TombstoneFreeFlatStillDirectory {
    attribute loadFactorBoundPct : Integer = 50;
    attribute reverseSlotKeyArray : Boolean = true;
    attribute knuthBackwardShiftDelete : Boolean = true;
    attribute atomicDirCountBox : Boolean = true;
  }

  part def AtomicSinglePassHydrator {
    attribute singlePassPerSlotSeqlock : Boolean = true;
    attribute dualGenAbCandidateFallback : Boolean = true;
    attribute clearsStaleWarmResiduals : Boolean = true;
  }

  part def ExactOnceGraduationGovernor {
    attribute probationThreshold : Integer = 3;
    attribute atomicTransitionFlag : Boolean = true;
    attribute counterexampleDemotionFenced : Boolean = true;
  }

  part def TypedShortCircuitEmmuRuntime {
    part slabEngine : ArmSeqlockSlabCellEngine;
    part flatDirectory : TombstoneFreeFlatStillDirectory;
    part hydrator : AtomicSinglePassHydrator;
    part graduationGovernor : ExactOnceGraduationGovernor;

    attribute zeroFfi : Boolean = true;
    attribute zeroAnyContracts : Boolean = true;
    attribute trackedClosMopRegistered : Boolean = true;
  }

  // ============================================================================
  // Verification Bindings
  // ============================================================================

  verification def VerifyEmmuSeqlockDirectoryAndHydrate {
    subject emmuRuntime : TypedShortCircuitEmmuRuntime;

    objective {
      verify requirement rOne : ReqArmSeqlockFencing;
      verify requirement rTwo : ReqTombstoneFreeBackwardShiftDir;
      verify requirement rThree : ReqSinglePassAtomicSlabHydrate;
      verify requirement rFour : ReqExactOnceProbationaryGraduation;
      verify requirement rFive : ReqTypedLockFreeStateAndActiveBytes;
    }
  }
}
