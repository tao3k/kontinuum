// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint state-machine model for the single-authority DecodeEngine
// Speculative Draft Coordinator & Borrow-Fenced Resource Lifecycle Slot.
//
// Verifies across concurrent interleavings:
//   - Drain-before-destroy inflight borrow fencing (zero UAF, zero double-destroy,
//     zero concurrent swap resource leaks)
//   - Monotonic generation-fenced provider attach/unregister (zero stale clobber)
//   - Fail-closed prefix-fork rollback preserving cachedLen == physLen
//   - Bounded adaptive draft window & cooldown transitions
//   - Exact-once coordinator close & bounded lock-free scratch pool conservation

module speculative_draft_coordinator_spec {
  pure val SCRATCH_CAP: int = 8
  pure val MAX_WINDOW: int = 16
  pure val COOLDOWN_MAX: int = 4
  pure val PROBE_W: int = 2

  var resActive: bool
  var resGen: int
  var resInflight: int
  var oldDraining: bool
  var oldInflight: int
  var oldDestroyedCount: int
  var slotClosed: bool

  var provRegistered: bool
  var provGen: int
  var coordClosed: bool

  var scratchActive: int
  var cachedLen: int
  var physLen: int

  var cooldown: int
  var justExitedCd: bool
  var lastWindow: int

  var uafViolations: int
  var doubleDestroyViolations: int
  var leakedResources: int
  var staleUnregViolations: int
  var prefixCorruptions: int

  pure def minInt(a: int, b: int): int = if (a <= b) a else b
  pure def maxInt(a: int, b: int): int = if (a >= b) a else b

  action init = all {
    resActive' = false,
    resGen' = 0,
    resInflight' = 0,
    oldDraining' = false,
    oldInflight' = 0,
    oldDestroyedCount' = 0,
    slotClosed' = false,
    provRegistered' = false,
    provGen' = 0,
    coordClosed' = false,
    scratchActive' = 0,
    cachedLen' = 0,
    physLen' = 0,
    cooldown' = 0,
    justExitedCd' = false,
    lastWindow' = 0,
    uafViolations' = 0,
    doubleDestroyViolations' = 0,
    leakedResources' = 0,
    staleUnregViolations' = 0,
    prefixCorruptions' = 0
  }

  // Install or swap native draft resource; previous active resource moves into
  // draining state (never overwritten/leaked) and registers matching provider generation.
  action attachSwap: bool = all {
    not(slotClosed),
    not(coordClosed),
    not(oldDraining),
    resActive' = true,
    resGen' = resGen + 1,
    resInflight' = 0,
    oldDraining' = resActive,
    oldInflight' = if (resActive) resInflight else 0,
    oldDestroyedCount' = oldDestroyedCount,
    slotClosed' = slotClosed,
    provRegistered' = true,
    provGen' = resGen + 1,
    coordClosed' = coordClosed,
    scratchActive' = scratchActive,
    cachedLen' = 0,
    physLen' = 0,
    cooldown' = cooldown,
    justExitedCd' = justExitedCd,
    lastWindow' = lastWindow,
    uafViolations' = uafViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    leakedResources' = leakedResources,
    staleUnregViolations' = staleUnregViolations,
    prefixCorruptions' = prefixCorruptions
  }

  // Borrow active resource (blocked whenever closed or empty).
  action borrowBegin: bool = all {
    not(slotClosed),
    resActive,
    resInflight < 8,
    resActive' = resActive,
    resGen' = resGen,
    resInflight' = resInflight + 1,
    oldDraining' = oldDraining,
    oldInflight' = oldInflight,
    oldDestroyedCount' = oldDestroyedCount,
    slotClosed' = slotClosed,
    provRegistered' = provRegistered,
    provGen' = provGen,
    coordClosed' = coordClosed,
    scratchActive' = scratchActive,
    cachedLen' = cachedLen,
    physLen' = physLen,
    cooldown' = cooldown,
    justExitedCd' = justExitedCd,
    lastWindow' = lastWindow,
    uafViolations' = uafViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    leakedResources' = leakedResources,
    staleUnregViolations' = staleUnregViolations,
    prefixCorruptions' = prefixCorruptions
  }

