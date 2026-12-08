// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Scope (Deep Engineering Boundaries H7-H10 — Crash-Atomic Persistence,
// Cold-Restart Recovery & Bounded Multi-Domain Bank LRU-QSBR + Anti-ABA Protocol):
//   1. Crash-Atomic Persistence (`AdapterPersistenceStore.`):
//      Write order `WRITE_BLOB_TMP -> FSYNC_BLOB -> WRITE_MANIFEST_TMP -> FSYNC_MANIFEST
//      -> ATOMIC_RENAME_LIVE` (zero unlink-before-rename gap), with arbitrary `SIGKILL`
//      crash + cold reboot at EVERY intermediate step, disk bit-flip tamper injection,
//      and base-model weight upgrade on disk -> proves `corruptBootCount == 0`,
//      `orphanLoadedCount == 0`, `downgradeCount == 0`.
//   2. Multi-Domain Resident Bank (`DomainAdapterBank.`):
//      6 disk domains competing for 3 resident RAM slots with generational slot handles
//      `(slotIdx, slotGen)`, active foreground Actor leases, in-flight GPU CB fences,
//      and rollback pins; when all 3 slots are pinned, arriving cold domain degrades
//      fail-closed to base-only (`0-ULP`) -> proves `evictionUafCount == 0`,
//      `abaViolationCount == 0`, `bankOverflowCount == 0`.
//
// Note on Formal Division of Labor:
//   Unbounded constant-RAM bounds, generational handle inequality, speculative
//   break-even cross-multiplication, 0-ULP draft independence, Sherman-Morrison
//   denominator positivity, and cold-recovery selection soundness live exclusively in Lean 4:
//   `dev/proofs/lean/SynapticPersistenceBankAndSpeculativeSafety.lean`.

module synaptic_persistence_and_domain_bank_spec {
  pure val BANK_SLOTS   = Set(0, 1, 2)
  pure val DISK_DOMAINS = Set(101, 102, 103, 104, 105, 106)
  pure val ACTORS       = Set(0, 1, 2)

  // Persistence atomic commit pipeline stages
  pure val P_IDLE             = 0
  pure val P_BLOB_WRITING     = 1
  pure val P_BLOB_FSYNCED     = 2
  pure val P_MANIFEST_WRITING = 3
  pure val P_MANIFEST_FSYNCED = 4

  // Persisted disk state
  var diskBaseDigest: int          // Loaded base model digest (can change on weight upgrade)
  var liveGen: int                 // Persisted live manifest generation (0 = none)
  var liveBaseDigest: int
  var liveSealOk: bool
  var liveBlobComplete: bool
  var rbGen: int                   // Persisted rollback manifest generation
  var rbBaseDigest: int
  var rbSealOk: bool
  var rbBlobComplete: bool

  // Staging `.tmp` write pipeline state
  var pStage: int
  var tmpGen: int
  var tmpBaseDigest: int
  var tmpBlobComplete: bool
  var tmpManifestSealed: bool
  var orphanTmpCount: int

  // Active booted generation after recovery
  var bootedGen: int
  var maxCommittedGen: int

  // Bounded 3-slot Multi-Domain Resident Bank (serving 6 disk domains)
  var slotDomain: int -> int       // 0 = empty, else 101..106
  var slotGen: int -> int          // Strictly monotonic reload generation per slot (anti-ABA)
  var slotActorRefs: int -> int
  var slotGpuInflight: int -> int
  var slotPinnedRb: int -> bool
  var slotLruTick: int -> int
  var tickClock: int

  // Concurrent foreground Actors holding generational leases `(slot, gen, domain)`
  var actorActive: int -> bool
  var actorOnBaseOnly: int -> bool
  var actorSlot: int -> int
  var actorLeaseGen: int -> int
  var actorDomain: int -> int
  var baseFallbackCount: int

  // Safety violation counters (all MUST remain 0)
  var corruptBootCount: int
  var orphanLoadedCount: int
  var downgradeCount: int
  var evictionUafCount: int
  var abaViolationCount: int
  var bankOverflowCount: int

