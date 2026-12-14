// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsSiliconEmmuKvSlabSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_silicon_emmu_kv_slab_base {
  pure val KV_CAP = 3072
  pure val SWA_WIN = 1024
  pure val MAX_SLAB_MB = 256
  pure val ANCHOR_LEN = 48
  pure val SLOTS = Set(1, 2, 3)

  var hasGdn: bool
  var verifyTrack: str
  var activeDomainTag: int
  var activeAnchor: int
  var usedSlabMb: int
  var liveSlots: Set[int]
  var dredInvalidSlots: Set[int]
  var pinnedSlots: Set[int]
  var slotDomainTag: int -> int
  var slotAnchor: int -> int
  var slotThermoPhase: int -> str
  var slotSizeMb: int -> int
  var slotTokLen: int -> int
  var mountedPos: int
  var prefillSavedToks: int
  var oobBlitAttempts: int
  var crossDomainLeaks: int
  var dredGhostHits: int
  var strictGdnCorrupt: int
  var pinnedEvictCount: int
  var maxwellRegress: int
  var lastRejected: bool

  action init = all {
    hasGdn' = false,
    verifyTrack' = "strict-bit-zero-ulp",
    activeDomainTag' = 101,
    activeAnchor' = 7001,
    usedSlabMb' = 0,
    liveSlots' = Set(),
    dredInvalidSlots' = Set(),
    pinnedSlots' = Set(),
    slotDomainTag' = Map(1 -> 101, 2 -> 101, 3 -> 202),
    slotAnchor' = Map(1 -> 7001, 2 -> 7001, 3 -> 7001),
    slotThermoPhase' = Map(1 -> "free", 2 -> "free", 3 -> "free"),
    slotSizeMb' = Map(1 -> 32, 2 -> 32, 3 -> 32),
    slotTokLen' = Map(1 -> 160, 2 -> 160, 3 -> 160),
    mountedPos' = ANCHOR_LEN,
    prefillSavedToks' = 0,
    oobBlitAttempts' = 0,
    crossDomainLeaks' = 0,
    dredGhostHits' = 0,
    strictGdnCorrupt' = 0,
    pinnedEvictCount' = 0,
    maxwellRegress' = 0,
    lastRejected' = false,
  }

  action actPublishEmmuSlot(sid: int): bool = all {
    SLOTS.contains(sid),
    not(liveSlots.contains(sid)),
    val sz = slotSizeMb.get(sid)
    val admit = ((usedSlabMb + sz) <= MAX_SLAB_MB)
    all {
      liveSlots' = (if (admit) liveSlots.union(Set(sid)) else liveSlots),
      dredInvalidSlots' = (if (admit) dredInvalidSlots.exclude(Set(sid)) else dredInvalidSlots),
      slotThermoPhase' = (if (admit) slotThermoPhase.set(sid, "plasma") else slotThermoPhase),
      usedSlabMb' = (if (admit) (usedSlabMb + sz) else usedSlabMb),
      lastRejected' = not(admit),
      hasGdn' = hasGdn, verifyTrack' = verifyTrack, activeDomainTag' = activeDomainTag, activeAnchor' = activeAnchor,
      pinnedSlots' = pinnedSlots, slotDomainTag' = slotDomainTag, slotAnchor' = slotAnchor, slotSizeMb' = slotSizeMb,
      slotTokLen' = slotTokLen, mountedPos' = mountedPos, prefillSavedToks' = prefillSavedToks, oobBlitAttempts' = oobBlitAttempts,
      crossDomainLeaks' = crossDomainLeaks, dredGhostHits' = dredGhostHits, strictGdnCorrupt' = strictGdnCorrupt, pinnedEvictCount' = pinnedEvictCount,
      maxwellRegress' = maxwellRegress,
    },
  }

  action actDredInvalidate(sid: int): bool = all {
    SLOTS.contains(sid),
    liveSlots.contains(sid),
    not(pinnedSlots.contains(sid)),
    dredInvalidSlots' = dredInvalidSlots.union(Set(sid)),
    slotThermoPhase' = slotThermoPhase.set(sid, "crystalline"),
    lastRejected' = false,
    hasGdn' = hasGdn, verifyTrack' = verifyTrack, activeDomainTag' = activeDomainTag, activeAnchor' = activeAnchor,
    usedSlabMb' = usedSlabMb, liveSlots' = liveSlots, pinnedSlots' = pinnedSlots, slotDomainTag' = slotDomainTag,
    slotAnchor' = slotAnchor, slotSizeMb' = slotSizeMb, slotTokLen' = slotTokLen, mountedPos' = mountedPos,
    prefillSavedToks' = prefillSavedToks, oobBlitAttempts' = oobBlitAttempts, crossDomainLeaks' = crossDomainLeaks, dredGhostHits' = dredGhostHits,
    strictGdnCorrupt' = strictGdnCorrupt, pinnedEvictCount' = pinnedEvictCount, maxwellRegress' = maxwellRegress,
  }

  action actMountEmmuSlot(sid: int, isReorder: bool, tBlit: int, tPrefill: int): bool = all {
    SLOTS.contains(sid),
    liveSlots.contains(sid),
    val len = slotTokLen.get(sid)
    val nextPos = (mountedPos + len)
    val pcoreOk = and {
    not(dredInvalidSlots.contains(sid)),
    (slotDomainTag.get(sid) == activeDomainTag),
    (slotAnchor.get(sid) == activeAnchor)
  }
    val boundsOk = ((nextPos <= KV_CAP) and (if (hasGdn) true else (nextPos <= SWA_WIN)))
    val gdnOk = ((not(isReorder) or not(hasGdn)) or (verifyTrack == "measure-conserving-splice"))
    val maxwellOk = (tBlit < tPrefill)
    val admit = and {
    pcoreOk,
    boundsOk,
    gdnOk,
    maxwellOk
  }
    all {
      mountedPos' = (if (admit) nextPos else mountedPos),
      pinnedSlots' = (if (admit) pinnedSlots.union(Set(sid)) else pinnedSlots),
      prefillSavedToks' = (if (admit) (prefillSavedToks + len) else prefillSavedToks),
      lastRejected' = not(admit),
      hasGdn' = hasGdn, verifyTrack' = verifyTrack, activeDomainTag' = activeDomainTag, activeAnchor' = activeAnchor,
      usedSlabMb' = usedSlabMb, liveSlots' = liveSlots, dredInvalidSlots' = dredInvalidSlots, slotDomainTag' = slotDomainTag,
      slotAnchor' = slotAnchor, slotThermoPhase' = slotThermoPhase, slotSizeMb' = slotSizeMb, slotTokLen' = slotTokLen,
      oobBlitAttempts' = oobBlitAttempts, crossDomainLeaks' = crossDomainLeaks, dredGhostHits' = dredGhostHits, strictGdnCorrupt' = strictGdnCorrupt,
      pinnedEvictCount' = pinnedEvictCount, maxwellRegress' = maxwellRegress,
    },
  }

  action actUnpinTurn: bool = all {
    pinnedSlots' = Set(),
    mountedPos' = ANCHOR_LEN,
    lastRejected' = false,
    hasGdn' = hasGdn, verifyTrack' = verifyTrack, activeDomainTag' = activeDomainTag, activeAnchor' = activeAnchor,
    usedSlabMb' = usedSlabMb, liveSlots' = liveSlots, dredInvalidSlots' = dredInvalidSlots, slotDomainTag' = slotDomainTag,
    slotAnchor' = slotAnchor, slotThermoPhase' = slotThermoPhase, slotSizeMb' = slotSizeMb, slotTokLen' = slotTokLen,
    prefillSavedToks' = prefillSavedToks, oobBlitAttempts' = oobBlitAttempts, crossDomainLeaks' = crossDomainLeaks, dredGhostHits' = dredGhostHits,
    strictGdnCorrupt' = strictGdnCorrupt, pinnedEvictCount' = pinnedEvictCount, maxwellRegress' = maxwellRegress,
  }

  action actEvictEmmuSlot(sid: int): bool = all {
    SLOTS.contains(sid),
    liveSlots.contains(sid),
    val sz = slotSizeMb.get(sid)
    val canEvict = (not(pinnedSlots.contains(sid)) and (usedSlabMb >= sz))
    all {
      liveSlots' = (if (canEvict) liveSlots.exclude(Set(sid)) else liveSlots),
      dredInvalidSlots' = (if (canEvict) dredInvalidSlots.exclude(Set(sid)) else dredInvalidSlots),
      slotThermoPhase' = (if (canEvict) slotThermoPhase.set(sid, "free") else slotThermoPhase),
      usedSlabMb' = (if (canEvict) (usedSlabMb - sz) else usedSlabMb),
      lastRejected' = not(canEvict),
      hasGdn' = hasGdn, verifyTrack' = verifyTrack, activeDomainTag' = activeDomainTag, activeAnchor' = activeAnchor,
      pinnedSlots' = pinnedSlots, slotDomainTag' = slotDomainTag, slotAnchor' = slotAnchor, slotSizeMb' = slotSizeMb,
      slotTokLen' = slotTokLen, mountedPos' = mountedPos, prefillSavedToks' = prefillSavedToks, oobBlitAttempts' = oobBlitAttempts,
      crossDomainLeaks' = crossDomainLeaks, dredGhostHits' = dredGhostHits, strictGdnCorrupt' = strictGdnCorrupt, pinnedEvictCount' = pinnedEvictCount,
      maxwellRegress' = maxwellRegress,
    },
  }

  action actSwitchModelMode(nextGdn: bool): bool = all {
    (pinnedSlots == Set()),
    hasGdn' = nextGdn,
    mountedPos' = ANCHOR_LEN,
    lastRejected' = false,
    verifyTrack' = verifyTrack, activeDomainTag' = activeDomainTag, activeAnchor' = activeAnchor, usedSlabMb' = usedSlabMb,
    liveSlots' = liveSlots, dredInvalidSlots' = dredInvalidSlots, pinnedSlots' = pinnedSlots, slotDomainTag' = slotDomainTag,
    slotAnchor' = slotAnchor, slotThermoPhase' = slotThermoPhase, slotSizeMb' = slotSizeMb, slotTokLen' = slotTokLen,
    prefillSavedToks' = prefillSavedToks, oobBlitAttempts' = oobBlitAttempts, crossDomainLeaks' = crossDomainLeaks, dredGhostHits' = dredGhostHits,
    strictGdnCorrupt' = strictGdnCorrupt, pinnedEvictCount' = pinnedEvictCount, maxwellRegress' = maxwellRegress,
  }

  action baseStep = any {
    {
      nondet sid = oneOf(SLOTS)
      actPublishEmmuSlot(sid)
    },
    {
      nondet sid = oneOf(SLOTS)
      actDredInvalidate(sid)
    },
    {
      nondet sid = oneOf(SLOTS)
      nondet isReorder = oneOf(Set(false, true))
      nondet tBlit = oneOf(Set(1, 5, 25))
      actMountEmmuSlot(sid, isReorder, tBlit, 20)
    },
    actUnpinTurn,
    {
      nondet sid = oneOf(SLOTS)
      actEvictEmmuSlot(sid)
    },
    {
      nondet nextGdn = oneOf(Set(false, true))
      actSwitchModelMode(nextGdn)
    },
  }

  val invUmaBudgetBounded = ((usedSlabMb >= 0) and (usedSlabMb <= MAX_SLAB_MB))
  val invMountedInBounds = ((mountedPos <= KV_CAP) and (hasGdn or (mountedPos <= SWA_WIN)))
  val invPinnedSubsetOfLive = pinnedSlots.subseteq(liveSlots)
  val invPinnedNeverDred = (pinnedSlots.intersect(dredInvalidSlots) == Set())
  val invZeroViolations = and {
    (oobBlitAttempts == 0),
    (crossDomainLeaks == 0),
    (dredGhostHits == 0),
    (strictGdnCorrupt == 0),
    (pinnedEvictCount == 0),
    (maxwellRegress == 0)
  }
  val invExactLiveBytes = ((liveSlots == Set()) implies (usedSlabMb == 0))

  val invAll = all {
    invUmaBudgetBounded,
    invMountedInBounds,
    invPinnedSubsetOfLive,
    invPinnedNeverDred,
    invZeroViolations,
    invExactLiveBytes,
  }
}

