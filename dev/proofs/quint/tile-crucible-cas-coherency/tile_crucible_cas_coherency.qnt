// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Unified Formal Stateful Protocol Specification for `Kernel.tile-crucible` x
// `Runtime.evolution` x `Server.http-plane`:
//   Stage A/B — Dual-Tier FunFlow Formal CAS & Algebraic Premise Bridge:
//     1. Asymmetric Stage-A FunFlow Proof Digest (`proofFp` depends ONLY on
//        `(proofRev, toolVer)`, strictly decoupled from `workloadRev` / test edits)
//     2. L1 `Std.Cache` (`TileFormalL1CacheDomain.`) Causal-Epoch Fencing &
//        Bounded Conservation (zero stale-epoch resurrection after `invalidateEpoch`)
//     3. L2 Crash-Atomic Disk Receipt Store (`.tmp.<nonce>` staging + atomic
//        `rename-file`; crashes mid-write never expose torn receipts)
//     4. Stage-B Pure-Scheme Algebraic Premise Bridge (blocks unsound DPS aliasing
//        or SRAM overflow even when Stage-A hits L1/L2 CAS!)
//     5. Certified `Profiles.platforms` Tier-2 `DynamicConfig` Synthesis
//   Stage D — Zero-Downtime Turn-Quiescent Online Serving Hot-Swap (`128B still` fence):
//     6. Multi-Wave Concurrent HTTP/SSE Turn Pinning (`pinnedWaves` map `waveId -> epoch`;
//        `midTurnTears == 0`, active catalog never mutates while `pinnedWaves != emptyset`)
//     7. `<think>` Span & Staged Speculative Tool Close Firewall (premature turn close
//        blocked while `thinkOpen == true`; boundary promotion deferred until quiescent)
//     8. Shadow `expectedBaseGen` CAS Conflict & Host-Jitter (`<= 15%`) Firewall
//     9. Zero Weight Reloads (`weightReloads == 0`) & O(1) Monotonic Non-Resurrecting
//        Rollback (`servingEpoch > prevServingEpoch`, zero invalidated-proof ABA).

module tile_crucible_cas_coherency {

  type L1Entry = {
    fp: int,
    epoch: int
  }

  type L2Receipt = {
    fp: int,
    statusOk: bool,
    atomicCommitted: bool
  }

  type StagedCatalog = {
    present: bool,
    proofFp: int,
    workloadRev: int,
    baseGen: int
  }

  pure val L1_CAP = 4
  pure val MAX_JITTER_PCT = 15

  // Asymmetric fingerprint equation: hashes ONLY (proofRev, toolVer) — never workloadRev!
  pure def computeProofFp(pRev: int, tVer: int): int =
    pRev * 1000 + tVer

  // ── Stage-A/B Dual-Tier CAS State ─────────────────────────────────────────
  var proofRev: int
  var toolVer: int
  var workloadRev: int
  var activeProofFp: int

  var l1EpochFence: int
  var l1Entries: int -> L1Entry

  var l2Committed: int -> L2Receipt
  var l2StagingTmpFp: int
  var l2StagingActive: bool

  var proverRunsOnCurrentFp: int
  var lastCasTier: str
  var candidateSramOk: bool
  var candidateDpsDisjoint: bool
  var lastPremiseBridgeOk: bool
  var lastSweepAdmitted: bool

  var platformPromoted: bool
  var promotedProofFp: int
  var promotedWorkloadRev: int

  // ── Stage-D Turn-Quiescent Online HTTP/SSE Serving State ──────────────────
  var servingEpoch: int
  var prevServingEpoch: int
  var servingGen: int
  var servingProofFp: int
  var priorValidEpochExists: bool
  var priorValidProofFp: int

  // Concurrent in-flight HTTP/SSE request waves: `waveId -> pinnedServingEpoch`
  var pinnedWaves: int -> int
  var thinkOpen: bool
  var stagedTools: int

  // Single shadow staged slot awaiting quiescent turn boundary
  var stagedPending: StagedCatalog
  var lastSwapOutcome: str
  var lastObservedJitterPct: int
  var weightReloads: int
  var midTurnTears: int

  pure def isQuiescent(waves: int -> int, thOpen: bool, tools: int): bool =
    waves.keys().size() == 0 and not(thOpen) and tools == 0

  // ── 10 Core Safety Invariants (`invAll`) ──────────────────────────────────

