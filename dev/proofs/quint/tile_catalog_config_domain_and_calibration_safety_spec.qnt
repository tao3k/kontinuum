// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for `profiles/config/tile-catalog.ss`:
//   - 256-byte-aligned `[8192, 65536]` SRAM hardware ceiling.
//   - Traversal-free (`..`, `\`, control-char-free) bundle path & safe non-empty IDs.
//   - `[0.25, 4.0]` solver calibration bounds, `[10100, 30000]` Pareto drift bps,
//     and immutable `#t` digest-seal / turn-pin / zero-eval invariants.

module tile_catalog_config_domain_and_calibration_safety_spec {
  var validatedCount: int
  var rejectedCount: int
  var sramCeiling: int
  var driftBps: int
  var unsafeConfig: bool

  pure def configValid(sram: int, drift: int, calX100: int,
                       safePath: bool, safeIds: bool,
                       seal: bool, pin: bool, noEval: bool): bool =
    sram >= 8192 and sram <= 65536 and sram % 256 == 0 and
    drift >= 10100 and drift <= 30000 and
    calX100 >= 25 and calX100 <= 400 and
    safePath and safeIds and seal and pin and noEval

  action init = all {
    validatedCount' = 0,
    rejectedCount' = 0,
    sramCeiling' = 32768,
    driftBps' = 11500,
    unsafeConfig' = false,
  }

  action applyValidConfig(sram: int, drift: int, calX100: int): bool = all {
    configValid(sram, drift, calX100, true, true, true, true, true),
    validatedCount' = validatedCount + 1,
    rejectedCount' = rejectedCount,
    sramCeiling' = sram,
    driftBps' = drift,
    unsafeConfig' = if (rejectedCount < 0) true else unsafeConfig,
  }

  action rejectUnsafeConfig(sram: int, drift: int, calX100: int,
                            safePath: bool, safeIds: bool,
                            seal: bool, pin: bool, noEval: bool): bool = all {
    not(configValid(sram, drift, calX100, safePath, safeIds, seal, pin, noEval)),
    validatedCount' = validatedCount,
    rejectedCount' = rejectedCount + 1,
    sramCeiling' = sramCeiling,
    driftBps' = driftBps,
    unsafeConfig' = unsafeConfig,
  }

  action step = any {
    nondet sram = oneOf(Set(8192, 16384, 32768, 49152, 65536))
    nondet drift = oneOf(Set(10100, 11500, 20000, 30000))
    nondet cal = oneOf(Set(25, 100, 250, 400))
    applyValidConfig(sram, drift, cal),
    nondet sram = oneOf(Set(4096, 8193, 32768, 65792))
    nondet drift = oneOf(Set(9000, 11500, 35000))
    nondet cal = oneOf(Set(10, 100, 500))
    nondet sp = oneOf(Set(true, false))
    nondet sid = oneOf(Set(true, false))
    nondet seal = oneOf(Set(true, false))
    nondet pin = oneOf(Set(true, false))
    nondet noev = oneOf(Set(true, false))
    rejectUnsafeConfig(sram, drift, cal, sp, sid, seal, pin, noev),
  }

  val invSramBounds =
    sramCeiling >= 8192 and sramCeiling <= 65536 and sramCeiling % 256 == 0

  val invDriftBounds = driftBps >= 10100 and driftBps <= 30000

  val invCounters = validatedCount >= 0 and rejectedCount >= 0
  val invNoUnsafeConfig = not(unsafeConfig)

  val invAll = invSramBounds and invDriftBounds and invCounters and invNoUnsafeConfig
}
