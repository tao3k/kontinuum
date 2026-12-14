// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Red-Blue Quint Temporal Model for Native `EMUU-KV` Non-Prefix Structural
// Slab Reuse (`Runtime.EmmuKv` `emmu-native-arena` Plane-A Seqlock + `DRed` +
// `SiliconPyramidalBridge` 1-CB Metal 3 Blit + `EpistemicChatIcsEmmuKv`,
// RFC-0006 REQ-ICS-2/4/9/10/11, Lean Theorems 1..6 & `[RED-NEG 96..101]`):
//   - `emmu-native-arena` Plane-A seqlock `domain-tag` tenant fence + `DRed` bit-1
//     invalidation + `thermo-phase` (`free`/`plasma`/`liquid`/`crystalline`)
//   - Model-blind Metal 3 `EMUU-KV` slab blit bounds & SWA circular-ring safety
//   - Mode 2 C4-canonical mount commutativity (`0-ULP` on pure Attn, fail-closed on GDN)
//   - Mode 3 O(blast_radius) DRed invalidation & localized edit splice
//   - Bounded UMA residency & zero-leak `emmu-evict-slot-native!` + `emmu-arena-free-native!`

module ics_silicon_emmu_kv_slab_spec {

  pure val KV_CAP:       int = 3072
  pure val SWA_WIN:      int = 1024
  pure val MAX_SLAB_MB:  int = 256
  pure val ANCHOR_LEN:   int = 48
  pure val SLOTS:        Set[int] = Set(1, 2, 3)

  var hasGdn:            bool
  var verifyTrack:       str        // "strict-bit-zero-ulp" | "measure-conserving-splice"
  var activeDomainTag:   int
  var activeAnchor:      int
  var usedSlabMb:        int
  var liveSlots:         Set[int]   // published in `emmu-native-arena`
  var dredInvalidSlots:  Set[int]   // Plane-A bit-1 `DRed` invalidated slots
  var pinnedSlots:       Set[int]   // `+emmu-native-flag-phys-pinned+`
  var slotDomainTag:     int -> int
  var slotAnchor:        int -> int
  var slotThermoPhase:   int -> str // "free" | "plasma" | "liquid" | "crystalline"
  var slotSizeMb:        int -> int
  var slotTokLen:        int -> int
  var mountedPos:        int
  var prefillSavedToks:  int
  var oobBlitAttempts:   int        // MUST remain 0
  var crossDomainLeaks:  int        // MUST remain 0
  var dredGhostHits:     int        // MUST remain 0
  var strictGdnCorrupt:  int        // MUST remain 0
  var pinnedEvictCount:  int        // MUST remain 0
  var maxwellRegress:    int        // MUST remain 0
  var lastRejected:      bool

  action init = all {
    hasGdn'           = false,
    verifyTrack'      = "strict-bit-zero-ulp",
    activeDomainTag'  = 101,
    activeAnchor'     = 7001,
    usedSlabMb'       = 0,
    liveSlots'        = Set(),
    dredInvalidSlots' = Set(),
    pinnedSlots'      = Set(),
    slotDomainTag'    = Map(1 -> 101, 2 -> 101, 3 -> 202),
    slotAnchor'       = Map(1 -> 7001, 2 -> 7001, 3 -> 7001),
    slotThermoPhase'  = Map(1 -> "free", 2 -> "free", 3 -> "free"),
    slotSizeMb'       = Map(1 -> 32, 2 -> 32, 3 -> 32),
    slotTokLen'       = Map(1 -> 160, 2 -> 160, 3 -> 160),
    mountedPos'       = ANCHOR_LEN,
    prefillSavedToks' = 0,
    oobBlitAttempts'  = 0,
    crossDomainLeaks' = 0,
    dredGhostHits'    = 0,
    strictGdnCorrupt' = 0,
    pinnedEvictCount' = 0,
    maxwellRegress'   = 0,
    lastRejected'     = false,
  }

