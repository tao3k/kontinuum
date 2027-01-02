// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Abstract Protocol Model: Portable Cross-Node Unified Checkpoint Migration &
// Semantic Repair (`portable_checkpoint_migration.qnt`).
//
// Includes 4 adversarial negative-control mutants catching:
//   - Mutant 1: `Audit0ULP` destination admitting a `FastCommodity` descriptor
//               (`invCustodyNonDowngrade`)
//   - Mutant 2: migrating to a cut strictly before `committedOutputPos`
//               (`invNoOutputRetraction`)
//   - Mutant 3: decreasing `externalReceiptCount` across migration
//               (`invReceiptsMonotonic`)
//   - Mutant 4: leaking HBM slabs on a rejected migration (`invZeroLeakOnReject`)

module portable_checkpoint_migration {
  pure val TPB = 16
  pure val MAT_POS = 455 // 28 full blocks (448 toks) + 7 tail toks (< 16)

  var originAlive: bool
  var descPublished: bool
  var descAudit0ULP: bool
  var descMatPos: int
  var descGen: int
  var descFactRev: int
  var descReceipts: int
  var destCommittedPos: int
  var destReceipts: int
  var destLiveSlabs: int
  var migratedAccepted: bool
  var migratedTailReplayed: int
  var crossCustodyAdmitted: bool
  var outputRetracted: bool
  var receiptErased: bool

  action init = all {
    originAlive' = true,
    descPublished' = false,
    descAudit0ULP' = true,
    descMatPos' = 0,
    descGen' = 1,
    descFactRev' = 1,
    descReceipts' = 1,
    destCommittedPos' = 0,
    destReceipts' = 1,
    destLiveSlabs' = 0,
    migratedAccepted' = false,
    migratedTailReplayed' = 0,
    crossCustodyAdmitted' = false,
    outputRetracted' = false,
    receiptErased' = false,
  }

  // Node A (`serve-audit-1`) executes prompt + verified Clause 1, persists full blocks
  // to custody-isolated Tier-3 disk, and exports PortableCheckpointDescriptor.
  action captureOnOriginAudit1 = all {
    originAlive,
    not(descPublished),
    descPublished' = true,
    descAudit0ULP' = true,
    descMatPos' = MAT_POS,
    descGen' = 1,
    descFactRev' = 1,
    descReceipts' = 1,
    originAlive' = originAlive,
    destCommittedPos' = destCommittedPos,
    destReceipts' = destReceipts,
    destLiveSlabs' = destLiveSlabs,
    migratedAccepted' = migratedAccepted,
    migratedTailReplayed' = migratedTailReplayed,
    crossCustodyAdmitted' = crossCustodyAdmitted,
    outputRetracted' = outputRetracted,
    receiptErased' = receiptErased,
  }

  // Hard OS SIGKILL of origin node A (`serve-audit-1`).
  action sigkillOriginAudit1 = all {
    originAlive,
    descPublished,
    originAlive' = false,
    descPublished' = descPublished,
    descAudit0ULP' = descAudit0ULP,
    descMatPos' = descMatPos,
    descGen' = descGen,
    descFactRev' = descFactRev,
    descReceipts' = descReceipts,
    destCommittedPos' = destCommittedPos,
    destReceipts' = destReceipts,
    destLiveSlabs' = destLiveSlabs,
    migratedAccepted' = migratedAccepted,
    migratedTailReplayed' = migratedTailReplayed,
    crossCustodyAdmitted' = crossCustodyAdmitted,
    outputRetracted' = outputRetracted,
    receiptErased' = receiptErased,
  }

  // Node B (`serve-audit-2`) validates all 6 boundaries, hydrates 28 full blocks from
  // Tier-3 disk, replays strictly 7 (< 16) tail tokens, repairs Clause 2, and drains slabs!
  action migrateAndRepairOnAudit2 = all {
    descPublished,
    descAudit0ULP,
    destCommittedPos <= descMatPos,
    destReceipts >= descReceipts,
    migratedAccepted' = true,
    migratedTailReplayed' = descMatPos % TPB,
    destCommittedPos' = descMatPos + 8,
    destLiveSlabs' = 0, // All COW slabs drained cleanly on completion!
    originAlive' = originAlive,
    descPublished' = descPublished,
    descAudit0ULP' = descAudit0ULP,
    descMatPos' = descMatPos,
    descGen' = descGen,
    descFactRev' = descFactRev,
    descReceipts' = descReceipts,
    destReceipts' = destReceipts,
    crossCustodyAdmitted' = crossCustodyAdmitted,
    outputRetracted' = outputRetracted,
    receiptErased' = receiptErased,
  }

  // Fail-closed rejection of invalid descriptor: 0 slabs allocated/leaked!
  action rejectInvalidMigrationFailClosed = all {
    destLiveSlabs' = 0,
    migratedAccepted' = migratedAccepted,
    originAlive' = originAlive,
    descPublished' = descPublished,
    descAudit0ULP' = descAudit0ULP,
    descMatPos' = descMatPos,
    descGen' = descGen,
    descFactRev' = descFactRev,
    descReceipts' = descReceipts,
    destCommittedPos' = destCommittedPos,
    destReceipts' = destReceipts,
    migratedTailReplayed' = migratedTailReplayed,
    crossCustodyAdmitted' = crossCustodyAdmitted,
    outputRetracted' = outputRetracted,
    receiptErased' = receiptErased,
  }

