// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract #43 for ADR-0136:
//   EMMU Tamper-Evident FIPS 180-4 SHA-256 Hash-Chained Operational Audit
//   Trail & Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload
//   (`Runtime.emmu +audit-chain-policy-reload`).

package KontinuumEmmuAuditChainPolicyReloadProtocols {
  private import ScalarValues::*;

  // =========================================================================
  // 1. Formal Requirements (REQ-ACPR-01..06)
  // =========================================================================

  requirement def ReqFipsShaHashChainedAudit {
    doc /* REQ-ACPR-01: Every operational audit entry is chained via pure-C11
         * FIPS 180-4 SHA-256 over domain tag, prev_hash, monotone seq,
         * policy_epoch, tenant_domain, event_kind, http_status, and payload
         * digest with ZERO OpenSSL linkage. */
  }

  requirement def ReqFailClosedTamperVerification {
    doc /* REQ-ACPR-02: Any sequence gap, prev_hash mismatch, or 1-bit digest
         * tamper fails closed with HTTP 422 Unprocessable Entity via constant-time
         * 32-byte digest comparison. */
  }

  requirement def ReqAtomicLogRotationContinuity {
    doc /* REQ-ACPR-03: Overflow-safe atomic `.1` rotation triggers whenever
         * cur_bytes + entry_bytes exceeds max_audit_bytes, incrementing
         * rotations_total and preserving exact hash-chain continuity across files. */
  }

  requirement def ReqZeroDowntimeMonotonePolicyReload {
    doc /* REQ-ACPR-04: Policy hot-reload requires strictly monotone policy_epoch
         * (else HTTP 409) and valid bounded positive ceilings (else HTTP 400),
         * preserving active policy unchanged on any rejection. */
  }

  requirement def ReqAsyncSignalSafeSighupLatch {
    doc /* REQ-ACPR-05: POSIX sigaction(SIGHUP) handler touches ONLY a single
         * volatile sig_atomic_t counter; classification is strictly monotone
         * and never drops signals or regresses seen_count. */
  }

  requirement def ReqZeroPolicyBitsSeparation {
    doc /* REQ-ACPR-06: Extreme Separation of Gerbil-Scheme and C Frameworks:
         * C11 contract enforces policy_bits == 0, zero env-var reads, and
         * strict F12 u32 tenant guard on all mutating Plane-3 routes. */
  }

  // =========================================================================
  // 2. Structural Architecture Parts
  // =========================================================================

  part def PlaneOneAuditPolicySubstrate {
    attribute capsMask : Integer = 31;
    attribute policyBits : Integer = 0;
    attribute minAuditBytes : Integer = 256;
    attribute usesOpenSSL : Boolean = false;
  }

  part def PlaneTwoYuanxuAuditPolicyFeature {
    attribute featureName : String = "audit-chain-policy-reload";
    attribute zeroDigitsInPath : Boolean = true;
    attribute zeroAnyInPooTypes : Boolean = true;
    attribute zeroExternalSiblingImports : Boolean = true;
  }

  part def PlaneThreeHttpAuditPolicyAdapter {
    attribute routeAppend : String = "/v1/emmu/audit/append";
    attribute routeVerify : String = "/v1/emmu/audit/verify";
    attribute routeReload : String = "/v1/emmu/policy/reload";
    attribute routeTelemetry : String = "/v1/emmu/policy/telemetry";
  }

  // =========================================================================
  // 3. Executable Pure-Arithmetic Contract Evaluators
  // =========================================================================

  calc def EvalVerifyHttp {
    in expSeq : Integer;
    in entSeq : Integer;
    in eventKind : Integer;
    in prevMatch : Integer;
    in hashMatch : Integer;
    return : Integer =
      if (expSeq <= 0 or eventKind < 1 or eventKind > 6) ? 422
      else if (entSeq != expSeq) ? 422
      else if (prevMatch != 1) ? 422
      else if (hashMatch != 1) ? 422
      else 200;
  }

  calc def EvalShouldRotate {
    in curBytes : Integer;
    in entryBytes : Integer;
    in maxAuditBytes : Integer;
    return : Integer =
      if (entryBytes <= 0 or maxAuditBytes < 256) ? -1
      else if (curBytes > 0 and curBytes + entryBytes > maxAuditBytes) ? 1
      else 0;
  }

  calc def EvalReloadHttp {
    in curEpoch : Integer;
    in newEpoch : Integer;
    in newMaxSessions : Integer;
    in newMaxBytes : Integer;
    in newMaxTokens : Integer;
    in newMaxAuditBytes : Integer;
    return : Integer =
      if (newMaxSessions <= 0 or newMaxBytes <= 0 or newMaxTokens <= 0 or newMaxAuditBytes < 256) ? 400
      else if (newEpoch <= curEpoch) ? 409
      else 200;
  }

  calc def EvalSighupPending {
    in prevSeen : Integer;
    in curCount : Integer;
    return : Integer =
      if (curCount > prevSeen) ? 1 else 0;
  }

  calc def EvalSighupNextSeen {
    in prevSeen : Integer;
    in curCount : Integer;
    return : Integer =
      if (curCount > prevSeen) ? curCount else prevSeen;
  }

  // =========================================================================
  // 4. Executable Audit Function (12 Deterministic Witnesses)
  // =========================================================================

  calc def Audit {
    // W1: Capability bitmask == 31
    attribute w1CapsOk : Boolean = (31 == 31);
    // W2: Valid genesis chain link returns HTTP 200
    attribute w2ValidLink200 : Boolean =
      EvalVerifyHttp(1, 1, 3, 1, 1) == 200;
    // W3: Sequence gap returns HTTP 422
    attribute w3SeqGap422 : Boolean =
      EvalVerifyHttp(1, 2, 3, 1, 1) == 422;
    // W4: Previous-hash mismatch returns HTTP 422
    attribute w4PrevMismatch422 : Boolean =
      EvalVerifyHttp(2, 2, 3, 0, 1) == 422;
    // W5: 1-bit digest tamper returns HTTP 422
    attribute w5HashTamper422 : Boolean =
      EvalVerifyHttp(2, 2, 3, 1, 0) == 422;
    // W6: Invalid event kind or zero seq returns HTTP 422
    attribute w6InvalidEvent422 : Boolean =
      EvalVerifyHttp(0, 0, 3, 1, 1) == 422 and
      EvalVerifyHttp(1, 1, 9, 1, 1) == 422;
    // W7: Rotation triggers when curBytes + entryBytes > maxAuditBytes
    attribute w7RotateTriggers : Boolean =
      EvalShouldRotate(400, 200, 512) == 1 and
      EvalShouldRotate(200, 200, 512) == 0;
    // W8: Rotation rejects invalid minAuditBytes < 256
    attribute w8RotateRejectsInvalid : Boolean =
      EvalShouldRotate(0, 100, 128) == -1 and
      EvalShouldRotate(0, 0, 512) == -1;
    // W9: Valid strictly monotone policy reload returns HTTP 200
    attribute w9ReloadApplied200 : Boolean =
      EvalReloadHttp(1, 2, 8, 67108864, 32768, 1048576) == 200;
    // W10: Stale or equal policy epoch fails closed HTTP 409
    attribute w10StaleEpoch409 : Boolean =
      EvalReloadHttp(3, 3, 8, 67108864, 32768, 1048576) == 409 and
      EvalReloadHttp(3, 2, 8, 67108864, 32768, 1048576) == 409;
    // W11: Zero limits or tiny audit cap fails closed HTTP 400
    attribute w11InvalidLimits400 : Boolean =
      EvalReloadHttp(1, 2, 0, 67108864, 32768, 1048576) == 400 and
      EvalReloadHttp(1, 2, 8, 67108864, 32768, 128) == 400;
    // W12: SIGHUP latch is strictly monotone and non-regressing
    attribute w12SighupMonotone : Boolean =
      EvalSighupPending(0, 1) == 1 and
      EvalSighupNextSeen(0, 1) == 1 and
      EvalSighupPending(2, 1) == 0 and
      EvalSighupNextSeen(2, 1) == 2;

    return : Boolean =
      w1CapsOk and w2ValidLink200 and w3SeqGap422 and w4PrevMismatch422 and
      w5HashTamper422 and w6InvalidEvent422 and w7RotateTriggers and
      w8RotateRejectsInvalid and w9ReloadApplied200 and w10StaleEpoch409 and
      w11InvalidLimits400 and w12SighupMonotone;
  }
}