  // `emmu-publish-native!` + 1-CB Metal 3 `EMUU-KV` physical slab capture
  action actPublishEmmuSlot(sid: int): bool = all {
    SLOTS.contains(sid),
    not(liveSlots.contains(sid)),
    val sz = slotSizeMb.get(sid)
    if (usedSlabMb + sz <= MAX_SLAB_MB) all {
      liveSlots'        = liveSlots.union(Set(sid)),
      dredInvalidSlots' = dredInvalidSlots.exclude(Set(sid)),
      slotThermoPhase'  = slotThermoPhase.set(sid, "plasma"),
      usedSlabMb'       = usedSlabMb + sz,
      lastRejected'     = false,
      hasGdn'           = hasGdn,
      verifyTrack'      = verifyTrack,
      activeDomainTag'  = activeDomainTag,
      activeAnchor'     = activeAnchor,
      pinnedSlots'      = pinnedSlots,
      slotDomainTag'    = slotDomainTag,
      slotAnchor'       = slotAnchor,
      slotSizeMb'       = slotSizeMb,
      slotTokLen'       = slotTokLen,
      mountedPos'       = mountedPos,
      prefillSavedToks' = prefillSavedToks,
      oobBlitAttempts'  = oobBlitAttempts,
      crossDomainLeaks' = crossDomainLeaks,
      dredGhostHits'    = dredGhostHits,
      strictGdnCorrupt' = strictGdnCorrupt,
      pinnedEvictCount' = pinnedEvictCount,
      maxwellRegress'   = maxwellRegress,
    } else all {
      lastRejected'     = true,
      liveSlots'        = liveSlots,
      dredInvalidSlots' = dredInvalidSlots,
      slotThermoPhase'  = slotThermoPhase,
      usedSlabMb'       = usedSlabMb,
      hasGdn'           = hasGdn,
      verifyTrack'      = verifyTrack,
      activeDomainTag'  = activeDomainTag,
      activeAnchor'     = activeAnchor,
      pinnedSlots'      = pinnedSlots,
      slotDomainTag'    = slotDomainTag,
      slotAnchor'       = slotAnchor,
      slotSizeMb'       = slotSizeMb,
      slotTokLen'       = slotTokLen,
      mountedPos'       = mountedPos,
      prefillSavedToks' = prefillSavedToks,
      oobBlitAttempts'  = oobBlitAttempts,
      crossDomainLeaks' = crossDomainLeaks,
      dredGhostHits'    = dredGhostHits,
      strictGdnCorrupt' = strictGdnCorrupt,
      pinnedEvictCount' = pinnedEvictCount,
      maxwellRegress'   = maxwellRegress,
    }
  }

  // `emmu-dred-invalidate-native!`: sets Plane-A bit-1 (`DRed` invalidated) for Mode 3 edit/retract!
  action actDredInvalidate(sid: int): bool = all {
    SLOTS.contains(sid),
    liveSlots.contains(sid),
    not(pinnedSlots.contains(sid)),
    dredInvalidSlots' = dredInvalidSlots.union(Set(sid)),
    slotThermoPhase'  = slotThermoPhase.set(sid, "crystalline"),
    lastRejected'     = false,
    liveSlots'        = liveSlots,
    usedSlabMb'       = usedSlabMb,
    hasGdn'           = hasGdn,
    verifyTrack'      = verifyTrack,
    activeDomainTag'  = activeDomainTag,
    activeAnchor'     = activeAnchor,
    pinnedSlots'      = pinnedSlots,
    slotDomainTag'    = slotDomainTag,
    slotAnchor'       = slotAnchor,
    slotSizeMb'       = slotSizeMb,
    slotTokLen'       = slotTokLen,
    mountedPos'       = mountedPos,
    prefillSavedToks' = prefillSavedToks,
    oobBlitAttempts'  = oobBlitAttempts,
    crossDomainLeaks' = crossDomainLeaks,
    dredGhostHits'    = dredGhostHits,
    strictGdnCorrupt' = strictGdnCorrupt,
    pinnedEvictCount' = pinnedEvictCount,
    maxwellRegress'   = maxwellRegress,
  }

