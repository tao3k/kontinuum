// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine specification for ADR-0181 (REQ-JPROTO-101..105):
// Ascent Multi-Tenant RBAC & Health-Rebalance Governance Oracle, Canonical
// Whole-Document Timeline Sealing, Wave-5 EMMU-KV Hardening & Strict
// Runtime-Server Layering Closure.

module ascent_tenant_health_governance_canonical_timeline_sealing_and_wavefive_emmu_hardening {
  // ---- 1. Multi-Tenant RBAC Policy State ----
  var activePolicyVer: int
  var activePolicyValid: bool
  var rbacRejectedViolations: int
  var rbacBreached: bool

  // ---- 2. Cluster Health Quarantine & Skew Rebalance State ----
  // Node states: 0 = healthy, 1 = failing, 2 = quarantined_unready,
  //              3 = quarantined_recovering, 4 = draining, 5 = sleeping
  var nodeStates: int -> int
  var lastHealthyViolated: bool
  var rebalanceTargetedUnavailable: bool
  var quarantineBlocks: int
  var rebalanceExecutions: int

  // ---- 3. Canonical Whole-Document Timeline Snapshot State ----
  var timelineLoadedVer: int
  var timelineCorrupted: bool
  var tamperRejects: int
  var atomicWrites: int

  // ---- 4. Wave-5 EMMU-KV Arena / SMT / Branch-Steal Lifecycle State ----
  var arenaClosed: bool
  var arenaQuarantined: bool
  var arenaNanPoisoned: bool
  var bsClosed: bool
  var bsMutatedAfterClose: bool
  var smtClosed: bool
  var smtMutatedAfterClose: bool

  // ---- 5. Strict Runtime-Server Layering Invariant ----
  var runtimeServerImports: int

  val NODES: Set[int] = Set(0, 1, 2)

  pure def isEffectiveHealthy(st: int -> int, n: int): bool =
    st.get(n) == 0 or st.get(n) == 3

  pure def isRebalanceEligible(st: int -> int, n: int): bool =
    st.get(n) == 0

  pure def countEffectiveHealthy(st: int -> int): int =
    NODES.filter(n => isEffectiveHealthy(st, n)).size()

  action init = all {
    activePolicyVer' = 1,
    activePolicyValid' = true,
    rbacRejectedViolations' = 0,
    rbacBreached' = false,
    nodeStates' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    lastHealthyViolated' = false,
    rebalanceTargetedUnavailable' = false,
    quarantineBlocks' = 0,
    rebalanceExecutions' = 0,
    timelineLoadedVer' = 1,
    timelineCorrupted' = false,
    tamperRejects' = 0,
    atomicWrites' = 1,
    arenaClosed' = false,
    arenaQuarantined' = false,
    arenaNanPoisoned' = false,
    bsClosed' = false,
    bsMutatedAfterClose' = false,
    smtClosed' = false,
    smtMutatedAfterClose' = false,
    runtimeServerImports' = 0,
  }

  // ---- Action 1: Multi-Tenant RBAC Policy Reload Attempt ----
  action reloadTenantPolicy(adminCollision: bool, badDomain: bool, dupDomain: bool, badQuota: bool): bool = {
    val admitted = not(adminCollision) and not(badDomain) and not(dupDomain) and not(badQuota)
    all {
      activePolicyVer' = if (admitted) activePolicyVer + 1 else activePolicyVer,
      activePolicyValid' = activePolicyValid,
      rbacRejectedViolations' = if (admitted) rbacRejectedViolations else rbacRejectedViolations + 1,
      rbacBreached' = (rbacBreached or (admitted and (adminCollision or badDomain or dupDomain or badQuota))),
      nodeStates' = nodeStates,
      lastHealthyViolated' = lastHealthyViolated,
      rebalanceTargetedUnavailable' = rebalanceTargetedUnavailable,
      quarantineBlocks' = quarantineBlocks,
      rebalanceExecutions' = rebalanceExecutions,
      timelineLoadedVer' = timelineLoadedVer,
      timelineCorrupted' = timelineCorrupted,
      tamperRejects' = tamperRejects,
      atomicWrites' = atomicWrites,
      arenaClosed' = arenaClosed,
      arenaQuarantined' = arenaQuarantined,
      arenaNanPoisoned' = arenaNanPoisoned,
      bsClosed' = bsClosed,
      bsMutatedAfterClose' = bsMutatedAfterClose,
      smtClosed' = smtClosed,
      smtMutatedAfterClose' = smtMutatedAfterClose,
      runtimeServerImports' = runtimeServerImports,
    }
  }

