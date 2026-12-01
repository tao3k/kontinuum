// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial negative-control mutants for Quint Spec #25.

module closed_loop_self_evolution_adversarial {
  import closed_loop_self_evolution.* from "./closed_loop_self_evolution"

  action mutantUnprivilegedPromote: bool = all {
    liveEpoch' = liveEpoch + 1,
    authorityViolations' = authorityViolations + 1,
    liveProducer' = liveProducer, marlinFloor' = marlinFloor + 1,
    workerHealthy' = workerHealthy, freeCells' = freeCells, peerBReserve' = peerBReserve,
    actorEpoch' = actorEpoch, cachedKvProducer' = cachedKvProducer,
    hallucinationPromotions' = hallucinationPromotions, dirtyConePromotions' = dirtyConePromotions,
    unhealthyPromotions' = unhealthyPromotions, staleFloorViolations' = staleFloorViolations,
    staleKvLeakViolations' = staleKvLeakViolations,
  }

  action mutantPromoteHallucination: bool = all {
    liveEpoch' = liveEpoch + 1,
    hallucinationPromotions' = hallucinationPromotions + 1,
    liveProducer' = liveProducer, marlinFloor' = marlinFloor + 1,
    workerHealthy' = workerHealthy, freeCells' = freeCells, peerBReserve' = peerBReserve,
    actorEpoch' = actorEpoch, cachedKvProducer' = cachedKvProducer,
    authorityViolations' = authorityViolations, dirtyConePromotions' = dirtyConePromotions,
    unhealthyPromotions' = unhealthyPromotions, staleFloorViolations' = staleFloorViolations,
    staleKvLeakViolations' = staleKvLeakViolations,
  }

  action mutantPromoteDirtyCone: bool = all {
    liveEpoch' = liveEpoch + 1,
    dirtyConePromotions' = dirtyConePromotions + 1,
    liveProducer' = liveProducer, marlinFloor' = marlinFloor + 1,
    workerHealthy' = workerHealthy, freeCells' = freeCells, peerBReserve' = peerBReserve,
    actorEpoch' = actorEpoch, cachedKvProducer' = cachedKvProducer,
    authorityViolations' = authorityViolations, hallucinationPromotions' = hallucinationPromotions,
    unhealthyPromotions' = unhealthyPromotions, staleFloorViolations' = staleFloorViolations,
    staleKvLeakViolations' = staleKvLeakViolations,
  }

  action mutantPromoteWhileUnhealthy: bool = all {
    not(workerHealthy),
    liveEpoch' = liveEpoch + 1,
    unhealthyPromotions' = unhealthyPromotions + 1,
    liveProducer' = liveProducer, marlinFloor' = marlinFloor + 1,
    workerHealthy' = workerHealthy, freeCells' = freeCells, peerBReserve' = peerBReserve,
    actorEpoch' = actorEpoch, cachedKvProducer' = cachedKvProducer,
    authorityViolations' = authorityViolations, hallucinationPromotions' = hallucinationPromotions,
    dirtyConePromotions' = dirtyConePromotions, staleFloorViolations' = staleFloorViolations,
    staleKvLeakViolations' = staleKvLeakViolations,
  }

  action mutantForgetMarlinFloorBump: bool = all {
    liveEpoch' = liveEpoch + 1,
    marlinFloor' = marlinFloor,
    liveProducer' = liveProducer, workerHealthy' = workerHealthy,
    freeCells' = freeCells, peerBReserve' = peerBReserve,
    actorEpoch' = actorEpoch, cachedKvProducer' = cachedKvProducer,
    authorityViolations' = authorityViolations, hallucinationPromotions' = hallucinationPromotions,
    dirtyConePromotions' = dirtyConePromotions, unhealthyPromotions' = unhealthyPromotions,
    staleFloorViolations' = staleFloorViolations, staleKvLeakViolations' = staleKvLeakViolations,
  }

  run authorityCaughtTest =
    init.then(mutantUnprivilegedPromote).expect(not(invAuthority))

  run hallucinationCaughtTest =
    init.then(mutantPromoteHallucination).expect(not(invNoHallucinationPromotion))

  run dirtyConeCaughtTest =
    init.then(mutantPromoteDirtyCone).expect(not(invNoDirtyConePromotion))

  run healthLatchCaughtTest =
    init.then(tripHardwareFault).then(mutantPromoteWhileUnhealthy).expect(not(invHealthLatch))

  run forgottenMarlinFloorCaughtTest =
    init.then(mutantForgetMarlinFloorBump).expect(not(invMarlinFloorTracksEpoch))
}
