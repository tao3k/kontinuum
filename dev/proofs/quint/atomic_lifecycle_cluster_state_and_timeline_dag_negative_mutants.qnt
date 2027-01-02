// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Quint Model for Single-Source Atomic Lifecycle Latches,
// Canonical Cluster-State Affinity Routing, and Canonical Session-DAG
// Persistence Loader (`kont-idwr-session-dag-v2`).

module atomic_lifecycle_cluster_state_and_timeline_dag_negative_mutants {
  // Plane 1: Native EMMU-KV atomic latches (0 = open/live, 1 = closed/destroyed/committed)
  var arenaClosedB: int
  var smtClosedB: int
  var ringClosedB: int
  var offloadDestroyedB: int
  var offloadCommittedB: int
  var arenaPostCloseOpSlipped: bool
  var offloadCommitAfterDestroySlipped: bool
  var ringOrSmtPostCloseOpSlipped: bool

  // Plane 2: Canonical cluster-state epoch and AffinityDirectory (no dead shadow field)
  var clusterEpoch: int
  var dirNode: int
  var dirEpoch: int
  var staleAffinityServed: bool

  // Plane 3: Canonical multi-branch session-DAG disk loader (rejects legacy v1)
  var storeClosedB: int
  var diskLoads: int
  var sealRejects: int
  var legacyV1Accepted: bool

  val InvSafe: bool = and {
    arenaClosedB == 0 or arenaClosedB == 1,
    smtClosedB == 0 or smtClosedB == 1,
    ringClosedB == 0 or ringClosedB == 1,
    offloadDestroyedB == 0 or offloadDestroyedB == 1,
    offloadCommittedB == 0 or offloadCommittedB == 1,
    storeClosedB == 0 or storeClosedB == 1,
    clusterEpoch >= 1,
    not(arenaPostCloseOpSlipped),
    not(offloadCommitAfterDestroySlipped),
    not(ringOrSmtPostCloseOpSlipped),
    not(staleAffinityServed),
    not(legacyV1Accepted),
  }

  action init = all {
    arenaClosedB' = 0,
    smtClosedB' = 0,
    ringClosedB' = 0,
    offloadDestroyedB' = 0,
    offloadCommittedB' = 0,
    arenaPostCloseOpSlipped' = false,
    offloadCommitAfterDestroySlipped' = false,
    ringOrSmtPostCloseOpSlipped' = false,
    clusterEpoch' = 1,
    dirNode' = 1,
    dirEpoch' = 1,
    staleAffinityServed' = false,
    storeClosedB' = 0,
    diskLoads' = 0,
    sealRejects' = 0,
    legacyV1Accepted' = false,
  }

  action keepAllUnchanged = all {
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  // Positive Plane 1 actions: exact-once atomic close/destroy/commit with fail-closed reads
  action posCloseArena = all {
    arenaClosedB' = 1,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  action posArenaMutation = all {
    // Acquire-ordered read of closedB prevents any post-close admission
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  action posCloseSmtAndRing = all {
    arenaClosedB' = arenaClosedB,
    smtClosedB' = 1,
    ringClosedB' = 1,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  action posDestroyOffload = all {
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = 1,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  action posCommitOffload = all {
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = if (offloadDestroyedB == 0) 1 else offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  // Positive Plane 2 action: monotonic cluster epoch bump synchronizes AffinityDirectory
  action posBumpClusterEpoch = all {
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch + 1,
    dirNode' = if (dirNode == 1) 2 else 1,
    dirEpoch' = clusterEpoch + 1,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  // Positive Plane 3 actions: canonical v2 loads when open; legacy v1 fails closed
  action posLoadCanonicalV2 = all {
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = if (storeClosedB == 0) diskLoads + 1 else diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  action posRejectLegacyV1 = all {
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = if (storeClosedB == 0) sealRejects + 1 else sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  action posCloseStore = all {
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = 1,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  action stepPos = any {
    posCloseArena,
    posArenaMutation,
    posCloseSmtAndRing,
    posDestroyOffload,
    posCommitOffload,
    posBumpClusterEpoch,
    posLoadCanonicalV2,
    posRejectLegacyV1,
    posCloseStore,
  }

  // Negative Mutant 1: Arena preemption split-brain (non-atomic shadow closed? misses closedB == 1)
  action mutArenaShadowRace = all {
    arenaClosedB == 1,
    arenaPostCloseOpSlipped' = true,
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  // Negative Mutant 2: Offload commit slips past atomic destroyedB == 1 via stale shadow flag
  action mutOffloadShadowRace = all {
    offloadDestroyedB == 1,
    offloadCommittedB' = 1,
    offloadCommitAfterDestroySlipped' = true,
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  // Negative Mutant 3: Ring/SMT op slips past atomic closedB == 1 via stale shadow closed?
  action mutRingSmtShadowRace = all {
    smtClosedB == 1 or ringClosedB == 1,
    ringOrSmtPostCloseOpSlipped' = true,
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  // Negative Mutant 4: Dead cluster-state.affinity shadow slot serves stale pre-bump placement
  action mutDeadAffinityShadowStaleRoute = all {
    clusterEpoch > 1,
    staleAffinityServed' = true,
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    storeClosedB' = storeClosedB,
    diskLoads' = diskLoads,
    sealRejects' = sealRejects,
    legacyV1Accepted' = legacyV1Accepted,
  }

  // Negative Mutant 5: Legacy v1 single-branch snapshot accepted by timeline disk loader
  action mutAcceptLegacyV1Snapshot = all {
    storeClosedB == 0,
    diskLoads' = diskLoads + 1,
    legacyV1Accepted' = true,
    arenaClosedB' = arenaClosedB,
    smtClosedB' = smtClosedB,
    ringClosedB' = ringClosedB,
    offloadDestroyedB' = offloadDestroyedB,
    offloadCommittedB' = offloadCommittedB,
    arenaPostCloseOpSlipped' = arenaPostCloseOpSlipped,
    offloadCommitAfterDestroySlipped' = offloadCommitAfterDestroySlipped,
    ringOrSmtPostCloseOpSlipped' = ringOrSmtPostCloseOpSlipped,
    clusterEpoch' = clusterEpoch,
    dirNode' = dirNode,
    dirEpoch' = dirEpoch,
    staleAffinityServed' = staleAffinityServed,
    storeClosedB' = storeClosedB,
    sealRejects' = sealRejects,
  }

  action stepMut1 = any { stepPos, mutArenaShadowRace }
  action stepMut2 = any { stepPos, mutOffloadShadowRace }
  action stepMut3 = any { stepPos, mutRingSmtShadowRace }
  action stepMut4 = any { stepPos, mutDeadAffinityShadowStaleRoute }
  action stepMut5 = any { stepPos, mutAcceptLegacyV1Snapshot }
}
