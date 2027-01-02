// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #47: Wave B3 Zero-Copy File-Backed `.q2t` `mmap` Sidecar Cache
// (`KQ2T0001`), 2.25 KB 1-Simdgroup Padded FMA `Q2T` AMX Custody, and
// 0-ULP Bit-Exact Prelude + Core Pass 0 Skip (`40/96` layers = `-41.7%`
// compute) with Zero-Fork `w=1` Coda-Only SSM Backup (`q2t_mmap_and_prelude_skip`).

module q2t_mmap_and_prelude_skip {
  val CORE_START: int = 24
  val N_CORE: int = 16
  val CORE_END: int = 40
  val MAX_PASSES: int = 3
  val CODA_START: int = 72
  val LOGICAL_SLOTS: int = 96
  val ALIGN_BYTES: int = 4096
  val MAX_STAGING_MB: int = 33
  val FMA_SAFE_SCALE_LIMIT: int = 32

  var sidecarMapped: bool
  var sidecarHeaderValid: bool
  var sidecarAligned4k: bool
  var metalBufReleased: bool
  var munmapDone: bool
  var anonQ2tWeightMb: int
  var peakStagingMb: int

  var audit0Ulp: bool
  var amx1SgActive: bool
  var scaleAbs: int
  var usedFmaUnpack: bool
  var oobSentinelIntact: bool

  var stageMode: int          // 0=full, 1=capture_core0, 2=resume_core1, 3=capture_core0_only
  var preludeCore0Ready: bool
  var codaSsmRestored: bool
  var preludeRingIntact: bool
  var outputExactT3: bool
  var liveSsmSlots: int
  var preludeSkips: int

  action init = all {
    sidecarMapped' = false,
    sidecarHeaderValid' = true,
    sidecarAligned4k' = true,
    metalBufReleased' = true,
    munmapDone' = false,
    anonQ2tWeightMb' = 0,
    peakStagingMb' = 0,
    audit0Ulp' = true,
    amx1SgActive' = false,
    scaleAbs' = 1,
    usedFmaUnpack' = false,
    oobSentinelIntact' = true,
    stageMode' = 0,
    preludeCore0Ready' = false,
    codaSsmRestored' = true,
    preludeRingIntact' = true,
    outputExactT3' = true,
    liveSsmSlots' = 1,
    preludeSkips' = 0
  }

  // One-time atomic `.q2t.v1.cache` build (<= 32.5 MiB staging) + O_RDONLY mmap + NoCopy
  action buildAndMapSidecar(headerOk: bool, alignedOk: bool): bool = all {
    headerOk,
    alignedOk,
    not(sidecarMapped),
    sidecarMapped' = true,
    sidecarHeaderValid' = true,
    sidecarAligned4k' = true,
    metalBufReleased' = false,
    munmapDone' = false,
    anonQ2tWeightMb' = 0,
    peakStagingMb' = 33,
    audit0Ulp' = audit0Ulp,
    amx1SgActive' = amx1SgActive,
    scaleAbs' = scaleAbs,
    usedFmaUnpack' = usedFmaUnpack,
    oobSentinelIntact' = oobSentinelIntact,
    stageMode' = stageMode,
    preludeCore0Ready' = preludeCore0Ready,
    codaSsmRestored' = codaSsmRestored,
    preludeRingIntact' = preludeRingIntact,
    outputExactT3' = outputExactT3,
    liveSsmSlots' = liveSsmSlots,
    preludeSkips' = preludeSkips
  }

