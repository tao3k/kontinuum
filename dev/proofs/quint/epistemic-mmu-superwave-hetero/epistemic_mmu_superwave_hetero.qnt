/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Quint State Machine for REQ-EMMU-58..59:
 *   - B <= 1024 Super-Wave OOPP & WS128-Router Half-Core SRAM
 *   - Heterogeneous CPU-P-Core (Q8_0 I8MM GDN + Super32 + Spec-Tree) ||
 *     GPU-MoE FFN Open N-Slot Ping-Pong Async Engine
 *   - Single-Primary Smooth-OS Pressure & Scratch Admission Guard
 */

module epistemic_mmu_superwave_hetero {
  val HALF_CORE_CAP : int = 16384
  val OOPP_B1024_SRAM : int = 12288
  val ROUTER_WS128_SRAM : int = 12800
  val N_SLOTS : int = 2
  val TOTAL_BUDGET_MIB : int = 22609

  var waveEpoch : int
  var committedEpoch : int
  var cpuActiveSlot : int
  var gpuActiveSlot : int
  var cpuRunning : bool
  var gpuRunning : bool
  var slotRaceViolations : int
  var activePrimaries : int
  var pressureLevel : int
  var wiredMib : int
  var totalTokensCommitted : int

  action init = all {
    waveEpoch' = 0,
    committedEpoch' = 0,
    cpuActiveSlot' = -1,
    gpuActiveSlot' = -1,
    cpuRunning' = false,
    gpuRunning' = false,
    slotRaceViolations' = 0,
    activePrimaries' = 1,
    pressureLevel' = 0,
    wiredMib' = 19568,
    totalTokensCommitted' = 0,
  }

  /* Launch CPU-P-Core Stage-0 on next disjoint slot while GPU runs current slot */
  action stepLaunchHeteroWave = all {
    activePrimaries == 1,
    pressureLevel < 2,
    waveEpoch - committedEpoch < N_SLOTS,
    val nextSlot = waveEpoch % N_SLOTS
    val nextCpuSlot = (waveEpoch + 1) % N_SLOTS
    val race = (nextSlot == nextCpuSlot)
    all {
      waveEpoch' = waveEpoch + 1,
      committedEpoch' = committedEpoch,
      gpuActiveSlot' = nextSlot,
      cpuActiveSlot' = nextCpuSlot,
      gpuRunning' = true,
      cpuRunning' = true,
      slotRaceViolations' = if (race) slotRaceViolations + 1 else slotRaceViolations,
      activePrimaries' = activePrimaries,
      pressureLevel' = pressureLevel,
      wiredMib' = wiredMib,
      totalTokensCommitted' = totalTokensCommitted,
    }
  }

  /* Complete oldest in-flight heterogeneous wave and commit 1024 tokens */
  action stepCommitWave = all {
    committedEpoch < waveEpoch,
    waveEpoch' = waveEpoch,
    committedEpoch' = committedEpoch + 1,
    gpuActiveSlot' = if (committedEpoch + 1 == waveEpoch) -1 else gpuActiveSlot,
    cpuActiveSlot' = if (committedEpoch + 1 == waveEpoch) -1 else cpuActiveSlot,
    gpuRunning' = (committedEpoch + 1 < waveEpoch),
    cpuRunning' = (committedEpoch + 1 < waveEpoch),
    slotRaceViolations' = slotRaceViolations,
    activePrimaries' = activePrimaries,
    pressureLevel' = pressureLevel,
    wiredMib' = wiredMib,
    totalTokensCommitted' = totalTokensCommitted + 1024,
  }

  /* Live OS pressure update (circuit-breaker pauses launches on critical=2) */
  action stepPressureSample = {
    nondet lvl = Set(0, 1, 2).oneOf()
    all {
      waveEpoch' = waveEpoch,
      committedEpoch' = committedEpoch,
      cpuActiveSlot' = cpuActiveSlot,
      gpuActiveSlot' = gpuActiveSlot,
      cpuRunning' = cpuRunning,
      gpuRunning' = gpuRunning,
      slotRaceViolations' = slotRaceViolations,
      activePrimaries' = activePrimaries,
      pressureLevel' = lvl,
      wiredMib' = wiredMib,
      totalTokensCommitted' = totalTokensCommitted,
    }
  }

  action step = any {
    stepLaunchHeteroWave,
    stepCommitWave,
    stepPressureSample,
  }

  val invHalfCoreSram : bool =
    OOPP_B1024_SRAM <= HALF_CORE_CAP and ROUTER_WS128_SRAM <= HALF_CORE_CAP

  val invZeroSlotRaces : bool =
    slotRaceViolations == 0 and
    (not(cpuRunning and gpuRunning) or cpuActiveSlot != gpuActiveSlot)

  val invBoundedInFlight : bool =
    committedEpoch <= waveEpoch and (waveEpoch - committedEpoch <= N_SLOTS)

  val invSinglePrimaryOsHeadroom : bool =
    activePrimaries == 1 and wiredMib <= TOTAL_BUDGET_MIB

  val invAll : bool =
    invHalfCoreSram and invZeroSlotRaces and invBoundedInFlight and invSinglePrimaryOsHeadroom
}