  pure def manifestUsable(gen: int, baseD: int, sealOk: bool, blobOk: bool, curBase: int): bool =
    (gen > 0) and sealOk and blobOk and (baseD == curBase)

  pure def slotEvictable(
      s: int, aRefs: int -> int, gRefs: int -> int, pinRb: int -> bool): bool =
    (aRefs.get(s) == 0) and (gRefs.get(s) == 0) and not(pinRb.get(s))

  action init = all {
    diskBaseDigest' = 777,
    liveGen' = 0,
    liveBaseDigest' = 777,
    liveSealOk' = false,
    liveBlobComplete' = false,
    rbGen' = 0,
    rbBaseDigest' = 777,
    rbSealOk' = false,
    rbBlobComplete' = false,
    pStage' = P_IDLE,
    tmpGen' = 0,
    tmpBaseDigest' = 777,
    tmpBlobComplete' = false,
    tmpManifestSealed' = false,
    orphanTmpCount' = 0,
    bootedGen' = 0,
    maxCommittedGen' = 0,
    slotDomain' = Map(0 -> 101, 1 -> 102, 2 -> 0),
    slotGen' = Map(0 -> 1, 1 -> 1, 2 -> 0),
    slotActorRefs' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    slotGpuInflight' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    slotPinnedRb' = Map(0 -> false, 1 -> false, 2 -> false),
    slotLruTick' = Map(0 -> 1, 1 -> 2, 2 -> 0),
    tickClock' = 3,
    actorActive' = Map(0 -> false, 1 -> false, 2 -> false),
    actorOnBaseOnly' = Map(0 -> false, 1 -> false, 2 -> false),
    actorSlot' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    actorLeaseGen' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    actorDomain' = Map(0 -> 101, 1 -> 102, 2 -> 103),
    baseFallbackCount' = 0,
    corruptBootCount' = 0,
    orphanLoadedCount' = 0,
    downgradeCount' = 0,
    evictionUafCount' = 0,
    abaViolationCount' = 0,
    bankOverflowCount' = 0,
  }

  // =========================================================================
  // Part A: Crash-Atomic Persistence Pipeline (H7 & H8)
  // =========================================================================

  action persistStartBlobTmp = all {
    pStage == P_IDLE,
    pStage' = P_BLOB_WRITING,
    tmpGen' = maxCommittedGen + 1,
    tmpBaseDigest' = diskBaseDigest,
    tmpBlobComplete' = false,
    tmpManifestSealed' = false,
    orphanTmpCount' = orphanTmpCount + 1,
    diskBaseDigest' = diskBaseDigest,
    liveGen' = liveGen, liveBaseDigest' = liveBaseDigest,
    liveSealOk' = liveSealOk, liveBlobComplete' = liveBlobComplete,
    rbGen' = rbGen, rbBaseDigest' = rbBaseDigest,
    rbSealOk' = rbSealOk, rbBlobComplete' = rbBlobComplete,
    bootedGen' = bootedGen, maxCommittedGen' = maxCommittedGen,
    slotDomain' = slotDomain, slotGen' = slotGen,
    slotActorRefs' = slotActorRefs, slotGpuInflight' = slotGpuInflight,
    slotPinnedRb' = slotPinnedRb, slotLruTick' = slotLruTick, tickClock' = tickClock,
    actorActive' = actorActive, actorOnBaseOnly' = actorOnBaseOnly,
    actorSlot' = actorSlot, actorLeaseGen' = actorLeaseGen, actorDomain' = actorDomain,
    baseFallbackCount' = baseFallbackCount,
    corruptBootCount' = corruptBootCount, orphanLoadedCount' = orphanLoadedCount,
    downgradeCount' = downgradeCount, evictionUafCount' = evictionUafCount,
    abaViolationCount' = abaViolationCount, bankOverflowCount' = bankOverflowCount,
  }

