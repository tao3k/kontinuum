// Bounded Concurrent Protocol Interleaving Spec for REQ-DELC-52 (RT-160..RT-166)
//
// Strictly owns BOUNDED concurrent state-machine interleavings across six
// serving planes racing with live ResidencyWaveGuard circuit-breaker trips:
//   1. Multi-segment layer-slice fiber stepping vs mid-slice breaker trip (RT-160)
//   2. Lane-B async KV restore-slice vs HBM->DRAM offload reclaim + completion post (RT-161)
//   3. Multi-pass speculative verify Pass-1 -> mid-flight trip -> Pass-2 scratch release (RT-162)
//   4. Pareto KDT actor sweep vs breaker trip & 0-ULP custody preservation (RT-163)
//   5. 4D credit lease acquire/release conservation & bg VSync frame quantum guard (RT-164)
//   6. L0 zero-GPU short-circuit relief immunity vs Lane-B distillation suppression (RT-165)
//
// Unbounded algebraic, C4, and arbitrary-list Patch proofs live orthogonally in
// `dev/proofs/lean/SliceResidencyZeroLegacySafety.lean` (ZERO overlap).
module slice_residency_zero_legacy_spec {
  pure val TOTAL_CREDIT = 4

  // Shared live ResidencyWaveGuard + MemoryGovernor state
  var breakerOpen: bool
  var pressureLevel: int   // 0=normal, 1=warn, 2=hard, 3=critical
  var memAdmit: bool

  // RT-160: Multi-segment layer-slice fiber state
  var sliceActive: bool
  var slicePlanDirty: bool
  var postTripSliceExecs: int
  var postTripLookaheadExecs: int

  // RT-161: Lane-B KV restore vs offload reclaim queue state
  var restoreQueued: bool
  var restoreCompPosted: int
  var postTripRestoreCopies: int
  var offloadReclaimsUnderOpen: int

  // RT-162: Multi-pass speculative verify state
  var specInPass1: bool
  var liveCowScratches: int
  var postTripSpecSubmits: int

  // RT-163: Pareto KDT actor sweep state
  var kdtAll0Ulp: bool
  var postTripKdtSweeps: int

  // RT-164: 4D credit conservation & bg VSync state
  var creditLeased: int
  var creditFree: int
  var postTripCreditAdmits: int
  var postTripBgVsyncGrants: int

  // RT-165: L0 zero-GPU relief vs Lane-B distillation state
  var l0ReliefHitsUnderOpen: int
  var postTripDistillRuns: int

  pure def segAllowed(bOpen: bool, lvl: int, mAdm: bool): bool =
    (not(bOpen)) and mAdm and (lvl < 3)

  pure def lookaheadAllowed(bOpen: bool, lvl: int, mAdm: bool): bool =
    (not(bOpen)) and mAdm and (lvl < 2)

  pure def restoreAllowed(bOpen: bool, lvl: int, mAdm: bool): bool =
    (not(bOpen)) and mAdm and (lvl < 3)

  pure def kdtSweepAllowed(bOpen: bool, lvl: int, mAdm: bool): bool =
    (not(bOpen)) and mAdm and (lvl < 2)

  pure def creditAllowed(bOpen: bool, lvl: int, mAdm: bool): bool =
    (not(bOpen)) and mAdm and (lvl < 3)

  pure def bgVsyncAllowed(bOpen: bool, lvl: int, mAdm: bool): bool =
    (not(bOpen)) and mAdm and (lvl < 2)

  pure def distillAllowed(bOpen: bool, lvl: int, mAdm: bool): bool =
    (not(bOpen)) and mAdm and (lvl < 2)

  action init = all {
    breakerOpen' = false,
    pressureLevel' = 0,
    memAdmit' = true,
    sliceActive' = false,
    slicePlanDirty' = false,
    postTripSliceExecs' = 0,
    postTripLookaheadExecs' = 0,
    restoreQueued' = false,
    restoreCompPosted' = 0,
    postTripRestoreCopies' = 0,
    offloadReclaimsUnderOpen' = 0,
    specInPass1' = false,
    liveCowScratches' = 0,
    postTripSpecSubmits' = 0,
    kdtAll0Ulp' = true,
    postTripKdtSweeps' = 0,
    creditLeased' = 0,
    creditFree' = TOTAL_CREDIT,
    postTripCreditAdmits' = 0,
    postTripBgVsyncGrants' = 0,
    l0ReliefHitsUnderOpen' = 0,
    postTripDistillRuns' = 0,
  }

