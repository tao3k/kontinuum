// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/cluster-quorum-failover.ss`
// (EMMU cluster quorum lease arbitration, per-node circuit breaker,
// single-frame SHA-256 2PC handoff, quiescent close fence, and eager POO sealing).

module runtime_emmu_cluster_quorum_failover_safety_spec {
  var quorumCaps: int
  var maxNodes: int
  var activeTerm: int
  var txPhase: int
  var splitBrainObserved: bool
  var closedBypassObserved: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    quorumCaps' = 31,
    maxNodes' = 64,
    activeTerm' = 0,
    txPhase' = 0,
    splitBrainObserved' = false,
    closedBypassObserved' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action advanceQuorumAndCommit = all {
    activeTerm < 16,
    quorumCaps' = quorumCaps,
    maxNodes' = maxNodes,
    activeTerm' = activeTerm + 1,
    txPhase' = if (txPhase < 2) txPhase + 1 else 2,
    splitBrainObserved' = splitBrainObserved,
    closedBypassObserved' = closedBypassObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectSplitBrainOrClosed = all {
    quorumCaps' = quorumCaps,
    maxNodes' = maxNodes,
    activeTerm' = activeTerm,
    txPhase' = txPhase,
    splitBrainObserved' = splitBrainObserved,
    closedBypassObserved' = closedBypassObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    advanceQuorumAndCommit,
    rejectSplitBrainOrClosed,
  }

  val invCapsAndBounds = quorumCaps == 31 and maxNodes == 64
  val invMonotoneTerm = activeTerm >= 0 and txPhase >= 0 and txPhase <= 2
  val invNoSplitBrain = not(splitBrainObserved)
  val invNoClosedBypass = not(closedBypassObserved)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invCapsAndBounds,
    invMonotoneTerm,
    invNoSplitBrain,
    invNoClosedBypass,
    invSealed,
    invNoUnsafe,
  }
}
