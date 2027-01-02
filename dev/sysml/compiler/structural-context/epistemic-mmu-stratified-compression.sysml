// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Executable SysML v2 Architecture Model for EMMU Stratified CoW GDN & NEON Ghost Scan:
//   1. Head-Stratified CoW GDN State Compression (`REQ-EMMU-6`):
//      Exploits the empirically measured per-head spectral contraction spectrum
//      (Ternary-Bonsai-2.5-27B 2,304 heads: 59-66% fast self-healing rho<=0.05,
//      18-26% slow memory heads rho>=0.50) to compress Scope-Header GDN state
//      checkpoints by 3x-6.5x inside the 5 GB floor WITHOUT ever quantizing
//      slow memory heads below FP16 or eliding slow heads or mutating shared
//      CoW parent pages.
//   2. Tenant-Isolated ARM64 NEON 128-bit Ghost-Resonance Scanner (`REQ-EMMU-7`):
//      Scans Plane A `ghost_sig[16]` directly (0 Plane B cache-line touches)
//      enforcing Weaver domain isolation + Seqlock/DRed 2-bit filter validity.
//
// Strictly `< 260L`. Composes with `KontinuumEpistemicMmu` (`REQ-EMMU-1..5`)
// and `KontinuumEmmuAntiTrapFirewalls` (`REQ-TRAP-1..5`).
package KontinuumEmmuStratifiedCompression {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-6'> headStratifiedCowGdnCompression : 'KontinuumInvariant' {
        doc /* Head-stratified GDN state checkpoint compression MUST classify
             * each head by online spectral contraction `rhoMilli` and parent
             * Frobenius delta: slow memory heads (`rhoMilli >= slowTauMilli`)
             * MUST NEVER be elided (`elided == false`) and MUST retain >= 16-bit
             * precision (`bitsPerElem >= 16`); CoW parent reuse MUST require
             * an immutable parent snapshot (`parentImmutable == true`,
             * `deltaMilli <= cowDeltaTauMilli`); and fast-head elision MUST
             * require `rhoMilli <= fastElideTauMilli` (`<= 10` milli-rho) AND
             * `chunkLen >= 256`. */
    }

    requirement <'REQ-EMMU-7'> tenantIsolatedNeonGhostResonanceScan : 'KontinuumInvariant' {
        doc /* Vectorized 128-bit ghost-resonance scanning over Plane A MUST
             * touch zero Plane B bytes (`planeBTouches == 0`), enforce strict
             * Weaver domain matching (`domainMatched == true`), skip any slot
             * whose Seqlock/DRed 2-bit filter is odd or invalidated
             * (`seqFilterClean == true`), and trigger Tier-3 recall ONLY when
             * Hamming distance `hammingDist <= maxHammingDist` (`<= 32` / 128 bits). */
    }

    part def GdnHeadCodecContract {
        attribute rhoMilli : Integer;
        attribute slowTauMilli : Integer;
        attribute fastElideTauMilli : Integer;
        attribute chunkLen : Integer;
        attribute cowParentReuse : Boolean;
        attribute parentImmutable : Boolean;
        attribute deltaMilli : Integer;
        attribute cowDeltaTauMilli : Integer;
        attribute elided : Boolean;
        attribute bitsPerElem : Integer;
    }

    part def GhostScanHitContract {
        attribute planeBTouches : Integer;
        attribute domainMatched : Boolean;
        attribute seqFilterClean : Boolean;
        attribute hammingDist : Integer;
        attribute maxHammingDist : Integer;
        attribute recallTriggered : Boolean;
    }

    calc def GdnHeadCodecAdmitted {
        in h : GdnHeadCodecContract;
        return ok : Boolean =
            (h.rhoMilli >= 0) and (h.rhoMilli <= 1000) and
            (h.slowTauMilli >= 50) and (h.fastElideTauMilli <= 10) and
            ((not h.cowParentReuse) or
             (h.parentImmutable and (h.deltaMilli >= 0) and (h.deltaMilli <= h.cowDeltaTauMilli))) and
            ((not h.elided) or
             ((h.rhoMilli <= h.fastElideTauMilli) and (h.chunkLen >= 256))) and
            ((h.rhoMilli < h.slowTauMilli) or
             ((not h.elided) and (h.cowParentReuse or (h.bitsPerElem >= 16))));
    }

    calc def GhostScanHitAdmitted {
        in g : GhostScanHitContract;
        return ok : Boolean =
            (g.planeBTouches == 0) and
            (g.maxHammingDist >= 0) and (g.maxHammingDist <= 32) and
            ((not g.recallTriggered) or
             (g.domainMatched and g.seqFilterClean and
              (g.hammingDist >= 0) and (g.hammingDist <= g.maxHammingDist)));
    }

    // --- Admitted positive witnesses (3) ---

    part admittedSlowHeadFullFp16 : GdnHeadCodecContract {
        attribute :>> rhoMilli = 820;
        attribute :>> slowTauMilli = 50;
        attribute :>> fastElideTauMilli = 10;
        attribute :>> chunkLen = 256;
        attribute :>> cowParentReuse = false;
        attribute :>> parentImmutable = true;
        attribute :>> deltaMilli = 120;
        attribute :>> cowDeltaTauMilli = 5;
        attribute :>> elided = false;
        attribute :>> bitsPerElem = 16;
    }

    part admittedFastHeadSelfHealingElided : GdnHeadCodecContract {
        attribute :>> rhoMilli = 2;
        attribute :>> slowTauMilli = 50;
        attribute :>> fastElideTauMilli = 10;
        attribute :>> chunkLen = 256;
        attribute :>> cowParentReuse = false;
        attribute :>> parentImmutable = true;
        attribute :>> deltaMilli = 50;
        attribute :>> cowDeltaTauMilli = 5;
        attribute :>> elided = true;
        attribute :>> bitsPerElem = 0;
    }

    part admittedNeonGhostRecallCleanTenant : GhostScanHitContract {
        attribute :>> planeBTouches = 0;
        attribute :>> domainMatched = true;
        attribute :>> seqFilterClean = true;
        attribute :>> hammingDist = 14;
        attribute :>> maxHammingDist = 32;
        attribute :>> recallTriggered = true;
    }

    // --- Rejected adversarial negative mutants (6) ---

    part rejectedQuantizeSlowHeadToQ4 : GdnHeadCodecContract {
        attribute :>> rhoMilli = 820;
        attribute :>> slowTauMilli = 50;
        attribute :>> fastElideTauMilli = 10;
        attribute :>> chunkLen = 256;
        attribute :>> cowParentReuse = false;
        attribute :>> parentImmutable = true;
        attribute :>> deltaMilli = 120;
        attribute :>> cowDeltaTauMilli = 5;
        attribute :>> elided = false;
        attribute :>> bitsPerElem = 4; // MUTANT_STRAT_SLOW_HEAD_Q4
    }

    part rejectedElideSlowHead : GdnHeadCodecContract {
        attribute :>> rhoMilli = 620;
        attribute :>> slowTauMilli = 50;
        attribute :>> fastElideTauMilli = 10;
        attribute :>> chunkLen = 512;
        attribute :>> cowParentReuse = false;
        attribute :>> parentImmutable = true;
        attribute :>> deltaMilli = 200;
        attribute :>> cowDeltaTauMilli = 5;
        attribute :>> elided = true; // MUTANT_STRAT_ELIDE_SLOW_HEAD
        attribute :>> bitsPerElem = 0;
    }

    part rejectedCowMutableParent : GdnHeadCodecContract {
        attribute :>> rhoMilli = 700;
        attribute :>> slowTauMilli = 50;
        attribute :>> fastElideTauMilli = 10;
        attribute :>> chunkLen = 256;
        attribute :>> cowParentReuse = true;
        attribute :>> parentImmutable = false; // MUTANT_STRAT_COW_MUTABLE_PARENT
        attribute :>> deltaMilli = 1;
        attribute :>> cowDeltaTauMilli = 5;
        attribute :>> elided = false;
        attribute :>> bitsPerElem = 16;
    }

    part rejectedElideShortChunk : GdnHeadCodecContract {
        attribute :>> rhoMilli = 5;
        attribute :>> slowTauMilli = 50;
        attribute :>> fastElideTauMilli = 10;
        attribute :>> chunkLen = 64; // MUTANT_STRAT_ELIDE_SHORT_CHUNK
        attribute :>> cowParentReuse = false;
        attribute :>> parentImmutable = true;
        attribute :>> deltaMilli = 40;
        attribute :>> cowDeltaTauMilli = 5;
        attribute :>> elided = true;
        attribute :>> bitsPerElem = 0;
    }

    part rejectedGhostScanCrossTenant : GhostScanHitContract {
        attribute :>> planeBTouches = 0;
        attribute :>> domainMatched = false; // MUTANT_STRAT_GHOST_CROSS_TENANT
        attribute :>> seqFilterClean = true;
        attribute :>> hammingDist = 8;
        attribute :>> maxHammingDist = 32;
        attribute :>> recallTriggered = true;
    }

    part rejectedGhostScanDirtyDred : GhostScanHitContract {
        attribute :>> planeBTouches = 0;
        attribute :>> domainMatched = true;
        attribute :>> seqFilterClean = false; // MUTANT_STRAT_GHOST_DIRTY_DRED
        attribute :>> hammingDist = 8;
        attribute :>> maxHammingDist = 32;
        attribute :>> recallTriggered = true;
    }

    calc def Audit {
        return ok : Boolean =
            GdnHeadCodecAdmitted(admittedSlowHeadFullFp16) and
            GdnHeadCodecAdmitted(admittedFastHeadSelfHealingElided) and
            GhostScanHitAdmitted(admittedNeonGhostRecallCleanTenant) and
            not GdnHeadCodecAdmitted(rejectedQuantizeSlowHeadToQ4) and
            not GdnHeadCodecAdmitted(rejectedElideSlowHead) and
            not GdnHeadCodecAdmitted(rejectedCowMutableParent) and
            not GdnHeadCodecAdmitted(rejectedElideShortChunk) and
            not GhostScanHitAdmitted(rejectedGhostScanCrossTenant) and
            not GhostScanHitAdmitted(rejectedGhostScanDirtyDred);
    }
}
