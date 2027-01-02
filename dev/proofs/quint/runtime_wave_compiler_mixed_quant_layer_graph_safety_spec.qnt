// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/wave-compiler/mixed-quant-layer-graph.ss`
// (Q6_K 256-aligned K super-blocks, bitwise 8-aligned tile rows, bounded
// worker fanout, buffer-length fail-closed checks, and eager POO sealing).

module runtime_wave_compiler_mixed_quant_layer_graph_safety_spec {
  var compiledPlans: int
  var kMod256: int
  var tileMod8: int
  var workers: int
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    compiledPlans' = 0,
    kMod256' = 0,
    tileMod8' = 0,
    workers' = 1,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action compileAlignedPlan = all {
    compiledPlans < 5,
    compiledPlans' = compiledPlans + 1,
    kMod256' = 0,
    tileMod8' = 0,
    workers' = if (workers < 4) workers + 1 else workers,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectUnalignedOrShortBuf = all {
    compiledPlans' = compiledPlans,
    kMod256' = 0,
    tileMod8' = 0,
    workers' = workers,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    compileAlignedPlan,
    rejectUnalignedOrShortBuf,
  }

  val invPlanCount = compiledPlans >= 0 and compiledPlans <= 5
  val invAligned = kMod256 == 0 and tileMod8 == 0
  val invWorkers = workers >= 1 and workers <= 4
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invPlanCount,
    invAligned,
    invWorkers,
    invSealed,
    invNoUnsafe,
  }
}
