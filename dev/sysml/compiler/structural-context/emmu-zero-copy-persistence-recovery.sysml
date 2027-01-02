// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Executable Architecture Contract:
//   Boundary B — Pure-Gambit `still` u64vector Slab Zero-Copy Persistence,
//   Alternating A/B Superblock Crash Recovery, 4-Tuple Epistemic Provenance
//   Sealing, and 60-bit Fixnum / 128B Alignment Hydration Gate.

package KontinuumEmmuZeroCopyPersistenceRecovery {
    private import ScalarValues::*;

    part def DualSuperblockPackstore {
        attribute yuanxuNamespace : String = "Std.algorithms";
        attribute featureMount : String = "+content-packstore";
        attribute superblockSlotCount : Integer = 2;
        attribute inPlaceManifestOverwriteForbidden : Boolean = true;
        attribute writeSyncRenameBarrierRequired : Boolean = true;
        attribute monotonicDiskGenFromMaxSlot : Boolean = true;
    }

    part def EpistemicProvenanceSealer {
        attribute yuanxuNamespace : String = "Runtime.evidence";
        attribute provenanceTupleArity : Integer = 4;
        attribute modelDigestChecked : Boolean = true;
        attribute grammarDigestChecked : Boolean = true;
        attribute runtimeAbiDigestChecked : Boolean = true;
        attribute policyEpochChecked : Boolean = true;
        attribute staleSealRejectedClosed : Boolean = true;
    }

    part def PureGambitSlabHydrator {
        attribute yuanxuNamespace : String = "Runtime.emmu";
        attribute featureMount : String = "+durable-streaming-checkpoint";
        attribute rawPointerSerializationForbidden : Boolean = true;
        attribute canonicalRuleIrPersisted : Boolean = true;
        attribute payloadAlignBytes : Integer = 128;
        attribute gambitUnboxedFixnumBits : Integer = 60;
        attribute highFourBitsZeroEnforced : Boolean = true;
        attribute partialCorruptHydrationForbidden : Boolean = true;
    }

    part def CrashRecoveryAdmissionGate {
        attribute yuanxuNamespace : String = "Server.delimited-control";
        attribute featureMount : String = "+crash-recovery";
        attribute hydrationBeforeAcceptBarrier : Boolean = true;
        attribute bitRotFallsBackToPrevSlotOrEmpty : Boolean = true;
        attribute rollbackReplayPrevented : Boolean = true;
    }

    part def EmmuPersistenceRecoverySystem {
        part packstore : DualSuperblockPackstore;
        part sealer : EpistemicProvenanceSealer;
        part hydrator : PureGambitSlabHydrator;
        part recoveryGate : CrashRecoveryAdmissionGate;
    }

    requirement <'REQ-EZPR-1'> DualSuperblockCrashConsistencyRequirement {
        doc /* Std.algorithms +content-packstore MUST persist Runtime.emmu generations
             * via immutable slab files + fsync + alternating A/B superblock atomic rename,
             * strictly forbidding in-place manifest overwrite so SIGKILL at any micro-stage
             * preserves at least one intact durable generation. */
    }

    requirement <'REQ-EZPR-2'> CanonicalMorphismPersistenceRequirement {
        doc /* Runtime.emmu +durable-streaming-checkpoint MUST NEVER serialize raw Gambit
             * closure pointers (unsafe under ASLR and binary rebuilds); disk packs MUST
             * store address-independent canonical rule IDs and guard IR digests re-bound
             * upon verified hydration. */
    }

    requirement <'REQ-EZPR-3'> FourTupleEpistemicProvenanceSealRequirement {
        doc /* Runtime.evidence MUST seal every persisted slab with the 4-tuple
             * (modelDigest, grammarDigest, runtimeAbiDigest, policyEpoch); any mismatch
             * on cold start MUST fail closed to clean empty gen 0 (zero semantic time-travel). */
    }

    requirement <'REQ-EZPR-4'> BitRotAndFixnumAlignmentHydrationGateRequirement {
        doc /* Cold-start hydration MUST verify full checksum, 128-byte payload alignment
             * (`payloadOffset % 128 == 0`), and Gambit 60-bit unboxed lane bounds
             * (`word < 2^60`, high 4 bits == 0) BEFORE setting `slabReady = true`; any
             * failure MUST reject the entire generation and fall back to prevGen or gen 0. */
    }

    requirement <'REQ-EZPR-5'> MonotonicDiskEpochCollisionPreventionRequirement {
        doc /* Next persisted generation IDs MUST advance from `max(slotA.gen, slotB.gen) + 1`
             * rather than `activeGen + 1`, guaranteeing globally fresh pack IDs after
             * Git branch switches or bit-rot fallbacks and eliminating rollback replay. */
    }

    calc def AuditEmmuPersistenceRecovery {
        in superblockSlots : Integer;
        in provenanceArity : Integer;
        in alignBytes : Integer;
        in fixnumBits : Integer;
        in inPlaceForbidden : Boolean;
        in rawPtrForbidden : Boolean;
        in high4ZeroEnforced : Boolean;
        in hydrationBarrier : Boolean;
        in monotonicDiskGen : Boolean;
        return ok : Boolean =
            (superblockSlots == 2) and
            (provenanceArity == 4) and
            (alignBytes == 128) and
            (fixnumBits == 60) and
            inPlaceForbidden and
            rawPtrForbidden and
            high4ZeroEnforced and
            hydrationBarrier and
            monotonicDiskGen;
    }

    calc def Audit {
        return ok : Boolean = AuditEmmuPersistenceRecovery(
            2,
            4,
            128,
            60,
            true,
            true,
            true,
            true,
            true
        );
    }
}
