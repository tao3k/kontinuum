// -*- Quint -*-
// Formal state-machine model & 5-mutant adversarial suite for:
//   Zero-Alloc Stamped CAC Scratch, Declarative Model-Blind Slot/Tokenizer Registry,
//   and Two-Barrier Deterministic Argmax Coalescer
//   (`dev/proofs/quint/zero_alloc_cac_slot_registry_and_two_barrier_coalescer_spec.qnt`).

module zero_alloc_cac_slot_registry_and_two_barrier_coalescer_spec {
  pure val RING_CAP      = 192
  pure val SCRATCH_SLOTS = 512
  pure val STAMP_WRAP    = 1073741823
  pure val MAX_SLOTS     = 16

  pure def resolveCatalogSlot(explicitSlot: int, slotClass: int, catalogIdx: int): int =
    if (explicitSlot >= 1 and explicitSlot <= MAX_SLOTS) explicitSlot
    else if (slotClass >= 1 and slotClass <= 3) slotClass
    else if (catalogIdx + 1 <= MAX_SLOTS) catalogIdx + 1
    else MAX_SLOTS

  pure def betterCand(g1: int, e1: int, g2: int, e2: int): { g: int, e: int } =
    if (g1 > g2) { g: g1, e: e1 }
    else if (g2 > g1) { g: g2, e: e2 }
    else if (e1 <= e2) { g: g1, e: e1 }
    else { g: g2, e: e2 }

  pure def twoStageArgmax(c0: { g: int, e: int }, c1: { g: int, e: int },
                          c2: { g: int, e: int }, c3: { g: int, e: int }): { g: int, e: int } = {
    val p0 = betterCand(c0.g, c0.e, c2.g, c2.e)
    val p1 = betterCand(c1.g, c1.e, c3.g, c3.e)
    betterCand(p0.g, p0.e, p1.g, p1.e)
  }

  pure def treeArgmax(c0: { g: int, e: int }, c1: { g: int, e: int },
                      c2: { g: int, e: int }, c3: { g: int, e: int }): { g: int, e: int } = {
    val l = betterCand(c0.g, c0.e, c1.g, c1.e)
    val r = betterCand(c2.g, c2.e, c3.g, c3.e)
    betterCand(l.g, l.e, r.g, r.e)
  }

  var scratchSlots: int
  var ringLen: int
  var curStamp: int
  var maxStoredStamp: int
  var cachedRingLen: int
  var cacheValid: bool
  var explicitSlotCfg: int
  var slotClassCfg: int
  var catalogIdxCfg: int
  var resolvedSlot: int
  var phase3Barriers: int
  var argmaxParity: bool

  action init = all {
    scratchSlots' = SCRATCH_SLOTS,
    ringLen' = 0,
    curStamp' = 1,
    maxStoredStamp' = 0,
    cachedRingLen' = -1,
    cacheValid' = true,
    explicitSlotCfg' = 0,
    slotClassCfg' = 1,
    catalogIdxCfg' = 0,
    resolvedSlot' = 1,
    phase3Barriers' = 2,
    argmaxParity' = true,
  }

  action stepSystem = {
    nondet addToks = oneOf(Set(0, 1, 2, 4, 8))
    nondet nearWrap = oneOf(Set(false, true))
    nondet expSlot = oneOf(Set(0, 1, 2, 3, 4))
    nondet sClass = oneOf(Set(0, 1, 2, 3))
    nondet cIdx = oneOf(Set(0, 1, 2, 5))
    nondet g0 = oneOf(Set(0, 5, 10))
    nondet g1 = oneOf(Set(0, 5, 10))
    nondet g2 = oneOf(Set(0, 5, 10))
    nondet g3 = oneOf(Set(0, 5, 10))
    val nextLen = if (ringLen + addToks > 4096) 0 else ringLen + addToks
    val baseStamp = if (nearWrap) STAMP_WRAP else curStamp
    val wrapped = baseStamp >= STAMP_WRAP
    val nxtStamp = if (wrapped) 1 else baseStamp + 1
    val nxtMaxStored = if (wrapped) 0 else baseStamp
    val hit = (cachedRingLen > 0) and (cachedRingLen == nextLen)
    val r2 = twoStageArgmax({ g: g0, e: 1 }, { g: g1, e: 2 }, { g: g2, e: 3 }, { g: g3, e: 4 })
    val rt = treeArgmax({ g: g0, e: 1 }, { g: g1, e: 2 }, { g: g2, e: 3 }, { g: g3, e: 4 })
    all {
      scratchSlots' = SCRATCH_SLOTS,
      ringLen' = nextLen,
      curStamp' = nxtStamp,
      maxStoredStamp' = nxtMaxStored,
      cachedRingLen' = if (nextLen == 0) -1 else nextLen,
      cacheValid' = if (hit) (cachedRingLen == nextLen) else true,
      explicitSlotCfg' = expSlot,
      slotClassCfg' = sClass,
      catalogIdxCfg' = cIdx,
      resolvedSlot' = resolveCatalogSlot(expSlot, sClass, cIdx),
      phase3Barriers' = 2,
      argmaxParity' = (r2 == rt),
    }
  }

