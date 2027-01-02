// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Specification for Cold-Boot Artifact Caching, Metal Zero-Copy Mmap
// Chunking, Lazy MSL Slicing, and Turn-1 Non-Blocking Arena Upgrades.
//
// Directly encodes and refutes the 4 live Apple Silicon Turn-1 latency & stall
// root causes:
//   1. Monolithic 16 GiB MTLBuffer + F_RDAHEAD=0 GPU page-fault storm (`>1M majflt`)
//   2. Eager Metal compilation of ~74 KiB `base_msl` (threshold 131072 > 73948)
//   3. Corrupt / stale `.kbpe` or `.msl` persistent disk cache admission
//   4. Synchronous 2.25 GB Q4GPU arena pack blocking Turn 1 + background prefetch
//      I/O contention during an active chat turn.

module cold_boot_and_mmap_prefill_spec {

  pure val MIN_CHUNK_MB: int = 64
  pure val MAX_CHUNK_MB: int = 256
  pure val LAZY_MSL_THRESHOLD: int = 16384
  pure val CACHE_MAGIC: int = 1262637125   // #x4B425045 ("KBPE")
  pure val CACHE_VERSION: int = 1
  pure val PREFETCH_GUARD_MB: int = 512

  pure def planChunkMb(fileMb: int, availMb: int): int =
    if (fileMb <= 0) 0
    else if (fileMb <= MIN_CHUNK_MB) fileMb
    else if (availMb < 8192) MIN_CHUNK_MB
    else if (availMb < 12288) 128
    else if (fileMb < MAX_CHUNK_MB) fileMb
    else MAX_CHUNK_MB

  pure def readaheadEnabled(fileMb: int): bool =
    fileMb > 0

  pure def shouldLazySlice(srcBytes: int): bool =
    srcBytes > LAZY_MSL_THRESHOLD

  pure def cacheEntryAdmissible(
    magic: int, version: int,
    srcSize: int, srcMtime: int,
    storedSize: int, storedMtime: int,
    storedCksum: int, computedCksum: int,
    digestMatch: bool
  ): bool =
    magic == CACHE_MAGIC and
    version == CACHE_VERSION and
    srcSize > 0 and
    srcMtime >= 0 and
    storedSize == srcSize and
    storedMtime == srcMtime and
    storedCksum == computedCksum and
    digestMatch

  pure def allowSyncArenaPack(
    isWarm: bool, activeTurns: int, availMb: int, packMb: int, floorMb: int
  ): bool =
    isWarm and
    activeTurns == 0 and
    packMb > 0 and
    floorMb >= 0 and
    availMb >= (2 * packMb + floorMb)

  pure def bgPrefetchShouldYield(activeTurns: int, availMb: int, floorMb: int): bool =
    activeTurns > 0 or availMb <= (if (floorMb > 0) floorMb else 0) + PREFETCH_GUARD_MB

  // Observable state variables (mirrored 1:1 by ITF conformance oracle)
  var mmapSeq: int
  var lastFileMb: int
  var lastAvailMb: int
  var lastChunkMb: int
  var lastReadahead: bool

  var mslSeq: int
  var lastSrcBytes: int
  var lastLazySliced: bool

  var cacheSeq: int
  var lastMagic: int
  var lastVersion: int
  var lastSrcSize: int
  var lastSrcMtime: int
  var lastStoredSize: int
  var lastStoredMtime: int
  var lastStoredCksum: int
  var lastComputedCksum: int
  var lastDigestMatch: bool
  var lastCacheAdmitted: bool

  var packSeq: int
  var activeTurns: int
  var lastIsWarm: bool
  var lastPackMb: int
  var lastFloorMb: int
  var lastPackAllowed: bool

  var yieldSeq: int
  var lastYielded: bool

  // Safety & liveness witness counters
  var faultStormCount: int
  var eagerBaseMslCount: int
  var corruptCacheHits: int
  var turn1SyncPackStalls: int
  var bgIoContentionCount: int
  var safeChunkPlans: int
  var cacheHits: int
  var cacheRejects: int
  var warmPacks: int
  var cleanYields: int