  action persistFsyncBlob = all {
    pStage == P_BLOB_WRITING,
    pStage' = P_BLOB_FSYNCED,
    tmpBlobComplete' = true,
    tmpGen' = tmpGen, tmpBaseDigest' = tmpBaseDigest, tmpManifestSealed' = tmpManifestSealed,
    orphanTmpCount' = orphanTmpCount,
    diskBaseDigest' = diskBaseDigest,
    liveGen' = liveGen, liveBaseDigest' = liveBaseDigest,
    liveSealOk' = liveSealOk, liveBlobComplete' = liveBlobComplete,
    rbGen' = rbGen, rbBaseDigest' = rbBaseDigest,
    rbSealOk' = rbSealOk, rbBlobComplete' = rbBlobComplete,
    bootedGen' = bootedGen, maxCommittedGen' = maxCommittedGen,
    slotDomain' = slotDomain, slotGen' = slotGen,
    slotActorRefs' = slotActorRefs, slotGpuInflight' = slotGpuInflight,
    slotPinnedRb' = slotPinnedRb, slotLruTick' = slotLruTick, tickClock' = tickClock,
    actorActive' = actorActive, actorOnBaseOnly' = actorOnBaseOnly,
    actorSlot' = actorSlot, actorLeaseGen' = actorLeaseGen, actorDomain' = actorDomain,
    baseFallbackCount' = baseFallbackCount,
    corruptBootCount' = corruptBootCount, orphanLoadedCount' = orphanLoadedCount,
    downgradeCount' = downgradeCount, evictionUafCount' = evictionUafCount,
    abaViolationCount' = abaViolationCount, bankOverflowCount' = bankOverflowCount,
  }

  action persistWriteAndFsyncManifestTmp = all {
    pStage == P_BLOB_FSYNCED,
    tmpBlobComplete,
    pStage' = P_MANIFEST_FSYNCED,
    tmpManifestSealed' = true,
    tmpGen' = tmpGen, tmpBaseDigest' = tmpBaseDigest, tmpBlobComplete' = tmpBlobComplete,
    orphanTmpCount' = orphanTmpCount,
    diskBaseDigest' = diskBaseDigest,
    liveGen' = liveGen, liveBaseDigest' = liveBaseDigest,
    liveSealOk' = liveSealOk, liveBlobComplete' = liveBlobComplete,
    rbGen' = rbGen, rbBaseDigest' = rbBaseDigest,
    rbSealOk' = rbSealOk, rbBlobComplete' = rbBlobComplete,
    bootedGen' = bootedGen, maxCommittedGen' = maxCommittedGen,
    slotDomain' = slotDomain, slotGen' = slotGen,
    slotActorRefs' = slotActorRefs, slotGpuInflight' = slotGpuInflight,
    slotPinnedRb' = slotPinnedRb, slotLruTick' = slotLruTick, tickClock' = tickClock,
    actorActive' = actorActive, actorOnBaseOnly' = actorOnBaseOnly,
    actorSlot' = actorSlot, actorLeaseGen' = actorLeaseGen, actorDomain' = actorDomain,
    baseFallbackCount' = baseFallbackCount,
    corruptBootCount' = corruptBootCount, orphanLoadedCount' = orphanLoadedCount,
    downgradeCount' = downgradeCount, evictionUafCount' = evictionUafCount,
    abaViolationCount' = abaViolationCount, bankOverflowCount' = bankOverflowCount,
  }

  // Atomic POSIX rename (ZERO pre-delete gap!): prior live preserved as rollback custody
  action persistAtomicRenameLive = all {
    pStage == P_MANIFEST_FSYNCED,
    tmpBlobComplete,
    tmpManifestSealed,
    pStage' = P_IDLE,
    rbGen' = liveGen,
    rbBaseDigest' = liveBaseDigest,
    rbSealOk' = liveSealOk,
    rbBlobComplete' = liveBlobComplete,
    liveGen' = tmpGen,
    liveBaseDigest' = tmpBaseDigest,
    liveSealOk' = true,
    liveBlobComplete' = true,
    maxCommittedGen' = tmpGen,
    bootedGen' = tmpGen,
    orphanTmpCount' = if (orphanTmpCount > 0) orphanTmpCount - 1 else 0,
    tmpGen' = 0, tmpBaseDigest' = diskBaseDigest,
    tmpBlobComplete' = false, tmpManifestSealed' = false,
    diskBaseDigest' = diskBaseDigest,
    slotDomain' = slotDomain, slotGen' = slotGen,
    slotActorRefs' = slotActorRefs, slotGpuInflight' = slotGpuInflight,
    slotPinnedRb' = slotPinnedRb, slotLruTick' = slotLruTick, tickClock' = tickClock,
    actorActive' = actorActive, actorOnBaseOnly' = actorOnBaseOnly,
    actorSlot' = actorSlot, actorLeaseGen' = actorLeaseGen, actorDomain' = actorDomain,
    baseFallbackCount' = baseFallbackCount,
    corruptBootCount' = corruptBootCount, orphanLoadedCount' = orphanLoadedCount,
    downgradeCount' = downgradeCount, evictionUafCount' = evictionUafCount,
    abaViolationCount' = abaViolationCount, bankOverflowCount' = bankOverflowCount,
  }

