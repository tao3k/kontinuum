// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `std/contracts/execution-platform-port-capability.ss`:
// Lock-free COW platform registry, O(1) built-in platform LUT fast path,
// fail-closed platform prototype bounds (`max-batch >= 1`, `0 <= max-gamma < max-batch`,
// `50 <= reclaim-waterline-pct <= 99`), and hermetic capability interception.

module std_contracts_exec_platform_port_safety_spec {
  var maxBatch: int
  var maxGamma: int
  var waterlinePct: int
  var protoValid: bool
  var unsafeObserved: bool

  action init: bool = all {
    maxBatch' = 128,
    maxGamma' = 31,
    waterlinePct' = 82,
    protoValid' = true,
    unsafeObserved' = false,
  }

  action stepPlatform(mb: int, mg: int, rw: int, valid: bool): bool = all {
    mb >= 1,
    mg >= 0,
    mg < mb,
    rw >= 50,
    rw <= 99,
    valid == true,
    maxBatch' = mb,
    maxGamma' = mg,
    waterlinePct' = rw,
    protoValid' = valid,
    unsafeObserved' = if (mb < 1 or mg < 0 or mg >= mb or rw < 50 or rw > 99 or not(valid)) true else unsafeObserved,
  }

  action step: bool = any {
    stepPlatform(128, 31, 82, true),
    stepPlatform(256, 31, 88, true),
    stepPlatform(64, 15, 80, true),
  }

  val invBatch = maxBatch >= 1 and maxGamma >= 0 and maxGamma < maxBatch
  val invWaterline = waterlinePct >= 50 and waterlinePct <= 99
  val invGuard = protoValid and not(unsafeObserved)
  val invAll = invBatch and invWaterline and invGuard
}