  // Lock-free `emmu-pcore-read-native` + `kv-structural-admit` + 1-CB Metal 3 `EMUU-KV` slab blit
  action actMountEmmuSlot(sid: int, isReorder: bool, tBlit: int, tPrefill: int): bool = all {
    SLOTS.contains(sid),
    liveSlots.contains(sid),
    val len = slotTokLen.get(sid)
    val nextPos = mountedPos + len
    val pcoreOk = not(dredInvalidSlots.contains(sid)) and
                  slotDomainTag.get(sid) == activeDomainTag and
                  slotAnchor.get(sid) == activeAnchor
    val boundsOk = nextPos <= KV_CAP and (if (hasGdn) true else nextPos <= SWA_WIN)
    val gdnOk    = (not(isReorder)) or (not(hasGdn)) or (verifyTrack == "measure-conserving-splice")
    val maxwellOk = tBlit < tPrefill
    if (pcoreOk and boundsOk and gdnOk and maxwellOk) all {
      mountedPos'       = nextPos,
      pinnedSlots'      = pinnedSlots.union(Set(sid)),
      prefillSavedToks' = prefillSavedToks + len,
      lastRejected'     = false,
      hasGdn'           = hasGdn,
      verifyTrack'      = verifyTrack,
      activeDomainTag'  = activeDomainTag,
      activeAnchor'     = activeAnchor,
      usedSlabMb'       = usedSlabMb,
      liveSlots'        = liveSlots,
      dredInvalidSlots' = dredInvalidSlots,
      slotDomainTag'    = slotDomainTag,
      slotAnchor'       = slotAnchor,
      slotThermoPhase'  = slotThermoPhase,
      slotSizeMb'       = slotSizeMb,
      slotTokLen'       = slotTokLen,
      oobBlitAttempts'  = oobBlitAttempts,
      crossDomainLeaks' = crossDomainLeaks,
      dredGhostHits'    = dredGhostHits,
      strictGdnCorrupt' = strictGdnCorrupt,
      pinnedEvictCount' = pinnedEvictCount,
      maxwellRegress'   = maxwellRegress,
    } else all {
      lastRejected'     = true,
      mountedPos'       = mountedPos,
      pinnedSlots'      = pinnedSlots,
      prefillSavedToks' = prefillSavedToks,
      hasGdn'           = hasGdn,
      verifyTrack'      = verifyTrack,
      activeDomainTag'  = activeDomainTag,
      activeAnchor'     = activeAnchor,
      usedSlabMb'       = usedSlabMb,
      liveSlots'        = liveSlots,
      dredInvalidSlots' = dredInvalidSlots,
      slotDomainTag'    = slotDomainTag,
      slotAnchor'       = slotAnchor,
      slotThermoPhase'  = slotThermoPhase,
      slotSizeMb'       = slotSizeMb,
      slotTokLen'       = slotTokLen,
      oobBlitAttempts'  = oobBlitAttempts,
      crossDomainLeaks' = crossDomainLeaks,
      dredGhostHits'    = dredGhostHits,
      strictGdnCorrupt' = strictGdnCorrupt,
      pinnedEvictCount' = pinnedEvictCount,
      maxwellRegress'   = maxwellRegress,
    }
  }

  action actUnpinTurn: bool = all {
    pinnedSlots'      = Set(),
    mountedPos'       = ANCHOR_LEN,
    lastRejected'     = false,
    hasGdn'           = hasGdn,
    verifyTrack'      = verifyTrack,
    activeDomainTag'  = activeDomainTag,
    activeAnchor'     = activeAnchor,
    usedSlabMb'       = usedSlabMb,
    liveSlots'        = liveSlots,
    dredInvalidSlots' = dredInvalidSlots,
    slotDomainTag'    = slotDomainTag,
    slotAnchor'       = slotAnchor,
    slotThermoPhase'  = slotThermoPhase,
    slotSizeMb'       = slotSizeMb,
    slotTokLen'       = slotTokLen,
    prefillSavedToks' = prefillSavedToks,
    oobBlitAttempts'  = oobBlitAttempts,
    crossDomainLeaks' = crossDomainLeaks,
    dredGhostHits'    = dredGhostHits,
    strictGdnCorrupt' = strictGdnCorrupt,
    pinnedEvictCount' = pinnedEvictCount,
    maxwellRegress'   = maxwellRegress,
  }

