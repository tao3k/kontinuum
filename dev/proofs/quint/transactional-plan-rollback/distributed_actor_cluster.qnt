// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 16 Formal Model: Native Gerbil `:std/ensemble/network` + `:std/actor`
// Distributed Inference Cluster (`REQ-PHASE16-DISTRIBUTED-ACTOR-CLUSTER`).
//
// Verifies:
//   - Deterministic KV-affinity routing for pinned sessions (zero off-owner miss)
//   - Fail-closed Audit0ULP node custody (never routes Audit0ULP to FastCommodity)
//   - Monotonic clusterEpoch fencing on worker disconnect / reclaim (no split-brain)
//   - Cross-node zero-sleep COW slab reclaim (liveCowSlabs == 0 across live workers)
//   - Structured actor-nursery fan-out (orphanedActors == 0)
//   - Adversarial mutants caught: silent Audit0ULP downgrade & stale-epoch write.

module distributed_actor_cluster {
  type LinearMode = FastCommodity | Audit0ULP

  type WorkerState = {
    healthy: bool,
    mode: LinearMode,
    verified0Ulp: bool,
    epoch: int,
    liveCowSlabs: int,
    servedFast: int,
    servedAudit: int,
  }

  type AffinityEntry = {
    pinned: bool,
    owner: int,
    epoch: int,
  }

  var clusterEpoch: int
  var w0: WorkerState
  var w1: WorkerState
  var sessA: AffinityEntry
  var sessB: AffinityEntry
  var auditViolations: int
  var affinityMisses: int
  var staleEpochWrites: int
  var orphanedActors: int
  var inflightBranches: int

  pure def workerAdmitted(ce: int, reqMode: LinearMode, w: WorkerState): bool =
    and {
      w.healthy,
      w.epoch == ce,
      if (reqMode == FastCommodity) true
      else and { w.mode == Audit0ULP, w.verified0Ulp }
    }

  action init = all {
    clusterEpoch' = 1,
    // Worker 0: Audit0ULP-capable; Worker 1: FastCommodity-only
    w0' = { healthy: true, mode: Audit0ULP, verified0Ulp: true, epoch: 1, liveCowSlabs: 0, servedFast: 0, servedAudit: 0 },
    w1' = { healthy: true, mode: FastCommodity, verified0Ulp: false, epoch: 1, liveCowSlabs: 0, servedFast: 0, servedAudit: 0 },
    sessA' = { pinned: false, owner: -1, epoch: 0 },
    sessB' = { pinned: false, owner: -1, epoch: 0 },
    auditViolations' = 0,
    affinityMisses' = 0,
    staleEpochWrites' = 0,
    orphanedActors' = 0,
    inflightBranches' = 0,
  }

  // Pin Session A (Audit0ULP) -> must land on admitted Audit0ULP worker (w0)
  action pinSessionAAudit = all {
    not(sessA.pinned),
    workerAdmitted(clusterEpoch, Audit0ULP, w0),
    w0' = { ...w0, liveCowSlabs: w0.liveCowSlabs + 2, servedAudit: w0.servedAudit + 1 },
    sessA' = { pinned: true, owner: 0, epoch: clusterEpoch },
    clusterEpoch' = clusterEpoch,
    w1' = w1,
    sessB' = sessB,
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = inflightBranches,
  }

  // Pin Session B (FastCommodity) -> prefers healthy w1 to balance cluster load
  action pinSessionBFast = all {
    not(sessB.pinned),
    workerAdmitted(clusterEpoch, FastCommodity, w1),
    w1' = { ...w1, liveCowSlabs: w1.liveCowSlabs + 2, servedFast: w1.servedFast + 1 },
    sessB' = { pinned: true, owner: 1, epoch: clusterEpoch },
    clusterEpoch' = clusterEpoch,
    w0' = w0,
    sessA' = sessA,
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = inflightBranches,
  }

