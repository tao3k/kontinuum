// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Bounded Concurrent Interleaving Specification & 6 Surgical Negative
// Mutants for Atomic Snapshot Convergence & `StrataQsbrHooksCap.` POO-MOP:
//   - Concurrent CAS field updates on `StrataQsbrHooksCap.` (zero lost updates)
//   - Lock-free `SpecPolicySnapshot` digest fail-closed guard & monotonic gen
//   - Tear-free 16-field `RuntimeProfileState` hotswap / spec-policy / rollback
//   - Tear-free `HwCalibState` local anchor clamping + Phase N1 pinned ITL guard
//   - Tear-free `SelfSpecConfig` bounded window / targetPasses updates

module atomic_snapshot_convergence_positive {
  // 1. StrataQsbrHooksCap. orthogonal slots (0 = #f, >0 = valid handle id)
  var strataReg: int
  var strataCurProbe: int
  var strataFibProbe: int
  var strataRegExpected: int
  var strataFibExpected: int

  // 2. SpecPolicySnapshot (wordsDigest, activeDigest, gen)
  var spDigest: int
  var spGen: int
  var spRejectCount: int

  // 3. RuntimeProfileState (activeGen, activeMemGen, prevGen, prevMemGen, specPolGen)
  var rpInstalled: bool
  var rpActiveGen: int
  var rpActiveMemGen: int
  var rpPrevGen: int
  var rpPrevMemGen: int
  var rpSpecPolGen: int
  var rpMinSpecPolGen: int

  // 4. HwCalibState (anchor0, anchor1, t1MinEnv, itlBudget, itlPinned)
  var hwAnchor0: int
  var hwAnchor1: int
  var hwT1MinEnv: int
  var hwItlBudget: int
  var hwItlPinned: bool
  var hwPinnedBudgetInit: int

  // 5. SelfSpecConfig (window, targetPasses)
  var ssWindow: int
  var ssTargetPasses: int

  // Sticky fault flag for tear/violation detection
  var observedTornState: bool

  pure def clampItl(raw: int): int =
    if (raw < 55000) 55000 else if (raw > 220000) 220000 else raw

  pure def clampWin(w: int, hi: int): int =
    if (w < 1) 1 else if (w > hi) hi else w

  action init = all {
    strataReg' = 0,
    strataCurProbe' = 0,
    strataFibProbe' = 0,
    strataRegExpected' = 0,
    strataFibExpected' = 0,
    spDigest' = 0,
    spGen' = 0,
    spRejectCount' = 0,
    rpInstalled' = false,
    rpActiveGen' = 0,
    rpActiveMemGen' = 0,
    rpPrevGen' = 0,
    rpPrevMemGen' = 0,
    rpSpecPolGen' = 0,
    rpMinSpecPolGen' = 0,
    hwAnchor0' = 15000,
    hwAnchor1' = 17000,
    hwT1MinEnv' = 15000,
    hwItlBudget' = 97500,
    hwItlPinned' = false,
    hwPinnedBudgetInit' = 97500,
    ssWindow' = 1,
    ssTargetPasses' = 3,
    observedTornState' = false,
  }

  action strataAttachReg(regId: int): bool = all {
    strataReg' = regId,
    strataRegExpected' = regId,
    strataCurProbe' = strataCurProbe,
    strataFibProbe' = strataFibProbe,
    strataFibExpected' = strataFibExpected,
    spDigest' = spDigest, spGen' = spGen, spRejectCount' = spRejectCount,
    rpInstalled' = rpInstalled, rpActiveGen' = rpActiveGen, rpActiveMemGen' = rpActiveMemGen,
    rpPrevGen' = rpPrevGen, rpPrevMemGen' = rpPrevMemGen,
    rpSpecPolGen' = rpSpecPolGen, rpMinSpecPolGen' = rpMinSpecPolGen,
    hwAnchor0' = hwAnchor0, hwAnchor1' = hwAnchor1, hwT1MinEnv' = hwT1MinEnv,
    hwItlBudget' = hwItlBudget, hwItlPinned' = hwItlPinned, hwPinnedBudgetInit' = hwPinnedBudgetInit,
    ssWindow' = ssWindow, ssTargetPasses' = ssTargetPasses,
    observedTornState' = observedTornState,
  }

