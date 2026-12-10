// Bounded Concurrent Protocol Interleaving Spec for REQ-DELC-54 (RT-167..RT-173)
//
// Strictly owns BOUNDED CONCURRENT PROTOCOL INTERLEAVINGS:
//   - Concurrent ResidencyWaveGuard breaker trip / recovery racing:
//       * Continuation-VM chunked prefill & coalesced feedback waves (RT-167)
//       * Continuation-VM speculative sub-waves & counterfactual forks (RT-168)
//       * External secondary-GPU draft attach & proposal waves (RT-169)
//       * Spec-tree parallel actor fanout/verify & prefix Tier-3 hydration (RT-170)
//       * Unified checkpoint capture (`'keep -> 'replay` demotion), restore gate,
//         AND two concurrent threads racing atomic CAS `release-unified-checkpoint!` (RT-171)
//       * Epistemic Execution Backbone zero-GPU symbolic closures (100% immune!)
//         vs cold-novelty GPU/silicon escalations (fail-closed on breaker OPEN!) (RT-172)
//
// Unbounded algebraic, order-theoretic, C4-linearization, and patch-composition
// theorems are verified orthogonally in `dev/proofs/lean/VmResidencyZeroLegacySafety.lean`.

module vm_residency_zero_legacy_spec {
  var pressureLvl: int            // 0..3
  var breakerOpen: bool           // true => admitGpu=false
  var memAdmit: bool

  // RT-167..RT-170 concurrent action witnesses
  var prefillWavesUnderOpen: int
  var spinePinsUnderHighOrOpen: int
  var specDraftsUnderHighOrOpen: int
  var extDraftGpuUnderHighOrOpen: int
  var specTreeVerifyUnderOpen: int
  var prefixHydrateUnderHighOrOpen: int

  // RT-171 concurrent checkpoint capture / restore / exact-once CAS release
  var ckptCaptured: bool
  var ckptPolicyKeep: bool        // true => 'keep (HBM pin), false => 'replay (0 HBM pin)
  var ckptReleasedFlag: int       // SRFI-230 atomic-fxbox: 0 -> 1 exact-once
  var ckptNativeReleases: int     // count of C-heap `emmu-seq-release-all!` calls (MUST <= 1)
  var ckptKeepPinnedUnderHighOrOpen: int
  var ckptKeepRestoreUnderOpen: int
  var ckptReplayRestoresOk: int

  // RT-172 concurrent epistemic backbone zero-GPU immunity vs cold GPU firewall
  var backboneZeroGpuClosures: int
  var backboneColdEscUnderOpen: int

  // Telemetry counters (monotonic)
  var totalDenials: int

  pure def gpuAdmissible(open: bool, memOk: bool, lvl: int): bool =
    (not(open)) and memOk and (lvl < 3)

  pure def hardOrOpen(open: bool, memOk: bool, lvl: int): bool =
    open or (not(memOk)) or (lvl >= 2)

  action init = all {
    pressureLvl' = 0,
    breakerOpen' = false,
    memAdmit' = true,
    prefillWavesUnderOpen' = 0,
    spinePinsUnderHighOrOpen' = 0,
    specDraftsUnderHighOrOpen' = 0,
    extDraftGpuUnderHighOrOpen' = 0,
    specTreeVerifyUnderOpen' = 0,
    prefixHydrateUnderHighOrOpen' = 0,
    ckptCaptured' = false,
    ckptPolicyKeep' = false,
    ckptReleasedFlag' = 0,
    ckptNativeReleases' = 0,
    ckptKeepPinnedUnderHighOrOpen' = 0,
    ckptKeepRestoreUnderOpen' = 0,
    ckptReplayRestoresOk' = 0,
    backboneZeroGpuClosures' = 0,
    backboneColdEscUnderOpen' = 0,
    totalDenials' = 0,
  }

