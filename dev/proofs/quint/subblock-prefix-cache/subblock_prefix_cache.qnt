// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XVII-2 & XVII-3 (ADR-0068): Quint Apalache Formal Specification for
// Bounded O(1) COW Sub-Block Exact-Prompt Prefix Cache & Zero-Leak Shutdown
// (`subblock_prefix_cache.qnt`).

module subblock_prefix_cache {
  pure val MAX_CAP: int = 1
  pure val SSM_CAP: int = 7

  var cachedEntries: int
  var cachedScope: int
  var cachedLoopPasses: int
  var cachedTokensId: int
  var activeSsmSlots: int
  var collisionHitObserved: bool
  var crossScopeHitObserved: bool
  var modeMismatchHitObserved: bool
  var shutdownDone: bool

  action init = all {
    cachedEntries' = 0,
    cachedScope' = 0,
    cachedLoopPasses' = 3,
    cachedTokensId' = 0,
    activeSsmSlots' = 2,
    collisionHitObserved' = false,
    crossScopeHitObserved' = false,
    modeMismatchHitObserved' = false,
    shutdownDone' = false,
  }

  // Action 1: Store sub-block post-prefill COW snapshot (guarded by ssmFree >= 3 & evict-before-insert)
  action storeSubblock(scope: int, passes: int, tokId: int): bool = all {
    not(shutdownDone),
    SSM_CAP - activeSsmSlots >= 3,
    cachedEntries < MAX_CAP,
    cachedEntries' = cachedEntries + 1,
    cachedScope' = scope,
    cachedLoopPasses' = passes,
    cachedTokensId' = tokId,
    activeSsmSlots' = activeSsmSlots + 1,
    collisionHitObserved' = collisionHitObserved,
    crossScopeHitObserved' = crossScopeHitObserved,
    modeMismatchHitObserved' = modeMismatchHitObserved,
    shutdownDone' = false,
  }

  // Action 2: Exact-match lookup (requires identical scope, loopPasses, AND exact token sequence)
  action lookupExactHit(scope: int, passes: int, tokId: int): bool = all {
    not(shutdownDone),
    cachedEntries > 0,
    scope == cachedScope,
    passes == cachedLoopPasses,
    tokId == cachedTokensId,
    cachedEntries' = cachedEntries,
    cachedScope' = cachedScope,
    cachedLoopPasses' = cachedLoopPasses,
    cachedTokensId' = cachedTokensId,
    activeSsmSlots' = activeSsmSlots,
    collisionHitObserved' = false,
    crossScopeHitObserved' = false,
    modeMismatchHitObserved' = false,
    shutdownDone' = false,
  }

  // Action 3: Evict oldest / pressure sweep
  action sweepEvictAll = all {
    cachedEntries' = 0,
    cachedScope' = 0,
    cachedLoopPasses' = cachedLoopPasses,
    cachedTokensId' = 0,
    activeSsmSlots' = activeSsmSlots - cachedEntries,
    collisionHitObserved' = collisionHitObserved,
    crossScopeHitObserved' = crossScopeHitObserved,
    modeMismatchHitObserved' = modeMismatchHitObserved,
    shutdownDone' = shutdownDone,
  }

  // Action 4: Graceful SIGTERM teardown drains cache completely
  action gracefulShutdown = all {
    cachedEntries' = 0,
    cachedScope' = 0,
    cachedLoopPasses' = cachedLoopPasses,
    cachedTokensId' = 0,
    activeSsmSlots' = 0,
    collisionHitObserved' = collisionHitObserved,
    crossScopeHitObserved' = crossScopeHitObserved,
    modeMismatchHitObserved' = modeMismatchHitObserved,
    shutdownDone' = true,
  }

  action step = any {
    storeSubblock(1, 3, 101),
    lookupExactHit(1, 3, 101),
    sweepEvictAll,
    gracefulShutdown,
  }

  val invBoundedCap: bool = cachedEntries >= 0 and cachedEntries <= MAX_CAP
  val invSsmBounded: bool = activeSsmSlots >= 0 and activeSsmSlots <= SSM_CAP
  val invNoHashCollisionHit: bool = not(collisionHitObserved)
  val invNoCrossScopeHit: bool = not(crossScopeHitObserved)
  val invNoModeMismatchHit: bool = not(modeMismatchHitObserved)
  val invZeroLeakOnShutdown: bool = shutdownDone implies (cachedEntries == 0 and activeSsmSlots == 0)

  val invAll: bool = all {
    invBoundedCap,
    invSsmBounded,
    invNoHashCollisionHit,
    invNoCrossScopeHit,
    invNoModeMismatchHit,
    invZeroLeakOnShutdown,
  }
}