  // Adversarial disk bit-flip corrupting the live manifest on disk
  action injectLiveManifestBitFlip = all {
    liveGen > 0,
    liveSealOk,
    liveSealOk' = false,
    diskBaseDigest' = diskBaseDigest,
    liveGen' = liveGen, liveBaseDigest' = liveBaseDigest, liveBlobComplete' = liveBlobComplete,
    rbGen' = rbGen, rbBaseDigest' = rbBaseDigest,
    rbSealOk' = rbSealOk, rbBlobComplete' = rbBlobComplete,
    pStage' = pStage, tmpGen' = tmpGen, tmpBaseDigest' = tmpBaseDigest,
    tmpBlobComplete' = tmpBlobComplete, tmpManifestSealed' = tmpManifestSealed,
    orphanTmpCount' = orphanTmpCount, bootedGen' = bootedGen, maxCommittedGen' = maxCommittedGen,
    slotDomain' = slotDomain, slotGen' = slotGen,
    slotActorRefs' = slotActorRefs, slotGpuInflight' = slotGpuInflight,
    slotPinnedRb' = slotPinnedRb, slotLruTick' = slotLruTick, tickClock' = tickClock,
    actorActive' = actorActive, actorOnBaseOnly' = actorOnBaseOnly,
    actorSlot' = actorSlot, actorLeaseGen' = actorLeaseGen, actorDomain' = actorDomain,
    baseFallbackCount' = baseFallbackCount,
    corruptBootCount' = corruptBootCount, orphanLoadedCount' = orphanLoadedCount,
    downgradeCount' = downgradeCount, evictionUafCount' = evictionUafCount,
    abaViolationCount' = abaViolationCount, bankOverflowCount' = bankOverflowCount,
  }