  // Invariant 1: Stage-A `activeProofFp` is strictly a pure function of `(proofRev, toolVer)`
  // and never drifts or becomes coupled to `workloadRev`.
  val invAsymmetricTestIsolation =
    activeProofFp == computeProofFp(proofRev, toolVer) and
    proverRunsOnCurrentFp <= 1

  // Invariant 2: Whenever `lastSweepAdmitted` holds, `activeProofFp` MUST have a valid
  // receipt in L1 (at `>= l1EpochFence`) or L2 (`statusOk and atomicCommitted`).
  val invProofMutationForcesReverify =
    lastSweepAdmitted implies (
      (l1Entries.keys().contains(activeProofFp) and
       l1Entries.get(activeProofFp).epoch >= l1EpochFence) or
      (l2Committed.keys().contains(activeProofFp) and
       l2Committed.get(activeProofFp).statusOk and
       l2Committed.get(activeProofFp).atomicCommitted)
    )

  // Invariant 3: Monotonic L1 `Std.Cache` causal-epoch fence & bounded capacity.
  val invEpochFenceMonotonicNoStaleL1 =
    l1Entries.keys().size() <= L1_CAP and
    l1Entries.keys().forall(fp =>
      l1Entries.get(fp).fp == fp and
      l1Entries.get(fp).epoch >= l1EpochFence)

  // Invariant 4: L2 disk store never exposes torn or uncommitted `.tmp` files.
  val invCrashAtomicL2NoTornReceipt =
    l2Committed.keys().forall(fp =>
      l2Committed.get(fp).fp == fp and
      l2Committed.get(fp).statusOk and
      l2Committed.get(fp).atomicCommitted)

  // Invariant 5: Stage-B Algebraic Premise Bridge is fail-closed even on L1/L2 CAS hits.
  val invStageBPremiseBridgeFailClosed =
    lastSweepAdmitted implies (
      lastPremiseBridgeOk and candidateSramOk and candidateDpsDisjoint
    )

  // Invariant 6: `Profiles.platforms` machine promotion is strictly certified against
  // the current admitted formal proof fingerprint.
  val invPlatformPromotionCertified =
    platformPromoted implies (
      lastSweepAdmitted and promotedProofFp == activeProofFp
    )

  // Invariant 7: Every concurrent in-flight HTTP/SSE wave sees its exact pinned
  // `servingEpoch` with ZERO mid-turn catalog tears (`midTurnTears == 0`).
  val invPinnedWaveZeroMidTurnTear =
    midTurnTears == 0 and
    pinnedWaves.keys().forall(wid => pinnedWaves.get(wid) == servingEpoch)

  // Invariant 8: `<think>` & speculative tool-staging firewall — neither an open
  // `<think>` block nor staged tools can exist without >= 1 active serving wave,
  // and staged shadow catalogs never commit before full quiescence.
  val invThinkAndToolCloseFirewall =
    ((thinkOpen or stagedTools > 0) implies (pinnedWaves.keys().size() >= 1)) and
    (stagedPending.present implies not(isQuiescent(pinnedWaves, thinkOpen, stagedTools)))

  // Invariant 9: Shadow `expectedBaseGen` CAS & host-jitter (`<= 15%`) admission gate —
  // any staged or committed swap was admitted under `lastObservedJitterPct <= 15`
  // and matching base generation.
  val invShadowBaseGenAndJitterGate =
    ((lastSwapOutcome == "committed-quiescent" or
      lastSwapOutcome == "staged-for-quiescent-boundary")
     implies (lastObservedJitterPct <= MAX_JITTER_PCT)) and
    (stagedPending.present implies (
      stagedPending.baseGen == servingGen and
      stagedPending.proofFp == activeProofFp
    ))

  // Invariant 10: Zero weight reloads (`weightReloads == 0`), strictly monotonic
  // serving epoch across commits & rollbacks, and non-resurrecting certified rollback.
  val invZeroWeightReloadMonotonicRollback =
    weightReloads == 0 and
    servingEpoch >= 1 and
    servingEpoch > prevServingEpoch and
    servingGen >= 1 and
    ((servingEpoch > 1) implies (
      l2Committed.keys().contains(servingProofFp) and
      l2Committed.get(servingProofFp).statusOk
    ))

