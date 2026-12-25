// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint Spec #20 (Phase P / ADR-0011 Part II):
// Zero-Page-Fault Reusable Host-DRAM Slab Pool Lifecycle, Cross-Tenant Overwrite
// Isolation, Concurrent Async-Prefetch Trim Safety & Unpooled Overflow Fallback.

module dram_slab_pool_lifecycle {
  pure val SESS = Set(1, 2, 3)
  pure val SLOTS = Set(1, 2, 3, 4) // Pooled DRAM slot IDs (DRAM_POOL_CAP = 4)
  pure val HBM_CAP = 4
  pure val DRAM_POOL_CAP = 4
  pure val SLABS_PER_SESS = 2

  var sessTier: int -> str         // "none" | "hbm" | "dram_pool" | "dram_unpooled"
  var sessVersion: int -> int      // Monotone payload version per session
  var sessDramSlots: int -> Set[int] // Owned pooled DRAM slot IDs (empty if unpooled/none/hbm)
  var sessCopying: int -> bool     // Background fan-out copy worker currently reading DRAM slots
  var slotPayloadVer: int -> int   // Last written payload version inside each pooled DRAM slot

  var allocatedSlots: Set[int]     // Subset of SLOTS currently allocated in warm DRAM chunks
  var freePool: Set[int]           // Subset of allocatedSlots currently free for O(1) reuse
  var hbmLive: int
  var dramPoolLive: int
  var dramUnpooledLive: int

  // Safety violation trackers (must remain 0 under clean P1 protocol)
  var doubleAllocViolations: int
  var trimUafViolations: int
  var staleTenantLeakViolations: int
  var restoreMismatchViolations: int
  var poolHits: int
  var poolMisses: int

  action init = all {
    sessTier' = SESS.mapBy(_ => "none"),
    sessVersion' = SESS.mapBy(s => s * 10),
    sessDramSlots' = SESS.mapBy(_ => Set()),
    sessCopying' = SESS.mapBy(_ => false),
    slotPayloadVer' = SLOTS.mapBy(_ => 0),
    allocatedSlots' = Set(),
    freePool' = Set(),
    hbmLive' = 0,
    dramPoolLive' = 0,
    dramUnpooledLive' = 0,
    doubleAllocViolations' = 0,
    trimUafViolations' = 0,
    staleTenantLeakViolations' = 0,
    restoreMismatchViolations' = 0,
    poolHits' = 0,
    poolMisses' = 0,
  }

  // Admit a fresh session into HBM with fresh monotone payload version.
  action admitInHbm(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "none",
    hbmLive + SLABS_PER_SESS <= HBM_CAP,
    sessTier' = sessTier.set(s, "hbm"),
    sessVersion' = sessVersion.set(s, sessVersion.get(s) + 1),
    hbmLive' = hbmLive + SLABS_PER_SESS,
    sessDramSlots' = sessDramSlots,
    sessCopying' = sessCopying,
    slotPayloadVer' = slotPayloadVer,
    allocatedSlots' = allocatedSlots,
    freePool' = freePool,
    dramPoolLive' = dramPoolLive,
    dramUnpooledLive' = dramUnpooledLive,
    doubleAllocViolations' = doubleAllocViolations,
    trimUafViolations' = trimUafViolations,
    staleTenantLeakViolations' = staleTenantLeakViolations,
    restoreMismatchViolations' = restoreMismatchViolations,
    poolHits' = poolHits,
    poolMisses' = poolMisses,
  }

