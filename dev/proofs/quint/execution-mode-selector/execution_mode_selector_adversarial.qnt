/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Adversarial Counter-Example & Negative-Control Mutants for Quint Spec #11
 * (`execution_mode_selector.qnt`): encodes the exact architectural failure
 * modes surfaced in Phase F & Step D directly as model-checked counterexamples!
 */

module execution_mode_selector_adversarial {
  import execution_mode_selector.* from "./execution_mode_selector"

  /* Mutant 1: Unconditional w=4 speculation at high concurrency (R=4, rows=20 > B_RIDGE=10)
   * on low-overlap requests -> reproduces the Phase F 3B high-concurrency regression! */
  action buggyAlwaysSpecAtHighConcurrency: bool = {
    val act = activeSet(reqActive)
    val wAll4 = REQS.mapBy(_ => 4)
    val wZero = REQS.mapBy(_ => 0)
    val rows4 = totalRowsOf(act, wAll4)
    val rows0 = totalRowsOf(act, wZero)
    val toks4 = totalToksX10(act, reqHighOverlap, wAll4)
    val toks0 = totalToksX10(act, reqHighOverlap, wZero)
    val costDom = (tWave(rows4) * toks0 <= tWave(rows0) * toks4)
    all {
      act.size() >= 3,
      reqActive'            = reqActive,
      reqHighOverlap'       = reqHighOverlap,
      reqTightSla'          = reqTightSla,
      reqCommittedSlabs'    = reqCommittedSlabs,
      reqScratchSlabs'      = reqScratchSlabs,
      slabRefcount'         = slabRefcount,
      spineLive'            = spineLive,
      currentMode'          = "M3_coalesced_spec",
      wavesInMode'          = 1,
      totalWaves'           = totalWaves + 1,
      totalSwitches'        = totalSwitches,
      lastWaveCostDominant' = costDom,
      lastWaveOverloaded'   = (rows4 > B_RIDGE and not(costDom)),
      lastWaveSlaSafe'      = lastWaveSlaSafe,
      tailAliased'          = tailAliased,
    }
  }

  /* Mutant 2: Naive tau-only selector picks M3 whenever expected tau > 1.0 (toks > toks0),
   * ignoring that T_wave(rows) grew faster than expected tokens -> caught by invCostDominanceSelection! */
  action buggyTauOnlySelector: bool = {
    val act = activeSet(reqActive)
    val wAll4 = REQS.mapBy(_ => 4)
    val wZero = REQS.mapBy(_ => 0)
    val rows4 = totalRowsOf(act, wAll4)
    val rows0 = totalRowsOf(act, wZero)
    val toks4 = totalToksX10(act, reqHighOverlap, wAll4)
    val toks0 = totalToksX10(act, reqHighOverlap, wZero)
    all {
      toks4 > toks0, /* tau > 1.0 holds! Yet J(M3) > J(M1)! */
      reqActive'            = reqActive,
      reqHighOverlap'       = reqHighOverlap,
      reqTightSla'          = reqTightSla,
      reqCommittedSlabs'    = reqCommittedSlabs,
      reqScratchSlabs'      = reqScratchSlabs,
      slabRefcount'         = slabRefcount,
      spineLive'            = spineLive,
      currentMode'          = "M3_coalesced_spec",
      wavesInMode'          = 1,
      totalWaves'           = totalWaves + 1,
      totalSwitches'        = totalSwitches,
      lastWaveCostDominant' = (tWave(rows4) * toks0 <= tWave(rows0) * toks4),
      lastWaveOverloaded'   = lastWaveOverloaded,
      lastWaveSlaSafe'      = lastWaveSlaSafe,
      tailAliased'          = tailAliased,
    }
  }

  /* Mutant 3: Zero-hysteresis controller flips mode every single wave -> caught by invBoundedSwitchRate! */
  action buggyZeroHysteresisFlip: bool = {
    val nextMode = if (currentMode == "M1_lineage") "M3_coalesced_spec" else "M1_lineage"
    all {
      reqActive'            = reqActive,
      reqHighOverlap'       = reqHighOverlap,
      reqTightSla'          = reqTightSla,
      reqCommittedSlabs'    = reqCommittedSlabs,
      reqScratchSlabs'      = reqScratchSlabs,
      slabRefcount'         = slabRefcount,
      spineLive'            = spineLive,
      currentMode'          = nextMode,
      wavesInMode'          = 1,
      totalWaves'           = totalWaves + 1,
      totalSwitches'        = totalSwitches + 1,
      lastWaveCostDominant' = lastWaveCostDominant,
      lastWaveOverloaded'   = lastWaveOverloaded,
      lastWaveSlaSafe'      = lastWaveSlaSafe,
      tailAliased'          = tailAliased,
    }
  }

  /* Mutant 4: Mode transition drops scratch slab refcount accounting -> caught by invExactRefcountConservation! */
  action buggyModeSwitchLeaksSlab: bool = all {
    reqActive'            = reqActive,
    reqHighOverlap'       = reqHighOverlap,
    reqTightSla'          = reqTightSla,
    reqCommittedSlabs'    = reqCommittedSlabs,
    reqScratchSlabs'      = reqScratchSlabs,
    slabRefcount'         = slabRefcount.set(8, slabRefcount.get(8) + 1),
    spineLive'            = spineLive,
    currentMode'          = "M1_lineage",
    wavesInMode'          = 1,
    totalWaves'           = totalWaves + 1,
    totalSwitches'        = totalSwitches,
    lastWaveCostDominant' = lastWaveCostDominant,
    lastWaveOverloaded'   = lastWaveOverloaded,
    lastWaveSlaSafe'      = lastWaveSlaSafe,
    tailAliased'          = tailAliased,
  }

