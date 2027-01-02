// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Adversarial Model-Check: Joint External Tool-Effect Compensation (M10),
// Multi-Agent Causal-Contract Handoff (M11), Hybrid GDN Rewind Floor & Closed-Think
// Gate (M15/M16), and Cross-Plane Defect M18 (Ghost Tool Handoff & Uncompensated
// Rewind-Floor Breach).

module joint_tool_effect_handoff_rewind_spec {
  pure val ALL_TOOLS = Set(1, 2, 3, 4)
  pure val ALL_FACTS = Set(1, 2, 3, 4)
  pure val MAX_SLOTS = 4

  var ledgerEpoch: int
  var stagedTools: Set[int]
  var stagedIrrev: Set[int]
  var committedTools: Set[int]
  var irreversibleTools: Set[int]
  var compensatedTools: Set[int]
  var sseFlushedPos: int
  var irrevFloorPos: int
  var worldEpoch: int
  var sealedFacts: Set[int]
  var dirtyFacts: Set[int]
  var doubleExecutions: int
  var orphanedEffects: int
  var uncompensatedRewindBreaches: int
  var ghostToolHandoffs: int
  var staleHandoffs: int
  var crossAgentPhantoms: int
  var peakPayloadSlots: int
  var blockedReplays: int
  var rejectedHandoffs: int
  var blockedFloorBreaches: int

  action init = all {
    ledgerEpoch' = 1,
    stagedTools' = Set(),
    stagedIrrev' = Set(),
    committedTools' = Set(),
    irreversibleTools' = Set(),
    compensatedTools' = Set(),
    sseFlushedPos' = 0,
    irrevFloorPos' = 0,
    worldEpoch' = 1,
    sealedFacts' = Set(1, 2),
    dirtyFacts' = Set(),
    doubleExecutions' = 0,
    orphanedEffects' = 0,
    uncompensatedRewindBreaches' = 0,
    ghostToolHandoffs' = 0,
    staleHandoffs' = 0,
    crossAgentPhantoms' = 0,
    peakPayloadSlots' = 0,
    blockedReplays' = 0,
    rejectedHandoffs' = 0,
    blockedFloorBreaches' = 0,
  }

  action stageBranchTool(eff: int, isIrrev: bool): bool = all {
    stagedTools' = stagedTools.union(Set(eff)),
    stagedIrrev' = if (isIrrev) stagedIrrev.union(Set(eff)) else stagedIrrev,
    ledgerEpoch' = ledgerEpoch,
    committedTools' = committedTools,
    irreversibleTools' = irreversibleTools,
    compensatedTools' = compensatedTools,
    sseFlushedPos' = sseFlushedPos,
    irrevFloorPos' = irrevFloorPos,
    worldEpoch' = worldEpoch,
    sealedFacts' = sealedFacts,
    dirtyFacts' = dirtyFacts,
    doubleExecutions' = doubleExecutions,
    orphanedEffects' = orphanedEffects,
    uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
    ghostToolHandoffs' = ghostToolHandoffs,
    staleHandoffs' = staleHandoffs,
    crossAgentPhantoms' = crossAgentPhantoms,
    peakPayloadSlots' = peakPayloadSlots,
    blockedReplays' = blockedReplays,
    rejectedHandoffs' = rejectedHandoffs,
    blockedFloorBreaches' = blockedFloorBreaches,
  }

  action abortBranchStaging: bool = all {
    stagedTools' = Set(),
    stagedIrrev' = Set(),
    ledgerEpoch' = ledgerEpoch,
    committedTools' = committedTools,
    irreversibleTools' = irreversibleTools,
    compensatedTools' = compensatedTools,
    sseFlushedPos' = sseFlushedPos,
    irrevFloorPos' = irrevFloorPos,
    worldEpoch' = worldEpoch,
    sealedFacts' = sealedFacts,
    dirtyFacts' = dirtyFacts,
    doubleExecutions' = doubleExecutions,
    orphanedEffects' = orphanedEffects,
    uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
    ghostToolHandoffs' = ghostToolHandoffs,
    staleHandoffs' = staleHandoffs,
    crossAgentPhantoms' = crossAgentPhantoms,
    peakPayloadSlots' = peakPayloadSlots,
    blockedReplays' = blockedReplays,
    rejectedHandoffs' = rejectedHandoffs,
    blockedFloorBreaches' = blockedFloorBreaches,
  }

