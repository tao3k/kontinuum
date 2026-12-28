// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerRouterKernelWeaveServerSpec.lean`.
// POO-unified Router.kernel-superwave 256B Co-Scheduler, Sub-Turn WEAVE Handoff &
// WEAVE x Server Zero-Trust Self-Sharpening Epistemic Gateway + 6 delta mutants.

module beyond_transformer_router_kernel_weave_server_base {
  var gatewayRoutedToQuarantined: int
  var gatewayCrossTenantLeaks: int
  var gatewayStaleL0Hits: int
  var gatewayCalibratedTreeSurvivedNodes: int
  var gatewayUncalibratedTreeSurvivedNodes: int
  var completedGatewayClosedLoopTurns: int
  var superwaveInterstageHbmSpillBytes: int
  var unsealedSuperwaveTapeRecords: int
  var subturnWeaveHandoffBytes: int
  var subturnLocalColdReloadBytes: int
  var completedKernelSuperwaves: int

  action init = all {
    gatewayRoutedToQuarantined' = 0,
    gatewayCrossTenantLeaks' = 0,
    gatewayStaleL0Hits' = 0,
    gatewayCalibratedTreeSurvivedNodes' = 2,
    gatewayUncalibratedTreeSurvivedNodes' = 3,
    completedGatewayClosedLoopTurns' = 0,
    superwaveInterstageHbmSpillBytes' = 0,
    unsealedSuperwaveTapeRecords' = 0,
    subturnWeaveHandoffBytes' = 16384,
    subturnLocalColdReloadBytes' = 262144,
    completedKernelSuperwaves' = 0,
  }

  action stepWeaveServerClosedLoopGatewayTurn(byzantineSlashOrDredProbe: bool): bool = all {
    (completedGatewayClosedLoopTurns < 128),
    gatewayRoutedToQuarantined' = 0,
    gatewayCrossTenantLeaks' = 0,
    gatewayStaleL0Hits' = 0,
    gatewayCalibratedTreeSurvivedNodes' = (if (byzantineSlashOrDredProbe) 1 else 2),
    gatewayUncalibratedTreeSurvivedNodes' = 3,
    completedGatewayClosedLoopTurns' = (completedGatewayClosedLoopTurns + 1),
    superwaveInterstageHbmSpillBytes' = superwaveInterstageHbmSpillBytes, unsealedSuperwaveTapeRecords' = unsealedSuperwaveTapeRecords, subturnWeaveHandoffBytes' = subturnWeaveHandoffBytes, subturnLocalColdReloadBytes' = subturnLocalColdReloadBytes, completedKernelSuperwaves' = completedKernelSuperwaves,
  }

  action stepRouterKernelSuperwaveAndSubturnHandoff(widePingPongOrCjkDriftProbe: bool): bool = all {
    (completedKernelSuperwaves < 128),
    superwaveInterstageHbmSpillBytes' = 0,
    unsealedSuperwaveTapeRecords' = 0,
    subturnWeaveHandoffBytes' = (if (widePingPongOrCjkDriftProbe) 2048 else 16384),
    subturnLocalColdReloadBytes' = 262144,
    completedKernelSuperwaves' = (completedKernelSuperwaves + 1),
    gatewayRoutedToQuarantined' = gatewayRoutedToQuarantined, gatewayCrossTenantLeaks' = gatewayCrossTenantLeaks, gatewayStaleL0Hits' = gatewayStaleL0Hits, gatewayCalibratedTreeSurvivedNodes' = gatewayCalibratedTreeSurvivedNodes, gatewayUncalibratedTreeSurvivedNodes' = gatewayUncalibratedTreeSurvivedNodes, completedGatewayClosedLoopTurns' = completedGatewayClosedLoopTurns,
  }

  action baseStep = any {
    {
      nondet byzantineSlashOrDredProbe = oneOf(Set(false, true))
      stepWeaveServerClosedLoopGatewayTurn(byzantineSlashOrDredProbe)
    },
    {
      nondet widePingPongOrCjkDriftProbe = oneOf(Set(false, true))
      stepRouterKernelSuperwaveAndSubturnHandoff(widePingPongOrCjkDriftProbe)
    },
  }

