// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Adversarial Quint Model for Complete `profiles/` Closure Below
// `models/`, Extensible POO CLOS-MOP `ModelGraphFamilyRegistry`,
// `reasoning/temporal-causality` Runtime Decoupling, and Tier-1 SSOT
// Tri-Domain QSBR Safety.

module profiles_temporal_closure_core {
  // Architectural tiers:
  //   1 = std, 2 = compiler/profiles, 3 = kernel, 4 = models,
  //   5 = runtime, 6 = reasoning/temporal-causality, 7 = server
  val TIER_STD       = 1
  val TIER_PROFILES  = 2
  val TIER_KERNEL    = 3
  val TIER_MODELS    = 4
  val TIER_RUNTIME   = 5
  val TIER_TEMPORAL  = 6
  val TIER_SERVER    = 7

  // Model family registry slot states:
  //   0 = unregistered, 1 = registered-valid, 2 = registered-malformed (forbidden!)
  val FAM_NONE       = 0
  val FAM_VALID      = 1
  val FAM_MALFORMED  = 2

  var profilesAbsMaxTarget: int
  var profilesRelMaxTarget: int
  var temporalImportsRuntime: bool
  var familySlotA: int
  var familySlotB: int
  var scopedOverrideActive: bool
  var scopedOverrideLeaked: bool
  var retireEp: int
  var cpuSafeEp: int
  var gpuFenceEp: int
  var minParkedEp: int
  var reclaimed: bool

  action init = all {
    profilesAbsMaxTarget' = TIER_KERNEL,
    profilesRelMaxTarget' = TIER_PROFILES,
    temporalImportsRuntime' = false,
    familySlotA' = FAM_NONE,
    familySlotB' = FAM_NONE,
    scopedOverrideActive' = false,
    scopedOverrideLeaked' = false,
    retireEp' = 10,
    cpuSafeEp' = 10,
    gpuFenceEp' = 10,
    minParkedEp' = 10,
    reclaimed' = false,
  }

  // Register a contract-admitted ModelGraphContract family into slot A
  action registerValidFamilyA = all {
    familySlotA' = FAM_VALID,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotB' = familySlotB,
    scopedOverrideActive' = scopedOverrideActive,
    scopedOverrideLeaked' = scopedOverrideLeaked,
    retireEp' = retireEp,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    minParkedEp' = minParkedEp,
    reclaimed' = reclaimed,
  }

  // Reject a malformed ModelGraphContract family via CLOS `contract-and` gate
  action rejectMalformedFamilyB = all {
    familySlotB' = familySlotB,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotA' = familySlotA,
    scopedOverrideActive' = scopedOverrideActive,
    scopedOverrideLeaked' = scopedOverrideLeaked,
    retireEp' = retireEp,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    minParkedEp' = minParkedEp,
    reclaimed' = reclaimed,
  }

  // Enter dynamic `with-model-graph-family` scoped override
  action enterScopedOverride = all {
    not(scopedOverrideActive),
    scopedOverrideActive' = true,
    scopedOverrideLeaked' = false,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotA' = familySlotA,
    familySlotB' = familySlotB,
    retireEp' = retireEp,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    minParkedEp' = minParkedEp,
    reclaimed' = reclaimed,
  }

  // Exit dynamic `with-model-graph-family` with mandatory unwind restoration
  action exitScopedOverride = all {
    scopedOverrideActive,
    scopedOverrideActive' = false,
    scopedOverrideLeaked' = false,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotA' = familySlotA,
    familySlotB' = familySlotB,
    retireEp' = retireEp,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    minParkedEp' = minParkedEp,
    reclaimed' = reclaimed,
  }

  // Advance tri-domain epochs (CPU, GPU, parked continuation floor)
  action advanceEpochs = all {
    cpuSafeEp' = cpuSafeEp + 1,
    gpuFenceEp' = gpuFenceEp + 1,
    minParkedEp' = minParkedEp + 1,
    reclaimed' = reclaimed,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotA' = familySlotA,
    familySlotB' = familySlotB,
    scopedOverrideActive' = scopedOverrideActive,
    scopedOverrideLeaked' = scopedOverrideLeaked,
    retireEp' = retireEp,
  }

  // Safe tri-domain QSBR reclaim (strictly requires all 3 epochs > retireEp)
  action reclaimSafe = all {
    cpuSafeEp > retireEp,
    gpuFenceEp > retireEp,
    minParkedEp > retireEp,
    reclaimed' = true,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotA' = familySlotA,
    familySlotB' = familySlotB,
    scopedOverrideActive' = scopedOverrideActive,
    scopedOverrideLeaked' = scopedOverrideLeaked,
    retireEp' = retireEp,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    minParkedEp' = minParkedEp,
  }

  val invProfilesClosedBelowModels =
    and(profilesAbsMaxTarget <= TIER_KERNEL, profilesRelMaxTarget <= TIER_KERNEL)

  val invTemporalDecoupledFromRuntime =
    not(temporalImportsRuntime)

