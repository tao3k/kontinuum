// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/gpu-tape-capability.ss`.

module gpu_crucible_capability_and_raii_scope_safety_spec {
  var registered : bool
  var liveBufs : int        // >= 0
  var freedBufs : int       // >= 0
  var totalTracked : int    // == liveBufs + freedBufs (no double-free!)
  var lastXferMode : int    // 0=read, 1=write
  var lastDispatchOps : int // >= 0
  var unsafeObserved : bool

  val invAll : bool =
    and {
      liveBufs >= 0,
      freedBufs >= 0,
      totalTracked == liveBufs + freedBufs,
      (lastXferMode == 0 or lastXferMode == 1),
      lastDispatchOps >= 0,
      not(unsafeObserved),
    }

  action init = all {
    registered' = false,
    liveBufs' = 0,
    freedBufs' = 0,
    totalTracked' = 0,
    lastXferMode' = 1,
    lastDispatchOps' = 0,
    unsafeObserved' = false,
  }

  action registerCapStep: bool = all {
    registered' = true,
    liveBufs' = liveBufs,
    freedBufs' = freedBufs,
    totalTracked' = totalTracked,
    lastXferMode' = lastXferMode,
    lastDispatchOps' = lastDispatchOps,
    unsafeObserved' = if (totalTracked < 0) true else unsafeObserved,
  }

  action allocTrackedStep: bool = all {
    registered,
    liveBufs' = liveBufs + 1,
    freedBufs' = freedBufs,
    totalTracked' = totalTracked + 1,
    registered' = registered,
    lastXferMode' = lastXferMode,
    lastDispatchOps' = lastDispatchOps,
    unsafeObserved' = false,
  }

  action dedupTrackStep: bool = all {
    registered,
    liveBufs > 0,
    liveBufs' = liveBufs,
    freedBufs' = freedBufs,
    totalTracked' = totalTracked,
    registered' = registered,
    lastXferMode' = lastXferMode,
    lastDispatchOps' = lastDispatchOps,
    unsafeObserved' = false,
  }

  action xferAndDispatchStep(mode: int, nOps: int): bool = all {
    registered,
    (mode == 0 or mode == 1),
    nOps >= 1,
    nOps <= 8,
    lastXferMode' = mode,
    lastDispatchOps' = nOps,
    registered' = registered,
    liveBufs' = liveBufs,
    freedBufs' = freedBufs,
    totalTracked' = totalTracked,
    unsafeObserved' = false,
  }

  action unwindScopeFreeAllStep: bool = all {
    liveBufs > 0,
    freedBufs' = freedBufs + liveBufs,
    liveBufs' = 0,
    totalTracked' = totalTracked,
    registered' = registered,
    lastXferMode' = lastXferMode,
    lastDispatchOps' = lastDispatchOps,
    unsafeObserved' = false,
  }

  action step = any {
    registerCapStep,
    allocTrackedStep,
    dedupTrackStep,
    nondet mode = oneOf(Set(0, 1))
    nondet nOps = oneOf(Set(1, 2, 4))
    xferAndDispatchStep(mode, nOps),
    unwindScopeFreeAllStep,
  }
}
