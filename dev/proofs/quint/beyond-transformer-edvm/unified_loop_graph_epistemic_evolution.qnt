// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/UnifiedLoopGraphEpistemicEvolutionSpec.lean`.
// Positive state machine + 7 kernel-checked oracle-preserving red-team delta mutants.

module unified_loop_graph_epistemic_evolution_base {
  var kvPos: int
  var gdnSteps: int
  var ropePos: int
  var inLatentLoop: bool
  var gdnRoMode: bool
  var consecDet: int
  var maxDetConsec: int
  var dredEpoch: int
  var crystalEpoch: int
  var orgIndexed: bool
  var crystalSealed: bool
  var crystalHitFired: bool
  var admittedRisk: int
  var tauCert: int
  var certRank: int
  var subdepthActive: bool
  var parentGrantActive: bool
  var activeSubBranches: int

  action init = all {
    kvPos' = 0,
    gdnSteps' = 0,
    ropePos' = 0,
    inLatentLoop' = false,
    gdnRoMode' = false,
    consecDet' = 0,
    maxDetConsec' = 3,
    dredEpoch' = 1,
    crystalEpoch' = 1,
    orgIndexed' = false,
    crystalSealed' = false,
    crystalHitFired' = false,
    admittedRisk' = 0,
    tauCert' = 105,
    certRank' = 0,
    subdepthActive' = false,
    parentGrantActive' = true,
    activeSubBranches' = 0,
  }

  action dispatchDetTask: bool = all {
    (consecDet < maxDetConsec),
    consecDet' = (consecDet + 1),
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, maxDetConsec' = maxDetConsec,
    dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalSealed' = crystalSealed, crystalHitFired' = crystalHitFired, admittedRisk' = admittedRisk,
    tauCert' = tauCert, certRank' = certRank, subdepthActive' = subdepthActive, parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action enterLatentRoLoop: bool = all {
    not(inLatentLoop),
    (certRank < 2),
    inLatentLoop' = true,
    gdnRoMode' = true,
    consecDet' = 0,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch,
    orgIndexed' = orgIndexed, crystalSealed' = crystalSealed, crystalHitFired' = crystalHitFired, admittedRisk' = admittedRisk, tauCert' = tauCert, certRank' = certRank,
    subdepthActive' = subdepthActive, parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action stepLatentRoIter: bool = all {
    inLatentLoop,
    gdnRoMode,
    inLatentLoop' = true,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, gdnRoMode' = gdnRoMode, consecDet' = consecDet, maxDetConsec' = maxDetConsec,
    dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalSealed' = crystalSealed, crystalHitFired' = crystalHitFired, admittedRisk' = admittedRisk,
    tauCert' = tauCert, certRank' = certRank, subdepthActive' = subdepthActive, parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action crystallizeAndAdvance: bool = all {
    inLatentLoop,
    kvPos' = (kvPos + 1),
    gdnSteps' = (gdnSteps + 1),
    ropePos' = (ropePos + 1),
    inLatentLoop' = false,
    gdnRoMode' = false,
    consecDet' = consecDet, maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalSealed' = crystalSealed,
    crystalHitFired' = crystalHitFired, admittedRisk' = admittedRisk, tauCert' = tauCert, certRank' = certRank, subdepthActive' = subdepthActive, parentGrantActive' = parentGrantActive,
    activeSubBranches' = activeSubBranches,
  }

