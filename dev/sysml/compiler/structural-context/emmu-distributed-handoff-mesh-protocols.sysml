// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0141:
//   EMMU Distributed json-proto Multi-Node Handoff Mesh, Anti-Split-Brain
//   Epoch Fencing, Bounded Hop-Loop Prevention & Deterministic Failover
//   Target Selection (`Runtime.emmu +distributed-handoff-mesh`).

package KontinuumEmmuDistributedHandoffMeshProtocols {
  private import ScalarValues::*;

  // =========================================================================
  // 1. Formal Requirements (REQ-DHM-01..06)
  // =========================================================================

  requirement def ReqFourLevelJsonProtoHandoffProfile {
    doc /* REQ-DHM-01: Declarative json-proto profile kontinuum-emmu-handoff-mesh-v1
         * inherits KontinuumSiliconControlProfile (4-level POO prototype chain)
         * and exposes unified /v1/protocols/handoff/* routes on Island 2. */
  }

  requirement def ReqExportWhileDrainingAntiDeadlock {
    doc /* REQ-DHM-02: POST /v1/protocols/handoff/export MUST succeed (200)
         * even when the source node is actively draining, advancing epoch
         * source_epoch -> source_epoch + 1 and relinquishing local ownership. */
  }

  requirement def ReqAntiSplitBrainEpochFencing {
    doc /* REQ-DHM-03: POST /v1/protocols/handoff/accept MUST enforce strict
         * monotonic epoch fencing (incoming_epoch > local_epoch), rejecting
         * stale/replayed envelopes with 409 without mutating local state. */
  }

  requirement def ReqCryptographicFipsShaEnvelopeSeal {
    doc /* REQ-DHM-04: Every multi-node handoff envelope is sealed with
         * domain-separated FIPS 180-4 SHA-256 (zero OpenSSL) verified in
         * constant time; any 1-bit tamper or invalid ADR-0133 ticket fails
         * closed with 422. */
  }

  requirement def ReqBoundedHopLoopPrevention {
    doc /* REQ-DHM-05: Export and accept enforce bounded hop ceilings
         * [1, 16], rejecting cyclic failover loops with HTTP 508. */
  }

  requirement def ReqDeterministicFailoverPeerSelection {
    doc /* REQ-DHM-06: POST /v1/protocols/handoff/select-peer excludes source,
         * draining, unready, and quota-saturated nodes, selecting highest
         * fixed-point score (headroom*700 + (1000-load)*300)/1000 with
         * deterministic peer-hash tie-break, or returning 503 if none exist. */
  }

  // =========================================================================
  // 2. Plane-1 Pure-C11 Single-Source Contract Calculations
  // =========================================================================

  calc def ClampMaxHops {
    in rawHops : Integer;
    return out : Integer =
      if (rawHops <= 0) ? 4 else (if (rawHops > 16) ? 16 else rawHops);
  }

  calc def ClampMilli {
    in v : Integer;
    return out : Integer =
      if (v > 1000) ? 1000 else (if (v < 0) ? 0 else v);
  }

  calc def PeerScoreScaled {
    in headroomMilli : Integer;
    in loadMilli : Integer;
    attribute h : Integer = ClampMilli(headroomMilli);
    attribute l : Integer = ClampMilli(loadMilli);
    return out : Integer = ((h * 700) + ((1000 - l) * 300));
  }

  calc def PlanExportStatus {
    in tenantDomain : Integer;
    in srcHash : Integer;
    in dstHash : Integer;
    in owned : Boolean;
    in srcEpoch : Integer;
    in hopCount : Integer;
    in maxHops : Integer;
    in srcDraining : Boolean;
    attribute mh : Integer = ClampMaxHops(maxHops);
    return status : Integer =
      if (tenantDomain <= 0) ? 403
      else if (srcHash <= 0 or dstHash <= 0) ? 400
      else if (srcHash == dstHash) ? 400
      else if (not owned) ? 404
      else if (srcEpoch <= 0) ? 400
      else if (hopCount >= mh) ? 508
      else 200;
  }

  calc def ValidateAcceptStatus {
    in tenantDomain : Integer;
    in srcHash : Integer;
    in dstHash : Integer;
    in targetReady : Boolean;
    in targetDraining : Boolean;
    in hopCount : Integer;
    in maxHops : Integer;
    in sealValid : Boolean;
    in ticketValid : Boolean;
    in srcEpoch : Integer;
    in incomingEpoch : Integer;
    in localEpoch : Integer;
    in quotaOk : Boolean;
    attribute mh : Integer = ClampMaxHops(maxHops);
    return status : Integer =
      if (tenantDomain <= 0) ? 403
      else if (srcHash <= 0 or dstHash <= 0 or srcHash == dstHash) ? 400
      else if (not targetReady or targetDraining) ? 503
      else if (hopCount <= 0) ? 400
      else if (hopCount > mh) ? 508
      else if (not sealValid or not ticketValid) ? 422
      else if (srcEpoch <= 0 or incomingEpoch != (srcEpoch + 1)) ? 400
      else if (incomingEpoch <= localEpoch) ? 409
      else if (not quotaOk) ? 429
      else 200;
  }

  // =========================================================================
  // 3. Structural Plane Architecture
  // =========================================================================

  part def EmmuDistributedHandoffMeshArchitecture {
    attribute capsMask : Integer = 31;
    attribute policyBitsZero : Integer = 0;
    attribute inheritanceDepth : Integer = 4;
    attribute defaultMaxHops : Integer = 4;
    attribute absoluteMaxHops : Integer = 16;
  }

  // =========================================================================
  // 4. Executable 12-Witness Strict Audit
  // =========================================================================

  calc def Audit {
    return ok : Boolean =
      // W1: Draining source exports cleanly (anti-deadlock 200)
      (PlanExportStatus(1001, 11, 22, true, 1, 0, 4, true) == 200) and
      // W2: Zero tenant export blocked (403)
      (PlanExportStatus(0, 11, 22, true, 1, 0, 4, false) == 403) and
      // W3: Self-handoff blocked (400)
      (PlanExportStatus(1001, 11, 11, true, 1, 0, 4, false) == 400) and
      // W4: Unowned session export returns 404
      (PlanExportStatus(1001, 11, 22, false, 1, 0, 4, false) == 404) and
      // W5: Export hop loop blocked (508)
      (PlanExportStatus(1001, 11, 22, true, 1, 4, 4, true) == 508) and
      // W6: Healthy Node-B accepts valid sealed epoch 1 -> 2 (200)
      (ValidateAcceptStatus(1001, 11, 22, true, false, 1, 4, true, true, 1, 2, 0, true) == 200) and
      // W7: 1-bit tampered envelope seal rejected (422)
      (ValidateAcceptStatus(1001, 11, 22, true, false, 1, 4, false, true, 1, 2, 0, true) == 422) and
      // W8: Replay of stale epoch 2 against local_epoch 2 fenced (409)
      (ValidateAcceptStatus(1001, 11, 22, true, false, 1, 4, true, true, 1, 2, 2, true) == 409) and
      // W9: Draining target rejected (503)
      (ValidateAcceptStatus(1001, 11, 22, true, true, 1, 4, true, true, 1, 2, 0, true) == 503) and
      // W10: Accept hop loop above ceiling rejected (508)
      (ValidateAcceptStatus(1001, 11, 22, true, false, 5, 4, true, true, 1, 2, 0, true) == 508) and
      // W11: Target quota saturation backpressured (429)
      (ValidateAcceptStatus(1001, 11, 22, true, false, 1, 4, true, true, 1, 2, 0, false) == 429) and
      // W12: Fixed-point failover peer score bounded and accurate (900 headroom, 200 load -> 870 * 1000)
      (PeerScoreScaled(900, 200) == 870000);
  }
}