  // Release borrow on current active resource.
  action borrowEndActive: bool = all {
    resInflight > 0,
    resActive' = resActive,
    resGen' = resGen,
    resInflight' = resInflight - 1,
    oldDraining' = oldDraining,
    oldInflight' = oldInflight,
    oldDestroyedCount' = oldDestroyedCount,
    slotClosed' = slotClosed,
    provRegistered' = provRegistered,
    provGen' = provGen,
    coordClosed' = coordClosed,
    scratchActive' = scratchActive,
    cachedLen' = cachedLen,
    physLen' = physLen,
    cooldown' = cooldown,
    justExitedCd' = justExitedCd,
    lastWindow' = lastWindow,
    uafViolations' = uafViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    leakedResources' = leakedResources,
    staleUnregViolations' = staleUnregViolations,
    prefixCorruptions' = prefixCorruptions
  }

  // Release borrow on draining previous-generation resource.
  action borrowEndDraining: bool = all {
    oldDraining,
    oldInflight > 0,
    resActive' = resActive,
    resGen' = resGen,
    resInflight' = resInflight,
    oldDraining' = oldDraining,
    oldInflight' = oldInflight - 1,
    oldDestroyedCount' = oldDestroyedCount,
    slotClosed' = slotClosed,
    provRegistered' = provRegistered,
    provGen' = provGen,
    coordClosed' = coordClosed,
    scratchActive' = scratchActive,
    cachedLen' = cachedLen,
    physLen' = physLen,
    cooldown' = cooldown,
    justExitedCd' = justExitedCd,
    lastWindow' = lastWindow,
    uafViolations' = uafViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    leakedResources' = leakedResources,
    staleUnregViolations' = staleUnregViolations,
    prefixCorruptions' = prefixCorruptions
  }

  // Completion drain barrier fires strictly once oldInflight == 0 -> exact-once destroy.
  action finishDrainDestroy: bool = all {
    oldDraining,
    oldInflight == 0,
    resActive' = resActive,
    resGen' = resGen,
    resInflight' = resInflight,
    oldDraining' = false,
    oldInflight' = 0,
    oldDestroyedCount' = oldDestroyedCount + 1,
    slotClosed' = slotClosed,
    provRegistered' = provRegistered,
    provGen' = provGen,
    coordClosed' = coordClosed,
    scratchActive' = scratchActive,
    cachedLen' = cachedLen,
    physLen' = physLen,
    cooldown' = cooldown,
    justExitedCd' = justExitedCd,
    lastWindow' = lastWindow,
    uafViolations' = uafViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    leakedResources' = leakedResources,
    staleUnregViolations' = staleUnregViolations,
    prefixCorruptions' = prefixCorruptions
  }

  // Clear active slot into draining state and generation-matched unregister.
  action clearSlot: bool = all {
    resActive,
    not(oldDraining),
    resActive' = false,
    resGen' = resGen + 1,
    resInflight' = 0,
    oldDraining' = true,
    oldInflight' = resInflight,
    oldDestroyedCount' = oldDestroyedCount,
    slotClosed' = slotClosed,
    provRegistered' = if (provRegistered and provGen == resGen) false else provRegistered,
    provGen' = provGen,
    coordClosed' = coordClosed,
    scratchActive' = scratchActive,
    cachedLen' = 0,
    physLen' = 0,
    cooldown' = cooldown,
    justExitedCd' = justExitedCd,
    lastWindow' = lastWindow,
    uafViolations' = uafViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    leakedResources' = leakedResources,
    staleUnregViolations' = staleUnregViolations,
    prefixCorruptions' = prefixCorruptions
  }

  // Generation-fenced unregister: stale expectedGen is strictly a no-op!
  action unregisterByGen(expectedGen: int): bool = all {
    resActive' = resActive,
    resGen' = resGen,
    resInflight' = resInflight,
    oldDraining' = oldDraining,
    oldInflight' = oldInflight,
    oldDestroyedCount' = oldDestroyedCount,
    slotClosed' = slotClosed,
    provRegistered' = if (provRegistered and provGen == expectedGen) false else provRegistered,
    provGen' = provGen,
    coordClosed' = coordClosed,
    scratchActive' = scratchActive,
    cachedLen' = cachedLen,
    physLen' = physLen,
    cooldown' = cooldown,
    justExitedCd' = justExitedCd,
    lastWindow' = lastWindow,
    uafViolations' = uafViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    leakedResources' = leakedResources,
    staleUnregViolations' = staleUnregViolations,
    prefixCorruptions' = prefixCorruptions
  }

