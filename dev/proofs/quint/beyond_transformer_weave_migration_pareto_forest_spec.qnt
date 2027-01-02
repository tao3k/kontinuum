// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerWeaveMigrationParetoForestSpec.lean`.
// POO-unified Router.weave-handoff Zero-Copy Split-Merkle Sub-Turn Migration &
// WEAVE x Server Multi-Agent Quotient Forest + Quiescent 4D Pareto Self-Tuner + 6 delta mutants.

module beyond_transformer_weave_migration_pareto_forest_base {
  var forestSingleFlightBytes: int
  var forestUncoalescedHerdBytes: int
  var forestCrossTenantCoalesceLeaks: int
  var forestLinearDmaDoubleFrees: int
  var paretoMidwaveTearingFaults: int
  var paretoRegressionCommits: int
  var completedParetoForestCycles: int
  var subturnSplitMerkleWireBytes: int
  var subturnMonolithicShipBytes: int
  var subturnPreemptCopiedBytes: int
  var subturnInteractiveWaitUs: int
  var subturnMonolithicWaitUs: int
  var subturnCrossArchIsoLeaks: int
  var completedSubturnMigrations: int

  action init = all {
    forestSingleFlightBytes' = 24576,
    forestUncoalescedHerdBytes' = 98304,
    forestCrossTenantCoalesceLeaks' = 0,
    forestLinearDmaDoubleFrees' = 0,
    paretoMidwaveTearingFaults' = 0,
    paretoRegressionCommits' = 0,
    completedParetoForestCycles' = 0,
    subturnSplitMerkleWireBytes' = 16992,
    subturnMonolithicShipBytes' = 328192,
    subturnPreemptCopiedBytes' = 0,
    subturnInteractiveWaitUs' = 214,
    subturnMonolithicWaitUs' = 1160,
    subturnCrossArchIsoLeaks' = 0,
    completedSubturnMigrations' = 0,
  }

  action stepWeaveMultiAgentForestAndParetoTune(quiescentSelfTuneStep: bool): bool = all {
    (completedParetoForestCycles < 128),
    forestSingleFlightBytes' = (if (quiescentSelfTuneStep) 16384 else 24576),
    forestUncoalescedHerdBytes' = 98304,
    forestCrossTenantCoalesceLeaks' = 0,
    forestLinearDmaDoubleFrees' = 0,
    paretoMidwaveTearingFaults' = 0,
    paretoRegressionCommits' = 0,
    completedParetoForestCycles' = (completedParetoForestCycles + 1),
    subturnSplitMerkleWireBytes' = subturnSplitMerkleWireBytes, subturnMonolithicShipBytes' = subturnMonolithicShipBytes, subturnPreemptCopiedBytes' = subturnPreemptCopiedBytes, subturnInteractiveWaitUs' = subturnInteractiveWaitUs, subturnMonolithicWaitUs' = subturnMonolithicWaitUs, subturnCrossArchIsoLeaks' = subturnCrossArchIsoLeaks,
    completedSubturnMigrations' = completedSubturnMigrations,
  }

  action stepWeaveSubturnPhysicalMigration(heterogeneousCartridgeRelay: bool): bool = all {
    (completedSubturnMigrations < 128),
    subturnSplitMerkleWireBytes' = (if (heterogeneousCartridgeRelay) 192 else 16992),
    subturnMonolithicShipBytes' = 328192,
    subturnPreemptCopiedBytes' = 0,
    subturnInteractiveWaitUs' = 214,
    subturnMonolithicWaitUs' = 1160,
    subturnCrossArchIsoLeaks' = 0,
    completedSubturnMigrations' = (completedSubturnMigrations + 1),
    forestSingleFlightBytes' = forestSingleFlightBytes, forestUncoalescedHerdBytes' = forestUncoalescedHerdBytes, forestCrossTenantCoalesceLeaks' = forestCrossTenantCoalesceLeaks, forestLinearDmaDoubleFrees' = forestLinearDmaDoubleFrees, paretoMidwaveTearingFaults' = paretoMidwaveTearingFaults, paretoRegressionCommits' = paretoRegressionCommits,
    completedParetoForestCycles' = completedParetoForestCycles,
  }