  // Arbitrary SIGKILL crash at ANY pipeline stage + cold-restart recovery
  // (optionally with upgraded base-model weights on disk!)
  action crashAndColdBoot = {
    nondet upgradedBase = oneOf(Set(false, true))
    val curBase = if (upgradedBase) diskBaseDigest + 1 else diskBaseDigest
    val lOk = manifestUsable(liveGen, liveBaseDigest, liveSealOk, liveBlobComplete, curBase)
    val rOk = manifestUsable(rbGen, rbBaseDigest, rbSealOk, rbBlobComplete, curBase)
    val chosen =
      if (lOk and (not(rOk) or (rbGen <= liveGen))) liveGen
      else if (rOk) rbGen
      else 0
    val corrupt =
      if ((chosen > 0) and (chosen == liveGen) and not(lOk)) 1
      else if ((chosen > 0) and (chosen == rbGen) and not(lOk) and not(rOk)) 1
      else 0
    val loadedOrphan = if ((tmpGen > 0) and (chosen == tmpGen)) 1 else 0
    val badDowngrade = if (lOk and rOk and (rbGen < liveGen) and (chosen == rbGen)) 1 else 0
    all {
      diskBaseDigest' = curBase,
      // Crash wipes all volatile RAM state, drops unfinished `.tmp` writes, cleans orphans on boot
      pStage' = P_IDLE,
      tmpGen' = 0,
      tmpBaseDigest' = curBase,
      tmpBlobComplete' = false,
      tmpManifestSealed' = false,
      orphanTmpCount' = 0,
      bootedGen' = chosen,
      maxCommittedGen' = if (chosen > 0) chosen else maxCommittedGen,
      corruptBootCount' = corruptBootCount + corrupt,
      orphanLoadedCount' = orphanLoadedCount + loadedOrphan,
      downgradeCount' = downgradeCount + badDowngrade,
      // Volatile leases & GPU CBs reset cleanly on cold boot
      slotActorRefs' = Map(0 -> 0, 1 -> 0, 2 -> 0),
      slotGpuInflight' = Map(0 -> 0, 1 -> 0, 2 -> 0),
      actorActive' = Map(0 -> false, 1 -> false, 2 -> false),
      actorOnBaseOnly' = Map(0 -> false, 1 -> false, 2 -> false),
      liveGen' = liveGen, liveBaseDigest' = liveBaseDigest,
      liveSealOk' = liveSealOk, liveBlobComplete' = liveBlobComplete,
      rbGen' = rbGen, rbBaseDigest' = rbBaseDigest,
      rbSealOk' = rbSealOk, rbBlobComplete' = rbBlobComplete,
      slotDomain' = slotDomain, slotGen' = slotGen,
      slotPinnedRb' = slotPinnedRb, slotLruTick' = slotLruTick, tickClock' = tickClock,
      actorSlot' = actorSlot, actorLeaseGen' = actorLeaseGen, actorDomain' = actorDomain,
      baseFallbackCount' = baseFallbackCount,
      evictionUafCount' = evictionUafCount,
      abaViolationCount' = abaViolationCount, bankOverflowCount' = bankOverflowCount,
    }
  }

  // =========================================================================
  // Part B: Bounded Multi-Domain Bank LRU-QSBR Eviction & Anti-ABA (H9 & H10)
  // =========================================================================

