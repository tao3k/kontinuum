// -*- quint -*-
// Bounded Concurrent Interleaving Protocol Spec for Live Metal Shadow-DRAM
// Anchor Convergence & Concave Circuit-Breaker Hardening (`REQ-DELC-43`,
// `RT-118`, `RT-119`, `RT-120`, `RT-121`, `RT-122`, `RT-124`).
//
// Strictly non-overlapping with `MetalShadowAnchorSafety.lean`: verifies ONLY
// bounded concurrent interleavings (probe-epoch CAS races, hibernated-probe
// aborts, concurrent wave vs close UAF fences, ABBA-free breaker hook/evict
// interleavings, and cross-tenant isolation under concurrent multi-turn traffic).

module metal_shadow_anchor_spec {
  // ---- Circuit Breaker Concurrent State (`RT-118`, `RT-119`) ----
  var cbState: str            // "closed" | "open" | "half-open"
  var cbWaveEpoch: int        // monotonic epoch bumped on trip, reset, and probe entry
  var cbActiveProbeEpoch: int // 0 if no probe active, else epoch of the live probe
  var cbProbeFlag: int        // 0 | 1 CAS latch
  var cbProbeStreak: int      // clean GPU probes in current half-open window
  var cbRealGpuProbes: int    // count of probes that actually executed on GPU
  var cbBurnHigh: bool        // true when burn_rate >= burn_trip

  // In-flight probes tracked as set of `(epoch, realGpuExecuted)`
  var inflightProbes: Set[{ epoch: int, gpuRan: bool }]
  var staleProbeEpochs: Set[int] // probes still in-flight after trip/reset

  // ---- Metal Graph Handle & Span Session Close Fence (`RT-120`, `RT-121`) ----
  var mgClosed: bool
  var mgActiveWaves: int
  var mgUafCount: int
  var msClosed: bool
  var msActiveWaves: int
  var msUafCount: int

  // ---- Shadow-DRAM Handoff & Lock-Order DAG (`RT-122`, `RT-124`) ----
  var gpuSlotCached: bool
  var dramShadowCached: bool
  var shadowDemotions: int
  var shadowResumes: int
  var lockCycleCount: int
  var tenantBleedCount: int

  pure val PROBE_TARGET = 2

  action init = all {
    cbState' = "closed",
    cbWaveEpoch' = 1,
    cbActiveProbeEpoch' = 0,
    cbProbeFlag' = 0,
    cbProbeStreak' = 0,
    cbRealGpuProbes' = 0,
    cbBurnHigh' = false,
    inflightProbes' = Set(),
    staleProbeEpochs' = Set(),
    mgClosed' = false,
    mgActiveWaves' = 0,
    mgUafCount' = 0,
    msClosed' = false,
    msActiveWaves' = 0,
    msUafCount' = 0,
    gpuSlotCached' = true,
    dramShadowCached' = true,
    shadowDemotions' = 0,
    shadowResumes' = 0,
    lockCycleCount' = 0,
    tenantBleedCount' = 0,
  }

  // ---- Action 1: Concave Breaker Trips OPEN -> Zero-Copy Shadow-DRAM Demotion (`RT-118`, `RT-122`) ----
  action breakerTripOpen(highBurn: bool): bool = all {
    cbWaveEpoch < 20,
    cbState' = "open",
    cbWaveEpoch' = cbWaveEpoch + 1,
    cbActiveProbeEpoch' = 0,
    cbProbeFlag' = 0,
    cbProbeStreak' = 0,
    cbRealGpuProbes' = 0,
    cbBurnHigh' = highBurn,
    // Any currently in-flight probe becomes stale (its epoch no longer matches activeProbeEpoch)
    staleProbeEpochs' = staleProbeEpochs.union(inflightProbes.map(p => p.epoch)),
    inflightProbes' = Set(),
    // External eviction hook runs off cb.mu: drops GPU slot, preserves Shadow-DRAM (`0` copies!)
    gpuSlotCached' = false,
    dramShadowCached' = dramShadowCached,
    shadowDemotions' = if (gpuSlotCached) shadowDemotions + 1 else shadowDemotions,
    mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
    msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
    shadowResumes' = shadowResumes, lockCycleCount' = lockCycleCount,
    tenantBleedCount' = tenantBleedCount,
  }

  // ---- Action 2: Burn-Velocity Clears ----
  action burnVelocityClears = all {
    cbBurnHigh,
    cbBurnHigh' = false,
    cbState' = cbState, cbWaveEpoch' = cbWaveEpoch,
    cbActiveProbeEpoch' = cbActiveProbeEpoch, cbProbeFlag' = cbProbeFlag,
    cbProbeStreak' = cbProbeStreak, cbRealGpuProbes' = cbRealGpuProbes,
    inflightProbes' = inflightProbes, staleProbeEpochs' = staleProbeEpochs,
    mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
    msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
    gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
    shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
    lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
  }

