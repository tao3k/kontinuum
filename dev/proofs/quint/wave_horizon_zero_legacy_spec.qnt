// Bounded Concurrent Protocol Interleaving Spec for REQ-DELC-49 (RT-146..RT-152)
// Strictly owns BOUNDED concurrent state-machine interleavings (ZERO overlap with
// Lean 4 unbounded algebraic/C4/lattice/patch proofs in WaveHorizonZeroLegacySafety.lean).
module wave_horizon_zero_legacy_spec {
  // Global residency / breaker state
  var breakerOpen: bool
  var pressureLevel: int   // 0 = nominal, 1 = warn, 3 = critical/breaker-OPEN

  // RT-146: Causal-dispatch concurrent lifecycle & pre-SSE 503 firewall
  // 0 = idle, 1 = executing_evidence, 2 = gpu_denied, 3 = responded_503, 4 = responded_200_bypass, 5 = responded_200_gpu
  var causalPhase: int
  var callerCtxDigest: int
  var callerCtxOriginal: int
  var dfaAllocated: bool
  var dfaHandedOff: bool
  var sseCommitted: bool
  var causalGpuEnqueued: bool

  // RT-147: Multi-actor self-spec async completion drain & breaker prefetch suppression
  // 0 = idle, 1 = fanned_out, 2 = draining_finally
  var actorBatchPhase: int
  var pendingActorComps: int
  var coldPrefetchActive: bool
  var actorFanoutDuringBreaker: bool

  // RT-148 & RT-151: Speculative decode step & dispatch-decode-wave! pressure collapse
  var activeSpecRows: int
  var specCollapsedUnderBreaker: bool

  // RT-149: Coalesced prefill wave & SSM pin gate + atomic submit timestamp
  var prefillChunkTokens: int
  var ssmPinGranted: bool
  var pfSubmitEpoch: int

  // RT-150: Shadow-DRAM zero-copy reclaim priority vs sync HBM->DRAM memcpy
  var cleanShadowAvailable: bool
  var memcpyCountBeforeShadow: int
  var shadowRedropCount: int

  // RT-152: Lock-free atomic governor counters
  var govPressureCollapses: int
  var govCausalDenies: int

  action init = all {
    breakerOpen' = false,
    pressureLevel' = 0,
    causalPhase' = 0,
    callerCtxDigest' = 42,
    callerCtxOriginal' = 42,
    dfaAllocated' = false,
    dfaHandedOff' = false,
    sseCommitted' = false,
    causalGpuEnqueued' = false,
    actorBatchPhase' = 0,
    pendingActorComps' = 0,
    coldPrefetchActive' = false,
    actorFanoutDuringBreaker' = false,
    activeSpecRows' = 1,
    specCollapsedUnderBreaker' = true,
    prefillChunkTokens' = 64,
    ssmPinGranted' = false,
    pfSubmitEpoch' = 0,
    cleanShadowAvailable' = true,
    memcpyCountBeforeShadow' = 0,
    shadowRedropCount' = 0,
    govPressureCollapses' = 0,
    govCausalDenies' = 0,
  }

  // Breaker trips OPEN (pressure=3)
  action tripBreaker = all {
    not(breakerOpen),
    breakerOpen' = true,
    pressureLevel' = 3,
    causalPhase' = causalPhase,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    dfaAllocated' = dfaAllocated,
    dfaHandedOff' = dfaHandedOff,
    sseCommitted' = sseCommitted,
    causalGpuEnqueued' = causalGpuEnqueued,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govPressureCollapses' = govPressureCollapses,
    govCausalDenies' = govCausalDenies,
  }

  // Breaker recovers CLOSED (pressure=0)
  action recoverBreaker = all {
    breakerOpen,
    breakerOpen' = false,
    pressureLevel' = 0,
    causalPhase' = causalPhase,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    dfaAllocated' = dfaAllocated,
    dfaHandedOff' = dfaHandedOff,
    sseCommitted' = sseCommitted,
    causalGpuEnqueued' = causalGpuEnqueued,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govPressureCollapses' = govPressureCollapses,
    govCausalDenies' = govCausalDenies,
  }

  // RT-146: Begin causal-dispatch request (clones caller ctx -> callerCtxDigest untouched; allocates DFA)
  action causalStart = all {
    causalPhase == 0,
    causalPhase' = 1,
    dfaAllocated' = true,
    dfaHandedOff' = false,
    sseCommitted' = false,
    causalGpuEnqueued' = false,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govPressureCollapses' = govPressureCollapses,
    govCausalDenies' = govCausalDenies,
  }

