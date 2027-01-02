// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Concurrent Multi-Actor Formal Model of the Single-Authority DecodeEngine
// Epistemic Wave-Execution & Pareto Roofline Batch Governor.
//
// Models six coupled domains under concurrent actors and adversarial escapes:
//   1. Canonical Pareto batch lattice quantization ({1, 2, 4, 8, 16, 32}) with
//      zero dummy padding and exact lossless greedy parity.
//   2. Exact integer yield-per-microsecond break-even batch selection with
//      bounded EWMA latencies and acceptance-rate basis points.
//   3. Fused single-command-buffer cached recurrent restore-and-replay with
//      orthogonal linear-chain vs. physical-recurrence separation.
//   4. Profile-revision-fenced tile shape-plan memoization.
//   5. Generation-versioned Ascent lineage verification cache equivalence.
//   6. Monotonic epoch fencing, exact-once atomic close latch, and telemetry
//      conservation across concurrent actor operations and escapes.

module epistemic_wave_governor_spec {

  // =========================================================================
  // 1. Domain Constants & Typed State Records
  // =========================================================================

  pure val BP_SCALE: int = 10000
  pure val MIN_LAT_US: int = 1000
  pure val MAX_LAT_US: int = 500000
  pure val SHAPE_CAP: int = 6
  pure val ACTOR_IDS: Set[int] = Set(1, 2, 3, 4)
  pure val CANONICAL_BATCHES: Set[int] = Set(1, 2, 4, 8, 16, 32)
  pure val DRAFT_LENS: Set[int] = Set(0, 1, 2, 3, 5, 7, 11, 15, 23, 31)
  pure val MAX_GAMMAS: Set[int] = Set(0, 3, 7, 15, 31)
  pure val SEQ_REMS: Set[int] = Set(1, 4, 8, 16, 32, 64)
  pure val ROLLBACK_TARGETS: Set[int] = Set(0, 1, 2)

  type LatVec = {
    lOne: int,
    lTwo: int,
    lFour: int,
    lEight: int,
    lSixteen: int,
    lThirty: int
  }

  type GovernorRec = {
    closed: bool,
    epoch: int,
    alphaBp: int,
    lats: LatVec,
    wavesGoverned: int,
    bOneWaves: int,
    batchedWaves: int,
    canonicalSnaps: int,
    staleRejected: int,
    nonCanonicalEmitted: int,
    dummyPaddingEmitted: int,
    breakEvenViolations: int
  }

  type RecurrentRec = {
    hasRecurrent: bool,
    forceChain: bool,
    pos: int,
    snapCount: int,
    fusedCbCount: int,
    unfusedSaved: int,
    replayHits: int,
    replayMisses: int,
    cacheVersion: int,
    cachedNAcc: int,
    cacheValid: bool,
    phantomRecOps: int
  }

  type ShapeMemoRec = {
    liveRev: int,
    seenRev: int,
    entries: int,
    hits: int,
    misses: int,
    staleReads: int,
    invalidates: int
  }

  type LineageCacheRec = {
    genCount: int,
    genVersion: int,
    cachedVersion: int,
    cachedTarget: int,
    cachedValid: bool,
    cachePresent: bool,
    ascentRuns: int,
    cacheHits: int,
    staleCacheReads: int
  }

  type ActorRec = {
    inFlight: bool,
    capturedEpoch: int,
    selectedBatch: int,
    proposedDraft: int
  }

  pure val DEFAULT_LATS: LatVec = {
    lOne: 18000,
    lTwo: 25000,
    lFour: 38000,
    lEight: 47000,
    lSixteen: 70000,
    lThirty: 119000
  }

  pure val IDLE_ACTOR: ActorRec = {
    inFlight: false,
    capturedEpoch: 0,
    selectedBatch: 1,
    proposedDraft: 0
  }

  // =========================================================================
  // 2. Pure Mathematical Helpers (Exact Mirror of Lean & Scheme)
  // =========================================================================

  pure def isCanonical(b: int): bool =
    b == 1 or b == 2 or b == 4 or b == 8 or b == 16 or b == 32

  pure def clampInt(v: int, lo: int, hi: int): int =
    if (v < lo) lo else if (v > hi) hi else v