  val invAll = all {
    invAsymmetricTestIsolation,
    invProofMutationForcesReverify,
    invEpochFenceMonotonicNoStaleL1,
    invCrashAtomicL2NoTornReceipt,
    invStageBPremiseBridgeFailClosed,
    invPlatformPromotionCertified,
    invPinnedWaveZeroMidTurnTear,
    invThinkAndToolCloseFirewall,
    invShadowBaseGenAndJitterGate,
    invZeroWeightReloadMonotonicRollback
  }

  // ── Initial State ─────────────────────────────────────────────────────────

  action init = all {
    proofRev' = 1,
    toolVer' = 436,
    workloadRev' = 1,
    activeProofFp' = computeProofFp(1, 436),
    l1EpochFence' = 0,
    l1Entries' = Map(),
    l2Committed' = Map(),
    l2StagingTmpFp' = 0,
    l2StagingActive' = false,
    proverRunsOnCurrentFp' = 0,
    lastCasTier' = "uninitialized",
    candidateSramOk' = true,
    candidateDpsDisjoint' = true,
    lastPremiseBridgeOk' = true,
    lastSweepAdmitted' = false,
    platformPromoted' = false,
    promotedProofFp' = 0,
    promotedWorkloadRev' = 0,
    servingEpoch' = 1,
    prevServingEpoch' = 0,
    servingGen' = 1,
    servingProofFp' = computeProofFp(1, 436),
    priorValidEpochExists' = false,
    priorValidProofFp' = 0,
    pinnedWaves' = Map(),
    thinkOpen' = false,
    stagedTools' = 0,
    stagedPending' = { present: false, proofFp: 0, workloadRev: 0, baseGen: 0 },
    lastSwapOutcome' = "boot-baseline",
    lastObservedJitterPct' = 0,
    weightReloads' = 0,
    midTurnTears' = 0
  }

  pure def insertBoundedL1(m: int -> L1Entry, fp: int, ep: int): (int -> L1Entry) =
    if (m.keys().contains(fp) or m.keys().size() < L1_CAP) {
      m.put(fp, { fp: fp, epoch: ep })
    } else {
      Map().put(fp, { fp: fp, epoch: ep })
    }

  // Action 1: Mutate schedule / batch / LLM JSON test axes WITHOUT touching `.lean`/`.qnt`!
  action mutateWorkloadOrSchedule(sramOk: bool, dpsOk: bool): bool = all {
    workloadRev' = workloadRev + 1,
    proofRev' = proofRev,
    toolVer' = toolVer,
    activeProofFp' = activeProofFp,
    l1EpochFence' = l1EpochFence,
    l1Entries' = l1Entries,
    l2Committed' = l2Committed,
    l2StagingTmpFp' = l2StagingTmpFp,
    l2StagingActive' = l2StagingActive,
    proverRunsOnCurrentFp' = proverRunsOnCurrentFp,
    lastCasTier' = lastCasTier,
    candidateSramOk' = sramOk,
    candidateDpsDisjoint' = dpsOk,
    lastPremiseBridgeOk' = (sramOk and dpsOk),
    lastSweepAdmitted' = false,
    platformPromoted' = false,
    promotedProofFp' = promotedProofFp,
    promotedWorkloadRev' = promotedWorkloadRev,
    servingEpoch' = servingEpoch,
    prevServingEpoch' = prevServingEpoch,
    servingGen' = servingGen,
    servingProofFp' = servingProofFp,
    priorValidEpochExists' = priorValidEpochExists,
    priorValidProofFp' = priorValidProofFp,
    pinnedWaves' = pinnedWaves,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    stagedPending' = stagedPending,
    lastSwapOutcome' = lastSwapOutcome,
    lastObservedJitterPct' = lastObservedJitterPct,
    weightReloads' = weightReloads,
    midTurnTears' = midTurnTears
  }