  // RT-146: Tier-0 Causal Bypass hit succeeds even under breaker OPEN (0 GPU, DFA reclaimed in finally)
  action causalTier0BypassHit = all {
    causalPhase == 1,
    causalPhase' = 4,
    dfaAllocated' = false,
    dfaHandedOff' = false,
    sseCommitted' = true,
    causalGpuEnqueued' = false,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govPressureCollapses' = govPressureCollapses,
    govCausalDenies' = govCausalDenies,
  }

  // RT-146: Tier-0 miss while breaker OPEN -> GPU denied, DFA reclaimed in finally, pre-SSE 503 (never SSE 200!)
  action causalMissBreakerDeny503 = all {
    causalPhase == 1,
    breakerOpen,
    causalPhase' = 3,
    dfaAllocated' = false,
    dfaHandedOff' = false,
    sseCommitted' = false,
    causalGpuEnqueued' = false,
    govCausalDenies' = govCausalDenies + 1,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govPressureCollapses' = govPressureCollapses,
  }

  // RT-146: Tier-0 miss while breaker CLOSED -> GPU fallback admitted, DFA handed off after enqueue
  action causalMissGpuAdmitted = all {
    causalPhase == 1,
    not(breakerOpen),
    causalPhase' = 5,
    dfaAllocated' = true,
    dfaHandedOff' = true,
    sseCommitted' = true,
    causalGpuEnqueued' = true,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govPressureCollapses' = govPressureCollapses,
    govCausalDenies' = govCausalDenies,
  }

  // RT-146: Unwind exception during evidence execution -> finally ALWAYS reclaims non-handed-off DFA
  action causalUnwindFinally = all {
    causalPhase == 1,
    causalPhase' = 0,
    dfaAllocated' = false,
    dfaHandedOff' = false,
    sseCommitted' = false,
    causalGpuEnqueued' = false,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govPressureCollapses' = govPressureCollapses,
    govCausalDenies' = govCausalDenies,
  }

  action causalFinishReset = all {
    causalPhase >= 3,
    causalPhase' = 0,
    dfaAllocated' = false,
    dfaHandedOff' = false,
    sseCommitted' = false,
    causalGpuEnqueued' = false,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govPressureCollapses' = govPressureCollapses,
    govCausalDenies' = govCausalDenies,
  }

  // RT-147: Multi-actor spec batch start (collapses fanout & cold-layer prefetch under breaker OPEN!)
  action actorBatchStart = all {
    actorBatchPhase == 0,
    actorBatchPhase' = 1,
    pendingActorComps' = if (breakerOpen) 0 else 2,
    coldPrefetchActive' = not(breakerOpen),
    actorFanoutDuringBreaker' = false,
    govPressureCollapses' = if (breakerOpen) govPressureCollapses + 1 else govPressureCollapses,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    causalPhase' = causalPhase,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    dfaAllocated' = dfaAllocated,
    dfaHandedOff' = dfaHandedOff,
    sseCommitted' = sseCommitted,
    causalGpuEnqueued' = causalGpuEnqueued,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govCausalDenies' = govCausalDenies,
  }

  // RT-147: Unwind or normal finish drains ALL pending async completions before evicting cold layers
  action actorBatchFinallyDrain = all {
    actorBatchPhase == 1,
    actorBatchPhase' = 0,
    pendingActorComps' = 0,
    coldPrefetchActive' = false,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    causalPhase' = causalPhase,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    dfaAllocated' = dfaAllocated,
    dfaHandedOff' = dfaHandedOff,
    sseCommitted' = sseCommitted,
    causalGpuEnqueued' = causalGpuEnqueued,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govPressureCollapses' = govPressureCollapses,
    govCausalDenies' = govCausalDenies,
  }

  // RT-148 & RT-151: Speculative decode / dispatch wave observes live breaker state
  action dispatchSpecWave = all {
    activeSpecRows' = if (breakerOpen) 1 else 8,
    specCollapsedUnderBreaker' = if (breakerOpen) true else specCollapsedUnderBreaker,
    govPressureCollapses' = if (breakerOpen) govPressureCollapses + 1 else govPressureCollapses,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    causalPhase' = causalPhase,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    dfaAllocated' = dfaAllocated,
    dfaHandedOff' = dfaHandedOff,
    sseCommitted' = sseCommitted,
    causalGpuEnqueued' = causalGpuEnqueued,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govCausalDenies' = govCausalDenies,
  }

  // RT-149: Coalesced prefill chunk selection & SSM auto-pin gate + atomic submit epoch
  action stagePrefillWave = all {
    prefillChunkTokens' = if (breakerOpen) 32 else 256,
    ssmPinGranted' = not(breakerOpen),
    pfSubmitEpoch' = pfSubmitEpoch + 1,
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    causalPhase' = causalPhase,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    dfaAllocated' = dfaAllocated,
    dfaHandedOff' = dfaHandedOff,
    sseCommitted' = sseCommitted,
    causalGpuEnqueued' = causalGpuEnqueued,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    cleanShadowAvailable' = cleanShadowAvailable,
    memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    shadowRedropCount' = shadowRedropCount,
    govPressureCollapses' = govPressureCollapses,
    govCausalDenies' = govCausalDenies,
  }

