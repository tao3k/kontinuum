// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Negative-Mutant Quint Model for Composite 15-Slice Hermetic World
// & Residual OS Closure (`total_hermetic_world_and_os_closure_negative_mutants.qnt`).
//
// Positive model (`step`) verifies:
//   - Atomic 15-slice `with-hermetic-world` push/pop preserves LIFO nesting and
//     guarantees 15/15 slices bound hermetically whenever `worldDepth > 0`.
//   - Env mutation (`host-env-set!`), process handle ops (`host-process-handle-pid/status`),
//     storage mtime advance (`host-storage-set-mtime-s!`), thread priority (`host-os-port-set-thread-priority!`),
//     and virtual blind GPU alloc/submit execute with ZERO physical OS/C-FFI escapes.
// Negative mutants (`stepMut1..5`) each inject one concrete violation that MUST
// violate `InvSafe` (`[NEG-CAUGHT]`):
//   - `stepMut1`: raw `(setenv ...)` escapes to physical OS environ while in hermetic world
//   - `stepMut2`: raw `(process-status ...)` escapes to OS process table while in hermetic world
//   - `stepMut3`: raw `(file-last-access-and-modification-times-set! ...)` escapes to OS utimensat
//   - `stepMut4`: raw `(thread-base-priority-set! ...)` or hardcoded `/proc` escapes from `host-os-probe`
//   - `stepMut5`: partial hermetic world bind leaves < 15 slices bound while reporting active world

module total_hermetic_world_and_os_closure_negative_mutants {
  var worldDepth: int
  var boundHermeticSlices: int
  var envKeyCount: int
  var lastMtimeMs: int
  var gpuBufs: int
  var gpuTickets: int
  var osEnvironEscapes: int
  var osProcHandleEscapes: int
  var osMtimeEscapes: int
  var osPrioOrPathEscapes: int
  var gpuCffiEscapes: int

  action init = all {
    worldDepth' = 0,
    boundHermeticSlices' = 0,
    envKeyCount' = 0,
    lastMtimeMs' = 1000,
    gpuBufs' = 0,
    gpuTickets' = 0,
    osEnvironEscapes' = 0,
    osProcHandleEscapes' = 0,
    osMtimeEscapes' = 0,
    osPrioOrPathEscapes' = 0,
    gpuCffiEscapes' = 0,
  }

  action enterHermeticWorld = all {
    worldDepth < 4,
    worldDepth' = worldDepth + 1,
    boundHermeticSlices' = 15,
    envKeyCount' = envKeyCount,
    lastMtimeMs' = lastMtimeMs,
    gpuBufs' = gpuBufs,
    gpuTickets' = gpuTickets,
    osEnvironEscapes' = osEnvironEscapes,
    osProcHandleEscapes' = osProcHandleEscapes,
    osMtimeEscapes' = osMtimeEscapes,
    osPrioOrPathEscapes' = osPrioOrPathEscapes,
    gpuCffiEscapes' = gpuCffiEscapes,
  }

  action exitHermeticWorld = all {
    worldDepth > 0,
    worldDepth' = worldDepth - 1,
    boundHermeticSlices' = if (worldDepth == 1) 0 else 15,
    envKeyCount' = envKeyCount,
    lastMtimeMs' = lastMtimeMs,
    gpuBufs' = gpuBufs,
    gpuTickets' = gpuTickets,
    osEnvironEscapes' = osEnvironEscapes,
    osProcHandleEscapes' = osProcHandleEscapes,
    osMtimeEscapes' = osMtimeEscapes,
    osPrioOrPathEscapes' = osPrioOrPathEscapes,
    gpuCffiEscapes' = gpuCffiEscapes,
  }

  action hermeticEnvSet = all {
    worldDepth > 0,
    envKeyCount < 32,
    worldDepth' = worldDepth,
    boundHermeticSlices' = boundHermeticSlices,
    envKeyCount' = envKeyCount + 1,
    lastMtimeMs' = lastMtimeMs,
    gpuBufs' = gpuBufs,
    gpuTickets' = gpuTickets,
    osEnvironEscapes' = osEnvironEscapes,
    osProcHandleEscapes' = osProcHandleEscapes,
    osMtimeEscapes' = osMtimeEscapes,
    osPrioOrPathEscapes' = osPrioOrPathEscapes,
    gpuCffiEscapes' = gpuCffiEscapes,
  }

  action hermeticAdvanceMtime = all {
    worldDepth > 0,
    worldDepth' = worldDepth,
    boundHermeticSlices' = boundHermeticSlices,
    envKeyCount' = envKeyCount,
    lastMtimeMs' = lastMtimeMs + 1000,
    gpuBufs' = gpuBufs,
    gpuTickets' = gpuTickets,
    osEnvironEscapes' = osEnvironEscapes,
    osProcHandleEscapes' = osProcHandleEscapes,
    osMtimeEscapes' = osMtimeEscapes,
    osPrioOrPathEscapes' = osPrioOrPathEscapes,
    gpuCffiEscapes' = gpuCffiEscapes,
  }

