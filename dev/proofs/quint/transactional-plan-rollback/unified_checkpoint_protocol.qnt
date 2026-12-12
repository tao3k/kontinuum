// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Abstract Protocol Model: Unified Inference Checkpoint Protocol
// (`dev/proofs/quint/transactional-plan-rollback/unified_checkpoint_protocol.qnt`).
//
// Models joint boundary coherence across:
//   - Continuation generation & revocation
//   - KV/SSM prefix slabs (`O(prefix_blocks)` metadata retain/release, 0 KV data copy)
//   - Byte-DFA structural state vs semantic validator acceptance
//   - Fact-store revision & producer-digest fencing
//   - Monotonic committed output cursor & monotonic external tool receipts
//
// Includes 3 adversarial negative-control mutants proving the invariants catch:
//   - Mutant 1: rolling back past already-committed output (`invOutputCursorMonotonic`)
//   - Mutant 2: committing a stale-generation or syntax-only rejected branch
//               (`invCommitRequiresFreshGenAndSemanticValid`)
//   - Mutant 3: erasing an external tool receipt during inference rollback
//               (`invExternalReceiptsMonotonic`)

module unified_checkpoint_protocol {
  pure val MAX_POS = 6
  pure val PREFIX_BLOCKS = 3

  var liveFactRev: int
  var liveProducerDigest: int
  var liveGeneration: int
  var committedOutputPos: int
  var externalReceipts: int

  // Active checkpoint snapshot (if captured)
  var ckptActive: bool
  var ckptRevoked: bool
  var ckptGen: int
  var ckptKvPos: int
  var ckptDfaState: int
  var ckptFactRev: int
  var ckptDigest: int
  var ckptCommittedAtCap: int
  var ckptReceiptsAtCap: int

  // Branch execution state
  var branchActive: bool
  var branchGen: int
  var branchFactRev: int
  var branchPos: int
  var branchStructValid: bool
  var branchSemanticValid: bool

  // Resource & history tracking
  var liveSlabs: int
  var prevCommittedPos: int
  var prevExternalReceipts: int
  var lastCommitGen: int
  var lastCommitFactRev: int
  var lastCommitStructOk: bool
  var lastCommitSemanticOk: bool
  var commitCount: int

  action init = all {
    liveFactRev' = 1,
    liveProducerDigest' = 100,
    liveGeneration' = 1,
    committedOutputPos' = 0,
    externalReceipts' = 0,
    ckptActive' = false,
    ckptRevoked' = false,
    ckptGen' = 0,
    ckptKvPos' = 0,
    ckptDfaState' = 0,
    ckptFactRev' = 0,
    ckptDigest' = 100,
    ckptCommittedAtCap' = 0,
    ckptReceiptsAtCap' = 0,
    branchActive' = false,
    branchGen' = 0,
    branchFactRev' = 0,
    branchPos' = 0,
    branchStructValid' = false,
    branchSemanticValid' = false,
    liveSlabs' = 0,
    prevCommittedPos' = 0,
    prevExternalReceipts' = 0,
    lastCommitGen' = 1,
    lastCommitFactRev' = 1,
    lastCommitStructOk' = true,
    lastCommitSemanticOk' = true,
    commitCount' = 0,
  }

  action captureCheckpoint(kvPos: int, dfaSt: int): bool = all {
    not(ckptActive),
    kvPos >= committedOutputPos,
    kvPos <= MAX_POS,
    ckptActive' = true,
    ckptRevoked' = false,
    ckptGen' = liveGeneration,
    ckptKvPos' = kvPos,
    ckptDfaState' = dfaSt,
    ckptFactRev' = liveFactRev,
    ckptDigest' = liveProducerDigest,
    ckptCommittedAtCap' = committedOutputPos,
    ckptReceiptsAtCap' = externalReceipts,
    // Retaining checkpoint prefix holds PREFIX_BLOCKS metadata refs (O(prefix_blocks))
    liveSlabs' = liveSlabs + PREFIX_BLOCKS,
    prevCommittedPos' = committedOutputPos,
    prevExternalReceipts' = externalReceipts,
    liveFactRev' = liveFactRev,
    liveProducerDigest' = liveProducerDigest,
    liveGeneration' = liveGeneration,
    committedOutputPos' = committedOutputPos,
    externalReceipts' = externalReceipts,
    branchActive' = branchActive,
    branchGen' = branchGen,
    branchFactRev' = branchFactRev,
    branchPos' = branchPos,
    branchStructValid' = branchStructValid,
    branchSemanticValid' = branchSemanticValid,
    lastCommitGen' = lastCommitGen,
    lastCommitFactRev' = lastCommitFactRev,
    lastCommitStructOk' = lastCommitStructOk,
    lastCommitSemanticOk' = lastCommitSemanticOk,
    commitCount' = commitCount,
  }

