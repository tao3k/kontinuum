// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXVIII (Wave-20) Structural Contract (SysML v2):
// Seqlock-Consistent A/B Decision PackStore, Dual-Generation Sidecar Fallback,
// Monotonic Bit-Epoch Atomic Hydration, and Per-Directory Serialized Commits
// (Defects M37a-M37e, REQ-SCAP-1..5).

package KontinuumSeqlockConsistentAbPackstore {
  private import ScalarValues::*;

  part def SeqlockDecisionSnapshotEngine {
    attribute zeroTornSnapshots : Boolean;
    attribute policyMatchedSeal : Boolean;
    attribute boundedProbBp : Boolean;
  }

  part def DualGenerationAbPackstore {
    attribute sidecarFallbackEnabled : Boolean;
    attribute perDirCommitSerialized : Boolean;
    attribute atomicNonceTempFiles : Boolean;
    attribute stdOpsLeCodecConverged : Boolean;
  }

  part def AtomicBitEpochHydrator {
    attribute preservesBitEpochsMonotonic : Boolean;
    attribute preservesDirtyMaskAtomic : Boolean;
    attribute bridgePropagatesMutations : Boolean;
    attribute trackedClosMopEnabled : Boolean;
    attribute zeroFfi : Boolean;
  }

  requirement def <'REQ-SCAP-1'> SeqlockConsistentSnapshotReq {
    doc /* Every persisted decision slot MUST be read under an even unchanged
           per-slot SRFI-230 seqlock with post-read epoch/policy/dirty fence. */
  }

  requirement def <'REQ-SCAP-2'> DualGenAbSidecarFallbackReq {
    doc /* Cold-start hydration MUST enumerate verified A/B superblocks descending
           and fall back to the intact alternate generation on sidecar bit-rot. */
  }

  requirement def <'REQ-SCAP-3'> MonotonicBitEpochAtomicHydrateReq {
    doc /* Hydration MUST execute under write-lock preserving dirty-mask and
           52-bit causal epochs monotonically, blocking pre-mutation zombies. */
  }

  requirement def <'REQ-SCAP-4'> SerializedPairedGenerationCommitReq {
    doc /* Concurrent same-process commits to the same store-dir MUST serialize
           one monotonic paired generation across sidecar and slab pack using
           PID+nonce temp files and Std.Ops little-endian codecs. */
  }

  requirement def <'REQ-SCAP-5'> TrackedClosMopAndBoundaryReq {
    doc /* EpistemicDecisionPackStore. MUST expose ADR-0203 defmethod/tracked
           admissibility/capabilities/specialization with Zero-Any sealed contracts,
           Zero-FFI, and all files strictly under 800 lines. */
  }

  part seqlockAbPackstoreSystem {
    part snapshotEngine : SeqlockDecisionSnapshotEngine {
      attribute :>> zeroTornSnapshots = true;
      attribute :>> policyMatchedSeal = true;
      attribute :>> boundedProbBp = true;
    }
    part packstore : DualGenerationAbPackstore {
      attribute :>> sidecarFallbackEnabled = true;
      attribute :>> perDirCommitSerialized = true;
      attribute :>> atomicNonceTempFiles = true;
      attribute :>> stdOpsLeCodecConverged = true;
    }
    part hydrator : AtomicBitEpochHydrator {
      attribute :>> preservesBitEpochsMonotonic = true;
      attribute :>> preservesDirtyMaskAtomic = true;
      attribute :>> bridgePropagatesMutations = true;
      attribute :>> trackedClosMopEnabled = true;
      attribute :>> zeroFfi = true;
    }
  }
}
