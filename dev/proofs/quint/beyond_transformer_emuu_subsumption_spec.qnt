// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerEmuuSubsumptionSpec.lean`.
// POO-unified EMUU-KV Zero-Pointer Columnar Subsumption & Non-Prefix Equivalence Suite (`RFC-0021`, `31.10`):
// Zero-Pointer Super32 Columnar Bursts, Epoch-Fenced Canonical Clause Reuse,
// Split-Merkle Delta-Cut Migration + 6 kernel-checked delta mutants.

module beyond_transformer_emuu_subsumption_base {
  var relativePhaseDriftFaults: int
  var crossEpochClauseAliasFaults: int
  var emuuEquivSlabs: int
  var radixDuplicatedSlabs: int
  var deltaMigrationBytes: int
  var fullShipMigrationBytes: int
  var interiorPointerFaults: int
  var tombstoneFragmentBytes: int
  var emuuCoalescedBursts: int
  var pointerScatterReads: int
  var completedDredReclaims: int

  action init = all {
    relativePhaseDriftFaults' = 0,
    crossEpochClauseAliasFaults' = 0,
    emuuEquivSlabs' = 32,
    radixDuplicatedSlabs' = 128,
    deltaMigrationBytes' = 81920,
    fullShipMigrationBytes' = 524288,
    interiorPointerFaults' = 0,
    tombstoneFragmentBytes' = 0,
    emuuCoalescedBursts' = 32,
    pointerScatterReads' = 128,
    completedDredReclaims' = 0,
  }

  action stepNonPrefixClauseAndDeltaMigrate(samePlasticityEpoch: bool): bool = all {
    (radixDuplicatedSlabs > 32),
    relativePhaseDriftFaults' = 0,
    crossEpochClauseAliasFaults' = 0,
    emuuEquivSlabs' = (if (samePlasticityEpoch) 32 else 48),
    radixDuplicatedSlabs' = 128,
    deltaMigrationBytes' = (if (samePlasticityEpoch) 65536 else 131072),
    fullShipMigrationBytes' = 524288,
    interiorPointerFaults' = interiorPointerFaults, tombstoneFragmentBytes' = tombstoneFragmentBytes, emuuCoalescedBursts' = emuuCoalescedBursts, pointerScatterReads' = pointerScatterReads, completedDredReclaims' = completedDredReclaims,
  }

  action stepEmuuZeroPointerDredMount(retractBranch: bool): bool = all {
    (completedDredReclaims < 128),
    interiorPointerFaults' = 0,
    tombstoneFragmentBytes' = 0,
    emuuCoalescedBursts' = (if (retractBranch) 24 else 32),
    pointerScatterReads' = (if (retractBranch) 112 else 128),
    completedDredReclaims' = (completedDredReclaims + 1),
    relativePhaseDriftFaults' = relativePhaseDriftFaults, crossEpochClauseAliasFaults' = crossEpochClauseAliasFaults, emuuEquivSlabs' = emuuEquivSlabs, radixDuplicatedSlabs' = radixDuplicatedSlabs, deltaMigrationBytes' = deltaMigrationBytes, fullShipMigrationBytes' = fullShipMigrationBytes,
  }

  action baseStep = any {
    {
      nondet samePlasticityEpoch = oneOf(Set(false, true))
      stepNonPrefixClauseAndDeltaMigrate(samePlasticityEpoch)
    },
    {
      nondet retractBranch = oneOf(Set(false, true))
      stepEmuuZeroPointerDredMount(retractBranch)
    },
  }

  val invEmuuNonPrefixEquivalenceAndDelta = and {
    (relativePhaseDriftFaults == 0),
    (crossEpochClauseAliasFaults == 0),
    (emuuEquivSlabs < radixDuplicatedSlabs),
    (deltaMigrationBytes < fullShipMigrationBytes)
  }
  val invEmuuZeroPointerSubsumption = and {
    (interiorPointerFaults == 0),
    (tombstoneFragmentBytes == 0),
    (emuuCoalescedBursts < pointerScatterReads),
    (completedDredReclaims >= 0)
  }

