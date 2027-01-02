// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Stateful Model for Actor Certificate Causality, Zero-Imbalance 4-Warp
// 32-Lane Q4_K COLD_GU, and Alignment-Safe `packed_char4` Q8_0 Vectorization:
//   1. 3-Stage Actor Deferred Certificate Causality, Span-Before-Reset Drain
//      Order, Single-Owner Disjointness, & Idempotent Once-Only Think-Close
//   2. 4-Warp 32-Lane Zero-Imbalance Q4_K COLD_GU Partition & Grid Invariance
//   3. Alignment-Safe `packed_char4` Q8_0 Block Bounds & 0-ULP Exactness

module actor_cert_causality_cold_gu_and_q8_spec {
  pure def max2(a: int, b: int): int = if (a >= b) a else b

  pure def effectiveResetRank(floorRank: int, spanGuardRank: int, reqRank: int,
                              inSpan: bool, asymRootExact: bool): int = {
    val irk0 = max2(floorRank, reqRank)
    if (inSpan) {
      if (asymRootExact) max2(irk0, 1) else max2(irk0, spanGuardRank)
    } else {
      irk0
    }
  }

  pure def coldGuGridX(ffE: int): int = (ffE + 3) / 4

  pure def q4k32ElemIdx(lane: int, hi: int, k: int): int =
    (lane / 8) * 64 + hi * 32 + (lane % 8) * 4 + k

  pure def q4k32ActiveLanes(nb: int): int = if (nb <= 0) 0 else 32

  pure def q8LoadOff0(b: int, laneMod4: int): int = b * 34 + 2 + laneMod4 * 8
  pure def q8LoadOff1(b: int, laneMod4: int): int = b * 34 + 6 + laneMod4 * 8

  pure def signedInt8(u: int): int = if (u < 128) u else u - 256
  pure def xor128BiasInt8(u: int): int =
    (if (u < 128) u + 128 else u - 128) - 128

  var floorRank: int
  var spanGuardRank: int
  var asymRootExact: bool
  var inSpan: bool
  var effRank: int
  var asyncDeferred: bool
  var hasPendingSpan: bool
  var pendingSpanVal: bool
  var hasPendingReset: bool
  var pendingResetVal: int
  var s3GpuWrites: int
  var thinkExited: bool
  var thinkCloseResets: int
  var lastDrainAfterExitOk: bool

  // Kernel audit counters
  var lastQ4kIdxOk: bool
  var lastQ4kActiveLanes: int
  var lastQ8BoundsOk: bool
  var lastQ8ExactOk: bool

  action init = all {
    floorRank' = 0,
    spanGuardRank' = 2,
    asymRootExact' = true,
    inSpan' = true,
    effRank' = 2,
    asyncDeferred' = true,
    hasPendingSpan' = false,
    pendingSpanVal' = false,
    hasPendingReset' = false,
    pendingResetVal' = 0,
    s3GpuWrites' = 0,
    thinkExited' = false,
    thinkCloseResets' = 0,
    lastDrainAfterExitOk' = true,
    lastQ4kIdxOk' = true,
    lastQ4kActiveLanes' = 32,
    lastQ8BoundsOk' = true,
    lastQ8ExactOk' = true,
  }

  // Stage 3 posts protected-span transition while asyncDeferred = true (0 GPU writes)
  action stepS3SetSpan(flag: bool): bool = all {
    asyncDeferred == true,
    hasPendingSpan' = true,
    pendingSpanVal' = flag,
    s3GpuWrites' = s3GpuWrites,
    floorRank' = floorRank, spanGuardRank' = spanGuardRank, asymRootExact' = asymRootExact,
    inSpan' = inSpan, effRank' = effRank, asyncDeferred' = asyncDeferred,
    hasPendingReset' = hasPendingReset, pendingResetVal' = pendingResetVal,
    thinkExited' = thinkExited, thinkCloseResets' = thinkCloseResets,
    lastDrainAfterExitOk' = lastDrainAfterExitOk,
    lastQ4kIdxOk' = lastQ4kIdxOk, lastQ4kActiveLanes' = lastQ4kActiveLanes,
    lastQ8BoundsOk' = lastQ8BoundsOk, lastQ8ExactOk' = lastQ8ExactOk,
  }