  action init = all {
    mmapSeq' = 0,
    lastFileMb' = 0,
    lastAvailMb' = 16384,
    lastChunkMb' = 0,
    lastReadahead' = false,

    mslSeq' = 0,
    lastSrcBytes' = 0,
    lastLazySliced' = false,

    cacheSeq' = 0,
    lastMagic' = CACHE_MAGIC,
    lastVersion' = CACHE_VERSION,
    lastSrcSize' = 0,
    lastSrcMtime' = 0,
    lastStoredSize' = 0,
    lastStoredMtime' = 0,
    lastStoredCksum' = 0,
    lastComputedCksum' = 0,
    lastDigestMatch' = false,
    lastCacheAdmitted' = false,

    packSeq' = 0,
    activeTurns' = 0,
    lastIsWarm' = false,
    lastPackMb' = 0,
    lastFloorMb' = 8192,
    lastPackAllowed' = false,

    yieldSeq' = 0,
    lastYielded' = false,

    faultStormCount' = 0,
    eagerBaseMslCount' = 0,
    corruptCacheHits' = 0,
    turn1SyncPackStalls' = 0,
    bgIoContentionCount' = 0,
    safeChunkPlans' = 0,
    cacheHits' = 0,
    cacheRejects' = 0,
    warmPacks' = 0,
    cleanYields' = 0,
  }

  action planMetalMmap = {
    nondet fileMb = oneOf(Set(0, 32, 64, 2400, 16200, 20000))
    nondet availMb = oneOf(Set(6144, 10240, 12797, 17069))
    val chunk = planChunkMb(fileMb, availMb)
    val rda = readaheadEnabled(fileMb)
    val storm = fileMb > 0 and (chunk > MAX_CHUNK_MB or not(rda))
    all {
      mmapSeq' = mmapSeq + 1,
      lastFileMb' = fileMb,
      lastAvailMb' = availMb,
      lastChunkMb' = chunk,
      lastReadahead' = rda,
      faultStormCount' = faultStormCount + (if (storm) 1 else 0),
      safeChunkPlans' = safeChunkPlans + (if (fileMb >= 8192 and chunk <= MAX_CHUNK_MB and rda) 1 else 0),
      mslSeq' = mslSeq, lastSrcBytes' = lastSrcBytes, lastLazySliced' = lastLazySliced,
      cacheSeq' = cacheSeq, lastMagic' = lastMagic, lastVersion' = lastVersion,
      lastSrcSize' = lastSrcSize, lastSrcMtime' = lastSrcMtime,
      lastStoredSize' = lastStoredSize, lastStoredMtime' = lastStoredMtime,
      lastStoredCksum' = lastStoredCksum, lastComputedCksum' = lastComputedCksum,
      lastDigestMatch' = lastDigestMatch, lastCacheAdmitted' = lastCacheAdmitted,
      packSeq' = packSeq, activeTurns' = activeTurns, lastIsWarm' = lastIsWarm,
      lastPackMb' = lastPackMb, lastFloorMb' = lastFloorMb, lastPackAllowed' = lastPackAllowed,
      yieldSeq' = yieldSeq, lastYielded' = lastYielded,
      eagerBaseMslCount' = eagerBaseMslCount, corruptCacheHits' = corruptCacheHits,
      turn1SyncPackStalls' = turn1SyncPackStalls, bgIoContentionCount' = bgIoContentionCount,
      cacheHits' = cacheHits, cacheRejects' = cacheRejects, warmPacks' = warmPacks, cleanYields' = cleanYields,
    }
  }