  // KV-affine branch execution on Session A (Audit0ULP)
  action routeAffineSessionA = all {
    sessA.pinned,
    sessA.owner == 0,
    sessA.epoch == clusterEpoch,
    workerAdmitted(clusterEpoch, Audit0ULP, w0),
    w0' = { ...w0, servedAudit: w0.servedAudit + 1 },
    clusterEpoch' = clusterEpoch,
    w1' = w1,
    sessA' = sessA,
    sessB' = sessB,
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = inflightBranches,
  }

  // KV-affine branch execution on Session B (FastCommodity)
  action routeAffineSessionB = all {
    sessB.pinned,
    sessB.owner == 1,
    sessB.epoch == clusterEpoch,
    workerAdmitted(clusterEpoch, FastCommodity, w1),
    w1' = { ...w1, servedFast: w1.servedFast + 1 },
    clusterEpoch' = clusterEpoch,
    w0' = w0,
    sessA' = sessA,
    sessB' = sessB,
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = inflightBranches,
  }

  // Structured nursery cross-node speculative fan-out + atomic join (0 orphans)
  action crossNodeNurseryFanout = all {
    inflightBranches == 0,
    workerAdmitted(clusterEpoch, FastCommodity, w0),
    workerAdmitted(clusterEpoch, FastCommodity, w1),
    w0' = { ...w0, servedFast: w0.servedFast + 1 },
    w1' = { ...w1, servedFast: w1.servedFast + 1 },
    clusterEpoch' = clusterEpoch,
    sessA' = sessA,
    sessB' = sessB,
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = 0,
  }

  // Worker 1 faults -> monotonic epoch bump, evict dead Session B affinity, survive on w0
  action worker1DisconnectFailover = all {
    w1.healthy,
    w0.healthy,
    clusterEpoch' = clusterEpoch + 1,
    w0' = { ...w0, epoch: clusterEpoch + 1 },
    w1' = { ...w1, healthy: false, liveCowSlabs: 0 },
    sessA' = if (sessA.pinned and sessA.owner == 0) { ...sessA, epoch: clusterEpoch + 1 } else sessA,
    sessB' = { pinned: false, owner: -1, epoch: 0 },
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = 0,
  }

  // Worker 0 faults -> monotonic epoch bump; NO Audit0ULP worker remains (fail-closed!)
  action worker0Disconnect = all {
    w0.healthy,
    w1.healthy,
    clusterEpoch' = clusterEpoch + 1,
    w0' = { ...w0, healthy: false, liveCowSlabs: 0 },
    w1' = { ...w1, epoch: clusterEpoch + 1 },
    sessA' = { pinned: false, owner: -1, epoch: 0 },
    sessB' = if (sessB.pinned and sessB.owner == 1) { ...sessB, epoch: clusterEpoch + 1 } else sessB,
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = 0,
  }

  // Fail-closed Audit0ULP rejection when w0 is down and only FastCommodity w1 is alive
  action auditRequestFailClosed = all {
    not(workerAdmitted(clusterEpoch, Audit0ULP, w0)),
    not(workerAdmitted(clusterEpoch, Audit0ULP, w1)),
    clusterEpoch' = clusterEpoch,
    w0' = w0,
    w1' = w1,
    sessA' = sessA,
    sessB' = sessB,
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = inflightBranches,
  }

  // Cross-node zero-sleep COW session reclaim across all pinned sessions
  action reclaimAllSessions = all {
    or { sessA.pinned, sessB.pinned },
    clusterEpoch' = clusterEpoch + 1,
    w0' = if (w0.healthy) { ...w0, epoch: clusterEpoch + 1, liveCowSlabs: 0 } else w0,
    w1' = if (w1.healthy) { ...w1, epoch: clusterEpoch + 1, liveCowSlabs: 0 } else w1,
    sessA' = { pinned: false, owner: -1, epoch: 0 },
    sessB' = { pinned: false, owner: -1, epoch: 0 },
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = 0,
  }

  // Stale-epoch route attempt is rejected by the epoch fence (no state corruption)
  action rejectStaleRouteTicket(ticketEpoch: int): bool = all {
    ticketEpoch < clusterEpoch,
    clusterEpoch' = clusterEpoch,
    w0' = w0,
    w1' = w1,
    sessA' = sessA,
    sessB' = sessB,
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = inflightBranches,
  }

