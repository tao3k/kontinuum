// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial fault-injection suite for Quint Spec #47 (`q2t_mmap_and_prelude_skip`).
// Every mutant MUST falsify `invAll` (expected non-zero exit from `quint run`).

module q2t_mmap_and_prelude_skip_adversarial {
  import q2t_mmap_and_prelude_skip.* from "./q2t_mmap_and_prelude_skip"

  // Mutant 1: Admit corrupted/unaligned sidecar file
  action stepCorruptSidecarAdmitted: bool = all {
    sidecarMapped' = true,
    sidecarHeaderValid' = false,
    sidecarAligned4k' = sidecarAligned4k,
    metalBufReleased' = false,
    munmapDone' = false,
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

  // Mutant 2: Dispatch 1-SG FP16 AMX kernel under Audit0ULP
  action stepAmxUnderAudit0Ulp: bool = all {
    sidecarMapped' = sidecarMapped,
    sidecarHeaderValid' = sidecarHeaderValid,
    sidecarAligned4k' = sidecarAligned4k,
    metalBufReleased' = metalBufReleased,
    munmapDone' = munmapDone,
    anonQ2tWeightMb' = 0,
    peakStagingMb' = peakStagingMb,
    audit0Ulp' = true,
    amx1SgActive' = true,
    scaleAbs' = 1,
    usedFmaUnpack' = true,
    oobSentinelIntact' = oobSentinelIntact,
    stageMode' = stageMode,
    preludeCore0Ready' = preludeCore0Ready,
    codaSsmRestored' = codaSsmRestored,
    preludeRingIntact' = preludeRingIntact,
    outputExactT3' = outputExactT3,
    liveSsmSlots' = liveSsmSlots,
    preludeSkips' = preludeSkips
  }

  // Mutant 3: Use fused FMA unpack with |s| >= 32 (FP16 overflow!)
  action stepFmaOverflowUnchecked: bool = all {
    sidecarMapped' = sidecarMapped,
    sidecarHeaderValid' = sidecarHeaderValid,
    sidecarAligned4k' = sidecarAligned4k,
    metalBufReleased' = metalBufReleased,
    munmapDone' = munmapDone,
    anonQ2tWeightMb' = 0,
    peakStagingMb' = peakStagingMb,
    audit0Ulp' = false,
    amx1SgActive' = true,
    scaleAbs' = 64,
    usedFmaUnpack' = true,
    oobSentinelIntact' = oobSentinelIntact,
    stageMode' = stageMode,
    preludeCore0Ready' = preludeCore0Ready,
    codaSsmRestored' = codaSsmRestored,
    preludeRingIntact' = preludeRingIntact,
    outputExactT3' = outputExactT3,
    liveSsmSlots' = liveSsmSlots,
    preludeSkips' = preludeSkips
  }

  // Mutant 4: Launch RESUME_CORE1 without restoring Coda SSM from pre-draft state
  action stepSkipCodaSsmRestoreOnResume: bool = all {
    preludeCore0Ready,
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
    codaSsmRestored' = false,
    preludeRingIntact' = true,
    outputExactT3' = false,
    liveSsmSlots' = liveSsmSlots,
    preludeSkips' = preludeSkips + 1
  }

  // Mutant 5: munmap sidecar backing BEFORE releasing Metal NoCopy MTLBuffer (UAF!)
  action stepMunmapBeforeMetalRelease: bool = all {
    sidecarMapped,
    sidecarMapped' = false,
    sidecarHeaderValid' = sidecarHeaderValid,
    sidecarAligned4k' = sidecarAligned4k,
    metalBufReleased' = false,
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

  run m1CorruptSidecarAdmittedTest =
    init.then(stepCorruptSidecarAdmitted).expect(not(invSidecarFailClosedAndAligned))

  run m2AmxUnderAudit0UlpTest =
    init.then(stepAmxUnderAudit0Ulp).expect(not(invAmxAuditCustodyAndFmaGuard))

  run m3FmaOverflowUncheckedTest =
    init.then(stepFmaOverflowUnchecked).expect(not(invAmxAuditCustodyAndFmaGuard))

  run m4SkipCodaSsmRestoreTest =
    init
      .then(capturePreludeCore0(true))
      .then(stepSkipCodaSsmRestoreOnResume)
      .expect(not(invCodaRestoreAndSplitRollbackExact))

  run m5MunmapBeforeMetalReleaseTest =
    init
      .then(buildAndMapSidecar(true, true))
      .then(stepMunmapBeforeMetalRelease)
      .expect(not(invSidecarFailClosedAndAligned))

  run validQ2tMmapAndPreludeSkipTest =
    init
      .then(buildAndMapSidecar(true, true))
      .then(dispatchQ2tGemm(true, 13, 64))
      .then(dispatchQ2tGemm(false, 5, 16))
      .then(dispatchQ2tGemm(false, 13, 64))
      .then(capturePreludeCore0(true))
      .then(resumeCore1AndCommit(true))
      .then(capturePreludeCore0(false))
      .then(resumeCore1AndCommit(false))
      .then(destroySidecarClean)
      .expect(invAll and preludeSkips == 2 and anonQ2tWeightMb == 0 and liveSsmSlots == 1)
}
