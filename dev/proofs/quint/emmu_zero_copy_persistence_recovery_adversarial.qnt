// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/EmmuZeroCopyPersistenceRecoverySpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for EMMU Zero-Copy Persistence Recovery.

module emmu_zero_copy_persistence_recovery_adversarial {
  import emmu_zero_copy_persistence_recovery_spec.* from "./emmu_zero_copy_persistence_recovery_spec"

  action faultHydrateCorruptedSlot: bool = all {
    not(slotAIntact),
    (slotAGen > 0),
    runtimeOnline' = true,
    slabReady' = true,
    activeGen' = slotAGen,
    activeEntryCount' = slotAEntries,
    liveSeal' = liveSeal, writeStage' = writeStage, stagingGen' = stagingGen, stagingSeal' = stagingSeal, stagingEntries' = stagingEntries, slotAGen' = slotAGen,
    slotAIntact' = slotAIntact, slotASeal' = slotASeal, slotAEntries' = slotAEntries, slotBGen' = slotBGen, slotBIntact' = slotBIntact, slotBSeal' = slotBSeal,
    slotBEntries' = slotBEntries, lastCommittedDurableGen' = lastCommittedDurableGen, corruptedAdmittedCount' = corruptedAdmittedCount, staleSealAdmittedCount' = staleSealAdmittedCount, unreadyReadViolations' = unreadyReadViolations, bitRotInjected' = bitRotInjected,
  }

  action faultHydrateStaleSeal: bool = all {
    (slotBSeal != liveSeal),
    (slotBGen > 0),
    runtimeOnline' = true,
    slabReady' = true,
    activeGen' = slotBGen,
    activeEntryCount' = slotBEntries,
    liveSeal' = liveSeal, writeStage' = writeStage, stagingGen' = stagingGen, stagingSeal' = stagingSeal, stagingEntries' = stagingEntries, slotAGen' = slotAGen,
    slotAIntact' = slotAIntact, slotASeal' = slotASeal, slotAEntries' = slotAEntries, slotBGen' = slotBGen, slotBIntact' = slotBIntact, slotBSeal' = slotBSeal,
    slotBEntries' = slotBEntries, lastCommittedDurableGen' = lastCommittedDurableGen, corruptedAdmittedCount' = corruptedAdmittedCount, staleSealAdmittedCount' = staleSealAdmittedCount, unreadyReadViolations' = unreadyReadViolations, bitRotInjected' = bitRotInjected,
  }

  action faultOfflineSlabReadyLeak: bool = all {
    not(runtimeOnline),
    slabReady' = true,
    runtimeOnline' = runtimeOnline, liveSeal' = liveSeal, activeGen' = activeGen, activeEntryCount' = activeEntryCount, writeStage' = writeStage, stagingGen' = stagingGen,
    stagingSeal' = stagingSeal, stagingEntries' = stagingEntries, slotAGen' = slotAGen, slotAIntact' = slotAIntact, slotASeal' = slotASeal, slotAEntries' = slotAEntries,
    slotBGen' = slotBGen, slotBIntact' = slotBIntact, slotBSeal' = slotBSeal, slotBEntries' = slotBEntries, lastCommittedDurableGen' = lastCommittedDurableGen, corruptedAdmittedCount' = corruptedAdmittedCount,
    staleSealAdmittedCount' = staleSealAdmittedCount, unreadyReadViolations' = unreadyReadViolations, bitRotInjected' = bitRotInjected,
  }

  action faultRollbackBelowDurableGen: bool = all {
    (lastCommittedDurableGen > 1),
    activeGen' = 1,
    activeEntryCount' = slotBEntries,
    runtimeOnline' = runtimeOnline, slabReady' = slabReady, liveSeal' = liveSeal, writeStage' = writeStage, stagingGen' = stagingGen, stagingSeal' = stagingSeal,
    stagingEntries' = stagingEntries, slotAGen' = slotAGen, slotAIntact' = slotAIntact, slotASeal' = slotASeal, slotAEntries' = slotAEntries, slotBGen' = slotBGen,
    slotBIntact' = slotBIntact, slotBSeal' = slotBSeal, slotBEntries' = slotBEntries, lastCommittedDurableGen' = lastCommittedDurableGen, corruptedAdmittedCount' = corruptedAdmittedCount, staleSealAdmittedCount' = staleSealAdmittedCount,
    unreadyReadViolations' = unreadyReadViolations, bitRotInjected' = bitRotInjected,
  }

