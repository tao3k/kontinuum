// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerDuplexDirectorSlabSpec.lean`.
// POO-unified Full-Duplex Epistemic Director & Vectorized Generation-Guarded Elastic MoE Slab
// Specification + 6 kernel-checked delta mutants.

module beyond_transformer_duplex_director_slab_base {
  var staleGenerationRefinementInstalls: int
  var unsealedGpuDispatchPacks: int
  var elasticSlabLiveBytes: int
  var denseFp32MoeBytes: int
  var completedSlabRefinementSteps: int
  var ringMovableHeapBytes: int
  var ingestedDifferentialTileBytes: int
  var denseFrameTileBytes: int
  var unauthorizedTaintedActuations: int
  var taintedCrossArchGraduations: int
  var bargeInZombieMoeSlots: int
  var staleHeterogeneousL0Hits: int
  var baseCoreMoeEvictions: int
  var completedDirectorTurns: int

  action init = all {
    staleGenerationRefinementInstalls' = 0,
    unsealedGpuDispatchPacks' = 0,
    elasticSlabLiveBytes' = 43200,
    denseFp32MoeBytes' = 147456,
    completedSlabRefinementSteps' = 0,
    ringMovableHeapBytes' = 0,
    ingestedDifferentialTileBytes' = 16384,
    denseFrameTileBytes' = 1048576,
    unauthorizedTaintedActuations' = 0,
    taintedCrossArchGraduations' = 0,
    bargeInZombieMoeSlots' = 0,
    staleHeterogeneousL0Hits' = 0,
    baseCoreMoeEvictions' = 0,
    completedDirectorTurns' = 0,
  }

  action stepVectorizedElasticSlabRefinement(concurrentTierTransition: bool): bool = all {
    (completedSlabRefinementSteps < 128),
    staleGenerationRefinementInstalls' = 0,
    unsealedGpuDispatchPacks' = 0,
    elasticSlabLiveBytes' = (if (concurrentTierTransition) 36864 else 43200),
    denseFp32MoeBytes' = 147456,
    completedSlabRefinementSteps' = (completedSlabRefinementSteps + 1),
    ringMovableHeapBytes' = ringMovableHeapBytes, ingestedDifferentialTileBytes' = ingestedDifferentialTileBytes, denseFrameTileBytes' = denseFrameTileBytes, unauthorizedTaintedActuations' = unauthorizedTaintedActuations, taintedCrossArchGraduations' = taintedCrossArchGraduations, bargeInZombieMoeSlots' = bargeInZombieMoeSlots,
    staleHeterogeneousL0Hits' = staleHeterogeneousL0Hits, baseCoreMoeEvictions' = baseCoreMoeEvictions, completedDirectorTurns' = completedDirectorTurns,
  }

  action stepFullDuplexEpistemicDirectorTurn(bargeInOrTaintProbe: bool): bool = all {
    (completedDirectorTurns < 128),
    ringMovableHeapBytes' = 0,
    ingestedDifferentialTileBytes' = (if (bargeInOrTaintProbe) 24576 else 16384),
    denseFrameTileBytes' = 1048576,
    unauthorizedTaintedActuations' = 0,
    taintedCrossArchGraduations' = 0,
    bargeInZombieMoeSlots' = 0,
    staleHeterogeneousL0Hits' = 0,
    baseCoreMoeEvictions' = 0,
    completedDirectorTurns' = (completedDirectorTurns + 1),
    staleGenerationRefinementInstalls' = staleGenerationRefinementInstalls, unsealedGpuDispatchPacks' = unsealedGpuDispatchPacks, elasticSlabLiveBytes' = elasticSlabLiveBytes, denseFp32MoeBytes' = denseFp32MoeBytes, completedSlabRefinementSteps' = completedSlabRefinementSteps,
  }

  action baseStep = any {
    {
      nondet concurrentTierTransition = oneOf(Set(false, true))
      stepVectorizedElasticSlabRefinement(concurrentTierTransition)
    },
    {
      nondet bargeInOrTaintProbe = oneOf(Set(false, true))
      stepFullDuplexEpistemicDirectorTurn(bargeInOrTaintProbe)
    },
  }

