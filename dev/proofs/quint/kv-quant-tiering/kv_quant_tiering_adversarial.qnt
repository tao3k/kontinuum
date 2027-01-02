// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Mutants (5/5) for Quint Spec #24 (`kv_quant_tiering`).

module kv_quant_tiering_adversarial {
  import kv_quant_tiering.* from "./kv_quant_tiering"

  // Mutant 1: Admitting Q8_0 KV with head_dim = 48 (not divisible by 32) breaks invHeadDimDivisible32FailClosed.
  action buggyAdmitMisalignedQ8: bool = all {
    modelHeadDim' = 48,
    modelKvDtype' = 6,
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqSlabs' = seqSlabs,
    seqTier' = seqTier,
    slabRef' = slabRef,
    slabKvDtype' = slabKvDtype,
    dramSlotRef' = dramSlotRef,
    aliasViolations' = aliasViolations,
    alignViolations' = alignViolations + 1,
  }

  // Mutant 2: Forking an FP16 sequence onto a Q8_0 slab aliases mismatched precisions.
  action buggyCrossDtypeFork(parent: int, child: int): bool = all {
    seqActive.get(parent),
    not(seqActive.get(child)),
    seqActive' = seqActive.set(child, true),
    seqKvDtype' = seqKvDtype.set(child, 1), // FP16 child pointing at Q8_0 slab!
    seqSlabs' = seqSlabs.set(child, seqSlabs.get(parent)),
    seqTier' = seqTier.set(child, "hbm"),
    slabRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(parent).contains(b)) slabRef.get(b) + 1 else slabRef.get(b)
    ),
    slabKvDtype' = slabKvDtype,
    dramSlotRef' = dramSlotRef,
    modelKvDtype' = modelKvDtype,
    modelHeadDim' = modelHeadDim,
    aliasViolations' = aliasViolations + 1,
    alignViolations' = alignViolations,
  }

  // Mutant 3: Offload to DRAM forgets to decrement HBM slabRef -> breaks invExactTwoTierRefcountConservation.
  action buggyOffloadLeaksHbmRef(s: int): bool = all {
    seqActive.get(s),
    seqTier.get(s) == "hbm",
    seqTier' = seqTier.set(s, "dram"),
    slabRef' = slabRef, // BUG: missing decrement!
    dramSlotRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(s).contains(b)) dramSlotRef.get(b) + 1 else dramSlotRef.get(b)
    ),
    slabKvDtype' = slabKvDtype,
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqSlabs' = seqSlabs,
    modelKvDtype' = modelKvDtype,
    modelHeadDim' = modelHeadDim,
    aliasViolations' = aliasViolations,
    alignViolations' = alignViolations,
  }

  // Mutant 4: Release forgets to clear DRAM ref -> breaks invZeroLeakOnDrain.
  action buggyReleaseLeaksDram(s: int): bool = all {
    seqActive.get(s),
    seqTier.get(s) == "dram",
    seqActive' = seqActive.set(s, false),
    seqSlabs' = seqSlabs.set(s, Set()),
    seqTier' = seqTier.set(s, "none"),
    seqKvDtype' = seqKvDtype,
    slabRef' = slabRef,
    dramSlotRef' = dramSlotRef, // BUG: leaked DRAM slot!
    slabKvDtype' = slabKvDtype,
    modelKvDtype' = modelKvDtype,
    modelHeadDim' = modelHeadDim,
    aliasViolations' = aliasViolations,
    alignViolations' = alignViolations,
  }

  // Mutant 5: Restore overwrites slabKvDtype tag with wrong precision while active.
  action buggyRestoreCorruptsTag(s: int): bool = all {
    seqActive.get(s),
    seqTier.get(s) == "dram",
    seqTier' = seqTier.set(s, "hbm"),
    slabRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(s).contains(b)) slabRef.get(b) + 1 else slabRef.get(b)
    ),
    dramSlotRef' = SLABS.mapBy(b =>
      if (seqSlabs.get(s).contains(b)) dramSlotRef.get(b) - 1 else dramSlotRef.get(b)
    ),
    slabKvDtype' = SLABS.mapBy(b =>
      if (seqSlabs.get(s).contains(b)) 0 else slabKvDtype.get(b)
    ),
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqSlabs' = seqSlabs,
    modelKvDtype' = modelKvDtype,
    modelHeadDim' = modelHeadDim,
    aliasViolations' = aliasViolations,
    alignViolations' = alignViolations,
  }

  run cleanQ8LifecycleTest =
    init
      .then(allocSeqSlab(1, 1))
      .then(cowForkSeq(1, 2))
      .then(offloadToDram(1))
      .then(restoreFromDram(1))
      .then(releaseSeq(1))
      .then(releaseSeq(2))
      .then(reconfigureModelKv(128, 1))
      .expect(invAll)

  run mutant1MisalignedHeadDimCaughtTest =
    init
      .then(buggyAdmitMisalignedQ8)
      .expect(not(invHeadDimDivisible32FailClosed))

  run mutant2CrossDtypeAliasCaughtTest =
    init
      .then(allocSeqSlab(1, 1))
      .then(buggyCrossDtypeFork(1, 2))
      .expect(not(invNoCrossDtypeKvAlias))

  run mutant3OffloadHbmLeakCaughtTest =
    init
      .then(allocSeqSlab(1, 1))
      .then(buggyOffloadLeaksHbmRef(1))
      .expect(not(invExactTwoTierRefcountConservation))

  run mutant4DramDrainLeakCaughtTest =
    init
      .then(allocSeqSlab(1, 1))
      .then(offloadToDram(1))
      .then(buggyReleaseLeaksDram(1))
      .expect(not(invZeroLeakOnDrain))

  run mutant5RestoreTagCorruptCaughtTest =
    init
      .then(allocSeqSlab(1, 1))
      .then(offloadToDram(1))
      .then(buggyRestoreCorruptsTag(1))
      .expect(not(invNoCrossDtypeKvAlias))
}