  val invWeaveServerClosedLoopGatewaySafety = and {
    (gatewayRoutedToQuarantined == 0),
    (gatewayCrossTenantLeaks == 0),
    (gatewayStaleL0Hits == 0),
    (gatewayCalibratedTreeSurvivedNodes < gatewayUncalibratedTreeSurvivedNodes),
    (completedGatewayClosedLoopTurns >= 0)
  }
  val invRouterKernelSuperwaveSafety = and {
    (superwaveInterstageHbmSpillBytes == 0),
    (unsealedSuperwaveTapeRecords == 0),
    (subturnWeaveHandoffBytes < subturnLocalColdReloadBytes),
    (completedKernelSuperwaves >= 0)
  }

  val invAll = all {
    invWeaveServerClosedLoopGatewaySafety,
    invRouterKernelSuperwaveSafety,
  }
}

module beyond_transformer_router_kernel_weave_server_positive {
  import beyond_transformer_router_kernel_weave_server_base.*
  export beyond_transformer_router_kernel_weave_server_base.*

  action step = baseStep

  run positiveBeyondTransformerRouterKernelWeaveServerLifecycleTest =
    init
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(false))
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(true))
      .then(stepWeaveServerClosedLoopGatewayTurn(false))
      .then(stepWeaveServerClosedLoopGatewayTurn(true))
      .expect(and {
    invAll,
    (completedKernelSuperwaves == 2),
    (superwaveInterstageHbmSpillBytes == 0),
    (unsealedSuperwaveTapeRecords == 0),
    (completedGatewayClosedLoopTurns == 2),
    (gatewayRoutedToQuarantined == 0),
    (gatewayCrossTenantLeaks == 0),
    (gatewayStaleL0Hits == 0)
  })
}

module neg_unfused_interstage_hbm_spill {
  import beyond_transformer_router_kernel_weave_server_base.*

  action stepRouterKernelSuperwaveAndSubturnHandoff__mut(widePingPongOrCjkDriftProbe: bool): bool = all {
    (completedKernelSuperwaves < 128),
    superwaveInterstageHbmSpillBytes' = 65536,
    unsealedSuperwaveTapeRecords' = 0,
    subturnWeaveHandoffBytes' = (if (widePingPongOrCjkDriftProbe) 2048 else 16384),
    subturnLocalColdReloadBytes' = 262144,
    completedKernelSuperwaves' = (completedKernelSuperwaves + 1),
    gatewayRoutedToQuarantined' = gatewayRoutedToQuarantined, gatewayCrossTenantLeaks' = gatewayCrossTenantLeaks, gatewayStaleL0Hits' = gatewayStaleL0Hits, gatewayCalibratedTreeSurvivedNodes' = gatewayCalibratedTreeSurvivedNodes, gatewayUncalibratedTreeSurvivedNodes' = gatewayUncalibratedTreeSurvivedNodes, completedGatewayClosedLoopTurns' = completedGatewayClosedLoopTurns,
  }

  action step = any {
    {
      nondet byzantineSlashOrDredProbe = oneOf(Set(false, true))
      stepWeaveServerClosedLoopGatewayTurn(byzantineSlashOrDredProbe)
    },
    {
      nondet widePingPongOrCjkDriftProbe = oneOf(Set(false, true))
      stepRouterKernelSuperwaveAndSubturnHandoff__mut(widePingPongOrCjkDriftProbe)
    },
  }

  run positiveBeyondTransformerRouterKernelWeaveServerLifecycleTest =
    init
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(false))
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(true))
      .then(stepWeaveServerClosedLoopGatewayTurn(false))
      .then(stepWeaveServerClosedLoopGatewayTurn(true))
      .expect(and {
    invAll,
    (completedKernelSuperwaves == 2),
    (superwaveInterstageHbmSpillBytes == 0),
    (unsealedSuperwaveTapeRecords == 0),
    (completedGatewayClosedLoopTurns == 2),
    (gatewayRoutedToQuarantined == 0),
    (gatewayCrossTenantLeaks == 0),
    (gatewayStaleL0Hits == 0)
  })
}