  action baseStep = any {
    {
      nondet quiescentSelfTuneStep = oneOf(Set(false, true))
      stepWeaveMultiAgentForestAndParetoTune(quiescentSelfTuneStep)
    },
    {
      nondet heterogeneousCartridgeRelay = oneOf(Set(false, true))
      stepWeaveSubturnPhysicalMigration(heterogeneousCartridgeRelay)
    },
  }

  val invWeaveMultiAgentParetoForestSafety = and {
    (forestSingleFlightBytes < forestUncoalescedHerdBytes),
    (forestCrossTenantCoalesceLeaks == 0),
    (forestLinearDmaDoubleFrees == 0),
    (paretoMidwaveTearingFaults == 0),
    (paretoRegressionCommits == 0),
    (completedParetoForestCycles >= 0)
  }
  val invWeaveSubturnPhysicalMigrationSafety = and {
    (subturnSplitMerkleWireBytes < subturnMonolithicShipBytes),
    (subturnPreemptCopiedBytes == 0),
    (subturnInteractiveWaitUs < subturnMonolithicWaitUs),
    (subturnCrossArchIsoLeaks == 0),
    (completedSubturnMigrations >= 0)
  }

  val invAll = all {
    invWeaveMultiAgentParetoForestSafety,
    invWeaveSubturnPhysicalMigrationSafety,
  }
}

module beyond_transformer_weave_migration_pareto_forest_positive {
  import beyond_transformer_weave_migration_pareto_forest_base.*
  export beyond_transformer_weave_migration_pareto_forest_base.*

  action step = baseStep

  run positiveBeyondTransformerWeaveMigrationParetoForestLifecycleTest =
    init
      .then(stepWeaveSubturnPhysicalMigration(false))
      .then(stepWeaveSubturnPhysicalMigration(true))
      .then(stepWeaveMultiAgentForestAndParetoTune(false))
      .then(stepWeaveMultiAgentForestAndParetoTune(true))
      .expect(and {
    invAll,
    (completedSubturnMigrations == 2),
    (subturnPreemptCopiedBytes == 0),
    (subturnCrossArchIsoLeaks == 0),
    (completedParetoForestCycles == 2),
    (forestCrossTenantCoalesceLeaks == 0),
    (forestLinearDmaDoubleFrees == 0),
    (paretoMidwaveTearingFaults == 0),
    (paretoRegressionCommits == 0)
  })
}

module neg_subturn_monolithic_hol_stall {
  import beyond_transformer_weave_migration_pareto_forest_base.*

  action stepWeaveSubturnPhysicalMigration__mut(heterogeneousCartridgeRelay: bool): bool = all {
    (completedSubturnMigrations < 128),
    subturnSplitMerkleWireBytes' = (if (heterogeneousCartridgeRelay) 192 else 16992),
    subturnMonolithicShipBytes' = 328192,
    subturnPreemptCopiedBytes' = 0,
    subturnInteractiveWaitUs' = 1500,
    subturnMonolithicWaitUs' = 1160,
    subturnCrossArchIsoLeaks' = 0,
    completedSubturnMigrations' = (completedSubturnMigrations + 1),
    forestSingleFlightBytes' = forestSingleFlightBytes, forestUncoalescedHerdBytes' = forestUncoalescedHerdBytes, forestCrossTenantCoalesceLeaks' = forestCrossTenantCoalesceLeaks, forestLinearDmaDoubleFrees' = forestLinearDmaDoubleFrees, paretoMidwaveTearingFaults' = paretoMidwaveTearingFaults, paretoRegressionCommits' = paretoRegressionCommits,
    completedParetoForestCycles' = completedParetoForestCycles,
  }

  action step = any {
    {
      nondet quiescentSelfTuneStep = oneOf(Set(false, true))
      stepWeaveMultiAgentForestAndParetoTune(quiescentSelfTuneStep)
    },
    {
      nondet heterogeneousCartridgeRelay = oneOf(Set(false, true))
      stepWeaveSubturnPhysicalMigration__mut(heterogeneousCartridgeRelay)
    },
  }