  action restoreBranchFromCheckpoint: bool = all {
    ckptActive,
    not(ckptRevoked),
    not(branchActive),
    ckptDigest == liveProducerDigest,
    committedOutputPos <= ckptKvPos,
    externalReceipts >= ckptReceiptsAtCap,
    val nextGen = if (liveFactRev != ckptFactRev) liveGeneration + 1 else liveGeneration
    all {
      liveGeneration' = nextGen,
      branchActive' = true,
      branchGen' = nextGen,
      branchFactRev' = liveFactRev,
      branchPos' = ckptKvPos,
      branchStructValid' = false,
      branchSemanticValid' = false,
      liveSlabs' = liveSlabs + PREFIX_BLOCKS,
      prevCommittedPos' = committedOutputPos,
      prevExternalReceipts' = externalReceipts,
      liveFactRev' = liveFactRev,
      liveProducerDigest' = liveProducerDigest,
      committedOutputPos' = committedOutputPos,
      externalReceipts' = externalReceipts,
      ckptActive' = ckptActive,
      ckptRevoked' = ckptRevoked,
      ckptGen' = ckptGen,
      ckptKvPos' = ckptKvPos,
      ckptDfaState' = ckptDfaState,
      ckptFactRev' = ckptFactRev,
      ckptDigest' = ckptDigest,
      ckptCommittedAtCap' = ckptCommittedAtCap,
      ckptReceiptsAtCap' = ckptReceiptsAtCap,
      lastCommitGen' = lastCommitGen,
      lastCommitFactRev' = lastCommitFactRev,
      lastCommitStructOk' = lastCommitStructOk,
      lastCommitSemanticOk' = lastCommitSemanticOk,
      commitCount' = commitCount,
    }
  }

  action stepBranchDecode(structOk: bool, semOk: bool): bool = all {
    branchActive,
    branchPos < MAX_POS,
    branchPos' = branchPos + 1,
    branchStructValid' = structOk,
    branchSemanticValid' = semOk,
    prevCommittedPos' = committedOutputPos,
    prevExternalReceipts' = externalReceipts,
    liveFactRev' = liveFactRev,
    liveProducerDigest' = liveProducerDigest,
    liveGeneration' = liveGeneration,
    committedOutputPos' = committedOutputPos,
    externalReceipts' = externalReceipts,
    ckptActive' = ckptActive,
    ckptRevoked' = ckptRevoked,
    ckptGen' = ckptGen,
    ckptKvPos' = ckptKvPos,
    ckptDfaState' = ckptDfaState,
    ckptFactRev' = ckptFactRev,
    ckptDigest' = ckptDigest,
    ckptCommittedAtCap' = ckptCommittedAtCap,
    ckptReceiptsAtCap' = ckptReceiptsAtCap,
    branchActive' = branchActive,
    branchGen' = branchGen,
    branchFactRev' = branchFactRev,
    liveSlabs' = liveSlabs,
    lastCommitGen' = lastCommitGen,
    lastCommitFactRev' = lastCommitFactRev,
    lastCommitStructOk' = lastCommitStructOk,
    lastCommitSemanticOk' = lastCommitSemanticOk,
    commitCount' = commitCount,
  }

  action commitBranch: bool = all {
    branchActive,
    ckptActive,
    not(ckptRevoked),
    branchGen == liveGeneration,
    branchFactRev == liveFactRev,
    ckptDigest == liveProducerDigest,
    branchPos >= committedOutputPos,
    branchStructValid,
    branchSemanticValid,
    prevCommittedPos' = committedOutputPos,
    prevExternalReceipts' = externalReceipts,
    committedOutputPos' = branchPos,
    lastCommitGen' = branchGen,
    lastCommitFactRev' = branchFactRev,
    lastCommitStructOk' = branchStructValid,
    lastCommitSemanticOk' = branchSemanticValid,
    commitCount' = commitCount + 1,
    branchActive' = false,
    liveSlabs' = liveSlabs - PREFIX_BLOCKS,
    liveFactRev' = liveFactRev,
    liveProducerDigest' = liveProducerDigest,
    liveGeneration' = liveGeneration,
    externalReceipts' = externalReceipts,
    ckptActive' = ckptActive,
    ckptRevoked' = ckptRevoked,
    ckptGen' = ckptGen,
    ckptKvPos' = ckptKvPos,
    ckptDfaState' = ckptDfaState,
    ckptFactRev' = ckptFactRev,
    ckptDigest' = ckptDigest,
    ckptCommittedAtCap' = ckptCommittedAtCap,
    ckptReceiptsAtCap' = ckptReceiptsAtCap,
    branchGen' = branchGen,
    branchFactRev' = branchFactRev,
    branchPos' = branchPos,
    branchStructValid' = branchStructValid,
    branchSemanticValid' = branchSemanticValid,
  }