module ics_silicon_emmu_kv_slab_spec {
  import ics_silicon_emmu_kv_slab_base.*

  action step = baseStep

  run mode2PureAttnReorderSavesPrefillTest =
    init
      .then(actPublishEmmuSlot(1))
      .then(actPublishEmmuSlot(2))
      .then(actMountEmmuSlot(2, true, 2, 20))
      .then(actMountEmmuSlot(1, true, 2, 20))
      .expect(and {
    not(lastRejected),
    (prefillSavedToks == 320),
    invAll
  })

  run neg96SwaOverflowCaughtTest =
    init
      .then(actPublishEmmuSlot(1))
      .then(7.reps(_ => actMountEmmuSlot(1, true, 1, 20)))
      .expect(and {
    lastRejected,
    (mountedPos <= SWA_WIN),
    invAll
  })

  run neg97StrictGdnReorderCaughtTest =
    init
      .then(actSwitchModelMode(true))
      .then(actPublishEmmuSlot(1))
      .then(actMountEmmuSlot(1, true, 1, 20))
      .expect(and {
    lastRejected,
    (prefillSavedToks == 0),
    invAll
  })

  run mode1aGdnSingleBranchRestoreOkTest =
    init
      .then(actSwitchModelMode(true))
      .then(actPublishEmmuSlot(1))
      .then(actMountEmmuSlot(1, false, 1, 20))
      .expect(and {
    not(lastRejected),
    (prefillSavedToks == 160),
    invAll
  })

