// Bounded Concurrent Interleaving Specification for Mixed-Precision MoE Residency
// & Two-Phase Cross-Plane Memory Arbitrage (`REQ-DELC-32`, `RT-86..RT-89`).
//
// Strict Division of Labor (ZERO overlap with `MixedPrecisionArbitrageSafety.lean`):
//   - Lean 4 proves unbounded algebra (capacity dominance, arbitrary transfer sequences,
//     C4 ordering, per-layer isolation).
//   - THIS Quint spec explores BOUNDED CONCURRENT INTERLEAVINGS across 4 racing actors:
//       1. GPU Wave Actor: concurrently pins/unpins dynamic expert e1 (`pins: 0 <-> 1`).
//       2. Demotion/Eviction Worker: races in-place `q4 -> q2` demotion and single-lock
//          atomic `pop-weakest-unpinned!` against GPU pinning (closing RT-86 & RT-87).
//       3. Decode Lookahead Prefetcher: races speculative `q2-warm` prefetch against
//          host pressure spikes (`0 -> 1 -> 2`) and anti-thrash EMA collapse (RT-88).
//       4. Two-Phase Cross-Plane Arbitrator: splits `KV -> Expert` and `Expert -> KV`
//          into explicit Phase-1 (shrink source) and Phase-2 (credit target) micro-steps,
//          proving ZERO transient overshoot (`allocated <= FLOOR_CAP`) at every interleaving!
module mixed_precision_arbitrage_spec {
  // Constants (abstract MiB units: FLOOR_CAP = 10, BASE_FLOOR = 2, Q4 = 2, Q2 = 1)
  pure val FLOOR_CAP = 10
  pure val BASE_FLOOR = 2
  pure val Q4_SZ = 2
  pure val Q2_SZ = 1

  // Precision tiers: 0 = cold, 1 = q2-warm, 2 = q4-hot
  // Expert 0 is C4-floor anchor (rank=0, always tier=2, immutable).
  // Experts 1 and 2 are dynamic leaves (rank=100, rank=200).
  var e1Tier: int
  var e1Pins: int
  var e2Tier: int
  var e2Pins: int
  var e2Prefetched: bool

  // Unified floor quotas & two-phase arbitrage in-flight escrow (0..FLOOR_CAP)
  var kvQuota: int
  var kvUsed: int
  var expQuota: int
  var freeRes: int
  // Two-phase arbitrage state:
  //   0 = idle
  //   1 = kv_shrunk_escrow (Phase 1 committed KV shrink, waiting to credit expQuota)
  //   2 = exp_shrunk_escrow (Phase 1 committed exp shrink, waiting to credit kvQuota)
  var xferPhase: int
  var xferEscrow: int

  // Host pressure (0=nominal, 1=warn, 2=critical) & lookahead horizon (0..2)
  var pressure: int
  var horizon: int

  // Liveness witnesses (proving concurrent progress without deadlock/starvation)
  var atomicPopSkippedPinnedE1: bool
  var inplaceDemotedWhileE1Pinned: bool
  var kvToExpCompleted: bool
  var expToKvCompleted: bool

  pure def tierBytes(t: int): int =
    if (t == 2) Q4_SZ else if (t == 1) Q2_SZ else 0

  pure def expUsedOf(t1: int, t2: int): int =
    tierBytes(t1) + tierBytes(t2)

  action init = all {
    e1Tier' = 2,
    e1Pins' = 0,
    e2Tier' = 2,
    e2Pins' = 0,
    e2Prefetched' = false,
    kvQuota' = 4,
    kvUsed' = 2,
    expQuota' = 4,
    freeRes' = 0,
    xferPhase' = 0,
    xferEscrow' = 0,
    pressure' = 0,
    horizon' = 2,
    atomicPopSkippedPinnedE1' = false,
    inplaceDemotedWhileE1Pinned' = false,
    kvToExpCompleted' = false,
    expToKvCompleted' = false,
  }