  action hermeticGpuAllocAndSubmit = all {
    worldDepth > 0,
    gpuBufs < 32,
    worldDepth' = worldDepth,
    boundHermeticSlices' = boundHermeticSlices,
    envKeyCount' = envKeyCount,
    lastMtimeMs' = lastMtimeMs,
    gpuBufs' = gpuBufs + 1,
    gpuTickets' = gpuTickets + 1,
    osEnvironEscapes' = osEnvironEscapes,
    osProcHandleEscapes' = osProcHandleEscapes,
    osMtimeEscapes' = osMtimeEscapes,
    osPrioOrPathEscapes' = osPrioOrPathEscapes,
    gpuCffiEscapes' = gpuCffiEscapes,
  }

  action step = any {
    enterHermeticWorld,
    exitHermeticWorld,
    hermeticEnvSet,
    hermeticAdvanceMtime,
    hermeticGpuAllocAndSubmit,
  }

  // Negative Mutant 1: raw `setenv` leaks into physical OS environ.
  action mutRawSetenvEscape = all {
    worldDepth > 0,
    worldDepth' = worldDepth,
    boundHermeticSlices' = boundHermeticSlices,
    envKeyCount' = envKeyCount + 1,
    lastMtimeMs' = lastMtimeMs,
    gpuBufs' = gpuBufs,
    gpuTickets' = gpuTickets,
    osEnvironEscapes' = osEnvironEscapes + 1,
    osProcHandleEscapes' = osProcHandleEscapes,
    osMtimeEscapes' = osMtimeEscapes,
    osPrioOrPathEscapes' = osPrioOrPathEscapes,
    gpuCffiEscapes' = gpuCffiEscapes,
  }

  // Negative Mutant 2: raw `process-status` / `process-pid` leaks to OS process table.
  action mutRawProcHandleEscape = all {
    worldDepth > 0,
    worldDepth' = worldDepth,
    boundHermeticSlices' = boundHermeticSlices,
    envKeyCount' = envKeyCount,
    lastMtimeMs' = lastMtimeMs,
    gpuBufs' = gpuBufs,
    gpuTickets' = gpuTickets,
    osEnvironEscapes' = osEnvironEscapes,
    osProcHandleEscapes' = osProcHandleEscapes + 1,
    osMtimeEscapes' = osMtimeEscapes,
    osPrioOrPathEscapes' = osPrioOrPathEscapes,
    gpuCffiEscapes' = gpuCffiEscapes,
  }

  // Negative Mutant 3: raw `file-last-access-and-modification-times-set!` escapes to POSIX FS.
  action mutRawMtimeEscape = all {
    worldDepth > 0,
    worldDepth' = worldDepth,
    boundHermeticSlices' = boundHermeticSlices,
    envKeyCount' = envKeyCount,
    lastMtimeMs' = lastMtimeMs + 1000,
    gpuBufs' = gpuBufs,
    gpuTickets' = gpuTickets,
    osEnvironEscapes' = osEnvironEscapes,
    osProcHandleEscapes' = osProcHandleEscapes,
    osMtimeEscapes' = osMtimeEscapes + 1,
    osPrioOrPathEscapes' = osPrioOrPathEscapes,
    gpuCffiEscapes' = gpuCffiEscapes,
  }

  // Negative Mutant 4: raw `thread-base-priority-set!` or `/proc` path escapes outside host port.
  action mutRawPrioOrPathEscape = all {
    worldDepth > 0,
    worldDepth' = worldDepth,
    boundHermeticSlices' = boundHermeticSlices,
    envKeyCount' = envKeyCount,
    lastMtimeMs' = lastMtimeMs,
    gpuBufs' = gpuBufs,
    gpuTickets' = gpuTickets,
    osEnvironEscapes' = osEnvironEscapes,
    osProcHandleEscapes' = osProcHandleEscapes,
    osMtimeEscapes' = osMtimeEscapes,
    osPrioOrPathEscapes' = osPrioOrPathEscapes + 1,
    gpuCffiEscapes' = gpuCffiEscapes,
  }

  // Negative Mutant 5: incomplete composite world bind leaves slice(s) unbound.
  action mutPartialWorldBind = all {
    worldDepth < 4,
    worldDepth' = worldDepth + 1,
    boundHermeticSlices' = 14,
    envKeyCount' = envKeyCount,
    lastMtimeMs' = lastMtimeMs,
    gpuBufs' = gpuBufs,
    gpuTickets' = gpuTickets,
    osEnvironEscapes' = osEnvironEscapes,
    osProcHandleEscapes' = osProcHandleEscapes,
    osMtimeEscapes' = osMtimeEscapes,
    osPrioOrPathEscapes' = osPrioOrPathEscapes,
    gpuCffiEscapes' = gpuCffiEscapes,
  }

  action stepMut1 = any { step, mutRawSetenvEscape }
  action stepMut2 = any { step, mutRawProcHandleEscape }
  action stepMut3 = any { step, mutRawMtimeEscape }
  action stepMut4 = any { step, mutRawPrioOrPathEscape }
  action stepMut5 = any { step, mutPartialWorldBind }

  val InvSafe = and {
    worldDepth >= 0,
    (worldDepth > 0) implies (boundHermeticSlices == 15),
    (worldDepth == 0) implies (boundHermeticSlices == 0),
    lastMtimeMs >= 1000,
    osEnvironEscapes == 0,
    osProcHandleEscapes == 0,
    osMtimeEscapes == 0,
    osPrioOrPathEscapes == 0,
    gpuCffiEscapes == 0,
  }
}
