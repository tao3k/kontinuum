// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerHoistedSpecTreeServingSpec.lean`.
// POO-unified Weight-Shared Hoisted-Batch SMP Speculative Tree Superwave &
// Live Server.SpeculativePlane / Server.HttpPlane JEPA-WEAVE Serving + 6 delta mutants.

module beyond_transformer_hoisted_spec_tree_serving_base {
  var requiredDredEpoch: int
  var crossTenantLeaks: int
  var staleEpochExecutions: int
  var refutedPremiseGpuWakes: int
  var zombieEntries: int
  var recertPendingMask: int
  var completedHttpClusterTurns: int
  var singleSuperwaveSweeps: int
  var serialCascadeSweeps: int
  var preCalibrationMseMilli: int
  var postCalibrationMseMilli: int
  var taintedUpdates: int
  var completedSpecPlaneTurns: int
  var hoistedWeightPasses: int
  var naiveScalarWeightPasses: int
  var smpFalseSharingViolations: int
  var zeroUlpParityViolations: int
  var leakedCowSeqs: int
  var completedHoistedSuperwaves: int

  action init = all {
    requiredDredEpoch' = 1,
    crossTenantLeaks' = 0,
    staleEpochExecutions' = 0,
    refutedPremiseGpuWakes' = 0,
    zombieEntries' = 0,
    recertPendingMask' = 8,
    completedHttpClusterTurns' = 0,
    singleSuperwaveSweeps' = 1,
    serialCascadeSweeps' = 4,
    preCalibrationMseMilli' = 840,
    postCalibrationMseMilli' = 310,
    taintedUpdates' = 0,
    completedSpecPlaneTurns' = 0,
    hoistedWeightPasses' = 1,
    naiveScalarWeightPasses' = 6,
    smpFalseSharingViolations' = 0,
    zeroUlpParityViolations' = 0,
    leakedCowSeqs' = 0,
    completedHoistedSuperwaves' = 0,
  }

  action stepHttpWeaveClusterIngressTurn(retractOrRefuteProbe: bool): bool = all {
    (completedHttpClusterTurns < 128),
    requiredDredEpoch' = (if (retractOrRefuteProbe) (requiredDredEpoch + 1) else requiredDredEpoch),
    crossTenantLeaks' = 0,
    staleEpochExecutions' = 0,
    refutedPremiseGpuWakes' = 0,
    zombieEntries' = 0,
    recertPendingMask' = 8,
    completedHttpClusterTurns' = (completedHttpClusterTurns + 1),
    singleSuperwaveSweeps' = singleSuperwaveSweeps, serialCascadeSweeps' = serialCascadeSweeps, preCalibrationMseMilli' = preCalibrationMseMilli, postCalibrationMseMilli' = postCalibrationMseMilli, taintedUpdates' = taintedUpdates, completedSpecPlaneTurns' = completedSpecPlaneTurns,
    hoistedWeightPasses' = hoistedWeightPasses, naiveScalarWeightPasses' = naiveScalarWeightPasses, smpFalseSharingViolations' = smpFalseSharingViolations, zeroUlpParityViolations' = zeroUlpParityViolations, leakedCowSeqs' = leakedCowSeqs, completedHoistedSuperwaves' = completedHoistedSuperwaves,
  }

  action stepSpecPlaneClosedLoopTurn(taintedProbe: bool): bool = all {
    (completedSpecPlaneTurns < 128),
    singleSuperwaveSweeps' = 1,
    serialCascadeSweeps' = 4,
    preCalibrationMseMilli' = 840,
    postCalibrationMseMilli' = (if (taintedProbe) 420 else 260),
    taintedUpdates' = 0,
    completedSpecPlaneTurns' = (completedSpecPlaneTurns + 1),
    requiredDredEpoch' = requiredDredEpoch, crossTenantLeaks' = crossTenantLeaks, staleEpochExecutions' = staleEpochExecutions, refutedPremiseGpuWakes' = refutedPremiseGpuWakes, zombieEntries' = zombieEntries, recertPendingMask' = recertPendingMask,
    completedHttpClusterTurns' = completedHttpClusterTurns, hoistedWeightPasses' = hoistedWeightPasses, naiveScalarWeightPasses' = naiveScalarWeightPasses, smpFalseSharingViolations' = smpFalseSharingViolations, zeroUlpParityViolations' = zeroUlpParityViolations, leakedCowSeqs' = leakedCowSeqs,
    completedHoistedSuperwaves' = completedHoistedSuperwaves,
  }

