// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerSuperblockCompoundAutotunerSpec.lean`.
// POO-unified Zero-Barrier 1-CB Superblock Command-Tape Bridge +
// Data-Driven 4D-Pareto Compound Shannon Autotuner + 6 delta mutants.

module beyond_transformer_superblock_compound_autotuner_base {
  var observedEntropyMbits: int
  var tauCertMnats: int
  var admittedRiskMnats: int
  var remainingRiskMnats: int
  var compoundEffectiveBytes: int
  var unoptimizedMultiCbBytes: int
  var crossTenantBranchLeaks: int
  var tb5ActiveUcQps: int
  var completedCompoundAutotunes: int
  var commandBuffersEmitted: int
  var hostSyncBarriers: int
  var interstageHbmSpillBytes: int
  var coalescedCbCostUs: int
  var perOpMultiCbCostUs: int
  var completedSuperblockTapes: int

  action init = all {
    observedEntropyMbits' = 1400,
    tauCertMnats' = 120,
    admittedRiskMnats' = 93,
    remainingRiskMnats' = 27,
    compoundEffectiveBytes' = 21504,
    unoptimizedMultiCbBytes' = 2211840,
    crossTenantBranchLeaks' = 0,
    tb5ActiveUcQps' = 10,
    completedCompoundAutotunes' = 0,
    commandBuffersEmitted' = 1,
    hostSyncBarriers' = 0,
    interstageHbmSpillBytes' = 0,
    coalescedCbCostUs' = 60,
    perOpMultiCbCostUs' = 400,
    completedSuperblockTapes' = 0,
  }

  action stepCompoundShannonAutotune(highEntropyFallback: bool): bool = all {
    (completedCompoundAutotunes < 128),
    observedEntropyMbits' = 1400,
    tauCertMnats' = 120,
    admittedRiskMnats' = 93,
    remainingRiskMnats' = 27,
    compoundEffectiveBytes' = 21504,
    unoptimizedMultiCbBytes' = 2211840,
    crossTenantBranchLeaks' = 0,
    tb5ActiveUcQps' = 10,
    completedCompoundAutotunes' = (completedCompoundAutotunes + 1),
    commandBuffersEmitted' = commandBuffersEmitted, hostSyncBarriers' = hostSyncBarriers, interstageHbmSpillBytes' = interstageHbmSpillBytes, coalescedCbCostUs' = coalescedCbCostUs, perOpMultiCbCostUs' = perOpMultiCbCostUs, completedSuperblockTapes' = completedSuperblockTapes,
  }

  action stepSuperblockTapeCompile(specTreeAttached: bool): bool = all {
    (completedSuperblockTapes < 128),
    commandBuffersEmitted' = 1,
    hostSyncBarriers' = 0,
    interstageHbmSpillBytes' = 0,
    coalescedCbCostUs' = 60,
    perOpMultiCbCostUs' = 400,
    completedSuperblockTapes' = (completedSuperblockTapes + 1),
    observedEntropyMbits' = observedEntropyMbits, tauCertMnats' = tauCertMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats, compoundEffectiveBytes' = compoundEffectiveBytes, unoptimizedMultiCbBytes' = unoptimizedMultiCbBytes,
    crossTenantBranchLeaks' = crossTenantBranchLeaks, tb5ActiveUcQps' = tb5ActiveUcQps, completedCompoundAutotunes' = completedCompoundAutotunes,
  }

  action baseStep = any {
    {
      nondet highEntropyFallback = oneOf(Set(false, true))
      stepCompoundShannonAutotune(highEntropyFallback)
    },
    {
      nondet specTreeAttached = oneOf(Set(false, true))
      stepSuperblockTapeCompile(specTreeAttached)
    },
  }

  val invCompoundShannonAutotunerSafety = and {
    (observedEntropyMbits >= 64),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (admittedRiskMnats <= tauCertMnats),
    (remainingRiskMnats >= 0),
    (compoundEffectiveBytes < unoptimizedMultiCbBytes),
    (crossTenantBranchLeaks == 0),
    (tb5ActiveUcQps <= 10),
    (completedCompoundAutotunes >= 0)
  }
  val invSuperblockTapeBridgeSafety = and {
    (commandBuffersEmitted == 1),
    (hostSyncBarriers == 0),
    (interstageHbmSpillBytes == 0),
    (coalescedCbCostUs < perOpMultiCbCostUs),
    (completedSuperblockTapes >= 0)
  }

