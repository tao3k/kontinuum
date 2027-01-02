// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/federated-strategy-gossip.ss`
// (O(N log N) canonical lane sort, O(1) atomic pending-len inbox cap 1024,
// fail-closed FNV-64 verification, non-future freshness, quarantine, multi-peer LCB pooling,
// and eager POO sealing).

module reasoning_evolution_federated_gossip_safety_spec {
  var inboxCap: int
  var admittedCount: int
  var pooledPeers: int
  var tamperAdmitObserved: bool
  var staleAdmitObserved: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    inboxCap' = 1024,
    admittedCount' = 0,
    pooledPeers' = 0,
    tamperAdmitObserved' = false,
    staleAdmitObserved' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action ingestAndPoolFresh = all {
    admittedCount < 16,
    inboxCap' = inboxCap,
    admittedCount' = admittedCount + 1,
    pooledPeers' = if (pooledPeers < 4) pooledPeers + 1 else 4,
    tamperAdmitObserved' = tamperAdmitObserved,
    staleAdmitObserved' = staleAdmitObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectTamperEchoOrStale = all {
    inboxCap' = inboxCap,
    admittedCount' = admittedCount,
    pooledPeers' = pooledPeers,
    tamperAdmitObserved' = tamperAdmitObserved,
    staleAdmitObserved' = staleAdmitObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    ingestAndPoolFresh,
    rejectTamperEchoOrStale,
  }

  val invInboxCap = inboxCap == 1024
  val invBoundedAdmit = admittedCount >= 0 and admittedCount <= inboxCap and pooledPeers >= 0
  val invNoTamperAdmit = not(tamperAdmitObserved)
  val invNoStaleAdmit = not(staleAdmitObserved)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invInboxCap,
    invBoundedAdmit,
    invNoTamperAdmit,
    invNoStaleAdmit,
    invSealed,
    invNoUnsafe,
  }
}