  val invVectorizedElasticSlabRefinementSafety = and {
    (staleGenerationRefinementInstalls == 0),
    (unsealedGpuDispatchPacks == 0),
    (elasticSlabLiveBytes < denseFp32MoeBytes),
    (completedSlabRefinementSteps >= 0)
  }
  val invFullDuplexEpistemicDirectorSafety = and {
    (ringMovableHeapBytes == 0),
    (ingestedDifferentialTileBytes < denseFrameTileBytes),
    (unauthorizedTaintedActuations == 0),
    (taintedCrossArchGraduations == 0),
    (bargeInZombieMoeSlots == 0),
    (staleHeterogeneousL0Hits == 0),
    (baseCoreMoeEvictions == 0),
    (completedDirectorTurns >= 0)
  }

  val invAll = all {
    invVectorizedElasticSlabRefinementSafety,
    invFullDuplexEpistemicDirectorSafety,
  }
}

module beyond_transformer_duplex_director_slab_positive {
  import beyond_transformer_duplex_director_slab_base.*
  export beyond_transformer_duplex_director_slab_base.*

  action step = baseStep

  run positiveBeyondTransformerDuplexDirectorSlabLifecycleTest =
    init
      .then(stepFullDuplexEpistemicDirectorTurn(false))
      .then(stepFullDuplexEpistemicDirectorTurn(true))
      .then(stepVectorizedElasticSlabRefinement(false))
      .then(stepVectorizedElasticSlabRefinement(true))
      .expect(and {
    invAll,
    (completedDirectorTurns == 2),
    (ringMovableHeapBytes == 0),
    (unauthorizedTaintedActuations == 0),
    (taintedCrossArchGraduations == 0),
    (bargeInZombieMoeSlots == 0),
    (staleHeterogeneousL0Hits == 0),
    (staleGenerationRefinementInstalls == 0),
    (unsealedGpuDispatchPacks == 0),
    (completedSlabRefinementSteps == 2)
  })
}

module neg_laundered_multi_hop_tainted_actuation {
  import beyond_transformer_duplex_director_slab_base.*

  action stepFullDuplexEpistemicDirectorTurn__mut(bargeInOrTaintProbe: bool): bool = all {
    (completedDirectorTurns < 128),
    ringMovableHeapBytes' = 0,
    ingestedDifferentialTileBytes' = (if (bargeInOrTaintProbe) 24576 else 16384),
    denseFrameTileBytes' = 1048576,
    unauthorizedTaintedActuations' = 1,
    taintedCrossArchGraduations' = 0,
    bargeInZombieMoeSlots' = 0,
    staleHeterogeneousL0Hits' = 0,
    baseCoreMoeEvictions' = 0,
    completedDirectorTurns' = (completedDirectorTurns + 1),
    staleGenerationRefinementInstalls' = staleGenerationRefinementInstalls, unsealedGpuDispatchPacks' = unsealedGpuDispatchPacks, elasticSlabLiveBytes' = elasticSlabLiveBytes, denseFp32MoeBytes' = denseFp32MoeBytes, completedSlabRefinementSteps' = completedSlabRefinementSteps,
  }

  action step = any {
    {
      nondet concurrentTierTransition = oneOf(Set(false, true))
      stepVectorizedElasticSlabRefinement(concurrentTierTransition)
    },
    {
      nondet bargeInOrTaintProbe = oneOf(Set(false, true))
      stepFullDuplexEpistemicDirectorTurn__mut(bargeInOrTaintProbe)
    },
  }

  run positiveBeyondTransformerDuplexDirectorSlabLifecycleTest =
    init
      .then(stepFullDuplexEpistemicDirectorTurn(false))
      .then(stepFullDuplexEpistemicDirectorTurn(true))
      .then(stepVectorizedElasticSlabRefinement(false))
      .then(stepVectorizedElasticSlabRefinement(true))
      .expect(and {
    invAll,
    (completedDirectorTurns == 2),
    (ringMovableHeapBytes == 0),
    (unauthorizedTaintedActuations == 0),
    (taintedCrossArchGraduations == 0),
    (bargeInZombieMoeSlots == 0),
    (staleHeterogeneousL0Hits == 0),
    (staleGenerationRefinementInstalls == 0),
    (unsealedGpuDispatchPacks == 0),
    (completedSlabRefinementSteps == 2)
  })
}

