// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerSpacetimeMeshSpec.lean`.
// POO-unified Conformal Spacetime, Tri-Arch Byzantine Cartridge Graduation &
// Multi-Core N:M Actor Epistemic Wave Mesh Specification + 6 kernel-checked delta mutants.

module beyond_transformer_spacetime_mesh_base {
  var staleL0HitsAfterDred: int
  var linearDmaDoubleFrees: int
  var preemptCopiedTensorBytes: int
  var canonicalPhysicalSlabs: int
  var nonprefixLogicalClauseRefs: int
  var completedActorMeshWaves: int
  var gdnRoCoordDriftFaults: int
  var crossArchIsoLeakFaults: int
  var conformalRiskOverrunFaults: int
  var baseCoreMoeEvictions: int
  var admittedRiskMnats: int
  var remainingRiskMnats: int
  var tauCertMnats: int
  var completedSpacetimeWaves: int

  action init = all {
    staleL0HitsAfterDred' = 0,
    linearDmaDoubleFrees' = 0,
    preemptCopiedTensorBytes' = 0,
    canonicalPhysicalSlabs' = 4,
    nonprefixLogicalClauseRefs' = 60,
    completedActorMeshWaves' = 0,
    gdnRoCoordDriftFaults' = 0,
    crossArchIsoLeakFaults' = 0,
    conformalRiskOverrunFaults' = 0,
    baseCoreMoeEvictions' = 0,
    admittedRiskMnats' = 0,
    remainingRiskMnats' = 100,
    tauCertMnats' = 100,
    completedSpacetimeWaves' = 0,
  }

  action stepActorNmEpistemicWaveMesh(concurrentDredRetraction: bool): bool = all {
    (completedActorMeshWaves < 128),
    staleL0HitsAfterDred' = 0,
    linearDmaDoubleFrees' = 0,
    preemptCopiedTensorBytes' = 0,
    canonicalPhysicalSlabs' = (if (concurrentDredRetraction) 4 else 4),
    nonprefixLogicalClauseRefs' = (if (concurrentDredRetraction) 80 else 60),
    completedActorMeshWaves' = (completedActorMeshWaves + 1),
    gdnRoCoordDriftFaults' = gdnRoCoordDriftFaults, crossArchIsoLeakFaults' = crossArchIsoLeakFaults, conformalRiskOverrunFaults' = conformalRiskOverrunFaults, baseCoreMoeEvictions' = baseCoreMoeEvictions, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats,
    tauCertMnats' = tauCertMnats, completedSpacetimeWaves' = completedSpacetimeWaves,
  }

  action stepConformalSpacetimeAndCartridgeWave(grammarOrBudgetExhausted: bool): bool = all {
    (completedSpacetimeWaves < 128),
    gdnRoCoordDriftFaults' = 0,
    crossArchIsoLeakFaults' = 0,
    conformalRiskOverrunFaults' = 0,
    baseCoreMoeEvictions' = 0,
    admittedRiskMnats' = (if (grammarOrBudgetExhausted) admittedRiskMnats else 70),
    remainingRiskMnats' = (if (grammarOrBudgetExhausted) remainingRiskMnats else 30),
    tauCertMnats' = 100,
    completedSpacetimeWaves' = (completedSpacetimeWaves + 1),
    staleL0HitsAfterDred' = staleL0HitsAfterDred, linearDmaDoubleFrees' = linearDmaDoubleFrees, preemptCopiedTensorBytes' = preemptCopiedTensorBytes, canonicalPhysicalSlabs' = canonicalPhysicalSlabs, nonprefixLogicalClauseRefs' = nonprefixLogicalClauseRefs, completedActorMeshWaves' = completedActorMeshWaves,
  }

  action baseStep = any {
    {
      nondet concurrentDredRetraction = oneOf(Set(false, true))
      stepActorNmEpistemicWaveMesh(concurrentDredRetraction)
    },
    {
      nondet grammarOrBudgetExhausted = oneOf(Set(false, true))
      stepConformalSpacetimeAndCartridgeWave(grammarOrBudgetExhausted)
    },
  }

