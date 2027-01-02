// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXI (Wave-14, Defect M23a-M23d):
// Coherent HTTP Short-Circuit Config-Epoch Binding, Dirty-Cone Install Guard,
// Output-Constraint Firewall & Wave-Scoped Speculative Branch Cold-Miss Liveness.

module coherent_http_short_circuit_branch_liveness_spec {

  val MAX_BRANCHES: int = 8
  val MASK_UNIVERSE: int = 15 // 4 fact-cone bits (1, 2, 4, 8)

  var activeBranches: int
  var committedEpoch: int
  var waveLeaseEpoch: int
  var waveLeaseCount: int

  var worldEpoch: int
  var dirtyMask: int
  var policyEpoch: int
  var activeThinking: bool
  var activeProjMode: int
  var activeGdnSoftLimit: int

  var slotOccupied: bool
  var slotConeMask: int
  var slotWorldEpoch: int
  var slotPolicyEpoch: int

  var dirtyInstallPoisons: int
  var configStaleHits: int
  var crossBranchLeaks: int
  var staleEpochClobbers: int
  var unnecessaryConfigWipes: int
  var constraintViolations: int
  var blockedDirtyInstalls: int
  var blockedConfigStale: int
  var coldMissReleases: int

  // Pure bitwise overlap on 4-bit cones (bits 1, 2, 4, 8).
  pure def bitSet(m: int, b: int): bool =
    ((m / b) % 2) == 1

  pure def masksOverlap(a: int, b: int): bool =
    (bitSet(a, 1) and bitSet(b, 1)) or
    (bitSet(a, 2) and bitSet(b, 2)) or
    (bitSet(a, 4) and bitSet(b, 4)) or
    (bitSet(a, 8) and bitSet(b, 8))

  pure def maskOr(a: int, b: int): int =
    (if (bitSet(a, 1) or bitSet(b, 1)) 1 else 0) +
    (if (bitSet(a, 2) or bitSet(b, 2)) 2 else 0) +
    (if (bitSet(a, 4) or bitSet(b, 4)) 4 else 0) +
    (if (bitSet(a, 8) or bitSet(b, 8)) 8 else 0)

  pure def maskDiff(a: int, b: int): int =
    (if (bitSet(a, 1) and not(bitSet(b, 1))) 1 else 0) +
    (if (bitSet(a, 2) and not(bitSet(b, 2))) 2 else 0) +
    (if (bitSet(a, 4) and not(bitSet(b, 4))) 4 else 0) +
    (if (bitSet(a, 8) and not(bitSet(b, 8))) 8 else 0)

  action init = all {
    activeBranches' = 0,
    committedEpoch' = 1,
    waveLeaseEpoch' = 0,
    waveLeaseCount' = 0,
    worldEpoch' = 1,
    dirtyMask' = 0,
    policyEpoch' = 1,
    activeThinking' = true,
    activeProjMode' = 1,
    activeGdnSoftLimit' = 8,
    slotOccupied' = false,
    slotConeMask' = 0,
    slotWorldEpoch' = 0,
    slotPolicyEpoch' = 0,
    dirtyInstallPoisons' = 0,
    configStaleHits' = 0,
    crossBranchLeaks' = 0,
    staleEpochClobbers' = 0,
    unnecessaryConfigWipes' = 0,
    constraintViolations' = 0,
    blockedDirtyInstalls' = 0,
    blockedConfigStale' = 0,
    coldMissReleases' = 0,
  }

  action keepServingVars = all {
    worldEpoch' = worldEpoch,
    dirtyMask' = dirtyMask,
    policyEpoch' = policyEpoch,
    activeThinking' = activeThinking,
    activeProjMode' = activeProjMode,
    activeGdnSoftLimit' = activeGdnSoftLimit,
    slotOccupied' = slotOccupied,
    slotConeMask' = slotConeMask,
    slotWorldEpoch' = slotWorldEpoch,
    slotPolicyEpoch' = slotPolicyEpoch,
    dirtyInstallPoisons' = dirtyInstallPoisons,
    configStaleHits' = configStaleHits,
    unnecessaryConfigWipes' = unnecessaryConfigWipes,
    constraintViolations' = constraintViolations,
    blockedDirtyInstalls' = blockedDirtyInstalls,
    blockedConfigStale' = blockedConfigStale,
  }