  action stepHoistedBatchSmpSpecTreeWave(wideBatchProbe: bool): bool = all {
    (completedHoistedSuperwaves < 128),
    hoistedWeightPasses' = (if (wideBatchProbe) 2 else 1),
    naiveScalarWeightPasses' = (if (wideBatchProbe) 11 else 6),
    smpFalseSharingViolations' = 0,
    zeroUlpParityViolations' = 0,
    leakedCowSeqs' = 0,
    completedHoistedSuperwaves' = (completedHoistedSuperwaves + 1),
    requiredDredEpoch' = requiredDredEpoch, crossTenantLeaks' = crossTenantLeaks, staleEpochExecutions' = staleEpochExecutions, refutedPremiseGpuWakes' = refutedPremiseGpuWakes, zombieEntries' = zombieEntries, recertPendingMask' = recertPendingMask,
    completedHttpClusterTurns' = completedHttpClusterTurns, singleSuperwaveSweeps' = singleSuperwaveSweeps, serialCascadeSweeps' = serialCascadeSweeps, preCalibrationMseMilli' = preCalibrationMseMilli, postCalibrationMseMilli' = postCalibrationMseMilli, taintedUpdates' = taintedUpdates,
    completedSpecPlaneTurns' = completedSpecPlaneTurns,
  }

  action baseStep = any {
    {
      nondet retractOrRefuteProbe = oneOf(Set(false, true))
      stepHttpWeaveClusterIngressTurn(retractOrRefuteProbe)
    },
    {
      nondet taintedProbe = oneOf(Set(false, true))
      stepSpecPlaneClosedLoopTurn(taintedProbe)
    },
    {
      nondet wideBatchProbe = oneOf(Set(false, true))
      stepHoistedBatchSmpSpecTreeWave(wideBatchProbe)
    },
  }

  val invHttpWeaveEpochIngressSafety = and {
    (requiredDredEpoch >= 1),
    (crossTenantLeaks == 0),
    (staleEpochExecutions == 0),
    (refutedPremiseGpuWakes == 0),
    (zombieEntries == 0),
    (recertPendingMask == 8),
    (completedHttpClusterTurns >= 0)
  }
  val invSpecPlaneSingleSuperwaveSafety = and {
    (singleSuperwaveSweeps < serialCascadeSweeps),
    (postCalibrationMseMilli < preCalibrationMseMilli),
    (taintedUpdates == 0),
    (completedSpecPlaneTurns >= 0)
  }
  val invHoistedBatchSmpSpecTreeSafety = and {
    (hoistedWeightPasses < naiveScalarWeightPasses),
    (smpFalseSharingViolations == 0),
    (zeroUlpParityViolations == 0),
    (leakedCowSeqs == 0),
    (completedHoistedSuperwaves >= 0)
  }

  val invAll = all {
    invHttpWeaveEpochIngressSafety,
    invSpecPlaneSingleSuperwaveSafety,
    invHoistedBatchSmpSpecTreeSafety,
  }
}

module beyond_transformer_hoisted_spec_tree_serving_positive {
  import beyond_transformer_hoisted_spec_tree_serving_base.*
  export beyond_transformer_hoisted_spec_tree_serving_base.*

  action step = baseStep

  run positiveBeyondTransformerHoistedSpecTreeServingLifecycleTest =
    init
      .then(init)
      .then(stepHoistedBatchSmpSpecTreeWave(false))
      .then(stepHoistedBatchSmpSpecTreeWave(true))
      .then(stepSpecPlaneClosedLoopTurn(false))
      .then(stepSpecPlaneClosedLoopTurn(true))
      .then(stepHttpWeaveClusterIngressTurn(false))
      .then(stepHttpWeaveClusterIngressTurn(true))
      .expect(and {
    invAll,
    (completedHoistedSuperwaves == 2),
    (smpFalseSharingViolations == 0),
    (zeroUlpParityViolations == 0),
    (leakedCowSeqs == 0),
    (completedSpecPlaneTurns == 2),
    (taintedUpdates == 0),
    (completedHttpClusterTurns == 2),
    (crossTenantLeaks == 0),
    (staleEpochExecutions == 0),
    (refutedPremiseGpuWakes == 0),
    (zombieEntries == 0),
    (recertPendingMask == 8)
  })
}

module neg_unhoisted_scalar_weight_regression {
  import beyond_transformer_hoisted_spec_tree_serving_base.*

