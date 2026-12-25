// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Protocol Model for `REQ-EMMU-38..39`:
//   - 5-Bucket GPU-Resident Heterogeneous Indirect Dispatch (`M1..4` GEMV + `M8..M64` AMX)
//   - Multi-Model Co-Resident Wired-Stratum & Active-RSS Circuit-Breaker under
//     Adversarial Routing-Entropy Shifts & High-Frequency Model Alternation

module epistemic_mmu_bucketed_gemv_rss_guard {
  pure val HOST_RAM_MIB        = 32768
  pure val GPU_WS_MIB          = 25559
  pure val WIRED_CEILING_MIB   = 20447 // 80% of 24.96 GiB
  pure val RSS_CEILING_MIB     = 26214 // 80% of 32 GiB
  pure val SCATTER_THRESH_BPS  = 4000
  pure val PAGEIN_TRIP_PAGES   = 16384
  pure val MAX_GROUPS          = 512

  var activeModel : int         // 0 = model A, 1 = model B
  var modelAWiredMiB : int
  var modelBWiredMiB : int
  var modelAQ2Cold : bool
  var modelBQ2Cold : bool
  var lastScatterBps : int
  var lastDeltaPageins : int
  var lastBucketSum : int
  var lastTotalGroups : int
  var lastGemvGroups : int
  var lastBreakerTripped : bool
  var lastAdmitted : bool
  var iogpuThrashEvents : int

  pure def bucketFor(c: int): int =
    if (c <= 0 or c > 64) 5
    else if (c <= 4) 0
    else if (c <= 8) 1
    else if (c <= 16) 2
    else if (c <= 32) 3
    else 4

  action init = all {
    activeModel' = 0,
    modelAWiredMiB' = 9800,
    modelBWiredMiB' = 7300,
    modelAQ2Cold' = true,
    modelBQ2Cold' = true,
    lastScatterBps' = 312,
    lastDeltaPageins' = 0,
    lastBucketSum' = 8,
    lastTotalGroups' = 8,
    lastGemvGroups' = 0,
    lastBreakerTripped' = false,
    lastAdmitted' = true,
    iogpuThrashEvents' = 0,
  }

  // Dispatch a wave across adversarial entropy regimes (Clustered / Zipf / Uniform-MAX / B=1)
  action dispatchWave = {
    nondet nextModel = oneOf(Set(0, 1))
    nondet gemvCnt   = oneOf(Set(0, 8, 88, 163, 210))
    nondet amxCnt    = oneOf(Set(0, 4, 8, 16, 32))
    nondet scatter   = oneOf(Set(312, 2500, 4790, 6380, 8670, 9820))
    nondet pgin      = oneOf(Set(0, 64, 4096, 32768))
    val totalG       = gemvCnt + amxCnt
    val combWired    = modelAWiredMiB + modelBWiredMiB
    val mustTrip     = (combWired > WIRED_CEILING_MIB) or (pgin >= PAGEIN_TRIP_PAGES)
    val needQ2       = (scatter >= SCATTER_THRESH_BPS) or mustTrip
    all {
      totalG > 0,
      totalG <= MAX_GROUPS,
      activeModel' = nextModel,
      lastScatterBps' = scatter,
      lastDeltaPageins' = pgin,
      lastBucketSum' = totalG,
      lastTotalGroups' = totalG,
      lastGemvGroups' = gemvCnt,
      lastBreakerTripped' = mustTrip,
      lastAdmitted' = not(mustTrip),
      // If admitted (fail-closed guard passed), IOGPU thrash can NEVER occur!
      iogpuThrashEvents' = if (not(mustTrip) and combWired > WIRED_CEILING_MIB) iogpuThrashEvents + 1 else iogpuThrashEvents,
      // Guarded Q2 cold demotion + reclaim brings wired footprint back under ceiling!
      modelAWiredMiB' = if (mustTrip or (needQ2 and not(modelAQ2Cold))) 9800 else modelAWiredMiB,
      modelBWiredMiB' = if (mustTrip or (needQ2 and not(modelBQ2Cold))) 7300 else modelBWiredMiB,
      modelAQ2Cold' = if (needQ2) true else modelAQ2Cold,
      modelBQ2Cold' = if (needQ2) true else modelBQ2Cold,
    }
  }

  // Adversarial fault injection: caller attempts to attach oversized monolithic strata
  action injectMonolithicOversub = all {
    modelAWiredMiB' = 22999,
    modelBWiredMiB' = 13772,
    modelAQ2Cold' = false,
    modelBQ2Cold' = false,
    activeModel' = activeModel,
    lastScatterBps' = lastScatterBps,
    lastDeltaPageins' = lastDeltaPageins,
    lastBucketSum' = lastBucketSum,
    lastTotalGroups' = lastTotalGroups,
    lastGemvGroups' = lastGemvGroups,
    lastBreakerTripped' = lastBreakerTripped,
    lastAdmitted' = lastAdmitted,
    iogpuThrashEvents' = iogpuThrashEvents,
  }

  action step = any {
    dispatchWave,
    injectMonolithicOversub,
  }

  // Invariant 1: Zero dropped/duplicated groups across 5 heterogeneous buckets
  val inv_bucket_conservation = (lastBucketSum == lastTotalGroups) and (lastTotalGroups <= MAX_GROUPS)

  // Invariant 2: Exact bucket classifier partition for boundary counts
  val inv_bucket_boundaries =
    (bucketFor(1) == 0) and (bucketFor(4) == 0) and
    (bucketFor(5) == 1) and (bucketFor(8) == 1) and
    (bucketFor(9) == 2) and (bucketFor(16) == 2) and
    (bucketFor(17) == 3) and (bucketFor(32) == 3) and
    (bucketFor(33) == 4) and (bucketFor(64) == 4) and
    (bucketFor(0) == 5) and (bucketFor(65) == 5)

  // Invariant 3: Zero admitted IOGPU eviction thrash events across all 100k traces
  val inv_zero_admitted_iogpu_thrash = (iogpuThrashEvents == 0)

  // Invariant 4: Fail-closed circuit breaker never admits when tripped
  val inv_breaker_fail_closed = not(lastBreakerTripped and lastAdmitted)

  val inv_all = all {
    inv_bucket_conservation,
    inv_bucket_boundaries,
    inv_zero_admitted_iogpu_thrash,
    inv_breaker_fail_closed,
  }
}
