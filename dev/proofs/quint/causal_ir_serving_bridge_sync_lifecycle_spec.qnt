// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum::Proofs::Quint::CausalIrServingBridgeSyncLifecycle
// Feature:   Bounded state-machine verification for the modular Bi-Temporal
//            Causal IR Live Serving Bridge (`server/http-plane/causal-ir-serving-*`):
//            native `:std/sync/mutex-guard` unwind safety, exact-once three-state
//            CAS lifecycle & Metal prefix-cache slot release, bounded FIFO runtime
//            registry eviction, monotonic world reset generation, and fail-closed
//            payload bounds & bi-temporal interval firewall.

module causal_ir_serving_bridge_sync_lifecycle_spec {

  pure val MAX_CAP: int = 3
  pure val MAX_FACTS: int = 256
  pure val MAX_ACTIONS: int = 128

  // Lifecycle codes: 0 = Active, 1 = Closing, 2 = Closed
  pure val STATE_ACTIVE: int = 0
  pure val STATE_CLOSING: int = 1
  pure val STATE_CLOSED: int = 2

  var lifecycle: int
  var activeCount: int
  var evictions: int
  var slotAllocated: bool
  var slotAllocEpoch: int
  var slotReleases: int
  var generation: int
  var requestsServed: int
  var payloadRejects: int
  var mutexPoisoned: bool

  pure def payloadValid(factCount: int, actionCount: int,
                        vtStart: int, vtEnd: int, egressNonNeg: bool): bool =
    and {
      factCount >= 0,
      factCount <= MAX_FACTS,
      actionCount >= 0,
      actionCount <= MAX_ACTIONS,
      vtStart <= vtEnd,
      egressNonNeg,
    }

  action init = all {
    lifecycle' = STATE_ACTIVE,
    activeCount' = 0,
    evictions' = 0,
    slotAllocated' = false,
    slotAllocEpoch' = 0,
    slotReleases' = 0,
    generation' = 1,
    requestsServed' = 0,
    payloadRejects' = 0,
    mutexPoisoned' = false,
  }

  action registerRuntime = all {
    lifecycle == STATE_ACTIVE,
    if (activeCount < MAX_CAP) all {
      activeCount' = activeCount + 1,
      evictions' = evictions,
    } else all {
      activeCount' = activeCount,
      evictions' = evictions + 1,
    },
    slotAllocated' = true,
    slotAllocEpoch' = if (slotAllocated) slotAllocEpoch else slotAllocEpoch + 1,
    lifecycle' = lifecycle,
    slotReleases' = slotReleases,
    generation' = generation,
    requestsServed' = requestsServed,
    payloadRejects' = payloadRejects,
    mutexPoisoned' = mutexPoisoned,
  }

  action resetWorld = all {
    lifecycle != STATE_CLOSING,
    lifecycle' = STATE_ACTIVE,
    generation' = generation + 1,
    activeCount' = activeCount,
    evictions' = evictions,
    slotAllocated' = slotAllocated,
    slotAllocEpoch' = slotAllocEpoch,
    slotReleases' = slotReleases,
    requestsServed' = requestsServed,
    payloadRejects' = payloadRejects,
    mutexPoisoned' = mutexPoisoned,
  }

  action serveValidRequest(factCount: int, actionCount: int, vtStart: int, vtEnd: int): bool = all {
    lifecycle == STATE_ACTIVE,
    payloadValid(factCount, actionCount, vtStart, vtEnd, true),
    requestsServed' = requestsServed + 1,
    payloadRejects' = payloadRejects,
    lifecycle' = lifecycle,
    activeCount' = activeCount,
    evictions' = evictions,
    slotAllocated' = slotAllocated,
    slotAllocEpoch' = slotAllocEpoch,
    slotReleases' = slotReleases,
    generation' = generation,
    mutexPoisoned' = mutexPoisoned,
  }

  action rejectInvalidRequest(factCount: int, actionCount: int,
                              vtStart: int, vtEnd: int, egressNonNeg: bool): bool = all {
    or {
      lifecycle != STATE_ACTIVE,
      not(payloadValid(factCount, actionCount, vtStart, vtEnd, egressNonNeg)),
    },
    payloadRejects' = payloadRejects + 1,
    requestsServed' = requestsServed,
    lifecycle' = lifecycle,
    activeCount' = activeCount,
    evictions' = evictions,
    slotAllocated' = slotAllocated,
    slotAllocEpoch' = slotAllocEpoch,
    slotReleases' = slotReleases,
    generation' = generation,
    mutexPoisoned' = mutexPoisoned,
  }

  action beginShutdown = all {
    lifecycle == STATE_ACTIVE,
    lifecycle' = STATE_CLOSING,
    activeCount' = activeCount,
    evictions' = evictions,
    slotAllocated' = slotAllocated,
    slotAllocEpoch' = slotAllocEpoch,
    slotReleases' = slotReleases,
    generation' = generation,
    requestsServed' = requestsServed,
    payloadRejects' = payloadRejects,
    mutexPoisoned' = mutexPoisoned,
  }