  action stepHoistedBatchSmpSpecTreeWave__mut(wideBatchProbe: bool): bool = all {
    (completedHoistedSuperwaves < 128),
    hoistedWeightPasses' = 11,
    naiveScalarWeightPasses' = (if (wideBatchProbe) 11 else 6),
    smpFalseSharingViolations' = 0,
    zeroUlpParityViolations' = 0,
    leakedCowSeqs' = 0,
    completedHoistedSuperwaves' = (completedHoistedSuperwaves + 1),
    requiredDredEpoch' = requiredDredEpoch, crossTenantLeaks' = crossTenantLeaks, staleEpochExecutions' = staleEpochExecutions, refutedPremiseGpuWakes' = refutedPremiseGpuWakes, zombieEntries' = zombieEntries, recertPendingMask' = recertPendingMask,
    completedHttpClusterTurns' = completedHttpClusterTurns, singleSuperwaveSweeps' = singleSuperwaveSweeps, serialCascadeSweeps' = serialCascadeSweeps, preCalibrationMseMilli' = preCalibrationMseMilli, postCalibrationMseMilli' = postCalibrationMseMilli, taintedUpdates' = taintedUpdates,
    completedSpecPlaneTurns' = completedSpecPlaneTurns,
  }

  action step = any {
    {
      nondet retractOrRefuteProbe = oneOf(Set(false, true))
      stepHttpWeaveClusterIngressTurn(retractOrRefuteProbe)
    },
    {
      nondet taintedProbe = oneOf(Set(false, true))
      stepSpecPlaneClosedLoopTurn(taintedProbe)
    },
    {
      nondet wideBatchProbe = oneOf(Set(false, true))
      stepHoistedBatchSmpSpecTreeWave__mut(wideBatchProbe)
    },
  }

  run positiveBeyondTransformerHoistedSpecTreeServingLifecycleTest =
    init
      .then(init)
      .then(stepHoistedBatchSmpSpecTreeWave(false))
      .then(stepHoistedBatchSmpSpecTreeWave(true))
      .then(stepSpecPlaneClosedLoopTurn(false))
      .then(stepSpecPlaneClosedLoopTurn(true))
      .then(stepHttpWeaveClusterIngressTurn(false))
      .then(stepHttpWeaveClusterIngressTurn(true))
      .expect(and {
    invAll,
    (completedHoistedSuperwaves == 2),
    (smpFalseSharingViolations == 0),
    (zeroUlpParityViolations == 0),
    (leakedCowSeqs == 0),
    (completedSpecPlaneTurns == 2),
    (taintedUpdates == 0),
    (completedHttpClusterTurns == 2),
    (crossTenantLeaks == 0),
    (staleEpochExecutions == 0),
    (refutedPremiseGpuWakes == 0),
    (zombieEntries == 0),
    (recertPendingMask == 8)
  })
}

module neg_zero_ulp_parity_drift {
  import beyond_transformer_hoisted_spec_tree_serving_base.*

  action stepHoistedBatchSmpSpecTreeWave__mut(wideBatchProbe: bool): bool = all {
    (completedHoistedSuperwaves < 128),
    hoistedWeightPasses' = (if (wideBatchProbe) 2 else 1),
    naiveScalarWeightPasses' = (if (wideBatchProbe) 11 else 6),
    smpFalseSharingViolations' = 0,
    zeroUlpParityViolations' = 1,
    leakedCowSeqs' = 0,
    completedHoistedSuperwaves' = (completedHoistedSuperwaves + 1),
    requiredDredEpoch' = requiredDredEpoch, crossTenantLeaks' = crossTenantLeaks, staleEpochExecutions' = staleEpochExecutions, refutedPremiseGpuWakes' = refutedPremiseGpuWakes, zombieEntries' = zombieEntries, recertPendingMask' = recertPendingMask,
    completedHttpClusterTurns' = completedHttpClusterTurns, singleSuperwaveSweeps' = singleSuperwaveSweeps, serialCascadeSweeps' = serialCascadeSweeps, preCalibrationMseMilli' = preCalibrationMseMilli, postCalibrationMseMilli' = postCalibrationMseMilli, taintedUpdates' = taintedUpdates,
    completedSpecPlaneTurns' = completedSpecPlaneTurns,
  }

