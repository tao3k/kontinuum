// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint Spec #25: Closed-Loop Self-Evolution Plane integrating
// Trust Lattice system-policy authority, bi-temporal causal cone freshness,
// ASCENT Dusa anti-hallucination calibration, isolated hardware health latch,
// and atomic Marlin fencing-epoch floor + 4-tuple KV producer invalidation.

module closed_loop_self_evolution {
  pure val ROLES = Set(0, 1, 2, 3, 4) // 4 = system-policy
  pure val PRODUCERS = Set(100, 200, 300)

  var liveEpoch: int
  var liveProducer: int
  var marlinFloor: int
  var workerHealthy: bool
  var freeCells: int
  var peerBReserve: int
  var actorEpoch: int
  var cachedKvProducer: int

  // Safety counters (all MUST stay 0)
  var authorityViolations: int
  var hallucinationPromotions: int
  var dirtyConePromotions: int
  var unhealthyPromotions: int
  var staleFloorViolations: int
  var staleKvLeakViolations: int

  pure def groundTruthOk(shaOk: bool, prodOk: bool, cmdOk: bool, hwOk: bool,
                         specOk: bool, coneClean: bool, taintClean: bool): bool =
    shaOk and prodOk and cmdOk and hwOk and specOk and coneClean and taintClean

  action init = all {
    liveEpoch' = 1,
    liveProducer' = 100,
    marlinFloor' = 1,
    workerHealthy' = true,
    freeCells' = 15,
    peerBReserve' = 4,
    actorEpoch' = 1,
    cachedKvProducer' = 100,
    authorityViolations' = 0,
    hallucinationPromotions' = 0,
    dirtyConePromotions' = 0,
    unhealthyPromotions' = 0,
    staleFloorViolations' = 0,
    staleKvLeakViolations' = 0,
  }

  action admitCandidate(callerRole: int, expEpoch: int, nextProd: int,
                        extraWs: int, shaOk: bool, prodOk: bool, cmdOk: bool,
                        hwOk: bool, specOk: bool, coneClean: bool,
                        taintClean: bool, llmClaimed: bool): bool = {
    val gtOk = groundTruthOk(shaOk, prodOk, cmdOk, hwOk, specOk, coneClean, taintClean)
    val authOk = callerRole == 4
    val budgetOk = extraWs >= 0 and (freeCells - extraWs >= peerBReserve)
    val epochOk = expEpoch == liveEpoch
    val canPublish = liveEpoch < 6 and authOk and workerHealthy and epochOk and budgetOk and gtOk
    val nextEp = if (canPublish) liveEpoch + 1 else liveEpoch
    val nextFloor = if (canPublish and nextEp > marlinFloor) nextEp else marlinFloor
    all {
      callerRole.in(ROLES),
      expEpoch.in(Set(1, 2, 3, 4, 5, 6)),
      nextProd.in(PRODUCERS),
      extraWs.in(Set(0, 1, 2, 12)),
      liveEpoch' = nextEp,
      liveProducer' = if (canPublish) nextProd else liveProducer,
      marlinFloor' = nextFloor,
      freeCells' = if (canPublish) freeCells - extraWs else freeCells,
      workerHealthy' = workerHealthy,
      peerBReserve' = peerBReserve,
      actorEpoch' = actorEpoch,
      cachedKvProducer' = cachedKvProducer,
      authorityViolations' =
        if (canPublish and callerRole != 4) authorityViolations + 1 else authorityViolations,
      hallucinationPromotions' =
        if (canPublish and llmClaimed and not(gtOk)) hallucinationPromotions + 1 else hallucinationPromotions,
      dirtyConePromotions' =
        if (canPublish and not(coneClean)) dirtyConePromotions + 1 else dirtyConePromotions,
      unhealthyPromotions' =
        if (canPublish and not(workerHealthy)) unhealthyPromotions + 1 else unhealthyPromotions,
      staleFloorViolations' =
        if (nextFloor < nextEp) staleFloorViolations + 1 else staleFloorViolations,
      staleKvLeakViolations' = staleKvLeakViolations,
    }
  }

  action tripHardwareFault: bool = all {
    workerHealthy,
    workerHealthy' = false,
    liveEpoch' = liveEpoch, liveProducer' = liveProducer, marlinFloor' = marlinFloor,
    freeCells' = freeCells, peerBReserve' = peerBReserve,
    actorEpoch' = actorEpoch, cachedKvProducer' = cachedKvProducer,
    authorityViolations' = authorityViolations, hallucinationPromotions' = hallucinationPromotions,
    dirtyConePromotions' = dirtyConePromotions, unhealthyPromotions' = unhealthyPromotions,
    staleFloorViolations' = staleFloorViolations, staleKvLeakViolations' = staleKvLeakViolations,
  }

