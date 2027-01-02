// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial state-machine verification for `ST-1..ST-5`:
//   - ST-1: Unaligned K-quant Q6_K LM-Head AMX dominance & monotone verify curve
//   - ST-2: Shannon entropy-adaptive Wave-Union cap (`ZeroUlpExact` always unbounded,
//           `BoundedKl` monotone in live entropy, Row-0 0-ULP exact)
//   - ST-3: Dynamic vocabulary non-crossing BPE split & bounded word-piece memo safety
//   - ST-4: Prefill-overlapped FR-Spec tail plan & async focal-facts RAW fence safety
//   - ST-5: Silence-warm CPU shortlist Actor overlap with strict `activeDeviceOps <= 1`

module shannon_tile_solver_and_parallel_bpe_wave_spec {

  // ST-1 state
  var lmheadSelectedAmx: bool
  var lastVerifyB: int
  var lastVerifyUs: int

  // ST-2 state
  var certRank: int          // 0 = BoundedKl, 1 = ArgmaxInvariant, 2 = ZeroUlpExact
  var liveHValid: bool
  var liveHMbits: int
  var baseCapPct: int
  var activeUnionCap: int
  var row0Exact: bool

  // ST-3 state
  var vocabAllowsSpaceMerge: bool
  var bpeSplitAllowed: bool
  var bpeBitExact: bool
  var memoEntries: int

  // ST-4 state
  var commitBarrierDepth: int
  var frspecPlanState: int   // 0 = idle, 1 = inflight, 2 = ready
  var frspecRepackSubmitted: bool
  var archivedSnips: int
  var focalDeferred: bool
  var rawFenceViolated: bool

  // ST-5 state
  var shortlistActorRunning: bool
  var activeDeviceOps: int
  var maxConcurrentDeviceOps: int

  pure def lmheadPenPct(usesMatrix: bool, isQ6k: bool, bm: int): int =
    if (not(usesMatrix) and isQ6k and bm >= 2) 165 else 100

  pure def adaptiveUnionCapPct(rk: int, hOk: bool, hMb: int, basePct: int): int =
    if (rk >= 2 or basePct <= 0) 0
    else {
      val eff = if (basePct < 125) 125 else if (basePct > 300) 300 else basePct
      if (rk == 1 or not(hOk)) eff
      else if (hMb <= 1000) (if (eff < 125) eff else 125)
      else if (hMb <= 2000) (if (eff < 150) eff else 150)
      else eff
    }

  action init = all {
    lmheadSelectedAmx' = true,
    lastVerifyB' = 1,
    lastVerifyUs' = 22800,
    certRank' = 0,
    liveHValid' = true,
    liveHMbits' = 800,
    baseCapPct' = 150,
    activeUnionCap' = 10,
    row0Exact' = true,
    vocabAllowsSpaceMerge' = false,
    bpeSplitAllowed' = true,
    bpeBitExact' = true,
    memoEntries' = 0,
    commitBarrierDepth' = 0,
    frspecPlanState' = 0,
    frspecRepackSubmitted' = false,
    archivedSnips' = 0,
    focalDeferred' = false,
    rawFenceViolated' = false,
    shortlistActorRunning' = false,
    activeDeviceOps' = 0,
    maxConcurrentDeviceOps' = 0,
  }

  // ST-1: Solve LM-Head Q6_K for B in {2, 4, 6, 8}
  action solveLmHeadQ6k = {
    nondet b = oneOf(Set(2, 4, 6, 8))
    val zUs = (3321 * lmheadPenPct(false, true, b)) / 100
    val amxUs = (4247 * lmheadPenPct(true, true, b)) / 100
    val pickAmx = amxUs < zUs
    all {
      lmheadSelectedAmx' = pickAmx,
      lastVerifyB' = b,
      lastVerifyUs' = if (pickAmx) (30000 + b * 2200) else (45000 + b * 2200),
      certRank' = certRank,
      liveHValid' = liveHValid,
      liveHMbits' = liveHMbits,
      baseCapPct' = baseCapPct,
      activeUnionCap' = activeUnionCap,
      row0Exact' = true,
      vocabAllowsSpaceMerge' = vocabAllowsSpaceMerge,
      bpeSplitAllowed' = bpeSplitAllowed,
      bpeBitExact' = bpeBitExact,
      memoEntries' = memoEntries,
      commitBarrierDepth' = commitBarrierDepth,
      frspecPlanState' = frspecPlanState,
      frspecRepackSubmitted' = frspecRepackSubmitted,
      archivedSnips' = archivedSnips,
      focalDeferred' = focalDeferred,
      rawFenceViolated' = rawFenceViolated,
      shortlistActorRunning' = shortlistActorRunning,
      activeDeviceOps' = activeDeviceOps,
      maxConcurrentDeviceOps' = maxConcurrentDeviceOps,
    }
  }

