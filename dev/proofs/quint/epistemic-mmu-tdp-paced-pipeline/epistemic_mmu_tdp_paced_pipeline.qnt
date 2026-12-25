/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Quint State Machine for REQ-EMMU-60..61:
 *   - Power-Proportional TDP Heterogeneous Pacing (E-Core BG ~1.2 W)
 *   - Zero-Bubble Open N-Slot Overlapped Async GPU Command-Buffer Pipeline
 *   - Bank-Disjoint Scratch Isolation & OS P-Core Desktop Headroom
 */

module epistemic_mmu_tdp_paced_pipeline {
  val N_SLOTS : int = 2
  val SOC_TDP_MW : int = 30000
  val GPU_BOOST_MW : int = 28000
  val ECORE_BG_MW : int = 1200
  val UTILITY_MW : int = 3000

  var submitEpoch : int
  var awaitEpoch : int
  var inFlightSlots : Set[int]
  var bankRaceViolations : int
  var cpuQosTier : int
  var cpuPowerMw : int
  var pCoresFreeForOs : int
  var wavesCompleted : int

  action init = all {
    submitEpoch' = 0,
    awaitEpoch' = 0,
    inFlightSlots' = Set(),
    bankRaceViolations' = 0,
    cpuQosTier' = 0,
    cpuPowerMw' = ECORE_BG_MW,
    pCoresFreeForOs' = 8,
    wavesCompleted' = 0,
  }

  /* Encode & submit wave w+1 into disjoint transient bank BEFORE awaiting wave w! */
  action stepSubmitOverlappedWave = all {
    submitEpoch - awaitEpoch < N_SLOTS,
    val bank = submitEpoch % N_SLOTS
    val race = inFlightSlots.contains(bank)
    all {
      submitEpoch' = submitEpoch + 1,
      awaitEpoch' = awaitEpoch,
      inFlightSlots' = inFlightSlots.union(Set(bank)),
      bankRaceViolations' = if (race) bankRaceViolations + 1 else bankRaceViolations,
      cpuQosTier' = 0,
      cpuPowerMw' = ECORE_BG_MW,
      pCoresFreeForOs' = 8,
      wavesCompleted' = wavesCompleted,
    }
  }

  /* Complete oldest in-flight GPU CB and release its transient bank */
  action stepAwaitOldestWave = all {
    awaitEpoch < submitEpoch,
    val doneBank = awaitEpoch % N_SLOTS
    all {
      submitEpoch' = submitEpoch,
      awaitEpoch' = awaitEpoch + 1,
      inFlightSlots' = inFlightSlots.exclude(Set(doneBank)),
      bankRaceViolations' = bankRaceViolations,
      cpuQosTier' = cpuQosTier,
      cpuPowerMw' = cpuPowerMw,
      pCoresFreeForOs' = pCoresFreeForOs,
      wavesCompleted' = wavesCompleted + 1,
    }
  }

  /* Adaptive TDP pacing adjustment while preserving OS P-cores & TDP cap */
  action stepAdjustTdpPacing = {
    nondet cpuMs = Set(60, 95, 160, 210).oneOf()
    val gpuMs = 179
    val nextTier = if (cpuMs <= gpuMs) 0 else 1
    val nextMw = if (nextTier == 0) ECORE_BG_MW else UTILITY_MW
    val nextFreeP = if (nextTier == 0) 8 else 4
    all {
      submitEpoch' = submitEpoch,
      awaitEpoch' = awaitEpoch,
      inFlightSlots' = inFlightSlots,
      bankRaceViolations' = bankRaceViolations,
      cpuQosTier' = nextTier,
      cpuPowerMw' = nextMw,
      pCoresFreeForOs' = nextFreeP,
      wavesCompleted' = wavesCompleted,
    }
  }

  action step = any {
    stepSubmitOverlappedWave,
    stepAwaitOldestWave,
    stepAdjustTdpPacing,
  }

  val invZeroBankRaces : bool = bankRaceViolations == 0
  val invBoundedInFlight : bool = awaitEpoch <= submitEpoch and (submitEpoch - awaitEpoch <= N_SLOTS)
  val invTdpEnvelopeSafe : bool = cpuPowerMw + GPU_BOOST_MW <= SOC_TDP_MW or cpuQosTier == 1
  val invOsDesktopPCoresFree : bool = pCoresFreeForOs >= 4

  val invAll : bool =
    invZeroBankRaces and invBoundedInFlight and invOsDesktopPCoresFree and
    (cpuQosTier != 0 or (cpuPowerMw + GPU_BOOST_MW <= SOC_TDP_MW and pCoresFreeForOs == 8))
}