  // Action 2: Edit a `.lean` or `.qnt` formal proof file (forces fresh `activeProofFp`
  // and drops any uncertified pending shadow catalog!).
  action mutateFormalProofFile = {
    val nextRev = proofRev + 1
    val nextFp = computeProofFp(nextRev, toolVer)
    all {
      proofRev' = nextRev,
      toolVer' = toolVer,
      workloadRev' = workloadRev,
      activeProofFp' = nextFp,
      l1EpochFence' = l1EpochFence,
      l1Entries' = l1Entries,
      l2Committed' = l2Committed,
      l2StagingTmpFp' = 0,
      l2StagingActive' = false,
      proverRunsOnCurrentFp' = 0,
      lastCasTier' = "cold-pending",
      candidateSramOk' = candidateSramOk,
      candidateDpsDisjoint' = candidateDpsDisjoint,
      lastPremiseBridgeOk' = lastPremiseBridgeOk,
      lastSweepAdmitted' = false,
      platformPromoted' = false,
      promotedProofFp' = promotedProofFp,
      promotedWorkloadRev' = promotedWorkloadRev,
      servingEpoch' = servingEpoch,
      prevServingEpoch' = prevServingEpoch,
      servingGen' = servingGen,
      servingProofFp' = servingProofFp,
      priorValidEpochExists' = priorValidEpochExists,
      priorValidProofFp' = priorValidProofFp,
      pinnedWaves' = pinnedWaves,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      stagedPending' = { present: false, proofFp: 0, workloadRev: 0, baseGen: 0 },
      lastSwapOutcome' = "proof-invalidated-pending",
      lastObservedJitterPct' = lastObservedJitterPct,
      weightReloads' = weightReloads,
      midTurnTears' = midTurnTears
    }
  }

  // Action 3: Advance L1 `Std.Cache` causal-epoch fence.
  action invalidateL1EpochFence = {
    val nextFence = l1EpochFence + 1
    val surviving = l1Entries.keys().filter(k => l1Entries.get(k).epoch >= nextFence)
    all {
      l1EpochFence' = nextFence,
      l1Entries' = surviving.mapBy(k => l1Entries.get(k)),
      proofRev' = proofRev,
      toolVer' = toolVer,
      workloadRev' = workloadRev,
      activeProofFp' = activeProofFp,
      l2Committed' = l2Committed,
      l2StagingTmpFp' = l2StagingTmpFp,
      l2StagingActive' = l2StagingActive,
      proverRunsOnCurrentFp' = proverRunsOnCurrentFp,
      lastCasTier' = lastCasTier,
      candidateSramOk' = candidateSramOk,
      candidateDpsDisjoint' = candidateDpsDisjoint,
      lastPremiseBridgeOk' = lastPremiseBridgeOk,
      lastSweepAdmitted' = (lastSweepAdmitted and l2Committed.keys().contains(activeProofFp)),
      platformPromoted' = (platformPromoted and l2Committed.keys().contains(activeProofFp)),
      promotedProofFp' = promotedProofFp,
      promotedWorkloadRev' = promotedWorkloadRev,
      servingEpoch' = servingEpoch,
      prevServingEpoch' = prevServingEpoch,
      servingGen' = servingGen,
      servingProofFp' = servingProofFp,
      priorValidEpochExists' = priorValidEpochExists,
      priorValidProofFp' = priorValidProofFp,
      pinnedWaves' = pinnedWaves,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      stagedPending' = stagedPending,
      lastSwapOutcome' = lastSwapOutcome,
      lastObservedJitterPct' = lastObservedJitterPct,
      weightReloads' = weightReloads,
      midTurnTears' = midTurnTears
    }
  }

  // Action 4: Stage `.tmp.<nonce>` L2 receipt and crash BEFORE `rename-file`.
  action stageL2TmpAndCrashBeforeRename = all {
    not(l2Committed.keys().contains(activeProofFp)),
    l2StagingActive' = false,
    l2StagingTmpFp' = 0,
    l2Committed' = l2Committed,
    proofRev' = proofRev,
    toolVer' = toolVer,
    workloadRev' = workloadRev,
    activeProofFp' = activeProofFp,
    l1EpochFence' = l1EpochFence,
    l1Entries' = l1Entries,
    proverRunsOnCurrentFp' = proverRunsOnCurrentFp,
    lastCasTier' = "l2-tmp-aborted",
    candidateSramOk' = candidateSramOk,
    candidateDpsDisjoint' = candidateDpsDisjoint,
    lastPremiseBridgeOk' = lastPremiseBridgeOk,
    lastSweepAdmitted' = false,
    platformPromoted' = false,
    promotedProofFp' = promotedProofFp,
    promotedWorkloadRev' = promotedWorkloadRev,
    servingEpoch' = servingEpoch,
    prevServingEpoch' = prevServingEpoch,
    servingGen' = servingGen,
    servingProofFp' = servingProofFp,
    priorValidEpochExists' = priorValidEpochExists,
    priorValidProofFp' = priorValidProofFp,
    pinnedWaves' = pinnedWaves,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    stagedPending' = stagedPending,
    lastSwapOutcome' = lastSwapOutcome,
    lastObservedJitterPct' = lastObservedJitterPct,
    weightReloads' = weightReloads,
    midTurnTears' = midTurnTears
  }