  action step = any {
    {
      nondet retractOrRefuteProbe = oneOf(Set(false, true))
      stepHttpWeaveClusterIngressTurn(retractOrRefuteProbe)
    },
    {
      nondet taintedProbe = oneOf(Set(false, true))
      stepSpecPlaneClosedLoopTurn(taintedProbe)
    },
    {
      nondet wideBatchProbe = oneOf(Set(false, true))
      stepHoistedBatchSmpSpecTreeWave__mut(wideBatchProbe)
    },
  }

  run positiveBeyondTransformerHoistedSpecTreeServingLifecycleTest =
    init
      .then(init)
      .then(stepHoistedBatchSmpSpecTreeWave(false))
      .then(stepHoistedBatchSmpSpecTreeWave(true))
      .then(stepSpecPlaneClosedLoopTurn(false))
      .then(stepSpecPlaneClosedLoopTurn(true))
      .then(stepHttpWeaveClusterIngressTurn(false))
      .then(stepHttpWeaveClusterIngressTurn(true))
      .expect(and {
    invAll,
    (completedHoistedSuperwaves == 2),
    (smpFalseSharingViolations == 0),
    (zeroUlpParityViolations == 0),
    (leakedCowSeqs == 0),
    (completedSpecPlaneTurns == 2),
    (taintedUpdates == 0),
    (completedHttpClusterTurns == 2),
    (crossTenantLeaks == 0),
    (staleEpochExecutions == 0),
    (refutedPremiseGpuWakes == 0),
    (zombieEntries == 0),
    (recertPendingMask == 8)
  })
}

module neg_leaked_spec_tree_cow_seq {
  import beyond_transformer_hoisted_spec_tree_serving_base.*

  action stepHoistedBatchSmpSpecTreeWave__mut(wideBatchProbe: bool): bool = all {
    (completedHoistedSuperwaves < 128),
    hoistedWeightPasses' = (if (wideBatchProbe) 2 else 1),
    naiveScalarWeightPasses' = (if (wideBatchProbe) 11 else 6),
    smpFalseSharingViolations' = 0,
    zeroUlpParityViolations' = 0,
    leakedCowSeqs' = 1,
    completedHoistedSuperwaves' = (completedHoistedSuperwaves + 1),
    requiredDredEpoch' = requiredDredEpoch, crossTenantLeaks' = crossTenantLeaks, staleEpochExecutions' = staleEpochExecutions, refutedPremiseGpuWakes' = refutedPremiseGpuWakes, zombieEntries' = zombieEntries, recertPendingMask' = recertPendingMask,
    completedHttpClusterTurns' = completedHttpClusterTurns, singleSuperwaveSweeps' = singleSuperwaveSweeps, serialCascadeSweeps' = serialCascadeSweeps, preCalibrationMseMilli' = preCalibrationMseMilli, postCalibrationMseMilli' = postCalibrationMseMilli, taintedUpdates' = taintedUpdates,
    completedSpecPlaneTurns' = completedSpecPlaneTurns,
  }

  action step = any {
    {
      nondet retractOrRefuteProbe = oneOf(Set(false, true))
      stepHttpWeaveClusterIngressTurn(retractOrRefuteProbe)
    },
    {
      nondet taintedProbe = oneOf(Set(false, true))
      stepSpecPlaneClosedLoopTurn(taintedProbe)
    },
    {
      nondet wideBatchProbe = oneOf(Set(false, true))
      stepHoistedBatchSmpSpecTreeWave__mut(wideBatchProbe)
    },
  }

  run positiveBeyondTransformerHoistedSpecTreeServingLifecycleTest =
    init
      .then(init)
      .then(stepHoistedBatchSmpSpecTreeWave(false))
      .then(stepHoistedBatchSmpSpecTreeWave(true))
      .then(stepSpecPlaneClosedLoopTurn(false))
      .then(stepSpecPlaneClosedLoopTurn(true))
      .then(stepHttpWeaveClusterIngressTurn(false))
      .then(stepHttpWeaveClusterIngressTurn(true))
      .expect(and {
    invAll,
    (completedHoistedSuperwaves == 2),
    (smpFalseSharingViolations == 0),
    (zeroUlpParityViolations == 0),
    (leakedCowSeqs == 0),
    (completedSpecPlaneTurns == 2),
    (taintedUpdates == 0),
    (completedHttpClusterTurns == 2),
    (crossTenantLeaks == 0),
    (staleEpochExecutions == 0),
    (refutedPremiseGpuWakes == 0),
    (zombieEntries == 0),
    (recertPendingMask == 8)
  })
}

module neg_http_stale_dred_epoch_execution {
  import beyond_transformer_hoisted_spec_tree_serving_base.*