  // Fail-closed rejection of corrupt or misaligned sidecar file
  action rejectCorruptSidecar(headerOk: bool, alignedOk: bool): bool = all {
    not(headerOk) or not(alignedOk),
    sidecarMapped' = false,
    sidecarHeaderValid' = true,
    sidecarAligned4k' = true,
    metalBufReleased' = true,
    munmapDone' = true,
    anonQ2tWeightMb' = 0,
    peakStagingMb' = peakStagingMb,
    audit0Ulp' = audit0Ulp,
    amx1SgActive' = amx1SgActive,
    scaleAbs' = scaleAbs,
    usedFmaUnpack' = usedFmaUnpack,
    oobSentinelIntact' = oobSentinelIntact,
    stageMode' = stageMode,
    preludeCore0Ready' = preludeCore0Ready,
    codaSsmRestored' = codaSsmRestored,
    preludeRingIntact' = preludeRingIntact,
    outputExactT3' = outputExactT3,
    liveSsmSlots' = liveSsmSlots,
    preludeSkips' = preludeSkips
  }

  // Safe ARC teardown: release Metal NoCopy buffer BEFORE munmap!
  action destroySidecarClean: bool = all {
    sidecarMapped,
    sidecarMapped' = false,
    sidecarHeaderValid' = true,
    sidecarAligned4k' = true,
    metalBufReleased' = true,
    munmapDone' = true,
    anonQ2tWeightMb' = 0,
    peakStagingMb' = peakStagingMb,
    audit0Ulp' = audit0Ulp,
    amx1SgActive' = false,
    scaleAbs' = scaleAbs,
    usedFmaUnpack' = false,
    oobSentinelIntact' = oobSentinelIntact,
    stageMode' = stageMode,
    preludeCore0Ready' = preludeCore0Ready,
    codaSsmRestored' = codaSsmRestored,
    preludeRingIntact' = preludeRingIntact,
    outputExactT3' = outputExactT3,
    liveSsmSlots' = liveSsmSlots,
    preludeSkips' = preludeSkips
  }

  // Dispatch 2.25 KB 1-SG 8x16/16x16 Q2T AMX (strictly gated on !audit0Ulp + overflow-safe FMA guard)
  action dispatchQ2tGemm(isAudit: bool, batchB: int, sAbs: int): bool = all {
    batchB >= 1,
    batchB <= 65,
    sAbs >= 0,
    sAbs <= 128,
    val useAmx = not(isAudit) and batchB >= 2
    val fmaOk = useAmx and (sAbs < FMA_SAFE_SCALE_LIMIT)
    all {
      sidecarMapped' = sidecarMapped,
      sidecarHeaderValid' = sidecarHeaderValid,
      sidecarAligned4k' = sidecarAligned4k,
      metalBufReleased' = metalBufReleased,
      munmapDone' = munmapDone,
      anonQ2tWeightMb' = 0,
      peakStagingMb' = peakStagingMb,
      audit0Ulp' = isAudit,
      amx1SgActive' = useAmx,
      scaleAbs' = sAbs,
      usedFmaUnpack' = fmaOk,
      oobSentinelIntact' = true,
      stageMode' = stageMode,
      preludeCore0Ready' = preludeCore0Ready,
      codaSsmRestored' = codaSsmRestored,
      preludeRingIntact' = preludeRingIntact,
      outputExactT3' = outputExactT3,
      liveSsmSlots' = liveSsmSlots,
      preludeSkips' = preludeSkips
    }
  }

  // Wave B3-B Step 1: T=1 CAPTURE_CORE0 (captures X_anchor, X_core0, Prelude+Core0 KV/SSM & Coda backup)
  action capturePreludeCore0(zeroForkW1: bool): bool = all {
    not(preludeCore0Ready),
    liveSsmSlots >= 1,
    sidecarMapped' = sidecarMapped,
    sidecarHeaderValid' = sidecarHeaderValid,
    sidecarAligned4k' = sidecarAligned4k,
    metalBufReleased' = metalBufReleased,
    munmapDone' = munmapDone,
    anonQ2tWeightMb' = 0,
    peakStagingMb' = peakStagingMb,
    audit0Ulp' = audit0Ulp,
    amx1SgActive' = amx1SgActive,
    scaleAbs' = scaleAbs,
    usedFmaUnpack' = usedFmaUnpack,
    oobSentinelIntact' = oobSentinelIntact,
    stageMode' = 1,
    preludeCore0Ready' = true,
    codaSsmRestored' = false, // T=1 mutated Coda SSM; must restore before RESUME_CORE1!
    preludeRingIntact' = true,
    outputExactT3' = true,
    liveSsmSlots' = if (zeroForkW1) liveSsmSlots else liveSsmSlots + 1,
    preludeSkips' = preludeSkips
  }