module neg_corrupted_seal_emits_tape_record {
  import beyond_transformer_router_kernel_weave_server_base.*

  action stepRouterKernelSuperwaveAndSubturnHandoff__mut(widePingPongOrCjkDriftProbe: bool): bool = all {
    (completedKernelSuperwaves < 128),
    superwaveInterstageHbmSpillBytes' = 0,
    unsealedSuperwaveTapeRecords' = 1,
    subturnWeaveHandoffBytes' = (if (widePingPongOrCjkDriftProbe) 2048 else 16384),
    subturnLocalColdReloadBytes' = 262144,
    completedKernelSuperwaves' = (completedKernelSuperwaves + 1),
    gatewayRoutedToQuarantined' = gatewayRoutedToQuarantined, gatewayCrossTenantLeaks' = gatewayCrossTenantLeaks, gatewayStaleL0Hits' = gatewayStaleL0Hits, gatewayCalibratedTreeSurvivedNodes' = gatewayCalibratedTreeSurvivedNodes, gatewayUncalibratedTreeSurvivedNodes' = gatewayUncalibratedTreeSurvivedNodes, completedGatewayClosedLoopTurns' = completedGatewayClosedLoopTurns,
  }

  action step = any {
    {
      nondet byzantineSlashOrDredProbe = oneOf(Set(false, true))
      stepWeaveServerClosedLoopGatewayTurn(byzantineSlashOrDredProbe)
    },
    {
      nondet widePingPongOrCjkDriftProbe = oneOf(Set(false, true))
      stepRouterKernelSuperwaveAndSubturnHandoff__mut(widePingPongOrCjkDriftProbe)
    },
  }

  run positiveBeyondTransformerRouterKernelWeaveServerLifecycleTest =
    init
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(false))
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(true))
      .then(stepWeaveServerClosedLoopGatewayTurn(false))
      .then(stepWeaveServerClosedLoopGatewayTurn(true))
      .expect(and {
    invAll,
    (completedKernelSuperwaves == 2),
    (superwaveInterstageHbmSpillBytes == 0),
    (unsealedSuperwaveTapeRecords == 0),
    (completedGatewayClosedLoopTurns == 2),
    (gatewayRoutedToQuarantined == 0),
    (gatewayCrossTenantLeaks == 0),
    (gatewayStaleL0Hits == 0)
  })
}

module neg_static_router_subturn_cold_thrash {
  import beyond_transformer_router_kernel_weave_server_base.*

  action stepRouterKernelSuperwaveAndSubturnHandoff__mut(widePingPongOrCjkDriftProbe: bool): bool = all {
    (completedKernelSuperwaves < 128),
    superwaveInterstageHbmSpillBytes' = 0,
    unsealedSuperwaveTapeRecords' = 0,
    subturnWeaveHandoffBytes' = 524288,
    subturnLocalColdReloadBytes' = 262144,
    completedKernelSuperwaves' = (completedKernelSuperwaves + 1),
    gatewayRoutedToQuarantined' = gatewayRoutedToQuarantined, gatewayCrossTenantLeaks' = gatewayCrossTenantLeaks, gatewayStaleL0Hits' = gatewayStaleL0Hits, gatewayCalibratedTreeSurvivedNodes' = gatewayCalibratedTreeSurvivedNodes, gatewayUncalibratedTreeSurvivedNodes' = gatewayUncalibratedTreeSurvivedNodes, completedGatewayClosedLoopTurns' = completedGatewayClosedLoopTurns,
  }