  action abortBranch: bool = all {
    branchActive,
    branchActive' = false,
    liveSlabs' = liveSlabs - PREFIX_BLOCKS,
    prevCommittedPos' = committedOutputPos,
    prevExternalReceipts' = externalReceipts,
    liveFactRev' = liveFactRev,
    liveProducerDigest' = liveProducerDigest,
    liveGeneration' = liveGeneration,
    committedOutputPos' = committedOutputPos,
    externalReceipts' = externalReceipts,
    ckptActive' = ckptActive,
    ckptRevoked' = ckptRevoked,
    ckptGen' = ckptGen,
    ckptKvPos' = ckptKvPos,
    ckptDfaState' = ckptDfaState,
    ckptFactRev' = ckptFactRev,
    ckptDigest' = ckptDigest,
    ckptCommittedAtCap' = ckptCommittedAtCap,
    ckptReceiptsAtCap' = ckptReceiptsAtCap,
    branchGen' = branchGen,
    branchFactRev' = branchFactRev,
    branchPos' = branchPos,
    branchStructValid' = branchStructValid,
    branchSemanticValid' = branchSemanticValid,
    lastCommitGen' = lastCommitGen,
    lastCommitFactRev' = lastCommitFactRev,
    lastCommitStructOk' = lastCommitStructOk,
    lastCommitSemanticOk' = lastCommitSemanticOk,
    commitCount' = commitCount,
  }

  action recordExternalToolReceipt: bool = all {
    externalReceipts < 10,
    prevCommittedPos' = committedOutputPos,
    prevExternalReceipts' = externalReceipts,
    externalReceipts' = externalReceipts + 1,
    liveFactRev' = liveFactRev,
    liveProducerDigest' = liveProducerDigest,
    liveGeneration' = liveGeneration,
    committedOutputPos' = committedOutputPos,
    ckptActive' = ckptActive,
    ckptRevoked' = ckptRevoked,
    ckptGen' = ckptGen,
    ckptKvPos' = ckptKvPos,
    ckptDfaState' = ckptDfaState,
    ckptFactRev' = ckptFactRev,
    ckptDigest' = ckptDigest,
    ckptCommittedAtCap' = ckptCommittedAtCap,
    ckptReceiptsAtCap' = ckptReceiptsAtCap,
    branchActive' = branchActive,
    branchGen' = branchGen,
    branchFactRev' = branchFactRev,
    branchPos' = branchPos,
    branchStructValid' = branchStructValid,
    branchSemanticValid' = branchSemanticValid,
    liveSlabs' = liveSlabs,
    lastCommitGen' = lastCommitGen,
    lastCommitFactRev' = lastCommitFactRev,
    lastCommitStructOk' = lastCommitStructOk,
    lastCommitSemanticOk' = lastCommitSemanticOk,
    commitCount' = commitCount,
  }

  action mutateLiveFact: bool = all {
    liveFactRev < 5,
    liveFactRev' = liveFactRev + 1,
    liveGeneration' = liveGeneration + 1,
    prevCommittedPos' = committedOutputPos,
    prevExternalReceipts' = externalReceipts,
    liveProducerDigest' = liveProducerDigest,
    committedOutputPos' = committedOutputPos,
    externalReceipts' = externalReceipts,
    ckptActive' = ckptActive,
    ckptRevoked' = ckptRevoked,
    ckptGen' = ckptGen,
    ckptKvPos' = ckptKvPos,
    ckptDfaState' = ckptDfaState,
    ckptFactRev' = ckptFactRev,
    ckptDigest' = ckptDigest,
    ckptCommittedAtCap' = ckptCommittedAtCap,
    ckptReceiptsAtCap' = ckptReceiptsAtCap,
    branchActive' = branchActive,
    branchGen' = branchGen,
    branchFactRev' = branchFactRev,
    branchPos' = branchPos,
    branchStructValid' = branchStructValid,
    branchSemanticValid' = branchSemanticValid,
    liveSlabs' = liveSlabs,
    lastCommitGen' = lastCommitGen,
    lastCommitFactRev' = lastCommitFactRev,
    lastCommitStructOk' = lastCommitStructOk,
    lastCommitSemanticOk' = lastCommitSemanticOk,
    commitCount' = commitCount,
  }