  run positiveBeyondTransformerWeaveMigrationParetoForestLifecycleTest =
    init
      .then(stepWeaveSubturnPhysicalMigration(false))
      .then(stepWeaveSubturnPhysicalMigration(true))
      .then(stepWeaveMultiAgentForestAndParetoTune(false))
      .then(stepWeaveMultiAgentForestAndParetoTune(true))
      .expect(and {
    invAll,
    (completedSubturnMigrations == 2),
    (subturnPreemptCopiedBytes == 0),
    (subturnCrossArchIsoLeaks == 0),
    (completedParetoForestCycles == 2),
    (forestCrossTenantCoalesceLeaks == 0),
    (forestLinearDmaDoubleFrees == 0),
    (paretoMidwaveTearingFaults == 0),
    (paretoRegressionCommits == 0)
  })
}

module neg_subturn_preempt_tensor_copy {
  import beyond_transformer_weave_migration_pareto_forest_base.*

  action stepWeaveSubturnPhysicalMigration__mut(heterogeneousCartridgeRelay: bool): bool = all {
    (completedSubturnMigrations < 128),
    subturnSplitMerkleWireBytes' = (if (heterogeneousCartridgeRelay) 192 else 16992),
    subturnMonolithicShipBytes' = 328192,
    subturnPreemptCopiedBytes' = 65536,
    subturnInteractiveWaitUs' = 214,
    subturnMonolithicWaitUs' = 1160,
    subturnCrossArchIsoLeaks' = 0,
    completedSubturnMigrations' = (completedSubturnMigrations + 1),
    forestSingleFlightBytes' = forestSingleFlightBytes, forestUncoalescedHerdBytes' = forestUncoalescedHerdBytes, forestCrossTenantCoalesceLeaks' = forestCrossTenantCoalesceLeaks, forestLinearDmaDoubleFrees' = forestLinearDmaDoubleFrees, paretoMidwaveTearingFaults' = paretoMidwaveTearingFaults, paretoRegressionCommits' = paretoRegressionCommits,
    completedParetoForestCycles' = completedParetoForestCycles,
  }

  action step = any {
    {
      nondet quiescentSelfTuneStep = oneOf(Set(false, true))
      stepWeaveMultiAgentForestAndParetoTune(quiescentSelfTuneStep)
    },
    {
      nondet heterogeneousCartridgeRelay = oneOf(Set(false, true))
      stepWeaveSubturnPhysicalMigration__mut(heterogeneousCartridgeRelay)
    },
  }

  run positiveBeyondTransformerWeaveMigrationParetoForestLifecycleTest =
    init
      .then(stepWeaveSubturnPhysicalMigration(false))
      .then(stepWeaveSubturnPhysicalMigration(true))
      .then(stepWeaveMultiAgentForestAndParetoTune(false))
      .then(stepWeaveMultiAgentForestAndParetoTune(true))
      .expect(and {
    invAll,
    (completedSubturnMigrations == 2),
    (subturnPreemptCopiedBytes == 0),
    (subturnCrossArchIsoLeaks == 0),
    (completedParetoForestCycles == 2),
    (forestCrossTenantCoalesceLeaks == 0),
    (forestLinearDmaDoubleFrees == 0),
    (paretoMidwaveTearingFaults == 0),
    (paretoRegressionCommits == 0)
  })
}

module neg_subturn_cross_arch_e_iso_leak {
  import beyond_transformer_weave_migration_pareto_forest_base.*

  action stepWeaveSubturnPhysicalMigration__mut(heterogeneousCartridgeRelay: bool): bool = all {
    (completedSubturnMigrations < 128),
    subturnSplitMerkleWireBytes' = (if (heterogeneousCartridgeRelay) 192 else 16992),
    subturnMonolithicShipBytes' = 328192,
    subturnPreemptCopiedBytes' = 0,
    subturnInteractiveWaitUs' = 214,
    subturnMonolithicWaitUs' = 1160,
    subturnCrossArchIsoLeaks' = 1,
    completedSubturnMigrations' = (completedSubturnMigrations + 1),
    forestSingleFlightBytes' = forestSingleFlightBytes, forestUncoalescedHerdBytes' = forestUncoalescedHerdBytes, forestCrossTenantCoalesceLeaks' = forestCrossTenantCoalesceLeaks, forestLinearDmaDoubleFrees' = forestLinearDmaDoubleFrees, paretoMidwaveTearingFaults' = paretoMidwaveTearingFaults, paretoRegressionCommits' = paretoRegressionCommits,
    completedParetoForestCycles' = completedParetoForestCycles,
  }