  action faultStaleStagingGenCollision: bool = all {
    (slotBGen > 0),
    writeStage' = 1,
    stagingGen' = slotBGen,
    runtimeOnline' = runtimeOnline, slabReady' = slabReady, liveSeal' = liveSeal, activeGen' = activeGen, activeEntryCount' = activeEntryCount, stagingSeal' = stagingSeal,
    stagingEntries' = stagingEntries, slotAGen' = slotAGen, slotAIntact' = slotAIntact, slotASeal' = slotASeal, slotAEntries' = slotAEntries, slotBGen' = slotBGen,
    slotBIntact' = slotBIntact, slotBSeal' = slotBSeal, slotBEntries' = slotBEntries, lastCommittedDurableGen' = lastCommittedDurableGen, corruptedAdmittedCount' = corruptedAdmittedCount, staleSealAdmittedCount' = staleSealAdmittedCount,
    unreadyReadViolations' = unreadyReadViolations, bitRotInjected' = bitRotInjected,
  }

  run emmuPersistenceFullCrashBitRotSealRecoveryTest =
    init
      .then(stageWriteSlab(16))
      .then(fsyncSlab)
      .then(fsyncManifestTmp)
      .then(commitSuperblockAtomic)
      .then(stageWriteSlab(32))
      .then(fsyncSlab)
      .then(fsyncManifestTmp)
      .then(commitSuperblockAtomic)
      .then(crashProcess)
      .then(injectBitRotOnLatestSlot)
      .then(bootAndRecover)
      .then(foregroundReadL0)
      .then(crashProcess)
      .then(changeWorldSealOffline(2))
      .then(bootAndRecover)
      .expect(and {
    invAllSafety,
    (activeGen == 0),
    (activeEntryCount == 0),
    slabReady
  })

  run faultHydrateCorruptedSlotRefutedTest =
    init
      .then(stageWriteSlab(16))
      .then(fsyncSlab)
      .then(fsyncManifestTmp)
      .then(commitSuperblockAtomic)
      .then(stageWriteSlab(32))
      .then(fsyncSlab)
      .then(fsyncManifestTmp)
      .then(commitSuperblockAtomic)
      .then(crashProcess)
      .then(injectBitRotOnLatestSlot)
      .then(faultHydrateCorruptedSlot)
      .expect(not(invAllSafety))

  run faultHydrateStaleSealRefutedTest =
    init
      .then(stageWriteSlab(16))
      .then(fsyncSlab)
      .then(fsyncManifestTmp)
      .then(commitSuperblockAtomic)
      .then(crashProcess)
      .then(changeWorldSealOffline(2))
      .then(faultHydrateStaleSeal)
      .expect(not(invAllSafety))

  run faultOfflineSlabReadyLeakRefutedTest =
    init
      .then(crashProcess)
      .then(faultOfflineSlabReadyLeak)
      .expect(not(invAllSafety))

  run faultRollbackBelowDurableGenRefutedTest =
    init
      .then(stageWriteSlab(16))
      .then(fsyncSlab)
      .then(fsyncManifestTmp)
      .then(commitSuperblockAtomic)
      .then(stageWriteSlab(32))
      .then(fsyncSlab)
      .then(fsyncManifestTmp)
      .then(commitSuperblockAtomic)
      .then(faultRollbackBelowDurableGen)
      .expect(not(invAllSafety))

  run faultStaleStagingGenCollisionRefutedTest =
    init
      .then(stageWriteSlab(16))
      .then(fsyncSlab)
      .then(fsyncManifestTmp)
      .then(commitSuperblockAtomic)
      .then(faultStaleStagingGenCollision)
      .expect(not(invAllSafety))
}
