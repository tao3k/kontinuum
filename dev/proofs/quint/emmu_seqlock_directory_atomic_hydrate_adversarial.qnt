// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/EmmuSeqlockHydrateSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for EMMU Seqlock Atomic Hydrate.

module emmu_seqlock_directory_atomic_hydrate_adversarial {
  import emmu_seqlock_directory_atomic_hydrate_spec.* from "./emmu_seqlock_directory_atomic_hydrate_spec"

  action bugSeqlockSkipOddGuard: bool = all {
    dirWriterActive,
    tornReads' = (tornReads + 1),
    cells' = cells, dirKeys' = dirKeys, dirSlots' = dirSlots, dirSeq' = dirSeq, dirWriterActive' = dirWriterActive, dirCount' = dirCount,
    activeBytes' = activeBytes, slabGen' = slabGen, dirGen' = dirGen, doubleGraduations' = doubleGraduations, ghostL2Bypasses' = ghostL2Bypasses,
  }

  action bugRevokeLeavesGhostKey: bool = all {
    cells.get(0).live,
    cells' = cells.set(0, emptyCell),
    ghostL2Bypasses' = (ghostL2Bypasses + 1),
    dirKeys' = dirKeys, dirSlots' = dirSlots, dirSeq' = dirSeq, dirWriterActive' = dirWriterActive, dirCount' = dirCount, activeBytes' = activeBytes,
    slabGen' = slabGen, dirGen' = dirGen, tornReads' = tornReads, doubleGraduations' = doubleGraduations,
  }

  action bugDoubleGraduationInCycle: bool = all {
    cells.get(0).live,
    doubleGraduations' = (doubleGraduations + 1),
    cells' = cells, dirKeys' = dirKeys, dirSlots' = dirSlots, dirSeq' = dirSeq, dirWriterActive' = dirWriterActive, dirCount' = dirCount,
    activeBytes' = activeBytes, slabGen' = slabGen, dirGen' = dirGen, tornReads' = tornReads, ghostL2Bypasses' = ghostL2Bypasses,
  }

  action bugActiveBytesDrift: bool = all {
    (dirCount > 0),
    activeBytes' = (activeBytes + 64),
    cells' = cells, dirKeys' = dirKeys, dirSlots' = dirSlots, dirSeq' = dirSeq, dirWriterActive' = dirWriterActive, dirCount' = dirCount,
    slabGen' = slabGen, dirGen' = dirGen, tornReads' = tornReads, doubleGraduations' = doubleGraduations, ghostL2Bypasses' = ghostL2Bypasses,
  }

  run posAtomicHydrateAndBackwardShiftRegressionTest =
    init
      .then(installWithDir(0, 1, true))
      .then(installWithDir(1, 9, false))
      .then(confirmHitAtomic(0))
      .then(confirmHitAtomic(0))
      .then(confirmHitAtomic(0))
      .then(hydrateBegin)
      .then(translateProbe(1))
      .then(hydrateCommit(3, 11))
      .then(translateProbe(3))
      .then(translateProbe(11))
      .expect(and {
    invAll,
    not(dirWriterActive),
    (slabGen == dirGen),
    (tornReads == 0),
    (activeBytes == (dirCount * 128))
  })

  run negSeqlockSkipOddGuardCaughtTest =
    init
      .then(hydrateBegin)
      .then(bugSeqlockSkipOddGuard)
      .expect(not(invAll))

  run negRevokeLeavesGhostKeyCaughtTest =
    init
      .then(installWithDir(0, 1, false))
      .then(bugRevokeLeavesGhostKey)
      .expect(not(invAll))

  run negDoubleGraduationCaughtTest =
    init
      .then(installWithDir(0, 1, false))
      .then(bugDoubleGraduationInCycle)
      .expect(not(invAll))

  run negActiveBytesDriftCaughtTest =
    init
      .then(installWithDir(0, 1, false))
      .then(bugActiveBytesDrift)
      .expect(not(invAll))
}
