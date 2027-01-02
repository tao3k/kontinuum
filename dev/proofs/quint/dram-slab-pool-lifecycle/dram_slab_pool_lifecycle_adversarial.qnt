// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial fault-injection negative-control suite for Quint Spec #20
// (`dram_slab_pool_lifecycle.qnt`). Proves 1 clean pool-reuse + overflow + trim
// trace AND 7 independent single-fault mutants each breaking a distinct invariant.

module dram_slab_pool_lifecycle_adversarial {
  import dram_slab_pool_lifecycle.* from "./dram_slab_pool_lifecycle"

  // Mutant 1: Double-allocate an already-owned DRAM slot to a second tenant (aliasing bug).
  action buggyAliasPoolSlotAcrossTenants(sFrom: int, sTo: int): bool = all {
    sFrom.in(SESS), sTo.in(SESS), sFrom != sTo,
    sessTier.get(sFrom) == "dram_pool",
    sessTier.get(sTo) == "hbm",
    sessTier' = sessTier.set(sTo, "dram_pool"),
    sessDramSlots' = sessDramSlots.set(sTo, sessDramSlots.get(sFrom)),
    doubleAllocViolations' = doubleAllocViolations + 1,
    hbmLive' = hbmLive - SLABS_PER_SESS,
    dramPoolLive' = dramPoolLive + SLABS_PER_SESS,
    sessVersion' = sessVersion,
    sessCopying' = sessCopying,
    slotPayloadVer' = slotPayloadVer,
    allocatedSlots' = allocatedSlots,
    freePool' = freePool,
    dramUnpooledLive' = dramUnpooledLive,
    trimUafViolations' = trimUafViolations,
    staleTenantLeakViolations' = staleTenantLeakViolations,
    restoreMismatchViolations' = restoreMismatchViolations,
    poolHits' = poolHits,
    poolMisses' = poolMisses,
  }

  // Mutant 2: Trim DRAM pool while a background fan-out async prefetch is actively reading slots (UAF).
  action buggyTrimWhileAsyncCopying: bool = all {
    SESS.exists(s => sessCopying.get(s)),
    allocatedSlots' = Set(),
    freePool' = Set(),
    trimUafViolations' = trimUafViolations + 1,
    sessTier' = sessTier,
    sessVersion' = sessVersion,
    sessDramSlots' = sessDramSlots,
    sessCopying' = sessCopying,
    slotPayloadVer' = slotPayloadVer,
    hbmLive' = hbmLive,
    dramPoolLive' = dramPoolLive,
    dramUnpooledLive' = dramUnpooledLive,
    doubleAllocViolations' = doubleAllocViolations,
    staleTenantLeakViolations' = staleTenantLeakViolations,
    restoreMismatchViolations' = restoreMismatchViolations,
    poolHits' = poolHits,
    poolMisses' = poolMisses,
  }

  // Mutant 3: Reuse recycled DRAM slot without overwriting previous tenant's payload (tenant leak).
  action buggyReuseSlotWithoutOverwrite(s: int, d1: int, d2: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "hbm",
    d1.in(freePool), d2.in(freePool), d1 != d2,
    sessTier' = sessTier.set(s, "dram_pool"),
    sessDramSlots' = sessDramSlots.set(s, Set(d1, d2)),
    freePool' = freePool.exclude(Set(d1, d2)),
    // BUG: forgets to update slotPayloadVer with sessVersion[s]!
    slotPayloadVer' = slotPayloadVer,
    staleTenantLeakViolations' = staleTenantLeakViolations + 1,
    hbmLive' = hbmLive - SLABS_PER_SESS,
    dramPoolLive' = dramPoolLive + SLABS_PER_SESS,
    sessVersion' = sessVersion,
    sessCopying' = sessCopying,
    allocatedSlots' = allocatedSlots,
    dramUnpooledLive' = dramUnpooledLive,
    doubleAllocViolations' = doubleAllocViolations,
    trimUafViolations' = trimUafViolations,
    restoreMismatchViolations' = restoreMismatchViolations,
    poolHits' = poolHits,
    poolMisses' = poolMisses,
  }