  action step = any {
    {
      nondet byzantineSlashOrDredProbe = oneOf(Set(false, true))
      stepWeaveServerClosedLoopGatewayTurn(byzantineSlashOrDredProbe)
    },
    {
      nondet widePingPongOrCjkDriftProbe = oneOf(Set(false, true))
      stepRouterKernelSuperwaveAndSubturnHandoff__mut(widePingPongOrCjkDriftProbe)
    },
  }

  run positiveBeyondTransformerRouterKernelWeaveServerLifecycleTest =
    init
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(false))
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(true))
      .then(stepWeaveServerClosedLoopGatewayTurn(false))
      .then(stepWeaveServerClosedLoopGatewayTurn(true))
      .expect(and {
    invAll,
    (completedKernelSuperwaves == 2),
    (superwaveInterstageHbmSpillBytes == 0),
    (unsealedSuperwaveTapeRecords == 0),
    (completedGatewayClosedLoopTurns == 2),
    (gatewayRoutedToQuarantined == 0),
    (gatewayCrossTenantLeaks == 0),
    (gatewayStaleL0Hits == 0)
  })
}

module neg_gateway_routes_to_byzantine_quarantined_node {
  import beyond_transformer_router_kernel_weave_server_base.*

  action stepWeaveServerClosedLoopGatewayTurn__mut(byzantineSlashOrDredProbe: bool): bool = all {
    (completedGatewayClosedLoopTurns < 128),
    gatewayRoutedToQuarantined' = 1,
    gatewayCrossTenantLeaks' = 0,
    gatewayStaleL0Hits' = 0,
    gatewayCalibratedTreeSurvivedNodes' = (if (byzantineSlashOrDredProbe) 1 else 2),
    gatewayUncalibratedTreeSurvivedNodes' = 3,
    completedGatewayClosedLoopTurns' = (completedGatewayClosedLoopTurns + 1),
    superwaveInterstageHbmSpillBytes' = superwaveInterstageHbmSpillBytes, unsealedSuperwaveTapeRecords' = unsealedSuperwaveTapeRecords, subturnWeaveHandoffBytes' = subturnWeaveHandoffBytes, subturnLocalColdReloadBytes' = subturnLocalColdReloadBytes, completedKernelSuperwaves' = completedKernelSuperwaves,
  }

  action step = any {
    {
      nondet byzantineSlashOrDredProbe = oneOf(Set(false, true))
      stepWeaveServerClosedLoopGatewayTurn__mut(byzantineSlashOrDredProbe)
    },
    {
      nondet widePingPongOrCjkDriftProbe = oneOf(Set(false, true))
      stepRouterKernelSuperwaveAndSubturnHandoff(widePingPongOrCjkDriftProbe)
    },
  }

  run positiveBeyondTransformerRouterKernelWeaveServerLifecycleTest =
    init
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(false))
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(true))
      .then(stepWeaveServerClosedLoopGatewayTurn(false))
      .then(stepWeaveServerClosedLoopGatewayTurn(true))
      .expect(and {
    invAll,
    (completedKernelSuperwaves == 2),
    (superwaveInterstageHbmSpillBytes == 0),
    (unsealedSuperwaveTapeRecords == 0),
    (completedGatewayClosedLoopTurns == 2),
    (gatewayRoutedToQuarantined == 0),
    (gatewayCrossTenantLeaks == 0),
    (gatewayStaleL0Hits == 0)
  })
}

module neg_gateway_cross_tenant_ingress_leak {
  import beyond_transformer_router_kernel_weave_server_base.*

  action stepWeaveServerClosedLoopGatewayTurn__mut(byzantineSlashOrDredProbe: bool): bool = all {
    (completedGatewayClosedLoopTurns < 128),
    gatewayRoutedToQuarantined' = 0,
    gatewayCrossTenantLeaks' = 1,
    gatewayStaleL0Hits' = 0,
    gatewayCalibratedTreeSurvivedNodes' = (if (byzantineSlashOrDredProbe) 1 else 2),
    gatewayUncalibratedTreeSurvivedNodes' = 3,
    completedGatewayClosedLoopTurns' = (completedGatewayClosedLoopTurns + 1),
    superwaveInterstageHbmSpillBytes' = superwaveInterstageHbmSpillBytes, unsealedSuperwaveTapeRecords' = unsealedSuperwaveTapeRecords, subturnWeaveHandoffBytes' = subturnWeaveHandoffBytes, subturnLocalColdReloadBytes' = subturnLocalColdReloadBytes, completedKernelSuperwaves' = completedKernelSuperwaves,
  }