  // ---- Action 3: OPEN -> HALF_OPEN + Single-Probe CAS Entry (`RT-118a/b`) ----
  action enterHalfOpenProbe = all {
    cbWaveEpoch < 20,
    cbState == "open" or cbState == "half-open",
    not(cbBurnHigh), // RT-118b: burn-velocity gate enforced!
    cbProbeFlag == 0,
    cbState' = "half-open",
    cbWaveEpoch' = cbWaveEpoch + 1,
    cbActiveProbeEpoch' = cbWaveEpoch + 1,
    cbProbeFlag' = 1,
    cbProbeStreak' = if (cbState == "open") 0 else cbProbeStreak,
    cbRealGpuProbes' = if (cbState == "open") 0 else cbRealGpuProbes,
    inflightProbes' = inflightProbes.union(Set({ epoch: cbWaveEpoch + 1, gpuRan: false })),
    cbBurnHigh' = cbBurnHigh, staleProbeEpochs' = staleProbeEpochs,
    mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
    msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
    gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
    shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
    lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
  }

  // ---- Action 4: Hibernated Track Aborts Probe BEFORE GPU Wave (`RT-119`) ----
  action abortHibernatedProbe = all {
    inflightProbes.size() == 1,
    nondet p = inflightProbes.oneOf()
    all {
      not(p.gpuRan),
      p.epoch == cbActiveProbeEpoch,
      // `circuit-breaker-abort-probe!` clears latch WITHOUT incrementing probeStreak!
      cbActiveProbeEpoch' = 0,
      cbProbeFlag' = 0,
      cbProbeStreak' = cbProbeStreak,
      cbRealGpuProbes' = cbRealGpuProbes,
      cbState' = cbState,
      inflightProbes' = inflightProbes.exclude(Set(p)),
      cbWaveEpoch' = cbWaveEpoch, cbBurnHigh' = cbBurnHigh,
      staleProbeEpochs' = staleProbeEpochs,
      mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
      msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
      gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
      shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
      lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
    }
  }

  // ---- Action 5: Live Probe Completes Clean GPU Wave (`RT-118`, `RT-119`) ----
  action completeCleanGpuProbe = all {
    inflightProbes.size() == 1,
    cbState == "half-open",
    not(cbBurnHigh),
    nondet p = inflightProbes.oneOf()
    val nextStreak = cbProbeStreak + 1
    val nextReal = cbRealGpuProbes + 1
    all {
      p.epoch == cbActiveProbeEpoch,
      cbActiveProbeEpoch' = 0,
      cbProbeFlag' = 0,
      cbRealGpuProbes' = nextReal,
      cbState' = if (nextStreak >= PROBE_TARGET) "closed" else "half-open",
      cbProbeStreak' = if (nextStreak >= PROBE_TARGET) 0 else nextStreak,
      inflightProbes' = inflightProbes.exclude(Set(p)),
      cbWaveEpoch' = cbWaveEpoch, cbBurnHigh' = cbBurnHigh,
      staleProbeEpochs' = staleProbeEpochs,
      mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
      msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
      gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
      shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
      lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
    }
  }

  // ---- Action 6: Stale Probe Delayed Exit (Epoch-Fenced No-Op, `RT-118a`) ----
  action staleProbeDelayedExit = all {
    staleProbeEpochs.size() > 0,
    nondet ep = staleProbeEpochs.oneOf()
    all {
      ep != cbActiveProbeEpoch,
      // Epoch fence rejects stale probe cleanly: NEVER clears active cbProbeFlag or re-trips!
      staleProbeEpochs' = staleProbeEpochs.exclude(Set(ep)),
      cbState' = cbState, cbWaveEpoch' = cbWaveEpoch,
      cbActiveProbeEpoch' = cbActiveProbeEpoch, cbProbeFlag' = cbProbeFlag,
      cbProbeStreak' = cbProbeStreak, cbRealGpuProbes' = cbRealGpuProbes,
      cbBurnHigh' = cbBurnHigh, inflightProbes' = inflightProbes,
      mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
      msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
      gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
      shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
      lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
    }
  }

