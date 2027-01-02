// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable SysML v2 Architecture Model for EMMU Tier-3 Zero-Copy Epistemic
// Cartridge & ARM64 NEON Stratified GDN Codec (`REQ-EMMU-8..9`):
//   1. Crash-Atomic Tenant-Bound Zero-Copy Epistemic Cartridge (`REQ-EMMU-8`):
//      Persists head-stratified CoW GDN checkpoints + causal conv1d (k=4)
//      3-token boundary seams as 4 KiB-aligned sealed cartridges supporting
//      zero-copy mmap restore with fail-closed CRC32C + Weaver tenant +
//      parent-hash verification.
//   2. ARM64 NEON Stratified Head Codec Equivalence & Error Bounds (`REQ-EMMU-9`):
//      Vectorized FP16/Q8/Q4 pack/unpack MUST preserve slow memory heads at
//      lossless 16-bit precision, match scalar reference within strict error
//      envelope, and never write out-of-bounds or mutate immutable parent buffers.

package KontinuumEmmuCartridge {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-EMMU-8'> crashAtomicTenantBoundCartridge : 'KontinuumInvariant' {
        doc /* A Tier-3 Epistemic Cartridge MUST be sealed with crash-atomic rename,
             * valid magic/version, exact payload CRC32C, non-zero Weaver tenant
             * match (`cartridgeDomain == reqDomain > 0`), exact H_spine identity
             * match, causal conv1d (k=4) seam preservation (`conv1dSeamValid`),
             * and immutable parent hash binding whenever CoW parent heads exist
             * (`cowHeadCount == 0 or parentHashMatched`). Any mismatch MUST fail
             * closed with zero bytes written to the target runtime slot. */
    }

    requirement <'REQ-EMMU-9'> neonStratifiedCodecEquivalence : 'KontinuumInvariant' {
        doc /* ARM64 NEON FP16/Q8/Q4 stratified head codecs MUST preserve lossless
             * 16-bit precision on slow heads (`slowHeadsFp16 == true`), enforce
             * strict output capacity bounds (`outCap >= requiredBytes`), never
             * mutate parent CoW buffers (`parentReadOnly == true`), and satisfy
             * bit-exact/bounded equivalence vs scalar (`maxDiffUlp <= allowedUlp`). */
    }

    part def CartridgeRestoreContract {
        attribute magicValid : Boolean;
        attribute crcValid : Boolean;
        attribute cartridgeDomain : Integer;
        attribute reqDomain : Integer;
        attribute spineMatched : Boolean;
        attribute conv1dSeamValid : Boolean;
        attribute cowHeadCount : Integer;
        attribute parentHashMatched : Boolean;
        attribute restoreAdmitted : Boolean;
    }

    part def NeonCodecContract {
        attribute slowHeadsFp16 : Boolean;
        attribute outCapBytes : Integer;
        attribute requiredBytes : Integer;
        attribute parentReadOnly : Boolean;
        attribute maxDiffMilli : Integer;
        attribute allowedDiffMilli : Integer;
        attribute codecAdmitted : Boolean;
    }

    calc def CartridgeRestoreAdmitted {
        in c : CartridgeRestoreContract;
        return ok : Boolean =
            (not c.restoreAdmitted) or
            (c.magicValid and c.crcValid and
             (c.reqDomain > 0) and (c.cartridgeDomain == c.reqDomain) and
             c.spineMatched and c.conv1dSeamValid and
             ((c.cowHeadCount == 0) or c.parentHashMatched));
    }

    calc def NeonCodecAdmitted {
        in n : NeonCodecContract;
        return ok : Boolean =
            (not n.codecAdmitted) or
            (n.slowHeadsFp16 and
             (n.outCapBytes >= n.requiredBytes) and (n.requiredBytes >= 0) and
             n.parentReadOnly and
             (n.maxDiffMilli >= 0) and (n.maxDiffMilli <= n.allowedDiffMilli));
    }

    // --- Admitted positive witnesses (3) ---

    part admittedSealedCartridgeWithCowParent : CartridgeRestoreContract {
        attribute :>> magicValid = true;
        attribute :>> crcValid = true;
        attribute :>> cartridgeDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> spineMatched = true;
        attribute :>> conv1dSeamValid = true;
        attribute :>> cowHeadCount = 394;
        attribute :>> parentHashMatched = true;
        attribute :>> restoreAdmitted = true;
    }

    part admittedStandaloneCartridgeNoCow : CartridgeRestoreContract {
        attribute :>> magicValid = true;
        attribute :>> crcValid = true;
        attribute :>> cartridgeDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> spineMatched = true;
        attribute :>> conv1dSeamValid = true;
        attribute :>> cowHeadCount = 0;
        attribute :>> parentHashMatched = false;
        attribute :>> restoreAdmitted = true;
    }

    part admittedNeonStratifiedCodec : NeonCodecContract {
        attribute :>> slowHeadsFp16 = true;
        attribute :>> outCapBytes = 32768;
        attribute :>> requiredBytes = 17408;
        attribute :>> parentReadOnly = true;
        attribute :>> maxDiffMilli = 0;
        attribute :>> allowedDiffMilli = 1;
        attribute :>> codecAdmitted = true;
    }

    // --- Rejected adversarial negative mutants (6) ---

    part rejectedCorruptCrcCartridge : CartridgeRestoreContract {
        attribute :>> magicValid = true;
        attribute :>> crcValid = false; // MUTANT_CART_SKIP_CRC
        attribute :>> cartridgeDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> spineMatched = true;
        attribute :>> conv1dSeamValid = true;
        attribute :>> cowHeadCount = 0;
        attribute :>> parentHashMatched = true;
        attribute :>> restoreAdmitted = true;
    }

    part rejectedCrossTenantCartridge : CartridgeRestoreContract {
        attribute :>> magicValid = true;
        attribute :>> crcValid = true;
        attribute :>> cartridgeDomain = 77;
        attribute :>> reqDomain = 99; // MUTANT_CART_CROSS_TENANT
        attribute :>> spineMatched = true;
        attribute :>> conv1dSeamValid = true;
        attribute :>> cowHeadCount = 0;
        attribute :>> parentHashMatched = true;
        attribute :>> restoreAdmitted = true;
    }

    part rejectedMissingConv1dSeam : CartridgeRestoreContract {
        attribute :>> magicValid = true;
        attribute :>> crcValid = true;
        attribute :>> cartridgeDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> spineMatched = true;
        attribute :>> conv1dSeamValid = false; // MUTANT_CART_DROP_CONV1D_SEAM
        attribute :>> cowHeadCount = 0;
        attribute :>> parentHashMatched = true;
        attribute :>> restoreAdmitted = true;
    }

    part rejectedCowParentHashMismatch : CartridgeRestoreContract {
        attribute :>> magicValid = true;
        attribute :>> crcValid = true;
        attribute :>> cartridgeDomain = 77;
        attribute :>> reqDomain = 77;
        attribute :>> spineMatched = true;
        attribute :>> conv1dSeamValid = true;
        attribute :>> cowHeadCount = 128;
        attribute :>> parentHashMatched = false; // MUTANT_CART_COW_PARENT_MISMATCH
        attribute :>> restoreAdmitted = true;
    }

    part rejectedNeonBufferOverflow : NeonCodecContract {
        attribute :>> slowHeadsFp16 = true;
        attribute :>> outCapBytes = 8192;
        attribute :>> requiredBytes = 17408; // MUTANT_NEON_SKIP_CAP_CHECK
        attribute :>> parentReadOnly = true;
        attribute :>> maxDiffMilli = 0;
        attribute :>> allowedDiffMilli = 1;
        attribute :>> codecAdmitted = true;
    }

    part rejectedNeonMutableParent : NeonCodecContract {
        attribute :>> slowHeadsFp16 = true;
        attribute :>> outCapBytes = 32768;
        attribute :>> requiredBytes = 32768;
        attribute :>> parentReadOnly = false; // MUTANT_NEON_MUTATE_PARENT
        attribute :>> maxDiffMilli = 0;
        attribute :>> allowedDiffMilli = 1;
        attribute :>> codecAdmitted = true;
    }

    calc def Audit {
        return ok : Boolean =
            CartridgeRestoreAdmitted(admittedSealedCartridgeWithCowParent) and
            CartridgeRestoreAdmitted(admittedStandaloneCartridgeNoCow) and
            NeonCodecAdmitted(admittedNeonStratifiedCodec) and
            not CartridgeRestoreAdmitted(rejectedCorruptCrcCartridge) and
            not CartridgeRestoreAdmitted(rejectedCrossTenantCartridge) and
            not CartridgeRestoreAdmitted(rejectedMissingConv1dSeam) and
            not CartridgeRestoreAdmitted(rejectedCowParentHashMismatch) and
            not NeonCodecAdmitted(rejectedNeonBufferOverflow) and
            not NeonCodecAdmitted(rejectedNeonMutableParent);
    }
}