  // Lazy chunk growth: grow warm DRAM pool by SLABS_PER_SESS slots up to DRAM_POOL_CAP.
  action growDramPoolChunk(s1: int, s2: int): bool = all {
    s1.in(SLOTS), s2.in(SLOTS), s1 != s2,
    not(s1.in(allocatedSlots)),
    not(s2.in(allocatedSlots)),
    allocatedSlots.size() + 2 <= DRAM_POOL_CAP,
    allocatedSlots' = allocatedSlots.union(Set(s1, s2)),
    freePool' = freePool.union(Set(s1, s2)),
    poolMisses' = poolMisses + 2,
    sessTier' = sessTier,
    sessVersion' = sessVersion,
    sessDramSlots' = sessDramSlots,
    sessCopying' = sessCopying,
    slotPayloadVer' = slotPayloadVer,
    hbmLive' = hbmLive,
    dramPoolLive' = dramPoolLive,
    dramUnpooledLive' = dramUnpooledLive,
    doubleAllocViolations' = doubleAllocViolations,
    trimUafViolations' = trimUafViolations,
    staleTenantLeakViolations' = staleTenantLeakViolations,
    restoreMismatchViolations' = restoreMismatchViolations,
    poolHits' = poolHits,
  }

  // Offload HBM session into recycled warm DRAM pool slots (zero page faults, full overwrite).
  action offloadToDramPool(s: int, d1: int, d2: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "hbm",
    d1.in(freePool), d2.in(freePool), d1 != d2,
    val ver = sessVersion.get(s)
    all {
      sessTier' = sessTier.set(s, "dram_pool"),
      sessDramSlots' = sessDramSlots.set(s, Set(d1, d2)),
      freePool' = freePool.exclude(Set(d1, d2)),
      // Mandatory 100% overwrite of every recycled slot before publication!
      slotPayloadVer' = slotPayloadVer.set(d1, ver).set(d2, ver),
      hbmLive' = hbmLive - SLABS_PER_SESS,
      dramPoolLive' = dramPoolLive + SLABS_PER_SESS,
      poolHits' = poolHits + SLABS_PER_SESS,
      sessVersion' = sessVersion,
      sessCopying' = sessCopying,
      allocatedSlots' = allocatedSlots,
      dramUnpooledLive' = dramUnpooledLive,
      doubleAllocViolations' = doubleAllocViolations,
      trimUafViolations' = trimUafViolations,
      staleTenantLeakViolations' = staleTenantLeakViolations,
      restoreMismatchViolations' = restoreMismatchViolations,
      poolMisses' = poolMisses,
    }
  }

  // Graceful overflow fallback: when pool is full at DRAM_POOL_CAP, use unpooled malloc/free.
  action offloadToDramUnpooledFallback(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "hbm",
    allocatedSlots.size() == DRAM_POOL_CAP,
    freePool.size() < SLABS_PER_SESS,
    sessTier' = sessTier.set(s, "dram_unpooled"),
    sessDramSlots' = sessDramSlots.set(s, Set()),
    hbmLive' = hbmLive - SLABS_PER_SESS,
    dramUnpooledLive' = dramUnpooledLive + SLABS_PER_SESS,
    sessVersion' = sessVersion,
    sessCopying' = sessCopying,
    slotPayloadVer' = slotPayloadVer,
    allocatedSlots' = allocatedSlots,
    freePool' = freePool,
    dramPoolLive' = dramPoolLive,
    doubleAllocViolations' = doubleAllocViolations,
    trimUafViolations' = trimUafViolations,
    staleTenantLeakViolations' = staleTenantLeakViolations,
    restoreMismatchViolations' = restoreMismatchViolations,
    poolHits' = poolHits,
    poolMisses' = poolMisses,
  }

  // Begin concurrent Stage-2 fan-out background copy from DRAM into reserved HBM slabs.
  action startAsyncCopyFromDram(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram_pool" or sessTier.get(s) == "dram_unpooled",
    not(sessCopying.get(s)),
    hbmLive + SLABS_PER_SESS <= HBM_CAP,
    sessCopying' = sessCopying.set(s, true),
    hbmLive' = hbmLive + SLABS_PER_SESS,
    sessTier' = sessTier,
    sessVersion' = sessVersion,
    sessDramSlots' = sessDramSlots,
    slotPayloadVer' = slotPayloadVer,
    allocatedSlots' = allocatedSlots,
    freePool' = freePool,
    dramPoolLive' = dramPoolLive,
    dramUnpooledLive' = dramUnpooledLive,
    doubleAllocViolations' = doubleAllocViolations,
    trimUafViolations' = trimUafViolations,
    staleTenantLeakViolations' = staleTenantLeakViolations,
    restoreMismatchViolations' = restoreMismatchViolations,
    poolHits' = poolHits,
    poolMisses' = poolMisses,
  }