  action stepHttpWeaveClusterIngressTurn__mut(retractOrRefuteProbe: bool): bool = all {
    (completedHttpClusterTurns < 128),
    requiredDredEpoch' = (if (retractOrRefuteProbe) (requiredDredEpoch + 1) else requiredDredEpoch),
    crossTenantLeaks' = 0,
    staleEpochExecutions' = 1,
    refutedPremiseGpuWakes' = 0,
    zombieEntries' = 0,
    recertPendingMask' = 8,
    completedHttpClusterTurns' = (completedHttpClusterTurns + 1),
    singleSuperwaveSweeps' = singleSuperwaveSweeps, serialCascadeSweeps' = serialCascadeSweeps, preCalibrationMseMilli' = preCalibrationMseMilli, postCalibrationMseMilli' = postCalibrationMseMilli, taintedUpdates' = taintedUpdates, completedSpecPlaneTurns' = completedSpecPlaneTurns,
    hoistedWeightPasses' = hoistedWeightPasses, naiveScalarWeightPasses' = naiveScalarWeightPasses, smpFalseSharingViolations' = smpFalseSharingViolations, zeroUlpParityViolations' = zeroUlpParityViolations, leakedCowSeqs' = leakedCowSeqs, completedHoistedSuperwaves' = completedHoistedSuperwaves,
  }

  action step = any {
    {
      nondet retractOrRefuteProbe = oneOf(Set(false, true))
      stepHttpWeaveClusterIngressTurn__mut(retractOrRefuteProbe)
    },
    {
      nondet taintedProbe = oneOf(Set(false, true))
      stepSpecPlaneClosedLoopTurn(taintedProbe)
    },
    {
      nondet wideBatchProbe = oneOf(Set(false, true))
      stepHoistedBatchSmpSpecTreeWave(wideBatchProbe)
    },
  }

  run positiveBeyondTransformerHoistedSpecTreeServingLifecycleTest =
    init
      .then(init)
      .then(stepHoistedBatchSmpSpecTreeWave(false))
      .then(stepHoistedBatchSmpSpecTreeWave(true))
      .then(stepSpecPlaneClosedLoopTurn(false))
      .then(stepSpecPlaneClosedLoopTurn(true))
      .then(stepHttpWeaveClusterIngressTurn(false))
      .then(stepHttpWeaveClusterIngressTurn(true))
      .expect(and {
    invAll,
    (completedHoistedSuperwaves == 2),
    (smpFalseSharingViolations == 0),
    (zeroUlpParityViolations == 0),
    (leakedCowSeqs == 0),
    (completedSpecPlaneTurns == 2),
    (taintedUpdates == 0),
    (completedHttpClusterTurns == 2),
    (crossTenantLeaks == 0),
    (staleEpochExecutions == 0),
    (refutedPremiseGpuWakes == 0),
    (zombieEntries == 0),
    (recertPendingMask == 8)
  })
}

module neg_http_cross_tenant_leak {
  import beyond_transformer_hoisted_spec_tree_serving_base.*

  action stepHttpWeaveClusterIngressTurn__mut(retractOrRefuteProbe: bool): bool = all {
    (completedHttpClusterTurns < 128),
    requiredDredEpoch' = (if (retractOrRefuteProbe) (requiredDredEpoch + 1) else requiredDredEpoch),
    crossTenantLeaks' = 1,
    staleEpochExecutions' = 0,
    refutedPremiseGpuWakes' = 0,
    zombieEntries' = 0,
    recertPendingMask' = 8,
    completedHttpClusterTurns' = (completedHttpClusterTurns + 1),
    singleSuperwaveSweeps' = singleSuperwaveSweeps, serialCascadeSweeps' = serialCascadeSweeps, preCalibrationMseMilli' = preCalibrationMseMilli, postCalibrationMseMilli' = postCalibrationMseMilli, taintedUpdates' = taintedUpdates, completedSpecPlaneTurns' = completedSpecPlaneTurns,
    hoistedWeightPasses' = hoistedWeightPasses, naiveScalarWeightPasses' = naiveScalarWeightPasses, smpFalseSharingViolations' = smpFalseSharingViolations, zeroUlpParityViolations' = zeroUlpParityViolations, leakedCowSeqs' = leakedCowSeqs, completedHoistedSuperwaves' = completedHoistedSuperwaves,
  }