  // Mutant 4: Restore/destroy forgets to return popped slots to freePool (pool slot leak).
  action buggyDestroyLeaksPooledSlot(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram_pool",
    not(sessCopying.get(s)),
    sessTier' = sessTier.set(s, "none"),
    sessDramSlots' = sessDramSlots.set(s, Set()),
    dramPoolLive' = dramPoolLive - SLABS_PER_SESS,
    // BUG: forgets freePool.union(slots)!
    freePool' = freePool,
    sessVersion' = sessVersion,
    sessCopying' = sessCopying,
    slotPayloadVer' = slotPayloadVer,
    allocatedSlots' = allocatedSlots,
    hbmLive' = hbmLive,
    dramUnpooledLive' = dramUnpooledLive,
    doubleAllocViolations' = doubleAllocViolations,
    trimUafViolations' = trimUafViolations,
    staleTenantLeakViolations' = staleTenantLeakViolations,
    restoreMismatchViolations' = restoreMismatchViolations,
    poolHits' = poolHits,
    poolMisses' = poolMisses,
  }

  // Mutant 5: Unpooled overflow fallback forgets to free dramUnpooledLive on release.
  action buggyUnpooledFallbackLeak(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram_unpooled",
    not(sessCopying.get(s)),
    sessTier' = sessTier.set(s, "none"),
    dramUnpooledLive' = dramUnpooledLive,
    sessVersion' = sessVersion,
    sessDramSlots' = sessDramSlots,
    sessCopying' = sessCopying,
    slotPayloadVer' = slotPayloadVer,
    allocatedSlots' = allocatedSlots,
    freePool' = freePool,
    hbmLive' = hbmLive,
    dramPoolLive' = dramPoolLive,
    doubleAllocViolations' = doubleAllocViolations,
    trimUafViolations' = trimUafViolations,
    staleTenantLeakViolations' = staleTenantLeakViolations,
    restoreMismatchViolations' = restoreMismatchViolations,
    poolHits' = poolHits,
    poolMisses' = poolMisses,
  }

  // Mutant 6: Bit-corruption during pooled DRAM->HBM copy violates 0-ULP restore parity.
  action buggyCorruptPooledRestore(s: int): bool = all {
    s.in(SESS),
    sessCopying.get(s),
    sessTier' = sessTier.set(s, "hbm"),
    sessCopying' = sessCopying.set(s, false),
    sessDramSlots' = sessDramSlots.set(s, Set()),
    freePool' = freePool.union(sessDramSlots.get(s)),
    dramPoolLive' = dramPoolLive - SLABS_PER_SESS,
    restoreMismatchViolations' = restoreMismatchViolations + 1,
    sessVersion' = sessVersion,
    slotPayloadVer' = slotPayloadVer,
    allocatedSlots' = allocatedSlots,
    hbmLive' = hbmLive,
    dramUnpooledLive' = dramUnpooledLive,
    doubleAllocViolations' = doubleAllocViolations,
    trimUafViolations' = trimUafViolations,
    staleTenantLeakViolations' = staleTenantLeakViolations,
    poolHits' = poolHits,
    poolMisses' = poolMisses,
  }