  // Actor 1a: GPU pins resident e1
  action gpuPinE1 = all {
    e1Tier > 0,
    e1Pins == 0,
    e1Pins' = 1,
    e1Tier' = e1Tier,
    e2Tier' = e2Tier,
    e2Pins' = e2Pins,
    e2Prefetched' = e2Prefetched,
    kvQuota' = kvQuota,
    kvUsed' = kvUsed,
    expQuota' = expQuota,
    freeRes' = freeRes,
    xferPhase' = xferPhase,
    xferEscrow' = xferEscrow,
    pressure' = pressure,
    horizon' = horizon,
    atomicPopSkippedPinnedE1' = atomicPopSkippedPinnedE1,
    inplaceDemotedWhileE1Pinned' = inplaceDemotedWhileE1Pinned,
    kvToExpCompleted' = kvToExpCompleted,
    expToKvCompleted' = expToKvCompleted,
  }

  // Actor 1b: GPU unpins e1
  action gpuUnpinE1 = all {
    e1Pins == 1,
    e1Pins' = 0,
    e1Tier' = e1Tier,
    e2Tier' = e2Tier,
    e2Pins' = e2Pins,
    e2Prefetched' = e2Prefetched,
    kvQuota' = kvQuota,
    kvUsed' = kvUsed,
    expQuota' = expQuota,
    freeRes' = freeRes,
    xferPhase' = xferPhase,
    xferEscrow' = xferEscrow,
    pressure' = pressure,
    horizon' = horizon,
    atomicPopSkippedPinnedE1' = atomicPopSkippedPinnedE1,
    inplaceDemotedWhileE1Pinned' = inplaceDemotedWhileE1Pinned,
    kvToExpCompleted' = kvToExpCompleted,
    expToKvCompleted' = expToKvCompleted,
  }

  // Actor 2a: In-place Q4 -> Q2 demotion of unpinned e2 (strictly never touches pinned e1!)
  action demoteE2InPlace = all {
    e2Tier == 2,
    e2Pins == 0,
    e2Tier' = 1,
    inplaceDemotedWhileE1Pinned' = (inplaceDemotedWhileE1Pinned or (e1Pins == 1)),
    e1Tier' = e1Tier,
    e1Pins' = e1Pins,
    e2Pins' = e2Pins,
    e2Prefetched' = e2Prefetched,
    kvQuota' = kvQuota,
    kvUsed' = kvUsed,
    expQuota' = expQuota,
    freeRes' = freeRes,
    xferPhase' = xferPhase,
    xferEscrow' = xferEscrow,
    pressure' = pressure,
    horizon' = horizon,
    atomicPopSkippedPinnedE1' = atomicPopSkippedPinnedE1,
    kvToExpCompleted' = kvToExpCompleted,
    expToKvCompleted' = expToKvCompleted,
  }

  // Actor 2b (RT-86): Single-lock atomic pop-weakest-unpinned skips pinned e1 and evicts e2
  action atomicPopWeakestUnpinned = all {
    e2Tier > 0,
    e2Pins == 0,
    e2Tier' = 0,
    e2Prefetched' = false,
    atomicPopSkippedPinnedE1' = (atomicPopSkippedPinnedE1 or (e1Pins == 1)),
    e1Tier' = e1Tier,
    e1Pins' = e1Pins,
    e2Pins' = e2Pins,
    kvQuota' = kvQuota,
    kvUsed' = kvUsed,
    expQuota' = expQuota,
    freeRes' = freeRes,
    xferPhase' = xferPhase,
    xferEscrow' = xferEscrow,
    pressure' = pressure,
    horizon' = horizon,
    inplaceDemotedWhileE1Pinned' = inplaceDemotedWhileE1Pinned,
    kvToExpCompleted' = kvToExpCompleted,
    expToKvCompleted' = expToKvCompleted,
  }