  action stageMetalMsl = {
    nondet srcBytes = oneOf(Set(4096, 16384, 73948, 3013891))
    val lazy = shouldLazySlice(srcBytes)
    val eagerBaseBug = srcBytes >= 70000 and not(lazy)
    all {
      mslSeq' = mslSeq + 1,
      lastSrcBytes' = srcBytes,
      lastLazySliced' = lazy,
      eagerBaseMslCount' = eagerBaseMslCount + (if (eagerBaseBug) 1 else 0),
      mmapSeq' = mmapSeq, lastFileMb' = lastFileMb, lastAvailMb' = lastAvailMb,
      lastChunkMb' = lastChunkMb, lastReadahead' = lastReadahead,
      cacheSeq' = cacheSeq, lastMagic' = lastMagic, lastVersion' = lastVersion,
      lastSrcSize' = lastSrcSize, lastSrcMtime' = lastSrcMtime,
      lastStoredSize' = lastStoredSize, lastStoredMtime' = lastStoredMtime,
      lastStoredCksum' = lastStoredCksum, lastComputedCksum' = lastComputedCksum,
      lastDigestMatch' = lastDigestMatch, lastCacheAdmitted' = lastCacheAdmitted,
      packSeq' = packSeq, activeTurns' = activeTurns, lastIsWarm' = lastIsWarm,
      lastPackMb' = lastPackMb, lastFloorMb' = lastFloorMb, lastPackAllowed' = lastPackAllowed,
      yieldSeq' = yieldSeq, lastYielded' = lastYielded,
      faultStormCount' = faultStormCount, corruptCacheHits' = corruptCacheHits,
      turn1SyncPackStalls' = turn1SyncPackStalls, bgIoContentionCount' = bgIoContentionCount,
      safeChunkPlans' = safeChunkPlans, cacheHits' = cacheHits, cacheRejects' = cacheRejects,
      warmPacks' = warmPacks, cleanYields' = cleanYields,
    }
  }

  action probeArtifactCache = {
    nondet magic = oneOf(Set(CACHE_MAGIC, 0))
    nondet version = oneOf(Set(CACHE_VERSION, 2))
    nondet srcSize = oneOf(Set(11400000, 3013891))
    nondet srcMtime = oneOf(Set(1000, 1005))
    nondet storedSize = oneOf(Set(11400000, 3013891))
    nondet storedMtime = oneOf(Set(1000, 1005))
    nondet storedCksum = oneOf(Set(777, 999))
    nondet computedCksum = oneOf(Set(777, 999))
    nondet digestMatch = oneOf(Set(true, false))
    val ok = cacheEntryAdmissible(magic, version, srcSize, srcMtime, storedSize, storedMtime, storedCksum, computedCksum, digestMatch)
    val isCorrupt = magic != CACHE_MAGIC or version != CACHE_VERSION or storedSize != srcSize or storedMtime != srcMtime or storedCksum != computedCksum or not(digestMatch)
    all {
      cacheSeq' = cacheSeq + 1,
      lastMagic' = magic,
      lastVersion' = version,
      lastSrcSize' = srcSize,
      lastSrcMtime' = srcMtime,
      lastStoredSize' = storedSize,
      lastStoredMtime' = storedMtime,
      lastStoredCksum' = storedCksum,
      lastComputedCksum' = computedCksum,
      lastDigestMatch' = digestMatch,
      lastCacheAdmitted' = ok,
      corruptCacheHits' = corruptCacheHits + (if (ok and isCorrupt) 1 else 0),
      cacheHits' = cacheHits + (if (ok) 1 else 0),
      cacheRejects' = cacheRejects + (if (not(ok)) 1 else 0),
      mmapSeq' = mmapSeq, lastFileMb' = lastFileMb, lastAvailMb' = lastAvailMb,
      lastChunkMb' = lastChunkMb, lastReadahead' = lastReadahead,
      mslSeq' = mslSeq, lastSrcBytes' = lastSrcBytes, lastLazySliced' = lastLazySliced,
      packSeq' = packSeq, activeTurns' = activeTurns, lastIsWarm' = lastIsWarm,
      lastPackMb' = lastPackMb, lastFloorMb' = lastFloorMb, lastPackAllowed' = lastPackAllowed,
      yieldSeq' = yieldSeq, lastYielded' = lastYielded,
      faultStormCount' = faultStormCount, eagerBaseMslCount' = eagerBaseMslCount,
      turn1SyncPackStalls' = turn1SyncPackStalls, bgIoContentionCount' = bgIoContentionCount,
      safeChunkPlans' = safeChunkPlans, warmPacks' = warmPacks, cleanYields' = cleanYields,
    }
  }

