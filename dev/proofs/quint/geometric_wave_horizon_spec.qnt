// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Specification:
// Single-Authority DecodeEngine Geometric Wave-Horizon, Compile-Only
// Dyadic Prewarm Latch & Cost-Optimal Prefill Partition Protocol.
//
// Models concurrent multi-actor wave selection, censoring-aware geometric
// survival updates, epistemic confidence fusion, cost-optimal prefill
// chunking against double-pass tile cliffs, idempotent compile-only
// dyadic prewarm with policy-revision fencing, and exact-once atomic close.

module geometric_wave_horizon_spec {

  pure val BP_SCALE: int = 10000
  pure val MIN_LAT_US: int = 1000
  pure val MAX_LAT_US: int = 500000
  pure val MAX_PREFILL_CHUNK: int = 64
  pure val CANONICAL_BATCHES: List[int] = [1, 2, 4, 8, 16, 32]
  pure val ACTORS: Set[int] = Set(1, 2, 3, 4)

  pure def clamp(v: int, lo: int, hi: int): int =
    if (v < lo) lo else if (v > hi) hi else v

  pure def isCanonicalBatch(b: int): bool =
    b == 1 or b == 2 or b == 4 or b == 8 or b == 16 or b == 32

  pure def bucketIdx(b: int): int =
    if (b <= 1) 0
    else if (b <= 2) 1
    else if (b <= 4) 2
    else if (b <= 8) 3
    else if (b <= 16) 4
    else 5

  // Exact fixed-point integer geometric-chain survival sum S(b, p):
  //   term_0 = 10000, term_{k+1} = floor(term_k * p / 10000), S(b, p) = sum_{k=0}^{b-1} term_k
  pure def geomExpectedBp(b: int, pBp: int): int =
    val p = clamp(pBp, 0, BP_SCALE)
    if (b <= 1) BP_SCALE
    else
      // Exact bounded iteration for canonical batches b <= 32
      val steps = range(0, b - 1)
      val st = steps.foldl({ term: BP_SCALE, total: BP_SCALE }, (s, _) => {
        val nt = (s.term * p) / BP_SCALE
        { term: nt, total: s.total + nt }
      })
      st.total

  // Legacy linear expectation (strict upper bound for geometric survival)
  pure def linearUpperBp(b: int, pBp: int): int =
    val p = clamp(pBp, 0, BP_SCALE)
    if (b <= 1) BP_SCALE else BP_SCALE + (b - 1) * p

  // Censoring-aware geometric survival observation:
  //   - Uncensored miss (acc < draft): acc / (acc + 1) (tail-invariant)
  //   - Right-censored full accept (acc == draft): BP_SCALE (zero failures observed;
  //     EWMA provides Bayesian shrinkage without trapping narrow batches at a fixed point)
  pure def observeSurvivalBp(acc: int, draft: int): int =
    val d = if (draft < 1) 1 else draft
    val a = clamp(acc, 0, d)
    if (a < d) (a * BP_SCALE) / (a + 1)
    else BP_SCALE

  // Match context depth -> structural epistemic confidence prior (basis points)
  pure def matchDepthConfidenceBp(depth: int, treeMode: bool): int =
    if (treeMode)
      if (depth <= 0) 5500
      else if (depth == 1) 6500
      else if (depth == 2) 7600
      else if (depth == 3) 8400
      else 8900
    else
      if (depth <= 0) 0
      else if (depth == 1) 4500
      else if (depth == 2) 6800
      else if (depth == 3) 8000
      else if (depth == 4) 8800
      else if (depth == 5) 9300
      else 9700

  // Epistemic fusion of online geometric posterior & structural draft confidence:
  // Conservative weighted geometric cap preventing shallow-match runaway escalation.
  pure def fuseSurvivalConfidenceBp(postBp: int, confBp: int): int =
    val p = clamp(postBp, 0, BP_SCALE)
    val c = clamp(confBp, 0, BP_SCALE)
    val blend = (p + c) / 2
    if (c < blend) c else blend