  val invFamilyRegistryContractGate =
    and(familySlotA != FAM_MALFORMED, familySlotB != FAM_MALFORMED)

  val invScopedOverrideNoLeak =
    not(scopedOverrideLeaked)

  val invQsbrTriDomainSafe =
    implies(reclaimed, and(cpuSafeEp > retireEp, and(gpuFenceEp > retireEp, minParkedEp > retireEp)))

  val invAll = all {
    invProfilesClosedBelowModels,
    invTemporalDecoupledFromRuntime,
    invFamilyRegistryContractGate,
    invScopedOverrideNoLeak,
    invQsbrTriDomainSafe,
  }
}

module profiles_temporal_positive {
  import profiles_temporal_closure_core.*

  action step = any {
    registerValidFamilyA,
    rejectMalformedFamilyB,
    enterScopedOverride,
    exitScopedOverride,
    advanceEpochs,
    reclaimSafe,
  }

  run positiveLifecycleTest =
    init
      .then(registerValidFamilyA)
      .then(rejectMalformedFamilyB)
      .then(enterScopedOverride)
      .then(exitScopedOverride)
      .then(advanceEpochs)
      .then(reclaimSafe)
      .expect(invAll)
}

// NEG 1: `profiles/platforms/universal.ss` imports `models/qwen/profiles` (abs)
module neg_profiles_imports_models {
  import profiles_temporal_closure_core.*

  action badImport = all {
    profilesAbsMaxTarget' = TIER_MODELS,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotA' = familySlotA,
    familySlotB' = familySlotB,
    scopedOverrideActive' = scopedOverrideActive,
    scopedOverrideLeaked' = scopedOverrideLeaked,
    retireEp' = retireEp,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    minParkedEp' = minParkedEp,
    reclaimed' = reclaimed,
  }

  action step = badImport
}

// NEG 2: `profiles/` uses hidden relative import `"../../models/gemma/profiles.ss"`
module neg_profiles_hidden_relative_import_models {
  import profiles_temporal_closure_core.*

  action badRelImport = all {
    profilesRelMaxTarget' = TIER_MODELS,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotA' = familySlotA,
    familySlotB' = familySlotB,
    scopedOverrideActive' = scopedOverrideActive,
    scopedOverrideLeaked' = scopedOverrideLeaked,
    retireEp' = retireEp,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    minParkedEp' = minParkedEp,
    reclaimed' = reclaimed,
  }

  action step = badRelImport
}

// NEG 3: `reasoning/temporal-causality` imports `runtime/concurrency/atomic`
module neg_temporal_causality_imports_runtime_atomic {
  import profiles_temporal_closure_core.*

  action badTemporalRuntime = all {
    temporalImportsRuntime' = true,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    familySlotA' = familySlotA,
    familySlotB' = familySlotB,
    scopedOverrideActive' = scopedOverrideActive,
    scopedOverrideLeaked' = scopedOverrideLeaked,
    retireEp' = retireEp,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    minParkedEp' = minParkedEp,
    reclaimed' = reclaimed,
  }

  action step = badTemporalRuntime
}

// NEG 4: Malformed model-family prototype bypasses CLOS `contract-and` gate
module neg_malformed_model_family_bypasses_contract_and {
  import profiles_temporal_closure_core.*

  action badAdmit = all {
    familySlotB' = FAM_MALFORMED,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotA' = familySlotA,
    scopedOverrideActive' = scopedOverrideActive,
    scopedOverrideLeaked' = scopedOverrideLeaked,
    retireEp' = retireEp,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    minParkedEp' = minParkedEp,
    reclaimed' = reclaimed,
  }

  action step = badAdmit
}

// NEG 5: Dynamic `with-model-graph-family` override leaks after scope exit
module neg_scoped_family_override_leaks_after_exit {
  import profiles_temporal_closure_core.*

  action badExitLeak = all {
    scopedOverrideLeaked' = true,
    scopedOverrideActive' = false,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotA' = familySlotA,
    familySlotB' = familySlotB,
    retireEp' = retireEp,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    minParkedEp' = minParkedEp,
    reclaimed' = reclaimed,
  }

  action step = badExitLeak
}

// NEG 6: Tri-domain QSBR reclaims while parked continuation lags `<= retireEp`
module neg_qsbr_reclaims_with_lagging_parked_cont {
  import profiles_temporal_closure_core.*

  action badPrematureReclaim = all {
    cpuSafeEp' = retireEp + 5,
    gpuFenceEp' = retireEp + 5,
    minParkedEp' = retireEp,
    reclaimed' = true,
    profilesAbsMaxTarget' = profilesAbsMaxTarget,
    profilesRelMaxTarget' = profilesRelMaxTarget,
    temporalImportsRuntime' = temporalImportsRuntime,
    familySlotA' = familySlotA,
    familySlotB' = familySlotB,
    scopedOverrideActive' = scopedOverrideActive,
    scopedOverrideLeaked' = scopedOverrideLeaked,
    retireEp' = retireEp,
  }

  action step = badPrematureReclaim
}