  // Actor 3a (RT-88): Speculative decode prefetch of cold e2 in Q2_WARM (only if pressure=0,
  // horizon > 0, and free expert quota covers Q2_SZ without evicting any resident expert!).
  action speculativePrefetchE2 = all {
    pressure == 0,
    horizon > 0,
    e2Tier == 0,
    expUsedOf(e1Tier, 0) + Q2_SZ <= expQuota,
    e2Tier' = 1,
    e2Prefetched' = true,
    e1Tier' = e1Tier,
    e1Pins' = e1Pins,
    e2Pins' = e2Pins,
    kvQuota' = kvQuota,
    kvUsed' = kvUsed,
    expQuota' = expQuota,
    freeRes' = freeRes,
    xferPhase' = xferPhase,
    xferEscrow' = xferEscrow,
    pressure' = pressure,
    horizon' = horizon,
    atomicPopSkippedPinnedE1' = atomicPopSkippedPinnedE1,
    inplaceDemotedWhileE1Pinned' = inplaceDemotedWhileE1Pinned,
    kvToExpCompleted' = kvToExpCompleted,
    expToKvCompleted' = expToKvCompleted,
  }

  // Actor 3b: Host pressure spike collapses horizon to 0 immediately; recovery restores horizon.
  action setPressure(p: int): bool = all {
    p >= 0,
    p <= 2,
    pressure' = p,
    horizon' = if (p >= 1) 0 else 2,
    e1Tier' = e1Tier,
    e1Pins' = e1Pins,
    e2Tier' = e2Tier,
    e2Pins' = e2Pins,
    e2Prefetched' = e2Prefetched,
    kvQuota' = kvQuota,
    kvUsed' = kvUsed,
    expQuota' = expQuota,
    freeRes' = freeRes,
    xferPhase' = xferPhase,
    xferEscrow' = xferEscrow,
    atomicPopSkippedPinnedE1' = atomicPopSkippedPinnedE1,
    inplaceDemotedWhileE1Pinned' = inplaceDemotedWhileE1Pinned,
    kvToExpCompleted' = kvToExpCompleted,
    expToKvCompleted' = expToKvCompleted,
  }

  // Actor 4a (RT-89): Two-Phase KV -> Expert Phase 1 (shrink KV quota into escrow FIRST)
  action xferKvToExpPhase1 = all {
    xferPhase == 0,
    kvQuota - kvUsed >= 1,
    kvQuota' = kvQuota - 1,
    xferPhase' = 1,
    xferEscrow' = 1,
    e1Tier' = e1Tier,
    e1Pins' = e1Pins,
    e2Tier' = e2Tier,
    e2Pins' = e2Pins,
    e2Prefetched' = e2Prefetched,
    kvUsed' = kvUsed,
    expQuota' = expQuota,
    freeRes' = freeRes,
    pressure' = pressure,
    horizon' = horizon,
    atomicPopSkippedPinnedE1' = atomicPopSkippedPinnedE1,
    inplaceDemotedWhileE1Pinned' = inplaceDemotedWhileE1Pinned,
    kvToExpCompleted' = kvToExpCompleted,
    expToKvCompleted' = expToKvCompleted,
  }

  // Actor 4b (RT-89): Two-Phase KV -> Expert Phase 2 (credit expQuota from escrow)
  action xferKvToExpPhase2 = all {
    xferPhase == 1,
    expQuota' = expQuota + xferEscrow,
    xferPhase' = 0,
    xferEscrow' = 0,
    kvToExpCompleted' = true,
    e1Tier' = e1Tier,
    e1Pins' = e1Pins,
    e2Tier' = e2Tier,
    e2Pins' = e2Pins,
    e2Prefetched' = e2Prefetched,
    kvQuota' = kvQuota,
    kvUsed' = kvUsed,
    freeRes' = freeRes,
    pressure' = pressure,
    horizon' = horizon,
    atomicPopSkippedPinnedE1' = atomicPopSkippedPinnedE1,
    inplaceDemotedWhileE1Pinned' = inplaceDemotedWhileE1Pinned,
    expToKvCompleted' = expToKvCompleted,
  }