  val invActorNmEpistemicWaveMeshSafety = and {
    (staleL0HitsAfterDred == 0),
    (linearDmaDoubleFrees == 0),
    (preemptCopiedTensorBytes == 0),
    (canonicalPhysicalSlabs < nonprefixLogicalClauseRefs),
    (completedActorMeshWaves >= 0)
  }
  val invConformalSpacetimeAndCartridgeSafety = and {
    (gdnRoCoordDriftFaults == 0),
    (crossArchIsoLeakFaults == 0),
    (conformalRiskOverrunFaults == 0),
    (baseCoreMoeEvictions == 0),
    (admittedRiskMnats >= 0),
    (remainingRiskMnats >= 0),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats)
  }

  val invAll = all {
    invActorNmEpistemicWaveMeshSafety,
    invConformalSpacetimeAndCartridgeSafety,
  }
}

module beyond_transformer_spacetime_mesh_positive {
  import beyond_transformer_spacetime_mesh_base.*
  export beyond_transformer_spacetime_mesh_base.*

  action step = baseStep

  run positiveBeyondTransformerSpacetimeMeshLifecycleTest =
    init
      .then(stepConformalSpacetimeAndCartridgeWave(false))
      .then(stepConformalSpacetimeAndCartridgeWave(true))
      .then(stepActorNmEpistemicWaveMesh(false))
      .then(stepActorNmEpistemicWaveMesh(true))
      .expect(and {
    invAll,
    (completedSpacetimeWaves == 2),
    (admittedRiskMnats == 70),
    (remainingRiskMnats == 30),
    (gdnRoCoordDriftFaults == 0),
    (crossArchIsoLeakFaults == 0),
    (baseCoreMoeEvictions == 0),
    (staleL0HitsAfterDred == 0),
    (linearDmaDoubleFrees == 0),
    (preemptCopiedTensorBytes == 0),
    (canonicalPhysicalSlabs == 4),
    (nonprefixLogicalClauseRefs == 80),
    (completedActorMeshWaves == 2)
  })
}

module neg_unfrozen_gdn_ro_latent_coordinate_drift {
  import beyond_transformer_spacetime_mesh_base.*

  action stepConformalSpacetimeAndCartridgeWave__mut(grammarOrBudgetExhausted: bool): bool = all {
    (completedSpacetimeWaves < 128),
    gdnRoCoordDriftFaults' = 1,
    crossArchIsoLeakFaults' = 0,
    conformalRiskOverrunFaults' = 0,
    baseCoreMoeEvictions' = 0,
    admittedRiskMnats' = (if (grammarOrBudgetExhausted) admittedRiskMnats else 70),
    remainingRiskMnats' = (if (grammarOrBudgetExhausted) remainingRiskMnats else 30),
    tauCertMnats' = 100,
    completedSpacetimeWaves' = (completedSpacetimeWaves + 1),
    staleL0HitsAfterDred' = staleL0HitsAfterDred, linearDmaDoubleFrees' = linearDmaDoubleFrees, preemptCopiedTensorBytes' = preemptCopiedTensorBytes, canonicalPhysicalSlabs' = canonicalPhysicalSlabs, nonprefixLogicalClauseRefs' = nonprefixLogicalClauseRefs, completedActorMeshWaves' = completedActorMeshWaves,
  }

  action step = any {
    {
      nondet concurrentDredRetraction = oneOf(Set(false, true))
      stepActorNmEpistemicWaveMesh(concurrentDredRetraction)
    },
    {
      nondet grammarOrBudgetExhausted = oneOf(Set(false, true))
      stepConformalSpacetimeAndCartridgeWave__mut(grammarOrBudgetExhausted)
    },
  }

  run positiveBeyondTransformerSpacetimeMeshLifecycleTest =
    init
      .then(stepConformalSpacetimeAndCartridgeWave(false))
      .then(stepConformalSpacetimeAndCartridgeWave(true))
      .then(stepActorNmEpistemicWaveMesh(false))
      .then(stepActorNmEpistemicWaveMesh(true))
      .expect(and {
    invAll,
    (completedSpacetimeWaves == 2),
    (admittedRiskMnats == 70),
    (remainingRiskMnats == 30),
    (gdnRoCoordDriftFaults == 0),
    (crossArchIsoLeakFaults == 0),
    (baseCoreMoeEvictions == 0),
    (staleL0HitsAfterDred == 0),
    (linearDmaDoubleFrees == 0),
    (preemptCopiedTensorBytes == 0),
    (canonicalPhysicalSlabs == 4),
    (nonprefixLogicalClauseRefs == 80),
    (completedActorMeshWaves == 2)
  })
}