  // Action 5: Execute `evaluate-formal-funflow-gate!` + Stage-B Premise Bridge!
  action runCrucibleSweepGate = {
    val fp = activeProofFp
    val l1Hit = l1Entries.keys().contains(fp) and l1Entries.get(fp).epoch >= l1EpochFence
    val l2Hit = (not(l1Hit)) and l2Committed.keys().contains(fp) and
                l2Committed.get(fp).statusOk and l2Committed.get(fp).atomicCommitted
    val premiseOk = candidateSramOk and candidateDpsDisjoint
    val nextL1 = insertBoundedL1(l1Entries, fp, l1EpochFence)
    val nextL2 = if (l1Hit or l2Hit) {
      l2Committed
    } else {
      l2Committed.put(fp, { fp: fp, statusOk: true, atomicCommitted: true })
    }
    val nextTier = if (l1Hit) "l1-std-cache" else (if (l2Hit) "l2-disk-cas" else "cold-executed")
    val nextRuns = if (l1Hit or l2Hit) proverRunsOnCurrentFp else proverRunsOnCurrentFp + 1
    all {
      l1Entries' = nextL1,
      l2Committed' = nextL2,
      l2StagingTmpFp' = 0,
      l2StagingActive' = false,
      proverRunsOnCurrentFp' = nextRuns,
      lastCasTier' = nextTier,
      lastPremiseBridgeOk' = premiseOk,
      lastSweepAdmitted' = premiseOk,
      platformPromoted' = (platformPromoted and premiseOk and promotedProofFp == fp),
      proofRev' = proofRev,
      toolVer' = toolVer,
      workloadRev' = workloadRev,
      activeProofFp' = activeProofFp,
      l1EpochFence' = l1EpochFence,
      candidateSramOk' = candidateSramOk,
      candidateDpsDisjoint' = candidateDpsDisjoint,
      promotedProofFp' = promotedProofFp,
      promotedWorkloadRev' = promotedWorkloadRev,
      servingEpoch' = servingEpoch,
      prevServingEpoch' = prevServingEpoch,
      servingGen' = servingGen,
      servingProofFp' = servingProofFp,
      priorValidEpochExists' = priorValidEpochExists,
      priorValidProofFp' = priorValidProofFp,
      pinnedWaves' = pinnedWaves,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      stagedPending' = stagedPending,
      lastSwapOutcome' = lastSwapOutcome,
      lastObservedJitterPct' = lastObservedJitterPct,
      weightReloads' = weightReloads,
      midTurnTears' = midTurnTears
    }
  }

  // Action 6: Crystallize Pareto winners into `Profiles.platforms` candidate!
  action promoteCrystallizedToPlatform = all {
    lastSweepAdmitted,
    platformPromoted' = true,
    promotedProofFp' = activeProofFp,
    promotedWorkloadRev' = workloadRev,
    proofRev' = proofRev,
    toolVer' = toolVer,
    workloadRev' = workloadRev,
    activeProofFp' = activeProofFp,
    l1EpochFence' = l1EpochFence,
    l1Entries' = l1Entries,
    l2Committed' = l2Committed,
    l2StagingTmpFp' = l2StagingTmpFp,
    l2StagingActive' = l2StagingActive,
    proverRunsOnCurrentFp' = proverRunsOnCurrentFp,
    lastCasTier' = lastCasTier,
    candidateSramOk' = candidateSramOk,
    candidateDpsDisjoint' = candidateDpsDisjoint,
    lastPremiseBridgeOk' = lastPremiseBridgeOk,
    lastSweepAdmitted' = lastSweepAdmitted,
    servingEpoch' = servingEpoch,
    prevServingEpoch' = prevServingEpoch,
    servingGen' = servingGen,
    servingProofFp' = servingProofFp,
    priorValidEpochExists' = priorValidEpochExists,
    priorValidProofFp' = priorValidProofFp,
    pinnedWaves' = pinnedWaves,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    stagedPending' = stagedPending,
    lastSwapOutcome' = lastSwapOutcome,
    lastObservedJitterPct' = lastObservedJitterPct,
    weightReloads' = weightReloads,
    midTurnTears' = midTurnTears
  }