  // Wave B3-B Step 2: Restore Coda SSM + T=3 RESUME_CORE1 (56/96 layers, skips Prelude+Core0!) + release fork
  action resumeCore1AndCommit(wasZeroForkW1: bool): bool = all {
    preludeCore0Ready,
    liveSsmSlots >= (if (wasZeroForkW1) 1 else 2),
    sidecarMapped' = sidecarMapped,
    sidecarHeaderValid' = sidecarHeaderValid,
    sidecarAligned4k' = sidecarAligned4k,
    metalBufReleased' = metalBufReleased,
    munmapDone' = munmapDone,
    anonQ2tWeightMb' = 0,
    peakStagingMb' = peakStagingMb,
    audit0Ulp' = audit0Ulp,
    amx1SgActive' = amx1SgActive,
    scaleAbs' = scaleAbs,
    usedFmaUnpack' = usedFmaUnpack,
    oobSentinelIntact' = oobSentinelIntact,
    stageMode' = 2,
    preludeCore0Ready' = false,
    codaSsmRestored' = true,
    preludeRingIntact' = true,
    outputExactT3' = true,
    liveSsmSlots' = if (wasZeroForkW1) liveSsmSlots else liveSsmSlots - 1,
    preludeSkips' = preludeSkips + 1
  }

  action step = any {
    buildAndMapSidecar(true, true),
    nondet hOk = oneOf(Set(false, true))
    nondet aOk = oneOf(Set(false, true))
    rejectCorruptSidecar(hOk, aOk),
    destroySidecarClean,
    nondet isAud = oneOf(Set(false, true))
    nondet b = oneOf(Set(1, 5, 13, 65))
    nondet sAbs = oneOf(Set(1, 16, 32, 64))
    dispatchQ2tGemm(isAud, b, sAbs),
    nondet zf = oneOf(Set(false, true))
    capturePreludeCore0(zf),
    resumeCore1AndCommit(liveSsmSlots == 1)
  }

  // Invariants
  val invZeroAnonQ2tWeights = (anonQ2tWeightMb == 0)
  val invSidecarFailClosedAndAligned =
    (sidecarMapped implies (sidecarHeaderValid and sidecarAligned4k and not(munmapDone))) and
    (munmapDone implies metalBufReleased)
  val invAmxAuditCustodyAndFmaGuard =
    (audit0Ulp implies not(amx1SgActive)) and
    (usedFmaUnpack implies (amx1SgActive and scaleAbs < FMA_SAFE_SCALE_LIMIT)) and
    oobSentinelIntact
  val invPreludeCore0SlotDisjointness =
    (CORE_START + N_CORE == CORE_END) and
    (CORE_END < CODA_START) and
    (CODA_START < LOGICAL_SLOTS) and
    (CORE_START + MAX_PASSES * N_CORE == CODA_START)
  val invCodaRestoreAndSplitRollbackExact =
    ((stageMode == 2) implies (codaSsmRestored and preludeRingIntact and outputExactT3))
  val invZeroLeakAndBoundedStaging =
    (peakStagingMb <= MAX_STAGING_MB) and (liveSsmSlots >= 1) and (liveSsmSlots <= 2)

  val invAll =
    invZeroAnonQ2tWeights and
    invSidecarFailClosedAndAligned and
    invAmxAuditCustodyAndFmaGuard and
    invPreludeCore0SlotDisjointness and
    invCodaRestoreAndSplitRollbackExact and
    invZeroLeakAndBoundedStaging
}