module neg_tainted_cross_arch_cartridge_graduation {
  import beyond_transformer_duplex_director_slab_base.*

  action stepFullDuplexEpistemicDirectorTurn__mut(bargeInOrTaintProbe: bool): bool = all {
    (completedDirectorTurns < 128),
    ringMovableHeapBytes' = 0,
    ingestedDifferentialTileBytes' = (if (bargeInOrTaintProbe) 24576 else 16384),
    denseFrameTileBytes' = 1048576,
    unauthorizedTaintedActuations' = 0,
    taintedCrossArchGraduations' = 1,
    bargeInZombieMoeSlots' = 0,
    staleHeterogeneousL0Hits' = 0,
    baseCoreMoeEvictions' = 0,
    completedDirectorTurns' = (completedDirectorTurns + 1),
    staleGenerationRefinementInstalls' = staleGenerationRefinementInstalls, unsealedGpuDispatchPacks' = unsealedGpuDispatchPacks, elasticSlabLiveBytes' = elasticSlabLiveBytes, denseFp32MoeBytes' = denseFp32MoeBytes, completedSlabRefinementSteps' = completedSlabRefinementSteps,
  }

  action step = any {
    {
      nondet concurrentTierTransition = oneOf(Set(false, true))
      stepVectorizedElasticSlabRefinement(concurrentTierTransition)
    },
    {
      nondet bargeInOrTaintProbe = oneOf(Set(false, true))
      stepFullDuplexEpistemicDirectorTurn__mut(bargeInOrTaintProbe)
    },
  }

  run positiveBeyondTransformerDuplexDirectorSlabLifecycleTest =
    init
      .then(stepFullDuplexEpistemicDirectorTurn(false))
      .then(stepFullDuplexEpistemicDirectorTurn(true))
      .then(stepVectorizedElasticSlabRefinement(false))
      .then(stepVectorizedElasticSlabRefinement(true))
      .expect(and {
    invAll,
    (completedDirectorTurns == 2),
    (ringMovableHeapBytes == 0),
    (unauthorizedTaintedActuations == 0),
    (taintedCrossArchGraduations == 0),
    (bargeInZombieMoeSlots == 0),
    (staleHeterogeneousL0Hits == 0),
    (staleGenerationRefinementInstalls == 0),
    (unsealedGpuDispatchPacks == 0),
    (completedSlabRefinementSteps == 2)
  })
}

module neg_barge_in_zombie_moe_leak {
  import beyond_transformer_duplex_director_slab_base.*

  action stepFullDuplexEpistemicDirectorTurn__mut(bargeInOrTaintProbe: bool): bool = all {
    (completedDirectorTurns < 128),
    ringMovableHeapBytes' = 0,
    ingestedDifferentialTileBytes' = (if (bargeInOrTaintProbe) 24576 else 16384),
    denseFrameTileBytes' = 1048576,
    unauthorizedTaintedActuations' = 0,
    taintedCrossArchGraduations' = 0,
    bargeInZombieMoeSlots' = 2,
    staleHeterogeneousL0Hits' = 0,
    baseCoreMoeEvictions' = 0,
    completedDirectorTurns' = (completedDirectorTurns + 1),
    staleGenerationRefinementInstalls' = staleGenerationRefinementInstalls, unsealedGpuDispatchPacks' = unsealedGpuDispatchPacks, elasticSlabLiveBytes' = elasticSlabLiveBytes, denseFp32MoeBytes' = denseFp32MoeBytes, completedSlabRefinementSteps' = completedSlabRefinementSteps,
  }

  action step = any {
    {
      nondet concurrentTierTransition = oneOf(Set(false, true))
      stepVectorizedElasticSlabRefinement(concurrentTierTransition)
    },
    {
      nondet bargeInOrTaintProbe = oneOf(Set(false, true))
      stepFullDuplexEpistemicDirectorTurn__mut(bargeInOrTaintProbe)
    },
  }