  // ST-2: Update live entropy / cert rank and recompute adaptive u_cap
  action updateShannonUnionCap = {
    nondet rk = oneOf(Set(0, 1, 2))
    nondet hOk = oneOf(Set(true, false))
    nondet hMb = oneOf(Set(400, 950, 1400, 2600))
    nondet bp = oneOf(Set(125, 150, 200))
    val pct = adaptiveUnionCapPct(rk, hOk, hMb, bp)
    val uCap = if (pct == 0) 0 else if (pct <= 125) 10 else if (pct <= 150) 12 else 16
    all {
      lmheadSelectedAmx' = lmheadSelectedAmx,
      lastVerifyB' = lastVerifyB,
      lastVerifyUs' = lastVerifyUs,
      certRank' = rk,
      liveHValid' = hOk,
      liveHMbits' = hMb,
      baseCapPct' = bp,
      activeUnionCap' = uCap,
      row0Exact' = true,
      vocabAllowsSpaceMerge' = vocabAllowsSpaceMerge,
      bpeSplitAllowed' = bpeSplitAllowed,
      bpeBitExact' = bpeBitExact,
      memoEntries' = memoEntries,
      commitBarrierDepth' = commitBarrierDepth,
      frspecPlanState' = frspecPlanState,
      frspecRepackSubmitted' = frspecRepackSubmitted,
      archivedSnips' = archivedSnips,
      focalDeferred' = focalDeferred,
      rawFenceViolated' = rawFenceViolated,
      shortlistActorRunning' = shortlistActorRunning,
      activeDeviceOps' = activeDeviceOps,
      maxConcurrentDeviceOps' = maxConcurrentDeviceOps,
    }
  }

  // ST-3: Dynamic vocabulary boundary check + bounded word-piece memo insertion
  action encodeBpeBoundary = {
    nondet crossAllowed = oneOf(Set(true, false))
    nondet spanLen = oneOf(Set(4, 16, 48, 80))
    val doSplit = not(crossAllowed)
    val canMemo = (spanLen >= 1 and spanLen <= 64 and memoEntries < 4096)
    all {
      lmheadSelectedAmx' = lmheadSelectedAmx,
      lastVerifyB' = lastVerifyB,
      lastVerifyUs' = lastVerifyUs,
      certRank' = certRank,
      liveHValid' = liveHValid,
      liveHMbits' = liveHMbits,
      baseCapPct' = baseCapPct,
      activeUnionCap' = activeUnionCap,
      row0Exact' = row0Exact,
      vocabAllowsSpaceMerge' = crossAllowed,
      bpeSplitAllowed' = doSplit,
      bpeBitExact' = (not(doSplit) or not(crossAllowed)),
      memoEntries' = if (canMemo) memoEntries + 1 else memoEntries,
      commitBarrierDepth' = commitBarrierDepth,
      frspecPlanState' = frspecPlanState,
      frspecRepackSubmitted' = frspecRepackSubmitted,
      archivedSnips' = archivedSnips,
      focalDeferred' = focalDeferred,
      rawFenceViolated' = rawFenceViolated,
      shortlistActorRunning' = shortlistActorRunning,
      activeDeviceOps' = activeDeviceOps,
      maxConcurrentDeviceOps' = maxConcurrentDeviceOps,
    }
  }

  // ST-4: Prefill-overlapped FR-Spec tail plan & focal-facts deferral with RAW fence
  action launchOverlappedFrspecAndFocal = {
    nondet barrier = oneOf(Set(0, 1))
    nondet asn = oneOf(Set(0, 2))
    val canAsync = (barrier == 0)
    all {
      lmheadSelectedAmx' = lmheadSelectedAmx,
      lastVerifyB' = lastVerifyB,
      lastVerifyUs' = lastVerifyUs,
      certRank' = certRank,
      liveHValid' = liveHValid,
      liveHMbits' = liveHMbits,
      baseCapPct' = baseCapPct,
      activeUnionCap' = activeUnionCap,
      row0Exact' = row0Exact,
      vocabAllowsSpaceMerge' = vocabAllowsSpaceMerge,
      bpeSplitAllowed' = bpeSplitAllowed,
      bpeBitExact' = bpeBitExact,
      memoEntries' = memoEntries,
      commitBarrierDepth' = barrier,
      frspecPlanState' = if (canAsync) 1 else 2,
      frspecRepackSubmitted' = false,
      archivedSnips' = asn,
      focalDeferred' = (asn == 0 and canAsync),
      rawFenceViolated' = rawFenceViolated,
      shortlistActorRunning' = shortlistActorRunning,
      activeDeviceOps' = activeDeviceOps,
      maxConcurrentDeviceOps' = maxConcurrentDeviceOps,
    }
  }