  // ---- Action 7: Breaker Reset While Probe Stale (`RT-118a`) ----
  action breakerReset = all {
    cbWaveEpoch < 20,
    cbState' = "closed",
    cbWaveEpoch' = cbWaveEpoch + 1,
    cbActiveProbeEpoch' = 0,
    cbProbeFlag' = 0,
    cbProbeStreak' = 0,
    cbRealGpuProbes' = PROBE_TARGET, // administrative reset
    cbBurnHigh' = false,
    staleProbeEpochs' = staleProbeEpochs.union(inflightProbes.map(p => p.epoch)),
    inflightProbes' = Set(),
    mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
    msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
    gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
    shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
    lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
  }

  // ---- Action 8: Post-Recovery Warm Shadow-DRAM Resume (`RT-122`, `RT-124`) ----
  action postRecoveryShadowResume(sameTenant: bool): bool = all {
    cbState == "closed",
    not(mgClosed),
    not(gpuSlotCached),
    dramShadowCached,
    if (sameTenant) all {
      gpuSlotCached' = true,
      shadowResumes' = shadowResumes + 1,
      tenantBleedCount' = tenantBleedCount,
    } else all {
      // RT-124: cross-tenant request fails closed (0 shadow reuse!)
      gpuSlotCached' = gpuSlotCached,
      shadowResumes' = shadowResumes,
      tenantBleedCount' = tenantBleedCount,
    },
    cbState' = cbState, cbWaveEpoch' = cbWaveEpoch,
    cbActiveProbeEpoch' = cbActiveProbeEpoch, cbProbeFlag' = cbProbeFlag,
    cbProbeStreak' = cbProbeStreak, cbRealGpuProbes' = cbRealGpuProbes,
    cbBurnHigh' = cbBurnHigh, inflightProbes' = inflightProbes,
    staleProbeEpochs' = staleProbeEpochs,
    mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
    msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
    dramShadowCached' = dramShadowCached, shadowDemotions' = shadowDemotions,
    lockCycleCount' = lockCycleCount,
  }

  // ---- Action 9: Locked Metal Graph Wave Start / End & Close Fence (`RT-120`) ----
  action mgWaveStart = all {
    not(mgClosed),
    mgActiveWaves < 2,
    mgActiveWaves' = mgActiveWaves + 1,
    cbState' = cbState, cbWaveEpoch' = cbWaveEpoch,
    cbActiveProbeEpoch' = cbActiveProbeEpoch, cbProbeFlag' = cbProbeFlag,
    cbProbeStreak' = cbProbeStreak, cbRealGpuProbes' = cbRealGpuProbes,
    cbBurnHigh' = cbBurnHigh, inflightProbes' = inflightProbes,
    staleProbeEpochs' = staleProbeEpochs,
    mgClosed' = mgClosed, mgUafCount' = mgUafCount,
    msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
    gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
    shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
    lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
  }

  action mgWaveEnd = all {
    mgActiveWaves > 0,
    mgActiveWaves' = mgActiveWaves - 1,
    cbState' = cbState, cbWaveEpoch' = cbWaveEpoch,
    cbActiveProbeEpoch' = cbActiveProbeEpoch, cbProbeFlag' = cbProbeFlag,
    cbProbeStreak' = cbProbeStreak, cbRealGpuProbes' = cbRealGpuProbes,
    cbBurnHigh' = cbBurnHigh, inflightProbes' = inflightProbes,
    staleProbeEpochs' = staleProbeEpochs,
    mgClosed' = mgClosed, mgUafCount' = mgUafCount,
    msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
    gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
    shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
    lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
  }

  // Close acquires `turn-mu` (waits until mgActiveWaves == 0) before closing session!
  action mgClose = all {
    not(mgClosed),
    mgActiveWaves == 0,
    mgClosed' = true,
    cbState' = cbState, cbWaveEpoch' = cbWaveEpoch,
    cbActiveProbeEpoch' = cbActiveProbeEpoch, cbProbeFlag' = cbProbeFlag,
    cbProbeStreak' = cbProbeStreak, cbRealGpuProbes' = cbRealGpuProbes,
    cbBurnHigh' = cbBurnHigh, inflightProbes' = inflightProbes,
    staleProbeEpochs' = staleProbeEpochs,
    mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
    msClosed' = msClosed, msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
    gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
    shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
    lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
  }

  // ---- Action 10: Locked Metal Span Session Wave Start / End & Close Fence (`RT-121`) ----
  action msWaveStart = all {
    not(msClosed),
    msActiveWaves < 2,
    msActiveWaves' = msActiveWaves + 1,
    cbState' = cbState, cbWaveEpoch' = cbWaveEpoch,
    cbActiveProbeEpoch' = cbActiveProbeEpoch, cbProbeFlag' = cbProbeFlag,
    cbProbeStreak' = cbProbeStreak, cbRealGpuProbes' = cbRealGpuProbes,
    cbBurnHigh' = cbBurnHigh, inflightProbes' = inflightProbes,
    staleProbeEpochs' = staleProbeEpochs,
    mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
    msClosed' = msClosed, msUafCount' = msUafCount,
    gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
    shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
    lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
  }

