// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint Specification for `models/profile/objects.ss`:
// ModelProfile Contract Derivation, Decoupled SSM Slot Geometry,
// Weight-Binding Lowering, and Bounded AOT Model Plan Compilation.

module model_profile_derivation_and_plan_safety_spec {
  pure val MAX_LAYERS: int = 256

  var decoupledSsm: bool
  var ssmSlotBytes: int
  var kvBlockBytes: int
  var nLayers: int
  var generation: int
  var loweredPlans: int
  var rejectedCount: int
  var unsafeLower: bool

  action init = all {
    decoupledSsm' = false,
    ssmSlotBytes' = 0,
    kvBlockBytes' = 294912,
    nLayers' = 8,
    generation' = 1,
    loweredPlans' = 0,
    rejectedCount' = 0,
    unsafeLower' = false,
  }

  action deriveAndLowerValid(dec: bool, ssmB: int, kvB: int, nl: int, gen: int): bool = all {
    kvB > 0,
    ssmB >= 0,
    not(dec) or ssmB > 0,
    nl >= 1 and nl <= MAX_LAYERS,
    gen >= 0,
    decoupledSsm' = dec,
    ssmSlotBytes' = ssmB,
    kvBlockBytes' = kvB,
    nLayers' = nl,
    generation' = gen,
    loweredPlans' = loweredPlans + 1,
    rejectedCount' = rejectedCount,
    unsafeLower' = if (rejectedCount < 0) true else unsafeLower,
  }

  action rejectInvalidProfileOrPlan(code: int): bool = all {
    code >= 1 and code <= 6,
    decoupledSsm' = decoupledSsm,
    ssmSlotBytes' = ssmSlotBytes,
    kvBlockBytes' = kvBlockBytes,
    nLayers' = nLayers,
    generation' = generation,
    loweredPlans' = loweredPlans,
    rejectedCount' = rejectedCount + 1,
    unsafeLower' = unsafeLower,
  }

  action step = any {
    deriveAndLowerValid(false, 0, 294912, 8, 1),
    deriveAndLowerValid(true, 44826624, 2228224, 16, 2),
    deriveAndLowerValid(true, 65536, 131072, 4, 3),
    rejectInvalidProfileOrPlan(1),
    rejectInvalidProfileOrPlan(2),
    rejectInvalidProfileOrPlan(3),
    rejectInvalidProfileOrPlan(4),
  }

  val invGeometry = kvBlockBytes > 0 and ssmSlotBytes >= 0 and (not(decoupledSsm) or ssmSlotBytes > 0)
  val invPlanBounds = nLayers >= 1 and nLayers <= MAX_LAYERS and generation >= 0
  val invNoUnsafeLower = not(unsafeLower)

  val invAll = invGeometry and invPlanBounds and invNoUnsafeLower
}