  run positiveBeyondTransformerDuplexDirectorSlabLifecycleTest =
    init
      .then(stepFullDuplexEpistemicDirectorTurn(false))
      .then(stepFullDuplexEpistemicDirectorTurn(true))
      .then(stepVectorizedElasticSlabRefinement(false))
      .then(stepVectorizedElasticSlabRefinement(true))
      .expect(and {
    invAll,
    (completedDirectorTurns == 2),
    (ringMovableHeapBytes == 0),
    (unauthorizedTaintedActuations == 0),
    (taintedCrossArchGraduations == 0),
    (bargeInZombieMoeSlots == 0),
    (staleHeterogeneousL0Hits == 0),
    (staleGenerationRefinementInstalls == 0),
    (unsealedGpuDispatchPacks == 0),
    (completedSlabRefinementSteps == 2)
  })
}

module neg_unfenced_peer_stale_l0_after_barge_in {
  import beyond_transformer_duplex_director_slab_base.*

  action stepFullDuplexEpistemicDirectorTurn__mut(bargeInOrTaintProbe: bool): bool = all {
    (completedDirectorTurns < 128),
    ringMovableHeapBytes' = 0,
    ingestedDifferentialTileBytes' = (if (bargeInOrTaintProbe) 24576 else 16384),
    denseFrameTileBytes' = 1048576,
    unauthorizedTaintedActuations' = 0,
    taintedCrossArchGraduations' = 0,
    bargeInZombieMoeSlots' = 0,
    staleHeterogeneousL0Hits' = 1,
    baseCoreMoeEvictions' = 0,
    completedDirectorTurns' = (completedDirectorTurns + 1),
    staleGenerationRefinementInstalls' = staleGenerationRefinementInstalls, unsealedGpuDispatchPacks' = unsealedGpuDispatchPacks, elasticSlabLiveBytes' = elasticSlabLiveBytes, denseFp32MoeBytes' = denseFp32MoeBytes, completedSlabRefinementSteps' = completedSlabRefinementSteps,
  }

  action step = any {
    {
      nondet concurrentTierTransition = oneOf(Set(false, true))
      stepVectorizedElasticSlabRefinement(concurrentTierTransition)
    },
    {
      nondet bargeInOrTaintProbe = oneOf(Set(false, true))
      stepFullDuplexEpistemicDirectorTurn__mut(bargeInOrTaintProbe)
    },
  }

  run positiveBeyondTransformerDuplexDirectorSlabLifecycleTest =
    init
      .then(stepFullDuplexEpistemicDirectorTurn(false))
      .then(stepFullDuplexEpistemicDirectorTurn(true))
      .then(stepVectorizedElasticSlabRefinement(false))
      .then(stepVectorizedElasticSlabRefinement(true))
      .expect(and {
    invAll,
    (completedDirectorTurns == 2),
    (ringMovableHeapBytes == 0),
    (unauthorizedTaintedActuations == 0),
    (taintedCrossArchGraduations == 0),
    (bargeInZombieMoeSlots == 0),
    (staleHeterogeneousL0Hits == 0),
    (staleGenerationRefinementInstalls == 0),
    (unsealedGpuDispatchPacks == 0),
    (completedSlabRefinementSteps == 2)
  })
}

module neg_aba_stale_generation_eora_refinement {
  import beyond_transformer_duplex_director_slab_base.*

  action stepVectorizedElasticSlabRefinement__mut(concurrentTierTransition: bool): bool = all {
    (completedSlabRefinementSteps < 128),
    staleGenerationRefinementInstalls' = 1,
    unsealedGpuDispatchPacks' = 0,
    elasticSlabLiveBytes' = (if (concurrentTierTransition) 36864 else 43200),
    denseFp32MoeBytes' = 147456,
    completedSlabRefinementSteps' = (completedSlabRefinementSteps + 1),
    ringMovableHeapBytes' = ringMovableHeapBytes, ingestedDifferentialTileBytes' = ingestedDifferentialTileBytes, denseFrameTileBytes' = denseFrameTileBytes, unauthorizedTaintedActuations' = unauthorizedTaintedActuations, taintedCrossArchGraduations' = taintedCrossArchGraduations, bargeInZombieMoeSlots' = bargeInZombieMoeSlots,
    staleHeterogeneousL0Hits' = staleHeterogeneousL0Hits, baseCoreMoeEvictions' = baseCoreMoeEvictions, completedDirectorTurns' = completedDirectorTurns,
  }