  action decideArenaPack = {
    nondet isWarm = oneOf(Set(true, false))
    nondet turns = oneOf(Set(0, 1))
    nondet availMb = oneOf(Set(7000, 12797, 17069))
    nondet packMb = oneOf(Set(0, 2254))
    val floorMb = 8192
    val allowed = allowSyncArenaPack(isWarm, turns, availMb, packMb, floorMb)
    val turn1Stall = allowed and (not(isWarm) or turns > 0)
    all {
      packSeq' = packSeq + 1,
      activeTurns' = turns,
      lastIsWarm' = isWarm,
      lastAvailMb' = availMb,
      lastPackMb' = packMb,
      lastFloorMb' = floorMb,
      lastPackAllowed' = allowed,
      turn1SyncPackStalls' = turn1SyncPackStalls + (if (turn1Stall) 1 else 0),
      warmPacks' = warmPacks + (if (allowed) 1 else 0),
      mmapSeq' = mmapSeq, lastFileMb' = lastFileMb, lastChunkMb' = lastChunkMb, lastReadahead' = lastReadahead,
      mslSeq' = mslSeq, lastSrcBytes' = lastSrcBytes, lastLazySliced' = lastLazySliced,
      cacheSeq' = cacheSeq, lastMagic' = lastMagic, lastVersion' = lastVersion,
      lastSrcSize' = lastSrcSize, lastSrcMtime' = lastSrcMtime,
      lastStoredSize' = lastStoredSize, lastStoredMtime' = lastStoredMtime,
      lastStoredCksum' = lastStoredCksum, lastComputedCksum' = lastComputedCksum,
      lastDigestMatch' = lastDigestMatch, lastCacheAdmitted' = lastCacheAdmitted,
      yieldSeq' = yieldSeq, lastYielded' = lastYielded,
      faultStormCount' = faultStormCount, eagerBaseMslCount' = eagerBaseMslCount,
      corruptCacheHits' = corruptCacheHits, bgIoContentionCount' = bgIoContentionCount,
      safeChunkPlans' = safeChunkPlans, cacheHits' = cacheHits, cacheRejects' = cacheRejects,
      cleanYields' = cleanYields,
    }
  }

  action checkPrefetchYield = {
    nondet turns = oneOf(Set(0, 1))
    nondet availMb = oneOf(Set(8192, 8704, 12797, 17069))
    val floorMb = 8192
    val yld = bgPrefetchShouldYield(turns, availMb, floorMb)
    val contention = (turns > 0 or availMb <= floorMb + PREFETCH_GUARD_MB) and not(yld)
    all {
      yieldSeq' = yieldSeq + 1,
      activeTurns' = turns,
      lastAvailMb' = availMb,
      lastFloorMb' = floorMb,
      lastYielded' = yld,
      bgIoContentionCount' = bgIoContentionCount + (if (contention) 1 else 0),
      cleanYields' = cleanYields + (if (turns > 0 and yld) 1 else 0),
      mmapSeq' = mmapSeq, lastFileMb' = lastFileMb, lastChunkMb' = lastChunkMb, lastReadahead' = lastReadahead,
      mslSeq' = mslSeq, lastSrcBytes' = lastSrcBytes, lastLazySliced' = lastLazySliced,
      cacheSeq' = cacheSeq, lastMagic' = lastMagic, lastVersion' = lastVersion,
      lastSrcSize' = lastSrcSize, lastSrcMtime' = lastSrcMtime,
      lastStoredSize' = lastStoredSize, lastStoredMtime' = lastStoredMtime,
      lastStoredCksum' = lastStoredCksum, lastComputedCksum' = lastComputedCksum,
      lastDigestMatch' = lastDigestMatch, lastCacheAdmitted' = lastCacheAdmitted,
      packSeq' = packSeq, lastIsWarm' = lastIsWarm, lastPackMb' = lastPackMb, lastPackAllowed' = lastPackAllowed,
      faultStormCount' = faultStormCount, eagerBaseMslCount' = eagerBaseMslCount,
      corruptCacheHits' = corruptCacheHits, turn1SyncPackStalls' = turn1SyncPackStalls,
      safeChunkPlans' = safeChunkPlans, cacheHits' = cacheHits, cacheRejects' = cacheRejects,
      warmPacks' = warmPacks,
    }
  }

  action stepSafe = any {
    planMetalMmap,
    stageMetalMsl,
    probeArtifactCache,
    decideArenaPack,
    checkPrefetchYield,
  }

  action step = stepSafe

  val invAll =
    faultStormCount == 0 and
    eagerBaseMslCount == 0 and
    corruptCacheHits == 0 and
    turn1SyncPackStalls == 0 and
    bgIoContentionCount == 0
}