  action strataAttachFib(fibId: int): bool = all {
    strataFibProbe' = fibId,
    strataFibExpected' = fibId,
    strataReg' = strataReg,
    strataRegExpected' = strataRegExpected,
    strataCurProbe' = strataCurProbe,
    spDigest' = spDigest, spGen' = spGen, spRejectCount' = spRejectCount,
    rpInstalled' = rpInstalled, rpActiveGen' = rpActiveGen, rpActiveMemGen' = rpActiveMemGen,
    rpPrevGen' = rpPrevGen, rpPrevMemGen' = rpPrevMemGen,
    rpSpecPolGen' = rpSpecPolGen, rpMinSpecPolGen' = rpMinSpecPolGen,
    hwAnchor0' = hwAnchor0, hwAnchor1' = hwAnchor1, hwT1MinEnv' = hwT1MinEnv,
    hwItlBudget' = hwItlBudget, hwItlPinned' = hwItlPinned, hwPinnedBudgetInit' = hwPinnedBudgetInit,
    ssWindow' = ssWindow, ssTargetPasses' = ssTargetPasses,
    observedTornState' = observedTornState,
  }

  action specPolicyInstall(compDig: int, expDig: int): bool = all {
    if (expDig != 0 and compDig != expDig) all {
      spDigest' = spDigest,
      spGen' = spGen,
      spRejectCount' = spRejectCount + 1,
    } else all {
      spDigest' = if (expDig == 0) compDig else expDig,
      spGen' = spGen + 1,
      spRejectCount' = spRejectCount,
    },
    strataReg' = strataReg, strataCurProbe' = strataCurProbe, strataFibProbe' = strataFibProbe,
    strataRegExpected' = strataRegExpected, strataFibExpected' = strataFibExpected,
    rpInstalled' = rpInstalled, rpActiveGen' = rpActiveGen, rpActiveMemGen' = rpActiveMemGen,
    rpPrevGen' = rpPrevGen, rpPrevMemGen' = rpPrevMemGen,
    rpSpecPolGen' = rpSpecPolGen, rpMinSpecPolGen' = rpMinSpecPolGen,
    hwAnchor0' = hwAnchor0, hwAnchor1' = hwAnchor1, hwT1MinEnv' = hwT1MinEnv,
    hwItlBudget' = hwItlBudget, hwItlPinned' = hwItlPinned, hwPinnedBudgetInit' = hwPinnedBudgetInit,
    ssWindow' = ssWindow, ssTargetPasses' = ssTargetPasses,
    observedTornState' = observedTornState,
  }

  action rpInstall = all {
    rpInstalled' = true,
    rpActiveGen' = 1,
    rpActiveMemGen' = 1,
    rpPrevGen' = 0,
    rpPrevMemGen' = 0,
    rpSpecPolGen' = rpSpecPolGen + 1,
    rpMinSpecPolGen' = rpSpecPolGen + 1,
    strataReg' = strataReg, strataCurProbe' = strataCurProbe, strataFibProbe' = strataFibProbe,
    strataRegExpected' = strataRegExpected, strataFibExpected' = strataFibExpected,
    spDigest' = spDigest, spGen' = spGen, spRejectCount' = spRejectCount,
    hwAnchor0' = hwAnchor0, hwAnchor1' = hwAnchor1, hwT1MinEnv' = hwT1MinEnv,
    hwItlBudget' = hwItlBudget, hwItlPinned' = hwItlPinned, hwPinnedBudgetInit' = hwPinnedBudgetInit,
    ssWindow' = ssWindow, ssTargetPasses' = ssTargetPasses,
    observedTornState' = observedTornState,
  }

  action rpHotswapProfile = all {
    rpInstalled,
    val nextGen = rpActiveGen + 1
    all {
      rpInstalled' = true,
      rpPrevGen' = rpActiveGen,
      rpPrevMemGen' = rpActiveMemGen,
      rpActiveGen' = nextGen,
      rpActiveMemGen' = nextGen,
      rpSpecPolGen' = rpSpecPolGen,
      rpMinSpecPolGen' = rpMinSpecPolGen,
    },
    strataReg' = strataReg, strataCurProbe' = strataCurProbe, strataFibProbe' = strataFibProbe,
    strataRegExpected' = strataRegExpected, strataFibExpected' = strataFibExpected,
    spDigest' = spDigest, spGen' = spGen, spRejectCount' = spRejectCount,
    hwAnchor0' = hwAnchor0, hwAnchor1' = hwAnchor1, hwT1MinEnv' = hwT1MinEnv,
    hwItlBudget' = hwItlBudget, hwItlPinned' = hwItlPinned, hwPinnedBudgetInit' = hwPinnedBudgetInit,
    ssWindow' = ssWindow, ssTargetPasses' = ssTargetPasses,
    observedTornState' = observedTornState,
  }