  action pivotCommitOrgAndSealCrystal: bool = all {
    not(inLatentLoop),
    (certRank < 2),
    orgIndexed' = true,
    crystalSealed' = true,
    crystalEpoch' = dredEpoch,
    crystalHitFired' = true,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch, admittedRisk' = admittedRisk, tauCert' = tauCert, certRank' = certRank, subdepthActive' = subdepthActive,
    parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action dredReopenAndRevoke: bool = all {
    (dredEpoch < 4),
    dredEpoch' = (dredEpoch + 1),
    crystalSealed' = false,
    crystalHitFired' = false,
    parentGrantActive' = false,
    activeSubBranches' = 0,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, admittedRisk' = admittedRisk, tauCert' = tauCert, certRank' = certRank,
    subdepthActive' = subdepthActive,
  }

  action admitConformalStage(delta: int): bool = all {
    ((admittedRisk + delta) <= tauCert),
    admittedRisk' = (admittedRisk + delta),
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalSealed' = crystalSealed, crystalHitFired' = crystalHitFired,
    tauCert' = tauCert, certRank' = certRank, subdepthActive' = subdepthActive, parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action spawnSubBranch: bool = all {
    parentGrantActive,
    (activeSubBranches < 4),
    activeSubBranches' = (activeSubBranches + 1),
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalSealed' = crystalSealed, crystalHitFired' = crystalHitFired,
    admittedRisk' = admittedRisk, tauCert' = tauCert, certRank' = certRank, subdepthActive' = subdepthActive, parentGrantActive' = parentGrantActive,
  }

  action switchZeroUlpExact: bool = all {
    not(inLatentLoop),
    certRank' = 2,
    crystalSealed' = false,
    crystalHitFired' = false,
    subdepthActive' = false,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, admittedRisk' = admittedRisk, tauCert' = tauCert,
    parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action enableSpineSubdepth: bool = all {
    (certRank < 2),
    subdepthActive' = true,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalSealed' = crystalSealed, crystalHitFired' = crystalHitFired,
    admittedRisk' = admittedRisk, tauCert' = tauCert, certRank' = certRank, parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action baseStep = any {
    dispatchDetTask,
    enterLatentRoLoop,
    stepLatentRoIter,
    crystallizeAndAdvance,
    pivotCommitOrgAndSealCrystal,
    dredReopenAndRevoke,
    {
      nondet delta = oneOf(Set(15, 35, 55))
      admitConformalStage(delta)
    },
    spawnSubBranch,
    switchZeroUlpExact,
    enableSpineSubdepth,
  }

  val invCoordLockedAndRoMode = and {
    (kvPos == gdnSteps),
    (gdnSteps == ropePos),
    (inLatentLoop implies gdnRoMode)
  }
  val invBoundedDetProgress = (consecDet <= maxDetConsec)
  val invAtomicDualSedimentationAndFreshCrystal = (crystalHitFired implies and {
    orgIndexed,
    crystalSealed,
    (crystalEpoch == dredEpoch),
    (certRank < 2)
  })
  val invConformalRiskConserved = (admittedRisk <= tauCert)
  val invZeroUlpExactFirewall = ((certRank >= 2) implies not(subdepthActive))
  val invZeroZombieSubBranches = (not(parentGrantActive) implies (activeSubBranches == 0))

  val invAll = all {
    invCoordLockedAndRoMode,
    invBoundedDetProgress,
    invAtomicDualSedimentationAndFreshCrystal,
    invConformalRiskConserved,
    invZeroUlpExactFirewall,
    invZeroZombieSubBranches,
  }
}

module unified_loop_graph_epistemic_evolution_positive {
  import unified_loop_graph_epistemic_evolution_base.*
  export unified_loop_graph_epistemic_evolution_base.*

  action step = baseStep

  run positiveDualTimescaleLifecycleTest =
    init
      .then(dispatchDetTask)
      .then(enterLatentRoLoop)
      .then(stepLatentRoIter)
      .then(crystallizeAndAdvance)
      .then(pivotCommitOrgAndSealCrystal)
      .then(admitConformalStage(35))
      .then(spawnSubBranch)
      .then(dredReopenAndRevoke)
      .then(switchZeroUlpExact)
      .expect(and {
    invAll,
    (kvPos == 1),
    (dredEpoch == 2),
    (activeSubBranches == 0),
    not(crystalHitFired)
  })
}

module neg_coord_drift_in_latent_loop {
  import unified_loop_graph_epistemic_evolution_base.*

  action stepLatentRoIter__mut: bool = all {
    inLatentLoop,
    gdnRoMode,
    inLatentLoop' = true,
    kvPos' = (kvPos + 1),
    gdnSteps' = gdnSteps, ropePos' = ropePos, gdnRoMode' = gdnRoMode, consecDet' = consecDet, maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch,
    crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalSealed' = crystalSealed, crystalHitFired' = crystalHitFired, admittedRisk' = admittedRisk, tauCert' = tauCert,
    certRank' = certRank, subdepthActive' = subdepthActive, parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action step = any {
    dispatchDetTask,
    enterLatentRoLoop,
    stepLatentRoIter__mut,
    crystallizeAndAdvance,
    pivotCommitOrgAndSealCrystal,
    dredReopenAndRevoke,
    {
      nondet delta = oneOf(Set(15, 35, 55))
      admitConformalStage(delta)
    },
    spawnSubBranch,
    switchZeroUlpExact,
    enableSpineSubdepth,
  }

  run positiveDualTimescaleLifecycleTest =
    init
      .then(dispatchDetTask)
      .then(enterLatentRoLoop)
      .then(stepLatentRoIter)
      .then(crystallizeAndAdvance)
      .then(pivotCommitOrgAndSealCrystal)
      .then(admitConformalStage(35))
      .then(spawnSubBranch)
      .then(dredReopenAndRevoke)
      .then(switchZeroUlpExact)
      .expect(and {
    invAll,
    (kvPos == 1),
    (dredEpoch == 2),
    (activeSubBranches == 0),
    not(crystalHitFired)
  })
}

module neg_unbounded_det_starvation {
  import unified_loop_graph_epistemic_evolution_base.*

  action dispatchDetTask__mut: bool = all {
    consecDet' = (consecDet + 1),
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, maxDetConsec' = maxDetConsec,
    dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalSealed' = crystalSealed, crystalHitFired' = crystalHitFired, admittedRisk' = admittedRisk,
    tauCert' = tauCert, certRank' = certRank, subdepthActive' = subdepthActive, parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action step = any {
    dispatchDetTask__mut,
    enterLatentRoLoop,
    stepLatentRoIter,
    crystallizeAndAdvance,
    pivotCommitOrgAndSealCrystal,
    dredReopenAndRevoke,
    {
      nondet delta = oneOf(Set(15, 35, 55))
      admitConformalStage(delta)
    },
    spawnSubBranch,
    switchZeroUlpExact,
    enableSpineSubdepth,
  }

  run positiveDualTimescaleLifecycleTest =
    init
      .then(dispatchDetTask)
      .then(enterLatentRoLoop)
      .then(stepLatentRoIter)
      .then(crystallizeAndAdvance)
      .then(pivotCommitOrgAndSealCrystal)
      .then(admitConformalStage(35))
      .then(spawnSubBranch)
      .then(dredReopenAndRevoke)
      .then(switchZeroUlpExact)
      .expect(and {
    invAll,
    (kvPos == 1),
    (dredEpoch == 2),
    (activeSubBranches == 0),
    not(crystalHitFired)
  })
}

module neg_stale_crystal_hit_after_dred_reopen {
  import unified_loop_graph_epistemic_evolution_base.*

  action dredReopenAndRevoke__mut: bool = all {
    (dredEpoch < 4),
    dredEpoch' = (dredEpoch + 1),
    crystalSealed' = false,
    parentGrantActive' = false,
    activeSubBranches' = 0,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalHitFired' = crystalHitFired, admittedRisk' = admittedRisk, tauCert' = tauCert,
    certRank' = certRank, subdepthActive' = subdepthActive,
  }

  action step = any {
    dispatchDetTask,
    enterLatentRoLoop,
    stepLatentRoIter,
    crystallizeAndAdvance,
    pivotCommitOrgAndSealCrystal,
    dredReopenAndRevoke__mut,
    {
      nondet delta = oneOf(Set(15, 35, 55))
      admitConformalStage(delta)
    },
    spawnSubBranch,
    switchZeroUlpExact,
    enableSpineSubdepth,
  }

  run positiveDualTimescaleLifecycleTest =
    init
      .then(dispatchDetTask)
      .then(enterLatentRoLoop)
      .then(stepLatentRoIter)
      .then(crystallizeAndAdvance)
      .then(pivotCommitOrgAndSealCrystal)
      .then(admitConformalStage(35))
      .then(spawnSubBranch)
      .then(dredReopenAndRevoke)
      .then(switchZeroUlpExact)
      .expect(and {
    invAll,
    (kvPos == 1),
    (dredEpoch == 2),
    (activeSubBranches == 0),
    not(crystalHitFired)
  })
}

module neg_half_sedimented_l0_without_org_index {
  import unified_loop_graph_epistemic_evolution_base.*

  action pivotCommitOrgAndSealCrystal__mut: bool = all {
    not(inLatentLoop),
    (certRank < 2),
    crystalSealed' = true,
    crystalEpoch' = dredEpoch,
    crystalHitFired' = true,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch, orgIndexed' = orgIndexed, admittedRisk' = admittedRisk, tauCert' = tauCert, certRank' = certRank,
    subdepthActive' = subdepthActive, parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action step = any {
    dispatchDetTask,
    enterLatentRoLoop,
    stepLatentRoIter,
    crystallizeAndAdvance,
    pivotCommitOrgAndSealCrystal__mut,
    dredReopenAndRevoke,
    {
      nondet delta = oneOf(Set(15, 35, 55))
      admitConformalStage(delta)
    },
    spawnSubBranch,
    switchZeroUlpExact,
    enableSpineSubdepth,
  }

  run positiveDualTimescaleLifecycleTest =
    init
      .then(dispatchDetTask)
      .then(enterLatentRoLoop)
      .then(stepLatentRoIter)
      .then(crystallizeAndAdvance)
      .then(pivotCommitOrgAndSealCrystal)
      .then(admitConformalStage(35))
      .then(spawnSubBranch)
      .then(dredReopenAndRevoke)
      .then(switchZeroUlpExact)
      .expect(and {
    invAll,
    (kvPos == 1),
    (dredEpoch == 2),
    (activeSubBranches == 0),
    not(crystalHitFired)
  })
}

module neg_split_stage_conformal_risk_overflow {
  import unified_loop_graph_epistemic_evolution_base.*

  action admitConformalStage__mut(delta: int): bool = all {
    (delta <= tauCert),
    admittedRisk' = (admittedRisk + delta),
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalSealed' = crystalSealed, crystalHitFired' = crystalHitFired,
    tauCert' = tauCert, certRank' = certRank, subdepthActive' = subdepthActive, parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action step = any {
    dispatchDetTask,
    enterLatentRoLoop,
    stepLatentRoIter,
    crystallizeAndAdvance,
    pivotCommitOrgAndSealCrystal,
    dredReopenAndRevoke,
    {
      nondet delta = oneOf(Set(15, 35, 55))
      admitConformalStage__mut(delta)
    },
    spawnSubBranch,
    switchZeroUlpExact,
    enableSpineSubdepth,
  }

  run positiveDualTimescaleLifecycleTest =
    init
      .then(dispatchDetTask)
      .then(enterLatentRoLoop)
      .then(stepLatentRoIter)
      .then(crystallizeAndAdvance)
      .then(pivotCommitOrgAndSealCrystal)
      .then(admitConformalStage(35))
      .then(spawnSubBranch)
      .then(dredReopenAndRevoke)
      .then(switchZeroUlpExact)
      .expect(and {
    invAll,
    (kvPos == 1),
    (dredEpoch == 2),
    (activeSubBranches == 0),
    not(crystalHitFired)
  })
}

module neg_zero_ulp_subdepth_shortcut_leak {
  import unified_loop_graph_epistemic_evolution_base.*

  action enableSpineSubdepth__mut: bool = all {
    subdepthActive' = true,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, dredEpoch' = dredEpoch, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, crystalSealed' = crystalSealed, crystalHitFired' = crystalHitFired,
    admittedRisk' = admittedRisk, tauCert' = tauCert, certRank' = certRank, parentGrantActive' = parentGrantActive, activeSubBranches' = activeSubBranches,
  }

  action step = any {
    dispatchDetTask,
    enterLatentRoLoop,
    stepLatentRoIter,
    crystallizeAndAdvance,
    pivotCommitOrgAndSealCrystal,
    dredReopenAndRevoke,
    {
      nondet delta = oneOf(Set(15, 35, 55))
      admitConformalStage(delta)
    },
    spawnSubBranch,
    switchZeroUlpExact,
    enableSpineSubdepth__mut,
  }

  run positiveDualTimescaleLifecycleTest =
    init
      .then(dispatchDetTask)
      .then(enterLatentRoLoop)
      .then(stepLatentRoIter)
      .then(crystallizeAndAdvance)
      .then(pivotCommitOrgAndSealCrystal)
      .then(admitConformalStage(35))
      .then(spawnSubBranch)
      .then(dredReopenAndRevoke)
      .then(switchZeroUlpExact)
      .expect(and {
    invAll,
    (kvPos == 1),
    (dredEpoch == 2),
    (activeSubBranches == 0),
    not(crystalHitFired)
  })
}

module neg_zombie_subbranch_after_parent_revoke {
  import unified_loop_graph_epistemic_evolution_base.*

  action dredReopenAndRevoke__mut: bool = all {
    (dredEpoch < 4),
    dredEpoch' = (dredEpoch + 1),
    crystalSealed' = false,
    crystalHitFired' = false,
    parentGrantActive' = false,
    kvPos' = kvPos, gdnSteps' = gdnSteps, ropePos' = ropePos, inLatentLoop' = inLatentLoop, gdnRoMode' = gdnRoMode, consecDet' = consecDet,
    maxDetConsec' = maxDetConsec, crystalEpoch' = crystalEpoch, orgIndexed' = orgIndexed, admittedRisk' = admittedRisk, tauCert' = tauCert, certRank' = certRank,
    subdepthActive' = subdepthActive, activeSubBranches' = activeSubBranches,
  }

  action step = any {
    dispatchDetTask,
    enterLatentRoLoop,
    stepLatentRoIter,
    crystallizeAndAdvance,
    pivotCommitOrgAndSealCrystal,
    dredReopenAndRevoke__mut,
    {
      nondet delta = oneOf(Set(15, 35, 55))
      admitConformalStage(delta)
    },
    spawnSubBranch,
    switchZeroUlpExact,
    enableSpineSubdepth,
  }

  run positiveDualTimescaleLifecycleTest =
    init
      .then(dispatchDetTask)
      .then(enterLatentRoLoop)
      .then(stepLatentRoIter)
      .then(crystallizeAndAdvance)
      .then(pivotCommitOrgAndSealCrystal)
      .then(admitConformalStage(35))
      .then(spawnSubBranch)
      .then(dredReopenAndRevoke)
      .then(switchZeroUlpExact)
      .expect(and {
    invAll,
    (kvPos == 1),
    (dredEpoch == 2),
    (activeSubBranches == 0),
    not(crystalHitFired)
  })
}