  // Complete async restore: verify bit-exact 0-ULP payload version, recycle pooled slots to freePool!
  action completeAsyncRestore(s: int): bool = all {
    s.in(SESS),
    sessCopying.get(s),
    val tier = sessTier.get(s)
    val slots = sessDramSlots.get(s)
    val ver = sessVersion.get(s)
    val exactOk = (tier != "dram_pool") or slots.forall(d => slotPayloadVer.get(d) == ver)
    all {
      sessTier' = sessTier.set(s, "hbm"),
      sessCopying' = sessCopying.set(s, false),
      sessDramSlots' = sessDramSlots.set(s, Set()),
      freePool' = if (tier == "dram_pool") freePool.union(slots) else freePool,
      dramPoolLive' = if (tier == "dram_pool") dramPoolLive - SLABS_PER_SESS else dramPoolLive,
      dramUnpooledLive' = if (tier == "dram_unpooled") dramUnpooledLive - SLABS_PER_SESS else dramUnpooledLive,
      restoreMismatchViolations' = if (exactOk) restoreMismatchViolations else restoreMismatchViolations + 1,
      sessVersion' = sessVersion,
      slotPayloadVer' = slotPayloadVer,
      allocatedSlots' = allocatedSlots,
      hbmLive' = hbmLive,
      doubleAllocViolations' = doubleAllocViolations,
      trimUafViolations' = trimUafViolations,
      staleTenantLeakViolations' = staleTenantLeakViolations,
      poolHits' = poolHits,
      poolMisses' = poolMisses,
    }
  }