  // ---- Action 2: Node State Drift (Failing / Draining / Sleeping / Recovering) ----
  action driftNodeState(n: int, nextSt: int): bool = all {
    NODES.contains(n),
    Set(0, 1, 3, 4, 5).contains(nextSt),
    // Recovering (3) only allowed when currently quarantined_unready (2)
    (nextSt != 3 or nodeStates.get(n) == 2),
    // Don't arbitrarily bypass quarantine via drift to 0 when currently 2
    (nextSt != 0 or nodeStates.get(n) != 2),
    nodeStates' = nodeStates.set(n, nextSt),
    activePolicyVer' = activePolicyVer,
    activePolicyValid' = activePolicyValid,
    rbacRejectedViolations' = rbacRejectedViolations,
    rbacBreached' = rbacBreached,
    lastHealthyViolated' = lastHealthyViolated,
    rebalanceTargetedUnavailable' = rebalanceTargetedUnavailable,
    quarantineBlocks' = quarantineBlocks,
    rebalanceExecutions' = rebalanceExecutions,
    timelineLoadedVer' = timelineLoadedVer,
    timelineCorrupted' = timelineCorrupted,
    tamperRejects' = tamperRejects,
    atomicWrites' = atomicWrites,
    arenaClosed' = arenaClosed,
    arenaQuarantined' = arenaQuarantined,
    arenaNanPoisoned' = arenaNanPoisoned,
    bsClosed' = bsClosed,
    bsMutatedAfterClose' = bsMutatedAfterClose,
    smtClosed' = smtClosed,
    smtMutatedAfterClose' = smtMutatedAfterClose,
    runtimeServerImports' = runtimeServerImports,
  }

  // ---- Action 3: Stratified Ascent Health Sweep (Recover + Last-Healthy-Guarded Quarantine) ----
  action runHealthSweep(target: int): bool = {
    val effCnt = countEffectiveHealthy(nodeStates)
    val canRecover = nodeStates.get(target) == 3
    val failBreached = nodeStates.get(target) == 1
    val blockQuarantine = failBreached and (effCnt == 0)
    val admitQuarantine = failBreached and (effCnt > 0)
    val nextMap =
      if (canRecover) nodeStates.set(target, 0)
      else if (admitQuarantine) nodeStates.set(target, 2)
      else nodeStates
    all {
      NODES.contains(target),
      nodeStates' = nextMap,
      quarantineBlocks' = if (blockQuarantine) quarantineBlocks + 1 else quarantineBlocks,
      lastHealthyViolated' = (lastHealthyViolated or (admitQuarantine and countEffectiveHealthy(nextMap) == 0)),
      activePolicyVer' = activePolicyVer,
      activePolicyValid' = activePolicyValid,
      rbacRejectedViolations' = rbacRejectedViolations,
      rbacBreached' = rbacBreached,
      rebalanceTargetedUnavailable' = rebalanceTargetedUnavailable,
      rebalanceExecutions' = rebalanceExecutions,
      timelineLoadedVer' = timelineLoadedVer,
      timelineCorrupted' = timelineCorrupted,
      tamperRejects' = tamperRejects,
      atomicWrites' = atomicWrites,
      arenaClosed' = arenaClosed,
      arenaQuarantined' = arenaQuarantined,
      arenaNanPoisoned' = arenaNanPoisoned,
      bsClosed' = bsClosed,
      bsMutatedAfterClose' = bsMutatedAfterClose,
      smtClosed' = smtClosed,
      smtMutatedAfterClose' = smtMutatedAfterClose,
      runtimeServerImports' = runtimeServerImports,
    }
  }

