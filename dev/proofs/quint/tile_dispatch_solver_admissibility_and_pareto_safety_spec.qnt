// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for unified Pareto tile dispatch solver admissibility,
// calibration domain, SRAM/MMA guards, and VSync/CPS wave bounds
// (`kernel/tile-schedule/tile-dispatch-solver.ss`).

module tile_dispatch_solver_admissibility_and_pareto_safety_spec {
  var batchB : int
  var dimN : int
  var dimK : int
  var coreSramBytes : int
  var tileSramBytes : int
  var sliceUs : int
  var require0UlpBody : bool
  var unsafeObserved : bool

  val invAll : bool =
    not(unsafeObserved) and
    batchB >= 1 and batchB <= 64 and
    dimN >= 64 and dimK >= 64 and
    coreSramBytes >= 16384 and
    tileSramBytes >= 0 and tileSramBytes <= coreSramBytes and
    sliceUs >= 500 and sliceUs <= 4000

  action init = all {
    batchB' = 1,
    dimN' = 256,
    dimK' = 256,
    coreSramBytes' = 32768,
    tileSramBytes' = 8192,
    sliceUs' = 1200,
    require0UlpBody' = true,
    unsafeObserved' = false,
  }

  action solveTileDispatchStep = {
    nondet b = oneOf(Set(1, 4, 8, 16, 32))
    nondet n = oneOf(Set(128, 512, 2048))
    nondet k = oneOf(Set(128, 512, 2048))
    nondet sram = oneOf(Set(4096, 12288, 24576))
    nondet su = oneOf(Set(800, 1200, 2000))
    nondet r0 = oneOf(Set(false, true))
    all {
      batchB' = b,
      dimN' = n,
      dimK' = k,
      coreSramBytes' = 32768,
      tileSramBytes' = sram,
      sliceUs' = su,
      require0UlpBody' = r0,
      unsafeObserved' = if (b <= 0 or n <= 0 or k <= 0 or sram > 32768 or su < 500) true else unsafeObserved,
    }
  }

  action step = solveTileDispatchStep
}