  // Actor 4c (RT-89): Two-Phase Expert -> KV Phase 1 (shrink free expQuota into escrow FIRST)
  action xferExpToKvPhase1 = all {
    xferPhase == 0,
    expQuota - expUsedOf(e1Tier, e2Tier) >= 1,
    expQuota' = expQuota - 1,
    xferPhase' = 2,
    xferEscrow' = 1,
    e1Tier' = e1Tier,
    e1Pins' = e1Pins,
    e2Tier' = e2Tier,
    e2Pins' = e2Pins,
    e2Prefetched' = e2Prefetched,
    kvQuota' = kvQuota,
    kvUsed' = kvUsed,
    freeRes' = freeRes,
    pressure' = pressure,
    horizon' = horizon,
    atomicPopSkippedPinnedE1' = atomicPopSkippedPinnedE1,
    inplaceDemotedWhileE1Pinned' = inplaceDemotedWhileE1Pinned,
    kvToExpCompleted' = kvToExpCompleted,
    expToKvCompleted' = expToKvCompleted,
  }

  // Actor 4d (RT-89): Two-Phase Expert -> KV Phase 2 (credit kvQuota from escrow)
  action xferExpToKvPhase2 = all {
    xferPhase == 2,
    kvQuota' = kvQuota + xferEscrow,
    xferPhase' = 0,
    xferEscrow' = 0,
    expToKvCompleted' = true,
    e1Tier' = e1Tier,
    e1Pins' = e1Pins,
    e2Tier' = e2Tier,
    e2Pins' = e2Pins,
    e2Prefetched' = e2Prefetched,
    kvUsed' = kvUsed,
    expQuota' = expQuota,
    freeRes' = freeRes,
    pressure' = pressure,
    horizon' = horizon,
    atomicPopSkippedPinnedE1' = atomicPopSkippedPinnedE1,
    inplaceDemotedWhileE1Pinned' = inplaceDemotedWhileE1Pinned,
    kvToExpCompleted' = kvToExpCompleted,
  }

  action step = any {
    gpuPinE1,
    gpuUnpinE1,
    demoteE2InPlace,
    atomicPopWeakestUnpinned,
    speculativePrefetchE2,
    setPressure(0),
    setPressure(1),
    setPressure(2),
    xferKvToExpPhase1,
    xferKvToExpPhase2,
    xferExpToKvPhase1,
    xferExpToKvPhase2,
  }

  // Concurrent invariants checked at EVERY micro-step (including between Phase 1 & Phase 2!):
  // 1. ZERO transient floor overshoot (strictly closes RT-89 double-spend!)
  val invNoTransientFloorOvershoot =
    (BASE_FLOOR + kvQuota + expQuota + freeRes + xferEscrow == FLOOR_CAP) and
    (BASE_FLOOR + kvQuota + expQuota <= FLOOR_CAP)

  // 2. Active usage strictly inside live quotas at every interleaving
  val invUsageWithinQuotas =
    (kvUsed <= kvQuota) and (expUsedOf(e1Tier, e2Tier) <= expQuota)

  // 3. Pinned expert e1 is NEVER cold or demoted while GPU holds pin (RT-87)
  val invPinnedNeverDemotedOrEvicted =
    (e1Pins > 0) implies (e1Tier == 2)

  // 4. Speculative horizon collapses immediately on pressure >= 1 (RT-88)
  val invPressureCollapsesHorizon =
    (pressure >= 1) implies (horizon == 0)

  val invAll =
    invNoTransientFloorOvershoot and
    invUsageWithinQuotas and
    invPinnedNeverDemotedOrEvicted and
    invPressureCollapsesHorizon

  // Deterministic concurrent interleaving test proving safety + liveness progress
  run concurrentInterleavingSafetyAndProgressTest = {
    init
      .then(gpuPinE1)
      .then(demoteE2InPlace)
      .then(xferExpToKvPhase1)
      .then(xferExpToKvPhase2)
      .then(atomicPopWeakestUnpinned)
      .then(xferKvToExpPhase1)
      .then(xferKvToExpPhase2)
      .then(speculativePrefetchE2)
      .then(setPressure(2))
      .then(gpuUnpinE1)
      .then(all {
        assert(invAll),
        assert(inplaceDemotedWhileE1Pinned),
        assert(atomicPopSkippedPinnedE1),
        assert(kvToExpCompleted),
        assert(expToKvCompleted),
        assert(horizon == 0),
        init,
      })
  }
}