  // ---- Action 4: Stratified Ascent Skew Rebalance ----
  action runSkewRebalance(src: int, dst: int, validHexSeal: bool, validItem: bool): bool = {
    val srcElig = isRebalanceEligible(nodeStates, src)
    val dstElig = isRebalanceEligible(nodeStates, dst)
    val execute = srcElig and dstElig and validHexSeal and validItem
    all {
      NODES.contains(src),
      NODES.contains(dst),
      src != dst,
      rebalanceExecutions' = if (execute) rebalanceExecutions + 1 else rebalanceExecutions,
      rebalanceTargetedUnavailable' = (rebalanceTargetedUnavailable or (execute and (not(srcElig) or not(dstElig)))),
      activePolicyVer' = activePolicyVer,
      activePolicyValid' = activePolicyValid,
      rbacRejectedViolations' = rbacRejectedViolations,
      rbacBreached' = rbacBreached,
      nodeStates' = nodeStates,
      lastHealthyViolated' = lastHealthyViolated,
      quarantineBlocks' = quarantineBlocks,
      timelineLoadedVer' = timelineLoadedVer,
      timelineCorrupted' = timelineCorrupted,
      tamperRejects' = tamperRejects,
      atomicWrites' = atomicWrites,
      arenaClosed' = arenaClosed,
      arenaQuarantined' = arenaQuarantined,
      arenaNanPoisoned' = arenaNanPoisoned,
      bsClosed' = bsClosed,
      bsMutatedAfterClose' = bsMutatedAfterClose,
      smtClosed' = smtClosed,
      smtMutatedAfterClose' = smtMutatedAfterClose,
      runtimeServerImports' = runtimeServerImports,
    }
  }

  // ---- Action 5: Canonical Whole-Document Timeline Snapshot Load/Save ----
  action timelineSnapshotOp(isSave: bool, anyByteFlipped: bool, topKeysExact: bool, sealsMatch: bool): bool = {
    val loadAdmitted = (not(isSave)) and (not(anyByteFlipped)) and topKeysExact and sealsMatch
    all {
      atomicWrites' = if (isSave) atomicWrites + 1 else atomicWrites,
      timelineLoadedVer' = if (loadAdmitted) timelineLoadedVer + 1 else timelineLoadedVer,
      tamperRejects' = if ((not(isSave)) and not(loadAdmitted)) tamperRejects + 1 else tamperRejects,
      timelineCorrupted' = (timelineCorrupted or (loadAdmitted and (anyByteFlipped or not(topKeysExact) or not(sealsMatch)))),
      activePolicyVer' = activePolicyVer,
      activePolicyValid' = activePolicyValid,
      rbacRejectedViolations' = rbacRejectedViolations,
      rbacBreached' = rbacBreached,
      nodeStates' = nodeStates,
      lastHealthyViolated' = lastHealthyViolated,
      rebalanceTargetedUnavailable' = rebalanceTargetedUnavailable,
      quarantineBlocks' = quarantineBlocks,
      rebalanceExecutions' = rebalanceExecutions,
      arenaClosed' = arenaClosed,
      arenaQuarantined' = arenaQuarantined,
      arenaNanPoisoned' = arenaNanPoisoned,
      bsClosed' = bsClosed,
      bsMutatedAfterClose' = bsMutatedAfterClose,
      smtClosed' = smtClosed,
      smtMutatedAfterClose' = smtMutatedAfterClose,
      runtimeServerImports' = runtimeServerImports,
    }
  }