  val invAll = all {
    invEmuuNonPrefixEquivalenceAndDelta,
    invEmuuZeroPointerSubsumption,
  }
}

module beyond_transformer_emuu_subsumption_positive {
  import beyond_transformer_emuu_subsumption_base.*
  export beyond_transformer_emuu_subsumption_base.*

  action step = baseStep

  run positiveBeyondTransformerEmuuSubsumptionLifecycleTest =
    init
      .then(stepEmuuZeroPointerDredMount(false))
      .then(stepEmuuZeroPointerDredMount(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(false))
      .expect(and {
    invAll,
    (completedDredReclaims == 2),
    (interiorPointerFaults == 0),
    (tombstoneFragmentBytes == 0),
    (emuuCoalescedBursts == 24),
    (relativePhaseDriftFaults == 0),
    (crossEpochClauseAliasFaults == 0),
    (emuuEquivSlabs == 48),
    (deltaMigrationBytes == 131072)
  })
}

module neg_interior_pointer_scatter_leak {
  import beyond_transformer_emuu_subsumption_base.*

  action stepEmuuZeroPointerDredMount__mut(retractBranch: bool): bool = all {
    (completedDredReclaims < 128),
    interiorPointerFaults' = 1,
    tombstoneFragmentBytes' = 0,
    emuuCoalescedBursts' = (if (retractBranch) 24 else 32),
    pointerScatterReads' = (if (retractBranch) 112 else 128),
    completedDredReclaims' = (completedDredReclaims + 1),
    relativePhaseDriftFaults' = relativePhaseDriftFaults, crossEpochClauseAliasFaults' = crossEpochClauseAliasFaults, emuuEquivSlabs' = emuuEquivSlabs, radixDuplicatedSlabs' = radixDuplicatedSlabs, deltaMigrationBytes' = deltaMigrationBytes, fullShipMigrationBytes' = fullShipMigrationBytes,
  }

  action step = any {
    {
      nondet samePlasticityEpoch = oneOf(Set(false, true))
      stepNonPrefixClauseAndDeltaMigrate(samePlasticityEpoch)
    },
    {
      nondet retractBranch = oneOf(Set(false, true))
      stepEmuuZeroPointerDredMount__mut(retractBranch)
    },
  }

  run positiveBeyondTransformerEmuuSubsumptionLifecycleTest =
    init
      .then(stepEmuuZeroPointerDredMount(false))
      .then(stepEmuuZeroPointerDredMount(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(false))
      .expect(and {
    invAll,
    (completedDredReclaims == 2),
    (interiorPointerFaults == 0),
    (tombstoneFragmentBytes == 0),
    (emuuCoalescedBursts == 24),
    (relativePhaseDriftFaults == 0),
    (crossEpochClauseAliasFaults == 0),
    (emuuEquivSlabs == 48),
    (deltaMigrationBytes == 131072)
  })
}

module neg_retracted_tombstone_fragment_leak {
  import beyond_transformer_emuu_subsumption_base.*

  action stepEmuuZeroPointerDredMount__mut(retractBranch: bool): bool = all {
    (completedDredReclaims < 128),
    interiorPointerFaults' = 0,
    tombstoneFragmentBytes' = 16384,
    emuuCoalescedBursts' = (if (retractBranch) 24 else 32),
    pointerScatterReads' = (if (retractBranch) 112 else 128),
    completedDredReclaims' = (completedDredReclaims + 1),
    relativePhaseDriftFaults' = relativePhaseDriftFaults, crossEpochClauseAliasFaults' = crossEpochClauseAliasFaults, emuuEquivSlabs' = emuuEquivSlabs, radixDuplicatedSlabs' = radixDuplicatedSlabs, deltaMigrationBytes' = deltaMigrationBytes, fullShipMigrationBytes' = fullShipMigrationBytes,
  }

  action step = any {
    {
      nondet samePlasticityEpoch = oneOf(Set(false, true))
      stepNonPrefixClauseAndDeltaMigrate(samePlasticityEpoch)
    },
    {
      nondet retractBranch = oneOf(Set(false, true))
      stepEmuuZeroPointerDredMount__mut(retractBranch)
    },
  }