  pure def ewmaStep(oldVal: int, sampleVal: int, lo: int, hi: int): int =
    clampInt(((oldVal * 3) + clampInt(sampleVal, lo, hi)) / 4, lo, hi)

  pure def latForBucket(ls: LatVec, b: int): int =
    if (b <= 1) ls.lOne
    else if (b <= 2) ls.lTwo
    else if (b <= 4) ls.lFour
    else if (b <= 8) ls.lEight
    else if (b <= 16) ls.lSixteen
    else ls.lThirty

  pure def winsorizedLatEwma(oldVal: int, sampleVal: int, lo: int, hi: int): int =
    val cap = if (oldVal * 2 < hi) oldVal * 2 else hi
    clampInt(((oldVal * 3) + clampInt(sampleVal, lo, cap)) / 4, lo, hi)

  pure def updateLatForBucket(ls: LatVec, b: int, obsUs: int): LatVec =
    if (b <= 1) { ...ls, lOne: winsorizedLatEwma(ls.lOne, obsUs, MIN_LAT_US, MAX_LAT_US) }
    else if (b <= 2) { ...ls, lTwo: winsorizedLatEwma(ls.lTwo, obsUs, MIN_LAT_US, MAX_LAT_US) }
    else if (b <= 4) { ...ls, lFour: winsorizedLatEwma(ls.lFour, obsUs, MIN_LAT_US, MAX_LAT_US) }
    else if (b <= 8) { ...ls, lEight: winsorizedLatEwma(ls.lEight, obsUs, MIN_LAT_US, MAX_LAT_US) }
    else if (b <= 16) { ...ls, lSixteen: winsorizedLatEwma(ls.lSixteen, obsUs, MIN_LAT_US, MAX_LAT_US) }
    else { ...ls, lThirty: winsorizedLatEwma(ls.lThirty, obsUs, MIN_LAT_US, MAX_LAT_US) }

  pure def expectedToksBp(b: int, alphaBp: int): int =
    val a = clampInt(alphaBp, 0, BP_SCALE)
    if (b <= 1) BP_SCALE else BP_SCALE + (b - 1) * a

  pure def yieldBeats(candB: int, refB: int, alphaBp: int, ls: LatVec): bool =
    expectedToksBp(candB, alphaBp) * latForBucket(ls, refB) >
      expectedToksBp(refB, alphaBp) * latForBucket(ls, candB)

  pure def pickBetter(ls: LatVec, alphaBp: int, bestB: int, candB: int, cap: int): int =
    if (candB <= cap and yieldBeats(candB, bestB, alphaBp, ls)) candB else bestB

  pure def effectiveCap(draftLen: int, maxGamma: int, seqRem: int, maxBatch: int): int =
    val cOne = if (draftLen + 1 <= maxGamma + 1) draftLen + 1 else maxGamma + 1
    val cTwo = if (cOne <= seqRem) cOne else seqRem
    val cThree = if (cTwo <= maxBatch) cTwo else maxBatch
    if (cThree >= 1) cThree else 1

  pure def selectOptimalBatch(ls: LatVec, alphaBp: int, cap: int): int =
    val bTwo = pickBetter(ls, alphaBp, 1, 2, cap)
    val bFour = pickBetter(ls, alphaBp, bTwo, 4, cap)
    val bEight = pickBetter(ls, alphaBp, bFour, 8, cap)
    val bSixteen = pickBetter(ls, alphaBp, bEight, 16, cap)
    pickBetter(ls, alphaBp, bSixteen, 32, cap)

  pure def latsValid(ls: LatVec): bool =
    ls.lOne >= MIN_LAT_US and ls.lOne <= MAX_LAT_US and
    ls.lTwo >= MIN_LAT_US and ls.lTwo <= MAX_LAT_US and
    ls.lFour >= MIN_LAT_US and ls.lFour <= MAX_LAT_US and
    ls.lEight >= MIN_LAT_US and ls.lEight <= MAX_LAT_US and
    ls.lSixteen >= MIN_LAT_US and ls.lSixteen <= MAX_LAT_US and
    ls.lThirty >= MIN_LAT_US and ls.lThirty <= MAX_LAT_US