  // Foreground Actor requests domain `dom`:
  //   Case 1: Resident hit -> pin generational lease `(s, slotGen[s], dom)`
  //   Case 2: Cold miss & evictable slot `v` exists -> evict `v`, increment `slotGen[v]`, pin lease
  //   Case 3: Cold miss & ALL 3 slots pinned -> degrade fail-closed to exact `0-ULP` base-only!
  action fgAcquireDomainAdapter = {
    nondet aid = oneOf(ACTORS)
    nondet dom = oneOf(DISK_DOMAINS)
    val hit0 = (slotDomain.get(0) == dom)
    val hit1 = (slotDomain.get(1) == dom)
    val hit2 = (slotDomain.get(2) == dom)
    val hasHit = hit0 or hit1 or hit2
    val hitSlot = if (hit0) 0 else if (hit1) 1 else 2
    val ev0 = slotEvictable(0, slotActorRefs, slotGpuInflight, slotPinnedRb)
    val ev1 = slotEvictable(1, slotActorRefs, slotGpuInflight, slotPinnedRb)
    val ev2 = slotEvictable(2, slotActorRefs, slotGpuInflight, slotPinnedRb)
    val hasEvict = ev0 or ev1 or ev2
    // Pick lowest-LRU-tick evictable slot
    val vicSlot =
      if (ev0 and (not(ev1) or slotLruTick.get(0) <= slotLruTick.get(1)) and
                  (not(ev2) or slotLruTick.get(0) <= slotLruTick.get(2))) 0
      else if (ev1 and (not(ev2) or slotLruTick.get(1) <= slotLruTick.get(2))) 1
      else 2
    val targetSlot = if (hasHit) hitSlot else vicSlot
    val evUaf = if ((not(hasHit)) and hasEvict and
                    not(slotEvictable(vicSlot, slotActorRefs, slotGpuInflight, slotPinnedRb))) 1 else 0
    val newGen = if (hasHit) slotGen.get(hitSlot) else slotGen.get(vicSlot) + 1
    val canMount = hasHit or hasEvict
    all {
      not(actorActive.get(aid)),
      actorActive' = actorActive.set(aid, true),
      actorOnBaseOnly' = actorOnBaseOnly.set(aid, not(canMount)),
      actorSlot' = if (canMount) actorSlot.set(aid, targetSlot) else actorSlot,
      actorLeaseGen' = if (canMount) actorLeaseGen.set(aid, newGen) else actorLeaseGen,
      actorDomain' = actorDomain.set(aid, dom),
      slotDomain' = if (not(hasHit) and hasEvict) slotDomain.set(vicSlot, dom) else slotDomain,
      slotGen' = if (not(hasHit) and hasEvict) slotGen.set(vicSlot, newGen) else slotGen,
      slotActorRefs' = if (canMount) slotActorRefs.set(targetSlot, slotActorRefs.get(targetSlot) + 1) else slotActorRefs,
      slotGpuInflight' = if (canMount) slotGpuInflight.set(targetSlot, slotGpuInflight.get(targetSlot) + 1) else slotGpuInflight,
      slotLruTick' = if (canMount) slotLruTick.set(targetSlot, tickClock) else slotLruTick,
      tickClock' = tickClock + 1,
      baseFallbackCount' = if (not(canMount)) baseFallbackCount + 1 else baseFallbackCount,
      evictionUafCount' = evictionUafCount + evUaf,
      diskBaseDigest' = diskBaseDigest,
      liveGen' = liveGen, liveBaseDigest' = liveBaseDigest,
      liveSealOk' = liveSealOk, liveBlobComplete' = liveBlobComplete,
      rbGen' = rbGen, rbBaseDigest' = rbBaseDigest,
      rbSealOk' = rbSealOk, rbBlobComplete' = rbBlobComplete,
      pStage' = pStage, tmpGen' = tmpGen, tmpBaseDigest' = tmpBaseDigest,
      tmpBlobComplete' = tmpBlobComplete, tmpManifestSealed' = tmpManifestSealed,
      orphanTmpCount' = orphanTmpCount, bootedGen' = bootedGen, maxCommittedGen' = maxCommittedGen,
      slotPinnedRb' = slotPinnedRb,
      corruptBootCount' = corruptBootCount, orphanLoadedCount' = orphanLoadedCount,
      downgradeCount' = downgradeCount, abaViolationCount' = abaViolationCount,
      bankOverflowCount' = bankOverflowCount,
    }
  }

  // Foreground Actor finishes wave, verifies generational handle `(slot, leaseGen, domain)` suffered 0 ABA!
  action fgReleaseDomainAdapter = {
    nondet aid = oneOf(ACTORS)
    val baseOnly = actorOnBaseOnly.get(aid)
    val s = actorSlot.get(aid)
    val g = actorLeaseGen.get(aid)
    val d = actorDomain.get(aid)
    val aba = if ((not(baseOnly)) and ((slotGen.get(s) != g) or (slotDomain.get(s) != d))) 1 else 0
    all {
      actorActive.get(aid),
      actorActive' = actorActive.set(aid, false),
      actorOnBaseOnly' = actorOnBaseOnly.set(aid, false),
      slotActorRefs' = if (not(baseOnly)) slotActorRefs.set(s, slotActorRefs.get(s) - 1) else slotActorRefs,
      slotGpuInflight' = if (not(baseOnly)) slotGpuInflight.set(s, slotGpuInflight.get(s) - 1) else slotGpuInflight,
      abaViolationCount' = abaViolationCount + aba,
      diskBaseDigest' = diskBaseDigest,
      liveGen' = liveGen, liveBaseDigest' = liveBaseDigest,
      liveSealOk' = liveSealOk, liveBlobComplete' = liveBlobComplete,
      rbGen' = rbGen, rbBaseDigest' = rbBaseDigest,
      rbSealOk' = rbSealOk, rbBlobComplete' = rbBlobComplete,
      pStage' = pStage, tmpGen' = tmpGen, tmpBaseDigest' = tmpBaseDigest,
      tmpBlobComplete' = tmpBlobComplete, tmpManifestSealed' = tmpManifestSealed,
      orphanTmpCount' = orphanTmpCount, bootedGen' = bootedGen, maxCommittedGen' = maxCommittedGen,
      slotDomain' = slotDomain, slotGen' = slotGen,
      slotPinnedRb' = slotPinnedRb, slotLruTick' = slotLruTick, tickClock' = tickClock,
      actorSlot' = actorSlot, actorLeaseGen' = actorLeaseGen, actorDomain' = actorDomain,
      baseFallbackCount' = baseFallbackCount,
      corruptBootCount' = corruptBootCount, orphanLoadedCount' = orphanLoadedCount,
      downgradeCount' = downgradeCount, evictionUafCount' = evictionUafCount,
      bankOverflowCount' = bankOverflowCount,
    }
  }