module neg_cross_arch_raw_kv_iso_firewall_bypass {
  import beyond_transformer_spacetime_mesh_base.*

  action stepConformalSpacetimeAndCartridgeWave__mut(grammarOrBudgetExhausted: bool): bool = all {
    (completedSpacetimeWaves < 128),
    gdnRoCoordDriftFaults' = 0,
    crossArchIsoLeakFaults' = 1,
    conformalRiskOverrunFaults' = 0,
    baseCoreMoeEvictions' = 0,
    admittedRiskMnats' = (if (grammarOrBudgetExhausted) admittedRiskMnats else 70),
    remainingRiskMnats' = (if (grammarOrBudgetExhausted) remainingRiskMnats else 30),
    tauCertMnats' = 100,
    completedSpacetimeWaves' = (completedSpacetimeWaves + 1),
    staleL0HitsAfterDred' = staleL0HitsAfterDred, linearDmaDoubleFrees' = linearDmaDoubleFrees, preemptCopiedTensorBytes' = preemptCopiedTensorBytes, canonicalPhysicalSlabs' = canonicalPhysicalSlabs, nonprefixLogicalClauseRefs' = nonprefixLogicalClauseRefs, completedActorMeshWaves' = completedActorMeshWaves,
  }

  action step = any {
    {
      nondet concurrentDredRetraction = oneOf(Set(false, true))
      stepActorNmEpistemicWaveMesh(concurrentDredRetraction)
    },
    {
      nondet grammarOrBudgetExhausted = oneOf(Set(false, true))
      stepConformalSpacetimeAndCartridgeWave__mut(grammarOrBudgetExhausted)
    },
  }

  run positiveBeyondTransformerSpacetimeMeshLifecycleTest =
    init
      .then(stepConformalSpacetimeAndCartridgeWave(false))
      .then(stepConformalSpacetimeAndCartridgeWave(true))
      .then(stepActorNmEpistemicWaveMesh(false))
      .then(stepActorNmEpistemicWaveMesh(true))
      .expect(and {
    invAll,
    (completedSpacetimeWaves == 2),
    (admittedRiskMnats == 70),
    (remainingRiskMnats == 30),
    (gdnRoCoordDriftFaults == 0),
    (crossArchIsoLeakFaults == 0),
    (baseCoreMoeEvictions == 0),
    (staleL0HitsAfterDred == 0),
    (linearDmaDoubleFrees == 0),
    (preemptCopiedTensorBytes == 0),
    (canonicalPhysicalSlabs == 4),
    (nonprefixLogicalClauseRefs == 80),
    (completedActorMeshWaves == 2)
  })
}

module neg_unbudgeted_conformal_risk_overrun {
  import beyond_transformer_spacetime_mesh_base.*

  action stepConformalSpacetimeAndCartridgeWave__mut(grammarOrBudgetExhausted: bool): bool = all {
    (completedSpacetimeWaves < 128),
    gdnRoCoordDriftFaults' = 0,
    crossArchIsoLeakFaults' = 0,
    conformalRiskOverrunFaults' = 0,
    baseCoreMoeEvictions' = 0,
    admittedRiskMnats' = 115,
    remainingRiskMnats' = (if (grammarOrBudgetExhausted) remainingRiskMnats else 30),
    tauCertMnats' = 100,
    completedSpacetimeWaves' = (completedSpacetimeWaves + 1),
    staleL0HitsAfterDred' = staleL0HitsAfterDred, linearDmaDoubleFrees' = linearDmaDoubleFrees, preemptCopiedTensorBytes' = preemptCopiedTensorBytes, canonicalPhysicalSlabs' = canonicalPhysicalSlabs, nonprefixLogicalClauseRefs' = nonprefixLogicalClauseRefs, completedActorMeshWaves' = completedActorMeshWaves,
  }

  action step = any {
    {
      nondet concurrentDredRetraction = oneOf(Set(false, true))
      stepActorNmEpistemicWaveMesh(concurrentDredRetraction)
    },
    {
      nondet grammarOrBudgetExhausted = oneOf(Set(false, true))
      stepConformalSpacetimeAndCartridgeWave__mut(grammarOrBudgetExhausted)
    },
  }

