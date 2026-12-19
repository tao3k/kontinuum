// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Abstract Protocol Model: Cost-Aware Inference State-Placement Routing
// (`dev/proofs/quint/transactional-plan-rollback/state_placement_routing.qnt`).
//
// Models 3 cluster nodes (n1: Audit0ULP with warm KV, n2: Audit0ULP cold,
// n3: FastCommodity warm/idle) under varying queue depth & prefill cost,
// verifying:
//   - Fail-closed Audit0ULP custody (n3 NEVER selected under Audit0ULP)
//   - Cost-aware dominance (affinity wins when light queue; spill to n2 when n1 congested)
//   - Stale-epoch / unhealthy exclusion
// Plus 2 adversarial negative-control mutants.

module state_placement_routing {
  pure val NODES = Set(1, 2, 3)

  var clusterEpoch: int
  var healthy: int -> bool
  var nodeEpoch: int -> int
  var isAudit: int -> bool
  var hasWarmKv: int -> bool
  var queueWaitMs: int -> int
  var lastChosen: int
  var lastRequireAudit: bool
  var lastChosenCost: int
  var lastBestAdmittedCost: int
  var decisions: int

  pure val COLD_PREFILL_MS = 120

  def estCost(n: int): int =
    queueWaitMs.get(n) + (if (hasWarmKv.get(n)) 0 else COLD_PREFILL_MS)

  def admitted(n: int, reqAudit: bool): bool =
    healthy.get(n) and
    nodeEpoch.get(n) == clusterEpoch and
    (not(reqAudit) or isAudit.get(n))

  action init = all {
    clusterEpoch' = 1,
    healthy' = Map(1 -> true, 2 -> true, 3 -> true),
    nodeEpoch' = Map(1 -> 1, 2 -> 1, 3 -> 1),
    isAudit' = Map(1 -> true, 2 -> true, 3 -> false),
    hasWarmKv' = Map(1 -> true, 2 -> false, 3 -> true),
    queueWaitMs' = Map(1 -> 20, 2 -> 0, 3 -> 0),
    lastChosen' = 0,
    lastRequireAudit' = true,
    lastChosenCost' = 0,
    lastBestAdmittedCost' = 0,
    decisions' = 0,
  }

  action placeRequest(reqAudit: bool): bool = {
    val elig = NODES.filter(n => admitted(n, reqAudit))
    all {
      elig.size() > 0,
      val bestCost = elig.fold(999999, (acc, n) => if (estCost(n) < acc) estCost(n) else acc)
      val bestNodes = elig.filter(n => estCost(n) == bestCost)
      nondet chosen = oneOf(bestNodes)
      all {
        lastChosen' = chosen,
        lastRequireAudit' = reqAudit,
        lastChosenCost' = estCost(chosen),
        lastBestAdmittedCost' = bestCost,
        decisions' = decisions + 1,
        clusterEpoch' = clusterEpoch,
        healthy' = healthy,
        nodeEpoch' = nodeEpoch,
        isAudit' = isAudit,
        hasWarmKv' = hasWarmKv,
        queueWaitMs' = queueWaitMs,
      }
    }
  }

  action updateQueue(n: int, qms: int): bool = all {
    n.in(NODES),
    qms >= 0,
    qms <= 300,
    queueWaitMs' = queueWaitMs.set(n, qms),
    clusterEpoch' = clusterEpoch,
    healthy' = healthy,
    nodeEpoch' = nodeEpoch,
    isAudit' = isAudit,
    hasWarmKv' = hasWarmKv,
    lastChosen' = lastChosen,
    lastRequireAudit' = lastRequireAudit,
    lastChosenCost' = lastChosenCost,
    lastBestAdmittedCost' = lastBestAdmittedCost,
    decisions' = decisions,
  }

  action crashNode(n: int): bool = all {
    n.in(NODES),
    healthy.get(n),
    val newEp = clusterEpoch + 1
    all {
      clusterEpoch' = newEp,
      healthy' = healthy.set(n, false),
      nodeEpoch' = NODES.mapBy(k => if (k != n and healthy.get(k)) newEp else nodeEpoch.get(k)),
      isAudit' = isAudit,
      hasWarmKv' = hasWarmKv,
      queueWaitMs' = queueWaitMs,
      lastChosen' = lastChosen,
      lastRequireAudit' = lastRequireAudit,
      lastChosenCost' = lastChosenCost,
      lastBestAdmittedCost' = lastBestAdmittedCost,
      decisions' = decisions,
    }
  }

  action step = any {
    nondet reqA = oneOf(Set(true, false))
    placeRequest(reqA),
    nondet n = oneOf(NODES)
    nondet q = oneOf(Set(0, 20, 80, 180, 260))
    updateQueue(n, q),
    nondet d = oneOf(Set(1, 2))
    crashNode(d),
  }

  val invAuditCustodyPreserved: bool =
    (decisions == 0) or (not(lastRequireAudit) or isAudit.get(lastChosen))

  val invCostOptimalOverAdmitted: bool =
    (decisions == 0) or (lastChosenCost == lastBestAdmittedCost)

  val invAll: bool = all {
    invAuditCustodyPreserved,
    invCostOptimalOverAdmitted,
  }

  // Mutant 1: pick FastCommodity node 3 (0 queue, warm KV) under Audit0ULP!
  action buggyPickFastUnderAudit: bool = all {
    lastChosen' = 3,
    lastRequireAudit' = true,
    lastChosenCost' = 0,
    lastBestAdmittedCost' = 20,
    decisions' = decisions + 1,
    clusterEpoch' = clusterEpoch,
    healthy' = healthy,
    nodeEpoch' = nodeEpoch,
    isAudit' = isAudit,
    hasWarmKv' = hasWarmKv,
    queueWaitMs' = queueWaitMs,
  }

  // Mutant 2: blind KV-affinity pinning to congested n1 (q=200 > cold=120)
  action buggyBlindAffinityWhenCongested: bool = all {
    queueWaitMs.get(1) > COLD_PREFILL_MS,
    queueWaitMs.get(2) == 0,
    lastChosen' = 1,
    lastRequireAudit' = true,
    lastChosenCost' = estCost(1),
    lastBestAdmittedCost' = estCost(2),
    decisions' = decisions + 1,
    clusterEpoch' = clusterEpoch,
    healthy' = healthy,
    nodeEpoch' = nodeEpoch,
    isAudit' = isAudit,
    hasWarmKv' = hasWarmKv,
    queueWaitMs' = queueWaitMs,
  }

  run affinityWinsLightQueueAndSpillsWhenCongestedTest =
    init
    // Light queue on n1 (20ms) vs cold n2 (120ms) -> picks n1 (cost=20), excludes fast n3!
    .then(placeRequest(true))
    .then(all {
      assert(lastChosen == 1 and lastChosenCost == 20 and invAll),
      updateQueue(1, 200),
    })
    // Congested n1 (200ms) vs cold idle n2 (120ms) -> spills cleanly to n2 (cost=120)!
    .then(placeRequest(true))
    .expect(lastChosen == 2 and lastChosenCost == 120 and invAll)

  run mutantFastUnderAuditCaughtTest =
    init
    .then(buggyPickFastUnderAudit)
    .expect(not(invAuditCustodyPreserved))

  run mutantBlindAffinityCaughtTest =
    init
    .then(updateQueue(1, 200))
    .then(buggyBlindAffinityWhenCongested)
    .expect(not(invCostOptimalOverAdmitted))
}