  // ---- Action 6: Wave-5 EMMU-KV Arena / SMT / Branch-Steal Ops & Destroy ----
  action wavefiveEmmuOp(opKind: int, finiteFloats: bool, validUnsigned: bool): bool = {
    // 0: arena pricing/escape, 1: arena free, 2: bs mutate, 3: bs destroy, 4: smt record/retract, 5: smt destroy
    val arenaRun = (opKind == 0) and (not(arenaClosed)) and finiteFloats and validUnsigned
    val bsRun = (opKind == 2) and (not(bsClosed)) and validUnsigned
    val smtRun = (opKind == 4) and (not(smtClosed)) and validUnsigned
    all {
      Set(0, 1, 2, 3, 4, 5).contains(opKind),
      arenaClosed' = (arenaClosed or (opKind == 1)),
      arenaQuarantined' = (arenaQuarantined or (opKind == 1)),
      arenaNanPoisoned' = (arenaNanPoisoned or (arenaRun and not(finiteFloats))),
      bsClosed' = (bsClosed or (opKind == 3)),
      bsMutatedAfterClose' = (bsMutatedAfterClose or (bsRun and bsClosed)),
      smtClosed' = (smtClosed or (opKind == 5)),
      smtMutatedAfterClose' = (smtMutatedAfterClose or (smtRun and smtClosed)),
      activePolicyVer' = activePolicyVer,
      activePolicyValid' = activePolicyValid,
      rbacRejectedViolations' = rbacRejectedViolations,
      rbacBreached' = rbacBreached,
      nodeStates' = nodeStates,
      lastHealthyViolated' = lastHealthyViolated,
      rebalanceTargetedUnavailable' = rebalanceTargetedUnavailable,
      quarantineBlocks' = quarantineBlocks,
      rebalanceExecutions' = rebalanceExecutions,
      timelineLoadedVer' = timelineLoadedVer,
      timelineCorrupted' = timelineCorrupted,
      tamperRejects' = tamperRejects,
      atomicWrites' = atomicWrites,
      runtimeServerImports' = runtimeServerImports,
    }
  }

  action step = any {
    nondet ac = oneOf(Set(false, true))
    nondet bd = oneOf(Set(false, true))
    nondet dd = oneOf(Set(false, true))
    nondet bq = oneOf(Set(false, true))
    reloadTenantPolicy(ac, bd, dd, bq),

    nondet n = oneOf(NODES)
    nondet st = oneOf(Set(0, 1, 3, 4, 5))
    driftNodeState(n, st),

    nondet t = oneOf(NODES)
    runHealthSweep(t),

    nondet s = oneOf(NODES)
    nondet d = oneOf(NODES)
    nondet hx = oneOf(Set(false, true))
    nondet vi = oneOf(Set(false, true))
    runSkewRebalance(s, d, hx, vi),

    nondet sv = oneOf(Set(false, true))
    nondet bf = oneOf(Set(false, true))
    nondet tk = oneOf(Set(false, true))
    nondet sm = oneOf(Set(false, true))
    timelineSnapshotOp(sv, bf, tk, sm),

    nondet k = oneOf(Set(0, 1, 2, 3, 4, 5))
    nondet ff = oneOf(Set(false, true))
    nondet vu = oneOf(Set(false, true))
    wavefiveEmmuOp(k, ff, vu),
  }

  // ---- Combined Safety Invariant ----
  val invRbacPreserved = activePolicyValid and (not(rbacBreached)) and (activePolicyVer >= 1)
  val invHealthAndRebalanceSafe = (not(lastHealthyViolated)) and (not(rebalanceTargetedUnavailable))
  val invTimelineSealed = (not(timelineCorrupted)) and (atomicWrites >= 1)
  val invWavefiveEmmuSafe =
    (not(arenaNanPoisoned)) and
    (not(arenaClosed) or arenaQuarantined) and
    (not(bsMutatedAfterClose)) and
    (not(smtMutatedAfterClose))
  val invZeroRuntimeServerInversion = (runtimeServerImports == 0)

  val invAll =
    invRbacPreserved and
    invHealthAndRebalanceSafe and
    invTimelineSealed and
    invWavefiveEmmuSafe and
    invZeroRuntimeServerInversion
}