  // Exact integer cross-multiplied yield comparison: geom(cand)/lat(cand) > geom(ref)/lat(ref)
  pure def geomYieldBeats(candB: int, refB: int, effP: int, latCand: int, latRef: int): bool =
    geomExpectedBp(candB, effP) * latRef > geomExpectedBp(refB, effP) * latCand

  pure def selectGeometricBatch(lats: List[int], effP: int, cap: int): int =
    if (effP <= 0 or cap <= 1) 1
    else
      CANONICAL_BATCHES.foldl(1, (best, cand) =>
        if (cand <= cap and geomYieldBeats(cand, best, effP, lats[bucketIdx(cand)], lats[bucketIdx(best)]))
          cand
        else best
      )

  // Dyadic prefill cost profile (microseconds) exhibiting the double-pass cliff on 33..48
  pure def prefillChunkCostUs(c: int): int =
    if (c <= 0) 0
    else if (c <= 1) 17500
    else if (c <= 2) 22000
    else if (c <= 4) 26500
    else if (c <= 8) 37500
    else if (c <= 16) 54500
    else if (c <= 32) 102000
    else 175000

  // Optimal single-segment remainder partition for r in 0..64:
  // Splits the 33..48 double-pass cliff into 32 + (r - 32) whenever strictly cheaper.
  pure def optimalRemainderCost(r: int): int =
    if (r <= 0) 0
    else if (r <= 32) prefillChunkCostUs(r)
    else
      val oneWave = prefillChunkCostUs(r)
      val split32 = prefillChunkCostUs(32) + prefillChunkCostUs(r - 32)
      if (split32 < oneWave) split32 else oneWave

  pure def optimalRemainderChunks(r: int): List[int] =
    if (r <= 0) []
    else if (r <= 32) [r]
    else if (prefillChunkCostUs(32) + prefillChunkCostUs(r - 32) < prefillChunkCostUs(r))
      [32, r - 32]
    else [r]

  pure def greedyPrefillCost(total: int): int =
    if (total <= 0) 0
    else
      val full64 = total / 64
      val rem = total % 64
      full64 * prefillChunkCostUs(64) + prefillChunkCostUs(rem)

  pure def optimalPrefillCost(total: int): int =
    if (total <= 0) 0
    else
      val full64 = total / 64
      val rem = total % 64
      full64 * prefillChunkCostUs(64) + optimalRemainderCost(rem)

  // -------------------------------------------------------------------------
  // Stateful Concurrent Protocol Model
  // -------------------------------------------------------------------------

  var closed: bool
  var closeEvents: int
  var epoch: int
  var policyRev: int
  var prewarmRev: int
  var prewarmCount: int
  var prewarmGpuWaves: int
  var survivalBp: int
  var latsUs: List[int]
  var wavesSelected: int
  var staleRejected: int
  var postCloseRejected: int
  var lastSelectedB: int
  var lastSelectedCap: int
  var lastSelectedLat1: int
  var lastSelectedLatB: int
  var lastEffP: int
  var lastPrefillTotal: int
  var lastPrefillDpCost: int
  var lastPrefillGreedyCost: int
  var lastPrefillSum: int
  var pendingActorEpoch: int -> int
  var pendingActorBatch: int -> int

  action init = all {
    closed' = false,
    closeEvents' = 0,
    epoch' = 1,
    policyRev' = 1,
    prewarmRev' = 0,
    prewarmCount' = 0,
    prewarmGpuWaves' = 0,
    survivalBp' = 7500,
    latsUs' = [17500, 22000, 31500, 43000, 63000, 115000],
    wavesSelected' = 0,
    staleRejected' = 0,
    postCloseRejected' = 0,
    lastSelectedB' = 1,
    lastSelectedCap' = 1,
    lastSelectedLat1' = 17500,
    lastSelectedLatB' = 17500,
    lastEffP' = 7500,
    lastPrefillTotal' = 0,
    lastPrefillDpCost' = 0,
    lastPrefillGreedyCost' = 0,
    lastPrefillSum' = 0,
    pendingActorEpoch' = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0),
    pendingActorBatch' = Map(1 -> 1, 2 -> 1, 3 -> 1, 4 -> 1),
  }