  run positiveBeyondTransformerSpacetimeMeshLifecycleTest =
    init
      .then(stepConformalSpacetimeAndCartridgeWave(false))
      .then(stepConformalSpacetimeAndCartridgeWave(true))
      .then(stepActorNmEpistemicWaveMesh(false))
      .then(stepActorNmEpistemicWaveMesh(true))
      .expect(and {
    invAll,
    (completedSpacetimeWaves == 2),
    (admittedRiskMnats == 70),
    (remainingRiskMnats == 30),
    (gdnRoCoordDriftFaults == 0),
    (crossArchIsoLeakFaults == 0),
    (baseCoreMoeEvictions == 0),
    (staleL0HitsAfterDred == 0),
    (linearDmaDoubleFrees == 0),
    (preemptCopiedTensorBytes == 0),
    (canonicalPhysicalSlabs == 4),
    (nonprefixLogicalClauseRefs == 80),
    (completedActorMeshWaves == 2)
  })
}

module neg_base_core_moe_pressure_eviction {
  import beyond_transformer_spacetime_mesh_base.*

  action stepConformalSpacetimeAndCartridgeWave__mut(grammarOrBudgetExhausted: bool): bool = all {
    (completedSpacetimeWaves < 128),
    gdnRoCoordDriftFaults' = 0,
    crossArchIsoLeakFaults' = 0,
    conformalRiskOverrunFaults' = 0,
    baseCoreMoeEvictions' = 1,
    admittedRiskMnats' = (if (grammarOrBudgetExhausted) admittedRiskMnats else 70),
    remainingRiskMnats' = (if (grammarOrBudgetExhausted) remainingRiskMnats else 30),
    tauCertMnats' = 100,
    completedSpacetimeWaves' = (completedSpacetimeWaves + 1),
    staleL0HitsAfterDred' = staleL0HitsAfterDred, linearDmaDoubleFrees' = linearDmaDoubleFrees, preemptCopiedTensorBytes' = preemptCopiedTensorBytes, canonicalPhysicalSlabs' = canonicalPhysicalSlabs, nonprefixLogicalClauseRefs' = nonprefixLogicalClauseRefs, completedActorMeshWaves' = completedActorMeshWaves,
  }

  action step = any {
    {
      nondet concurrentDredRetraction = oneOf(Set(false, true))
      stepActorNmEpistemicWaveMesh(concurrentDredRetraction)
    },
    {
      nondet grammarOrBudgetExhausted = oneOf(Set(false, true))
      stepConformalSpacetimeAndCartridgeWave__mut(grammarOrBudgetExhausted)
    },
  }

  run positiveBeyondTransformerSpacetimeMeshLifecycleTest =
    init
      .then(stepConformalSpacetimeAndCartridgeWave(false))
      .then(stepConformalSpacetimeAndCartridgeWave(true))
      .then(stepActorNmEpistemicWaveMesh(false))
      .then(stepActorNmEpistemicWaveMesh(true))
      .expect(and {
    invAll,
    (completedSpacetimeWaves == 2),
    (admittedRiskMnats == 70),
    (remainingRiskMnats == 30),
    (gdnRoCoordDriftFaults == 0),
    (crossArchIsoLeakFaults == 0),
    (baseCoreMoeEvictions == 0),
    (staleL0HitsAfterDred == 0),
    (linearDmaDoubleFrees == 0),
    (preemptCopiedTensorBytes == 0),
    (canonicalPhysicalSlabs == 4),
    (nonprefixLogicalClauseRefs == 80),
    (completedActorMeshWaves == 2)
  })
}

module neg_unfenced_actor_mesh_stale_l0_hit {
  import beyond_transformer_spacetime_mesh_base.*

  action stepActorNmEpistemicWaveMesh__mut(concurrentDredRetraction: bool): bool = all {
    (completedActorMeshWaves < 128),
    staleL0HitsAfterDred' = 1,
    linearDmaDoubleFrees' = 0,
    preemptCopiedTensorBytes' = 0,
    canonicalPhysicalSlabs' = (if (concurrentDredRetraction) 4 else 4),
    nonprefixLogicalClauseRefs' = (if (concurrentDredRetraction) 80 else 60),
    completedActorMeshWaves' = (completedActorMeshWaves + 1),
    gdnRoCoordDriftFaults' = gdnRoCoordDriftFaults, crossArchIsoLeakFaults' = crossArchIsoLeakFaults, conformalRiskOverrunFaults' = conformalRiskOverrunFaults, baseCoreMoeEvictions' = baseCoreMoeEvictions, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats,
    tauCertMnats' = tauCertMnats, completedSpacetimeWaves' = completedSpacetimeWaves,
  }