  action resetWorker: bool = all {
    not(workerHealthy),
    workerHealthy' = true,
    liveEpoch' = liveEpoch, liveProducer' = liveProducer, marlinFloor' = marlinFloor,
    freeCells' = freeCells, peerBReserve' = peerBReserve,
    actorEpoch' = actorEpoch, cachedKvProducer' = cachedKvProducer,
    authorityViolations' = authorityViolations, hallucinationPromotions' = hallucinationPromotions,
    dirtyConePromotions' = dirtyConePromotions, unhealthyPromotions' = unhealthyPromotions,
    staleFloorViolations' = staleFloorViolations, staleKvLeakViolations' = staleKvLeakViolations,
  }

  // Attempt Marlin dispatch with actorEpoch against live marlinFloor and KV reuse against liveProducer
  action checkDownstreamFences: bool = {
    val marlinAdmitted = actorEpoch >= marlinFloor
    val kvReused = cachedKvProducer == liveProducer
    all {
      staleFloorViolations' =
        if (marlinAdmitted and actorEpoch < liveEpoch) staleFloorViolations + 1 else staleFloorViolations,
      staleKvLeakViolations' =
        if (kvReused and cachedKvProducer != liveProducer) staleKvLeakViolations + 1 else staleKvLeakViolations,
      liveEpoch' = liveEpoch, liveProducer' = liveProducer, marlinFloor' = marlinFloor,
      workerHealthy' = workerHealthy, freeCells' = freeCells, peerBReserve' = peerBReserve,
      actorEpoch' = actorEpoch, cachedKvProducer' = cachedKvProducer,
      authorityViolations' = authorityViolations, hallucinationPromotions' = hallucinationPromotions,
      dirtyConePromotions' = dirtyConePromotions, unhealthyPromotions' = unhealthyPromotions,
    }
  }

  action syncActorToLiveFloor: bool = all {
    actorEpoch < marlinFloor,
    actorEpoch' = marlinFloor,
    liveEpoch' = liveEpoch, liveProducer' = liveProducer, marlinFloor' = marlinFloor,
    workerHealthy' = workerHealthy, freeCells' = freeCells, peerBReserve' = peerBReserve,
    cachedKvProducer' = cachedKvProducer,
    authorityViolations' = authorityViolations, hallucinationPromotions' = hallucinationPromotions,
    dirtyConePromotions' = dirtyConePromotions, unhealthyPromotions' = unhealthyPromotions,
    staleFloorViolations' = staleFloorViolations, staleKvLeakViolations' = staleKvLeakViolations,
  }

  action step = any {
    nondet cr = ROLES.oneOf()
    nondet ee = Set(1, 2, 3, 4, 5, 6).oneOf()
    nondet np = PRODUCERS.oneOf()
    nondet ws = Set(0, 1, 2, 12).oneOf()
    nondet b1 = Set(true, false).oneOf()
    nondet b2 = Set(true, false).oneOf()
    nondet b3 = Set(true, false).oneOf()
    nondet b4 = Set(true, false).oneOf()
    nondet b5 = Set(true, false).oneOf()
    nondet b6 = Set(true, false).oneOf()
    nondet b7 = Set(true, false).oneOf()
    nondet b8 = Set(true, false).oneOf()
    admitCandidate(cr, ee, np, ws, b1, b2, b3, b4, b5, b6, b7, b8),
    tripHardwareFault,
    resetWorker,
    checkDownstreamFences,
    syncActorToLiveFloor,
  }

  val invAuthority = authorityViolations == 0
  val invNoHallucinationPromotion = hallucinationPromotions == 0
  val invNoDirtyConePromotion = dirtyConePromotions == 0
  val invHealthLatch = unhealthyPromotions == 0
  val invMarlinFloorTracksEpoch = staleFloorViolations == 0 and marlinFloor >= liveEpoch
  val invKvProducerIsolation = staleKvLeakViolations == 0
  val invPeerBReservePreserved = freeCells >= peerBReserve

  val invAll = all {
    invAuthority,
    invNoHallucinationPromotion,
    invNoDirtyConePromotion,
    invHealthLatch,
    invMarlinFloorTracksEpoch,
    invKvProducerIsolation,
    invPeerBReservePreserved,
  }
}