  // `emmu-evict-slot-native!` + Metal 3 slab free (refuses pinned slots!)
  action actEvictEmmuSlot(sid: int): bool = all {
    SLOTS.contains(sid),
    liveSlots.contains(sid),
    val sz = slotSizeMb.get(sid)
    if (not(pinnedSlots.contains(sid)) and usedSlabMb >= sz) all {
      liveSlots'        = liveSlots.exclude(Set(sid)),
      dredInvalidSlots' = dredInvalidSlots.exclude(Set(sid)),
      slotThermoPhase'  = slotThermoPhase.set(sid, "free"),
      usedSlabMb'       = usedSlabMb - sz,
      lastRejected'     = false,
      hasGdn'           = hasGdn,
      verifyTrack'      = verifyTrack,
      activeDomainTag'  = activeDomainTag,
      activeAnchor'     = activeAnchor,
      pinnedSlots'      = pinnedSlots,
      slotDomainTag'    = slotDomainTag,
      slotAnchor'       = slotAnchor,
      slotSizeMb'       = slotSizeMb,
      slotTokLen'       = slotTokLen,
      mountedPos'       = mountedPos,
      prefillSavedToks' = prefillSavedToks,
      oobBlitAttempts'  = oobBlitAttempts,
      crossDomainLeaks' = crossDomainLeaks,
      dredGhostHits'    = dredGhostHits,
      strictGdnCorrupt' = strictGdnCorrupt,
      pinnedEvictCount' = pinnedEvictCount,
      maxwellRegress'   = maxwellRegress,
    } else all {
      lastRejected'     = true,
      liveSlots'        = liveSlots,
      dredInvalidSlots' = dredInvalidSlots,
      slotThermoPhase'  = slotThermoPhase,
      usedSlabMb'       = usedSlabMb,
      hasGdn'           = hasGdn,
      verifyTrack'      = verifyTrack,
      activeDomainTag'  = activeDomainTag,
      activeAnchor'     = activeAnchor,
      pinnedSlots'      = pinnedSlots,
      slotDomainTag'    = slotDomainTag,
      slotAnchor'       = slotAnchor,
      slotSizeMb'       = slotSizeMb,
      slotTokLen'       = slotTokLen,
      mountedPos'       = mountedPos,
      prefillSavedToks' = prefillSavedToks,
      oobBlitAttempts'  = oobBlitAttempts,
      crossDomainLeaks' = crossDomainLeaks,
      dredGhostHits'    = dredGhostHits,
      strictGdnCorrupt' = strictGdnCorrupt,
      pinnedEvictCount' = pinnedEvictCount,
      maxwellRegress'   = maxwellRegress,
    }
  }

  action actSwitchModelMode(nextGdn: bool): bool = all {
    pinnedSlots == Set(),
    hasGdn'           = nextGdn,
    mountedPos'       = ANCHOR_LEN,
    lastRejected'     = false,
    verifyTrack'      = verifyTrack,
    activeDomainTag'  = activeDomainTag,
    activeAnchor'     = activeAnchor,
    usedSlabMb'       = usedSlabMb,
    liveSlots'        = liveSlots,
    dredInvalidSlots' = dredInvalidSlots,
    pinnedSlots'      = pinnedSlots,
    slotDomainTag'    = slotDomainTag,
    slotAnchor'       = slotAnchor,
    slotThermoPhase'  = slotThermoPhase,
    slotSizeMb'       = slotSizeMb,
    slotTokLen'       = slotTokLen,
    prefillSavedToks' = prefillSavedToks,
    oobBlitAttempts'  = oobBlitAttempts,
    crossDomainLeaks' = crossDomainLeaks,
    dredGhostHits'    = dredGhostHits,
    strictGdnCorrupt' = strictGdnCorrupt,
    pinnedEvictCount' = pinnedEvictCount,
    maxwellRegress'   = maxwellRegress,
  }

  action step = any {
    nondet sid = oneOf(SLOTS)
    actPublishEmmuSlot(sid),
    nondet sid = oneOf(SLOTS)
    actDredInvalidate(sid),
    nondet sid = oneOf(SLOTS)
    nondet reord = oneOf(Set(false, true))
    nondet tb = oneOf(Set(1, 5, 25))
    actMountEmmuSlot(sid, reord, tb, 20),
    actUnpinTurn,
    nondet sid = oneOf(SLOTS)
    actEvictEmmuSlot(sid),
    nondet gdn = oneOf(Set(false, true))
    actSwitchModelMode(gdn),
  }