  // Stage 3 posts deferred reset while asyncDeferred = true (0 GPU writes)
  action stepS3Reset(req: int): bool = all {
    asyncDeferred == true,
    hasPendingReset' = true,
    pendingResetVal' = req,
    s3GpuWrites' = s3GpuWrites,
    floorRank' = floorRank, spanGuardRank' = spanGuardRank, asymRootExact' = asymRootExact,
    inSpan' = inSpan, effRank' = effRank, asyncDeferred' = asyncDeferred,
    hasPendingSpan' = hasPendingSpan, pendingSpanVal' = pendingSpanVal,
    thinkExited' = thinkExited, thinkCloseResets' = thinkCloseResets,
    lastDrainAfterExitOk' = lastDrainAfterExitOk,
    lastQ4kIdxOk' = lastQ4kIdxOk, lastQ4kActiveLanes' = lastQ4kActiveLanes,
    lastQ8BoundsOk' = lastQ8BoundsOk, lastQ8ExactOk' = lastQ8ExactOk,
  }

  // Stage 1 drains pendingSpan FIRST, THEN pendingReset SECOND
  action stepS1Drain: bool = {
    val spanAfter = if (hasPendingSpan) pendingSpanVal else inSpan
    val eff1 =
      if (hasPendingSpan and pendingSpanVal) {
        if (asymRootExact) max2(effRank, max2(floorRank, 1))
        else max2(effRank, max2(floorRank, spanGuardRank))
      } else {
        effRank
      }
    val eff2 =
      if (hasPendingReset) {
        effectiveResetRank(floorRank, spanGuardRank, pendingResetVal, spanAfter, asymRootExact)
      } else {
        eff1
      }
    val exitCleanOk =
      if (hasPendingSpan and not(pendingSpanVal) and hasPendingReset and pendingResetVal == 0 and floorRank == 0)
        eff2 == 0
      else true
    all {
      inSpan' = spanAfter,
      effRank' = eff2,
      hasPendingSpan' = false,
      pendingSpanVal' = false,
      hasPendingReset' = false,
      pendingResetVal' = 0,
      lastDrainAfterExitOk' = exitCleanOk,
      floorRank' = floorRank, spanGuardRank' = spanGuardRank, asymRootExact' = asymRootExact,
      asyncDeferred' = asyncDeferred, s3GpuWrites' = s3GpuWrites,
      thinkExited' = thinkExited, thinkCloseResets' = thinkCloseResets,
      lastQ4kIdxOk' = lastQ4kIdxOk, lastQ4kActiveLanes' = lastQ4kActiveLanes,
      lastQ8BoundsOk' = lastQ8BoundsOk, lastQ8ExactOk' = lastQ8ExactOk,
    }
  }

  // Atomic once-only think-close (Stage 1 or Stage 3 — only the first caller fires!)
  action stepThinkCloseOnce: bool = {
    if (thinkExited) {
      all {
        thinkExited' = true,
        thinkCloseResets' = thinkCloseResets,
        floorRank' = floorRank, spanGuardRank' = spanGuardRank, asymRootExact' = asymRootExact,
        inSpan' = inSpan, effRank' = effRank, asyncDeferred' = asyncDeferred,
        hasPendingSpan' = hasPendingSpan, pendingSpanVal' = pendingSpanVal,
        hasPendingReset' = hasPendingReset, pendingResetVal' = pendingResetVal,
        s3GpuWrites' = s3GpuWrites, lastDrainAfterExitOk' = lastDrainAfterExitOk,
        lastQ4kIdxOk' = lastQ4kIdxOk, lastQ4kActiveLanes' = lastQ4kActiveLanes,
        lastQ8BoundsOk' = lastQ8BoundsOk, lastQ8ExactOk' = lastQ8ExactOk,
      }
    } else {
      all {
        thinkExited' = true,
        thinkCloseResets' = thinkCloseResets + 1,
        hasPendingSpan' = true,
        pendingSpanVal' = false,
        hasPendingReset' = true,
        pendingResetVal' = 0,
        floorRank' = floorRank, spanGuardRank' = spanGuardRank, asymRootExact' = asymRootExact,
        inSpan' = inSpan, effRank' = effRank, asyncDeferred' = asyncDeferred,
        s3GpuWrites' = s3GpuWrites, lastDrainAfterExitOk' = lastDrainAfterExitOk,
        lastQ4kIdxOk' = lastQ4kIdxOk, lastQ4kActiveLanes' = lastQ4kActiveLanes,
        lastQ8BoundsOk' = lastQ8BoundsOk, lastQ8ExactOk' = lastQ8ExactOk,
      }
    }
  }