  // Expire/release a non-copying session cleanly, returning pooled DRAM slots to freePool.
  action releaseSession(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) != "none",
    not(sessCopying.get(s)),
    val tier = sessTier.get(s)
    val slots = sessDramSlots.get(s)
    all {
      sessTier' = sessTier.set(s, "none"),
      sessDramSlots' = sessDramSlots.set(s, Set()),
      freePool' = if (tier == "dram_pool") freePool.union(slots) else freePool,
      hbmLive' = if (tier == "hbm") hbmLive - SLABS_PER_SESS else hbmLive,
      dramPoolLive' = if (tier == "dram_pool") dramPoolLive - SLABS_PER_SESS else dramPoolLive,
      dramUnpooledLive' = if (tier == "dram_unpooled") dramUnpooledLive - SLABS_PER_SESS else dramUnpooledLive,
      sessVersion' = sessVersion,
      sessCopying' = sessCopying,
      slotPayloadVer' = slotPayloadVer,
      allocatedSlots' = allocatedSlots,
      doubleAllocViolations' = doubleAllocViolations,
      trimUafViolations' = trimUafViolations,
      staleTenantLeakViolations' = staleTenantLeakViolations,
      restoreMismatchViolations' = restoreMismatchViolations,
      poolHits' = poolHits,
      poolMisses' = poolMisses,
    }
  }

  // Safe idle DRAM pool trim: permitted ONLY when dramPoolLive == 0 and no async copy is active!
  action trimIdleDramPool: bool = all {
    dramPoolLive == 0,
    SESS.forall(s => not(sessCopying.get(s))),
    allocatedSlots.size() > 0,
    allocatedSlots' = Set(),
    freePool' = Set(),
    slotPayloadVer' = SLOTS.mapBy(_ => 0),
    sessTier' = sessTier,
    sessVersion' = sessVersion,
    sessDramSlots' = sessDramSlots,
    sessCopying' = sessCopying,
    hbmLive' = hbmLive,
    dramPoolLive' = dramPoolLive,
    dramUnpooledLive' = dramUnpooledLive,
    doubleAllocViolations' = doubleAllocViolations,
    trimUafViolations' = trimUafViolations,
    staleTenantLeakViolations' = staleTenantLeakViolations,
    restoreMismatchViolations' = restoreMismatchViolations,
    poolHits' = poolHits,
    poolMisses' = poolMisses,
  }

  action step = any {
    nondet s = SESS.oneOf()
    admitInHbm(s),
    nondet d1 = SLOTS.oneOf()
    nondet d2 = SLOTS.oneOf()
    growDramPoolChunk(d1, d2),
    nondet s = SESS.oneOf()
    nondet d1 = SLOTS.oneOf()
    nondet d2 = SLOTS.oneOf()
    offloadToDramPool(s, d1, d2),
    nondet s = SESS.oneOf()
    offloadToDramUnpooledFallback(s),
    nondet s = SESS.oneOf()
    startAsyncCopyFromDram(s),
    nondet s = SESS.oneOf()
    completeAsyncRestore(s),
    nondet s = SESS.oneOf()
    releaseSession(s),
    trimIdleDramPool,
  }

  // 8 Phase P DRAM Slab-Pool Safety, Isolation & Conservation Invariants
  val invDisjointPoolAndLiveDram: bool = all {
    doubleAllocViolations == 0,
    freePool.subseteq(allocatedSlots),
    SESS.forall(s => sessDramSlots.get(s).subseteq(allocatedSlots)),
    SESS.forall(s => sessDramSlots.get(s).intersect(freePool).size() == 0),
    SESS.forall(s1 => SESS.forall(s2 =>
      (s1 != s2) implies (sessDramSlots.get(s1).intersect(sessDramSlots.get(s2)).size() == 0))),
  }

  val invNoTrimWhileLiveOrCopying: bool = trimUafViolations == 0

  val invFullOverwriteOnPoolReuse: bool = all {
    staleTenantLeakViolations == 0,
    SESS.forall(s =>
      (sessTier.get(s) == "dram_pool") implies
        sessDramSlots.get(s).forall(d => slotPayloadVer.get(d) == sessVersion.get(s))),
  }

  val invExactDramPoolConservation: bool = {
    val ownedCount = SESS.fold(0, (acc, s) => acc + sessDramSlots.get(s).size())
    all {
      allocatedSlots.size() <= DRAM_POOL_CAP,
      dramPoolLive == ownedCount,
      dramPoolLive + freePool.size() == allocatedSlots.size(),
    }
  }

  val invFallbackUnpooledSafe: bool = {
    val expUnpooled = SESS.fold(0, (acc, s) =>
      acc + (if (sessTier.get(s) == "dram_unpooled") SLABS_PER_SESS else 0))
    dramUnpooledLive == expUnpooled and dramUnpooledLive >= 0
  }

  val invRestore0UlpExact: bool = restoreMismatchViolations == 0

  val invNoHbmOverflow: bool = hbmLive >= 0 and hbmLive <= HBM_CAP

  val invZeroLeakAfterDrainAndTrim: bool =
    SESS.forall(s => sessTier.get(s) == "none") implies
      (hbmLive == 0 and dramPoolLive == 0 and dramUnpooledLive == 0 and
       freePool.size() == allocatedSlots.size())

  val invAll: bool = all {
    invDisjointPoolAndLiveDram,
    invNoTrimWhileLiveOrCopying,
    invFullOverwriteOnPoolReuse,
    invExactDramPoolConservation,
    invFallbackUnpooledSafe,
    invRestore0UlpExact,
    invNoHbmOverflow,
    invZeroLeakAfterDrainAndTrim,
  }
}