  // Action 7: Open an HTTP/SSE request turn (`waveId in {1, 2}`), pinning `servingEpoch`
  // and opening `<think>` + optional speculative tool bit.
  action openServingTurnWave(waveId: int, withTool: bool): bool = all {
    not(pinnedWaves.keys().contains(waveId)),
    pinnedWaves' = pinnedWaves.put(waveId, servingEpoch),
    thinkOpen' = true,
    stagedTools' = if (withTool) stagedTools + 1 else stagedTools,
    proofRev' = proofRev,
    toolVer' = toolVer,
    workloadRev' = workloadRev,
    activeProofFp' = activeProofFp,
    l1EpochFence' = l1EpochFence,
    l1Entries' = l1Entries,
    l2Committed' = l2Committed,
    l2StagingTmpFp' = l2StagingTmpFp,
    l2StagingActive' = l2StagingActive,
    proverRunsOnCurrentFp' = proverRunsOnCurrentFp,
    lastCasTier' = lastCasTier,
    candidateSramOk' = candidateSramOk,
    candidateDpsDisjoint' = candidateDpsDisjoint,
    lastPremiseBridgeOk' = lastPremiseBridgeOk,
    lastSweepAdmitted' = lastSweepAdmitted,
    platformPromoted' = platformPromoted,
    promotedProofFp' = promotedProofFp,
    promotedWorkloadRev' = promotedWorkloadRev,
    servingEpoch' = servingEpoch,
    prevServingEpoch' = prevServingEpoch,
    servingGen' = servingGen,
    servingProofFp' = servingProofFp,
    priorValidEpochExists' = priorValidEpochExists,
    priorValidProofFp' = priorValidProofFp,
    stagedPending' = stagedPending,
    lastSwapOutcome' = lastSwapOutcome,
    lastObservedJitterPct' = lastObservedJitterPct,
    weightReloads' = weightReloads,
    midTurnTears' = midTurnTears
  }

  // Action 8: Close `<think>` block across active HTTP/SSE wave.
  action closeServingThink = all {
    pinnedWaves.keys().size() >= 1,
    thinkOpen,
    thinkOpen' = false,
    proofRev' = proofRev,
    toolVer' = toolVer,
    workloadRev' = workloadRev,
    activeProofFp' = activeProofFp,
    l1EpochFence' = l1EpochFence,
    l1Entries' = l1Entries,
    l2Committed' = l2Committed,
    l2StagingTmpFp' = l2StagingTmpFp,
    l2StagingActive' = l2StagingActive,
    proverRunsOnCurrentFp' = proverRunsOnCurrentFp,
    lastCasTier' = lastCasTier,
    candidateSramOk' = candidateSramOk,
    candidateDpsDisjoint' = candidateDpsDisjoint,
    lastPremiseBridgeOk' = lastPremiseBridgeOk,
    lastSweepAdmitted' = lastSweepAdmitted,
    platformPromoted' = platformPromoted,
    promotedProofFp' = promotedProofFp,
    promotedWorkloadRev' = promotedWorkloadRev,
    servingEpoch' = servingEpoch,
    prevServingEpoch' = prevServingEpoch,
    servingGen' = servingGen,
    servingProofFp' = servingProofFp,
    priorValidEpochExists' = priorValidEpochExists,
    priorValidProofFp' = priorValidProofFp,
    pinnedWaves' = pinnedWaves,
    stagedTools' = stagedTools,
    stagedPending' = stagedPending,
    lastSwapOutcome' = lastSwapOutcome,
    lastObservedJitterPct' = lastObservedJitterPct,
    weightReloads' = weightReloads,
    midTurnTears' = midTurnTears
  }