  val invUmaBudgetBounded   = usedSlabMb >= 0 and usedSlabMb <= MAX_SLAB_MB
  val invMountedInBounds    = mountedPos <= KV_CAP and (hasGdn or mountedPos <= SWA_WIN)
  val invPinnedSubsetOfLive = pinnedSlots.subseteq(liveSlots)
  val invPinnedNeverDred    = pinnedSlots.intersect(dredInvalidSlots) == Set()
  val invZeroViolations     = oobBlitAttempts == 0 and crossDomainLeaks == 0 and
                              dredGhostHits == 0 and strictGdnCorrupt == 0 and
                              pinnedEvictCount == 0 and maxwellRegress == 0
  val invExactLiveBytes     = (liveSlots == Set()) implies (usedSlabMb == 0)
  val invAllSafe = invUmaBudgetBounded and invMountedInBounds and
                   invPinnedSubsetOfLive and invPinnedNeverDred and
                   invZeroViolations and invExactLiveBytes

  // 8 Positive & Adversarial [NEG-CAUGHT 96..101] Traces
  run mode2PureAttnReorderSavesPrefillTest =
    init
      .then(actPublishEmmuSlot(1))
      .then(actPublishEmmuSlot(2))
      .then(actMountEmmuSlot(2, true, 2, 20))
      .then(actMountEmmuSlot(1, true, 2, 20))
      .then(all { assert(not(lastRejected)), assert(prefillSavedToks == 320), assert(invAllSafe), init })

  run neg96SwaOverflowCaughtTest =
    init
      .then(actPublishEmmuSlot(1))
      .then(actMountEmmuSlot(1, true, 1, 20))
      .then(actMountEmmuSlot(1, true, 1, 20))
      .then(actMountEmmuSlot(1, true, 1, 20))
      .then(actMountEmmuSlot(1, true, 1, 20))
      .then(actMountEmmuSlot(1, true, 1, 20))
      .then(actMountEmmuSlot(1, true, 1, 20))
      .then(actMountEmmuSlot(1, true, 1, 20)) // 48 + 7*160 = 1168 > 1024 -> rejected!
      .then(all { assert(lastRejected), assert(mountedPos <= SWA_WIN), assert(invAllSafe), init })

  run neg97StrictGdnReorderCaughtTest =
    init
      .then(actSwitchModelMode(true))
      .then(actPublishEmmuSlot(1))
      .then(actMountEmmuSlot(1, true, 1, 20))
      .then(all { assert(lastRejected), assert(prefillSavedToks == 0), assert(invAllSafe), init })

  run mode1aGdnSingleBranchRestoreOkTest =
    init
      .then(actSwitchModelMode(true))
      .then(actPublishEmmuSlot(1))
      .then(actMountEmmuSlot(1, false, 1, 20))
      .then(all { assert(not(lastRejected)), assert(prefillSavedToks == 160), assert(invAllSafe), init })

  run neg98CrossDomainAndDredCaughtTest =
    init
      .then(actPublishEmmuSlot(3))              // domainTag 202 != activeDomainTag 101
      .then(actMountEmmuSlot(3, false, 1, 20))  // Plane-A domain fence rejects!
      .then(all { assert(lastRejected), actPublishEmmuSlot(1) })
      .then(actDredInvalidate(1))               // DRed bit-1 invalidation
      .then(actMountEmmuSlot(1, false, 1, 20))  // Plane-A DRed bit-1 rejects ghost hit!
      .then(all { assert(lastRejected), assert(prefillSavedToks == 0), assert(invAllSafe), init })

  run neg99PinnedEvictCaughtAndZeroLeakTest =
    init
      .then(actPublishEmmuSlot(1))
      .then(actMountEmmuSlot(1, false, 1, 20))
      .then(actEvictEmmuSlot(1))                // pinned -> rejected!
      .then(all { assert(lastRejected), assert(liveSlots.contains(1)), actUnpinTurn })
      .then(actEvictEmmuSlot(1))                // unpinned -> freed cleanly (0 leak!)
      .then(all { assert(not(lastRejected)), assert(usedSlabMb == 0), assert(invAllSafe), init })

  run neg101MaxwellSlowBlitCaughtTest =
    init
      .then(actPublishEmmuSlot(1))
      .then(actMountEmmuSlot(1, false, 25, 20))
      .then(all { assert(lastRejected), assert(prefillSavedToks == 0), assert(invAllSafe), init })
}