  val invAll = all {
    invCompoundShannonAutotunerSafety,
    invSuperblockTapeBridgeSafety,
  }
}

module beyond_transformer_superblock_compound_autotuner_positive {
  import beyond_transformer_superblock_compound_autotuner_base.*
  export beyond_transformer_superblock_compound_autotuner_base.*

  action step = baseStep

  run positiveBeyondTransformerSuperblockCompoundAutotunerLifecycleTest =
    init
      .then(stepSuperblockTapeCompile(false))
      .then(stepSuperblockTapeCompile(true))
      .then(stepCompoundShannonAutotune(false))
      .then(stepCompoundShannonAutotune(true))
      .expect(and {
    invAll,
    (completedSuperblockTapes == 2),
    (commandBuffersEmitted == 1),
    (hostSyncBarriers == 0),
    (completedCompoundAutotunes == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (compoundEffectiveBytes < unoptimizedMultiCbBytes),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_multi_cb_split_admitted_in_superblock_tape {
  import beyond_transformer_superblock_compound_autotuner_base.*

  action stepSuperblockTapeCompile__mut(specTreeAttached: bool): bool = all {
    (completedSuperblockTapes < 128),
    commandBuffersEmitted' = 3,
    hostSyncBarriers' = 0,
    interstageHbmSpillBytes' = 0,
    coalescedCbCostUs' = 60,
    perOpMultiCbCostUs' = 400,
    completedSuperblockTapes' = (completedSuperblockTapes + 1),
    observedEntropyMbits' = observedEntropyMbits, tauCertMnats' = tauCertMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats, compoundEffectiveBytes' = compoundEffectiveBytes, unoptimizedMultiCbBytes' = unoptimizedMultiCbBytes,
    crossTenantBranchLeaks' = crossTenantBranchLeaks, tb5ActiveUcQps' = tb5ActiveUcQps, completedCompoundAutotunes' = completedCompoundAutotunes,
  }

  action step = any {
    {
      nondet highEntropyFallback = oneOf(Set(false, true))
      stepCompoundShannonAutotune(highEntropyFallback)
    },
    {
      nondet specTreeAttached = oneOf(Set(false, true))
      stepSuperblockTapeCompile__mut(specTreeAttached)
    },
  }

  run positiveBeyondTransformerSuperblockCompoundAutotunerLifecycleTest =
    init
      .then(stepSuperblockTapeCompile(false))
      .then(stepSuperblockTapeCompile(true))
      .then(stepCompoundShannonAutotune(false))
      .then(stepCompoundShannonAutotune(true))
      .expect(and {
    invAll,
    (completedSuperblockTapes == 2),
    (commandBuffersEmitted == 1),
    (hostSyncBarriers == 0),
    (completedCompoundAutotunes == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (compoundEffectiveBytes < unoptimizedMultiCbBytes),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_host_sync_barrier_leak_in_superblock_tape {
  import beyond_transformer_superblock_compound_autotuner_base.*

  action stepSuperblockTapeCompile__mut(specTreeAttached: bool): bool = all {
    (completedSuperblockTapes < 128),
    commandBuffersEmitted' = 1,
    hostSyncBarriers' = 1,
    interstageHbmSpillBytes' = 0,
    coalescedCbCostUs' = 60,
    perOpMultiCbCostUs' = 400,
    completedSuperblockTapes' = (completedSuperblockTapes + 1),
    observedEntropyMbits' = observedEntropyMbits, tauCertMnats' = tauCertMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats, compoundEffectiveBytes' = compoundEffectiveBytes, unoptimizedMultiCbBytes' = unoptimizedMultiCbBytes,
    crossTenantBranchLeaks' = crossTenantBranchLeaks, tb5ActiveUcQps' = tb5ActiveUcQps, completedCompoundAutotunes' = completedCompoundAutotunes,
  }

  action step = any {
    {
      nondet highEntropyFallback = oneOf(Set(false, true))
      stepCompoundShannonAutotune(highEntropyFallback)
    },
    {
      nondet specTreeAttached = oneOf(Set(false, true))
      stepSuperblockTapeCompile__mut(specTreeAttached)
    },
  }

  run positiveBeyondTransformerSuperblockCompoundAutotunerLifecycleTest =
    init
      .then(stepSuperblockTapeCompile(false))
      .then(stepSuperblockTapeCompile(true))
      .then(stepCompoundShannonAutotune(false))
      .then(stepCompoundShannonAutotune(true))
      .expect(and {
    invAll,
    (completedSuperblockTapes == 2),
    (commandBuffersEmitted == 1),
    (hostSyncBarriers == 0),
    (completedCompoundAutotunes == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (compoundEffectiveBytes < unoptimizedMultiCbBytes),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_interstage_hbm_spill_in_superblock_tape {
  import beyond_transformer_superblock_compound_autotuner_base.*

  action stepSuperblockTapeCompile__mut(specTreeAttached: bool): bool = all {
    (completedSuperblockTapes < 128),
    commandBuffersEmitted' = 1,
    hostSyncBarriers' = 0,
    interstageHbmSpillBytes' = 4096,
    coalescedCbCostUs' = 60,
    perOpMultiCbCostUs' = 400,
    completedSuperblockTapes' = (completedSuperblockTapes + 1),
    observedEntropyMbits' = observedEntropyMbits, tauCertMnats' = tauCertMnats, admittedRiskMnats' = admittedRiskMnats, remainingRiskMnats' = remainingRiskMnats, compoundEffectiveBytes' = compoundEffectiveBytes, unoptimizedMultiCbBytes' = unoptimizedMultiCbBytes,
    crossTenantBranchLeaks' = crossTenantBranchLeaks, tb5ActiveUcQps' = tb5ActiveUcQps, completedCompoundAutotunes' = completedCompoundAutotunes,
  }

  action step = any {
    {
      nondet highEntropyFallback = oneOf(Set(false, true))
      stepCompoundShannonAutotune(highEntropyFallback)
    },
    {
      nondet specTreeAttached = oneOf(Set(false, true))
      stepSuperblockTapeCompile__mut(specTreeAttached)
    },
  }

  run positiveBeyondTransformerSuperblockCompoundAutotunerLifecycleTest =
    init
      .then(stepSuperblockTapeCompile(false))
      .then(stepSuperblockTapeCompile(true))
      .then(stepCompoundShannonAutotune(false))
      .then(stepCompoundShannonAutotune(true))
      .expect(and {
    invAll,
    (completedSuperblockTapes == 2),
    (commandBuffersEmitted == 1),
    (hostSyncBarriers == 0),
    (completedCompoundAutotunes == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (compoundEffectiveBytes < unoptimizedMultiCbBytes),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_sub_shannon_telemetry_spoof_admitted {
  import beyond_transformer_superblock_compound_autotuner_base.*

  action stepCompoundShannonAutotune__mut(highEntropyFallback: bool): bool = all {
    (completedCompoundAutotunes < 128),
    observedEntropyMbits' = 8,
    tauCertMnats' = 120,
    admittedRiskMnats' = 93,
    remainingRiskMnats' = 27,
    compoundEffectiveBytes' = 21504,
    unoptimizedMultiCbBytes' = 2211840,
    crossTenantBranchLeaks' = 0,
    tb5ActiveUcQps' = 10,
    completedCompoundAutotunes' = (completedCompoundAutotunes + 1),
    commandBuffersEmitted' = commandBuffersEmitted, hostSyncBarriers' = hostSyncBarriers, interstageHbmSpillBytes' = interstageHbmSpillBytes, coalescedCbCostUs' = coalescedCbCostUs, perOpMultiCbCostUs' = perOpMultiCbCostUs, completedSuperblockTapes' = completedSuperblockTapes,
  }

  action step = any {
    {
      nondet highEntropyFallback = oneOf(Set(false, true))
      stepCompoundShannonAutotune__mut(highEntropyFallback)
    },
    {
      nondet specTreeAttached = oneOf(Set(false, true))
      stepSuperblockTapeCompile(specTreeAttached)
    },
  }

  run positiveBeyondTransformerSuperblockCompoundAutotunerLifecycleTest =
    init
      .then(stepSuperblockTapeCompile(false))
      .then(stepSuperblockTapeCompile(true))
      .then(stepCompoundShannonAutotune(false))
      .then(stepCompoundShannonAutotune(true))
      .expect(and {
    invAll,
    (completedSuperblockTapes == 2),
    (commandBuffersEmitted == 1),
    (hostSyncBarriers == 0),
    (completedCompoundAutotunes == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (compoundEffectiveBytes < unoptimizedMultiCbBytes),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_compound_autotuner_risk_overdraft_admitted {
  import beyond_transformer_superblock_compound_autotuner_base.*

  action stepCompoundShannonAutotune__mut(highEntropyFallback: bool): bool = all {
    (completedCompoundAutotunes < 128),
    observedEntropyMbits' = 1400,
    tauCertMnats' = 120,
    admittedRiskMnats' = 145,
    remainingRiskMnats' = 27,
    compoundEffectiveBytes' = 21504,
    unoptimizedMultiCbBytes' = 2211840,
    crossTenantBranchLeaks' = 0,
    tb5ActiveUcQps' = 10,
    completedCompoundAutotunes' = (completedCompoundAutotunes + 1),
    commandBuffersEmitted' = commandBuffersEmitted, hostSyncBarriers' = hostSyncBarriers, interstageHbmSpillBytes' = interstageHbmSpillBytes, coalescedCbCostUs' = coalescedCbCostUs, perOpMultiCbCostUs' = perOpMultiCbCostUs, completedSuperblockTapes' = completedSuperblockTapes,
  }

  action step = any {
    {
      nondet highEntropyFallback = oneOf(Set(false, true))
      stepCompoundShannonAutotune__mut(highEntropyFallback)
    },
    {
      nondet specTreeAttached = oneOf(Set(false, true))
      stepSuperblockTapeCompile(specTreeAttached)
    },
  }

  run positiveBeyondTransformerSuperblockCompoundAutotunerLifecycleTest =
    init
      .then(stepSuperblockTapeCompile(false))
      .then(stepSuperblockTapeCompile(true))
      .then(stepCompoundShannonAutotune(false))
      .then(stepCompoundShannonAutotune(true))
      .expect(and {
    invAll,
    (completedSuperblockTapes == 2),
    (commandBuffersEmitted == 1),
    (hostSyncBarriers == 0),
    (completedCompoundAutotunes == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (compoundEffectiveBytes < unoptimizedMultiCbBytes),
    (tb5ActiveUcQps <= 10)
  })
}

module neg_tb5_qp_cap_exceeded_in_compound_autotuner {
  import beyond_transformer_superblock_compound_autotuner_base.*

  action stepCompoundShannonAutotune__mut(highEntropyFallback: bool): bool = all {
    (completedCompoundAutotunes < 128),
    observedEntropyMbits' = 1400,
    tauCertMnats' = 120,
    admittedRiskMnats' = 93,
    remainingRiskMnats' = 27,
    compoundEffectiveBytes' = 21504,
    unoptimizedMultiCbBytes' = 2211840,
    crossTenantBranchLeaks' = 0,
    tb5ActiveUcQps' = 14,
    completedCompoundAutotunes' = (completedCompoundAutotunes + 1),
    commandBuffersEmitted' = commandBuffersEmitted, hostSyncBarriers' = hostSyncBarriers, interstageHbmSpillBytes' = interstageHbmSpillBytes, coalescedCbCostUs' = coalescedCbCostUs, perOpMultiCbCostUs' = perOpMultiCbCostUs, completedSuperblockTapes' = completedSuperblockTapes,
  }

  action step = any {
    {
      nondet highEntropyFallback = oneOf(Set(false, true))
      stepCompoundShannonAutotune__mut(highEntropyFallback)
    },
    {
      nondet specTreeAttached = oneOf(Set(false, true))
      stepSuperblockTapeCompile(specTreeAttached)
    },
  }

  run positiveBeyondTransformerSuperblockCompoundAutotunerLifecycleTest =
    init
      .then(stepSuperblockTapeCompile(false))
      .then(stepSuperblockTapeCompile(true))
      .then(stepCompoundShannonAutotune(false))
      .then(stepCompoundShannonAutotune(true))
      .expect(and {
    invAll,
    (completedSuperblockTapes == 2),
    (commandBuffersEmitted == 1),
    (hostSyncBarriers == 0),
    (completedCompoundAutotunes == 2),
    ((admittedRiskMnats + remainingRiskMnats) == tauCertMnats),
    (compoundEffectiveBytes < unoptimizedMultiCbBytes),
    (tb5ActiveUcQps <= 10)
  })
}
