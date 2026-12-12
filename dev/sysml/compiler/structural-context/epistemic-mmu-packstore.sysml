// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for EMMU Tier-3 Unified Single-mmap
// Content-Addressed Pack-Store & Unified Session Coordinator (`REQ-EMMU-12..13`):
//   1. Single-mmap Content-Addressed Pack-Store (`REQ-EMMU-12`):
//      Eliminates per-restore open/fstat/mmap/munmap syscalls, deduplicates
//      identical head blobs strictly within a Weaver tenant (with exact byte
//      verification), enforces write-once immutability, and reclaims DRed
//      tombstones via crash-atomic generational compaction.
//   2. Unified EMMU Session Coordinator (`REQ-EMMU-13`):
//      Composes canonical 6-field frame admission, Anti-Trap quarantine,
//      Split-Merkle CST diff, Tier-1 Plane-A / NEON Ghost lookup, Tier-3
//      Pack-Store zero-syscall restore, and Super32 attention pruning with
//      strict fail-closed semantics.

package KontinuumEmmuPackStore {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-12'> unifiedMmapContentAddressedPackStore : 'KontinuumInvariant' {
        doc /* Tier-3 Epistemic Pack-Store MUST serve hot restores from a single
             * persistent 4 KiB-aligned mmap with zero per-restore syscalls
             * (`restoreSyscalls == 0`), MUST enforce write-once immutability on
             * live `(weaverDomainTag, h_spine)` keys, MUST scope head-blob
             * deduplication strictly within a single Weaver tenant with exact
             * byte verification (zero cross-tenant dedup, zero hash collision
             * corruption), MUST fail closed on DRed-retracted entries and CRC
             * mismatches, and MUST drop all DRed tombstones while preserving
             * all live entries across crash-atomic generational compaction. */
    }

    requirement <'REQ-EMMU-13'> unifiedEmmuSessionCoordinator : 'KontinuumInvariant' {
        doc /* The unified EMMU Session Coordinator MUST compose inbound 6-field
             * frame validation, Anti-Trap quarantine checks, Split-Merkle CST
             * prefix reuse, universal POO policy dispatch, Tier-1 Plane-A /
             * NEON Ghost lookup, Tier-3 Pack-Store restore, and Super32 exact
             * attention pruning under strict fail-closed admission: any invalid
             * frame, quarantined arena, cross-tenant mismatch, or DRed-retracted
             * target MUST reject execution without mutating Plane-A or Pack-Store. */
    }

    part def PackRestoreDecision {
        attribute entryLive : Boolean;
        attribute entryRetracted : Boolean;
        attribute entryDomain : Integer;
        attribute reqDomain : Integer;
        attribute spineMatched : Boolean;
        attribute crcValid : Boolean;
        attribute conv1dSeamValid : Boolean;
        attribute restoreSyscalls : Integer;
        attribute admitted : Boolean;
    }

    part def PackDedupDecision {
        attribute blobDomain : Integer;
        attribute reqDomain : Integer;
        attribute tierMatched : Boolean;
        attribute hashMatched : Boolean;
        attribute bytesExactMatch : Boolean;
        attribute reuseAdmitted : Boolean;
    }

    part def PackCompactDecision {
        attribute oldGen : Integer;
        attribute newGen : Integer;
        attribute liveBefore : Integer;
        attribute liveAfter : Integer;
        attribute retractedAfter : Integer;
        attribute atomicRename : Boolean;
        attribute valid : Boolean;
    }

    part def CoordinatorStepDecision {
        attribute frameValid : Boolean;
        attribute quarantined : Boolean;
        attribute tenantMatched : Boolean;
        attribute targetRetracted : Boolean;
        attribute stepAdmitted : Boolean;
    }

    calc def PackRestoreAdmitted {
        in d : PackRestoreDecision;
        return ok : Boolean =
            (d.restoreSyscalls == 0) and
            ((not d.admitted) or
             (d.entryLive and (not d.entryRetracted) and
              (d.reqDomain > 0) and (d.entryDomain == d.reqDomain) and
              d.spineMatched and d.crcValid and d.conv1dSeamValid));
    }

    calc def PackDedupAdmitted {
        in d : PackDedupDecision;
        return ok : Boolean =
            (not d.reuseAdmitted) or
            ((d.reqDomain > 0) and (d.blobDomain == d.reqDomain) and
             d.tierMatched and d.hashMatched and d.bytesExactMatch);
    }

    calc def PackCompactAdmitted {
        in c : PackCompactDecision;
        return ok : Boolean =
            (not c.valid) or
            ((c.newGen == c.oldGen + 1) and
             (c.liveAfter == c.liveBefore) and
             (c.retractedAfter == 0) and
             c.atomicRename);
    }

    calc def CoordinatorStepAdmitted {
        in s : CoordinatorStepDecision;
        return ok : Boolean =
            (not s.stepAdmitted) or
            (s.frameValid and (not s.quarantined) and s.tenantMatched and (not s.targetRetracted));
    }

    // --- Admitted positive witnesses (4) ---

    part admittedZeroSyscallRestore : PackRestoreDecision {
        attribute :>> entryLive = true;
        attribute :>> entryRetracted = false;
        attribute :>> entryDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> spineMatched = true;
        attribute :>> crcValid = true;
        attribute :>> conv1dSeamValid = true;
        attribute :>> restoreSyscalls = 0;
        attribute :>> admitted = true;
    }

    part admittedSameTenantExactDedup : PackDedupDecision {
        attribute :>> blobDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> tierMatched = true;
        attribute :>> hashMatched = true;
        attribute :>> bytesExactMatch = true;
        attribute :>> reuseAdmitted = true;
    }

    part admittedAtomicGenerationCompact : PackCompactDecision {
        attribute :>> oldGen = 4;
        attribute :>> newGen = 5;
        attribute :>> liveBefore = 18;
        attribute :>> liveAfter = 18;
        attribute :>> retractedAfter = 0;
        attribute :>> atomicRename = true;
        attribute :>> valid = true;
    }

    part admittedCoordinatorStep : CoordinatorStepDecision {
        attribute :>> frameValid = true;
        attribute :>> quarantined = false;
        attribute :>> tenantMatched = true;
        attribute :>> targetRetracted = false;
        attribute :>> stepAdmitted = true;
    }

    // --- Rejected adversarial negative mutants (6) ---

    part rejectedRestoreRetracted : PackRestoreDecision {
        attribute :>> entryLive = true;
        attribute :>> entryRetracted = true; // MUTANT_PACK_RESTORE_RETRACTED
        attribute :>> entryDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> spineMatched = true;
        attribute :>> crcValid = true;
        attribute :>> conv1dSeamValid = true;
        attribute :>> restoreSyscalls = 0;
        attribute :>> admitted = true;
    }

    part rejectedRestoreCrossTenant : PackRestoreDecision {
        attribute :>> entryLive = true;
        attribute :>> entryRetracted = false;
        attribute :>> entryDomain = 77;
        attribute :>> reqDomain = 88; // MUTANT_PACK_CROSS_TENANT_RESTORE
        attribute :>> spineMatched = true;
        attribute :>> crcValid = true;
        attribute :>> conv1dSeamValid = true;
        attribute :>> restoreSyscalls = 0;
        attribute :>> admitted = true;
    }

    part rejectedCrossTenantDedup : PackDedupDecision {
        attribute :>> blobDomain = 77;
        attribute :>> reqDomain = 88; // MUTANT_PACK_CROSS_TENANT_DEDUP
        attribute :>> tierMatched = true;
        attribute :>> hashMatched = true;
        attribute :>> bytesExactMatch = true;
        attribute :>> reuseAdmitted = true;
    }

    part rejectedHashCollisionDedup : PackDedupDecision {
        attribute :>> blobDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> tierMatched = true;
        attribute :>> hashMatched = true;
        attribute :>> bytesExactMatch = false; // MUTANT_PACK_SKIP_EXACT_BYTES
        attribute :>> reuseAdmitted = true;
    }

    part rejectedCompactRetainsTombstones : PackCompactDecision {
        attribute :>> oldGen = 4;
        attribute :>> newGen = 5;
        attribute :>> liveBefore = 18;
        attribute :>> liveAfter = 18;
        attribute :>> retractedAfter = 3; // MUTANT_PACK_COMPACT_LEAKS_TOMBSTONE
        attribute :>> atomicRename = true;
        attribute :>> valid = true;
    }

    part rejectedQuarantinedCoordinator : CoordinatorStepDecision {
        attribute :>> frameValid = true;
        attribute :>> quarantined = true; // MUTANT_COORD_BYPASS_QUARANTINE
        attribute :>> tenantMatched = true;
        attribute :>> targetRetracted = false;
        attribute :>> stepAdmitted = true;
    }

    calc def Audit {
        return ok : Boolean =
            PackRestoreAdmitted(admittedZeroSyscallRestore) and
            PackDedupAdmitted(admittedSameTenantExactDedup) and
            PackCompactAdmitted(admittedAtomicGenerationCompact) and
            CoordinatorStepAdmitted(admittedCoordinatorStep) and
            (not PackRestoreAdmitted(rejectedRestoreRetracted)) and
            (not PackRestoreAdmitted(rejectedRestoreCrossTenant)) and
            (not PackDedupAdmitted(rejectedCrossTenantDedup)) and
            (not PackDedupAdmitted(rejectedHashCollisionDedup)) and
            (not PackCompactAdmitted(rejectedCompactRetainsTombstones)) and
            (not CoordinatorStepAdmitted(rejectedQuarantinedCoordinator));
    }
}
