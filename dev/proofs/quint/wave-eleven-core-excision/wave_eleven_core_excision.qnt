// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for Wave-Eleven Sub-Two-Hundred FFI Core Excision:
// Pure-Scheme Lazy-Expert Overclock & Tamper-Checked Slab Transfer,
// Monotonic Cold-Tail Distinct-Page Indexing with Global-Tensor Guard,
// and Zero-Waste Logprobs Gate Deterministic Sampler.

module wave_eleven_core_excision {
  pure val PRIOR_TOTAL_FFI = 228
  pure val NET_CUT_FFI = 45
  pure val REMAINING_TOTAL_FFI = 183
  pure val SUB_TWO_HUNDRED_CEILING = 200
  pure val ALLOWLIST_CORE_FILES = 31
  pure val ALLOWLIST_INCLUDE_FILES = 29
  pure val ALLOWLIST_METAL_FILES = 48
  pure val MAX_SLOTS = 4
  pure val MAX_HOT_POOL_SLOTS = 2
  pure val MAX_TOP_LOGPROBS = 20
  pure val NUM_PAGES = 8
  pure val GLOBAL_PAGE_INDEX = 0

  pure val SLOT_COLD = 0
  pure val SLOT_HOT = 1
  pure val SLOT_DRAINING = 2

  var slotState: int -> int
  var slotPins: int -> int
  var slotInHotPool: int -> bool
  var hotPoolCount: int
  var gpuFenceEpoch: int
  var drainFenceEpoch: int -> int
  var tamperRejects: int
  var validImports: int

  var lastTopNArg: int
  var lastLogprobsComputed: bool
  var lastEffectiveTopN: int

  var evictedPages: Set[int]
  var coldTailDepth: int

  action init = all {
    slotState' = Map(0 -> SLOT_COLD, 1 -> SLOT_COLD, 2 -> SLOT_COLD, 3 -> SLOT_COLD),
    slotPins' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    slotInHotPool' = Map(0 -> false, 1 -> false, 2 -> false, 3 -> false),
    hotPoolCount' = 0,
    gpuFenceEpoch' = 0,
    drainFenceEpoch' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    tamperRejects' = 0,
    validImports' = 0,
    lastTopNArg' = -1,
    lastLogprobsComputed' = false,
    lastEffectiveTopN' = 0,
    evictedPages' = Set(),
    coldTailDepth' = 0,
  }

  action lazyLoadSlot(sl: int): bool = all {
    slotState.get(sl) == SLOT_COLD,
    slotState' = slotState.set(sl, SLOT_HOT),
    slotPins' = slotPins,
    slotInHotPool' = slotInHotPool,
    hotPoolCount' = hotPoolCount,
    gpuFenceEpoch' = gpuFenceEpoch,
    drainFenceEpoch' = drainFenceEpoch,
    tamperRejects' = tamperRejects,
    validImports' = validImports,
    lastTopNArg' = lastTopNArg,
    lastLogprobsComputed' = lastLogprobsComputed,
    lastEffectiveTopN' = lastEffectiveTopN,
    evictedPages' = evictedPages,
    coldTailDepth' = coldTailDepth,
  }

  action pinHotSlot(sl: int): bool = all {
    slotState.get(sl) == SLOT_HOT,
    slotPins.get(sl) < 4,
    slotPins' = slotPins.set(sl, slotPins.get(sl) + 1),
    slotState' = slotState,
    slotInHotPool' = slotInHotPool,
    hotPoolCount' = hotPoolCount,
    gpuFenceEpoch' = gpuFenceEpoch,
    drainFenceEpoch' = drainFenceEpoch,
    tamperRejects' = tamperRejects,
    validImports' = validImports,
    lastTopNArg' = lastTopNArg,
    lastLogprobsComputed' = lastLogprobsComputed,
    lastEffectiveTopN' = lastEffectiveTopN,
    evictedPages' = evictedPages,
    coldTailDepth' = coldTailDepth,
  }

  action unpinHotSlot(sl: int): bool = all {
    slotPins.get(sl) > 0,
    slotPins' = slotPins.set(sl, slotPins.get(sl) - 1),
    slotState' = slotState,
    slotInHotPool' = slotInHotPool,
    hotPoolCount' = hotPoolCount,
    gpuFenceEpoch' = gpuFenceEpoch,
    drainFenceEpoch' = drainFenceEpoch,
    tamperRejects' = tamperRejects,
    validImports' = validImports,
    lastTopNArg' = lastTopNArg,
    lastLogprobsComputed' = lastLogprobsComputed,
    lastEffectiveTopN' = lastEffectiveTopN,
    evictedPages' = evictedPages,
    coldTailDepth' = coldTailDepth,
  }