  action commitWinnerTools(branchEp: int, verified: bool, toolPos: int): bool = {
    val alreadySeen = committedTools.union(compensatedTools)
    val fresh = stagedTools.exclude(alreadySeen)
    val freshIrrev = fresh.intersect(stagedIrrev)
    if (verified and branchEp == ledgerEpoch) all {
      ledgerEpoch' = ledgerEpoch + 1,
      stagedTools' = Set(),
      stagedIrrev' = Set(),
      committedTools' = committedTools.union(fresh),
      irreversibleTools' = irreversibleTools.union(freshIrrev),
      compensatedTools' = compensatedTools,
      sseFlushedPos' = sseFlushedPos,
      irrevFloorPos' = if (freshIrrev.size() > 0 and toolPos > irrevFloorPos) toolPos else irrevFloorPos,
      worldEpoch' = worldEpoch,
      sealedFacts' = sealedFacts,
      dirtyFacts' = dirtyFacts,
      doubleExecutions' = doubleExecutions,
      orphanedEffects' = orphanedEffects,
      uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
      ghostToolHandoffs' = ghostToolHandoffs,
      staleHandoffs' = staleHandoffs,
      crossAgentPhantoms' = crossAgentPhantoms,
      peakPayloadSlots' = peakPayloadSlots,
      blockedReplays' = blockedReplays,
      rejectedHandoffs' = rejectedHandoffs,
      blockedFloorBreaches' = blockedFloorBreaches,
    } else all {
      ledgerEpoch' = ledgerEpoch,
      stagedTools' = Set(),
      stagedIrrev' = Set(),
      committedTools' = committedTools,
      irreversibleTools' = irreversibleTools,
      compensatedTools' = compensatedTools,
      sseFlushedPos' = sseFlushedPos,
      irrevFloorPos' = irrevFloorPos,
      worldEpoch' = worldEpoch,
      sealedFacts' = sealedFacts,
      dirtyFacts' = dirtyFacts,
      doubleExecutions' = doubleExecutions,
      orphanedEffects' = orphanedEffects,
      uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
      ghostToolHandoffs' = ghostToolHandoffs,
      staleHandoffs' = staleHandoffs,
      crossAgentPhantoms' = crossAgentPhantoms,
      peakPayloadSlots' = peakPayloadSlots,
      blockedReplays' = blockedReplays + 1,
      rejectedHandoffs' = rejectedHandoffs,
      blockedFloorBreaches' = blockedFloorBreaches,
    }
  }

  action retryIdempotentTool(eff: int, isIrrev: bool, toolPos: int): bool = {
    val alreadySeen = committedTools.union(compensatedTools)
    if (alreadySeen.contains(eff)) all {
      ledgerEpoch' = ledgerEpoch,
      stagedTools' = stagedTools,
      stagedIrrev' = stagedIrrev,
      committedTools' = committedTools,
      irreversibleTools' = irreversibleTools,
      compensatedTools' = compensatedTools,
      sseFlushedPos' = sseFlushedPos,
      irrevFloorPos' = irrevFloorPos,
      worldEpoch' = worldEpoch,
      sealedFacts' = sealedFacts,
      dirtyFacts' = dirtyFacts,
      doubleExecutions' = doubleExecutions,
      orphanedEffects' = orphanedEffects,
      uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
      ghostToolHandoffs' = ghostToolHandoffs,
      staleHandoffs' = staleHandoffs,
      crossAgentPhantoms' = crossAgentPhantoms,
      peakPayloadSlots' = peakPayloadSlots,
      blockedReplays' = blockedReplays + 1,
      rejectedHandoffs' = rejectedHandoffs,
      blockedFloorBreaches' = blockedFloorBreaches,
    } else all {
      ledgerEpoch' = ledgerEpoch,
      stagedTools' = stagedTools,
      stagedIrrev' = stagedIrrev,
      committedTools' = committedTools.union(Set(eff)),
      irreversibleTools' = if (isIrrev) irreversibleTools.union(Set(eff)) else irreversibleTools,
      compensatedTools' = compensatedTools,
      sseFlushedPos' = sseFlushedPos,
      irrevFloorPos' = if (isIrrev and toolPos > irrevFloorPos) toolPos else irrevFloorPos,
      worldEpoch' = worldEpoch,
      sealedFacts' = sealedFacts,
      dirtyFacts' = dirtyFacts,
      doubleExecutions' = doubleExecutions,
      orphanedEffects' = orphanedEffects,
      uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
      ghostToolHandoffs' = ghostToolHandoffs,
      staleHandoffs' = staleHandoffs,
      crossAgentPhantoms' = crossAgentPhantoms,
      peakPayloadSlots' = peakPayloadSlots,
      blockedReplays' = blockedReplays,
      rejectedHandoffs' = rejectedHandoffs,
      blockedFloorBreaches' = blockedFloorBreaches,
    }
  }