  action keepBranchVars = all {
    activeBranches' = activeBranches,
    committedEpoch' = committedEpoch,
    waveLeaseEpoch' = waveLeaseEpoch,
    waveLeaseCount' = waveLeaseCount,
    crossBranchLeaks' = crossBranchLeaks,
    staleEpochClobbers' = staleEpochClobbers,
    coldMissReleases' = coldMissReleases,
  }

  // M23a: Fork speculative wave with lease count k in 1..4.
  action forkWave(k: int): bool = all {
    k >= 1,
    k <= 4,
    if (activeBranches + k <= MAX_BRANCHES) all {
      activeBranches' = activeBranches + k,
      committedEpoch' = committedEpoch,
      waveLeaseEpoch' = committedEpoch,
      waveLeaseCount' = k,
      crossBranchLeaks' = crossBranchLeaks,
      staleEpochClobbers' = staleEpochClobbers,
      coldMissReleases' = coldMissReleases,
    } else keepBranchVars,
    keepServingVars,
  }

  // M23a: Verified winner commits on current epoch -> resets activeBranches=0 & bumps epoch.
  action commitWinner(baseEp: int): bool = all {
    if (baseEp == committedEpoch and activeBranches > 0) all {
      activeBranches' = 0,
      committedEpoch' = committedEpoch + 1,
      waveLeaseEpoch' = waveLeaseEpoch,
      waveLeaseCount' = waveLeaseCount,
      crossBranchLeaks' = crossBranchLeaks,
      staleEpochClobbers' = staleEpochClobbers,
      coldMissReleases' = coldMissReleases,
    } else keepBranchVars,
    keepServingVars,
  }

  // M23a: Cold miss / unverified wave finishes -> releases ONLY if still on waveEpoch!
  action releaseColdMiss(waveEp: int, k: int): bool = all {
    k >= 1,
    k <= 4,
    if (waveEp == committedEpoch) all {
      val dec = if (k <= activeBranches) k else activeBranches
      all {
        activeBranches' = activeBranches - dec,
        committedEpoch' = committedEpoch,
        waveLeaseEpoch' = 0,
        waveLeaseCount' = 0,
        crossBranchLeaks' = crossBranchLeaks,
        staleEpochClobbers' = staleEpochClobbers,
        coldMissReleases' = coldMissReleases + 1,
      }
    } else all {
      // Stale epoch release: zero-cost no-op, NEVER clobbers newer epoch's activeBranches!
      activeBranches' = activeBranches,
      committedEpoch' = committedEpoch,
      waveLeaseEpoch' = waveLeaseEpoch,
      waveLeaseCount' = waveLeaseCount,
      crossBranchLeaks' = crossBranchLeaks,
      staleEpochClobbers' = staleEpochClobbers,
      coldMissReleases' = coldMissReleases,
    },
    keepServingVars,
  }

  // M23b: Install short-circuit morphism fenced by dirtyMask + compileWorldEpoch.
  action installSlot(coneMask: int, compileEp: int): bool = all {
    coneMask >= 1,
    coneMask <= MASK_UNIVERSE,
    keepBranchVars,
    if (not(masksOverlap(coneMask, dirtyMask)) and (compileEp == 0 or compileEp == worldEpoch)) all {
      slotOccupied' = true,
      slotConeMask' = coneMask,
      slotWorldEpoch' = worldEpoch,
      slotPolicyEpoch' = policyEpoch,
      blockedDirtyInstalls' = blockedDirtyInstalls,
    } else all {
      slotOccupied' = slotOccupied,
      slotConeMask' = slotConeMask,
      slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch,
      blockedDirtyInstalls' = blockedDirtyInstalls + 1,
    },
    worldEpoch' = worldEpoch,
    dirtyMask' = dirtyMask,
    policyEpoch' = policyEpoch,
    activeThinking' = activeThinking,
    activeProjMode' = activeProjMode,
    activeGdnSoftLimit' = activeGdnSoftLimit,
    dirtyInstallPoisons' = dirtyInstallPoisons,
    configStaleHits' = configStaleHits,
    unnecessaryConfigWipes' = unnecessaryConfigWipes,
    constraintViolations' = constraintViolations,
    blockedConfigStale' = blockedConfigStale,
  }