  run positiveBeyondTransformerEmuuSubsumptionLifecycleTest =
    init
      .then(stepEmuuZeroPointerDredMount(false))
      .then(stepEmuuZeroPointerDredMount(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(false))
      .expect(and {
    invAll,
    (completedDredReclaims == 2),
    (interiorPointerFaults == 0),
    (tombstoneFragmentBytes == 0),
    (emuuCoalescedBursts == 24),
    (relativePhaseDriftFaults == 0),
    (crossEpochClauseAliasFaults == 0),
    (emuuEquivSlabs == 48),
    (deltaMigrationBytes == 131072)
  })
}

module neg_uncoalesced_scatter_exceeds_pointer_reads {
  import beyond_transformer_emuu_subsumption_base.*

  action stepEmuuZeroPointerDredMount__mut(retractBranch: bool): bool = all {
    (completedDredReclaims < 128),
    interiorPointerFaults' = 0,
    tombstoneFragmentBytes' = 0,
    emuuCoalescedBursts' = 256,
    pointerScatterReads' = (if (retractBranch) 112 else 128),
    completedDredReclaims' = (completedDredReclaims + 1),
    relativePhaseDriftFaults' = relativePhaseDriftFaults, crossEpochClauseAliasFaults' = crossEpochClauseAliasFaults, emuuEquivSlabs' = emuuEquivSlabs, radixDuplicatedSlabs' = radixDuplicatedSlabs, deltaMigrationBytes' = deltaMigrationBytes, fullShipMigrationBytes' = fullShipMigrationBytes,
  }

  action step = any {
    {
      nondet samePlasticityEpoch = oneOf(Set(false, true))
      stepNonPrefixClauseAndDeltaMigrate(samePlasticityEpoch)
    },
    {
      nondet retractBranch = oneOf(Set(false, true))
      stepEmuuZeroPointerDredMount__mut(retractBranch)
    },
  }

  run positiveBeyondTransformerEmuuSubsumptionLifecycleTest =
    init
      .then(stepEmuuZeroPointerDredMount(false))
      .then(stepEmuuZeroPointerDredMount(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(false))
      .expect(and {
    invAll,
    (completedDredReclaims == 2),
    (interiorPointerFaults == 0),
    (tombstoneFragmentBytes == 0),
    (emuuCoalescedBursts == 24),
    (relativePhaseDriftFaults == 0),
    (crossEpochClauseAliasFaults == 0),
    (emuuEquivSlabs == 48),
    (deltaMigrationBytes == 131072)
  })
}

module neg_naive_post_rope_relative_phase_drift {
  import beyond_transformer_emuu_subsumption_base.*

  action stepNonPrefixClauseAndDeltaMigrate__mut(samePlasticityEpoch: bool): bool = all {
    (radixDuplicatedSlabs > 32),
    relativePhaseDriftFaults' = 1,
    crossEpochClauseAliasFaults' = 0,
    emuuEquivSlabs' = (if (samePlasticityEpoch) 32 else 48),
    radixDuplicatedSlabs' = 128,
    deltaMigrationBytes' = (if (samePlasticityEpoch) 65536 else 131072),
    fullShipMigrationBytes' = 524288,
    interiorPointerFaults' = interiorPointerFaults, tombstoneFragmentBytes' = tombstoneFragmentBytes, emuuCoalescedBursts' = emuuCoalescedBursts, pointerScatterReads' = pointerScatterReads, completedDredReclaims' = completedDredReclaims,
  }

  action step = any {
    {
      nondet samePlasticityEpoch = oneOf(Set(false, true))
      stepNonPrefixClauseAndDeltaMigrate__mut(samePlasticityEpoch)
    },
    {
      nondet retractBranch = oneOf(Set(false, true))
      stepEmuuZeroPointerDredMount(retractBranch)
    },
  }