  action step = any {
    {
      nondet concurrentDredRetraction = oneOf(Set(false, true))
      stepActorNmEpistemicWaveMesh__mut(concurrentDredRetraction)
    },
    {
      nondet grammarOrBudgetExhausted = oneOf(Set(false, true))
      stepConformalSpacetimeAndCartridgeWave(grammarOrBudgetExhausted)
    },
  }

  run positiveBeyondTransformerSpacetimeMeshLifecycleTest =
    init
      .then(stepConformalSpacetimeAndCartridgeWave(false))
      .then(stepConformalSpacetimeAndCartridgeWave(true))
      .then(stepActorNmEpistemicWaveMesh(false))
      .then(stepActorNmEpistemicWaveMesh(true))
      .expect(and {
    invAll,
    (completedSpacetimeWaves == 2),
    (admittedRiskMnats == 70),
    (remainingRiskMnats == 30),
    (gdnRoCoordDriftFaults == 0),
    (crossArchIsoLeakFaults == 0),
    (baseCoreMoeEvictions == 0),
    (staleL0HitsAfterDred == 0),
    (linearDmaDoubleFrees == 0),
    (preemptCopiedTensorBytes == 0),
    (canonicalPhysicalSlabs == 4),
    (nonprefixLogicalClauseRefs == 80),
    (completedActorMeshWaves == 2)
  })
}

module neg_concurrent_single_flight_dma_double_free {
  import beyond_transformer_spacetime_mesh_base.*

  action stepActorNmEpistemicWaveMesh__mut(concurrentDredRetraction: bool): bool = all {
    (completedActorMeshWaves < 128),
    staleL0HitsAfterDred' = 0,
    linearDmaDoubleFrees' = 1,
    preemptCopiedTensorBytes' = 0,
    canonicalPhysicalSlabs' = (if (concurrentDredRetraction) 4 else 4),
    nonprefixLogicalClauseRefs' = (if (concurrentDredRetraction) 80 else 60),
    completedActorMeshWaves' = (completedActorMeshWaves + 1),
    gdnRoCoordDriftFaults' = gdnRoCoordDriftFaults, crossArchIsoLeakFaults' = crossArchIsoLeakFaults, conformalRiskOverrunFaults' = conformalRiskOverrunFaults, baseCoreMoeEvictions' = baseCoreMoeEvictions, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats,
    tauCertMnats' = tauCertMnats, completedSpacetimeWaves' = completedSpacetimeWaves,
  }

  action step = any {
    {
      nondet concurrentDredRetraction = oneOf(Set(false, true))
      stepActorNmEpistemicWaveMesh__mut(concurrentDredRetraction)
    },
    {
      nondet grammarOrBudgetExhausted = oneOf(Set(false, true))
      stepConformalSpacetimeAndCartridgeWave(grammarOrBudgetExhausted)
    },
  }

  run positiveBeyondTransformerSpacetimeMeshLifecycleTest =
    init
      .then(stepConformalSpacetimeAndCartridgeWave(false))
      .then(stepConformalSpacetimeAndCartridgeWave(true))
      .then(stepActorNmEpistemicWaveMesh(false))
      .then(stepActorNmEpistemicWaveMesh(true))
      .expect(and {
    invAll,
    (completedSpacetimeWaves == 2),
    (admittedRiskMnats == 70),
    (remainingRiskMnats == 30),
    (gdnRoCoordDriftFaults == 0),
    (crossArchIsoLeakFaults == 0),
    (baseCoreMoeEvictions == 0),
    (staleL0HitsAfterDred == 0),
    (linearDmaDoubleFrees == 0),
    (preemptCopiedTensorBytes == 0),
    (canonicalPhysicalSlabs == 4),
    (nonprefixLogicalClauseRefs == 80),
    (completedActorMeshWaves == 2)
  })
}