  action step = any {
    {
      nondet quiescentSelfTuneStep = oneOf(Set(false, true))
      stepWeaveMultiAgentForestAndParetoTune(quiescentSelfTuneStep)
    },
    {
      nondet heterogeneousCartridgeRelay = oneOf(Set(false, true))
      stepWeaveSubturnPhysicalMigration__mut(heterogeneousCartridgeRelay)
    },
  }

  run positiveBeyondTransformerWeaveMigrationParetoForestLifecycleTest =
    init
      .then(stepWeaveSubturnPhysicalMigration(false))
      .then(stepWeaveSubturnPhysicalMigration(true))
      .then(stepWeaveMultiAgentForestAndParetoTune(false))
      .then(stepWeaveMultiAgentForestAndParetoTune(true))
      .expect(and {
    invAll,
    (completedSubturnMigrations == 2),
    (subturnPreemptCopiedBytes == 0),
    (subturnCrossArchIsoLeaks == 0),
    (completedParetoForestCycles == 2),
    (forestCrossTenantCoalesceLeaks == 0),
    (forestLinearDmaDoubleFrees == 0),
    (paretoMidwaveTearingFaults == 0),
    (paretoRegressionCommits == 0)
  })
}

module neg_forest_cross_tenant_coalesce_leak {
  import beyond_transformer_weave_migration_pareto_forest_base.*

  action stepWeaveMultiAgentForestAndParetoTune__mut(quiescentSelfTuneStep: bool): bool = all {
    (completedParetoForestCycles < 128),
    forestSingleFlightBytes' = (if (quiescentSelfTuneStep) 16384 else 24576),
    forestUncoalescedHerdBytes' = 98304,
    forestCrossTenantCoalesceLeaks' = 1,
    forestLinearDmaDoubleFrees' = 0,
    paretoMidwaveTearingFaults' = 0,
    paretoRegressionCommits' = 0,
    completedParetoForestCycles' = (completedParetoForestCycles + 1),
    subturnSplitMerkleWireBytes' = subturnSplitMerkleWireBytes, subturnMonolithicShipBytes' = subturnMonolithicShipBytes, subturnPreemptCopiedBytes' = subturnPreemptCopiedBytes, subturnInteractiveWaitUs' = subturnInteractiveWaitUs, subturnMonolithicWaitUs' = subturnMonolithicWaitUs, subturnCrossArchIsoLeaks' = subturnCrossArchIsoLeaks,
    completedSubturnMigrations' = completedSubturnMigrations,
  }

  action step = any {
    {
      nondet quiescentSelfTuneStep = oneOf(Set(false, true))
      stepWeaveMultiAgentForestAndParetoTune__mut(quiescentSelfTuneStep)
    },
    {
      nondet heterogeneousCartridgeRelay = oneOf(Set(false, true))
      stepWeaveSubturnPhysicalMigration(heterogeneousCartridgeRelay)
    },
  }

  run positiveBeyondTransformerWeaveMigrationParetoForestLifecycleTest =
    init
      .then(stepWeaveSubturnPhysicalMigration(false))
      .then(stepWeaveSubturnPhysicalMigration(true))
      .then(stepWeaveMultiAgentForestAndParetoTune(false))
      .then(stepWeaveMultiAgentForestAndParetoTune(true))
      .expect(and {
    invAll,
    (completedSubturnMigrations == 2),
    (subturnPreemptCopiedBytes == 0),
    (subturnCrossArchIsoLeaks == 0),
    (completedParetoForestCycles == 2),
    (forestCrossTenantCoalesceLeaks == 0),
    (forestLinearDmaDoubleFrees == 0),
    (paretoMidwaveTearingFaults == 0),
    (paretoRegressionCommits == 0)
  })
}

module neg_forest_linear_dma_double_free {
  import beyond_transformer_weave_migration_pareto_forest_base.*