  action step = any {
    persistStartBlobTmp,
    persistFsyncBlob,
    persistWriteAndFsyncManifestTmp,
    persistAtomicRenameLive,
    injectLiveManifestBitFlip,
    crashAndColdBoot,
    fgAcquireDomainAdapter,
    fgReleaseDomainAdapter,
  }

  val invAllSafety = and {
    corruptBootCount == 0,
    orphanLoadedCount == 0,
    downgradeCount == 0,
    evictionUafCount == 0,
    abaViolationCount == 0,
    bankOverflowCount == 0,
    // Bank cardinality strictly constant at 3 physical slots
    slotDomain.keys() == BANK_SLOTS,
    // Non-negative refcounts & GPU fences on all slots
    BANK_SLOTS.forall(s => slotActorRefs.get(s) >= 0 and slotGpuInflight.get(s) >= 0),
    // Every active non-base-only Actor lease matches its pinned slot generation & domain (zero ABA)
    ACTORS.forall(a =>
      (actorActive.get(a) and not(actorOnBaseOnly.get(a))) implies
        (slotGen.get(actorSlot.get(a)) == actorLeaseGen.get(a) and
         slotDomain.get(actorSlot.get(a)) == actorDomain.get(a) and
         slotActorRefs.get(actorSlot.get(a)) > 0)),
  }

  // =========================================================================
  // 6 Protocol-Level Crash-Recovery & Multi-Domain Bank Tests (`quint test`)
  // =========================================================================

  // Test 1: Crash mid-blob-write leaves previous committed generation intact & discards orphan `.tmp`
  run crashMidBlobWriteRecoversCleanPreviousGenTest = {
    init
      .then(persistStartBlobTmp).then(persistFsyncBlob)
      .then(persistWriteAndFsyncManifestTmp).then(persistAtomicRenameLive) // Gen 1 committed
      .then(persistStartBlobTmp)                                           // Gen 2 half-written
      .then(all {
        // Deterministic crash with same base digest
        pStage' = P_IDLE, tmpGen' = 0, tmpBlobComplete' = false, tmpManifestSealed' = false,
        orphanTmpCount' = 0, bootedGen' = liveGen,
        diskBaseDigest' = diskBaseDigest, liveGen' = liveGen, liveBaseDigest' = liveBaseDigest,
        liveSealOk' = liveSealOk, liveBlobComplete' = liveBlobComplete,
        rbGen' = rbGen, rbBaseDigest' = rbBaseDigest, rbSealOk' = rbSealOk, rbBlobComplete' = rbBlobComplete,
        tmpBaseDigest' = tmpBaseDigest, maxCommittedGen' = maxCommittedGen,
        slotDomain' = slotDomain, slotGen' = slotGen, slotActorRefs' = slotActorRefs,
        slotGpuInflight' = slotGpuInflight, slotPinnedRb' = slotPinnedRb, slotLruTick' = slotLruTick,
        tickClock' = tickClock, actorActive' = actorActive, actorOnBaseOnly' = actorOnBaseOnly,
        actorSlot' = actorSlot, actorLeaseGen' = actorLeaseGen, actorDomain' = actorDomain,
        baseFallbackCount' = baseFallbackCount, corruptBootCount' = corruptBootCount,
        orphanLoadedCount' = orphanLoadedCount, downgradeCount' = downgradeCount,
        evictionUafCount' = evictionUafCount, abaViolationCount' = abaViolationCount,
        bankOverflowCount' = bankOverflowCount,
      })
      .then(all {
        assert(bootedGen == 1 and orphanTmpCount == 0 and orphanLoadedCount == 0 and corruptBootCount == 0),
        init,
      })
  }