  action step = any {
    {
      nondet retractOrRefuteProbe = oneOf(Set(false, true))
      stepHttpWeaveClusterIngressTurn__mut(retractOrRefuteProbe)
    },
    {
      nondet taintedProbe = oneOf(Set(false, true))
      stepSpecPlaneClosedLoopTurn(taintedProbe)
    },
    {
      nondet wideBatchProbe = oneOf(Set(false, true))
      stepHoistedBatchSmpSpecTreeWave(wideBatchProbe)
    },
  }

  run positiveBeyondTransformerHoistedSpecTreeServingLifecycleTest =
    init
      .then(init)
      .then(stepHoistedBatchSmpSpecTreeWave(false))
      .then(stepHoistedBatchSmpSpecTreeWave(true))
      .then(stepSpecPlaneClosedLoopTurn(false))
      .then(stepSpecPlaneClosedLoopTurn(true))
      .then(stepHttpWeaveClusterIngressTurn(false))
      .then(stepHttpWeaveClusterIngressTurn(true))
      .expect(and {
    invAll,
    (completedHoistedSuperwaves == 2),
    (smpFalseSharingViolations == 0),
    (zeroUlpParityViolations == 0),
    (leakedCowSeqs == 0),
    (completedSpecPlaneTurns == 2),
    (taintedUpdates == 0),
    (completedHttpClusterTurns == 2),
    (crossTenantLeaks == 0),
    (staleEpochExecutions == 0),
    (refutedPremiseGpuWakes == 0),
    (zombieEntries == 0),
    (recertPendingMask == 8)
  })
}

module neg_refuted_premise_wakes_gpu {
  import beyond_transformer_hoisted_spec_tree_serving_base.*

  action stepHttpWeaveClusterIngressTurn__mut(retractOrRefuteProbe: bool): bool = all {
    (completedHttpClusterTurns < 128),
    requiredDredEpoch' = (if (retractOrRefuteProbe) (requiredDredEpoch + 1) else requiredDredEpoch),
    crossTenantLeaks' = 0,
    staleEpochExecutions' = 0,
    refutedPremiseGpuWakes' = 1,
    zombieEntries' = 0,
    recertPendingMask' = 8,
    completedHttpClusterTurns' = (completedHttpClusterTurns + 1),
    singleSuperwaveSweeps' = singleSuperwaveSweeps, serialCascadeSweeps' = serialCascadeSweeps, preCalibrationMseMilli' = preCalibrationMseMilli, postCalibrationMseMilli' = postCalibrationMseMilli, taintedUpdates' = taintedUpdates, completedSpecPlaneTurns' = completedSpecPlaneTurns,
    hoistedWeightPasses' = hoistedWeightPasses, naiveScalarWeightPasses' = naiveScalarWeightPasses, smpFalseSharingViolations' = smpFalseSharingViolations, zeroUlpParityViolations' = zeroUlpParityViolations, leakedCowSeqs' = leakedCowSeqs, completedHoistedSuperwaves' = completedHoistedSuperwaves,
  }

  action step = any {
    {
      nondet retractOrRefuteProbe = oneOf(Set(false, true))
      stepHttpWeaveClusterIngressTurn__mut(retractOrRefuteProbe)
    },
    {
      nondet taintedProbe = oneOf(Set(false, true))
      stepSpecPlaneClosedLoopTurn(taintedProbe)
    },
    {
      nondet wideBatchProbe = oneOf(Set(false, true))
      stepHoistedBatchSmpSpecTreeWave(wideBatchProbe)
    },
  }

  run positiveBeyondTransformerHoistedSpecTreeServingLifecycleTest =
    init
      .then(init)
      .then(stepHoistedBatchSmpSpecTreeWave(false))
      .then(stepHoistedBatchSmpSpecTreeWave(true))
      .then(stepSpecPlaneClosedLoopTurn(false))
      .then(stepSpecPlaneClosedLoopTurn(true))
      .then(stepHttpWeaveClusterIngressTurn(false))
      .then(stepHttpWeaveClusterIngressTurn(true))
      .expect(and {
    invAll,
    (completedHoistedSuperwaves == 2),
    (smpFalseSharingViolations == 0),
    (zeroUlpParityViolations == 0),
    (leakedCowSeqs == 0),
    (completedSpecPlaneTurns == 2),
    (taintedUpdates == 0),
    (completedHttpClusterTurns == 2),
    (crossTenantLeaks == 0),
    (staleEpochExecutions == 0),
    (refutedPremiseGpuWakes == 0),
    (zombieEntries == 0),
    (recertPendingMask == 8)
  })
}
