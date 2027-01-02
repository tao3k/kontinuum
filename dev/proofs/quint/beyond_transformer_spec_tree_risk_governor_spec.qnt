// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerSpecTreeRiskGovernorSpec.lean`.
// POO-unified Speculative Tree Persistent Wave Lowering +
// Multi-Tenant Conformal Risk-Ledger Forest Governor + 6 delta mutants.

module beyond_transformer_spec_tree_risk_governor_base {
  var tauCertMnats: int
  var admittedRiskMnats: int
  var remainingRiskMnats: int
  var exactFallbackBranches: int
  var crossTenantBranchLeaks: int
  var tb5ActiveUcQps: int
  var completedForestGovernances: int
  var topoOrderViolations: int
  var refutedBranchWavesEmitted: int
  var interstageHbmSpillBytes: int
  var sharedWaveDramBytes: int
  var unsharedBranchDramBytes: int
  var completedSpecTreeWaves: int

  action init = all {
    tauCertMnats' = 105,
    admittedRiskMnats' = 95,
    remainingRiskMnats' = 10,
    exactFallbackBranches' = 1,
    crossTenantBranchLeaks' = 0,
    tb5ActiveUcQps' = 10,
    completedForestGovernances' = 0,
    topoOrderViolations' = 0,
    refutedBranchWavesEmitted' = 0,
    interstageHbmSpillBytes' = 0,
    sharedWaveDramBytes' = 86016,
    unsharedBranchDramBytes' = 581632,
    completedSpecTreeWaves' = 0,
  }

  action stepConformalRiskSpecForestGovernance(exactFallbackTriggered: bool): bool = all {
    (completedForestGovernances < 128),
    tauCertMnats' = 105,
    admittedRiskMnats' = 95,
    remainingRiskMnats' = 10,
    exactFallbackBranches' = 1,
    crossTenantBranchLeaks' = 0,
    tb5ActiveUcQps' = 10,
    completedForestGovernances' = (completedForestGovernances + 1),
    topoOrderViolations' = topoOrderViolations, refutedBranchWavesEmitted' = refutedBranchWavesEmitted, interstageHbmSpillBytes' = interstageHbmSpillBytes, sharedWaveDramBytes' = sharedWaveDramBytes, unsharedBranchDramBytes' = unsharedBranchDramBytes, completedSpecTreeWaves' = completedSpecTreeWaves,
  }

  action stepSpecTreeWaveLowering(prunedRefutedSubtree: bool): bool = all {
    (completedSpecTreeWaves < 128),
    topoOrderViolations' = 0,
    refutedBranchWavesEmitted' = 0,
    interstageHbmSpillBytes' = 0,
    sharedWaveDramBytes' = 86016,
    unsharedBranchDramBytes' = 581632,
    completedSpecTreeWaves' = (completedSpecTreeWaves + 1),
    tauCertMnats' = tauCertMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats, exactFallbackBranches' = exactFallbackBranches, crossTenantBranchLeaks' = crossTenantBranchLeaks, tb5ActiveUcQps' = tb5ActiveUcQps,
    completedForestGovernances' = completedForestGovernances,
  }

  action baseStep = any {
    {
      nondet exactFallbackTriggered = oneOf(Set(false, true))
      stepConformalRiskSpecForestGovernance(exactFallbackTriggered)
    },
    {
      nondet prunedRefutedSubtree = oneOf(Set(false, true))
      stepSpecTreeWaveLowering(prunedRefutedSubtree)
    },
  }

  val invConformalRiskSpecForestSafety = and {
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (admittedRiskMnats <= tauCertMnats),
    (remainingRiskMnats >= 0),
    (crossTenantBranchLeaks == 0),
    (tb5ActiveUcQps <= 10),
    (completedForestGovernances >= 0)
  }
  val invSpecTreeWaveLoweringSafety = and {
    (topoOrderViolations == 0),
    (refutedBranchWavesEmitted == 0),
    (interstageHbmSpillBytes == 0),
    (sharedWaveDramBytes < unsharedBranchDramBytes),
    (completedSpecTreeWaves >= 0)
  }