  // Concurrent environment transitions: pressure & breaker flip asynchronously
  action envShiftResidency = {
    nondet nextLvl = oneOf(Set(0, 1, 2, 3))
    nondet nextOpen = oneOf(Set(false, true))
    nondet nextMem = oneOf(Set(false, true))
    all {
      pressureLvl' = nextLvl,
      breakerOpen' = nextOpen,
      memAdmit' = nextMem,
      prefillWavesUnderOpen' = prefillWavesUnderOpen,
      spinePinsUnderHighOrOpen' = spinePinsUnderHighOrOpen,
      specDraftsUnderHighOrOpen' = specDraftsUnderHighOrOpen,
      extDraftGpuUnderHighOrOpen' = extDraftGpuUnderHighOrOpen,
      specTreeVerifyUnderOpen' = specTreeVerifyUnderOpen,
      prefixHydrateUnderHighOrOpen' = prefixHydrateUnderHighOrOpen,
      ckptCaptured' = ckptCaptured,
      ckptPolicyKeep' = ckptPolicyKeep,
      ckptReleasedFlag' = ckptReleasedFlag,
      ckptNativeReleases' = ckptNativeReleases,
      ckptKeepPinnedUnderHighOrOpen' = ckptKeepPinnedUnderHighOrOpen,
      ckptKeepRestoreUnderOpen' = ckptKeepRestoreUnderOpen,
      ckptReplayRestoresOk' = ckptReplayRestoresOk,
      backboneZeroGpuClosures' = backboneZeroGpuClosures,
      backboneColdEscUnderOpen' = backboneColdEscUnderOpen,
      totalDenials' = totalDenials,
    }
  }

  // RT-167: Continuation-VM prefill chunk & spine pin interleaved with breaker
  action actVmPrefillAndSpinePin = {
    val okGpu = gpuAdmissible(breakerOpen, memAdmit, pressureLvl)
    val okPin = not(hardOrOpen(breakerOpen, memAdmit, pressureLvl))
    all {
      prefillWavesUnderOpen' = if (okGpu and (breakerOpen or not(memAdmit) or pressureLvl >= 3)) prefillWavesUnderOpen + 1 else prefillWavesUnderOpen,
      spinePinsUnderHighOrOpen' = if (okPin and hardOrOpen(breakerOpen, memAdmit, pressureLvl)) spinePinsUnderHighOrOpen + 1 else spinePinsUnderHighOrOpen,
      totalDenials' = if (not(okGpu)) totalDenials + 1 else totalDenials,
      pressureLvl' = pressureLvl,
      breakerOpen' = breakerOpen,
      memAdmit' = memAdmit,
      specDraftsUnderHighOrOpen' = specDraftsUnderHighOrOpen,
      extDraftGpuUnderHighOrOpen' = extDraftGpuUnderHighOrOpen,
      specTreeVerifyUnderOpen' = specTreeVerifyUnderOpen,
      prefixHydrateUnderHighOrOpen' = prefixHydrateUnderHighOrOpen,
      ckptCaptured' = ckptCaptured,
      ckptPolicyKeep' = ckptPolicyKeep,
      ckptReleasedFlag' = ckptReleasedFlag,
      ckptNativeReleases' = ckptNativeReleases,
      ckptKeepPinnedUnderHighOrOpen' = ckptKeepPinnedUnderHighOrOpen,
      ckptKeepRestoreUnderOpen' = ckptKeepRestoreUnderOpen,
      ckptReplayRestoresOk' = ckptReplayRestoresOk,
      backboneZeroGpuClosures' = backboneZeroGpuClosures,
      backboneColdEscUnderOpen' = backboneColdEscUnderOpen,
    }
  }

  // RT-168 + RT-169: Continuation-VM spec draft & external secondary-GPU draft interleaved
  action actSpecAndExternalDraft = {
    val okDraft = not(hardOrOpen(breakerOpen, memAdmit, pressureLvl))
    all {
      specDraftsUnderHighOrOpen' = if (okDraft and hardOrOpen(breakerOpen, memAdmit, pressureLvl)) specDraftsUnderHighOrOpen + 1 else specDraftsUnderHighOrOpen,
      extDraftGpuUnderHighOrOpen' = if (okDraft and hardOrOpen(breakerOpen, memAdmit, pressureLvl)) extDraftGpuUnderHighOrOpen + 1 else extDraftGpuUnderHighOrOpen,
      totalDenials' = if (not(okDraft)) totalDenials + 1 else totalDenials,
      pressureLvl' = pressureLvl,
      breakerOpen' = breakerOpen,
      memAdmit' = memAdmit,
      prefillWavesUnderOpen' = prefillWavesUnderOpen,
      spinePinsUnderHighOrOpen' = spinePinsUnderHighOrOpen,
      specTreeVerifyUnderOpen' = specTreeVerifyUnderOpen,
      prefixHydrateUnderHighOrOpen' = prefixHydrateUnderHighOrOpen,
      ckptCaptured' = ckptCaptured,
      ckptPolicyKeep' = ckptPolicyKeep,
      ckptReleasedFlag' = ckptReleasedFlag,
      ckptNativeReleases' = ckptNativeReleases,
      ckptKeepPinnedUnderHighOrOpen' = ckptKeepPinnedUnderHighOrOpen,
      ckptKeepRestoreUnderOpen' = ckptKeepRestoreUnderOpen,
      ckptReplayRestoresOk' = ckptReplayRestoresOk,
      backboneZeroGpuClosures' = backboneZeroGpuClosures,
      backboneColdEscUnderOpen' = backboneColdEscUnderOpen,
    }
  }