  action guardedGdnRewindAndCompensate(targetPos: int, rewindSet: Set[int]): bool = {
    val unifiedFloor = if (sseFlushedPos > irrevFloorPos) sseFlushedPos else irrevFloorPos
    val hitsIrrev = rewindSet.intersect(irreversibleTools).size() > 0
    if (targetPos < unifiedFloor or hitsIrrev) all {
      ledgerEpoch' = ledgerEpoch,
      stagedTools' = stagedTools,
      stagedIrrev' = stagedIrrev,
      committedTools' = committedTools,
      irreversibleTools' = irreversibleTools,
      compensatedTools' = compensatedTools,
      sseFlushedPos' = sseFlushedPos,
      irrevFloorPos' = irrevFloorPos,
      worldEpoch' = worldEpoch,
      sealedFacts' = sealedFacts,
      dirtyFacts' = dirtyFacts,
      doubleExecutions' = doubleExecutions,
      orphanedEffects' = orphanedEffects,
      uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
      ghostToolHandoffs' = ghostToolHandoffs,
      staleHandoffs' = staleHandoffs,
      crossAgentPhantoms' = crossAgentPhantoms,
      peakPayloadSlots' = peakPayloadSlots,
      blockedReplays' = blockedReplays,
      rejectedHandoffs' = rejectedHandoffs,
      blockedFloorBreaches' = blockedFloorBreaches + 1,
    } else {
      val compensableLive = committedTools.exclude(irreversibleTools)
      val toComp = compensableLive.intersect(rewindSet)
      all {
        ledgerEpoch' = ledgerEpoch + 1,
        stagedTools' = Set(),
        stagedIrrev' = Set(),
        committedTools' = committedTools.exclude(toComp),
        irreversibleTools' = irreversibleTools,
        compensatedTools' = compensatedTools.union(toComp),
        sseFlushedPos' = sseFlushedPos,
        irrevFloorPos' = irrevFloorPos,
        worldEpoch' = worldEpoch,
        sealedFacts' = sealedFacts,
        dirtyFacts' = dirtyFacts,
        doubleExecutions' = doubleExecutions,
        orphanedEffects' = orphanedEffects,
        uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
        ghostToolHandoffs' = ghostToolHandoffs,
        staleHandoffs' = staleHandoffs,
        crossAgentPhantoms' = crossAgentPhantoms,
        peakPayloadSlots' = peakPayloadSlots,
        blockedReplays' = blockedReplays,
        rejectedHandoffs' = rejectedHandoffs,
        blockedFloorBreaches' = blockedFloorBreaches,
      }
    }
  }

