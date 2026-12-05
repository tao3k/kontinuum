// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #44: Split-SoA 2-Bit Ternary (`Q2T`) Zero-Duplicate Direct Upload,
// 16 KB Direct-`A_f16` `8x64`/`64x64` AMX Padding Safety, FP16 GDN State DRAM,
// Scheme Compute DAG Fail-Closed Custody Non-Downgrade, and Bounded Physical
// Working-Set Admission for 27B Live Serving (`ptq1_q2t_dag_custody`).

module ptq1_q2t_dag_custody {
  val MAX_STAGING_MB: int = 32
  val MAX_MEM_BUDGET_MB: int = 12288
  val Q2T_WEIGHTS_MB: int = 6800
  val SLAB_BYTES_MB: int = 154

  var q2tEnabled: bool
  var audit0Ulp: bool
  var gdnStateF16: bool
  var ptq1AmxPrefill: bool
  var rawDuplicateMb: int
  var stagingMb: int
  var arenaBlocks: int
  var liveCowSlabs: int
  var amxBatchB: int
  var amxBatchPad: int
  var dagGeneration: int
  var lastAdmissionOk: bool

  pure def totalFootprintMb(rawDup: int, stg: int, blks: int): int =
    Q2T_WEIGHTS_MB + rawDup + stg + blks * SLAB_BYTES_MB

  action init = all {
    q2tEnabled' = true,
    audit0Ulp' = true,
    gdnStateF16' = false,
    ptq1AmxPrefill' = false,
    rawDuplicateMb' = 0,
    stagingMb' = 0,
    arenaBlocks' = 12,
    liveCowSlabs' = 0,
    amxBatchB' = 1,
    amxBatchPad' = 1,
    dagGeneration' = 1,
    lastAdmissionOk' = true
  }

  // Zero-duplicate chunked streaming upload (peak staging strictly <= 32 MB, freed on finish)
  action streamDirectUploadChunk(chunkMb: int): bool = all {
    chunkMb >= 1,
    chunkMb <= MAX_STAGING_MB,
    totalFootprintMb(0, chunkMb, arenaBlocks) <= MAX_MEM_BUDGET_MB,
    q2tEnabled' = true,
    audit0Ulp' = audit0Ulp,
    gdnStateF16' = gdnStateF16,
    ptq1AmxPrefill' = ptq1AmxPrefill,
    rawDuplicateMb' = 0,
    stagingMb' = 0, // freed immediately upon finish_upload
    arenaBlocks' = arenaBlocks,
    liveCowSlabs' = liveCowSlabs,
    amxBatchB' = amxBatchB,
    amxBatchPad' = amxBatchPad,
    dagGeneration' = dagGeneration,
    lastAdmissionOk' = true
  }

  // Fail-closed Scheme DAG install: FastCommodity flags admitted ONLY when audit0Ulp == false
  action installSchemeDag(reqAudit: bool, wantQ2t: bool, wantGdnF16: bool, wantAmx: bool): bool = all {
    if (reqAudit and (wantGdnF16 or wantAmx)) all {
      // Fail-closed rejection: active DAG remains strictly unchanged
      q2tEnabled' = q2tEnabled,
      audit0Ulp' = audit0Ulp,
      gdnStateF16' = gdnStateF16,
      ptq1AmxPrefill' = ptq1AmxPrefill,
      rawDuplicateMb' = rawDuplicateMb,
      stagingMb' = stagingMb,
      arenaBlocks' = arenaBlocks,
      liveCowSlabs' = liveCowSlabs,
      amxBatchB' = amxBatchB,
      amxBatchPad' = amxBatchPad,
      dagGeneration' = dagGeneration,
      lastAdmissionOk' = false
    } else all {
      q2tEnabled' = wantQ2t,
      audit0Ulp' = reqAudit,
      gdnStateF16' = wantGdnF16,
      ptq1AmxPrefill' = wantAmx,
      rawDuplicateMb' = rawDuplicateMb,
      stagingMb' = stagingMb,
      arenaBlocks' = arenaBlocks,
      liveCowSlabs' = liveCowSlabs,
      amxBatchB' = 1,
      amxBatchPad' = 1,
      dagGeneration' = dagGeneration + 1,
      lastAdmissionOk' = true
    }
  }

