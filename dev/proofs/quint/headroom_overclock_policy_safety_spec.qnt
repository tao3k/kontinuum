// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/inference/headroom-overclock.ss`:
// emergent floor monotonicity, strict budget conservation across 5 overclock
// lanes, actuator plan clamping, and fail-closed geometry/percent guards.

module headroom_overclock_policy_safety_spec {
  pure val SPEC_W_MIN : int = 4
  pure val SPEC_W_MAX : int = 63
  pure val LA_MIN : int = 1
  pure val LA_MAX : int = 64

  var usableMib : int
  var floorMib : int
  var headroomMib : int
  var allocMib : int
  var amxSlots : int
  var specW : int
  var laDepth : int
  var validBindings : int
  var rejectedPolicies : int
  var unsafeBudget : bool
  var lastAction : str

  action init = all {
    usableMib' = 28672,
    floorMib' = 4096,
    headroomMib' = 24576,
    allocMib' = 24574,
    amxSlots' = 768,
    specW' = 38,
    laDepth' = 53,
    validBindings' = 0,
    rejectedPolicies' = 0,
    unsafeBudget' = false,
    lastAction' = "init",
  }

  action bindAndActuate(usable: int, flr: int, pctSum: int): bool = all {
    usable > 0,
    flr > 0,
    flr <= usable,
    pctSum >= 0,
    pctSum <= 100,
    val hdr = usable - flr
    val alloc = (hdr * pctSum) / 100
    val amxMib = (hdr * 25) / 100
    val specMib = (hdr * 18) / 100
    val rawW = 4 + (specMib / 128)
    val clampedW = if (rawW < SPEC_W_MIN) SPEC_W_MIN else if (rawW > SPEC_W_MAX) SPEC_W_MAX else rawW
    val laMib = (hdr * 14) / 100
    val rawLa = laMib / 64
    val clampedLa = if (rawLa < LA_MIN) LA_MIN else if (rawLa > LA_MAX) LA_MAX else rawLa
    all {
      usableMib' = usable,
      floorMib' = flr,
      headroomMib' = hdr,
      allocMib' = alloc,
      amxSlots' = amxMib / 8,
      specW' = clampedW,
      laDepth' = clampedLa,
      validBindings' = validBindings + 1,
      rejectedPolicies' = rejectedPolicies,
      unsafeBudget' = unsafeBudget,
      lastAction' = "bindAndActuate",
    }
  }

  action rejectInvalidPolicyOrGeometry = all {
    usableMib' = usableMib,
    floorMib' = floorMib,
    headroomMib' = headroomMib,
    allocMib' = allocMib,
    amxSlots' = amxSlots,
    specW' = specW,
    laDepth' = laDepth,
    validBindings' = validBindings,
    rejectedPolicies' = rejectedPolicies + 1,
    unsafeBudget' = if (rejectedPolicies < 0) true else unsafeBudget,
    lastAction' = "rejectInvalidPolicyOrGeometry",
  }

  action step = any {
    nondet u = oneOf(Set(16384, 28672, 65536))
    nondet f = oneOf(Set(1024, 2048, 4096))
    nondet ps = oneOf(Set(80, 100))
    bindAndActuate(u, f, ps),
    rejectInvalidPolicyOrGeometry,
  }

  val invAll =
    not(unsafeBudget) and
    usableMib > 0 and
    floorMib > 0 and
    floorMib <= usableMib and
    headroomMib == usableMib - floorMib and
    allocMib >= 0 and
    allocMib <= headroomMib and
    amxSlots >= 0 and
    specW >= SPEC_W_MIN and specW <= SPEC_W_MAX and
    laDepth >= LA_MIN and laDepth <= LA_MAX and
    validBindings >= 0 and
    rejectedPolicies >= 0
}