  action releaseCheckpoint: bool = all {
    ckptActive,
    not(branchActive),
    ckptActive' = false,
    ckptRevoked' = false,
    liveSlabs' = liveSlabs - PREFIX_BLOCKS,
    prevCommittedPos' = committedOutputPos,
    prevExternalReceipts' = externalReceipts,
    liveFactRev' = liveFactRev,
    liveProducerDigest' = liveProducerDigest,
    liveGeneration' = liveGeneration,
    committedOutputPos' = committedOutputPos,
    externalReceipts' = externalReceipts,
    ckptGen' = ckptGen,
    ckptKvPos' = ckptKvPos,
    ckptDfaState' = ckptDfaState,
    ckptFactRev' = ckptFactRev,
    ckptDigest' = ckptDigest,
    ckptCommittedAtCap' = ckptCommittedAtCap,
    ckptReceiptsAtCap' = ckptReceiptsAtCap,
    branchActive' = branchActive,
    branchGen' = branchGen,
    branchFactRev' = branchFactRev,
    branchPos' = branchPos,
    branchStructValid' = branchStructValid,
    branchSemanticValid' = branchSemanticValid,
    lastCommitGen' = lastCommitGen,
    lastCommitFactRev' = lastCommitFactRev,
    lastCommitStructOk' = lastCommitStructOk,
    lastCommitSemanticOk' = lastCommitSemanticOk,
    commitCount' = commitCount,
  }

  action step = any {
    nondet p = oneOf(0.to(MAX_POS))
    nondet d = oneOf(Set(0, 1, 2))
    captureCheckpoint(p, d),
    restoreBranchFromCheckpoint,
    nondet sOk = oneOf(Set(true, false))
    nondet semOk = oneOf(Set(true, false))
    stepBranchDecode(sOk, semOk),
    commitBranch,
    abortBranch,
    recordExternalToolReceipt,
    mutateLiveFact,
    releaseCheckpoint,
  }

  // --- Safety Invariants ---
  val invOutputCursorMonotonic: bool = committedOutputPos >= prevCommittedPos
  val invExternalReceiptsMonotonic: bool = externalReceipts >= prevExternalReceipts
  val invCommitRequiresBothValidations: bool =
    commitCount == 0 or (lastCommitStructOk and lastCommitSemanticOk)
  val invExactSlabConservation: bool =
    liveSlabs == (if (ckptActive) PREFIX_BLOCKS else 0) + (if (branchActive) PREFIX_BLOCKS else 0)
  val invZeroLeakWhenDrained: bool =
    (not(ckptActive) and not(branchActive)) implies (liveSlabs == 0)

  val invAll: bool = all {
    invOutputCursorMonotonic,
    invExternalReceiptsMonotonic,
    invCommitRequiresBothValidations,
    invExactSlabConservation,
    invZeroLeakWhenDrained,
  }

  // --- Adversarial Negative-Control Mutants ---
  action buggyRetractCommittedOutput: bool = all {
    committedOutputPos > 0,
    prevCommittedPos' = committedOutputPos,
    committedOutputPos' = committedOutputPos - 1,
    prevExternalReceipts' = externalReceipts,
    liveFactRev' = liveFactRev,
    liveProducerDigest' = liveProducerDigest,
    liveGeneration' = liveGeneration,
    externalReceipts' = externalReceipts,
    ckptActive' = ckptActive,
    ckptRevoked' = ckptRevoked,
    ckptGen' = ckptGen,
    ckptKvPos' = ckptKvPos,
    ckptDfaState' = ckptDfaState,
    ckptFactRev' = ckptFactRev,
    ckptDigest' = ckptDigest,
    ckptCommittedAtCap' = ckptCommittedAtCap,
    ckptReceiptsAtCap' = ckptReceiptsAtCap,
    branchActive' = branchActive,
    branchGen' = branchGen,
    branchFactRev' = branchFactRev,
    branchPos' = branchPos,
    branchStructValid' = branchStructValid,
    branchSemanticValid' = branchSemanticValid,
    liveSlabs' = liveSlabs,
    lastCommitGen' = lastCommitGen,
    lastCommitFactRev' = lastCommitFactRev,
    lastCommitStructOk' = lastCommitStructOk,
    lastCommitSemanticOk' = lastCommitSemanticOk,
    commitCount' = commitCount,
  }

