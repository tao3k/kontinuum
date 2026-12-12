// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Regression Suite for `subblock_prefix_cache.qnt` (Stage XVII-2).

module subblock_prefix_cache_adversarial {
  import subblock_prefix_cache.* from "./subblock_prefix_cache"

  // Mutant 1: Trust phash without exact token-by-token vector match -> hash collision hit
  action mutantHashCollisionHit = all {
    cachedEntries > 0,
    collisionHitObserved' = true,
    cachedEntries' = cachedEntries,
    cachedScope' = cachedScope,
    cachedLoopPasses' = cachedLoopPasses,
    cachedTokensId' = cachedTokensId,
    activeSsmSlots' = activeSsmSlots,
    crossScopeHitObserved' = crossScopeHitObserved,
    modeMismatchHitObserved' = modeMismatchHitObserved,
    shutdownDone' = shutdownDone,
  }

  // Mutant 2: Cross-tenant scope aliasing
  action mutantCrossScopeLeak = all {
    cachedEntries > 0,
    crossScopeHitObserved' = true,
    cachedEntries' = cachedEntries,
    cachedScope' = cachedScope,
    cachedLoopPasses' = cachedLoopPasses,
    cachedTokensId' = cachedTokensId,
    activeSsmSlots' = activeSsmSlots,
    collisionHitObserved' = collisionHitObserved,
    modeMismatchHitObserved' = modeMismatchHitObserved,
    shutdownDone' = shutdownDone,
  }

  // Mutant 3: Serve T=1 cached entry to a T=3 request
  action mutantModeMismatchHit = all {
    cachedEntries > 0,
    modeMismatchHitObserved' = true,
    cachedEntries' = cachedEntries,
    cachedScope' = cachedScope,
    cachedLoopPasses' = cachedLoopPasses,
    cachedTokensId' = cachedTokensId,
    activeSsmSlots' = activeSsmSlots,
    collisionHitObserved' = collisionHitObserved,
    crossScopeHitObserved' = crossScopeHitObserved,
    shutdownDone' = shutdownDone,
  }

  // Mutant 4: Store without evicting oldest -> breaches bounded MAX_CAP
  action mutantCapOverflow = all {
    cachedEntries' = MAX_CAP + 1,
    cachedScope' = cachedScope,
    cachedLoopPasses' = cachedLoopPasses,
    cachedTokensId' = cachedTokensId,
    activeSsmSlots' = activeSsmSlots,
    collisionHitObserved' = collisionHitObserved,
    crossScopeHitObserved' = crossScopeHitObserved,
    modeMismatchHitObserved' = modeMismatchHitObserved,
    shutdownDone' = shutdownDone,
  }

  // Mutant 5: Shutdown forgets to release cached COW snapshot -> slab leak
  action mutantShutdownLeak = all {
    cachedEntries > 0,
    shutdownDone' = true,
    cachedEntries' = cachedEntries,
    cachedScope' = cachedScope,
    cachedLoopPasses' = cachedLoopPasses,
    cachedTokensId' = cachedTokensId,
    activeSsmSlots' = activeSsmSlots,
    collisionHitObserved' = collisionHitObserved,
    crossScopeHitObserved' = crossScopeHitObserved,
    modeMismatchHitObserved' = modeMismatchHitObserved,
  }

  run mutantHashCollisionHitTest =
    init.then(storeSubblock(1, 3, 101)).then(mutantHashCollisionHit).expect(not(invAll))

  run mutantCrossScopeLeakTest =
    init.then(storeSubblock(1, 3, 101)).then(mutantCrossScopeLeak).expect(not(invAll))

  run mutantModeMismatchHitTest =
    init.then(storeSubblock(1, 3, 101)).then(mutantModeMismatchHit).expect(not(invAll))

  run mutantCapOverflowTest =
    init.then(storeSubblock(1, 3, 101)).then(mutantCapOverflow).expect(not(invAll))

  run mutantShutdownLeakTest =
    init.then(storeSubblock(1, 3, 101)).then(mutantShutdownLeak).expect(not(invAll))
}