  action step = stepSystem

  // === Safety & Equivalence Invariants ===
  val invScratchLoadFactor =
    scratchSlots > RING_CAP and (RING_CAP * 100 <= scratchSlots * 38)

  val invStampFreshness =
    curStamp >= 1 and curStamp <= STAMP_WRAP and maxStoredStamp < curStamp

  val invCacheCoherence =
    cacheValid and (cachedRingLen == -1 or cachedRingLen == ringLen)

  val invSlotRegistryHonorsConfig =
    resolvedSlot >= 1 and resolvedSlot <= MAX_SLOTS and
    ((explicitSlotCfg >= 1 and explicitSlotCfg <= MAX_SLOTS) implies (resolvedSlot == explicitSlotCfg)) and
    ((explicitSlotCfg == 0 and slotClassCfg >= 1 and slotClassCfg <= 3) implies (resolvedSlot == slotClassCfg))

  val invCoalescerParity =
    phase3Barriers == 2 and argmaxParity

  val invAll =
    invScratchLoadFactor and invStampFreshness and invCacheCoherence and
    invSlotRegistryHonorsConfig and invCoalescerParity

  // === 5 Adversarial Mutants ===
  // M1: Undersized scratch table (128 <= 192) -> violates load factor & free-slot termination!
  action stepM1 = all {
    scratchSlots' = 128, ringLen' = 192, curStamp' = 2, maxStoredStamp' = 1,
    cachedRingLen' = 192, cacheValid' = true, explicitSlotCfg' = 0, slotClassCfg' = 1,
    catalogIdxCfg' = 0, resolvedSlot' = 1, phase3Barriers' = 2, argmaxParity' = true,
  }

  // M2: Stamp wraps to 1 without clearing stored stamps -> stale collision!
  action stepM2 = all {
    scratchSlots' = SCRATCH_SLOTS, ringLen' = 64, curStamp' = 1, maxStoredStamp' = STAMP_WRAP,
    cachedRingLen' = 64, cacheValid' = true, explicitSlotCfg' = 0, slotClassCfg' = 1,
    catalogIdxCfg' = 0, resolvedSlot' = 1, phase3Barriers' = 2, argmaxParity' = true,
  }

  // M3: Stale cachedRingLen retained after ringLen advanced!
  action stepM3 = all {
    scratchSlots' = SCRATCH_SLOTS, ringLen' = 80, curStamp' = 3, maxStoredStamp' = 2,
    cachedRingLen' = 64, cacheValid' = false, explicitSlotCfg' = 0, slotClassCfg' = 1,
    catalogIdxCfg' = 0, resolvedSlot' = 1, phase3Barriers' = 2, argmaxParity' = true,
  }

  // M4: Explicit config slot=3 overridden by hardcoded brand heuristic (slot=1)!
  action stepM4 = all {
    scratchSlots' = SCRATCH_SLOTS, ringLen' = 64, curStamp' = 3, maxStoredStamp' = 2,
    cachedRingLen' = 64, cacheValid' = true, explicitSlotCfg' = 3, slotClassCfg' = 1,
    catalogIdxCfg' = 0, resolvedSlot' = 1, phase3Barriers' = 2, argmaxParity' = true,
  }

  // M5: Broken tie-breaking in 2-barrier argmax reduction!
  action stepM5 = all {
    scratchSlots' = SCRATCH_SLOTS, ringLen' = 64, curStamp' = 3, maxStoredStamp' = 2,
    cachedRingLen' = 64, cacheValid' = true, explicitSlotCfg' = 0, slotClassCfg' = 1,
    catalogIdxCfg' = 0, resolvedSlot' = 1, phase3Barriers' = 2, argmaxParity' = false,
  }
}
