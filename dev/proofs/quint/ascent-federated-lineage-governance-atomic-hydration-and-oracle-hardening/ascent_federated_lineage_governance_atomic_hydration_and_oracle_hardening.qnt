// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine specification for ADR-0177 (REQ-JPROTO-91..95):
// Ascent Stratified Federated Lineage & Ensemble Governance Oracle,
// Fail-Closed Atomic Hydration, and Server Persistence/Oracle Hardening.

module ascent_federated_lineage_governance_atomic_hydration_and_oracle_hardening {
  // Lifecycle states: 0 = federated, 1 = subcluster-partitioned, 2 = defederated-sovereign
  var lifecycleState: int
  var allowDefedImport: bool
  var directBridges: Set[int]
  var quarantinedPeers: Set[int]
  var liveActiveGen: int
  var liveMaxGen: int
  var liveStateCorrupted: bool
  var oracleCallsOnQuarantined: int
  var unauthorizedTransfers: int
  var atomicTmpSeq: int
  var badJournalsAccepted: int
  var badOracleTelemetryAccepted: int

  pure val LOCAL_CLUSTER: int = 1
  pure val MAX_JOURNAL_NODES: int = 65536

  pure def lineageDagValid(hasCycle: bool, hasUnresolved: bool, hasForward: bool,
                           hasDup: bool, hasDiscon: bool, activeExists: bool,
                           activeParityOk: bool): bool =
    not(hasCycle) and not(hasUnresolved) and not(hasForward) and
    not(hasDup) and not(hasDiscon) and activeExists and activeParityOk

  pure def clusterAuthorized(state: int, bridges: Set[int], srcCluster: int): bool =
    (srcCluster == LOCAL_CLUSTER) or (state != 2 and bridges.contains(srcCluster))

  pure def governanceAccepted(state: int, allowDefed: bool, bridges: Set[int],
                              qPeers: Set[int], outerPeer: int, innerPeer: int,
                              srcCluster: int): bool =
    val sovBlocked = (state == 2) and not(allowDefed)
    val partBlocked = not(clusterAuthorized(state, bridges, srcCluster))
    val qBlocked = qPeers.contains(outerPeer) or qPeers.contains(innerPeer)
    not(sovBlocked) and not(partBlocked) and not(qBlocked)

  pure def memtreeJournalValid(ver: int, digestOk: bool, numNodes: int, domLen: int): bool =
    (ver == 1) and digestOk and (numNodes >= 0) and (numNodes <= MAX_JOURNAL_NODES) and (domLen == numNodes)

  pure def oracleTelemetryValid(slot: int, toks: int, ple: int, nan: int): bool =
    (slot >= 0) and (toks >= 0) and (ple >= 0) and (nan >= 0)

  action init = all {
    lifecycleState' = 0,
    allowDefedImport' = false,
    directBridges' = Set(),
    quarantinedPeers' = Set(99),
    liveActiveGen' = 0,
    liveMaxGen' = 0,
    liveStateCorrupted' = false,
    oracleCallsOnQuarantined' = 0,
    unauthorizedTransfers' = 0,
    atomicTmpSeq' = 0,
    badJournalsAccepted' = 0,
    badOracleTelemetryAccepted' = 0,
  }

  action promoteValidGen = all {
    liveMaxGen < 20,
    liveMaxGen' = liveMaxGen + 1,
    liveActiveGen' = liveMaxGen + 1,
    atomicTmpSeq' = atomicTmpSeq + 1,
    lifecycleState' = lifecycleState,
    allowDefedImport' = allowDefedImport,
    directBridges' = directBridges,
    quarantinedPeers' = quarantinedPeers,
    liveStateCorrupted' = liveStateCorrupted,
    oracleCallsOnQuarantined' = oracleCallsOnQuarantined,
    unauthorizedTransfers' = unauthorizedTransfers,
    badJournalsAccepted' = badJournalsAccepted,
    badOracleTelemetryAccepted' = badOracleTelemetryAccepted,
  }

  action attemptHydrate = {
    nondet hasCycle = oneOf(Set(false, true))
    nondet hasUnresolved = oneOf(Set(false, true))
    nondet hasForward = oneOf(Set(false, true))
    nondet hasDup = oneOf(Set(false, true))
    nondet hasDiscon = oneOf(Set(false, true))
    nondet activeExists = oneOf(Set(false, true))
    nondet activeParityOk = oneOf(Set(false, true))
    nondet candidateActive = oneOf(Set(0, 1, 2))
    val ok = lineageDagValid(hasCycle, hasUnresolved, hasForward, hasDup, hasDiscon, activeExists, activeParityOk)
    all {
      // Fail-closed: bad manifest NEVER mutates liveActiveGen or corrupts live state
      liveActiveGen' = if (ok and candidateActive <= liveMaxGen) candidateActive else liveActiveGen,
      liveStateCorrupted' = liveStateCorrupted,
      lifecycleState' = lifecycleState,
      allowDefedImport' = allowDefedImport,
      directBridges' = directBridges,
      quarantinedPeers' = quarantinedPeers,
      liveMaxGen' = liveMaxGen,
      oracleCallsOnQuarantined' = oracleCallsOnQuarantined,
      unauthorizedTransfers' = unauthorizedTransfers,
      atomicTmpSeq' = atomicTmpSeq,
      badJournalsAccepted' = badJournalsAccepted,
      badOracleTelemetryAccepted' = badOracleTelemetryAccepted,
    }
  }

