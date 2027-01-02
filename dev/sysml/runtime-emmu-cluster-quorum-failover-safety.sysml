// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuClusterQuorumFailoverSafety {
  requirement def ClusterQuorumFailoverReq {
    doc /* Zero-FFI EMMU cluster quorum lease arbitration, per-node circuit breaker,
         * single-frame SHA-256 2PC handoff, quiescent close fence, and eager POO sealing. */
  }
  part def ClusterQuorumFailoverComponent {
    attribute sourcePath = "runtime/emmu-kv/cluster-quorum-failover.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_emmu_cluster_quorum_failover_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/AdaptiveResidencyCircuitBreakerSafety.lean";
    attribute quorumCaps = 31;
    attribute maxNodes   = 64;
  }
}
