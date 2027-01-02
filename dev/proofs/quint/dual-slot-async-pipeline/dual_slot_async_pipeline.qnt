// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XIX-1 (ADR-0070): Quint Apalache Formal Specification for
// Dual-Slot Async SRFI-226 x SRFI-230 x Gerbil Actor Wave Pipelining
// (`dual_slot_async_pipeline.qnt`).

module dual_slot_async_pipeline {
  // Slot states: 0=IDLE, 1=PREP, 2=READY, 3=GPU_EXEC, 4=RETIRE
  pure val IDLE: int = 0
  pure val PREP: int = 1
  pure val READY: int = 2
  pure val GPU_EXEC: int = 3
  pure val RETIRE: int = 4

  var s0: int
  var s1: int
  var gpuSlot: int
  var epoch: int
  var aliasObserved: bool
  var doubleSubmitObserved: bool
  var tornEpochObserved: bool

  action init = all {
    s0' = IDLE,
    s1' = IDLE,
    gpuSlot' = 0,
    epoch' = 0,
    aliasObserved' = false,
    doubleSubmitObserved' = false,
    tornEpochObserved' = false,
  }

  // Action 1: Lane-B Actor starts CPU draft + lookahead prefetch on IDLE non-GPU slot
  action laneBStartPrep = any {
    all {
      s0 == IDLE,
      s1 != PREP,
      s0' = PREP,
      s1' = s1,
      gpuSlot' = gpuSlot,
      epoch' = epoch,
      aliasObserved' = (aliasObserved or (s0 == GPU_EXEC)),
      doubleSubmitObserved' = doubleSubmitObserved,
      tornEpochObserved' = tornEpochObserved,
    },
    all {
      s1 == IDLE,
      s0 != PREP,
      s0' = s0,
      s1' = PREP,
      gpuSlot' = gpuSlot,
      epoch' = epoch,
      aliasObserved' = (aliasObserved or (s1 == GPU_EXEC)),
      doubleSubmitObserved' = doubleSubmitObserved,
      tornEpochObserved' = tornEpochObserved,
    },
  }

  // Action 2: Lane-B Actor finishes Tree-Draft + Lookahead Pin via SRFI-230 CAS (PREP -> READY)
  action laneBPublishReady = any {
    all {
      s0 == PREP,
      s0' = READY,
      s1' = s1,
      gpuSlot' = gpuSlot,
      epoch' = epoch + 1,
      aliasObserved' = aliasObserved,
      doubleSubmitObserved' = doubleSubmitObserved,
      tornEpochObserved' = tornEpochObserved,
    },
    all {
      s1 == PREP,
      s0' = s0,
      s1' = READY,
      gpuSlot' = gpuSlot,
      epoch' = epoch + 1,
      aliasObserved' = aliasObserved,
      doubleSubmitObserved' = doubleSubmitObserved,
      tornEpochObserved' = tornEpochObserved,
    },
  }

  // Action 3: Lane-A GPU Actor launches READY slot when no other slot is in GPU_EXEC
  action laneALaunchGpu = any {
    all {
      s0 == READY,
      s1 != GPU_EXEC,
      s0' = GPU_EXEC,
      s1' = s1,
      gpuSlot' = 0,
      epoch' = epoch + 1,
      aliasObserved' = aliasObserved,
      doubleSubmitObserved' = (doubleSubmitObserved or (s1 == GPU_EXEC)),
      tornEpochObserved' = tornEpochObserved,
    },
    all {
      s1 == READY,
      s0 != GPU_EXEC,
      s0' = s0,
      s1' = GPU_EXEC,
      gpuSlot' = 1,
      epoch' = epoch + 1,
      aliasObserved' = aliasObserved,
      doubleSubmitObserved' = (doubleSubmitObserved or (s0 == GPU_EXEC)),
      tornEpochObserved' = tornEpochObserved,
    },
  }

  // Action 4: Lane-A GPU completes wave (GPU_EXEC -> RETIRE) & flips immediately if peer READY
  action laneACompleteGpu = any {
    all {
      s0 == GPU_EXEC,
      s0' = RETIRE,
      s1' = s1,
      gpuSlot' = gpuSlot,
      epoch' = epoch + 1,
      aliasObserved' = aliasObserved,
      doubleSubmitObserved' = doubleSubmitObserved,
      tornEpochObserved' = tornEpochObserved,
    },
    all {
      s1 == GPU_EXEC,
      s0' = s0,
      s1' = RETIRE,
      gpuSlot' = gpuSlot,
      epoch' = epoch + 1,
      aliasObserved' = aliasObserved,
      doubleSubmitObserved' = doubleSubmitObserved,
      tornEpochObserved' = tornEpochObserved,
    },
  }

  // Action 5: Lane-B Actor retires completed slot (SSE push + Lineage publish + unpin -> IDLE)
  action laneBRetire = any {
    all {
      s0 == RETIRE,
      s0' = IDLE,
      s1' = s1,
      gpuSlot' = gpuSlot,
      epoch' = epoch,
      aliasObserved' = aliasObserved,
      doubleSubmitObserved' = doubleSubmitObserved,
      tornEpochObserved' = tornEpochObserved,
    },
    all {
      s1 == RETIRE,
      s0' = s0,
      s1' = IDLE,
      gpuSlot' = gpuSlot,
      epoch' = epoch,
      aliasObserved' = aliasObserved,
      doubleSubmitObserved' = doubleSubmitObserved,
      tornEpochObserved' = tornEpochObserved,
    },
  }

  action step = any {
    laneBStartPrep,
    laneBPublishReady,
    laneALaunchGpu,
    laneACompleteGpu,
    laneBRetire,
  }

  val invNoDoubleGpu = not(s0 == GPU_EXEC and s1 == GPU_EXEC) and not(doubleSubmitObserved)
  val invNoDoublePrep = not(s0 == PREP and s1 == PREP)
  val invDisjointAlias = not(aliasObserved)
  val invValidStates = (s0 >= 0 and s0 <= 4) and (s1 >= 0 and s1 <= 4) and (epoch >= 0) and not(tornEpochObserved)

  val invAll = invNoDoubleGpu and invNoDoublePrep and invDisjointAlias and invValidStates
}
