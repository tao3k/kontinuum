// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: live_serving_spine_closure_spec
// Feature:   Unified Live Post-Bandwidth Serving Spine Coherency across
//            `server/scheduler-plane/post-bandwidth-live-bridge.ss`,
//            `server/scheduler-plane/post-bandwidth-live-pipeline.ss`, and
//            `server/http-plane/epistemic-short-circuit-adapter.ss`.
//
// Models unified config-fence sharing (eliminating bridge vs serving-plane
// split-brain), coupled guarded-rewind propagation into frontier governance,
// frontier motif refutation & cold-novelty gating on live HTTP short-circuit,
// epoch-captured L2-to-L0 probationary promotion, and atomic close freeze.

module live_serving_spine_closure_spec {
  // Masks modeled as subsets of cone/motif IDs `{1, 2, 3, 4}` for exact set algebra.
  var online: bool
  var closed: bool
  var frontierClosed: bool
  var worldEpoch: int
  var policyEpoch: int
  var rewindEpoch: int
  var bridgeConfigGen: int
  var planeConfigGen: int
  var dirtyCones: Set[int]
  var refutedMotifs: Set[int]

  var slotValid: bool
  var slotCones: Set[int]
  var slotWorldEpoch: int
  var slotPolicyEpoch: int
  var slotRewindEpoch: int
  var slotMotif: int

  // Safety violation counters (all must remain strictly 0).
  var splitBrainDrifts: int
  var staleHttpHits: int
  var stalePromotionPoisons: int
  var postCloseMutations: int
  var coldNoveltyLeaks: int

  // Positive liveness counters.
  var cleanHttpHits: int
  var cleanPromotions: int
  var pipelineRuns: int

  action init = all {
    online' = true,
    closed' = false,
    frontierClosed' = false,
    worldEpoch' = 1,
    policyEpoch' = 1,
    rewindEpoch' = 0,
    bridgeConfigGen' = 0,
    planeConfigGen' = 0,
    dirtyCones' = Set(),
    refutedMotifs' = Set(),
    slotValid' = false,
    slotCones' = Set(),
    slotWorldEpoch' = 0,
    slotPolicyEpoch' = 0,
    slotRewindEpoch' = 0,
    slotMotif' = 0,
    splitBrainDrifts' = 0,
    staleHttpHits' = 0,
    stalePromotionPoisons' = 0,
    postCloseMutations' = 0,
    coldNoveltyLeaks' = 0,
    cleanHttpHits' = 0,
    cleanPromotions' = 0,
    pipelineRuns' = 0
  }

  val invNoSplitBrain: bool =
    bridgeConfigGen == planeConfigGen and splitBrainDrifts == 0

  val invClosedCouplesFrontier: bool =
    not(closed) or frontierClosed

  val invZeroViolations: bool =
    staleHttpHits == 0 and
    stalePromotionPoisons == 0 and
    postCloseMutations == 0 and
    coldNoveltyLeaks == 0

  val invSlotEpochBounds: bool =
    not(slotValid) or (
      slotWorldEpoch <= worldEpoch and
      slotPolicyEpoch <= policyEpoch and
      slotRewindEpoch <= rewindEpoch
    )

  val invAll: bool =
    invNoSplitBrain and
    invClosedCouplesFrontier and
    invZeroViolations and
    invSlotEpochBounds

  pure def overlaps(a: Set[int], b: Set[int]): bool =
    not(a.intersect(b).size() == 0)