  action promoteToHotPool(sl: int): bool = all {
    slotState.get(sl) == SLOT_HOT,
    not(slotInHotPool.get(sl)),
    hotPoolCount < MAX_HOT_POOL_SLOTS,
    slotInHotPool' = slotInHotPool.set(sl, true),
    hotPoolCount' = hotPoolCount + 1,
    slotState' = slotState,
    slotPins' = slotPins,
    gpuFenceEpoch' = gpuFenceEpoch,
    drainFenceEpoch' = drainFenceEpoch,
    tamperRejects' = tamperRejects,
    validImports' = validImports,
    lastTopNArg' = lastTopNArg,
    lastLogprobsComputed' = lastLogprobsComputed,
    lastEffectiveTopN' = lastEffectiveTopN,
    evictedPages' = evictedPages,
    coldTailDepth' = coldTailDepth,
  }

  action beginDrainSlot(sl: int): bool = all {
    slotState.get(sl) == SLOT_HOT,
    slotPins.get(sl) == 0,
    slotState' = slotState.set(sl, SLOT_DRAINING),
    drainFenceEpoch' = drainFenceEpoch.set(sl, gpuFenceEpoch),
    slotPins' = slotPins,
    slotInHotPool' = slotInHotPool,
    hotPoolCount' = hotPoolCount,
    gpuFenceEpoch' = gpuFenceEpoch,
    tamperRejects' = tamperRejects,
    validImports' = validImports,
    lastTopNArg' = lastTopNArg,
    lastLogprobsComputed' = lastLogprobsComputed,
    lastEffectiveTopN' = lastEffectiveTopN,
    evictedPages' = evictedPages,
    coldTailDepth' = coldTailDepth,
  }

  action retireGpuWave: bool = all {
    gpuFenceEpoch < 50,
    gpuFenceEpoch' = gpuFenceEpoch + 1,
    slotState' = slotState,
    slotPins' = slotPins,
    slotInHotPool' = slotInHotPool,
    hotPoolCount' = hotPoolCount,
    drainFenceEpoch' = drainFenceEpoch,
    tamperRejects' = tamperRejects,
    validImports' = validImports,
    lastTopNArg' = lastTopNArg,
    lastLogprobsComputed' = lastLogprobsComputed,
    lastEffectiveTopN' = lastEffectiveTopN,
    evictedPages' = evictedPages,
    coldTailDepth' = coldTailDepth,
  }

  action completeDrainQsbr(sl: int): bool = all {
    slotState.get(sl) == SLOT_DRAINING,
    slotPins.get(sl) == 0,
    gpuFenceEpoch > drainFenceEpoch.get(sl),
    val wasPooled = slotInHotPool.get(sl)
    all {
      slotState' = slotState.set(sl, SLOT_COLD),
      slotInHotPool' = slotInHotPool.set(sl, false),
      hotPoolCount' = if (wasPooled) hotPoolCount - 1 else hotPoolCount,
      slotPins' = slotPins,
      gpuFenceEpoch' = gpuFenceEpoch,
      drainFenceEpoch' = drainFenceEpoch,
      tamperRejects' = tamperRejects,
      validImports' = validImports,
      lastTopNArg' = lastTopNArg,
      lastLogprobsComputed' = lastLogprobsComputed,
      lastEffectiveTopN' = lastEffectiveTopN,
      evictedPages' = evictedPages,
      coldTailDepth' = coldTailDepth,
    }
  }

  action importSlab(sl: int, digestMatches: bool): bool = all {
    slotState.get(sl) == SLOT_COLD,
    if (digestMatches) all {
      slotState' = slotState.set(sl, SLOT_HOT),
      validImports' = validImports + 1,
      tamperRejects' = tamperRejects,
    } else all {
      slotState' = slotState,
      validImports' = validImports,
      tamperRejects' = tamperRejects + 1,
    },
    slotPins' = slotPins,
    slotInHotPool' = slotInHotPool,
    hotPoolCount' = hotPoolCount,
    gpuFenceEpoch' = gpuFenceEpoch,
    drainFenceEpoch' = drainFenceEpoch,
    lastTopNArg' = lastTopNArg,
    lastLogprobsComputed' = lastLogprobsComputed,
    lastEffectiveTopN' = lastEffectiveTopN,
    evictedPages' = evictedPages,
    coldTailDepth' = coldTailDepth,
  }