  /* Mutant 5: Heterogeneous wave aliases writable tails across requests -> caught by invDisjointWritableTails! */
  action buggyHeteroWaveCrossAliasing: bool = all {
    reqActive'            = reqActive,
    reqHighOverlap'       = reqHighOverlap,
    reqTightSla'          = reqTightSla,
    reqCommittedSlabs'    = reqCommittedSlabs,
    reqScratchSlabs'      = reqScratchSlabs,
    slabRefcount'         = slabRefcount,
    spineLive'            = spineLive,
    currentMode'          = "M3_coalesced_spec",
    wavesInMode'          = 1,
    totalWaves'           = totalWaves + 1,
    totalSwitches'        = totalSwitches,
    lastWaveCostDominant' = lastWaveCostDominant,
    lastWaveOverloaded'   = lastWaveOverloaded,
    lastWaveSlaSafe'      = lastWaveSlaSafe,
    tailAliased'          = true,
  }

  /* Mutant 6: SLA-blind coalescing delays tight-deadline request behind heavy >B_RIDGE speculative wave. */
  action buggySlaBlindCoalescing: bool = all {
    activeSet(reqActive).exists(r => reqTightSla.get(r)),
    reqActive'            = reqActive,
    reqHighOverlap'       = reqHighOverlap,
    reqTightSla'          = reqTightSla,
    reqCommittedSlabs'    = reqCommittedSlabs,
    reqScratchSlabs'      = reqScratchSlabs,
    slabRefcount'         = slabRefcount,
    spineLive'            = spineLive,
    currentMode'          = "M3_coalesced_spec",
    wavesInMode'          = 1,
    totalWaves'           = totalWaves + 1,
    totalSwitches'        = totalSwitches,
    lastWaveCostDominant' = lastWaveCostDominant,
    lastWaveOverloaded'   = lastWaveOverloaded,
    lastWaveSlaSafe'      = false,
    tailAliased'          = tailAliased,
  }

  /* Mutant 7: Draining all requests and closing spine leaves orphan pin -> caught by invZeroLeakWhenDrained! */
  action buggyDrainLeavesOrphanPin: bool = all {
    not(spineLive),
    REQS.forall(r => not(reqActive.get(r))),
    reqActive'            = reqActive,
    reqHighOverlap'       = reqHighOverlap,
    reqTightSla'          = reqTightSla,
    reqCommittedSlabs'    = reqCommittedSlabs,
    reqScratchSlabs'      = reqScratchSlabs,
    slabRefcount'         = slabRefcount.set(SPINE_SLAB, 1),
    spineLive'            = spineLive,
    currentMode'          = currentMode,
    wavesInMode'          = wavesInMode,
    totalWaves'           = totalWaves,
    totalSwitches'        = totalSwitches,
    lastWaveCostDominant' = lastWaveCostDominant,
    lastWaveOverloaded'   = lastWaveOverloaded,
    lastWaveSlaSafe'      = lastWaveSlaSafe,
    tailAliased'          = tailAliased,
  }

  /* ===================== Executable Adversarial & Clean Tests ===================== */

  run test_mutant1_always_spec_high_concurrency =
    init
      .then(admitReq(1, false, false))
      .then(admitReq(2, false, false))
      .then(admitReq(3, false, false))
      .then(admitReq(4, false, false))
      .then(buggyAlwaysSpecAtHighConcurrency)
      .expect(not(invNoRidgeOverloadRegression) and not(invCostDominanceSelection))

  run test_mutant2_tau_only_selector_trap =
    init
      .then(admitReq(1, false, false))
      .then(admitReq(2, false, false))
      .then(admitReq(3, false, false))
      .then(admitReq(4, false, false))
      .then(buggyTauOnlySelector)
      .expect(not(invCostDominanceSelection))

  run test_mutant3_zero_hysteresis_thrash =
    init
      .then(buggyZeroHysteresisFlip)
      .then(buggyZeroHysteresisFlip)
      .then(buggyZeroHysteresisFlip)
      .expect(not(invBoundedSwitchRate))

  run test_mutant4_mode_switch_leaks_slab =
    init
      .then(admitReq(1, true, false))
      .then(buggyModeSwitchLeaksSlab)
      .expect(not(invExactRefcountConservation))

  run test_mutant5_hetero_wave_cross_aliasing =
    init
      .then(admitReq(1, true, false))
      .then(admitReq(2, false, false))
      .then(buggyHeteroWaveCrossAliasing)
      .expect(not(invDisjointWritableTails))

  run test_mutant6_sla_blind_coalescing =
    init
      .then(admitReq(1, true, true))
      .then(admitReq(2, true, false))
      .then(admitReq(3, true, false))
      .then(buggySlaBlindCoalescing)
      .expect(not(invSlaBudgetRespected))

  run test_mutant7_drain_orphan_pin =
    init
      .then(closeSpine)
      .then(buggyDrainLeavesOrphanPin)
      .expect(not(invZeroLeakWhenDrained))

  run test_clean_heterogeneous_mixed_wave_and_drain =
    init
      .then(admitReq(1, true, false))
      .then(admitReq(2, true, false))
      .then(admitReq(3, false, false))
      .then(admitReq(4, false, false))
      .then(runSelectedWave)
      .then(runSelectedWave)
      .then(finishReq(1))
      .then(finishReq(2))
      .then(runSelectedWave)
      .then(finishReq(3))
      .then(finishReq(4))
      .then(closeSpine)
      .expect(invAll)
}