  // Action 9: Close an HTTP/SSE turn wave (`close-turn!` fails closed if `thinkOpen`
  // is still true on the final wave; auto-commits `stagedPending` upon reaching
  // full quiescence!).
  action closeServingTurnWave(waveId: int): bool = {
    val remaining = pinnedWaves.keys().exclude(Set(waveId)).mapBy(k => pinnedWaves.get(k))
    val lastWave = (remaining.keys().size() == 0)
    val nextTools = if (lastWave) 0 else stagedTools
    val nowQuiescent = lastWave and not(thinkOpen) and nextTools == 0
    val doPromote = nowQuiescent and stagedPending.present and
                    stagedPending.baseGen == servingGen and
                    l2Committed.keys().contains(stagedPending.proofFp)
    all {
      pinnedWaves.keys().contains(waveId),
      not(lastWave and thinkOpen),
      pinnedWaves' = remaining,
      thinkOpen' = thinkOpen,
      stagedTools' = nextTools,
      servingEpoch' = if (doPromote) servingEpoch + 1 else servingEpoch,
      prevServingEpoch' = if (doPromote) servingEpoch else prevServingEpoch,
      servingGen' = if (doPromote) servingGen + 1 else servingGen,
      servingProofFp' = if (doPromote) stagedPending.proofFp else servingProofFp,
      priorValidEpochExists' = if (doPromote and l2Committed.keys().contains(servingProofFp))
                                 true
                               else
                                 priorValidEpochExists,
      priorValidProofFp' = if (doPromote and l2Committed.keys().contains(servingProofFp))
                             servingProofFp
                           else
                             priorValidProofFp,
      stagedPending' = if (nowQuiescent)
                         { present: false, proofFp: 0, workloadRev: 0, baseGen: 0 }
                       else
                         stagedPending,
      lastSwapOutcome' = if (doPromote) "boundary-committed-quiescent" else lastSwapOutcome,
      weightReloads' = weightReloads,
      midTurnTears' = midTurnTears,
      proofRev' = proofRev,
      toolVer' = toolVer,
      workloadRev' = workloadRev,
      activeProofFp' = activeProofFp,
      l1EpochFence' = l1EpochFence,
      l1Entries' = l1Entries,
      l2Committed' = l2Committed,
      l2StagingTmpFp' = l2StagingTmpFp,
      l2StagingActive' = l2StagingActive,
      proverRunsOnCurrentFp' = proverRunsOnCurrentFp,
      lastCasTier' = lastCasTier,
      candidateSramOk' = candidateSramOk,
      candidateDpsDisjoint' = candidateDpsDisjoint,
      lastPremiseBridgeOk' = lastPremiseBridgeOk,
      lastSweepAdmitted' = lastSweepAdmitted,
      platformPromoted' = platformPromoted,
      promotedProofFp' = promotedProofFp,
      promotedWorkloadRev' = promotedWorkloadRev,
      lastObservedJitterPct' = lastObservedJitterPct
    }
  }

  // Action 10: HTTP `/v1/tile-crucible/adapt` (`quiescent-coord-stage-or-commit!`):
  // enforces `expectedBaseGen == servingGen`, `jitterPct <= 15`, and `platformPromoted`;
  // commits immediately if quiescent or stages in `stagedPending` if turns are active!
  action requestQuiescentCatalogHotswap(expectedBaseGen: int, jitterPct: int): bool = {
    val casOk = (expectedBaseGen == servingGen)
    val jitterOk = (jitterPct >= 0 and jitterPct <= MAX_JITTER_PCT)
    val certOk = (platformPromoted and promotedProofFp == activeProofFp and
                  l2Committed.keys().contains(activeProofFp))
    val qNow = isQuiescent(pinnedWaves, thinkOpen, stagedTools)
    val outcome =
      if (not(casOk)) "stale-base-gen-conflict"
      else if (not(jitterOk) or not(certOk)) "rejected-unsafe"
      else if (qNow) "committed-quiescent"
      else "staged-for-quiescent-boundary"
    val commitNow = (outcome == "committed-quiescent")
    val stageNow = (outcome == "staged-for-quiescent-boundary")
    all {
      lastObservedJitterPct' = jitterPct,
      lastSwapOutcome' = outcome,
      servingEpoch' = if (commitNow) servingEpoch + 1 else servingEpoch,
      prevServingEpoch' = if (commitNow) servingEpoch else prevServingEpoch,
      servingGen' = if (commitNow) servingGen + 1 else servingGen,
      servingProofFp' = if (commitNow) promotedProofFp else servingProofFp,
      priorValidEpochExists' = if (commitNow and l2Committed.keys().contains(servingProofFp))
                                 true
                               else
                                 priorValidEpochExists,
      priorValidProofFp' = if (commitNow and l2Committed.keys().contains(servingProofFp))
                             servingProofFp
                           else
                             priorValidProofFp,
      stagedPending' = if (stageNow)
                         { present: true, proofFp: promotedProofFp,
                           workloadRev: promotedWorkloadRev, baseGen: servingGen }
                       else if (commitNow)
                         { present: false, proofFp: 0, workloadRev: 0, baseGen: 0 }
                       else
                         stagedPending,
      weightReloads' = weightReloads,
      midTurnTears' = midTurnTears,
      proofRev' = proofRev,
      toolVer' = toolVer,
      workloadRev' = workloadRev,
      activeProofFp' = activeProofFp,
      l1EpochFence' = l1EpochFence,
      l1Entries' = l1Entries,
      l2Committed' = l2Committed,
      l2StagingTmpFp' = l2StagingTmpFp,
      l2StagingActive' = l2StagingActive,
      proverRunsOnCurrentFp' = proverRunsOnCurrentFp,
      lastCasTier' = lastCasTier,
      candidateSramOk' = candidateSramOk,
      candidateDpsDisjoint' = candidateDpsDisjoint,
      lastPremiseBridgeOk' = lastPremiseBridgeOk,
      lastSweepAdmitted' = lastSweepAdmitted,
      platformPromoted' = platformPromoted,
      promotedProofFp' = promotedProofFp,
      promotedWorkloadRev' = promotedWorkloadRev,
      pinnedWaves' = pinnedWaves,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools
    }
  }