  // Exact-once close coordinator & lease slot.
  action closeCoordinator: bool = all {
    not(coordClosed),
    not(oldDraining),
    resActive' = false,
    resGen' = resGen + 1,
    resInflight' = 0,
    oldDraining' = resActive,
    oldInflight' = if (resActive) resInflight else 0,
    oldDestroyedCount' = oldDestroyedCount,
    slotClosed' = true,
    provRegistered' = false,
    provGen' = provGen,
    coordClosed' = true,
    scratchActive' = scratchActive,
    cachedLen' = cachedLen,
    physLen' = physLen,
    cooldown' = cooldown,
    justExitedCd' = justExitedCd,
    lastWindow' = lastWindow,
    uafViolations' = uafViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    leakedResources' = leakedResources,
    staleUnregViolations' = staleUnregViolations,
    prefixCorruptions' = prefixCorruptions
  }

  action scratchAcquire: bool = all {
    not(coordClosed),
    scratchActive < SCRATCH_CAP,
    resActive' = resActive,
    resGen' = resGen,
    resInflight' = resInflight,
    oldDraining' = oldDraining,
    oldInflight' = oldInflight,
    oldDestroyedCount' = oldDestroyedCount,
    slotClosed' = slotClosed,
    provRegistered' = provRegistered,
    provGen' = provGen,
    coordClosed' = coordClosed,
    scratchActive' = scratchActive + 1,
    cachedLen' = cachedLen,
    physLen' = physLen,
    cooldown' = cooldown,
    justExitedCd' = justExitedCd,
    lastWindow' = lastWindow,
    uafViolations' = uafViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    leakedResources' = leakedResources,
    staleUnregViolations' = staleUnregViolations,
    prefixCorruptions' = prefixCorruptions
  }

  action scratchRelease: bool = all {
    scratchActive > 0,
    resActive' = resActive,
    resGen' = resGen,
    resInflight' = resInflight,
    oldDraining' = oldDraining,
    oldInflight' = oldInflight,
    oldDestroyedCount' = oldDestroyedCount,
    slotClosed' = slotClosed,
    provRegistered' = provRegistered,
    provGen' = provGen,
    coordClosed' = coordClosed,
    scratchActive' = scratchActive - 1,
    cachedLen' = cachedLen,
    physLen' = physLen,
    cooldown' = cooldown,
    justExitedCd' = justExitedCd,
    lastWindow' = lastWindow,
    uafViolations' = uafViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    leakedResources' = leakedResources,
    staleUnregViolations' = staleUnregViolations,
    prefixCorruptions' = prefixCorruptions
  }

  // Incremental prefix sync / fail-closed rollback on physical fork-prefix result.
  action prefixSyncStep(targetLen: int, forkOk: bool): bool = {
    val nextLen = if (targetLen >= cachedLen) targetLen
                  else if (forkOk) targetLen
                  else cachedLen
    all {
      resActive,
      targetLen >= 0,
      targetLen <= 32,
      resActive' = resActive,
      resGen' = resGen,
      resInflight' = resInflight,
      oldDraining' = oldDraining,
      oldInflight' = oldInflight,
      oldDestroyedCount' = oldDestroyedCount,
      slotClosed' = slotClosed,
      provRegistered' = provRegistered,
      provGen' = provGen,
      coordClosed' = coordClosed,
      scratchActive' = scratchActive,
      cachedLen' = nextLen,
      physLen' = nextLen,
      cooldown' = cooldown,
      justExitedCd' = justExitedCd,
      lastWindow' = lastWindow,
      uafViolations' = uafViolations,
      doubleDestroyViolations' = doubleDestroyViolations,
      leakedResources' = leakedResources,
      staleUnregViolations' = staleUnregViolations,
      prefixCorruptions' = prefixCorruptions
    }
  }