  pure def oracleLineageValid(genCount: int, target: int): bool =
    genCount >= 1 and target >= 0 and target < genCount

  // =========================================================================
  // 3. Mutable State Variables
  // =========================================================================

  var gov: GovernorRec
  var recGdn: RecurrentRec
  var recGqa: RecurrentRec
  var shapeMemo: ShapeMemoRec
  var lineage: LineageCacheRec
  var actors: int -> ActorRec

  // =========================================================================
  // 4. Initial State
  // =========================================================================

  action init = all {
    gov' = {
      closed: false,
      epoch: 1,
      alphaBp: 6500,
      lats: DEFAULT_LATS,
      wavesGoverned: 0,
      bOneWaves: 0,
      batchedWaves: 0,
      canonicalSnaps: 0,
      staleRejected: 0,
      nonCanonicalEmitted: 0,
      dummyPaddingEmitted: 0,
      breakEvenViolations: 0
    },
    recGdn' = {
      hasRecurrent: true,
      forceChain: true,
      pos: 0,
      snapCount: 0,
      fusedCbCount: 0,
      unfusedSaved: 0,
      replayHits: 0,
      replayMisses: 0,
      cacheVersion: 1,
      cachedNAcc: 0,
      cacheValid: false,
      phantomRecOps: 0
    },
    recGqa' = {
      hasRecurrent: false,
      forceChain: true,
      pos: 0,
      snapCount: 0,
      fusedCbCount: 0,
      unfusedSaved: 0,
      replayHits: 0,
      replayMisses: 0,
      cacheVersion: 1,
      cachedNAcc: 0,
      cacheValid: false,
      phantomRecOps: 0
    },
    shapeMemo' = {
      liveRev: 1,
      seenRev: 1,
      entries: 0,
      hits: 0,
      misses: 0,
      staleReads: 0,
      invalidates: 0
    },
    lineage' = {
      genCount: 1,
      genVersion: 1,
      cachedVersion: 0,
      cachedTarget: 0,
      cachedValid: false,
      cachePresent: false,
      ascentRuns: 0,
      cacheHits: 0,
      staleCacheReads: 0
    },
    actors' = ACTOR_IDS.mapBy(_ => IDLE_ACTOR)
  }

  // =========================================================================
  // 5. Concurrent State Transitions
  // =========================================================================

  action actorSelectWave(aid: int, draftLen: int, maxGamma: int, seqRem: int): bool = all {
    aid.in(ACTOR_IDS),
    not(actors.get(aid).inFlight),
    val cap = effectiveCap(draftLen, maxGamma, seqRem, 32)
    val chosen = if (gov.closed) 1 else selectOptimalBatch(gov.lats, gov.alphaBp, cap)
    val badCanon = if (isCanonical(chosen)) 0 else 1
    val badPad = if (chosen <= draftLen + 1) 0 else 1
    val badBreakEven =
      if (expectedToksBp(chosen, gov.alphaBp) * gov.lats.lOne >=
          BP_SCALE * latForBucket(gov.lats, chosen)) 0 else 1
    val snapped = if (chosen < cap and not(isCanonical(cap))) 1 else 0
    all {
      gov' = {
        ...gov,
        wavesGoverned: gov.wavesGoverned + 1,
        bOneWaves: if (chosen == 1) gov.bOneWaves + 1 else gov.bOneWaves,
        batchedWaves: if (chosen > 1) gov.batchedWaves + 1 else gov.batchedWaves,
        canonicalSnaps: gov.canonicalSnaps + snapped,
        nonCanonicalEmitted: gov.nonCanonicalEmitted + badCanon,
        dummyPaddingEmitted: gov.dummyPaddingEmitted + badPad,
        breakEvenViolations: gov.breakEvenViolations + badBreakEven
      },
      actors' = actors.set(aid, {
        inFlight: true,
        capturedEpoch: gov.epoch,
        selectedBatch: chosen,
        proposedDraft: draftLen
      }),
      recGdn' = recGdn,
      recGqa' = recGqa,
      shapeMemo' = shapeMemo,
      lineage' = lineage
    }
  }

  action actorObserveWave(aid: int, acceptedDraft: int, obsUs: int): bool = all {
    aid.in(ACTOR_IDS),
    actors.get(aid).inFlight,
    val act = actors.get(aid)
    val b = act.selectedBatch
    val staleOrClosed = gov.closed or act.capturedEpoch != gov.epoch
    val effDraft = if (b > 1) b - 1 else 0
    val clampedAcc = clampInt(acceptedDraft, 0, effDraft)
    val sampleAlpha = if (effDraft > 0) (clampedAcc * BP_SCALE) / effDraft else gov.alphaBp
    all {
      gov' =
        if (staleOrClosed) {
          ...gov,
          staleRejected: gov.staleRejected + 1
        } else {
          ...gov,
          alphaBp: if (effDraft > 0) ewmaStep(gov.alphaBp, sampleAlpha, 0, BP_SCALE) else gov.alphaBp,
          lats: updateLatForBucket(gov.lats, b, obsUs)
        },
      actors' = actors.set(aid, IDLE_ACTOR),
      recGdn' = recGdn,
      recGqa' = recGqa,
      shapeMemo' = shapeMemo,
      lineage' = lineage
    }
  }

  action actorAbortEscape(aid: int): bool = all {
    aid.in(ACTOR_IDS),
    actors.get(aid).inFlight,
    actors' = actors.set(aid, IDLE_ACTOR),
    gov' = gov,
    recGdn' = recGdn,
    recGqa' = recGqa,
    shapeMemo' = shapeMemo,
    lineage' = lineage
  }

  action resetGovernorEpoch: bool = all {
    not(gov.closed),
    gov' = { ...gov, epoch: gov.epoch + 1, alphaBp: 5000, lats: DEFAULT_LATS },
    recGdn' = { ...recGdn, pos: 0, cacheVersion: recGdn.cacheVersion + 1, cacheValid: false, cachedNAcc: 0 },
    recGqa' = { ...recGqa, pos: 0, cacheVersion: recGqa.cacheVersion + 1, cacheValid: false, cachedNAcc: 0 },
    shapeMemo' = shapeMemo,
    lineage' = lineage,
    actors' = actors
  }

  action beginTurnRearm: bool = all {
    not(gov.closed),
    gov' = { ...gov, alphaBp: if (gov.alphaBp < 6500) 6500 else gov.alphaBp },
    recGdn' = recGdn,
    recGqa' = recGqa,
    shapeMemo' = shapeMemo,
    lineage' = lineage,
    actors' = actors
  }

  action closeGovernor: bool = all {
    gov' = { ...gov, closed: true },
    recGdn' = { ...recGdn, cacheVersion: recGdn.cacheVersion + 1, cacheValid: false, cachedNAcc: 0 },
    recGqa' = recGqa,
    shapeMemo' = shapeMemo,
    lineage' = lineage,
    actors' = actors
  }

  action verifyRecurrentGdn(effN: int, nAcc: int): bool = all {
    effN.in(Set(2, 4, 8, 16, 32)),
    nAcc >= 1 and nAcc <= effN,
    val partial = nAcc < effN
    val hit = partial and recGdn.cacheValid and recGdn.cachedNAcc == nAcc
    all {
      recGdn' = {
        ...recGdn,
        pos: recGdn.pos + nAcc,
        snapCount: recGdn.snapCount + 1,
        fusedCbCount: if (partial) recGdn.fusedCbCount + 1 else recGdn.fusedCbCount,
        unfusedSaved: if (partial) recGdn.unfusedSaved + 1 else recGdn.unfusedSaved,
        replayHits: if (hit) recGdn.replayHits + 1 else recGdn.replayHits,
        replayMisses: if (partial and not(hit)) recGdn.replayMisses + 1 else recGdn.replayMisses,
        cachedNAcc: if (partial) nAcc else recGdn.cachedNAcc,
        cacheValid: if (partial) true else recGdn.cacheValid
      },
      gov' = gov,
      recGqa' = recGqa,
      shapeMemo' = shapeMemo,
      lineage' = lineage,
      actors' = actors
    }
  }

  action verifyNonRecurrentGqa(effN: int, nAcc: int): bool = all {
    effN.in(Set(2, 4, 8, 16, 32)),
    nAcc >= 1 and nAcc <= effN,
    all {
      recGqa' = {
        ...recGqa,
        pos: recGqa.pos + nAcc,
        phantomRecOps: recGqa.phantomRecOps + 0
      },
      gov' = gov,
      recGdn' = recGdn,
      shapeMemo' = shapeMemo,
      lineage' = lineage,
      actors' = actors
    }
  }

  action bumpShapeProfileRev: bool = all {
    shapeMemo' = { ...shapeMemo, liveRev: shapeMemo.liveRev + 1 },
    gov' = gov,
    recGdn' = recGdn,
    recGqa' = recGqa,
    lineage' = lineage,
    actors' = actors
  }

  action queryShapePlan(shapeKnown: bool): bool = all {
    val synced =
      if (shapeMemo.seenRev == shapeMemo.liveRev) shapeMemo
      else { ...shapeMemo, seenRev: shapeMemo.liveRev, entries: 0, invalidates: shapeMemo.invalidates + 1 }
    val isHit = shapeKnown and synced.entries > 0
    val nextEnt = if (not(isHit) and synced.entries < SHAPE_CAP) synced.entries + 1 else synced.entries
    all {
      shapeMemo' = {
        ...synced,
        entries: nextEnt,
        hits: if (isHit) synced.hits + 1 else synced.hits,
        misses: if (isHit) synced.misses else synced.misses + 1
      },
      gov' = gov,
      recGdn' = recGdn,
      recGqa' = recGqa,
      lineage' = lineage,
      actors' = actors
    }
  }

  action appendLineageGen: bool = all {
    lineage' = {
      ...lineage,
      genCount: lineage.genCount + 1,
      genVersion: lineage.genVersion + 1
    },
    gov' = gov,
    recGdn' = recGdn,
    recGqa' = recGqa,
    shapeMemo' = shapeMemo,
    actors' = actors
  }

  action verifyLineageDag(target: int): bool = all {
    target.in(ROLLBACK_TARGETS),
    val fresh = oracleLineageValid(lineage.genCount, target)
    val isHit = lineage.cachePresent and
                lineage.cachedVersion == lineage.genVersion and
                lineage.cachedTarget == target
    val badStale = if (isHit and lineage.cachedValid != fresh) 1 else 0
    all {
      lineage' =
        if (isHit) {
          ...lineage,
          cacheHits: lineage.cacheHits + 1,
          staleCacheReads: lineage.staleCacheReads + badStale
        } else {
          ...lineage,
          cachedVersion: lineage.genVersion,
          cachedTarget: target,
          cachedValid: fresh,
          cachePresent: true,
          ascentRuns: lineage.ascentRuns + 1
        },
      gov' = gov,
      recGdn' = recGdn,
      recGqa' = recGqa,
      shapeMemo' = shapeMemo,
      actors' = actors
    }
  }

  action step = any {
    nondet aid = ACTOR_IDS.oneOf()
    nondet dl = DRAFT_LENS.oneOf()
    nondet mg = MAX_GAMMAS.oneOf()
    nondet sr = SEQ_REMS.oneOf()
    actorSelectWave(aid, dl, mg, sr),

    nondet aid = ACTOR_IDS.oneOf()
    nondet acc = Set(0, 1, 2, 4, 7, 12, 15, 31).oneOf()
    nondet obs = Set(500, 18000, 25000, 38000, 47000, 70000, 119000, 600000).oneOf()
    actorObserveWave(aid, acc, obs),

    nondet aid = ACTOR_IDS.oneOf()
    actorAbortEscape(aid),

    resetGovernorEpoch,
    beginTurnRearm,
    closeGovernor,

    nondet effN = Set(2, 4, 8, 16, 32).oneOf()
    nondet nAcc = Set(1, 2, 4, 8, 16, 32).oneOf()
    verifyRecurrentGdn(effN, nAcc),

    nondet effN = Set(2, 4, 8, 16, 32).oneOf()
    nondet nAcc = Set(1, 2, 4, 8, 16, 32).oneOf()
    verifyNonRecurrentGqa(effN, nAcc),

    bumpShapeProfileRev,

    nondet known = Set(true, false).oneOf()
    queryShapePlan(known),

    appendLineageGen,

    nondet tgt = ROLLBACK_TARGETS.oneOf()
    verifyLineageDag(tgt)
  }

  // =========================================================================
  // 6. Safety, Conservation & Equivalence Invariants
  // =========================================================================

  val invCanonicalAndZeroPadding: bool =
    gov.nonCanonicalEmitted == 0 and
    gov.dummyPaddingEmitted == 0 and
    gov.breakEvenViolations == 0 and
    ACTOR_IDS.forall(aid =>
      val a = actors.get(aid)
      not(a.inFlight) or (isCanonical(a.selectedBatch) and a.selectedBatch <= a.proposedDraft + 1)
    )

  val invGovernorBoundsAndConservation: bool =
    gov.epoch >= 1 and
    gov.alphaBp >= 0 and gov.alphaBp <= BP_SCALE and
    latsValid(gov.lats) and
    gov.wavesGoverned == gov.bOneWaves + gov.batchedWaves

  val invRecurrentFusedAndDecoupled: bool =
    recGdn.hasRecurrent and
    recGdn.fusedCbCount == recGdn.replayHits + recGdn.replayMisses and
    recGdn.unfusedSaved == recGdn.fusedCbCount and
    recGdn.cacheVersion >= 1 and
    not(recGqa.hasRecurrent) and
    recGqa.forceChain and
    recGqa.snapCount == 0 and
    recGqa.fusedCbCount == 0 and
    recGqa.phantomRecOps == 0

  val invShapeMemoRevisionSafety: bool =
    shapeMemo.seenRev <= shapeMemo.liveRev and
    shapeMemo.entries >= 0 and shapeMemo.entries <= SHAPE_CAP and
    shapeMemo.staleReads == 0

  val invLineageCacheEquivalence: bool =
    lineage.genCount >= 1 and
    lineage.genVersion == lineage.genCount and
    lineage.cachedVersion <= lineage.genVersion and
    lineage.staleCacheReads == 0 and
    (not(lineage.cachePresent and lineage.cachedVersion == lineage.genVersion) or
      lineage.cachedValid == oracleLineageValid(lineage.genCount, lineage.cachedTarget))

  val invAll: bool =
    invCanonicalAndZeroPadding and
    invGovernorBoundsAndConservation and
    invRecurrentFusedAndDecoupled and
    invShapeMemoRevisionSafety and
    invLineageCacheEquivalence

  // =========================================================================
  // 7. Executable Adversarial Unit Tests (`quint test`)
  // =========================================================================

  run canonicalAndBreakEvenTest = {
    init
      .then(actorSelectWave(1, 11, 31, 64))
      .expect(actors.get(1).selectedBatch == 8 and invAll)
      .then(actorObserveWave(1, 7, 46000))
      .expect(invAll)
      .then(resetGovernorEpoch)
      .then(actorSelectWave(2, 15, 31, 64))
      .then(closeGovernor)
      .then(actorObserveWave(2, 0, 200000))
      .expect(gov.staleRejected == 1 and invAll)
  }

  run fusedRecurrentAndDecoupledGqaTest = {
    init
      .then(verifyRecurrentGdn(8, 3))
      .then(verifyRecurrentGdn(8, 3))
      .expect(recGdn.fusedCbCount == 2 and recGdn.replayHits == 1 and recGdn.unfusedSaved == 2)
      .then(verifyNonRecurrentGqa(16, 5))
      .expect(recGqa.pos == 5 and recGqa.snapCount == 0 and recGqa.fusedCbCount == 0 and invAll)
  }

  run shapeRevisionAndLineageCacheTest = {
    init
      .then(queryShapePlan(false))
      .then(queryShapePlan(true))
      .then(bumpShapeProfileRev)
      .then(queryShapePlan(true))
      .expect(shapeMemo.invalidates == 1 and shapeMemo.entries == 1)
      .then(verifyLineageDag(0))
      .then(verifyLineageDag(0))
      .expect(lineage.ascentRuns == 1 and lineage.cacheHits == 1)
      .then(appendLineageGen)
      .then(verifyLineageDag(0))
      .expect(lineage.ascentRuns == 2 and lineage.staleCacheReads == 0 and invAll)
  }
}