  action finishShutdown = all {
    lifecycle == STATE_CLOSING,
    lifecycle' = STATE_CLOSED,
    activeCount' = 0,
    slotAllocated' = false,
    slotReleases' = if (slotAllocated) slotReleases + 1 else slotReleases,
    evictions' = evictions,
    slotAllocEpoch' = slotAllocEpoch,
    generation' = generation,
    requestsServed' = requestsServed,
    payloadRejects' = payloadRejects,
    mutexPoisoned' = mutexPoisoned,
  }

  action duplicateShutdownNoop = all {
    lifecycle != STATE_ACTIVE,
    lifecycle' = lifecycle,
    activeCount' = activeCount,
    evictions' = evictions,
    slotAllocated' = slotAllocated,
    slotAllocEpoch' = slotAllocEpoch,
    slotReleases' = slotReleases,
    generation' = generation,
    requestsServed' = requestsServed,
    payloadRejects' = payloadRejects,
    mutexPoisoned' = mutexPoisoned,
  }

  action guardedMutexFault = all {
    mutexPoisoned' = false,
    lifecycle' = lifecycle,
    activeCount' = activeCount,
    evictions' = evictions,
    slotAllocated' = slotAllocated,
    slotAllocEpoch' = slotAllocEpoch,
    slotReleases' = slotReleases,
    generation' = generation,
    requestsServed' = requestsServed,
    payloadRejects' = payloadRejects,
  }

  action step = any {
    registerRuntime,
    resetWorld,
    serveValidRequest(4, 6, 950, 1050),
    rejectInvalidRequest(300, 2, 0, 100, true),
    rejectInvalidRequest(2, 2, 500, 100, true),
    rejectInvalidRequest(2, 2, 0, 100, false),
    beginShutdown,
    finishShutdown,
    duplicateShutdownNoop,
    guardedMutexFault,
  }

  val invLifecycleDomain: bool =
    lifecycle == STATE_ACTIVE or lifecycle == STATE_CLOSING or lifecycle == STATE_CLOSED

  val invRegistryBounded: bool =
    activeCount >= 0 and activeCount <= MAX_CAP

  val invNeverPoisoned: bool =
    not(mutexPoisoned)

  val invGenerationPositive: bool =
    generation >= 1

  val invExactOnceSlotRelease: bool =
    and {
      slotReleases >= 0,
      slotReleases <= slotAllocEpoch,
      (slotAllocated implies (slotReleases < slotAllocEpoch)),
      ((lifecycle == STATE_CLOSED) implies not(slotAllocated)),
    }

  val invAll: bool = and {
    invLifecycleDomain,
    invRegistryBounded,
    invNeverPoisoned,
    invGenerationPositive,
    invExactOnceSlotRelease,
  }

  run boundedRegistryEvictionTest =
    init
      .then(registerRuntime)
      .then(registerRuntime)
      .then(registerRuntime)
      .then(registerRuntime)
      .then(registerRuntime)
      .expect(activeCount == MAX_CAP and evictions == 2 and invAll)

  run exactOnceShutdownAndDuplicateNoopTest =
    init
      .then(registerRuntime)
      .then(beginShutdown)
      .then(duplicateShutdownNoop)
      .then(finishShutdown)
      .then(duplicateShutdownNoop)
      .expect(lifecycle == STATE_CLOSED and not(slotAllocated) and slotReleases == 1 and invAll)

  run postShutdownRequestRejectedAndResetRevivesTest =
    init
      .then(registerRuntime)
      .then(beginShutdown)
      .then(finishShutdown)
      .then(rejectInvalidRequest(2, 2, 0, 100, true))
      .then(resetWorld)
      .then(serveValidRequest(2, 2, 0, 100))
      .expect(lifecycle == STATE_ACTIVE and generation == 2 and payloadRejects == 1 and requestsServed == 1 and invAll)

  run oversizedAndInvertedPayloadFirewallTest =
    init
      .then(rejectInvalidRequest(300, 2, 0, 100, true))
      .then(rejectInvalidRequest(2, 200, 0, 100, true))
      .then(rejectInvalidRequest(2, 2, 200, 100, true))
      .then(rejectInvalidRequest(2, 2, 0, 100, false))
      .expect(requestsServed == 0 and payloadRejects == 4 and generation == 1 and invAll)

  run guardedFaultPreservesUnpoisonedMutexTest =
    init
      .then(registerRuntime)
      .then(guardedMutexFault)
      .then(serveValidRequest(4, 4, 10, 20))
      .expect(not(mutexPoisoned) and requestsServed == 1 and invAll)

  run multiCycleShutdownReallocExactOnceTest =
    init
      .then(registerRuntime)
      .then(beginShutdown)
      .then(finishShutdown)
      .then(resetWorld)
      .then(registerRuntime)
      .then(beginShutdown)
      .then(finishShutdown)
      .expect(slotAllocEpoch == 2 and slotReleases == 2 and generation == 2 and invAll)
}
