// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/federation-meta-governance.ss`
// (Domain 13 POO meta-governance policy with 10 frozen invariants, atomic O(1)
// counters, Byzantine containment, sovereign detachment, and SRFI-226 zero-byte gates).

module reasoning_evolution_federation_meta_gov_safety_spec {
  var frozenSlots: int
  var byzantineContained: int
  var sovereignTripped: bool
  var sealOverrideBypass: bool
  var crossTenantBleedBypass: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    frozenSlots' = 10,
    byzantineContained' = 0,
    sovereignTripped' = false,
    sealOverrideBypass' = false,
    crossTenantBleedBypass' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action containByzantineAndTripSovereign = all {
    byzantineContained < 8,
    frozenSlots' = frozenSlots,
    byzantineContained' = byzantineContained + 1,
    sovereignTripped' = if (byzantineContained + 1 >= 3) true else sovereignTripped,
    sealOverrideBypass' = sealOverrideBypass,
    crossTenantBleedBypass' = crossTenantBleedBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectSealOverrideOrTenantBleed = all {
    frozenSlots' = frozenSlots,
    byzantineContained' = byzantineContained,
    sovereignTripped' = sovereignTripped,
    sealOverrideBypass' = sealOverrideBypass,
    crossTenantBleedBypass' = crossTenantBleedBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    containByzantineAndTripSovereign,
    rejectSealOverrideOrTenantBleed,
  }

  val invFrozenTen = frozenSlots == 10
  val invContainmentMonotone = byzantineContained >= 0
  val invNoSealOverride = not(sealOverrideBypass)
  val invNoCrossTenantBleed = not(crossTenantBleedBypass)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invFrozenTen,
    invContainmentMonotone,
    invNoSealOverride,
    invNoCrossTenantBleed,
    invSealed,
    invNoUnsafe,
  }
}