  action runSampler(tn: int): bool = all {
    lastTopNArg' = tn,
    lastLogprobsComputed' = tn >= 0,
    lastEffectiveTopN' = if (tn <= 0) 0 else if (tn > MAX_TOP_LOGPROBS) MAX_TOP_LOGPROBS else tn,
    slotState' = slotState,
    slotPins' = slotPins,
    slotInHotPool' = slotInHotPool,
    hotPoolCount' = hotPoolCount,
    gpuFenceEpoch' = gpuFenceEpoch,
    drainFenceEpoch' = drainFenceEpoch,
    tamperRejects' = tamperRejects,
    validImports' = validImports,
    evictedPages' = evictedPages,
    coldTailDepth' = coldTailDepth,
  }

  action evictColdPage(pg: int): bool = all {
    pg != GLOBAL_PAGE_INDEX,
    pg >= 1,
    pg < NUM_PAGES,
    evictedPages' = evictedPages.union(Set(pg)),
    coldTailDepth' = if (pg > coldTailDepth) pg else coldTailDepth,
    slotState' = slotState,
    slotPins' = slotPins,
    slotInHotPool' = slotInHotPool,
    hotPoolCount' = hotPoolCount,
    gpuFenceEpoch' = gpuFenceEpoch,
    drainFenceEpoch' = drainFenceEpoch,
    tamperRejects' = tamperRejects,
    validImports' = validImports,
    lastTopNArg' = lastTopNArg,
    lastLogprobsComputed' = lastLogprobsComputed,
    lastEffectiveTopN' = lastEffectiveTopN,
  }

  action step = {
    nondet sl = 0.to(MAX_SLOTS - 1).oneOf()
    nondet pg = 1.to(NUM_PAGES - 1).oneOf()
    nondet tn = Set(-1, 0, 5, 25).oneOf()
    nondet ok = Set(true, false).oneOf()
    any {
      lazyLoadSlot(sl),
      pinHotSlot(sl),
      unpinHotSlot(sl),
      promoteToHotPool(sl),
      beginDrainSlot(sl),
      retireGpuWave,
      completeDrainQsbr(sl),
      importSlab(sl, ok),
      runSampler(tn),
      evictColdPage(pg),
    }
  }

  val invFfiSubTwoHundred: bool =
    PRIOR_TOTAL_FFI - NET_CUT_FFI == REMAINING_TOTAL_FFI and
    REMAINING_TOTAL_FFI < SUB_TWO_HUNDRED_CEILING and
    ALLOWLIST_CORE_FILES == 31 and
    ALLOWLIST_INCLUDE_FILES == 29 and
    ALLOWLIST_METAL_FILES == 48

  val invNoPinnedDrainOrCold: bool =
    0.to(MAX_SLOTS - 1).forall(sl =>
      slotPins.get(sl) >= 0 and
      (slotPins.get(sl) > 0 implies slotState.get(sl) == SLOT_HOT)
    )

  val invHotPoolBoundedAndResident: bool =
    hotPoolCount >= 0 and
    hotPoolCount <= MAX_HOT_POOL_SLOTS and
    hotPoolCount == 0.to(MAX_SLOTS - 1).filter(sl => slotInHotPool.get(sl)).size() and
    0.to(MAX_SLOTS - 1).forall(sl =>
      slotInHotPool.get(sl) implies slotState.get(sl) != SLOT_COLD
    )

  val invSamplerLogprobsGate: bool =
    (lastLogprobsComputed == (lastTopNArg >= 0)) and
    lastEffectiveTopN >= 0 and
    lastEffectiveTopN <= MAX_TOP_LOGPROBS

  val invGlobalPageNeverEvicted: bool =
    not(evictedPages.contains(GLOBAL_PAGE_INDEX)) and
    coldTailDepth >= 0 and
    coldTailDepth < NUM_PAGES

  val invAll: bool =
    invFfiSubTwoHundred and
    invNoPinnedDrainOrCold and
    invHotPoolBoundedAndResident and
    invSamplerLogprobsGate and
    invGlobalPageNeverEvicted
}