  // Exercise 32-lane Q4_K COLD_GU & packed_char4 Q8_0 kernel laws
  action stepVerifyKernels(lane: int, hi: int, k: int, nb: int, blk: int, uByte: int): bool = {
    val idx = q4k32ElemIdx(lane, hi, k)
    val lmod4 = lane % 4
    val o0 = q8LoadOff0(blk, lmod4)
    val o1 = q8LoadOff1(blk, lmod4)
    all {
      lastQ4kIdxOk' = (0 <= idx and idx < 256 and coldGuGridX(704) == 176),
      lastQ4kActiveLanes' = q4k32ActiveLanes(nb),
      lastQ8BoundsOk' = (blk * 34 + 2 <= o0 and o0 + 4 == o1 and o1 + 4 <= (blk + 1) * 34 and o0 % 2 == 0),
      lastQ8ExactOk' = (signedInt8(uByte) == xor128BiasInt8(uByte)),
      floorRank' = floorRank, spanGuardRank' = spanGuardRank, asymRootExact' = asymRootExact,
      inSpan' = inSpan, effRank' = effRank, asyncDeferred' = asyncDeferred,
      hasPendingSpan' = hasPendingSpan, pendingSpanVal' = pendingSpanVal,
      hasPendingReset' = hasPendingReset, pendingResetVal' = pendingResetVal,
      s3GpuWrites' = s3GpuWrites, thinkExited' = thinkExited, thinkCloseResets' = thinkCloseResets,
      lastDrainAfterExitOk' = lastDrainAfterExitOk,
    }
  }

  action step = any {
    nondet f = Set(true, false).oneOf()
    stepS3SetSpan(f),
    nondet r = Set(0, 1, 2).oneOf()
    stepS3Reset(r),
    stepS1Drain,
    stepThinkCloseOnce,
    nondet lane = 0.to(31).oneOf()
    nondet hi = Set(0, 1).oneOf()
    nondet k = 0.to(3).oneOf()
    nondet nb = Set(1, 3, 11, 16, 22).oneOf()
    nondet blk = 0.to(21).oneOf()
    nondet ub = Set(0, 1, 63, 127, 128, 129, 200, 255).oneOf()
    stepVerifyKernels(lane, hi, k, nb, blk, ub),
  }

  // Invariants
  val invSingleOwnerNoS3GpuWrites: bool = s3GpuWrites == 0
  val invSpanBeforeResetNoInversion: bool = lastDrainAfterExitOk
  val invThinkCloseAtMostOnce: bool = thinkCloseResets <= 1
  val invEffRankRespectsFloor: bool = effRank >= floorRank
  val invQ4k32FullWarpAndBounds: bool = lastQ4kIdxOk and lastQ4kActiveLanes == 32
  val invQ8PackedChar4BoundsAndExact: bool = lastQ8BoundsOk and lastQ8ExactOk

  val invAll: bool = all {
    invSingleOwnerNoS3GpuWrites,
    invSpanBeforeResetNoInversion,
    invThinkCloseAtMostOnce,
    invEffRankRespectsFloor,
    invQ4k32FullWarpAndBounds,
    invQ8PackedChar4BoundsAndExact,
  }
}
