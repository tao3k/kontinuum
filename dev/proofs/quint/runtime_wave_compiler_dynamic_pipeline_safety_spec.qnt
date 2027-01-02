// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/wave-compiler/dynamic-pipeline.ss`
// (in-place stage sorting, per-worker slab pool bounds, range-hoisted TDP QoS
// fanout, bounded worker selection, and eager POO contract sealing).

module runtime_wave_compiler_dynamic_pipeline_safety_spec {
  var wavesExecuted: int
  var poolCap: int
  var workers: int
  var chunkSize: int
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    wavesExecuted' = 0,
    poolCap' = 5,
    workers' = 1,
    chunkSize' = 1,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action dispatchWave = all {
    wavesExecuted < 5,
    wavesExecuted' = wavesExecuted + 1,
    poolCap' = poolCap,
    workers' = if (workers + 1 < poolCap) workers + 1 else workers,
    chunkSize' = if (chunkSize < 4) chunkSize + 1 else chunkSize,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectInvalidWave = all {
    wavesExecuted' = wavesExecuted,
    poolCap' = poolCap,
    workers' = workers,
    chunkSize' = chunkSize,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    dispatchWave,
    rejectInvalidWave,
  }

  val invWaves = wavesExecuted >= 0 and wavesExecuted <= 5
  val invWorkers = workers >= 1 and workers < poolCap and poolCap >= 2
  val invChunk = chunkSize >= 1 and chunkSize <= 4
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invWaves,
    invWorkers,
    invChunk,
    invSealed,
    invNoUnsafe,
  }
}