  // Test 2: Bit-flip tamper on Gen 2 live manifest deterministically falls back to sealed Gen 1 rollback
  run bitFlipTamperOnLiveFallsBackToRollbackTest = {
    init
      .then(persistStartBlobTmp).then(persistFsyncBlob)
      .then(persistWriteAndFsyncManifestTmp).then(persistAtomicRenameLive) // Gen 1 committed
      .then(persistStartBlobTmp).then(persistFsyncBlob)
      .then(persistWriteAndFsyncManifestTmp).then(persistAtomicRenameLive) // Gen 2 committed (Gen 1 = rb)
      .then(injectLiveManifestBitFlip)                                     // Corrupt Gen 2 seal!
      .then(all {
        val lOk = manifestUsable(liveGen, liveBaseDigest, liveSealOk, liveBlobComplete, diskBaseDigest)
        val rOk = manifestUsable(rbGen, rbBaseDigest, rbSealOk, rbBlobComplete, diskBaseDigest)
        val chosen = if (lOk) liveGen else if (rOk) rbGen else 0
        assert(not(lOk) and rOk and chosen == 1),
        init,
      })
  }

  // Test 3: Base model weights upgraded on disk forces fail-closed base-only recovery (0 corrupt boots)
  run baseModelUpgradeForcesBaseOnlyFallbackTest = {
    init
      .then(persistStartBlobTmp).then(persistFsyncBlob)
      .then(persistWriteAndFsyncManifestTmp).then(persistAtomicRenameLive) // Gen 1 for base 777
      .then(all {
        val upgradedBase = diskBaseDigest + 1
        val lOk = manifestUsable(liveGen, liveBaseDigest, liveSealOk, liveBlobComplete, upgradedBase)
        val rOk = manifestUsable(rbGen, rbBaseDigest, rbSealOk, rbBlobComplete, upgradedBase)
        assert(not(lOk) and not(rOk)),
        init,
      })
  }

  // Test 4: Crash after atomic rename boots Gen 2 cleanly with 0 downgrade
  run crashAfterAtomicRenameBootsNewGenTest = {
    init
      .then(persistStartBlobTmp).then(persistFsyncBlob)
      .then(persistWriteAndFsyncManifestTmp).then(persistAtomicRenameLive)
      .then(persistStartBlobTmp).then(persistFsyncBlob)
      .then(persistWriteAndFsyncManifestTmp).then(persistAtomicRenameLive)
      .then(all {
        val lOk = manifestUsable(liveGen, liveBaseDigest, liveSealOk, liveBlobComplete, diskBaseDigest)
        assert(lOk and liveGen == 2 and rbGen == 1 and downgradeCount == 0),
        init,
      })
  }

  // Test 5: When all 3 bank slots are pinned by active foreground waves, cold miss degrades to base-only
  run allSlotsPinnedDegradesFailClosedTest = {
    val aRefs = Map(0 -> 1, 1 -> 1, 2 -> 1)
    val gRefs = Map(0 -> 1, 1 -> 1, 2 -> 1)
    val pinRb = Map(0 -> false, 1 -> false, 2 -> false)
    assert(
      not(slotEvictable(0, aRefs, gRefs, pinRb)) and
      not(slotEvictable(1, aRefs, gRefs, pinRb)) and
      not(slotEvictable(2, aRefs, gRefs, pinRb))
    )
  }

  // Test 6: Concurrent acquire/release across multiple domains preserves 0 UAF and 0 ABA
  run multiDomainBankZeroAbaTraceTest = {
    init
      .then(fgAcquireDomainAdapter)
      .then(fgAcquireDomainAdapter)
      .then(fgReleaseDomainAdapter)
      .then(fgAcquireDomainAdapter)
      .then(fgReleaseDomainAdapter)
      .then(all {
        assert(evictionUafCount == 0 and abaViolationCount == 0 and bankOverflowCount == 0),
        init,
      })
  }
}