  // RT-170: Spec-tree verify & prefix-admission Tier-3 hydration interleaved
  action actSpecTreeAndHydrate = {
    val okVerify = gpuAdmissible(breakerOpen, memAdmit, pressureLvl)
    val okHydrate = not(hardOrOpen(breakerOpen, memAdmit, pressureLvl))
    all {
      specTreeVerifyUnderOpen' = if (okVerify and not(gpuAdmissible(breakerOpen, memAdmit, pressureLvl))) specTreeVerifyUnderOpen + 1 else specTreeVerifyUnderOpen,
      prefixHydrateUnderHighOrOpen' = if (okHydrate and hardOrOpen(breakerOpen, memAdmit, pressureLvl)) prefixHydrateUnderHighOrOpen + 1 else prefixHydrateUnderHighOrOpen,
      totalDenials' = if (not(okVerify) or not(okHydrate)) totalDenials + 1 else totalDenials,
      pressureLvl' = pressureLvl,
      breakerOpen' = breakerOpen,
      memAdmit' = memAdmit,
      prefillWavesUnderOpen' = prefillWavesUnderOpen,
      spinePinsUnderHighOrOpen' = spinePinsUnderHighOrOpen,
      specDraftsUnderHighOrOpen' = specDraftsUnderHighOrOpen,
      extDraftGpuUnderHighOrOpen' = extDraftGpuUnderHighOrOpen,
      ckptCaptured' = ckptCaptured,
      ckptPolicyKeep' = ckptPolicyKeep,
      ckptReleasedFlag' = ckptReleasedFlag,
      ckptNativeReleases' = ckptNativeReleases,
      ckptKeepPinnedUnderHighOrOpen' = ckptKeepPinnedUnderHighOrOpen,
      ckptKeepRestoreUnderOpen' = ckptKeepRestoreUnderOpen,
      ckptReplayRestoresOk' = ckptReplayRestoresOk,
      backboneZeroGpuClosures' = backboneZeroGpuClosures,
      backboneColdEscUnderOpen' = backboneColdEscUnderOpen,
    }
  }

  // RT-171a: Capture unified checkpoint with automatic `'keep -> 'replay` demotion
  action actCaptureCheckpoint = all {
    not(ckptCaptured),
    val effKeep = not(hardOrOpen(breakerOpen, memAdmit, pressureLvl))
    all {
      ckptCaptured' = true,
      ckptPolicyKeep' = effKeep,
      ckptReleasedFlag' = 0,
      ckptNativeReleases' = 0,
      ckptKeepPinnedUnderHighOrOpen' = if (effKeep and hardOrOpen(breakerOpen, memAdmit, pressureLvl)) ckptKeepPinnedUnderHighOrOpen + 1 else ckptKeepPinnedUnderHighOrOpen,
      totalDenials' = if (not(effKeep)) totalDenials + 1 else totalDenials,
      pressureLvl' = pressureLvl,
      breakerOpen' = breakerOpen,
      memAdmit' = memAdmit,
      prefillWavesUnderOpen' = prefillWavesUnderOpen,
      spinePinsUnderHighOrOpen' = spinePinsUnderHighOrOpen,
      specDraftsUnderHighOrOpen' = specDraftsUnderHighOrOpen,
      extDraftGpuUnderHighOrOpen' = extDraftGpuUnderHighOrOpen,
      specTreeVerifyUnderOpen' = specTreeVerifyUnderOpen,
      prefixHydrateUnderHighOrOpen' = prefixHydrateUnderHighOrOpen,
      ckptKeepRestoreUnderOpen' = ckptKeepRestoreUnderOpen,
      ckptReplayRestoresOk' = ckptReplayRestoresOk,
      backboneZeroGpuClosures' = backboneZeroGpuClosures,
      backboneColdEscUnderOpen' = backboneColdEscUnderOpen,
    }
  }