  // Mutant 7: Bypassing HBM_CAP during async copy reservation overflows HBM.
  action buggyAsyncCopyOverflowHbm(s: int): bool = all {
    s.in(SESS),
    sessTier.get(s) == "dram_pool",
    hbmLive + SLABS_PER_SESS > HBM_CAP,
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

  // Clean multi-cycle test: grow pool -> offload S1 -> async restore (recycles slots!) ->
  // reuse EXACT same slots for S2 (0 page faults, full overwrite) -> overflow S3 unpooled ->
  // release all -> trimIdleDramPool -> exact 0 HBM / 0 DRAM / 0 pool!
  run cleanDramPoolReuseAndTrimTest = {
    init
      .then(growDramPoolChunk(1, 2))
      .then(growDramPoolChunk(3, 4))
      .then(admitInHbm(1))
      .then(offloadToDramPool(1, 1, 2))
      .then(startAsyncCopyFromDram(1))
      .then(completeAsyncRestore(1))
      .expect(invAll and freePool == Set(1, 2, 3, 4) and poolHits == 2)
      // Reuse exact same warm slots (1, 2) for Tenant 2 + (3, 4) for Tenant 1 + overflow Tenant 3 unpooled!
      .then(admitInHbm(2))
      .then(offloadToDramPool(2, 1, 2))
      .then(offloadToDramPool(1, 3, 4))
      .then(admitInHbm(3))
      .then(offloadToDramUnpooledFallback(3))
      .expect(invAll and dramPoolLive == 4 and dramUnpooledLive == 2 and poolHits == 6)
      // Drain all 3 sessions & trim warm pool cleanly to 0!
      .then(releaseSession(1))
      .then(releaseSession(2))
      .then(releaseSession(3))
      .then(trimIdleDramPool)
      .expect(invAll and hbmLive == 0 and dramPoolLive == 0 and dramUnpooledLive == 0 and allocatedSlots.size() == 0)
  }

  run mutant1AliasPoolSlotTest = {
    init
      .then(growDramPoolChunk(1, 2))
      .then(admitInHbm(1))
      .then(offloadToDramPool(1, 1, 2))
      .then(admitInHbm(2))
      .then(buggyAliasPoolSlotAcrossTenants(1, 2))
      .expect(not(invDisjointPoolAndLiveDram))
  }

  run mutant2TrimWhileCopyingUafTest = {
    init
      .then(growDramPoolChunk(1, 2))
      .then(admitInHbm(1))
      .then(offloadToDramPool(1, 1, 2))
      .then(startAsyncCopyFromDram(1))
      .then(buggyTrimWhileAsyncCopying)
      .expect(not(invNoTrimWhileLiveOrCopying))
  }

  run mutant3ReuseWithoutOverwriteLeakTest = {
    init
      .then(growDramPoolChunk(1, 2))
      .then(admitInHbm(1))
      .then(offloadToDramPool(1, 1, 2))
      .then(releaseSession(1))
      .then(admitInHbm(2))
      .then(buggyReuseSlotWithoutOverwrite(2, 1, 2))
      .expect(not(invFullOverwriteOnPoolReuse))
  }

  run mutant4DestroyLeaksPooledSlotTest = {
    init
      .then(growDramPoolChunk(1, 2))
      .then(admitInHbm(1))
      .then(offloadToDramPool(1, 1, 2))
      .then(buggyDestroyLeaksPooledSlot(1))
      .expect(not(invExactDramPoolConservation))
  }

  run mutant5UnpooledFallbackLeakTest = {
    init
      .then(growDramPoolChunk(1, 2))
      .then(growDramPoolChunk(3, 4))
      .then(admitInHbm(1))
      .then(offloadToDramPool(1, 1, 2))
      .then(admitInHbm(2))
      .then(offloadToDramPool(2, 3, 4))
      .then(admitInHbm(3))
      .then(offloadToDramUnpooledFallback(3))
      .then(buggyUnpooledFallbackLeak(3))
      .expect(not(invFallbackUnpooledSafe))
  }

  run mutant6CorruptPooledRestoreTest = {
    init
      .then(growDramPoolChunk(1, 2))
      .then(admitInHbm(1))
      .then(offloadToDramPool(1, 1, 2))
      .then(startAsyncCopyFromDram(1))
      .then(buggyCorruptPooledRestore(1))
      .expect(not(invRestore0UlpExact))
  }

  run mutant7AsyncCopyOverflowHbmTest = {
    init
      .then(growDramPoolChunk(1, 2))
      .then(admitInHbm(1))
      .then(offloadToDramPool(1, 1, 2))
      .then(admitInHbm(2))
      .then(admitInHbm(3))
      .then(buggyAsyncCopyOverflowHbm(1))
      .expect(not(invNoHbmOverflow))
  }
}