  run neg98CrossDomainAndDredCaughtTest =
    init
      .then(actPublishEmmuSlot(3))
      .then(actMountEmmuSlot(3, false, 1, 20))
      .expect(lastRejected)
      .then(actPublishEmmuSlot(1))
      .then(actDredInvalidate(1))
      .then(actMountEmmuSlot(1, false, 1, 20))
      .expect(and {
    lastRejected,
    (prefillSavedToks == 0),
    invAll
  })

  run neg99PinnedEvictCaughtAndZeroLeakTest =
    init
      .then(actPublishEmmuSlot(1))
      .then(actMountEmmuSlot(1, false, 1, 20))
      .then(actEvictEmmuSlot(1))
      .expect((lastRejected and liveSlots.contains(1)))
      .then(actUnpinTurn)
      .then(actEvictEmmuSlot(1))
      .expect(and {
    not(lastRejected),
    (usedSlabMb == 0),
    invAll
  })

  run neg101MaxwellSlowBlitCaughtTest =
    init
      .then(actPublishEmmuSlot(1))
      .then(actMountEmmuSlot(1, false, 25, 20))
      .expect(and {
    lastRejected,
    (prefillSavedToks == 0),
    invAll
  })
}

module neg1_evict_pinned_slab {
  import ics_silicon_emmu_kv_slab_base.*