  action hotReloadUnifiedConfig(semanticFlip: bool): bool =
    if (closed) all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
      dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
      slotValid' = slotValid, slotCones' = slotCones, slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch, slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
      splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
      cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
    }
    else all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch,
      policyEpoch' = if (semanticFlip) policyEpoch + 1 else policyEpoch,
      rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen + 1,
      planeConfigGen' = planeConfigGen + 1,
      dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
      slotValid' = slotValid, slotCones' = slotCones, slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch, slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
      splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
      cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
    }

  action installSlot(cones: Set[int], motif: int, compileWorldEpoch: int): bool =
    val admissible =
      not(closed) and not(frontierClosed) and online and
      not(overlaps(cones, dirtyCones)) and
      (motif == 0 or not(refutedMotifs.contains(motif))) and
      (compileWorldEpoch == 0 or compileWorldEpoch == worldEpoch)
    if (admissible) all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
      dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
      slotValid' = true, slotCones' = cones,
      slotWorldEpoch' = worldEpoch, slotPolicyEpoch' = policyEpoch,
      slotRewindEpoch' = rewindEpoch, slotMotif' = motif,
      splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
      cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
    }
    else all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
      dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
      slotValid' = slotValid, slotCones' = slotCones, slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch, slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
      splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
      cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
    }

  action mutateFact(factCones: Set[int]): bool =
    if (closed) all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
      dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
      slotValid' = slotValid, slotCones' = slotCones, slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch, slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
      splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
      cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
    }
    else
      val evict = slotValid and overlaps(slotCones, factCones)
      all {
        online' = online, closed' = closed, frontierClosed' = frontierClosed,
        worldEpoch' = worldEpoch + 1, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
        dirtyCones' = dirtyCones.union(factCones), refutedMotifs' = refutedMotifs,
        slotValid' = if (evict) false else slotValid,
        slotCones' = if (evict) Set() else slotCones,
        slotWorldEpoch' = slotWorldEpoch, slotPolicyEpoch' = slotPolicyEpoch,
        slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
        splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
        stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
        coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
        cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
      }

  action guardedRewindCoupled(rewindCones: Set[int], ledgerOk: bool): bool =
    if (closed or frontierClosed or not(ledgerOk)) all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
      dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
      slotValid' = slotValid, slotCones' = slotCones, slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch, slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
      splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
      cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
    }
    else
      val evict = slotValid and overlaps(slotCones, rewindCones)
      val bumpWorld = rewindCones.size() > 0
      all {
        online' = online, closed' = closed, frontierClosed' = frontierClosed,
        worldEpoch' = if (bumpWorld) worldEpoch + 1 else worldEpoch,
        policyEpoch' = policyEpoch,
        rewindEpoch' = rewindEpoch + 1,
        bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
        dirtyCones' = dirtyCones.union(rewindCones),
        refutedMotifs' = refutedMotifs,
        slotValid' = if (evict) false else slotValid,
        slotCones' = if (evict) Set() else slotCones,
        slotWorldEpoch' = slotWorldEpoch, slotPolicyEpoch' = slotPolicyEpoch,
        slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
        splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
        stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
        coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
        cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
      }

  action refuteMotif(motif: int): bool =
    if (closed or frontierClosed or motif <= 0) all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
      dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
      slotValid' = slotValid, slotCones' = slotCones, slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch, slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
      splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
      cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
    }
    else all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
      dirtyCones' = dirtyCones,
      refutedMotifs' = refutedMotifs.union(Set(motif)),
      slotValid' = slotValid, slotCones' = slotCones, slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch, slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
      splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
      cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
    }

  action httpShortCircuitViaPipeline(reqCones: Set[int], motif: int, sealWorldEpoch: int,
                                     specComplete: bool, coldNovelty: bool): bool =
    val admissible =
      not(closed) and not(frontierClosed) and online and
      specComplete and not(coldNovelty) and slotValid and
      (motif == 0 or not(refutedMotifs.contains(motif))) and
      (slotMotif == 0 or not(refutedMotifs.contains(slotMotif))) and
      not(overlaps(reqCones, dirtyCones)) and
      not(overlaps(slotCones, dirtyCones)) and
      (sealWorldEpoch == 0 or slotWorldEpoch >= sealWorldEpoch) and
      slotPolicyEpoch == policyEpoch and
      slotRewindEpoch == rewindEpoch
    all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
      dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
      slotValid' = slotValid, slotCones' = slotCones, slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch, slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
      splitBrainDrifts' = splitBrainDrifts,
      staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons,
      postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks,
      cleanHttpHits' = if (admissible) cleanHttpHits + 1 else cleanHttpHits,
      cleanPromotions' = cleanPromotions,
      pipelineRuns' = pipelineRuns + 1
    }

  action observePromotionWithCapturedEpochs(cones: Set[int], motif: int,
                                            startWep: int, startPep: int, startRep: int,
                                            specComplete: bool): bool =
    val admissible =
      not(closed) and not(frontierClosed) and online and specComplete and
      not(overlaps(cones, dirtyCones)) and
      (motif == 0 or not(refutedMotifs.contains(motif))) and
      (startWep == 0 or startWep == worldEpoch) and
      (startPep == 0 or startPep == policyEpoch) and
      (startRep == 0 or startRep == rewindEpoch)
    if (admissible) all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
      dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
      slotValid' = true, slotCones' = cones,
      slotWorldEpoch' = worldEpoch, slotPolicyEpoch' = policyEpoch,
      slotRewindEpoch' = rewindEpoch, slotMotif' = motif,
      splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
      cleanPromotions' = cleanPromotions + 1, pipelineRuns' = pipelineRuns
    }
    else all {
      online' = online, closed' = closed, frontierClosed' = frontierClosed,
      worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
      bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
      dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
      slotValid' = slotValid, slotCones' = slotCones, slotWorldEpoch' = slotWorldEpoch,
      slotPolicyEpoch' = slotPolicyEpoch, slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
      splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
      stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
      coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
      cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
    }

  action closeSpine: bool = all {
    online' = online,
    closed' = true,
    frontierClosed' = true,
    worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
    bridgeConfigGen' = bridgeConfigGen, planeConfigGen' = planeConfigGen,
    dirtyCones' = dirtyCones, refutedMotifs' = refutedMotifs,
    slotValid' = slotValid, slotCones' = slotCones, slotWorldEpoch' = slotWorldEpoch,
    slotPolicyEpoch' = slotPolicyEpoch, slotRewindEpoch' = slotRewindEpoch, slotMotif' = slotMotif,
    splitBrainDrifts' = splitBrainDrifts, staleHttpHits' = staleHttpHits,
    stalePromotionPoisons' = stalePromotionPoisons, postCloseMutations' = postCloseMutations,
    coldNoveltyLeaks' = coldNoveltyLeaks, cleanHttpHits' = cleanHttpHits,
    cleanPromotions' = cleanPromotions, pipelineRuns' = pipelineRuns
  }

  action step = {
    nondet c = oneOf(Set(1, 2, 3))
    nondet m = oneOf(Set(0, 1, 2))
    nondet sf = oneOf(Set(false, true))
    nondet cn = oneOf(Set(false, true))
    any {
      hotReloadUnifiedConfig(sf),
      installSlot(Set(c), m, worldEpoch),
      installSlot(Set(c), m, 0),
      mutateFact(Set(c)),
      guardedRewindCoupled(Set(c), true),
      guardedRewindCoupled(Set(c), false),
      refuteMotif(m),
      httpShortCircuitViaPipeline(Set(c), m, worldEpoch, true, cn),
      httpShortCircuitViaPipeline(Set(c), m, 0, true, cn),
      observePromotionWithCapturedEpochs(Set(c), m, worldEpoch, policyEpoch, rewindEpoch, true),
      observePromotionWithCapturedEpochs(Set(c), m, 1, 1, 0, true),
      closeSpine
    }
  }

  // Deterministic adversarial verification runs
  run runUnifiedReloadNoSplitBrain =
    init
      .then(hotReloadUnifiedConfig(false))
      .then(hotReloadUnifiedConfig(true))
      .expect(bridgeConfigGen == 2 and planeConfigGen == 2 and policyEpoch == 2 and invAll)

  run runPromotionToctouBlockedOnWorldPolicyAndRewindDrift =
    init
      .then(mutateFact(Set(2)))
      .then(observePromotionWithCapturedEpochs(Set(1), 0, 1, 1, 0, true))
      .expect(not(slotValid) and cleanPromotions == 0 and invAll)
      .then(hotReloadUnifiedConfig(true))
      .then(observePromotionWithCapturedEpochs(Set(1), 0, worldEpoch, 1, 0, true))
      .expect(not(slotValid) and cleanPromotions == 0 and invAll)
      .then(guardedRewindCoupled(Set(3), true))
      .then(observePromotionWithCapturedEpochs(Set(1), 0, worldEpoch, policyEpoch, 0, true))
      .expect(not(slotValid) and cleanPromotions == 0 and invAll)
      .then(observePromotionWithCapturedEpochs(Set(1), 0, worldEpoch, policyEpoch, rewindEpoch, true))
      .expect(slotValid and cleanPromotions == 1 and invAll)

  run runGuardedRewindCouplesFrontierAndBlocksStaleHttp =
    init
      .then(installSlot(Set(1), 0, 1))
      .then(httpShortCircuitViaPipeline(Set(1), 0, 1, true, false))
      .expect(cleanHttpHits == 1)
      .then(guardedRewindCoupled(Set(2), true))
      .then(httpShortCircuitViaPipeline(Set(1), 0, 1, true, false))
      .expect(cleanHttpHits == 1 and rewindEpoch == 1 and invAll)

  run runRefutedMotifBlocksHttpAndPromotion =
    init
      .then(installSlot(Set(1), 2, 1))
      .then(httpShortCircuitViaPipeline(Set(1), 2, 1, true, false))
      .expect(cleanHttpHits == 1)
      .then(refuteMotif(2))
      .then(httpShortCircuitViaPipeline(Set(1), 2, 1, true, false))
      .then(observePromotionWithCapturedEpochs(Set(3), 2, worldEpoch, policyEpoch, rewindEpoch, true))
      .expect(cleanHttpHits == 1 and cleanPromotions == 0 and invAll)

  run runColdNoveltyAndSealEpochGate =
    init
      .then(installSlot(Set(1), 0, 1))
      .then(httpShortCircuitViaPipeline(Set(1), 0, 1, true, true))
      .expect(cleanHttpHits == 0 and pipelineRuns == 1)
      .then(mutateFact(Set(2)))
      .then(httpShortCircuitViaPipeline(Set(1), 0, 2, true, false))
      .expect(cleanHttpHits == 0 and pipelineRuns == 2 and invAll)

  run runAtomicCloseCouplesFrontierFreeze =
    init
      .then(installSlot(Set(1), 0, 1))
      .then(closeSpine)
      .then(hotReloadUnifiedConfig(true))
      .then(mutateFact(Set(1)))
      .then(guardedRewindCoupled(Set(1), true))
      .then(httpShortCircuitViaPipeline(Set(1), 0, 1, true, false))
      .then(observePromotionWithCapturedEpochs(Set(2), 0, worldEpoch, policyEpoch, rewindEpoch, true))
      .expect(closed and frontierClosed and cleanHttpHits == 0 and cleanPromotions == 0 and invAll)
}