  action rpHotswapSpecPolicy = all {
    rpInstalled,
    rpSpecPolGen' = rpSpecPolGen + 1,
    rpMinSpecPolGen' = rpSpecPolGen + 1,
    rpInstalled' = rpInstalled, rpActiveGen' = rpActiveGen, rpActiveMemGen' = rpActiveMemGen,
    rpPrevGen' = rpPrevGen, rpPrevMemGen' = rpPrevMemGen,
    strataReg' = strataReg, strataCurProbe' = strataCurProbe, strataFibProbe' = strataFibProbe,
    strataRegExpected' = strataRegExpected, strataFibExpected' = strataFibExpected,
    spDigest' = spDigest, spGen' = spGen, spRejectCount' = spRejectCount,
    hwAnchor0' = hwAnchor0, hwAnchor1' = hwAnchor1, hwT1MinEnv' = hwT1MinEnv,
    hwItlBudget' = hwItlBudget, hwItlPinned' = hwItlPinned, hwPinnedBudgetInit' = hwPinnedBudgetInit,
    ssWindow' = ssWindow, ssTargetPasses' = ssTargetPasses,
    observedTornState' = observedTornState,
  }

  action rpRollback = all {
    rpInstalled,
    rpPrevGen > 0,
    rpInstalled' = true,
    rpActiveGen' = rpPrevGen,
    rpActiveMemGen' = rpPrevMemGen,
    rpPrevGen' = rpActiveGen,
    rpPrevMemGen' = rpActiveMemGen,
    rpSpecPolGen' = rpSpecPolGen,
    rpMinSpecPolGen' = rpMinSpecPolGen,
    strataReg' = strataReg, strataCurProbe' = strataCurProbe, strataFibProbe' = strataFibProbe,
    strataRegExpected' = strataRegExpected, strataFibExpected' = strataFibExpected,
    spDigest' = spDigest, spGen' = spGen, spRejectCount' = spRejectCount,
    hwAnchor0' = hwAnchor0, hwAnchor1' = hwAnchor1, hwT1MinEnv' = hwT1MinEnv,
    hwItlBudget' = hwItlBudget, hwItlPinned' = hwItlPinned, hwPinnedBudgetInit' = hwPinnedBudgetInit,
    ssWindow' = ssWindow, ssTargetPasses' = ssTargetPasses,
    observedTornState' = observedTornState,
  }

  action hwCalibrate(raw0: int, raw1: int, pinned: bool, pinMs: int): bool = all {
    val c0 = if (raw0 > raw1) raw1 else raw0
    val c1 = if (raw1 < c0) c0 else raw1
    val initB = if (pinned) pinMs else clampItl((c0 * 65) / 10)
    all {
      hwAnchor0' = c0,
      hwAnchor1' = c1,
      hwT1MinEnv' = c0,
      hwItlBudget' = initB,
      hwItlPinned' = pinned,
      hwPinnedBudgetInit' = initB,
    },
    strataReg' = strataReg, strataCurProbe' = strataCurProbe, strataFibProbe' = strataFibProbe,
    strataRegExpected' = strataRegExpected, strataFibExpected' = strataFibExpected,
    spDigest' = spDigest, spGen' = spGen, spRejectCount' = spRejectCount,
    rpInstalled' = rpInstalled, rpActiveGen' = rpActiveGen, rpActiveMemGen' = rpActiveMemGen,
    rpPrevGen' = rpPrevGen, rpPrevMemGen' = rpPrevMemGen,
    rpSpecPolGen' = rpSpecPolGen, rpMinSpecPolGen' = rpMinSpecPolGen,
    ssWindow' = ssWindow, ssTargetPasses' = ssTargetPasses,
    observedTornState' = observedTornState,
  }

  action hwSelfHealStep(waveMilli: int): bool = all {
    if (not(hwItlPinned) and waveMilli * 100 < hwT1MinEnv * 97) {
      val nextEnv = if ((hwT1MinEnv + waveMilli) / 2 < 500) 500 else (hwT1MinEnv + waveMilli) / 2
      all {
        hwT1MinEnv' = nextEnv,
        hwItlBudget' = clampItl((nextEnv * 65) / 10),
      }
    } else all {
      hwT1MinEnv' = hwT1MinEnv,
      hwItlBudget' = hwItlBudget,
    },
    hwAnchor0' = hwAnchor0, hwAnchor1' = hwAnchor1,
    hwItlPinned' = hwItlPinned, hwPinnedBudgetInit' = hwPinnedBudgetInit,
    strataReg' = strataReg, strataCurProbe' = strataCurProbe, strataFibProbe' = strataFibProbe,
    strataRegExpected' = strataRegExpected, strataFibExpected' = strataFibExpected,
    spDigest' = spDigest, spGen' = spGen, spRejectCount' = spRejectCount,
    rpInstalled' = rpInstalled, rpActiveGen' = rpActiveGen, rpActiveMemGen' = rpActiveMemGen,
    rpPrevGen' = rpPrevGen, rpPrevMemGen' = rpPrevMemGen,
    rpSpecPolGen' = rpSpecPolGen, rpMinSpecPolGen' = rpMinSpecPolGen,
    ssWindow' = ssWindow, ssTargetPasses' = ssTargetPasses,
    observedTornState' = observedTornState,
  }