  val invAll = all {
    invConformalRiskSpecForestSafety,
    invSpecTreeWaveLoweringSafety,
  }
}

module beyond_transformer_spec_tree_risk_governor_positive {
  import beyond_transformer_spec_tree_risk_governor_base.*
  export beyond_transformer_spec_tree_risk_governor_base.*

  action step = baseStep

  run positiveBeyondTransformerSpecTreeRiskGovernorLifecycleTest =
    init
      .then(stepSpecTreeWaveLowering(false))
      .then(stepSpecTreeWaveLowering(true))
      .then(stepConformalRiskSpecForestGovernance(false))
      .then(stepConformalRiskSpecForestGovernance(true))
      .expect(and {
    invAll,
    (completedSpecTreeWaves == 2),
    (topoOrderViolations == 0),
    (refutedBranchWavesEmitted == 0),
    (completedForestGovernances == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (crossTenantBranchLeaks == 0),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_topo_order_violation_admitted_in_spec_tree_wave {
  import beyond_transformer_spec_tree_risk_governor_base.*

  action stepSpecTreeWaveLowering__mut(prunedRefutedSubtree: bool): bool = all {
    (completedSpecTreeWaves < 128),
    topoOrderViolations' = 1,
    refutedBranchWavesEmitted' = 0,
    interstageHbmSpillBytes' = 0,
    sharedWaveDramBytes' = 86016,
    unsharedBranchDramBytes' = 581632,
    completedSpecTreeWaves' = (completedSpecTreeWaves + 1),
    tauCertMnats' = tauCertMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats, exactFallbackBranches' = exactFallbackBranches, crossTenantBranchLeaks' = crossTenantBranchLeaks, tb5ActiveUcQps' = tb5ActiveUcQps,
    completedForestGovernances' = completedForestGovernances,
  }

  action step = any {
    {
      nondet exactFallbackTriggered = oneOf(Set(false, true))
      stepConformalRiskSpecForestGovernance(exactFallbackTriggered)
    },
    {
      nondet prunedRefutedSubtree = oneOf(Set(false, true))
      stepSpecTreeWaveLowering__mut(prunedRefutedSubtree)
    },
  }

  run positiveBeyondTransformerSpecTreeRiskGovernorLifecycleTest =
    init
      .then(stepSpecTreeWaveLowering(false))
      .then(stepSpecTreeWaveLowering(true))
      .then(stepConformalRiskSpecForestGovernance(false))
      .then(stepConformalRiskSpecForestGovernance(true))
      .expect(and {
    invAll,
    (completedSpecTreeWaves == 2),
    (topoOrderViolations == 0),
    (refutedBranchWavesEmitted == 0),
    (completedForestGovernances == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (crossTenantBranchLeaks == 0),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_dred_refuted_branch_wave_emitted {
  import beyond_transformer_spec_tree_risk_governor_base.*

  action stepSpecTreeWaveLowering__mut(prunedRefutedSubtree: bool): bool = all {
    (completedSpecTreeWaves < 128),
    topoOrderViolations' = 0,
    refutedBranchWavesEmitted' = 1,
    interstageHbmSpillBytes' = 0,
    sharedWaveDramBytes' = 86016,
    unsharedBranchDramBytes' = 581632,
    completedSpecTreeWaves' = (completedSpecTreeWaves + 1),
    tauCertMnats' = tauCertMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats, exactFallbackBranches' = exactFallbackBranches, crossTenantBranchLeaks' = crossTenantBranchLeaks, tb5ActiveUcQps' = tb5ActiveUcQps,
    completedForestGovernances' = completedForestGovernances,
  }

  action step = any {
    {
      nondet exactFallbackTriggered = oneOf(Set(false, true))
      stepConformalRiskSpecForestGovernance(exactFallbackTriggered)
    },
    {
      nondet prunedRefutedSubtree = oneOf(Set(false, true))
      stepSpecTreeWaveLowering__mut(prunedRefutedSubtree)
    },
  }

  run positiveBeyondTransformerSpecTreeRiskGovernorLifecycleTest =
    init
      .then(stepSpecTreeWaveLowering(false))
      .then(stepSpecTreeWaveLowering(true))
      .then(stepConformalRiskSpecForestGovernance(false))
      .then(stepConformalRiskSpecForestGovernance(true))
      .expect(and {
    invAll,
    (completedSpecTreeWaves == 2),
    (topoOrderViolations == 0),
    (refutedBranchWavesEmitted == 0),
    (completedForestGovernances == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (crossTenantBranchLeaks == 0),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_interstage_hbm_spill_admitted_in_spec_tree_wave {
  import beyond_transformer_spec_tree_risk_governor_base.*

  action stepSpecTreeWaveLowering__mut(prunedRefutedSubtree: bool): bool = all {
    (completedSpecTreeWaves < 128),
    topoOrderViolations' = 0,
    refutedBranchWavesEmitted' = 0,
    interstageHbmSpillBytes' = 2048,
    sharedWaveDramBytes' = 86016,
    unsharedBranchDramBytes' = 581632,
    completedSpecTreeWaves' = (completedSpecTreeWaves + 1),
    tauCertMnats' = tauCertMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats, exactFallbackBranches' = exactFallbackBranches, crossTenantBranchLeaks' = crossTenantBranchLeaks, tb5ActiveUcQps' = tb5ActiveUcQps,
    completedForestGovernances' = completedForestGovernances,
  }

  action step = any {
    {
      nondet exactFallbackTriggered = oneOf(Set(false, true))
      stepConformalRiskSpecForestGovernance(exactFallbackTriggered)
    },
    {
      nondet prunedRefutedSubtree = oneOf(Set(false, true))
      stepSpecTreeWaveLowering__mut(prunedRefutedSubtree)
    },
  }

  run positiveBeyondTransformerSpecTreeRiskGovernorLifecycleTest =
    init
      .then(stepSpecTreeWaveLowering(false))
      .then(stepSpecTreeWaveLowering(true))
      .then(stepConformalRiskSpecForestGovernance(false))
      .then(stepConformalRiskSpecForestGovernance(true))
      .expect(and {
    invAll,
    (completedSpecTreeWaves == 2),
    (topoOrderViolations == 0),
    (refutedBranchWavesEmitted == 0),
    (completedForestGovernances == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (crossTenantBranchLeaks == 0),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_conformal_risk_budget_overdraft_admitted {
  import beyond_transformer_spec_tree_risk_governor_base.*

  action stepConformalRiskSpecForestGovernance__mut(exactFallbackTriggered: bool): bool = all {
    (completedForestGovernances < 128),
    tauCertMnats' = 105,
    admittedRiskMnats' = 125,
    remainingRiskMnats' = 10,
    exactFallbackBranches' = 1,
    crossTenantBranchLeaks' = 0,
    tb5ActiveUcQps' = 10,
    completedForestGovernances' = (completedForestGovernances + 1),
    topoOrderViolations' = topoOrderViolations, refutedBranchWavesEmitted' = refutedBranchWavesEmitted, interstageHbmSpillBytes' = interstageHbmSpillBytes, sharedWaveDramBytes' = sharedWaveDramBytes, unsharedBranchDramBytes' = unsharedBranchDramBytes, completedSpecTreeWaves' = completedSpecTreeWaves,
  }

  action step = any {
    {
      nondet exactFallbackTriggered = oneOf(Set(false, true))
      stepConformalRiskSpecForestGovernance__mut(exactFallbackTriggered)
    },
    {
      nondet prunedRefutedSubtree = oneOf(Set(false, true))
      stepSpecTreeWaveLowering(prunedRefutedSubtree)
    },
  }

  run positiveBeyondTransformerSpecTreeRiskGovernorLifecycleTest =
    init
      .then(stepSpecTreeWaveLowering(false))
      .then(stepSpecTreeWaveLowering(true))
      .then(stepConformalRiskSpecForestGovernance(false))
      .then(stepConformalRiskSpecForestGovernance(true))
      .expect(and {
    invAll,
    (completedSpecTreeWaves == 2),
    (topoOrderViolations == 0),
    (refutedBranchWavesEmitted == 0),
    (completedForestGovernances == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (crossTenantBranchLeaks == 0),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_cross_tenant_spec_forest_branch_leak_admitted {
  import beyond_transformer_spec_tree_risk_governor_base.*

  action stepConformalRiskSpecForestGovernance__mut(exactFallbackTriggered: bool): bool = all {
    (completedForestGovernances < 128),
    tauCertMnats' = 105,
    admittedRiskMnats' = 95,
    remainingRiskMnats' = 10,
    exactFallbackBranches' = 1,
    crossTenantBranchLeaks' = 1,
    tb5ActiveUcQps' = 10,
    completedForestGovernances' = (completedForestGovernances + 1),
    topoOrderViolations' = topoOrderViolations, refutedBranchWavesEmitted' = refutedBranchWavesEmitted, interstageHbmSpillBytes' = interstageHbmSpillBytes, sharedWaveDramBytes' = sharedWaveDramBytes, unsharedBranchDramBytes' = unsharedBranchDramBytes, completedSpecTreeWaves' = completedSpecTreeWaves,
  }

  action step = any {
    {
      nondet exactFallbackTriggered = oneOf(Set(false, true))
      stepConformalRiskSpecForestGovernance__mut(exactFallbackTriggered)
    },
    {
      nondet prunedRefutedSubtree = oneOf(Set(false, true))
      stepSpecTreeWaveLowering(prunedRefutedSubtree)
    },
  }

  run positiveBeyondTransformerSpecTreeRiskGovernorLifecycleTest =
    init
      .then(stepSpecTreeWaveLowering(false))
      .then(stepSpecTreeWaveLowering(true))
      .then(stepConformalRiskSpecForestGovernance(false))
      .then(stepConformalRiskSpecForestGovernance(true))
      .expect(and {
    invAll,
    (completedSpecTreeWaves == 2),
    (topoOrderViolations == 0),
    (refutedBranchWavesEmitted == 0),
    (completedForestGovernances == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (crossTenantBranchLeaks == 0),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_tb5_qp_cap_exceeded_in_spec_forest_governor {
  import beyond_transformer_spec_tree_risk_governor_base.*

  action stepConformalRiskSpecForestGovernance__mut(exactFallbackTriggered: bool): bool = all {
    (completedForestGovernances < 128),
    tauCertMnats' = 105,
    admittedRiskMnats' = 95,
    remainingRiskMnats' = 10,
    exactFallbackBranches' = 1,
    crossTenantBranchLeaks' = 0,
    tb5ActiveUcQps' = 14,
    completedForestGovernances' = (completedForestGovernances + 1),
    topoOrderViolations' = topoOrderViolations, refutedBranchWavesEmitted' = refutedBranchWavesEmitted, interstageHbmSpillBytes' = interstageHbmSpillBytes, sharedWaveDramBytes' = sharedWaveDramBytes, unsharedBranchDramBytes' = unsharedBranchDramBytes, completedSpecTreeWaves' = completedSpecTreeWaves,
  }

  action step = any {
    {
      nondet exactFallbackTriggered = oneOf(Set(false, true))
      stepConformalRiskSpecForestGovernance__mut(exactFallbackTriggered)
    },
    {
      nondet prunedRefutedSubtree = oneOf(Set(false, true))
      stepSpecTreeWaveLowering(prunedRefutedSubtree)
    },
  }

  run positiveBeyondTransformerSpecTreeRiskGovernorLifecycleTest =
    init
      .then(stepSpecTreeWaveLowering(false))
      .then(stepSpecTreeWaveLowering(true))
      .then(stepConformalRiskSpecForestGovernance(false))
      .then(stepConformalRiskSpecForestGovernance(true))
      .expect(and {
    invAll,
    (completedSpecTreeWaves == 2),
    (topoOrderViolations == 0),
    (refutedBranchWavesEmitted == 0),
    (completedForestGovernances == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (crossTenantBranchLeaks == 0),
    (tb5ActiveUcQps <= 10)
  })
}