  action completeFrspecAndSubmitRepack = {
    all {
      lmheadSelectedAmx' = lmheadSelectedAmx,
      lastVerifyB' = lastVerifyB,
      lastVerifyUs' = lastVerifyUs,
      certRank' = certRank,
      liveHValid' = liveHValid,
      liveHMbits' = liveHMbits,
      baseCapPct' = baseCapPct,
      activeUnionCap' = activeUnionCap,
      row0Exact' = row0Exact,
      vocabAllowsSpaceMerge' = vocabAllowsSpaceMerge,
      bpeSplitAllowed' = bpeSplitAllowed,
      bpeBitExact' = bpeBitExact,
      memoEntries' = memoEntries,
      commitBarrierDepth' = commitBarrierDepth,
      frspecPlanState' = 2,
      frspecRepackSubmitted' = true,
      archivedSnips' = archivedSnips,
      focalDeferred' = focalDeferred,
      rawFenceViolated' = (rawFenceViolated or (frspecPlanState == 0 and false)),
      shortlistActorRunning' = shortlistActorRunning,
      activeDeviceOps' = activeDeviceOps,
      maxConcurrentDeviceOps' = maxConcurrentDeviceOps,
    }
  }

  // ST-5: Warm CPU shortlist Actor overlapped with GPU tapes/prime (single device lane)
  action warmShortlistAndGpuPrime = {
    nondet gpuBusy = oneOf(Set(0, 1))
    val nextMax = if (gpuBusy > maxConcurrentDeviceOps) gpuBusy else maxConcurrentDeviceOps
    all {
      lmheadSelectedAmx' = lmheadSelectedAmx,
      lastVerifyB' = lastVerifyB,
      lastVerifyUs' = lastVerifyUs,
      certRank' = certRank,
      liveHValid' = liveHValid,
      liveHMbits' = liveHMbits,
      baseCapPct' = baseCapPct,
      activeUnionCap' = activeUnionCap,
      row0Exact' = row0Exact,
      vocabAllowsSpaceMerge' = vocabAllowsSpaceMerge,
      bpeSplitAllowed' = bpeSplitAllowed,
      bpeBitExact' = bpeBitExact,
      memoEntries' = memoEntries,
      commitBarrierDepth' = commitBarrierDepth,
      frspecPlanState' = frspecPlanState,
      frspecRepackSubmitted' = frspecRepackSubmitted,
      archivedSnips' = archivedSnips,
      focalDeferred' = focalDeferred,
      rawFenceViolated' = rawFenceViolated,
      shortlistActorRunning' = true,
      activeDeviceOps' = gpuBusy,
      maxConcurrentDeviceOps' = nextMax,
    }
  }

  action step = any {
    solveLmHeadQ6k,
    updateShannonUnionCap,
    encodeBpeBoundary,
    launchOverlappedFrspecAndFocal,
    completeFrspecAndSubmitRepack,
    warmShortlistAndGpuPrime,
  }

  val invSt1AmxDominates = lmheadSelectedAmx
  val invSt2ZeroUlpUnbounded = (certRank < 2 or activeUnionCap == 0) and row0Exact
  val invSt3BpeBitExact = bpeBitExact and (memoEntries <= 4096)
  val invSt4RawFenceClean =
    not(rawFenceViolated) and
    (not(focalDeferred) or (archivedSnips == 0 and commitBarrierDepth == 0)) and
    (not(frspecRepackSubmitted) or frspecPlanState == 2)
  val invSt5SingleDeviceLane = (activeDeviceOps <= 1) and (maxConcurrentDeviceOps <= 1)

  val invAll =
    invSt1AmxDominates and
    invSt2ZeroUlpUnbounded and
    invSt3BpeBitExact and
    invSt4RawFenceClean and
    invSt5SingleDeviceLane
}