  // Compile-only dyadic prewarm (exact-once per policyRev, 0 GPU compute waves, fail-closed)
  action prewarmDyadic = all {
    if (closed) all {
      postCloseRejected' = postCloseRejected + 1,
      prewarmRev' = prewarmRev,
      prewarmCount' = prewarmCount,
      prewarmGpuWaves' = prewarmGpuWaves,
    } else if (prewarmRev == policyRev) all {
      // Idempotent fast-path no-op
      postCloseRejected' = postCloseRejected,
      prewarmRev' = prewarmRev,
      prewarmCount' = prewarmCount,
      prewarmGpuWaves' = prewarmGpuWaves,
    } else all {
      postCloseRejected' = postCloseRejected,
      prewarmRev' = policyRev,
      prewarmCount' = prewarmCount + 1,
      prewarmGpuWaves' = prewarmGpuWaves, // Strictly 0 GPU waves during compile-only prewarm!
    },
    closed' = closed,
    closeEvents' = closeEvents,
    epoch' = epoch,
    policyRev' = policyRev,
    survivalBp' = survivalBp,
    latsUs' = latsUs,
    wavesSelected' = wavesSelected,
    staleRejected' = staleRejected,
    lastSelectedB' = lastSelectedB,
    lastSelectedCap' = lastSelectedCap,
    lastSelectedLat1' = lastSelectedLat1,
    lastSelectedLatB' = lastSelectedLatB,
    lastEffP' = lastEffP,
    lastPrefillTotal' = lastPrefillTotal,
    lastPrefillDpCost' = lastPrefillDpCost,
    lastPrefillGreedyCost' = lastPrefillGreedyCost,
    lastPrefillSum' = lastPrefillSum,
    pendingActorEpoch' = pendingActorEpoch,
    pendingActorBatch' = pendingActorBatch,
  }

  action bumpPolicyRev = all {
    not(closed),
    policyRev' = policyRev + 1,
    closed' = closed,
    closeEvents' = closeEvents,
    epoch' = epoch,
    prewarmRev' = prewarmRev,
    prewarmCount' = prewarmCount,
    prewarmGpuWaves' = prewarmGpuWaves,
    survivalBp' = survivalBp,
    latsUs' = latsUs,
    wavesSelected' = wavesSelected,
    staleRejected' = staleRejected,
    postCloseRejected' = postCloseRejected,
    lastSelectedB' = lastSelectedB,
    lastSelectedCap' = lastSelectedCap,
    lastSelectedLat1' = lastSelectedLat1,
    lastSelectedLatB' = lastSelectedLatB,
    lastEffP' = lastEffP,
    lastPrefillTotal' = lastPrefillTotal,
    lastPrefillDpCost' = lastPrefillDpCost,
    lastPrefillGreedyCost' = lastPrefillGreedyCost,
    lastPrefillSum' = lastPrefillSum,
    pendingActorEpoch' = pendingActorEpoch,
    pendingActorBatch' = pendingActorBatch,
  }