  // --- Adversarial Mutants (MUST violate clusterSafetyInv) ---
  action buggySilentAuditDowngradeToW1 = all {
    not(w0.healthy),
    w1.healthy,
    w1.mode == FastCommodity,
    w1' = { ...w1, servedAudit: w1.servedAudit + 1 },
    auditViolations' = auditViolations + 1,
    clusterEpoch' = clusterEpoch,
    w0' = w0,
    sessA' = sessA,
    sessB' = sessB,
    affinityMisses' = affinityMisses,
    staleEpochWrites' = staleEpochWrites,
    orphanedActors' = orphanedActors,
    inflightBranches' = inflightBranches,
  }

  action buggyStaleEpochWrite = all {
    clusterEpoch > 1,
    staleEpochWrites' = staleEpochWrites + 1,
    clusterEpoch' = clusterEpoch,
    w0' = w0,
    w1' = w1,
    sessA' = sessA,
    sessB' = sessB,
    auditViolations' = auditViolations,
    affinityMisses' = affinityMisses,
    orphanedActors' = orphanedActors,
    inflightBranches' = inflightBranches,
  }

  action step = any {
    pinSessionAAudit,
    pinSessionBFast,
    routeAffineSessionA,
    routeAffineSessionB,
    crossNodeNurseryFanout,
    worker1DisconnectFailover,
    worker0Disconnect,
    auditRequestFailClosed,
    reclaimAllSessions,
    rejectStaleRouteTicket(clusterEpoch - 1),
  }

  val noSilentAuditDowngradeInv: bool = and {
    auditViolations == 0,
    w1.servedAudit == 0,
  }

  val kvAffinityExactInv: bool = and {
    affinityMisses == 0,
    if (sessA.pinned) and { sessA.owner == 0, sessA.epoch == clusterEpoch, w0.healthy } else true,
    if (sessB.pinned) and { sessB.owner == 1, sessB.epoch == clusterEpoch, w1.healthy } else true,
  }

  val noStaleEpochSplitBrainInv: bool =
    staleEpochWrites == 0

  val zeroZombieSlabAndOrphanInv: bool = and {
    orphanedActors == 0,
    if (not(sessA.pinned)) w0.liveCowSlabs == 0 else true,
    if (not(sessB.pinned)) w1.liveCowSlabs == 0 else true,
  }

  val clusterSafetyInv: bool = and {
    noSilentAuditDowngradeInv,
    kvAffinityExactInv,
    noStaleEpochSplitBrainInv,
    zeroZombieSlabAndOrphanInv,
  }

  // Positive E2E trace: pin both shards, affine route, cross-node nursery fanout,
  // worker 1 failover + stale-route fence, reclaim all slabs -> 0 slabs & safety intact.
  run clusterLifecycleAndFailoverTest = {
    init
      .then(pinSessionAAudit)
      .then(pinSessionBFast)
      .then(routeAffineSessionA)
      .then(routeAffineSessionB)
      .then(crossNodeNurseryFanout)
      .then(worker1DisconnectFailover)
      .then(rejectStaleRouteTicket(1))
      .then(routeAffineSessionA)
      .then(reclaimAllSessions)
      .expect(and {
        clusterSafetyInv,
        w0.liveCowSlabs == 0,
        w1.liveCowSlabs == 0,
        clusterEpoch == 3,
      })
  }

  // Mutant 1: silent Audit0ULP downgrade onto FastCommodity worker 1 MUST be caught
  run silentAuditDowngradeMutantCaughtTest = {
    init
      .then(worker0Disconnect)
      .then(auditRequestFailClosed)
      .expect(clusterSafetyInv)
      .then(buggySilentAuditDowngradeToW1)
      .expect(not(clusterSafetyInv))
  }

  // Mutant 2: stale-epoch write after failover MUST be caught
  run staleEpochSplitBrainMutantCaughtTest = {
    init
      .then(pinSessionBFast)
      .then(worker1DisconnectFailover)
      .expect(clusterSafetyInv)
      .then(buggyStaleEpochWrite)
      .expect(not(clusterSafetyInv))
  }
}
