// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract #40 for ADR-0132:
//   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
//   Checkpoints (`Runtime.emmu +durable-streaming-checkpoint`).

package KontinuumEmmuDurableStreamingCheckpointProtocols {
    private import ScalarValues::*;

    requirement def ReqDscFipsShaZeroOpenSsl {
        doc /* REQ-DSC-01: Pure-C11 FIPS 180-4 SHA-256 canonical sealing over
             * fixed 88-byte little-endian records with zero OpenSSL linkage
             * and constant-time 32-byte digest comparison (policy_bits == 0). */
    }

    requirement def ReqDscDualSlotFallbackSelfHeal {
        doc /* REQ-DSC-02: Dual-Slot A/B arbitration selects strictly newer
             * valid epoch, falls back to Slot B (.prev) on corrupted or
             * bit-flipped Slot A, and atomically self-heals Slot A on disk. */
    }

    requirement def ReqDscPoisonProofRotation {
        doc /* REQ-DSC-03: Rotation guard never promotes an unverified,
             * corrupted, or tampered primary into Slot B and rejects epoch,
             * cursor, tenant, geometry, or quarantine regression fail-closed 409. */
    }

    requirement def ReqDscCrossRestartZeroDuplicate {
        doc /* REQ-DSC-04: Crash/restart rehydration composes with ADR-0119
             * monotonic cursor partition so resumed SSE chunks emit exact
             * non-overlapping intervals [committed, committed + step) with
             * 409 rejection on replay or ahead cursors. */
    }

    requirement def ReqDscMonotonicQuarantineLatch {
        doc /* REQ-DSC-05: Causal Firewall quarantine latches monotonically
             * across process crashes and restarts, forcing exact audit, full
             * restore, and zero escape compaction even if live state resets. */
    }

    requirement def ReqDscFailClosedSecurityPriority {
        doc /* REQ-DSC-06: Zero or mismatched tenant fails closed 403, expired
             * TTL fails closed 410, geometry mismatch fails closed 409, and
             * both-slots-tampered fails closed 409 with zero partial mutation. */
    }

    calc def ValidStructural {
        in magicOk : Boolean;
        in schemaOk : Boolean;
        in tenantDomain : Integer;
        in epochGen : Integer;
        in totalTokens : Integer;
        in committedSeq : Integer;
        in chunkTokens : Integer;
        in ttlMs : Integer;
        in geomDigest : Integer;
        return : Boolean =
            magicOk and schemaOk and
            tenantDomain > 0 and epochGen > 0 and
            totalTokens > 0 and totalTokens <= 65536 and
            committedSeq >= 0 and committedSeq <= totalTokens and
            chunkTokens > 0 and chunkTokens <= 256 and
            ttlMs > 0 and geomDigest > 0;
    }

    calc def DualSlotAdmitsFallbackSelfHeal {
        in primaryValid : Boolean;
        in prevValid : Boolean;
        in epochPrimary : Integer;
        in epochPrev : Integer;
        return : Boolean =
            if (not primaryValid) and prevValid ? true
            else if primaryValid and prevValid and epochPrev > epochPrimary ? true
            else false;
    }

    calc def RotationPermitsPromote {
        in primaryValid : Boolean;
        in sameIdentity : Boolean;
        in oldEpoch : Integer;
        in newEpoch : Integer;
        in oldCommitted : Integer;
        in newCommitted : Integer;
        in oldQuarantined : Boolean;
        in newQuarantined : Boolean;
        return : Boolean =
            primaryValid and sameIdentity and
            newEpoch > oldEpoch and
            newCommitted >= oldCommitted and
            ((not oldQuarantined) or newQuarantined);
    }

    calc def EffectiveQuarantineAfterRestart {
        in latchedOnDisk : Boolean;
        in liveFirewallQuarantined : Boolean;
        return : Boolean = latchedOnDisk or liveFirewallQuarantined;
    }

    calc def CursorIntervalValid {
        in committedSeq : Integer;
        in clientCursor : Integer;
        in totalTokens : Integer;
        in chunkTokens : Integer;
        return : Boolean =
            committedSeq >= 0 and
            committedSeq <= totalTokens and
            clientCursor == committedSeq and
            chunkTokens > 0;
    }

    calc def Audit {
        return : Boolean =
            // W1: Valid canonical structure admitted
            ValidStructural(true, true, 1001, 1, 1024, 256, 256, 300000, 99123) and
            // W2: Zero tenant rejected structurally
            (not ValidStructural(true, true, 0, 1, 1024, 256, 256, 300000, 99123)) and
            // W3: Committed exceeding total rejected
            (not ValidStructural(true, true, 1001, 1, 1024, 1025, 256, 300000, 99123)) and
            // W4: Tampered primary falls back to valid Slot B and triggers self-heal
            DualSlotAdmitsFallbackSelfHeal(false, true, 3, 2) and
            // W5: Both valid with primary newer needs no fallback
            (not DualSlotAdmitsFallbackSelfHeal(true, true, 3, 2)) and
            // W6: Interrupted rotation (prev newer than primary) promotes prev and heals
            DualSlotAdmitsFallbackSelfHeal(true, true, 2, 3) and
            // W7: Verified primary with strictly newer epoch promotes to Slot B
            RotationPermitsPromote(true, true, 1, 2, 256, 512, false, false) and
            // W8: Corrupted/tampered primary NEVER rotates into Slot B
            (not RotationPermitsPromote(false, true, 1, 2, 256, 512, false, false)) and
            // W9: Epoch regression rejected
            (not RotationPermitsPromote(true, true, 2, 2, 512, 512, false, false)) and
            // W10: Clearing quarantine latch rejected
            (not RotationPermitsPromote(true, true, 1, 2, 256, 512, true, false)) and
            // W11: Disk quarantine latch survives restart even if live firewall cleared
            EffectiveQuarantineAfterRestart(true, false) and
            // W12: Cursor replay rejected while exact cursor admitted
            (CursorIntervalValid(512, 512, 1024, 256) and
             (not CursorIntervalValid(512, 256, 1024, 256)));
    }
}