  action selectWave(actor: int, draftLen: int, matchDepth: int, treeMode: bool): bool = {
    val cap = clamp(draftLen + 1, 1, 32)
    val confBp = matchDepthConfidenceBp(matchDepth, treeMode)
    val effP = fuseSurvivalConfidenceBp(survivalBp, confBp)
    val chosen = if (closed) 1 else selectGeometricBatch(latsUs, effP, cap)
    all {
      wavesSelected' = wavesSelected + 1,
      lastSelectedB' = chosen,
      lastSelectedCap' = cap,
      lastSelectedLat1' = latsUs[0],
      lastSelectedLatB' = latsUs[bucketIdx(chosen)],
      lastEffP' = effP,
      pendingActorEpoch' = pendingActorEpoch.set(actor, epoch),
      pendingActorBatch' = pendingActorBatch.set(actor, chosen),
      closed' = closed,
      closeEvents' = closeEvents,
      epoch' = epoch,
      policyRev' = policyRev,
      prewarmRev' = prewarmRev,
      prewarmCount' = prewarmCount,
      prewarmGpuWaves' = prewarmGpuWaves,
      survivalBp' = survivalBp,
      latsUs' = latsUs,
      staleRejected' = staleRejected,
      postCloseRejected' = postCloseRejected,
      lastPrefillTotal' = lastPrefillTotal,
      lastPrefillDpCost' = lastPrefillDpCost,
      lastPrefillGreedyCost' = lastPrefillGreedyCost,
      lastPrefillSum' = lastPrefillSum,
    }
  }

  action observeWave(actor: int, accRaw: int, obsUs: int): bool = {
    val capEp = pendingActorEpoch.get(actor)
    val b = pendingActorBatch.get(actor)
    if (closed or capEp != epoch or capEp == 0) all {
      staleRejected' = staleRejected + 1,
      survivalBp' = survivalBp,
      latsUs' = latsUs,
      closed' = closed,
      closeEvents' = closeEvents,
      epoch' = epoch,
      policyRev' = policyRev,
      prewarmRev' = prewarmRev,
      prewarmCount' = prewarmCount,
      prewarmGpuWaves' = prewarmGpuWaves,
      wavesSelected' = wavesSelected,
      postCloseRejected' = postCloseRejected,
      lastSelectedB' = lastSelectedB,
      lastSelectedCap' = lastSelectedCap,
      lastSelectedLat1' = lastSelectedLat1,
      lastSelectedLatB' = lastSelectedLatB,
      lastEffP' = lastEffP,
      lastPrefillTotal' = lastPrefillTotal,
      lastPrefillDpCost' = lastPrefillDpCost,
      lastPrefillGreedyCost' = lastPrefillGreedyCost,
      lastPrefillSum' = lastPrefillSum,
      pendingActorEpoch' = pendingActorEpoch,
      pendingActorBatch' = pendingActorBatch,
    } else {
      val idx = bucketIdx(b)
      val oldL = latsUs[idx]
      val sampL = clamp(obsUs, MIN_LAT_US, if (oldL * 2 > MAX_LAT_US) MAX_LAT_US else oldL * 2)
      val newL = clamp((oldL * 3 + sampL) / 4, MIN_LAT_US, MAX_LAT_US)
      val newSurv = if (b <= 1) survivalBp
                    else clamp((survivalBp * 3 + observeSurvivalBp(accRaw, b - 1)) / 4, 0, BP_SCALE)
      all {
        staleRejected' = staleRejected,
        survivalBp' = newSurv,
        latsUs' = latsUs.replaceAt(idx, newL),
        closed' = closed,
        closeEvents' = closeEvents,
        epoch' = epoch,
        policyRev' = policyRev,
        prewarmRev' = prewarmRev,
        prewarmCount' = prewarmCount,
        prewarmGpuWaves' = prewarmGpuWaves,
        wavesSelected' = wavesSelected,
        postCloseRejected' = postCloseRejected,
        lastSelectedB' = lastSelectedB,
        lastSelectedCap' = lastSelectedCap,
        lastSelectedLat1' = lastSelectedLat1,
        lastSelectedLatB' = lastSelectedLatB,
        lastEffP' = lastEffP,
        lastPrefillTotal' = lastPrefillTotal,
        lastPrefillDpCost' = lastPrefillDpCost,
        lastPrefillGreedyCost' = lastPrefillGreedyCost,
        lastPrefillSum' = lastPrefillSum,
        pendingActorEpoch' = pendingActorEpoch,
        pendingActorBatch' = pendingActorBatch,
      }
    }
  }