  // M23b + M9: External fact mutation shifts worldEpoch & revokes overlapping slot.
  action factMutation(factMask: int): bool = all {
    factMask >= 1,
    factMask <= MASK_UNIVERSE,
    keepBranchVars,
    val revoke = slotOccupied and masksOverlap(slotConeMask, factMask)
    all {
      worldEpoch' = worldEpoch + 1,
      dirtyMask' = maskOr(dirtyMask, factMask),
      slotOccupied' = if (revoke) false else slotOccupied,
      slotConeMask' = if (revoke) 0 else slotConeMask,
      slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch,
      policyEpoch' = policyEpoch,
      activeThinking' = activeThinking,
      activeProjMode' = activeProjMode,
      activeGdnSoftLimit' = activeGdnSoftLimit,
      dirtyInstallPoisons' = dirtyInstallPoisons,
      configStaleHits' = configStaleHits,
      unnecessaryConfigWipes' = unnecessaryConfigWipes,
      constraintViolations' = constraintViolations,
      blockedDirtyInstalls' = blockedDirtyInstalls,
      blockedConfigStale' = blockedConfigStale,
    },
  }

  // Surgical re-verification clears verified bits from dirtyMask.
  action reverifyCone(revMask: int): bool = all {
    keepBranchVars,
    worldEpoch' = worldEpoch,
    dirtyMask' = maskDiff(dirtyMask, revMask),
    slotOccupied' = slotOccupied,
    slotConeMask' = slotConeMask,
    slotWorldEpoch' = slotWorldEpoch,
    slotPolicyEpoch' = slotPolicyEpoch,
    policyEpoch' = policyEpoch,
    activeThinking' = activeThinking,
    activeProjMode' = activeProjMode,
    activeGdnSoftLimit' = activeGdnSoftLimit,
    dirtyInstallPoisons' = dirtyInstallPoisons,
    configStaleHits' = configStaleHits,
    unnecessaryConfigWipes' = unnecessaryConfigWipes,
    constraintViolations' = constraintViolations,
    blockedDirtyInstalls' = blockedDirtyInstalls,
    blockedConfigStale' = blockedConfigStale,
  }

  // M23c: Hot-reload config separating semantic flips from GDN resource-only tweaks.
  action reloadConfig(nextTh: bool, nextProj: int, nextGdn: int): bool = all {
    keepBranchVars,
    val semChanged = (nextTh != activeThinking) or (nextProj != activeProjMode)
    all {
      worldEpoch' = worldEpoch,
      dirtyMask' = dirtyMask,
      activeThinking' = nextTh,
      activeProjMode' = nextProj,
      activeGdnSoftLimit' = nextGdn,
      policyEpoch' = if (semChanged) policyEpoch + 1 else policyEpoch,
      slotOccupied' = slotOccupied,
      slotConeMask' = slotConeMask,
      slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch,
      dirtyInstallPoisons' = dirtyInstallPoisons,
      configStaleHits' = configStaleHits,
      unnecessaryConfigWipes' = unnecessaryConfigWipes,
      constraintViolations' = constraintViolations,
      blockedDirtyInstalls' = blockedDirtyInstalls,
      blockedConfigStale' = blockedConfigStale,
    },
  }

  // M23b + M23c: Attempt HTTP short-circuit serve with arbitrary reqMask, banSubstr, stopSeqs, reqThinking.
  action tryServeHttp(reqMask: int, hasBan: bool, hasStop: bool, reqTh: bool): bool = all {
    keepBranchVars,
    val specOk = not(hasBan) and not(hasStop) and (reqTh == activeThinking)
    val coneOk = not(masksOverlap(reqMask, dirtyMask)) and not(masksOverlap(slotConeMask, dirtyMask))
    val polOk  = slotPolicyEpoch == policyEpoch
    all {
      blockedConfigStale' = if (specOk and slotOccupied and coneOk and not(polOk))
                              blockedConfigStale + 1 else blockedConfigStale,
      worldEpoch' = worldEpoch,
      dirtyMask' = dirtyMask,
      policyEpoch' = policyEpoch,
      activeThinking' = activeThinking,
      activeProjMode' = activeProjMode,
      activeGdnSoftLimit' = activeGdnSoftLimit,
      slotOccupied' = slotOccupied,
      slotConeMask' = slotConeMask,
      slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch,
      dirtyInstallPoisons' = dirtyInstallPoisons,
      configStaleHits' = configStaleHits,
      unnecessaryConfigWipes' = unnecessaryConfigWipes,
      constraintViolations' = constraintViolations,
      blockedDirtyInstalls' = blockedDirtyInstalls,
    },
  }