  // Execute padded FastCommodity AMX wave (8x64 for B<=24, 64x64 for B>=25) or Audit0ULP wave
  action dispatchWave(b: int, allocSlabs: int): bool = all {
    b >= 1,
    b <= 128,
    allocSlabs >= 0,
    liveCowSlabs + allocSlabs <= arenaBlocks,
    val align = if (b >= 25) 64 else 8
    val padB = if (ptq1AmxPrefill and not(audit0Ulp) and b >= 2) (((b + align - 1) / align) * align) else b
    all {
      q2tEnabled' = q2tEnabled,
      audit0Ulp' = audit0Ulp,
      gdnStateF16' = gdnStateF16,
      ptq1AmxPrefill' = ptq1AmxPrefill,
      rawDuplicateMb' = rawDuplicateMb,
      stagingMb' = stagingMb,
      arenaBlocks' = arenaBlocks,
      liveCowSlabs' = liveCowSlabs + allocSlabs,
      amxBatchB' = b,
      amxBatchPad' = padB,
      dagGeneration' = dagGeneration,
      lastAdmissionOk' = true
    }
  }

  // Graceful SIGTERM/request drain -> exact zero live COW slabs
  action drainAllSlabs: bool = all {
    q2tEnabled' = q2tEnabled,
    audit0Ulp' = audit0Ulp,
    gdnStateF16' = gdnStateF16,
    ptq1AmxPrefill' = ptq1AmxPrefill,
    rawDuplicateMb' = rawDuplicateMb,
    stagingMb' = 0,
    arenaBlocks' = arenaBlocks,
    liveCowSlabs' = 0,
    amxBatchB' = 1,
    amxBatchPad' = 1,
    dagGeneration' = dagGeneration,
    lastAdmissionOk' = true
  }

  action step = any {
    nondet ch = oneOf(Set(8, 16, 32))
    streamDirectUploadChunk(ch),
    nondet aud = oneOf(Set(true, false))
    nondet q2t = oneOf(Set(true, false))
    nondet gf16 = oneOf(Set(true, false))
    nondet amx = oneOf(Set(true, false))
    installSchemeDag(aud, q2t, gf16, amx),
    nondet b = oneOf(Set(1, 4, 8, 16, 33, 64, 128))
    nondet sl = oneOf(Set(0, 1, 2))
    dispatchWave(b, sl),
    drainAllSlabs
  }

  val invAuditCustodyNonDowngrade: bool =
    not(audit0Ulp) or (not(gdnStateF16) and not(ptq1AmxPrefill))

  val invZeroDuplicateBudget: bool =
    rawDuplicateMb == 0 and stagingMb <= MAX_STAGING_MB

  val invMemoryBudgetAdmitted: bool =
    totalFootprintMb(rawDuplicateMb, stagingMb, arenaBlocks) <= MAX_MEM_BUDGET_MB

  val invAmxPaddedZeroOob: bool =
    amxBatchPad >= amxBatchB and
    ((not(ptq1AmxPrefill) or audit0Ulp or amxBatchB < 2) or
      (if (amxBatchB >= 25) (amxBatchPad % 64 == 0) else (amxBatchPad % 8 == 0)))

  val invCowSlabsBounded: bool =
    liveCowSlabs >= 0 and liveCowSlabs <= arenaBlocks

  val invDagGenerationPositive: bool =
    dagGeneration >= 1

  val invAll: bool = all {
    invAuditCustodyNonDowngrade,
    invZeroDuplicateBudget,
    invMemoryBudgetAdmitted,
    invAmxPaddedZeroOob,
    invCowSlabsBounded,
    invDagGenerationPositive
  }
}