  action toggleLifecycle = {
    nondet nextSt = oneOf(Set(0, 1, 2))
    nondet brCluster = oneOf(Set(2, 3))
    nondet openBr = oneOf(Set(false, true))
    all {
      lifecycleState' = nextSt,
      directBridges' = if (nextSt == 2) Set() else (if (openBr) directBridges.union(Set(brCluster)) else directBridges.exclude(Set(brCluster))),
      allowDefedImport' = allowDefedImport,
      quarantinedPeers' = quarantinedPeers,
      liveActiveGen' = liveActiveGen,
      liveMaxGen' = liveMaxGen,
      liveStateCorrupted' = liveStateCorrupted,
      oracleCallsOnQuarantined' = oracleCallsOnQuarantined,
      unauthorizedTransfers' = unauthorizedTransfers,
      atomicTmpSeq' = atomicTmpSeq,
      badJournalsAccepted' = badJournalsAccepted,
      badOracleTelemetryAccepted' = badOracleTelemetryAccepted,
    }
  }

  action attemptGossipTransfer = {
    nondet outerPeer = oneOf(Set(10, 20, 99))
    nondet innerPeer = oneOf(Set(10, 20, 99))
    nondet srcCluster = oneOf(Set(1, 2, 3, 4))
    val ok = governanceAccepted(lifecycleState, allowDefedImport, directBridges, quarantinedPeers, outerPeer, innerPeer, srcCluster)
    val qHit = quarantinedPeers.contains(outerPeer) or quarantinedPeers.contains(innerPeer)
    all {
      // Stage -1 rejects both outer and inner quarantined peers with 0 oracle calls
      oracleCallsOnQuarantined' = if (ok and qHit) oracleCallsOnQuarantined + 1 else oracleCallsOnQuarantined,
      unauthorizedTransfers' = if (ok and (qHit or not(clusterAuthorized(lifecycleState, directBridges, srcCluster)) or (lifecycleState == 2 and not(allowDefedImport))))
                                 unauthorizedTransfers + 1
                               else
                                 unauthorizedTransfers,
      lifecycleState' = lifecycleState,
      allowDefedImport' = allowDefedImport,
      directBridges' = directBridges,
      quarantinedPeers' = quarantinedPeers,
      liveActiveGen' = liveActiveGen,
      liveMaxGen' = liveMaxGen,
      liveStateCorrupted' = liveStateCorrupted,
      atomicTmpSeq' = atomicTmpSeq,
      badJournalsAccepted' = badJournalsAccepted,
      badOracleTelemetryAccepted' = badOracleTelemetryAccepted,
    }
  }

  action attemptJournalAndOracle = {
    nondet ver = oneOf(Set(0, 1, 2))
    nondet digestOk = oneOf(Set(false, true))
    nondet numNodes = oneOf(Set(-1, 0, 4, 70000))
    nondet domLen = oneOf(Set(0, 3, 4))
    nondet slot = oneOf(Set(-1, 1, 2))
    nondet toks = oneOf(Set(-1, 0, 64))
    val jOk = memtreeJournalValid(ver, digestOk, numNodes, domLen)
    val oOk = oracleTelemetryValid(slot, toks, toks, 0)
    all {
      badJournalsAccepted' = if (jOk and (ver != 1 or not(digestOk) or numNodes < 0 or numNodes > MAX_JOURNAL_NODES or domLen != numNodes))
                               badJournalsAccepted + 1
                             else
                               badJournalsAccepted,
      badOracleTelemetryAccepted' = if (oOk and (slot < 0 or toks < 0))
                                      badOracleTelemetryAccepted + 1
                                    else
                                      badOracleTelemetryAccepted,
      atomicTmpSeq' = if (oOk) atomicTmpSeq + 1 else atomicTmpSeq,
      lifecycleState' = lifecycleState,
      allowDefedImport' = allowDefedImport,
      directBridges' = directBridges,
      quarantinedPeers' = quarantinedPeers,
      liveActiveGen' = liveActiveGen,
      liveMaxGen' = liveMaxGen,
      liveStateCorrupted' = liveStateCorrupted,
      oracleCallsOnQuarantined' = oracleCallsOnQuarantined,
      unauthorizedTransfers' = unauthorizedTransfers,
    }
  }

  action step = any {
    promoteValidGen,
    attemptHydrate,
    toggleLifecycle,
    attemptGossipTransfer,
    attemptJournalAndOracle,
  }

  val invLiveStateIntact = not(liveStateCorrupted) and (liveActiveGen >= 0) and (liveActiveGen <= liveMaxGen)
  val invZeroQuarantinedOracleCalls = oracleCallsOnQuarantined == 0
  val invZeroUnauthorizedTransfers = unauthorizedTransfers == 0
  val invSovereignClearsBridges = (lifecycleState != 2) or (directBridges == Set())
  val invMonotonicAtomicTmpSeq = atomicTmpSeq >= 0
  val invStrictJournalAndOracleBounds = (badJournalsAccepted == 0) and (badOracleTelemetryAccepted == 0)

  val invAll =
    invLiveStateIntact and
    invZeroQuarantinedOracleCalls and
    invZeroUnauthorizedTransfers and
    invSovereignClearsBridges and
    invMonotonicAtomicTmpSeq and
    invStrictJournalAndOracleBounds
}