  action buggyEvictPinned(sid: int): bool = all {
    pinnedSlots.contains(sid),
    liveSlots' = liveSlots.exclude(Set(sid)),
    pinnedEvictCount' = (pinnedEvictCount + 1),
    hasGdn' = hasGdn, verifyTrack' = verifyTrack, activeDomainTag' = activeDomainTag, activeAnchor' = activeAnchor,
    usedSlabMb' = usedSlabMb, dredInvalidSlots' = dredInvalidSlots, pinnedSlots' = pinnedSlots, slotDomainTag' = slotDomainTag,
    slotAnchor' = slotAnchor, slotThermoPhase' = slotThermoPhase, slotSizeMb' = slotSizeMb, slotTokLen' = slotTokLen,
    mountedPos' = mountedPos, prefillSavedToks' = prefillSavedToks, oobBlitAttempts' = oobBlitAttempts, crossDomainLeaks' = crossDomainLeaks,
    dredGhostHits' = dredGhostHits, strictGdnCorrupt' = strictGdnCorrupt, maxwellRegress' = maxwellRegress, lastRejected' = lastRejected,
  }

  action step = any {
    baseStep,
    {
      nondet sid = oneOf(SLOTS)
      buggyEvictPinned(sid)
    },
  }
}

module neg2_dred_invalidate_pinned {
  import ics_silicon_emmu_kv_slab_base.*

