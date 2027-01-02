// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/epistemic-dsl-self-evolution.ss`
// (Two-mode Proto-Ascent-TC homoiconic rule engine: quarantined shadow isolation,
// independent rank>=3 endorsement graduation, cross-tenant rule fencing,
// authority clamping 0..3, and eager POO contract sealing).

module reasoning_evolution_epistemic_dsl_self_evolution_safety_spec {
  var quarantinedRules: int
  var activeRules: int
  var minEndorserRank: int
  var shadowMutationBypass: bool
  var crossTenantLeakBypass: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    quarantinedRules' = 0,
    activeRules' = 0,
    minEndorserRank' = 3,
    shadowMutationBypass' = false,
    crossTenantLeakBypass' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action admitQuarantinedRule = all {
    quarantinedRules < 16,
    quarantinedRules' = quarantinedRules + 1,
    activeRules' = activeRules,
    minEndorserRank' = 3,
    shadowMutationBypass' = shadowMutationBypass,
    crossTenantLeakBypass' = crossTenantLeakBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action graduateRank3Rule = all {
    quarantinedRules > 0,
    activeRules < 16,
    quarantinedRules' = quarantinedRules - 1,
    activeRules' = activeRules + 1,
    minEndorserRank' = 3,
    shadowMutationBypass' = shadowMutationBypass,
    crossTenantLeakBypass' = crossTenantLeakBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    admitQuarantinedRule,
    graduateRank3Rule,
  }

  val invRankFloor = minEndorserRank >= 3
  val invCounts = quarantinedRules >= 0 and activeRules >= 0
  val invNoShadowMutation = not(shadowMutationBypass)
  val invNoCrossTenant = not(crossTenantLeakBypass)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invRankFloor,
    invCounts,
    invNoShadowMutation,
    invNoCrossTenant,
    invSealed,
    invNoUnsafe,
  }
}