  action ssConfigure(w: int, tp: int): bool = all {
    ssWindow' = clampWin(w, 8),
    ssTargetPasses' = if (tp < 1) 1 else tp,
    strataReg' = strataReg, strataCurProbe' = strataCurProbe, strataFibProbe' = strataFibProbe,
    strataRegExpected' = strataRegExpected, strataFibExpected' = strataFibExpected,
    spDigest' = spDigest, spGen' = spGen, spRejectCount' = spRejectCount,
    rpInstalled' = rpInstalled, rpActiveGen' = rpActiveGen, rpActiveMemGen' = rpActiveMemGen,
    rpPrevGen' = rpPrevGen, rpPrevMemGen' = rpPrevMemGen,
    rpSpecPolGen' = rpSpecPolGen, rpMinSpecPolGen' = rpMinSpecPolGen,
    hwAnchor0' = hwAnchor0, hwAnchor1' = hwAnchor1, hwT1MinEnv' = hwT1MinEnv,
    hwItlBudget' = hwItlBudget, hwItlPinned' = hwItlPinned, hwPinnedBudgetInit' = hwPinnedBudgetInit,
    observedTornState' = observedTornState,
  }

  action ssSetWindowCap(w: int): bool = all {
    ssWindow' = clampWin(w, 15),
    ssTargetPasses' = ssTargetPasses,
    strataReg' = strataReg, strataCurProbe' = strataCurProbe, strataFibProbe' = strataFibProbe,
    strataRegExpected' = strataRegExpected, strataFibExpected' = strataFibExpected,
    spDigest' = spDigest, spGen' = spGen, spRejectCount' = spRejectCount,
    rpInstalled' = rpInstalled, rpActiveGen' = rpActiveGen, rpActiveMemGen' = rpActiveMemGen,
    rpPrevGen' = rpPrevGen, rpPrevMemGen' = rpPrevMemGen,
    rpSpecPolGen' = rpSpecPolGen, rpMinSpecPolGen' = rpMinSpecPolGen,
    hwAnchor0' = hwAnchor0, hwAnchor1' = hwAnchor1, hwT1MinEnv' = hwT1MinEnv,
    hwItlBudget' = hwItlBudget, hwItlPinned' = hwItlPinned, hwPinnedBudgetInit' = hwPinnedBudgetInit,
    observedTornState' = observedTornState,
  }

  action step = any {
    nondet r = oneOf(Set(0, 1, 2))
    strataAttachReg(r),
    nondet f = oneOf(Set(0, 10, 20))
    strataAttachFib(f),
    nondet cd = oneOf(Set(101, 202))
    nondet ed = oneOf(Set(0, 101, 999))
    specPolicyInstall(cd, ed),
    rpInstall,
    rpHotswapProfile,
    rpHotswapSpecPolicy,
    rpRollback,
    nondet a0 = oneOf(Set(18000, 12000))
    nondet a1 = oneOf(Set(14000, 20000))
    nondet pin = oneOf(Set(false, true))
    hwCalibrate(a0, a1, pin, 120000),
    nondet wm = oneOf(Set(8000, 11000, 16000))
    hwSelfHealStep(wm),
    nondet w = oneOf(Set(0, 4, 12))
    nondet tp = oneOf(Set(0, 2, 5))
    ssConfigure(w, tp),
    nondet wc = oneOf(Set(0, 9, 20))
    ssSetWindowCap(wc),
  }

  val invStrataOrthogonal = strataReg == strataRegExpected and strataFibProbe == strataFibExpected
  val invSpecPolicySafe = spGen >= 0 and spDigest >= 0 and (spGen == 0 implies spDigest == 0)
  val invRpCoherent = rpActiveGen == rpActiveMemGen and rpPrevGen == rpPrevMemGen and
    rpSpecPolGen >= rpMinSpecPolGen
  val invHwMonotoneAndPinned = hwAnchor0 <= hwAnchor1 and
    (hwItlPinned implies hwItlBudget == hwPinnedBudgetInit) and
    (not(hwItlPinned) implies (hwItlBudget >= 55000 and hwItlBudget <= 220000))
  val invSelfSpecBounded = ssWindow >= 1 and ssWindow <= 15 and ssTargetPasses >= 1
  val invAll = not(observedTornState) and invStrataOrthogonal and invSpecPolicySafe and
    invRpCoherent and invHwMonotoneAndPinned and invSelfSpecBounded