  action actDredInvalidate__mut(sid: int): bool = all {
    SLOTS.contains(sid),
    liveSlots.contains(sid),
    dredInvalidSlots' = dredInvalidSlots.union(Set(sid)),
    slotThermoPhase' = slotThermoPhase.set(sid, "crystalline"),
    lastRejected' = false,
    hasGdn' = hasGdn, verifyTrack' = verifyTrack, activeDomainTag' = activeDomainTag, activeAnchor' = activeAnchor,
    usedSlabMb' = usedSlabMb, liveSlots' = liveSlots, pinnedSlots' = pinnedSlots, slotDomainTag' = slotDomainTag,
    slotAnchor' = slotAnchor, slotSizeMb' = slotSizeMb, slotTokLen' = slotTokLen, mountedPos' = mountedPos,
    prefillSavedToks' = prefillSavedToks, oobBlitAttempts' = oobBlitAttempts, crossDomainLeaks' = crossDomainLeaks, dredGhostHits' = dredGhostHits,
    strictGdnCorrupt' = strictGdnCorrupt, pinnedEvictCount' = pinnedEvictCount, maxwellRegress' = maxwellRegress,
  }

  action step = any {
    {
      nondet sid = oneOf(SLOTS)
      actPublishEmmuSlot(sid)
    },
    {
      nondet sid = oneOf(SLOTS)
      actDredInvalidate__mut(sid)
    },
    {
      nondet sid = oneOf(SLOTS)
      nondet isReorder = oneOf(Set(false, true))
      nondet tBlit = oneOf(Set(1, 5, 25))
      actMountEmmuSlot(sid, isReorder, tBlit, 20)
    },
    actUnpinTurn,
    {
      nondet sid = oneOf(SLOTS)
      actEvictEmmuSlot(sid)
    },
    {
      nondet nextGdn = oneOf(Set(false, true))
      actSwitchModelMode(nextGdn)
    },
  }
}

module neg3_cross_domain_mount {
  import ics_silicon_emmu_kv_slab_base.*

  action buggyCrossDomainMount(sid: int): bool = all {
    liveSlots.contains(sid),
    (slotDomainTag.get(sid) != activeDomainTag),
    crossDomainLeaks' = (crossDomainLeaks + 1),
    hasGdn' = hasGdn, verifyTrack' = verifyTrack, activeDomainTag' = activeDomainTag, activeAnchor' = activeAnchor,
    usedSlabMb' = usedSlabMb, liveSlots' = liveSlots, dredInvalidSlots' = dredInvalidSlots, pinnedSlots' = pinnedSlots,
    slotDomainTag' = slotDomainTag, slotAnchor' = slotAnchor, slotThermoPhase' = slotThermoPhase, slotSizeMb' = slotSizeMb,
    slotTokLen' = slotTokLen, mountedPos' = mountedPos, prefillSavedToks' = prefillSavedToks, oobBlitAttempts' = oobBlitAttempts,
    dredGhostHits' = dredGhostHits, strictGdnCorrupt' = strictGdnCorrupt, pinnedEvictCount' = pinnedEvictCount, maxwellRegress' = maxwellRegress,
    lastRejected' = lastRejected,
  }

  action step = any {
    baseStep,
    {
      nondet sid = oneOf(SLOTS)
      buggyCrossDomainMount(sid)
    },
  }
}

module neg4_swa_overflow_blit {
  import ics_silicon_emmu_kv_slab_base.*

  action buggySwaOverflowMount: bool = all {
    not(hasGdn),
    mountedPos' = (SWA_WIN + 160),
    oobBlitAttempts' = (oobBlitAttempts + 1),
    hasGdn' = hasGdn, verifyTrack' = verifyTrack, activeDomainTag' = activeDomainTag, activeAnchor' = activeAnchor,
    usedSlabMb' = usedSlabMb, liveSlots' = liveSlots, dredInvalidSlots' = dredInvalidSlots, pinnedSlots' = pinnedSlots,
    slotDomainTag' = slotDomainTag, slotAnchor' = slotAnchor, slotThermoPhase' = slotThermoPhase, slotSizeMb' = slotSizeMb,
    slotTokLen' = slotTokLen, prefillSavedToks' = prefillSavedToks, crossDomainLeaks' = crossDomainLeaks, dredGhostHits' = dredGhostHits,
    strictGdnCorrupt' = strictGdnCorrupt, pinnedEvictCount' = pinnedEvictCount, maxwellRegress' = maxwellRegress, lastRejected' = lastRejected,
  }

  action step = any {
    baseStep,
    buggySwaOverflowMount,
  }
}