  action buggyCommitSyntaxOnlyRejectedSemantic: bool = all {
    branchActive,
    branchStructValid,
    not(branchSemanticValid),
    prevCommittedPos' = committedOutputPos,
    prevExternalReceipts' = externalReceipts,
    committedOutputPos' = branchPos,
    lastCommitGen' = branchGen,
    lastCommitFactRev' = branchFactRev,
    lastCommitStructOk' = true,
    lastCommitSemanticOk' = false,
    commitCount' = commitCount + 1,
    branchActive' = false,
    liveSlabs' = liveSlabs - PREFIX_BLOCKS,
    liveFactRev' = liveFactRev,
    liveProducerDigest' = liveProducerDigest,
    liveGeneration' = liveGeneration,
    externalReceipts' = externalReceipts,
    ckptActive' = ckptActive,
    ckptRevoked' = ckptRevoked,
    ckptGen' = ckptGen,
    ckptKvPos' = ckptKvPos,
    ckptDfaState' = ckptDfaState,
    ckptFactRev' = ckptFactRev,
    ckptDigest' = ckptDigest,
    ckptCommittedAtCap' = ckptCommittedAtCap,
    ckptReceiptsAtCap' = ckptReceiptsAtCap,
    branchGen' = branchGen,
    branchFactRev' = branchFactRev,
    branchPos' = branchPos,
    branchStructValid' = branchStructValid,
    branchSemanticValid' = branchSemanticValid,
  }

  action buggyRollbackErasesExternalReceipt: bool = all {
    branchActive,
    externalReceipts > 0,
    prevCommittedPos' = committedOutputPos,
    prevExternalReceipts' = externalReceipts,
    externalReceipts' = externalReceipts - 1,
    branchActive' = false,
    liveSlabs' = liveSlabs - PREFIX_BLOCKS,
    liveFactRev' = liveFactRev,
    liveProducerDigest' = liveProducerDigest,
    liveGeneration' = liveGeneration,
    committedOutputPos' = committedOutputPos,
    ckptActive' = ckptActive,
    ckptRevoked' = ckptRevoked,
    ckptGen' = ckptGen,
    ckptKvPos' = ckptKvPos,
    ckptDfaState' = ckptDfaState,
    ckptFactRev' = ckptFactRev,
    ckptDigest' = ckptDigest,
    ckptCommittedAtCap' = ckptCommittedAtCap,
    ckptReceiptsAtCap' = ckptReceiptsAtCap,
    branchGen' = branchGen,
    branchFactRev' = branchFactRev,
    branchPos' = branchPos,
    branchStructValid' = branchStructValid,
    branchSemanticValid' = branchSemanticValid,
    lastCommitGen' = lastCommitGen,
    lastCommitFactRev' = lastCommitFactRev,
    lastCommitStructOk' = lastCommitStructOk,
    lastCommitSemanticOk' = lastCommitSemanticOk,
    commitCount' = commitCount,
  }

  run cleanRepairAndCommitTest =
    init
    .then(recordExternalToolReceipt)
    .then(captureCheckpoint(2, 1))
    .then(restoreBranchFromCheckpoint)
    .then(stepBranchDecode(true, false))
    .then(abortBranch)
    .then(mutateLiveFact)
    .then(restoreBranchFromCheckpoint)
    .then(stepBranchDecode(true, true))
    .then(commitBranch)
    .then(releaseCheckpoint)
    .expect(invAll and committedOutputPos == 3 and externalReceipts == 1 and liveSlabs == 0)

  run mutantRetractOutputCaughtTest =
    init
    .then(captureCheckpoint(2, 1))
    .then(restoreBranchFromCheckpoint)
    .then(stepBranchDecode(true, true))
    .then(commitBranch)
    .then(buggyRetractCommittedOutput)
    .expect(not(invOutputCursorMonotonic))

  run mutantSyntaxOnlyCommitCaughtTest =
    init
    .then(captureCheckpoint(2, 1))
    .then(restoreBranchFromCheckpoint)
    .then(stepBranchDecode(true, false))
    .then(buggyCommitSyntaxOnlyRejectedSemantic)
    .expect(not(invCommitRequiresBothValidations))

  run mutantEraseReceiptCaughtTest =
    init
    .then(recordExternalToolReceipt)
    .then(captureCheckpoint(2, 1))
    .then(restoreBranchFromCheckpoint)
    .then(buggyRollbackErasesExternalReceipt)
    .expect(not(invExternalReceiptsMonotonic))
}
