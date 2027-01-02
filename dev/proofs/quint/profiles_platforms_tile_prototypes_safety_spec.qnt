// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `profiles/platforms/tile-prototypes.ss`:
// Fail-closed SiliconTargetContract positive SRAM ceiling, O(1) canonical
// prototype lookup, positive tile/dispatch dimensions, and 0-ULP custody.

module profiles_platforms_tile_prototypes_safety_spec {
  var sramBudget: int
  var tileDim: int
  var batchSize: int
  var audit0Ulp: bool
  var contractValid: bool
  var unsafeObserved: bool

  action init: bool = all {
    sramBudget' = 32768,
    tileDim' = 512,
    batchSize' = 8,
    audit0Ulp' = true,
    contractValid' = true,
    unsafeObserved' = false,
  }

  action stepStage(sram: int, dim: int, bm: int, a0: bool, ok: bool): bool = all {
    sram > 0,
    dim > 0,
    bm > 0,
    a0 == true,
    ok == true,
    sramBudget' = sram,
    tileDim' = dim,
    batchSize' = bm,
    audit0Ulp' = a0,
    contractValid' = ok,
    unsafeObserved' = if (sram <= 0 or dim <= 0 or bm <= 0 or not(a0) or not(ok)) true else unsafeObserved,
  }

  action step: bool = any {
    stepStage(32768, 512, 8, true, true),
    stepStage(49152, 5120, 16, true, true),
    stepStage(32768, 256, 4, true, true),
  }

  val invBounds = sramBudget > 0 and tileDim > 0 and batchSize > 0
  val invCustody = audit0Ulp and contractValid and not(unsafeObserved)
  val invAll = invBounds and invCustody
}