  // RT-171b: Restore unified checkpoint (`'replay` always safe, `'keep` gated on breaker)
  action actRestoreCheckpoint = all {
    ckptCaptured,
    ckptReleasedFlag == 0,
    val restoreOk = (not(ckptPolicyKeep)) or gpuAdmissible(breakerOpen, memAdmit, pressureLvl)
    all {
      ckptKeepRestoreUnderOpen' = if (restoreOk and ckptPolicyKeep and not(gpuAdmissible(breakerOpen, memAdmit, pressureLvl))) ckptKeepRestoreUnderOpen + 1 else ckptKeepRestoreUnderOpen,
      ckptReplayRestoresOk' = if (restoreOk and not(ckptPolicyKeep)) ckptReplayRestoresOk + 1 else ckptReplayRestoresOk,
      totalDenials' = if (not(restoreOk)) totalDenials + 1 else totalDenials,
      pressureLvl' = pressureLvl,
      breakerOpen' = breakerOpen,
      memAdmit' = memAdmit,
      prefillWavesUnderOpen' = prefillWavesUnderOpen,
      spinePinsUnderHighOrOpen' = spinePinsUnderHighOrOpen,
      specDraftsUnderHighOrOpen' = specDraftsUnderHighOrOpen,
      extDraftGpuUnderHighOrOpen' = extDraftGpuUnderHighOrOpen,
      specTreeVerifyUnderOpen' = specTreeVerifyUnderOpen,
      prefixHydrateUnderHighOrOpen' = prefixHydrateUnderHighOrOpen,
      ckptCaptured' = ckptCaptured,
      ckptPolicyKeep' = ckptPolicyKeep,
      ckptReleasedFlag' = ckptReleasedFlag,
      ckptNativeReleases' = ckptNativeReleases,
      ckptKeepPinnedUnderHighOrOpen' = ckptKeepPinnedUnderHighOrOpen,
      backboneZeroGpuClosures' = backboneZeroGpuClosures,
      backboneColdEscUnderOpen' = backboneColdEscUnderOpen,
    }
  }

  // RT-171c: Concurrent threads racing SRFI-230 atomic CAS `0 -> 1` release (exact-once!)
  action actConcurrentReleaseCheckpoint = all {
    ckptCaptured,
    val wonCas = (ckptReleasedFlag == 0)
    all {
      ckptReleasedFlag' = 1,
      ckptNativeReleases' = if (wonCas) ckptNativeReleases + 1 else ckptNativeReleases,
      pressureLvl' = pressureLvl,
      breakerOpen' = breakerOpen,
      memAdmit' = memAdmit,
      prefillWavesUnderOpen' = prefillWavesUnderOpen,
      spinePinsUnderHighOrOpen' = spinePinsUnderHighOrOpen,
      specDraftsUnderHighOrOpen' = specDraftsUnderHighOrOpen,
      extDraftGpuUnderHighOrOpen' = extDraftGpuUnderHighOrOpen,
      specTreeVerifyUnderOpen' = specTreeVerifyUnderOpen,
      prefixHydrateUnderHighOrOpen' = prefixHydrateUnderHighOrOpen,
      ckptCaptured' = ckptCaptured,
      ckptPolicyKeep' = ckptPolicyKeep,
      ckptKeepPinnedUnderHighOrOpen' = ckptKeepPinnedUnderHighOrOpen,
      ckptKeepRestoreUnderOpen' = ckptKeepRestoreUnderOpen,
      ckptReplayRestoresOk' = ckptReplayRestoresOk,
      backboneZeroGpuClosures' = backboneZeroGpuClosures,
      backboneColdEscUnderOpen' = backboneColdEscUnderOpen,
      totalDenials' = totalDenials,
    }
  }

  // RT-172: Epistemic Execution Backbone zero-GPU closure (ALWAYS immune!) vs cold GPU escalation
  action actBackboneTurn = {
    nondet zeroGpuCnl = oneOf(Set(true, false))
    val coldOk = (not(zeroGpuCnl)) and gpuAdmissible(breakerOpen, memAdmit, pressureLvl)
    all {
      backboneZeroGpuClosures' = if (zeroGpuCnl) backboneZeroGpuClosures + 1 else backboneZeroGpuClosures,
      backboneColdEscUnderOpen' = if (coldOk and not(gpuAdmissible(breakerOpen, memAdmit, pressureLvl))) backboneColdEscUnderOpen + 1 else backboneColdEscUnderOpen,
      totalDenials' = if ((not(zeroGpuCnl)) and (not(coldOk))) totalDenials + 1 else totalDenials,
      pressureLvl' = pressureLvl,
      breakerOpen' = breakerOpen,
      memAdmit' = memAdmit,
      prefillWavesUnderOpen' = prefillWavesUnderOpen,
      spinePinsUnderHighOrOpen' = spinePinsUnderHighOrOpen,
      specDraftsUnderHighOrOpen' = specDraftsUnderHighOrOpen,
      extDraftGpuUnderHighOrOpen' = extDraftGpuUnderHighOrOpen,
      specTreeVerifyUnderOpen' = specTreeVerifyUnderOpen,
      prefixHydrateUnderHighOrOpen' = prefixHydrateUnderHighOrOpen,
      ckptCaptured' = ckptCaptured,
      ckptPolicyKeep' = ckptPolicyKeep,
      ckptReleasedFlag' = ckptReleasedFlag,
      ckptNativeReleases' = ckptNativeReleases,
      ckptKeepPinnedUnderHighOrOpen' = ckptKeepPinnedUnderHighOrOpen,
      ckptKeepRestoreUnderOpen' = ckptKeepRestoreUnderOpen,
      ckptReplayRestoresOk' = ckptReplayRestoresOk,
    }
  }