  action planPrefill(total: int): bool = {
    val full64 = total / 64
    val rem = total % 64
    val remChunks = optimalRemainderChunks(rem)
    val remSum = remChunks.foldl(0, (a, x) => a + x)
    all {
      lastPrefillTotal' = total,
      lastPrefillDpCost' = optimalPrefillCost(total),
      lastPrefillGreedyCost' = greedyPrefillCost(total),
      lastPrefillSum' = full64 * 64 + remSum,
      closed' = closed,
      closeEvents' = closeEvents,
      epoch' = epoch,
      policyRev' = policyRev,
      prewarmRev' = prewarmRev,
      prewarmCount' = prewarmCount,
      prewarmGpuWaves' = prewarmGpuWaves,
      survivalBp' = survivalBp,
      latsUs' = latsUs,
      wavesSelected' = wavesSelected,
      staleRejected' = staleRejected,
      postCloseRejected' = postCloseRejected,
      lastSelectedB' = lastSelectedB,
      lastSelectedCap' = lastSelectedCap,
      lastSelectedLat1' = lastSelectedLat1,
      lastSelectedLatB' = lastSelectedLatB,
      lastEffP' = lastEffP,
      pendingActorEpoch' = pendingActorEpoch,
      pendingActorBatch' = pendingActorBatch,
    }
  }

  action resetHorizon = all {
    not(closed),
    epoch' = epoch + 1,
    survivalBp' = 6500,
    latsUs' = [17500, 22000, 31500, 43000, 63000, 115000],
    closed' = closed,
    closeEvents' = closeEvents,
    policyRev' = policyRev,
    prewarmRev' = prewarmRev,
    prewarmCount' = prewarmCount,
    prewarmGpuWaves' = prewarmGpuWaves,
    wavesSelected' = wavesSelected,
    staleRejected' = staleRejected,
    postCloseRejected' = postCloseRejected,
    lastSelectedB' = lastSelectedB,
    lastSelectedCap' = lastSelectedCap,
    lastSelectedLat1' = lastSelectedLat1,
    lastSelectedLatB' = lastSelectedLatB,
    lastEffP' = lastEffP,
    lastPrefillTotal' = lastPrefillTotal,
    lastPrefillDpCost' = lastPrefillDpCost,
    lastPrefillGreedyCost' = lastPrefillGreedyCost,
    lastPrefillSum' = lastPrefillSum,
    pendingActorEpoch' = pendingActorEpoch,
    pendingActorBatch' = pendingActorBatch,
  }

  action closeHorizon = all {
    closed' = true,
    closeEvents' = if (closed) closeEvents else closeEvents + 1,
    epoch' = epoch,
    policyRev' = policyRev,
    prewarmRev' = prewarmRev,
    prewarmCount' = prewarmCount,
    prewarmGpuWaves' = prewarmGpuWaves,
    survivalBp' = survivalBp,
    latsUs' = latsUs,
    wavesSelected' = wavesSelected,
    staleRejected' = staleRejected,
    postCloseRejected' = postCloseRejected,
    lastSelectedB' = lastSelectedB,
    lastSelectedCap' = lastSelectedCap,
    lastSelectedLat1' = lastSelectedLat1,
    lastSelectedLatB' = lastSelectedLatB,
    lastEffP' = lastEffP,
    lastPrefillTotal' = lastPrefillTotal,
    lastPrefillDpCost' = lastPrefillDpCost,
    lastPrefillGreedyCost' = lastPrefillGreedyCost,
    lastPrefillSum' = lastPrefillSum,
    pendingActorEpoch' = pendingActorEpoch,
    pendingActorBatch' = pendingActorBatch,
  }