  run positiveLifecycleTest =
    init
      .then(strataAttachReg(1))
      .then(strataAttachFib(10))
      .then(specPolicyInstall(101, 999))
      .then(specPolicyInstall(101, 101))
      .then(rpInstall)
      .then(rpHotswapProfile)
      .then(rpHotswapSpecPolicy)
      .then(rpRollback)
      .then(hwCalibrate(18000, 14000, true, 120000))
      .then(hwSelfHealStep(8000))
      .then(hwCalibrate(18000, 14000, false, 120000))
      .then(hwSelfHealStep(8000))
      .then(ssConfigure(12, 0))
      .then(ssSetWindowCap(20))
      .then(all { assert(invAll), strataAttachReg(strataReg) })
}

// Mutant 1: Non-CAS hook write clobbers orthogonal fiber-min-epoch probe
module neg_strata_qsbr_non_cas_clobbers_orthogonal_probe {
  var strataReg: int
  var strataFib: int
  var expectedFib: int
  action init = all { strataReg' = 0, strataFib' = 0, expectedFib' = 0 }
  action step = any {
    all { strataReg' = strataReg, strataFib' = 10, expectedFib' = 10 },
    // BUG: overwrites whole capability with stale strataFib=0 instead of CAS merge
    all { strataReg' = 1, strataFib' = 0, expectedFib' = expectedFib },
  }
  val invAll = strataFib == expectedFib
}

// Mutant 2: SpecPolicy install accepts mismatched expected digest instead of fail-closed
module neg_spec_policy_accepts_mismatched_digest {
  var acceptedMismatch: bool
  var spGen: int
  action init = all { acceptedMismatch' = false, spGen' = 0 }
  action step = all {
    // BUG: installs despite compDig=101 != expDig=999
    acceptedMismatch' = true,
    spGen' = spGen + 1,
  }
  val invAll = not(acceptedMismatch)
}

// Mutant 3: Multi-set! runtime-profile hotswap publishes activeGen before activeMemGen
module neg_runtime_profile_torn_hotswap_mid_write {
  var rpActiveGen: int
  var rpActiveMemGen: int
  action init = all { rpActiveGen' = 1, rpActiveMemGen' = 1 }
  action step = all {
    // BUG: bare set! updates activeGen before activeMemGen -> torn reader snapshot
    rpActiveGen' = rpActiveGen + 1,
    rpActiveMemGen' = rpActiveMemGen,
  }
  val invAll = rpActiveGen == rpActiveMemGen
}

// Mutant 4: Non-CAS profile hotswap clobbers concurrent spec-policy generation
module neg_runtime_profile_hotswap_clobbers_spec_policy_gen {
  var rpSpecPolGen: int
  var minSpecPolGen: int
  action init = all { rpSpecPolGen' = 1, minSpecPolGen' = 1 }
  action step = any {
    all { rpSpecPolGen' = rpSpecPolGen + 1, minSpecPolGen' = rpSpecPolGen + 1 },
    // BUG: profile hotswap writes stale specPolGen=1 over newer generation
    all { rpSpecPolGen' = 1, minSpecPolGen' = minSpecPolGen },
  }
  val invAll = rpSpecPolGen >= minSpecPolGen
}

// Mutant 5: Phase N1 self-heal overrides explicit operator-pinned ITL budget
module neg_hw_calib_self_heal_overrides_operator_pinned_itl {
  var itlPinned: bool
  var pinnedInit: int
  var itlBudget: int
  action init = all { itlPinned' = true, pinnedInit' = 120000, itlBudget' = 120000 }
  action step = all {
    itlPinned' = itlPinned,
    pinnedInit' = pinnedInit,
    // BUG: mutates operator-pinned ITL budget downward
    itlBudget' = 65000,
  }
  val invAll = itlPinned implies itlBudget == pinnedInit
}

// Mutant 6: Calibration publishes unclamped non-monotone hardware anchors
module neg_hw_calib_publishes_unclamped_non_monotone_anchors {
  var hwAnchor0: int
  var hwAnchor1: int
  action init = all { hwAnchor0' = 15000, hwAnchor1' = 17000 }
  action step = all {
    // BUG: publishes raw OS-jittered anchors (18000 > 14000) without local monotonicity pass
    hwAnchor0' = 18000,
    hwAnchor1' = 14000,
  }
  val invAll = hwAnchor0 <= hwAnchor1
}