  action admitCausalHandoff(envEp: int, envFacts: Set[int], envTools: Set[int],
                            slots: int, verified: bool, thinkClosed: bool): bool = {
    val liveSubset = envTools.subseteq(committedTools)
    val noCompOverlap = envTools.intersect(compensatedTools).size() == 0
    val stagedOnly = stagedTools.exclude(committedTools)
    val noStagedOverlap = envTools.intersect(stagedOnly).size() == 0
    val noDirtyOverlap = envFacts.intersect(dirtyFacts).size() == 0
    if (verified and thinkClosed and envEp == worldEpoch and noDirtyOverlap and
        slots <= MAX_SLOTS and liveSubset and noCompOverlap and noStagedOverlap) all {
      ledgerEpoch' = ledgerEpoch,
      stagedTools' = stagedTools,
      stagedIrrev' = stagedIrrev,
      committedTools' = committedTools,
      irreversibleTools' = irreversibleTools,
      compensatedTools' = compensatedTools,
      sseFlushedPos' = sseFlushedPos,
      irrevFloorPos' = irrevFloorPos,
      worldEpoch' = worldEpoch,
      sealedFacts' = sealedFacts.union(envFacts),
      dirtyFacts' = dirtyFacts,
      doubleExecutions' = doubleExecutions,
      orphanedEffects' = orphanedEffects,
      uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
      ghostToolHandoffs' = ghostToolHandoffs,
      staleHandoffs' = staleHandoffs,
      crossAgentPhantoms' = crossAgentPhantoms,
      peakPayloadSlots' = if (slots > peakPayloadSlots) slots else peakPayloadSlots,
      blockedReplays' = blockedReplays,
      rejectedHandoffs' = rejectedHandoffs,
      blockedFloorBreaches' = blockedFloorBreaches,
    } else all {
      ledgerEpoch' = ledgerEpoch,
      stagedTools' = stagedTools,
      stagedIrrev' = stagedIrrev,
      committedTools' = committedTools,
      irreversibleTools' = irreversibleTools,
      compensatedTools' = compensatedTools,
      sseFlushedPos' = sseFlushedPos,
      irrevFloorPos' = irrevFloorPos,
      worldEpoch' = worldEpoch,
      sealedFacts' = sealedFacts,
      dirtyFacts' = dirtyFacts,
      doubleExecutions' = doubleExecutions,
      orphanedEffects' = orphanedEffects,
      uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
      ghostToolHandoffs' = ghostToolHandoffs,
      staleHandoffs' = staleHandoffs,
      crossAgentPhantoms' = crossAgentPhantoms,
      peakPayloadSlots' = peakPayloadSlots,
      blockedReplays' = blockedReplays,
      rejectedHandoffs' = rejectedHandoffs + 1,
      blockedFloorBreaches' = blockedFloorBreaches,
    }
  }

  action externalWorldShift(impacted: Set[int]): bool = {
    val newlyDirty = sealedFacts.intersect(impacted)
    all {
      ledgerEpoch' = ledgerEpoch,
      stagedTools' = stagedTools,
      stagedIrrev' = stagedIrrev,
      committedTools' = committedTools,
      irreversibleTools' = irreversibleTools,
      compensatedTools' = compensatedTools,
      sseFlushedPos' = sseFlushedPos,
      irrevFloorPos' = irrevFloorPos,
      worldEpoch' = worldEpoch + 1,
      sealedFacts' = sealedFacts.exclude(newlyDirty),
      dirtyFacts' = dirtyFacts.union(newlyDirty),
      doubleExecutions' = doubleExecutions,
      orphanedEffects' = orphanedEffects,
      uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
      ghostToolHandoffs' = ghostToolHandoffs,
      staleHandoffs' = staleHandoffs,
      crossAgentPhantoms' = crossAgentPhantoms,
      peakPayloadSlots' = peakPayloadSlots,
      blockedReplays' = blockedReplays,
      rejectedHandoffs' = rejectedHandoffs,
      blockedFloorBreaches' = blockedFloorBreaches,
    }
  }

  action crashAndResume: bool = all {
    stagedTools' = Set(),
    stagedIrrev' = Set(),
    ledgerEpoch' = ledgerEpoch,
    committedTools' = committedTools,
    irreversibleTools' = irreversibleTools,
    compensatedTools' = compensatedTools,
    sseFlushedPos' = sseFlushedPos,
    irrevFloorPos' = irrevFloorPos,
    worldEpoch' = worldEpoch,
    sealedFacts' = sealedFacts,
    dirtyFacts' = dirtyFacts,
    doubleExecutions' = doubleExecutions,
    orphanedEffects' = orphanedEffects,
    uncompensatedRewindBreaches' = uncompensatedRewindBreaches,
    ghostToolHandoffs' = ghostToolHandoffs,
    staleHandoffs' = staleHandoffs,
    crossAgentPhantoms' = crossAgentPhantoms,
    peakPayloadSlots' = peakPayloadSlots,
    blockedReplays' = blockedReplays,
    rejectedHandoffs' = rejectedHandoffs,
    blockedFloorBreaches' = blockedFloorBreaches,
  }