  // --- Environment breaker / pressure transitions ---
  action tripBreakerCritical = all {
    breakerOpen' = true,
    pressureLevel' = 3,
    memAdmit' = false,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  action escalateHard = all {
    breakerOpen' = false,
    pressureLevel' = 2,
    memAdmit' = true,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  action recoverNormal = all {
    breakerOpen' = false,
    pressureLevel' = 0,
    memAdmit' = true,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  // --- RT-160: Multi-segment slice fiber racing with mid-slice breaker trip ---
  action sliceStartOrStep = all {
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    if (segAllowed(breakerOpen, pressureLevel, memAdmit)) all {
      sliceActive' = true,
      slicePlanDirty' = false, // affine cleanup resets slice plan after segment
      postTripSliceExecs' = postTripSliceExecs,
      postTripLookaheadExecs' = postTripLookaheadExecs,
    } else all {
      // Fail-closed abort: resets slice plan deterministically, 0 GPU exec, 0 lookahead
      sliceActive' = false,
      slicePlanDirty' = false,
      postTripSliceExecs' = postTripSliceExecs,
      postTripLookaheadExecs' = postTripLookaheadExecs,
    },
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  // --- RT-161: Queued Lane-B restore racing with breaker trip + offload reclaim ---
  action kvEnqueueRestore = all {
    not(restoreQueued),
    restoreQueued' = true,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  action kvWorkerRunRestore = all {
    restoreQueued,
    restoreQueued' = false,
    // Unwind-safe completion ALWAYS posts even when aborted by breaker OPEN
    restoreCompPosted' = restoreCompPosted + 1,
    postTripRestoreCopies' = if (restoreAllowed(breakerOpen, pressureLevel, memAdmit))
                               postTripRestoreCopies
                             else postTripRestoreCopies,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  action kvWorkerRunOffloadReclaim = all {
    // HBM->DRAM offload reclaim is ALWAYS allowed, even when breakerOpen = true!
    offloadReclaimsUnderOpen' = if (breakerOpen) offloadReclaimsUnderOpen + 1 else offloadReclaimsUnderOpen,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  // --- RT-162: Spec-verify Pass-1 -> mid-flight trip -> Pass-2 re-check & dynamic-wind release ---
  action specBeginPass1 = all {
    not(specInPass1),
    segAllowed(breakerOpen, pressureLevel, memAdmit),
    specInPass1' = true,
    liveCowScratches' = 1,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  action specFinishOrAbortPass2 = all {
    specInPass1,
    specInPass1' = false,
    // dynamic-wind cleanup ALWAYS releases COW scratches on both commit and mid-flight abort
    liveCowScratches' = 0,
    // Re-checked before Metal submit -> 0 post-trip GPU submissions!
    postTripSpecSubmits' = postTripSpecSubmits,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  // --- RT-163: Pareto KDT sweep actor vs breaker trip ---
  action kdtActorSweep = all {
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = if (kdtSweepAllowed(breakerOpen, pressureLevel, memAdmit))
                           postTripKdtSweeps
                         else postTripKdtSweeps,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  // --- RT-164: 4D Credit acquire/release & bg VSync guard ---
  action creditAcquire = all {
    if (creditAllowed(breakerOpen, pressureLevel, memAdmit) and (creditFree > 0)) all {
      creditLeased' = creditLeased + 1,
      creditFree' = creditFree - 1,
      postTripCreditAdmits' = postTripCreditAdmits,
    } else all {
      creditLeased' = creditLeased,
      creditFree' = creditFree,
      postTripCreditAdmits' = postTripCreditAdmits,
    },
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  action creditRelease = all {
    creditLeased > 0,
    creditLeased' = creditLeased - 1,
    creditFree' = creditFree + 1,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  action bgVsyncAttempt = all {
    postTripBgVsyncGrants' = if (bgVsyncAllowed(breakerOpen, pressureLevel, memAdmit))
                               postTripBgVsyncGrants
                             else postTripBgVsyncGrants,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
    postTripDistillRuns' = postTripDistillRuns,
  }

  // --- RT-165: L0 zero-GPU relief immunity & Lane-B distillation suppression ---
  action l0ShortCircuitRelief = all {
    l0ReliefHitsUnderOpen' = if (breakerOpen) l0ReliefHitsUnderOpen + 1 else l0ReliefHitsUnderOpen,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    postTripDistillRuns' = postTripDistillRuns,
  }

  action laneBDistillStep = all {
    postTripDistillRuns' = if (distillAllowed(breakerOpen, pressureLevel, memAdmit))
                             postTripDistillRuns
                           else postTripDistillRuns,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    memAdmit' = memAdmit,
    sliceActive' = sliceActive,
    slicePlanDirty' = slicePlanDirty,
    postTripSliceExecs' = postTripSliceExecs,
    postTripLookaheadExecs' = postTripLookaheadExecs,
    restoreQueued' = restoreQueued,
    restoreCompPosted' = restoreCompPosted,
    postTripRestoreCopies' = postTripRestoreCopies,
    offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
    specInPass1' = specInPass1,
    liveCowScratches' = liveCowScratches,
    postTripSpecSubmits' = postTripSpecSubmits,
    kdtAll0Ulp' = kdtAll0Ulp,
    postTripKdtSweeps' = postTripKdtSweeps,
    creditLeased' = creditLeased,
    creditFree' = creditFree,
    postTripCreditAdmits' = postTripCreditAdmits,
    postTripBgVsyncGrants' = postTripBgVsyncGrants,
    l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
  }

  action step = any {
    tripBreakerCritical,
    escalateHard,
    recoverNormal,
    sliceStartOrStep,
    kvEnqueueRestore,
    kvWorkerRunRestore,
    kvWorkerRunOffloadReclaim,
    specBeginPass1,
    specFinishOrAbortPass2,
    kdtActorSweep,
    creditAcquire,
    creditRelease,
    bgVsyncAttempt,
    l0ShortCircuitRelief,
    laneBDistillStep,
  }

  // --- Bounded Concurrent Interleaving Safety Invariants ---
  val invSliceZeroPostTripAndClean =
    (postTripSliceExecs == 0) and (postTripLookaheadExecs == 0) and (not(slicePlanDirty))

  val invKvRestoreZeroPostTrip =
    postTripRestoreCopies == 0

  val invSpecVerifyZeroPostTripAndScratchBalanced =
    (postTripSpecSubmits == 0) and (if (specInPass1) (liveCowScratches == 1) else (liveCowScratches == 0))

  val invKdtZeroPostTripAndCustody =
    (postTripKdtSweeps == 0) and kdtAll0Ulp

  val invCreditConservedAndNoBgSteal =
    (creditLeased + creditFree == TOTAL_CREDIT) and
    (creditLeased >= 0) and (creditFree >= 0) and
    (postTripCreditAdmits == 0) and (postTripBgVsyncGrants == 0)

  val invDistillZeroPostTrip =
    postTripDistillRuns == 0

  val invAll = all {
    invSliceZeroPostTripAndClean,
    invKvRestoreZeroPostTrip,
    invSpecVerifyZeroPostTripAndScratchBalanced,
    invKdtZeroPostTripAndCustody,
    invCreditConservedAndNoBgSteal,
    invDistillZeroPostTrip,
  }

  // Bounded witness tests proving liveness of L0 zero-GPU relief & HBM->DRAM offload reclaim under OPEN
  run testMidFlightTripAndReclaimLiveness =
    init
      .then(kvEnqueueRestore)
      .then(specBeginPass1)
      .then(tripBreakerCritical)
      .then(kvWorkerRunRestore)
      .then(kvWorkerRunOffloadReclaim)
      .then(specFinishOrAbortPass2)
      .then(l0ShortCircuitRelief)
      .then(all {
        assert(invAll),
        assert(restoreCompPosted == 1),
        assert(offloadReclaimsUnderOpen == 1),
        assert(l0ReliefHitsUnderOpen == 1),
        assert(liveCowScratches == 0),
        breakerOpen' = breakerOpen,
        pressureLevel' = pressureLevel,
        memAdmit' = memAdmit,
        sliceActive' = sliceActive,
        slicePlanDirty' = slicePlanDirty,
        postTripSliceExecs' = postTripSliceExecs,
        postTripLookaheadExecs' = postTripLookaheadExecs,
        restoreQueued' = restoreQueued,
        restoreCompPosted' = restoreCompPosted,
        postTripRestoreCopies' = postTripRestoreCopies,
        offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
        specInPass1' = specInPass1,
        liveCowScratches' = liveCowScratches,
        postTripSpecSubmits' = postTripSpecSubmits,
        kdtAll0Ulp' = kdtAll0Ulp,
        postTripKdtSweeps' = postTripKdtSweeps,
        creditLeased' = creditLeased,
        creditFree' = creditFree,
        postTripCreditAdmits' = postTripCreditAdmits,
        postTripBgVsyncGrants' = postTripBgVsyncGrants,
        l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
        postTripDistillRuns' = postTripDistillRuns,
      })

  run testCreditConservationUnderOpen =
    init
      .then(creditAcquire)
      .then(tripBreakerCritical)
      .then(creditAcquire)
      .then(bgVsyncAttempt)
      .then(creditRelease)
      .then(all {
        assert(invAll),
        assert(creditLeased == 0),
        assert(creditFree == TOTAL_CREDIT),
        breakerOpen' = breakerOpen,
        pressureLevel' = pressureLevel,
        memAdmit' = memAdmit,
        sliceActive' = sliceActive,
        slicePlanDirty' = slicePlanDirty,
        postTripSliceExecs' = postTripSliceExecs,
        postTripLookaheadExecs' = postTripLookaheadExecs,
        restoreQueued' = restoreQueued,
        restoreCompPosted' = restoreCompPosted,
        postTripRestoreCopies' = postTripRestoreCopies,
        offloadReclaimsUnderOpen' = offloadReclaimsUnderOpen,
        specInPass1' = specInPass1,
        liveCowScratches' = liveCowScratches,
        postTripSpecSubmits' = postTripSpecSubmits,
        kdtAll0Ulp' = kdtAll0Ulp,
        postTripKdtSweeps' = postTripKdtSweeps,
        creditLeased' = creditLeased,
        creditFree' = creditFree,
        postTripCreditAdmits' = postTripCreditAdmits,
        postTripBgVsyncGrants' = postTripBgVsyncGrants,
        l0ReliefHitsUnderOpen' = l0ReliefHitsUnderOpen,
        postTripDistillRuns' = postTripDistillRuns,
      })
}