  action step = any {
    prewarmDyadic,
    bumpPolicyRev,
    nondet actor = oneOf(ACTORS)
    nondet draftLen = oneOf(Set(0, 1, 3, 7, 15, 31))
    nondet depth = oneOf(Set(0, 1, 2, 3, 4, 6))
    nondet treeM = oneOf(Set(false, true))
    selectWave(actor, draftLen, depth, treeM),
    nondet actor = oneOf(ACTORS)
    nondet acc = oneOf(Set(0, 1, 3, 7, 15, 31))
    nondet us = oneOf(Set(15000, 22000, 32000, 44000, 64000, 118000, 350000))
    observeWave(actor, acc, us),
    nondet tot = oneOf(Set(0, 1, 15, 32, 36, 44, 48, 56, 64, 79, 135, 151))
    planPrefill(tot),
    resetHorizon,
    closeHorizon,
  }

  // -------------------------------------------------------------------------
  // Safety Invariants
  // -------------------------------------------------------------------------

  val invBounds: bool = and {
    epoch >= 1,
    policyRev >= 1,
    prewarmRev >= 0,
    prewarmRev <= policyRev,
    prewarmCount >= 0,
    prewarmCount <= policyRev,
    prewarmGpuWaves == 0,
    closeEvents <= 1,
    survivalBp >= 0 and survivalBp <= BP_SCALE,
    latsUs.length() == 6,
    0.to(5).forall(i => latsUs[i] >= MIN_LAT_US and latsUs[i] <= MAX_LAT_US),
  }

  val invGeometricSurvival: bool = and {
    isCanonicalBatch(lastSelectedB),
    lastSelectedB >= 1 and lastSelectedB <= lastSelectedCap,
    geomExpectedBp(lastSelectedB, lastEffP) >= BP_SCALE,
    geomExpectedBp(lastSelectedB, lastEffP) <= linearUpperBp(lastSelectedB, lastEffP),
    geomExpectedBp(lastSelectedB, lastEffP) * lastSelectedLat1 >= BP_SCALE * lastSelectedLatB or closed or lastSelectedB == 1,
    if (lastEffP == 0) lastSelectedB == 1 else true,
  }

  val invPrefillOptimality: bool = and {
    lastPrefillSum == lastPrefillTotal,
    lastPrefillDpCost <= lastPrefillGreedyCost,
  }

  val invCloseMonotonicity: bool =
    if (closed) closeEvents == 1 else closeEvents == 0

  val invAll: bool = and {
    invBounds,
    invGeometricSurvival,
    invPrefillOptimality,
    invCloseMonotonicity,
  }

  // -------------------------------------------------------------------------
  // Deterministic Unit Tests
  // -------------------------------------------------------------------------

  run prewarmIdempotentAndFailClosedTest =
    init
      .then(prewarmDyadic)
      .expect(prewarmCount == 1 and prewarmRev == 1 and prewarmGpuWaves == 0)
      .then(prewarmDyadic)
      .expect(prewarmCount == 1 and prewarmRev == 1 and prewarmGpuWaves == 0)
      .then(bumpPolicyRev)
      .then(prewarmDyadic)
      .expect(prewarmCount == 2 and prewarmRev == 2 and prewarmGpuWaves == 0)
      .then(closeHorizon)
      .then(prewarmDyadic)
      .expect(closed and closeEvents == 1 and postCloseRejected == 1 and prewarmCount == 2)

  run geometricStopsOvershootTest =
    init
      .then(selectWave(1, 31, 2, false))
      .expect(lastSelectedB <= 8 and geomExpectedBp(lastSelectedB, lastEffP) <= linearUpperBp(lastSelectedB, lastEffP))
      .then(selectWave(2, 31, 0, false))
      .expect(lastSelectedB == 1)

  run prefillCliffEliminationTest =
    init
      .then(planPrefill(44))
      .expect(lastPrefillSum == 44 and lastPrefillDpCost < lastPrefillGreedyCost)
      .then(planPrefill(151))
      .expect(lastPrefillSum == 151 and lastPrefillDpCost <= lastPrefillGreedyCost)
}