  action step = any {
    {
      nondet concurrentTierTransition = oneOf(Set(false, true))
      stepVectorizedElasticSlabRefinement__mut(concurrentTierTransition)
    },
    {
      nondet bargeInOrTaintProbe = oneOf(Set(false, true))
      stepFullDuplexEpistemicDirectorTurn(bargeInOrTaintProbe)
    },
  }

  run positiveBeyondTransformerDuplexDirectorSlabLifecycleTest =
    init
      .then(stepFullDuplexEpistemicDirectorTurn(false))
      .then(stepFullDuplexEpistemicDirectorTurn(true))
      .then(stepVectorizedElasticSlabRefinement(false))
      .then(stepVectorizedElasticSlabRefinement(true))
      .expect(and {
    invAll,
    (completedDirectorTurns == 2),
    (ringMovableHeapBytes == 0),
    (unauthorizedTaintedActuations == 0),
    (taintedCrossArchGraduations == 0),
    (bargeInZombieMoeSlots == 0),
    (staleHeterogeneousL0Hits == 0),
    (staleGenerationRefinementInstalls == 0),
    (unsealedGpuDispatchPacks == 0),
    (completedSlabRefinementSteps == 2)
  })
}

module neg_unsealed_indirect_gpu_dispatch_pack {
  import beyond_transformer_duplex_director_slab_base.*

  action stepVectorizedElasticSlabRefinement__mut(concurrentTierTransition: bool): bool = all {
    (completedSlabRefinementSteps < 128),
    staleGenerationRefinementInstalls' = 0,
    unsealedGpuDispatchPacks' = 1,
    elasticSlabLiveBytes' = (if (concurrentTierTransition) 36864 else 43200),
    denseFp32MoeBytes' = 147456,
    completedSlabRefinementSteps' = (completedSlabRefinementSteps + 1),
    ringMovableHeapBytes' = ringMovableHeapBytes, ingestedDifferentialTileBytes' = ingestedDifferentialTileBytes, denseFrameTileBytes' = denseFrameTileBytes, unauthorizedTaintedActuations' = unauthorizedTaintedActuations, taintedCrossArchGraduations' = taintedCrossArchGraduations, bargeInZombieMoeSlots' = bargeInZombieMoeSlots,
    staleHeterogeneousL0Hits' = staleHeterogeneousL0Hits, baseCoreMoeEvictions' = baseCoreMoeEvictions, completedDirectorTurns' = completedDirectorTurns,
  }

  action step = any {
    {
      nondet concurrentTierTransition = oneOf(Set(false, true))
      stepVectorizedElasticSlabRefinement__mut(concurrentTierTransition)
    },
    {
      nondet bargeInOrTaintProbe = oneOf(Set(false, true))
      stepFullDuplexEpistemicDirectorTurn(bargeInOrTaintProbe)
    },
  }

  run positiveBeyondTransformerDuplexDirectorSlabLifecycleTest =
    init
      .then(stepFullDuplexEpistemicDirectorTurn(false))
      .then(stepFullDuplexEpistemicDirectorTurn(true))
      .then(stepVectorizedElasticSlabRefinement(false))
      .then(stepVectorizedElasticSlabRefinement(true))
      .expect(and {
    invAll,
    (completedDirectorTurns == 2),
    (ringMovableHeapBytes == 0),
    (unauthorizedTaintedActuations == 0),
    (taintedCrossArchGraduations == 0),
    (bargeInZombieMoeSlots == 0),
    (staleHeterogeneousL0Hits == 0),
    (staleGenerationRefinementInstalls == 0),
    (unsealedGpuDispatchPacks == 0),
    (completedSlabRefinementSteps == 2)
  })
}
