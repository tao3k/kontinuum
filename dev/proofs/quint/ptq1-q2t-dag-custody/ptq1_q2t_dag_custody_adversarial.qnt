// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Suite for Quint Spec #44 (`ptq1_q2t_dag_custody`):
//   M1: Allocating a 5.8 GB duplicate raw PTQ1_0 buffer violates `invZeroDuplicateBudget` & `invMemoryBudgetAdmitted`
//   M2: Enabling `gdnStateF16` under `audit0Ulp == true` violates `invAuditCustodyNonDowngrade`
//   M3: Enabling `ptq1AmxPrefill` under `audit0Ulp == true` violates `invAuditCustodyNonDowngrade`
//   M4: Unpadded `amxBatchPad = amxBatchB` on `B = 5` violates `invAmxPaddedZeroOob`
//   M5: Unbounded 1024-block arena on 154 MB slabs violates `invMemoryBudgetAdmitted`

module ptq1_q2t_dag_custody_adversarial {
  import ptq1_q2t_dag_custody.* from "./ptq1_q2t_dag_custody"

  action buggyDuplicatePtq1Buffer: bool = all {
    q2tEnabled' = true,
    audit0Ulp' = audit0Ulp,
    gdnStateF16' = gdnStateF16,
    ptq1AmxPrefill' = ptq1AmxPrefill,
    rawDuplicateMb' = 5800, // BUG: kept 5.8 GB raw PTQ1_0 Metal copy alongside Q2T!
    stagingMb' = 0,
    arenaBlocks' = arenaBlocks,
    liveCowSlabs' = liveCowSlabs,
    amxBatchB' = amxBatchB,
    amxBatchPad' = amxBatchPad,
    dagGeneration' = dagGeneration,
    lastAdmissionOk' = true
  }

  action buggyAuditGdnF16Downgrade: bool = all {
    q2tEnabled' = true,
    audit0Ulp' = true,
    gdnStateF16' = true, // BUG: FP16 GDN state admitted under Audit0ULP!
    ptq1AmxPrefill' = false,
    rawDuplicateMb' = 0,
    stagingMb' = 0,
    arenaBlocks' = arenaBlocks,
    liveCowSlabs' = liveCowSlabs,
    amxBatchB' = amxBatchB,
    amxBatchPad' = amxBatchPad,
    dagGeneration' = dagGeneration + 1,
    lastAdmissionOk' = true
  }

  action buggyAuditPtq1AmxDowngrade: bool = all {
    q2tEnabled' = true,
    audit0Ulp' = true,
    gdnStateF16' = false,
    ptq1AmxPrefill' = true, // BUG: FP16 AMX prefill admitted under Audit0ULP!
    rawDuplicateMb' = 0,
    stagingMb' = 0,
    arenaBlocks' = arenaBlocks,
    liveCowSlabs' = liveCowSlabs,
    amxBatchB' = amxBatchB,
    amxBatchPad' = amxBatchPad,
    dagGeneration' = dagGeneration + 1,
    lastAdmissionOk' = true
  }

  action buggyUnpaddedAmxRead: bool = all {
    q2tEnabled' = true,
    audit0Ulp' = false,
    gdnStateF16' = true,
    ptq1AmxPrefill' = true,
    rawDuplicateMb' = 0,
    stagingMb' = 0,
    arenaBlocks' = arenaBlocks,
    liveCowSlabs' = liveCowSlabs,
    amxBatchB' = 5,
    amxBatchPad' = 5, // BUG: not 8-padded -> OOB simdgroup_load!
    dagGeneration' = dagGeneration + 1,
    lastAdmissionOk' = true
  }

  action buggyUnboundedArena1024: bool = all {
    q2tEnabled' = true,
    audit0Ulp' = audit0Ulp,
    gdnStateF16' = gdnStateF16,
    ptq1AmxPrefill' = ptq1AmxPrefill,
    rawDuplicateMb' = 0,
    stagingMb' = 0,
    arenaBlocks' = 1024, // BUG: 1024 x 154 MB = 157 GB OOM!
    liveCowSlabs' = 0,
    amxBatchB' = 1,
    amxBatchPad' = 1,
    dagGeneration' = dagGeneration,
    lastAdmissionOk' = true
  }

  run m1DuplicatePtq1BufferTest =
    init.then(buggyDuplicatePtq1Buffer).expect(not(invZeroDuplicateBudget) and not(invMemoryBudgetAdmitted))

  run m2AuditGdnF16DowngradeTest =
    init.then(buggyAuditGdnF16Downgrade).expect(not(invAuditCustodyNonDowngrade))

  run m3AuditPtq1AmxDowngradeTest =
    init.then(buggyAuditPtq1AmxDowngrade).expect(not(invAuditCustodyNonDowngrade))

  run m4UnpaddedAmxReadTest =
    init.then(buggyUnpaddedAmxRead).expect(not(invAmxPaddedZeroOob))

  run m5UnboundedArena1024Test =
    init.then(buggyUnboundedArena1024).expect(not(invMemoryBudgetAdmitted))

  run validDualRegimeLifecycleTest =
    init
      .then(streamDirectUploadChunk(32))
      .then(installSchemeDag(true, true, true, true)) // fail-closed rejected
      .then(installSchemeDag(false, true, true, true)) // FastCommodity admitted
      .then(dispatchWave(16, 2))
      .then(dispatchWave(64, 2))
      .then(installSchemeDag(true, true, false, false)) // return to Audit0ULP
      .then(drainAllSlabs)
      .expect(invAll and liveCowSlabs == 0 and rawDuplicateMb == 0)
}
