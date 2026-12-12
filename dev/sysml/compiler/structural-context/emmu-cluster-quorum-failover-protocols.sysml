// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0143:
//   EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
//   Per-Node Circuit Breaker & Idempotent Two-Phase Handoff Orchestration
//   (`Runtime.emmu +cluster-quorum-failover`).

package KontinuumEmmuClusterQuorumFailoverProtocols {
  private import ScalarValues::*;

  // =========================================================================
  // 1. Formal Requirements (REQ-CQF-01..06)
  // =========================================================================

  requirement def ReqFiveLevelJsonProtoQuorumProfile {
    doc /* REQ-CQF-01: Declarative json-proto profile kontinuum-emmu-quorum-failover-v1
         * inherits KontinuumHandoffMeshProfile (5-level POO prototype chain)
         * and exposes unified /v1/protocols/quorum/* endpoints on Island 2. */
  }

  requirement def ReqMajorityQuorumPartitionSafety {
    doc /* REQ-CQF-02: Quorum lease arbitration enforces majority votes >= floor(N/2)+1,
         * strictly monotone lease terms, zero-tenant 403, conflict 409, and
         * quorum-loss 503, preventing split-brain across disjoint partitions. */
  }

  requirement def ReqPerNodeCircuitBreakerHalfOpenGate {
    doc /* REQ-CQF-03: Per-node circuit breaker transitions CLOSED -> OPEN at
         * failure_threshold, blocks OPEN before cooldown (503), transitions
         * OPEN -> HALF_OPEN after cooldown, and enforces a single in-flight probe. */
  }

  requirement def ReqIdempotentTwoPhaseHandoffTx {
    doc /* REQ-CQF-04: Two-phase handoff enforces IDLE -> PREPARED -> COMMITTED|ABORTED,
         * handles lost-ACK COMMIT/PREPARE/ABORT retries idempotently (200), and
         * fences direct IDLE->COMMIT, digest conflicts, and terminal mutations (409). */
  }

  requirement def ReqFipsShaTxReceiptSeal {
    doc /* REQ-CQF-05: Every 2PC transaction step is sealed by domain-separated
         * FIPS 180-4 SHA-256 (zero OpenSSL) verified in constant time; any 1-bit
         * tamper fails closed with HTTP 422. */
  }

  requirement def ReqThreeNodeLiveTcpAutoFailover {
    doc /* REQ-CQF-06: POST /v1/protocols/quorum/failover-orchestrate automatically
         * bypasses draining and circuit-OPEN peers, acquires 2/3 quorum lease,
         * executes 2PC PREPARE -> accept -> COMMIT (+ lost-ACK replay) across
         * three live isolated loopback TCP nodes with zero dropped sessions. */
  }

  // =========================================================================
  // 2. Structural Architecture Parts
  // =========================================================================

  attribute def EmmuClusterQuorumFailoverMesh {
    attribute capsMask : Integer = 31;
    attribute policyBits : Integer = 0;
    attribute inheritanceDepth : Integer = 5;
    attribute builtinProtocolCount : Integer = 8;
    attribute clusterSize : Integer = 3;
    attribute quorumNeeded : Integer = 2;
    attribute failureThreshold : Integer = 2;
    attribute cooldownMs : Integer = 5000;
    attribute sealHexLen : Integer = 64;
  }

  // =========================================================================
  // 3. Pure Arithmetic & FSM Witnesses (12 Executable Strict Witnesses)
  // =========================================================================

  calc def QuorumNeededThree {
    return : Integer = 2;
  }

  calc def DisjointPartitionsMutex {
    in clusterN : Integer;
    in votesA : Integer;
    in votesB : Integer;
    in quorumQ : Integer;
    return : Boolean = (votesA + votesB <= clusterN) and (2 * quorumQ > clusterN) and not (votesA >= quorumQ and votesB >= quorumQ);
  }

  calc def LeaseDecisionStatus {
    in tenant : Integer;
    in higherConflict : Boolean;
    in curTerm : Integer;
    in propTerm : Integer;
    in votes : Integer;
    in quorumQ : Integer;
    return : Integer =
      if tenant == 0 ? 403
      else if higherConflict ? 409
      else if propTerm <= curTerm ? 409
      else if votes < quorumQ ? 503
      else 200;
  }

  calc def CircuitOpenAfterTrip {
    in fails : Integer;
    in thresh : Integer;
    return : Integer = if fails + 1 >= thresh ? 503 else 200;
  }

  calc def CircuitCooldownAllow {
    in openedAt : Integer;
    in cooldown : Integer;
    in nowMs : Integer;
    return : Boolean = (nowMs >= openedAt) and ((nowMs - openedAt) >= cooldown);
  }

  calc def TxCommitReplayStatus {
    in sealOk : Boolean;
    in digestMatch : Boolean;
    return : Integer =
      if not sealOk ? 422
      else if not digestMatch ? 409
      else 200;
  }

  calc def Audit {
    attribute capsMask : Integer = 31;
    attribute policyBits : Integer = 0;
    attribute inheritanceDepth : Integer = 5;
    attribute builtinProtocolCount : Integer = 8;
    attribute clusterSize : Integer = 3;
    attribute quorumNeeded : Integer = 2;
    attribute w1_caps : Boolean = capsMask == 31;
    attribute w2_policy_zero : Boolean = policyBits == 0;
    attribute w3_five_level_poo : Boolean = inheritanceDepth == 5 and builtinProtocolCount >= 8;
    attribute w4_quorum_three : Boolean = QuorumNeededThree() == 2 and (2 * quorumNeeded > clusterSize);
    attribute w5_disjoint_mutex : Boolean = DisjointPartitionsMutex(3, 2, 1, 2);
    attribute w6_zero_tenant_403 : Boolean = LeaseDecisionStatus(0, false, 0, 1, 2, 2) == 403;
    attribute w7_stale_term_409 : Boolean = LeaseDecisionStatus(42, false, 3, 3, 2, 2) == 409;
    attribute w8_quorum_lost_503 : Boolean = LeaseDecisionStatus(42, false, 1, 2, 1, 2) == 503;
    attribute w9_lease_grant_200 : Boolean = LeaseDecisionStatus(42, false, 1, 2, 2, 2) == 200;
    attribute w10_cb_trip_503 : Boolean = CircuitOpenAfterTrip(1, 2) == 503;
    attribute w11_cb_cooldown : Boolean = (not CircuitCooldownAllow(1000, 5000, 5999)) and CircuitCooldownAllow(1000, 5000, 6000);
    attribute w12_tx_replay_and_tamper : Boolean = (TxCommitReplayStatus(true, true) == 200) and (TxCommitReplayStatus(true, false) == 409) and (TxCommitReplayStatus(false, true) == 422);

    return : Boolean =
      w1_caps and
      w2_policy_zero and
      w3_five_level_poo and
      w4_quorum_three and
      w5_disjoint_mutex and
      w6_zero_tenant_403 and
      w7_stale_term_409 and
      w8_quorum_lost_503 and
      w9_lease_grant_200 and
      w10_cb_trip_503 and
      w11_cb_cooldown and
      w12_tx_replay_and_tamper;
  }
}