  // Action 11: HTTP `/v1/tile-crucible/rollback` (`quiescent-coord-rollback!`):
  // O(1) strictly monotonic non-resurrecting rollback when quiescent.
  action rollbackQuiescentCatalog = all {
    isQuiescent(pinnedWaves, thinkOpen, stagedTools),
    priorValidEpochExists,
    l2Committed.keys().contains(priorValidProofFp),
    servingEpoch' = servingEpoch + 1,
    prevServingEpoch' = servingEpoch,
    servingGen' = servingGen + 1,
    servingProofFp' = priorValidProofFp,
    priorValidEpochExists' = false,
    priorValidProofFp' = 0,
    stagedPending' = { present: false, proofFp: 0, workloadRev: 0, baseGen: 0 },
    lastSwapOutcome' = "rolled-back-monotonic",
    weightReloads' = weightReloads,
    midTurnTears' = midTurnTears,
    proofRev' = proofRev,
    toolVer' = toolVer,
    workloadRev' = workloadRev,
    activeProofFp' = activeProofFp,
    l1EpochFence' = l1EpochFence,
    l1Entries' = l1Entries,
    l2Committed' = l2Committed,
    l2StagingTmpFp' = l2StagingTmpFp,
    l2StagingActive' = l2StagingActive,
    proverRunsOnCurrentFp' = proverRunsOnCurrentFp,
    lastCasTier' = lastCasTier,
    candidateSramOk' = candidateSramOk,
    candidateDpsDisjoint' = candidateDpsDisjoint,
    lastPremiseBridgeOk' = lastPremiseBridgeOk,
    lastSweepAdmitted' = lastSweepAdmitted,
    platformPromoted' = platformPromoted,
    promotedProofFp' = promotedProofFp,
    promotedWorkloadRev' = promotedWorkloadRev,
    pinnedWaves' = pinnedWaves,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    lastObservedJitterPct' = lastObservedJitterPct
  }

  action step = any {
    nondet sOk = oneOf(Set(true, false))
    nondet dOk = oneOf(Set(true, false))
    mutateWorkloadOrSchedule(sOk, dOk),
    mutateFormalProofFile,
    invalidateL1EpochFence,
    stageL2TmpAndCrashBeforeRename,
    runCrucibleSweepGate,
    promoteCrystallizedToPlatform,
    nondet widOpen = oneOf(Set(1, 2))
    nondet wTool = oneOf(Set(true, false))
    openServingTurnWave(widOpen, wTool),
    closeServingThink,
    nondet widClose = oneOf(Set(1, 2))
    closeServingTurnWave(widClose),
    nondet expGen = oneOf(Set(1, 2, 3))
    nondet jit = oneOf(Set(0, 8, 15, 24))
    requestQuiescentCatalogHotswap(expGen, jit),
    rollbackQuiescentCatalog
  }
}