  action stepWeaveMultiAgentForestAndParetoTune__mut(quiescentSelfTuneStep: bool): bool = all {
    (completedParetoForestCycles < 128),
    forestSingleFlightBytes' = (if (quiescentSelfTuneStep) 16384 else 24576),
    forestUncoalescedHerdBytes' = 98304,
    forestCrossTenantCoalesceLeaks' = 0,
    forestLinearDmaDoubleFrees' = 1,
    paretoMidwaveTearingFaults' = 0,
    paretoRegressionCommits' = 0,
    completedParetoForestCycles' = (completedParetoForestCycles + 1),
    subturnSplitMerkleWireBytes' = subturnSplitMerkleWireBytes, subturnMonolithicShipBytes' = subturnMonolithicShipBytes, subturnPreemptCopiedBytes' = subturnPreemptCopiedBytes, subturnInteractiveWaitUs' = subturnInteractiveWaitUs, subturnMonolithicWaitUs' = subturnMonolithicWaitUs, subturnCrossArchIsoLeaks' = subturnCrossArchIsoLeaks,
    completedSubturnMigrations' = completedSubturnMigrations,
  }

  action step = any {
    {
      nondet quiescentSelfTuneStep = oneOf(Set(false, true))
      stepWeaveMultiAgentForestAndParetoTune__mut(quiescentSelfTuneStep)
    },
    {
      nondet heterogeneousCartridgeRelay = oneOf(Set(false, true))
      stepWeaveSubturnPhysicalMigration(heterogeneousCartridgeRelay)
    },
  }

  run positiveBeyondTransformerWeaveMigrationParetoForestLifecycleTest =
    init
      .then(stepWeaveSubturnPhysicalMigration(false))
      .then(stepWeaveSubturnPhysicalMigration(true))
      .then(stepWeaveMultiAgentForestAndParetoTune(false))
      .then(stepWeaveMultiAgentForestAndParetoTune(true))
      .expect(and {
    invAll,
    (completedSubturnMigrations == 2),
    (subturnPreemptCopiedBytes == 0),
    (subturnCrossArchIsoLeaks == 0),
    (completedParetoForestCycles == 2),
    (forestCrossTenantCoalesceLeaks == 0),
    (forestLinearDmaDoubleFrees == 0),
    (paretoMidwaveTearingFaults == 0),
    (paretoRegressionCommits == 0)
  })
}

module neg_pareto_midwave_tearing_commit {
  import beyond_transformer_weave_migration_pareto_forest_base.*

  action stepWeaveMultiAgentForestAndParetoTune__mut(quiescentSelfTuneStep: bool): bool = all {
    (completedParetoForestCycles < 128),
    forestSingleFlightBytes' = (if (quiescentSelfTuneStep) 16384 else 24576),
    forestUncoalescedHerdBytes' = 98304,
    forestCrossTenantCoalesceLeaks' = 0,
    forestLinearDmaDoubleFrees' = 0,
    paretoMidwaveTearingFaults' = 1,
    paretoRegressionCommits' = 0,
    completedParetoForestCycles' = (completedParetoForestCycles + 1),
    subturnSplitMerkleWireBytes' = subturnSplitMerkleWireBytes, subturnMonolithicShipBytes' = subturnMonolithicShipBytes, subturnPreemptCopiedBytes' = subturnPreemptCopiedBytes, subturnInteractiveWaitUs' = subturnInteractiveWaitUs, subturnMonolithicWaitUs' = subturnMonolithicWaitUs, subturnCrossArchIsoLeaks' = subturnCrossArchIsoLeaks,
    completedSubturnMigrations' = completedSubturnMigrations,
  }

  action step = any {
    {
      nondet quiescentSelfTuneStep = oneOf(Set(false, true))
      stepWeaveMultiAgentForestAndParetoTune__mut(quiescentSelfTuneStep)
    },
    {
      nondet heterogeneousCartridgeRelay = oneOf(Set(false, true))
      stepWeaveSubturnPhysicalMigration(heterogeneousCartridgeRelay)
    },
  }

  run positiveBeyondTransformerWeaveMigrationParetoForestLifecycleTest =
    init
      .then(stepWeaveSubturnPhysicalMigration(false))
      .then(stepWeaveSubturnPhysicalMigration(true))
      .then(stepWeaveMultiAgentForestAndParetoTune(false))
      .then(stepWeaveMultiAgentForestAndParetoTune(true))
      .expect(and {
    invAll,
    (completedSubturnMigrations == 2),
    (subturnPreemptCopiedBytes == 0),
    (subturnCrossArchIsoLeaks == 0),
    (completedParetoForestCycles == 2),
    (forestCrossTenantCoalesceLeaks == 0),
    (forestLinearDmaDoubleFrees == 0),
    (paretoMidwaveTearingFaults == 0),
    (paretoRegressionCommits == 0)
  })
}