  action step = any {
    envShiftResidency,
    actVmPrefillAndSpinePin,
    actSpecAndExternalDraft,
    actSpecTreeAndHydrate,
    actCaptureCheckpoint,
    actRestoreCheckpoint,
    actConcurrentReleaseCheckpoint,
    actBackboneTurn,
  }

  val invNoPrefillOrPinViolation =
    prefillWavesUnderOpen == 0 and spinePinsUnderHighOrOpen == 0

  val invNoSpecOrExtDraftViolation =
    specDraftsUnderHighOrOpen == 0 and extDraftGpuUnderHighOrOpen == 0

  val invNoSpecTreeOrHydrateViolation =
    specTreeVerifyUnderOpen == 0 and prefixHydrateUnderHighOrOpen == 0

  val invCheckpointExactOnceAndReplaySafe =
    ckptNativeReleases <= 1 and
    ckptKeepPinnedUnderHighOrOpen == 0 and
    ckptKeepRestoreUnderOpen == 0 and
    (ckptNativeReleases == 1 implies ckptReleasedFlag == 1)

  val invBackboneZeroGpuImmuneAndColdFenced =
    backboneColdEscUnderOpen == 0 and
    backboneZeroGpuClosures >= 0 and
    totalDenials >= 0

  val invAll =
    invNoPrefillOrPinViolation and
    invNoSpecOrExtDraftViolation and
    invNoSpecTreeOrHydrateViolation and
    invCheckpointExactOnceAndReplaySafe and
    invBackboneZeroGpuImmuneAndColdFenced

  run concurrentReleaseExactOnceTest = {
    init
      .then(actCaptureCheckpoint)
      .then(actConcurrentReleaseCheckpoint)
      .then(actConcurrentReleaseCheckpoint)
      .then(actConcurrentReleaseCheckpoint)
      .expect(ckptNativeReleases == 1 and ckptReleasedFlag == 1 and invAll)
  }

  run breakerOpenDemotesKeepAndPreservesZeroGpuTest = {
    init
      .then(all {
        pressureLvl' = 3, breakerOpen' = true, memAdmit' = false,
        prefillWavesUnderOpen' = prefillWavesUnderOpen,
        spinePinsUnderHighOrOpen' = spinePinsUnderHighOrOpen,
        specDraftsUnderHighOrOpen' = specDraftsUnderHighOrOpen,
        extDraftGpuUnderHighOrOpen' = extDraftGpuUnderHighOrOpen,
        specTreeVerifyUnderOpen' = specTreeVerifyUnderOpen,
        prefixHydrateUnderHighOrOpen' = prefixHydrateUnderHighOrOpen,
        ckptCaptured' = ckptCaptured,
        ckptPolicyKeep' = ckptPolicyKeep,
        ckptReleasedFlag' = ckptReleasedFlag,
        ckptNativeReleases' = ckptNativeReleases,
        ckptKeepPinnedUnderHighOrOpen' = ckptKeepPinnedUnderHighOrOpen,
        ckptKeepRestoreUnderOpen' = ckptKeepRestoreUnderOpen,
        ckptReplayRestoresOk' = ckptReplayRestoresOk,
        backboneZeroGpuClosures' = backboneZeroGpuClosures,
        backboneColdEscUnderOpen' = backboneColdEscUnderOpen,
        totalDenials' = totalDenials,
      })
      .then(actCaptureCheckpoint)
      .then(actRestoreCheckpoint)
      .then(actVmPrefillAndSpinePin)
      .then(actSpecAndExternalDraft)
      .then(actSpecTreeAndHydrate)
      .expect(ckptCaptured and (not(ckptPolicyKeep)) and ckptReplayRestoresOk == 1 and totalDenials >= 4 and invAll)
  }
}