  action step = {
    nondet k = oneOf(Set(1, 2, 3, 4))
    nondet m = oneOf(Set(1, 2, 4, 8))
    nondet rm = oneOf(Set(0, 1, 2, 4))
    nondet th = oneOf(Set(true, false))
    nondet pm = oneOf(Set(0, 1))
    nondet gdn = oneOf(Set(2, 4, 8, 16))
    nondet ban = oneOf(Set(true, false))
    nondet stp = oneOf(Set(true, false))
    any {
      forkWave(k),
      commitWinner(committedEpoch),
      commitWinner(committedEpoch - 1),
      releaseColdMiss(committedEpoch, k),
      releaseColdMiss(committedEpoch - 1, k),
      installSlot(m, worldEpoch),
      installSlot(m, worldEpoch - 1),
      factMutation(m),
      reverifyCone(m),
      reloadConfig(th, pm, gdn),
      tryServeHttp(rm, ban, stp, th),
    }
  }

  // Joint Invariants
  val invBranchBounds: bool = activeBranches >= 0 and activeBranches <= MAX_BRANCHES
  val invZeroPoisons: bool = dirtyInstallPoisons == 0
  val invZeroStaleConfig: bool = configStaleHits == 0
  val invZeroLeaks: bool = crossBranchLeaks == 0 and staleEpochClobbers == 0
  val invZeroConstraintViolations: bool = constraintViolations == 0
  val invZeroUnnecessaryWipes: bool = unnecessaryConfigWipes == 0
  val invSlotNeverDirtyWhenOccupied: bool =
    not(slotOccupied) or not(masksOverlap(slotConeMask, dirtyMask))

  val invAll: bool =
    invBranchBounds and invZeroPoisons and invZeroStaleConfig and
    invZeroLeaks and invZeroConstraintViolations and
    invZeroUnnecessaryWipes and invSlotNeverDirtyWhenOccupied

  // Adversarial Run Tests
  run coldMissFloodNeverStarvesBranchPoolTest = {
    init
    .then(forkWave(4))
    .then(releaseColdMiss(1, 4))
    .then(forkWave(4))
    .then(releaseColdMiss(1, 4))
    .then(forkWave(4))
    .then(releaseColdMiss(1, 4))
    .then(forkWave(4))
    .then(commitWinner(1))
    .then(all {
      assert(activeBranches == 0),
      assert(committedEpoch == 2),
      assert(coldMissReleases == 3),
      assert(invAll),
      keepBranchVars,
      keepServingVars,
    })
  }

  run staleEpochReleasePreservesNewerWaveTest = {
    init
    .then(forkWave(4))
    .then(commitWinner(1))     // epoch 1 -> 2, active=0
    .then(forkWave(3))         // newer wave on epoch 2, active=3
    .then(releaseColdMiss(1, 4)) // delayed stale wave from epoch 1 arrives!
    .then(all {
      assert(committedEpoch == 2),
      assert(activeBranches == 3), // MUST remain 3!
      assert(invAll),
      keepBranchVars,
      keepServingVars,
    })
  }

  run dirtyConeInstallBlockedTest = {
    init
    .then(factMutation(2))     // bit 2 dirty, worldEpoch=2
    .then(installSlot(2, 2))   // overlapping dirty cone -> blocked!
    .then(installSlot(4, 1))   // clean cone but stale compileEpoch 1 != 2 -> blocked!
    .then(installSlot(4, 2))   // clean cone & fresh worldEpoch -> admitted!
    .then(all {
      assert(blockedDirtyInstalls == 2),
      assert(slotOccupied == true),
      assert(slotConeMask == 4),
      assert(invAll),
      keepBranchVars,
      keepServingVars,
    })
  }

  run semanticReloadBlocksStaleSlotWhileGdnReloadKeepsWarmTest = {
    init
    .then(installSlot(1, 1))
    .then(reloadConfig(true, 1, 4))  // resource-only GDN shrink: policyEpoch stays 1
    .then(tryServeHttp(0, false, false, true))
    .then(reloadConfig(false, 1, 4)) // semantic thinking flip: policyEpoch -> 2
    .then(tryServeHttp(0, false, false, false))
    .then(all {
      assert(policyEpoch == 2),
      assert(blockedConfigStale == 1),
      assert(unnecessaryConfigWipes == 0),
      assert(invAll),
      keepBranchVars,
      keepServingVars,
    })
  }

  run outputConstraintFirewallTest = {
    init
    .then(installSlot(1, 1))
    .then(tryServeHttp(1, true, false, true))
    .then(tryServeHttp(1, false, true, true))
    .then(tryServeHttp(1, false, false, false))
    .then(all {
      assert(constraintViolations == 0),
      assert(invAll),
      keepBranchVars,
      keepServingVars,
    })
  }
}