  action step = any {
    {
      nondet byzantineSlashOrDredProbe = oneOf(Set(false, true))
      stepWeaveServerClosedLoopGatewayTurn__mut(byzantineSlashOrDredProbe)
    },
    {
      nondet widePingPongOrCjkDriftProbe = oneOf(Set(false, true))
      stepRouterKernelSuperwaveAndSubturnHandoff(widePingPongOrCjkDriftProbe)
    },
  }

  run positiveBeyondTransformerRouterKernelWeaveServerLifecycleTest =
    init
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(false))
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(true))
      .then(stepWeaveServerClosedLoopGatewayTurn(false))
      .then(stepWeaveServerClosedLoopGatewayTurn(true))
      .expect(and {
    invAll,
    (completedKernelSuperwaves == 2),
    (superwaveInterstageHbmSpillBytes == 0),
    (unsealedSuperwaveTapeRecords == 0),
    (completedGatewayClosedLoopTurns == 2),
    (gatewayRoutedToQuarantined == 0),
    (gatewayCrossTenantLeaks == 0),
    (gatewayStaleL0Hits == 0)
  })
}

module neg_gateway_stale_l0_hit_after_dred {
  import beyond_transformer_router_kernel_weave_server_base.*

  action stepWeaveServerClosedLoopGatewayTurn__mut(byzantineSlashOrDredProbe: bool): bool = all {
    (completedGatewayClosedLoopTurns < 128),
    gatewayRoutedToQuarantined' = 0,
    gatewayCrossTenantLeaks' = 0,
    gatewayStaleL0Hits' = 1,
    gatewayCalibratedTreeSurvivedNodes' = (if (byzantineSlashOrDredProbe) 1 else 2),
    gatewayUncalibratedTreeSurvivedNodes' = 3,
    completedGatewayClosedLoopTurns' = (completedGatewayClosedLoopTurns + 1),
    superwaveInterstageHbmSpillBytes' = superwaveInterstageHbmSpillBytes, unsealedSuperwaveTapeRecords' = unsealedSuperwaveTapeRecords, subturnWeaveHandoffBytes' = subturnWeaveHandoffBytes, subturnLocalColdReloadBytes' = subturnLocalColdReloadBytes, completedKernelSuperwaves' = completedKernelSuperwaves,
  }

  action step = any {
    {
      nondet byzantineSlashOrDredProbe = oneOf(Set(false, true))
      stepWeaveServerClosedLoopGatewayTurn__mut(byzantineSlashOrDredProbe)
    },
    {
      nondet widePingPongOrCjkDriftProbe = oneOf(Set(false, true))
      stepRouterKernelSuperwaveAndSubturnHandoff(widePingPongOrCjkDriftProbe)
    },
  }

  run positiveBeyondTransformerRouterKernelWeaveServerLifecycleTest =
    init
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(false))
      .then(stepRouterKernelSuperwaveAndSubturnHandoff(true))
      .then(stepWeaveServerClosedLoopGatewayTurn(false))
      .then(stepWeaveServerClosedLoopGatewayTurn(true))
      .expect(and {
    invAll,
    (completedKernelSuperwaves == 2),
    (superwaveInterstageHbmSpillBytes == 0),
    (unsealedSuperwaveTapeRecords == 0),
    (completedGatewayClosedLoopTurns == 2),
    (gatewayRoutedToQuarantined == 0),
    (gatewayCrossTenantLeaks == 0),
    (gatewayStaleL0Hits == 0)
  })
}