  run positiveBeyondTransformerEmuuSubsumptionLifecycleTest =
    init
      .then(stepEmuuZeroPointerDredMount(false))
      .then(stepEmuuZeroPointerDredMount(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(false))
      .expect(and {
    invAll,
    (completedDredReclaims == 2),
    (interiorPointerFaults == 0),
    (tombstoneFragmentBytes == 0),
    (emuuCoalescedBursts == 24),
    (relativePhaseDriftFaults == 0),
    (crossEpochClauseAliasFaults == 0),
    (emuuEquivSlabs == 48),
    (deltaMigrationBytes == 131072)
  })
}

module neg_cross_epoch_canonical_clause_alias {
  import beyond_transformer_emuu_subsumption_base.*

  action stepNonPrefixClauseAndDeltaMigrate__mut(samePlasticityEpoch: bool): bool = all {
    (radixDuplicatedSlabs > 32),
    relativePhaseDriftFaults' = 0,
    crossEpochClauseAliasFaults' = 1,
    emuuEquivSlabs' = (if (samePlasticityEpoch) 32 else 48),
    radixDuplicatedSlabs' = 128,
    deltaMigrationBytes' = (if (samePlasticityEpoch) 65536 else 131072),
    fullShipMigrationBytes' = 524288,
    interiorPointerFaults' = interiorPointerFaults, tombstoneFragmentBytes' = tombstoneFragmentBytes, emuuCoalescedBursts' = emuuCoalescedBursts, pointerScatterReads' = pointerScatterReads, completedDredReclaims' = completedDredReclaims,
  }

  action step = any {
    {
      nondet samePlasticityEpoch = oneOf(Set(false, true))
      stepNonPrefixClauseAndDeltaMigrate__mut(samePlasticityEpoch)
    },
    {
      nondet retractBranch = oneOf(Set(false, true))
      stepEmuuZeroPointerDredMount(retractBranch)
    },
  }

  run positiveBeyondTransformerEmuuSubsumptionLifecycleTest =
    init
      .then(stepEmuuZeroPointerDredMount(false))
      .then(stepEmuuZeroPointerDredMount(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(false))
      .expect(and {
    invAll,
    (completedDredReclaims == 2),
    (interiorPointerFaults == 0),
    (tombstoneFragmentBytes == 0),
    (emuuCoalescedBursts == 24),
    (relativePhaseDriftFaults == 0),
    (crossEpochClauseAliasFaults == 0),
    (emuuEquivSlabs == 48),
    (deltaMigrationBytes == 131072)
  })
}

module neg_monolithic_full_ship_migration_regression {
  import beyond_transformer_emuu_subsumption_base.*

  action stepNonPrefixClauseAndDeltaMigrate__mut(samePlasticityEpoch: bool): bool = all {
    (radixDuplicatedSlabs > 32),
    relativePhaseDriftFaults' = 0,
    crossEpochClauseAliasFaults' = 0,
    emuuEquivSlabs' = (if (samePlasticityEpoch) 32 else 48),
    radixDuplicatedSlabs' = 128,
    deltaMigrationBytes' = 524288,
    fullShipMigrationBytes' = 524288,
    interiorPointerFaults' = interiorPointerFaults, tombstoneFragmentBytes' = tombstoneFragmentBytes, emuuCoalescedBursts' = emuuCoalescedBursts, pointerScatterReads' = pointerScatterReads, completedDredReclaims' = completedDredReclaims,
  }

  action step = any {
    {
      nondet samePlasticityEpoch = oneOf(Set(false, true))
      stepNonPrefixClauseAndDeltaMigrate__mut(samePlasticityEpoch)
    },
    {
      nondet retractBranch = oneOf(Set(false, true))
      stepEmuuZeroPointerDredMount(retractBranch)
    },
  }

  run positiveBeyondTransformerEmuuSubsumptionLifecycleTest =
    init
      .then(stepEmuuZeroPointerDredMount(false))
      .then(stepEmuuZeroPointerDredMount(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(true))
      .then(stepNonPrefixClauseAndDeltaMigrate(false))
      .expect(and {
    invAll,
    (completedDredReclaims == 2),
    (interiorPointerFaults == 0),
    (tombstoneFragmentBytes == 0),
    (emuuCoalescedBursts == 24),
    (relativePhaseDriftFaults == 0),
    (crossEpochClauseAliasFaults == 0),
    (emuuEquivSlabs == 48),
    (deltaMigrationBytes == 131072)
  })
}