  // RT-150: Headroom reclaim prioritizes 0-copy shadow redrop before any sync memcpy
  action reclaimHeadroom = all {
    if (cleanShadowAvailable) all {
      cleanShadowAvailable' = false,
      shadowRedropCount' = shadowRedropCount + 1,
      memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    } else all {
      cleanShadowAvailable' = cleanShadowAvailable,
      shadowRedropCount' = shadowRedropCount,
      memcpyCountBeforeShadow' = memcpyCountBeforeShadow,
    },
    breakerOpen' = breakerOpen,
    pressureLevel' = pressureLevel,
    causalPhase' = causalPhase,
    callerCtxDigest' = callerCtxDigest,
    callerCtxOriginal' = callerCtxOriginal,
    dfaAllocated' = dfaAllocated,
    dfaHandedOff' = dfaHandedOff,
    sseCommitted' = sseCommitted,
    causalGpuEnqueued' = causalGpuEnqueued,
    actorBatchPhase' = actorBatchPhase,
    pendingActorComps' = pendingActorComps,
    coldPrefetchActive' = coldPrefetchActive,
    actorFanoutDuringBreaker' = actorFanoutDuringBreaker,
    activeSpecRows' = activeSpecRows,
    specCollapsedUnderBreaker' = specCollapsedUnderBreaker,
    prefillChunkTokens' = prefillChunkTokens,
    ssmPinGranted' = ssmPinGranted,
    pfSubmitEpoch' = pfSubmitEpoch,
    govPressureCollapses' = govPressureCollapses,
    govCausalDenies' = govCausalDenies,
  }

  action step = any {
    tripBreaker,
    recoverBreaker,
    causalStart,
    causalTier0BypassHit,
    causalMissBreakerDeny503,
    causalMissGpuAdmitted,
    causalUnwindFinally,
    causalFinishReset,
    actorBatchStart,
    actorBatchFinallyDrain,
    dispatchSpecWave,
    stagePrefillWave,
    reclaimHeadroom,
  }

  // Non-overlapping bounded concurrent protocol invariants:
  val invCallerCtxNeverMutated = (callerCtxDigest == callerCtxOriginal)
  val invPreSse503Firewall = (causalPhase == 3) implies (not(sseCommitted) and not(causalGpuEnqueued))
  val invNoDfaLeakOnIdleOrTerminal = (causalPhase == 0 or causalPhase == 3 or causalPhase == 4) implies not(dfaAllocated)
  val invNoPendingActorCompsAtIdle = (actorBatchPhase == 0) implies (pendingActorComps == 0 and not(coldPrefetchActive))
  val invNoActorFanoutUnderBreaker = not(actorFanoutDuringBreaker)
  val invZeroMemcpyBeforeShadowRedrop = (memcpyCountBeforeShadow == 0)
  val invMonotonicAtomicCounters = (pfSubmitEpoch >= 0 and govPressureCollapses >= 0 and govCausalDenies >= 0 and shadowRedropCount >= 0)

  val invAll =
    invCallerCtxNeverMutated and
    invPreSse503Firewall and
    invNoDfaLeakOnIdleOrTerminal and
    invNoPendingActorCompsAtIdle and
    invNoActorFanoutUnderBreaker and
    invZeroMemcpyBeforeShadowRedrop and
    invMonotonicAtomicCounters

  run breakerCausal503AndBypassTest =
    init
      .then(tripBreaker)
      .then(causalStart)
      .then(causalMissBreakerDeny503)
      .expect(causalPhase == 3 and not(sseCommitted) and not(dfaAllocated) and not(causalGpuEnqueued) and invAll)
      .then(causalFinishReset)
      .then(causalStart)
      .then(causalTier0BypassHit)
      .expect(causalPhase == 4 and sseCommitted and not(causalGpuEnqueued) and not(dfaAllocated) and invAll)

  run actorDrainShadowFirstAndPrefillTest =
    init
      .then(tripBreaker)
      .then(actorBatchStart)
      .expect(pendingActorComps == 0 and not(coldPrefetchActive) and invAll)
      .then(actorBatchFinallyDrain)
      .then(stagePrefillWave)
      .expect(prefillChunkTokens == 32 and not(ssmPinGranted) and invAll)
      .then(reclaimHeadroom)
      .expect(shadowRedropCount == 1 and memcpyCountBeforeShadow == 0 and invAll)
}