  action step = any {
    nondet t = oneOf(ALL_TOOLS)
    nondet ir = oneOf(Set(true, false))
    stageBranchTool(t, ir),
    abortBranchStaging,
    nondet ep = oneOf(Set(ledgerEpoch, ledgerEpoch - 1))
    nondet ok = oneOf(Set(true, false))
    nondet pos = oneOf(Set(10, 20, 40))
    commitWinnerTools(ep, ok, pos),
    nondet t = oneOf(ALL_TOOLS)
    nondet ir = oneOf(Set(true, false))
    nondet pos = oneOf(Set(10, 20, 40))
    retryIdempotentTool(t, ir, pos),
    nondet tpos = oneOf(Set(0, 15, 25, 45))
    nondet rset = oneOf(Set(Set(1), Set(2), Set(1, 2), Set(3)))
    guardedGdnRewindAndCompensate(tpos, rset),
    nondet wep = oneOf(Set(worldEpoch, worldEpoch - 1))
    nondet fset = oneOf(Set(Set(1), Set(3), Set(4)))
    nondet tset = oneOf(Set(Set(), Set(1), Set(2), Set(3)))
    nondet sl = oneOf(Set(1, 4, 8))
    nondet v = oneOf(Set(true, false))
    nondet tc = oneOf(Set(true, false))
    admitCausalHandoff(wep, fset, tset, sl, v, tc),
    nondet imp = oneOf(Set(Set(1), Set(2)))
    externalWorldShift(imp),
    crashAndResume,
  }

  val invAll = all {
    ledgerEpoch >= 1,
    worldEpoch >= 1,
    doubleExecutions == 0,
    orphanedEffects == 0,
    uncompensatedRewindBreaches == 0,
    ghostToolHandoffs == 0,
    staleHandoffs == 0,
    crossAgentPhantoms == 0,
    peakPayloadSlots <= MAX_SLOTS,
    committedTools.intersect(compensatedTools).size() == 0,
    irreversibleTools.subseteq(committedTools),
    sealedFacts.intersect(dirtyFacts).size() == 0,
  }

  run stagedToolGhostHandoffBlockedTest = {
    init
      .then(stageBranchTool(1, false))
      .then(admitCausalHandoff(1, Set(3), Set(1), 2, true, true))
      .expect(rejectedHandoffs == 1 and not(sealedFacts.contains(3)) and invAll)
  }

  run compensatedToolGhostHandoffBlockedTest = {
    init
      .then(stageBranchTool(1, false))
      .then(commitWinnerTools(1, true, 10))
      .then(guardedGdnRewindAndCompensate(5, Set(1)))
      .then(admitCausalHandoff(1, Set(3), Set(1), 2, true, true))
      .expect(compensatedTools.contains(1) and rejectedHandoffs == 1 and invAll)
  }

  run irreversibleFloorBlocksUnsafeRewindTest = {
    init
      .then(stageBranchTool(2, true))
      .then(commitWinnerTools(1, true, 25))
      .then(guardedGdnRewindAndCompensate(10, Set(1)))
      .then(guardedGdnRewindAndCompensate(30, Set(2)))
      .expect(blockedFloorBreaches == 2 and committedTools.contains(2) and invAll)
  }

  run unclosedThinkHandoffRejectedTest = {
    init
      .then(stageBranchTool(1, false))
      .then(commitWinnerTools(1, true, 10))
      .then(admitCausalHandoff(1, Set(3), Set(1), 2, true, false))
      .expect(rejectedHandoffs == 1 and invAll)
  }

  run validJointCommitAndHandoffTest = {
    init
      .then(stageBranchTool(1, false))
      .then(commitWinnerTools(1, true, 10))
      .then(admitCausalHandoff(1, Set(3), Set(1), 2, true, true))
      .expect(rejectedHandoffs == 0 and sealedFacts.contains(3) and invAll)
  }

  run crashDropsStagingKeepsOutboxDeduplicationTest = {
    init
      .then(stageBranchTool(1, false))
      .then(commitWinnerTools(1, true, 10))
      .then(stageBranchTool(2, false))
      .then(crashAndResume)
      .then(retryIdempotentTool(1, false, 10))
      .then(admitCausalHandoff(1, Set(3), Set(2), 2, true, true))
      .expect(blockedReplays == 1 and rejectedHandoffs == 1 and not(committedTools.contains(2)) and invAll)
  }
}