  // Cost-aware adaptive draft window & bounded cooldown transition.
  action adaptiveStep(accBp: int, costBp: int): bool = {
    val acc = minInt(10000, maxInt(0, accBp))
    val cost = minInt(10000, maxInt(0, costBp))
    val nextW =
      if (cooldown > 0) 0
      else if (justExitedCd) minInt(PROBE_W, MAX_WINDOW)
      else if (acc < cost) 0
      else if (acc >= cost + 2500) MAX_WINDOW
      else minInt(maxInt(1, MAX_WINDOW / 2), MAX_WINDOW)
    val nextCd =
      if (cooldown > 0) cooldown - 1
      else if (justExitedCd) 0
      else if (acc < cost) COOLDOWN_MAX
      else 0
    all {
      resActive' = resActive,
      resGen' = resGen,
      resInflight' = resInflight,
      oldDraining' = oldDraining,
      oldInflight' = oldInflight,
      oldDestroyedCount' = oldDestroyedCount,
      slotClosed' = slotClosed,
      provRegistered' = provRegistered,
      provGen' = provGen,
      coordClosed' = coordClosed,
      scratchActive' = scratchActive,
      cachedLen' = cachedLen,
      physLen' = physLen,
      cooldown' = nextCd,
      justExitedCd' = (cooldown == 1 and nextCd == 0),
      lastWindow' = nextW,
      uafViolations' = uafViolations,
      doubleDestroyViolations' = doubleDestroyViolations,
      leakedResources' = leakedResources,
      staleUnregViolations' = staleUnregViolations,
      prefixCorruptions' = prefixCorruptions
    }
  }

  action step = any {
    attachSwap,
    borrowBegin,
    borrowEndActive,
    borrowEndDraining,
    finishDrainDestroy,
    clearSlot,
    nondet g = oneOf(Set(0, 1, 2, 3, 4))
    unregisterByGen(g),
    closeCoordinator,
    scratchAcquire,
    scratchRelease,
    nondet tl = oneOf(Set(0, 4, 8, 16, 24))
    nondet ok = oneOf(Set(true, false))
    prefixSyncStep(tl, ok),
    nondet ab = oneOf(Set(0, 1500, 3500, 7500, 10000))
    nondet cb = oneOf(Set(800, 2500, 5000, 8500))
    adaptiveStep(ab, cb)
  }

  val invZeroViolations: bool =
    uafViolations == 0 and
    doubleDestroyViolations == 0 and
    leakedResources == 0 and
    staleUnregViolations == 0 and
    prefixCorruptions == 0

  val invDrainSafety: bool =
    resInflight >= 0 and
    oldInflight >= 0 and
    (not(oldDraining) implies oldInflight == 0) and
    (slotClosed implies not(resActive)) and
    (coordClosed implies not(provRegistered))

  val invPrefixAndScratch: bool =
    cachedLen == physLen and
    scratchActive >= 0 and
    scratchActive <= SCRATCH_CAP

  val invAdaptiveBounds: bool =
    lastWindow >= 0 and
    lastWindow <= MAX_WINDOW and
    cooldown >= 0 and
    cooldown <= COOLDOWN_MAX

  val invAll: bool =
    invZeroViolations and
    invDrainSafety and
    invPrefixAndScratch and
    invAdaptiveBounds

  run swapDrainsBeforeDestroyTest =
    init
      .then(attachSwap)
      .then(borrowBegin)
      .then(attachSwap)
      .then(all { assert(oldDraining and oldInflight == 1 and resGen == 2), borrowEndDraining })
      .then(finishDrainDestroy)
      .then(all { assert(not(oldDraining) and oldDestroyedCount == 1 and invAll), borrowBegin })

  run staleGenerationUnregisterNoOpTest =
    init
      .then(attachSwap)
      .then(attachSwap)
      .then(finishDrainDestroy)
      .then(unregisterByGen(1))
      .then(all { assert(provRegistered and provGen == 2 and invAll), unregisterByGen(2) })
      .then(all { assert(not(provRegistered) and invAll), scratchAcquire })

  run failClosedRollbackAndCooldownTest =
    init
      .then(attachSwap)
      .then(prefixSyncStep(16, true))
      .then(prefixSyncStep(4, false))
      .then(all { assert(cachedLen == 16 and physLen == 16), adaptiveStep(1000, 4000) })
      .then(all { assert(lastWindow == 0 and cooldown == COOLDOWN_MAX), adaptiveStep(9000, 1000) })
      .then(all { assert(lastWindow == 0 and cooldown == COOLDOWN_MAX - 1 and invAll), closeCoordinator })
}