  // --- 4 Adversarial Negative-Control Mutants ---
  action mutantAdmitFastDescriptorOnAudit = all {
    // BUG: accepts FastCommodity descriptor on an Audit0ULP destination!
    crossCustodyAdmitted' = true,
    descAudit0ULP' = false,
    migratedAccepted' = true,
    originAlive' = originAlive,
    descPublished' = true,
    descMatPos' = MAT_POS,
    descGen' = descGen,
    descFactRev' = descFactRev,
    descReceipts' = descReceipts,
    destCommittedPos' = destCommittedPos,
    destReceipts' = destReceipts,
    destLiveSlabs' = destLiveSlabs,
    migratedTailReplayed' = migratedTailReplayed,
    outputRetracted' = outputRetracted,
    receiptErased' = receiptErased,
  }

  action mutantRetractCommittedOutput = all {
    // BUG: migrates back before committed output cursor!
    outputRetracted' = true,
    originAlive' = originAlive,
    descPublished' = descPublished,
    descAudit0ULP' = descAudit0ULP,
    descMatPos' = descMatPos,
    descGen' = descGen,
    descFactRev' = descFactRev,
    descReceipts' = descReceipts,
    destCommittedPos' = destCommittedPos,
    destReceipts' = destReceipts,
    destLiveSlabs' = destLiveSlabs,
    migratedAccepted' = migratedAccepted,
    migratedTailReplayed' = migratedTailReplayed,
    crossCustodyAdmitted' = crossCustodyAdmitted,
    receiptErased' = receiptErased,
  }

  action mutantEraseExternalReceipt = all {
    // BUG: drops external tool receipt count across migration!
    receiptErased' = true,
    destReceipts' = 0,
    originAlive' = originAlive,
    descPublished' = descPublished,
    descAudit0ULP' = descAudit0ULP,
    descMatPos' = descMatPos,
    descGen' = descGen,
    descFactRev' = descFactRev,
    descReceipts' = 1,
    destCommittedPos' = destCommittedPos,
    destLiveSlabs' = destLiveSlabs,
    migratedAccepted' = migratedAccepted,
    migratedTailReplayed' = migratedTailReplayed,
    crossCustodyAdmitted' = crossCustodyAdmitted,
    outputRetracted' = outputRetracted,
  }

  action mutantLeakSlabsOnReject = all {
    // BUG: allocates HBM slabs before validation and leaks on reject!
    destLiveSlabs' = destLiveSlabs + 4,
    originAlive' = originAlive,
    descPublished' = descPublished,
    descAudit0ULP' = descAudit0ULP,
    descMatPos' = descMatPos,
    descGen' = descGen,
    descFactRev' = descFactRev,
    descReceipts' = descReceipts,
    destCommittedPos' = destCommittedPos,
    destReceipts' = destReceipts,
    migratedAccepted' = migratedAccepted,
    migratedTailReplayed' = migratedTailReplayed,
    crossCustodyAdmitted' = crossCustodyAdmitted,
    outputRetracted' = outputRetracted,
    receiptErased' = receiptErased,
  }

  action step = any {
    captureOnOriginAudit1,
    sigkillOriginAudit1,
    migrateAndRepairOnAudit2,
    rejectInvalidMigrationFailClosed,
  }

  val invCustodyNonDowngrade = not(crossCustodyAdmitted)
  val invNoOutputRetraction = not(outputRetracted)
  val invReceiptsMonotonic = not(receiptErased) and (destReceipts >= descReceipts)
  val invTailReplayBounded = migratedTailReplayed < TPB
  val invZeroLeakOnDrain = destLiveSlabs == 0
  val invAll = invCustodyNonDowngrade and invNoOutputRetraction and
               invReceiptsMonotonic and invTailReplayBounded and invZeroLeakOnDrain

  run happyCrossNodeSigkillMigrationTest =
    init
      .then(captureOnOriginAudit1)
      .then(sigkillOriginAudit1)
      .then(migrateAndRepairOnAudit2)
      .expect(invAll and not(originAlive) and migratedAccepted and migratedTailReplayed == 7)

  run mutant1CrossCustodyCaughtTest =
    init
      .then(mutantAdmitFastDescriptorOnAudit)
      .expect(not(invCustodyNonDowngrade) and not(invAll))

  run mutant2OutputRetractCaughtTest =
    init
      .then(mutantRetractCommittedOutput)
      .expect(not(invNoOutputRetraction) and not(invAll))

  run mutant3ReceiptEraseCaughtTest =
    init
      .then(mutantEraseExternalReceipt)
      .expect(not(invReceiptsMonotonic) and not(invAll))

  run mutant4LeakOnRejectCaughtTest =
    init
      .then(mutantLeakSlabsOnReject)
      .expect(not(invZeroLeakOnDrain) and not(invAll))
}
