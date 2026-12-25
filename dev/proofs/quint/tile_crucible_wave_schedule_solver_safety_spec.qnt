// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/wave-schedule-solver.ss`.

module tile_crucible_wave_schedule_solver_safety_spec {
  var dpsDisjoint : bool
  var sramBytes : int      // 0..32768 when co-scheduled/fused
  var icacheOps : int      // 0..64 when co-scheduled/fused
  var slcSpilled : bool
  var failoverTail : int   // 0..15 when admitted
  var driftBps : int       // > 0
  var unsafeObserved : bool

  val invAll : bool =
    and {
      sramBytes >= 0,
      icacheOps >= 0,
      failoverTail >= 0,
      failoverTail < 16,
      driftBps >= 1000,
      not(unsafeObserved),
    }

  action init = all {
    dpsDisjoint' = true,
    sramBytes' = 16384,
    icacheOps' = 24,
    slcSpilled' = false,
    failoverTail' = 0,
    driftBps' = 10000,
    unsafeObserved' = false,
  }

  action solveWaveStep(sram: int, ic: int, spilled: bool, disj: bool): bool = all {
    sram >= 0,
    sram <= 32768,
    ic >= 0,
    ic <= 64,
    dpsDisjoint' = disj,
    sramBytes' = sram,
    icacheOps' = ic,
    slcSpilled' = spilled,
    failoverTail' = failoverTail,
    driftBps' = driftBps,
    unsafeObserved' = if (sramBytes < 0) true else unsafeObserved,
  }

  action validateFailoverStep(tailToks: int, drift: int): bool = all {
    tailToks >= 0,
    tailToks < 16,
    drift >= 1000,
    drift <= 20000,
    failoverTail' = tailToks,
    driftBps' = drift,
    dpsDisjoint' = dpsDisjoint,
    sramBytes' = sramBytes,
    icacheOps' = icacheOps,
    slcSpilled' = slcSpilled,
    unsafeObserved' = false,
  }

  action step = any {
    nondet sram = oneOf(Set(8192, 16384, 32768))
    nondet ic = oneOf(Set(16, 36, 64))
    nondet spilled = oneOf(Set(false, true))
    nondet disj = oneOf(Set(true, false))
    solveWaveStep(sram, ic, spilled, disj),
    nondet tailToks = oneOf(Set(0, 5, 11))
    nondet drift = oneOf(Set(10000, 12500))
    validateFailoverStep(tailToks, drift),
  }
}