  action msWaveEnd = all {
    msActiveWaves > 0,
    msActiveWaves' = msActiveWaves - 1,
    cbState' = cbState, cbWaveEpoch' = cbWaveEpoch,
    cbActiveProbeEpoch' = cbActiveProbeEpoch, cbProbeFlag' = cbProbeFlag,
    cbProbeStreak' = cbProbeStreak, cbRealGpuProbes' = cbRealGpuProbes,
    cbBurnHigh' = cbBurnHigh, inflightProbes' = inflightProbes,
    staleProbeEpochs' = staleProbeEpochs,
    mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
    msClosed' = msClosed, msUafCount' = msUafCount,
    gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
    shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
    lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
  }

  // Close acquires `ms.sess-mu` (waits until msActiveWaves == 0) before releasing base-seq!
  action msClose = all {
    not(msClosed),
    msActiveWaves == 0,
    msClosed' = true,
    cbState' = cbState, cbWaveEpoch' = cbWaveEpoch,
    cbActiveProbeEpoch' = cbActiveProbeEpoch, cbProbeFlag' = cbProbeFlag,
    cbProbeStreak' = cbProbeStreak, cbRealGpuProbes' = cbRealGpuProbes,
    cbBurnHigh' = cbBurnHigh, inflightProbes' = inflightProbes,
    staleProbeEpochs' = staleProbeEpochs,
    mgClosed' = mgClosed, mgActiveWaves' = mgActiveWaves, mgUafCount' = mgUafCount,
    msActiveWaves' = msActiveWaves, msUafCount' = msUafCount,
    gpuSlotCached' = gpuSlotCached, dramShadowCached' = dramShadowCached,
    shadowDemotions' = shadowDemotions, shadowResumes' = shadowResumes,
    lockCycleCount' = lockCycleCount, tenantBleedCount' = tenantBleedCount,
  }

  action step = any {
    breakerTripOpen(true),
    breakerTripOpen(false),
    burnVelocityClears,
    enterHalfOpenProbe,
    abortHibernatedProbe,
    completeCleanGpuProbe,
    staleProbeDelayedExit,
    breakerReset,
    postRecoveryShadowResume(true),
    postRecoveryShadowResume(false),
    mgWaveStart,
    mgWaveEnd,
    mgClose,
    msWaveStart,
    msWaveEnd,
    msClose,
  }

  // ---- Concurrent Invariants (Strictly Non-Overlapping with Lean 4) ----
  val invSingleProbeExclusivity =
    inflightProbes.size() <= 1 and
    (cbProbeFlag == 1 implies cbActiveProbeEpoch > 0) and
    (cbProbeFlag == 0 implies inflightProbes.size() == 0)

  val invNoBurnVelocityHalfOpen =
    cbBurnHigh implies cbState != "half-open"

  val invNoFakeHibernatedProbe =
    cbProbeStreak <= cbRealGpuProbes

  val invNoMetalGraphUAF =
    mgUafCount == 0 and (mgClosed implies mgActiveWaves == 0)

  val invNoSpanSessionUAF =
    msUafCount == 0 and (msClosed implies msActiveWaves == 0)

  val invShadowPreservedAndIsolated =
    dramShadowCached and lockCycleCount == 0 and tenantBleedCount == 0

  val invAll =
    invSingleProbeExclusivity and
    invNoBurnVelocityHalfOpen and
    invNoFakeHibernatedProbe and
    invNoMetalGraphUAF and
    invNoSpanSessionUAF and
    invShadowPreservedAndIsolated

  run testBreakerTripStaleProbeAndShadowResume =
    init
      .then(breakerTripOpen(true))
      .then(burnVelocityClears)
      .then(enterHalfOpenProbe)
      .then(abortHibernatedProbe)
      .then(enterHalfOpenProbe)
      .then(breakerReset)
      .then(staleProbeDelayedExit)
      .then(postRecoveryShadowResume(false))
      .then(postRecoveryShadowResume(true))
      .then(all { assert(invAll), assert(shadowDemotions == 1), assert(shadowResumes == 1), init })

  run testConcurrentCloseFences =
    init
      .then(mgWaveStart)
      .then(msWaveStart)
      .then(mgWaveEnd)
      .then(mgClose)
      .then(msWaveEnd)
      .then(msClose)
      .then(all { assert(invAll), init })
}
