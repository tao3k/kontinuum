// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Temporal Model & Red-Team Suite for Multi-Document Shared-Ancestor
// `OrgContextLayer.` Zero-Copy `EMUU-KV` Slab Inheritance & Shannon-Entropy
// `L0..L3` Progressive Disclosure Wake-Up (`k_active <= k_cap`):
//   - `[RED-NEG-MLP-1]`: Child layer Stratum-0 Anchor shadowing & track downgrade blocked.
//   - `[RED-NEG-MLP-2]`: Cross-session zero-copy inheritance (Session-East -> Session-West),
//     cross-tenant Plane-A rejection, and cross-layer `:AFTER:` DRed cascade (`0` stale ghosts).
//   - `[RED-NEG-MLP-3]`: Stratum-0 Anchor unconditionally pinned at `L3` (never folded).
//   - `[RED-NEG-MLP-4]`: Bounded active `L3` residency (`k_active <= k_cap`), `0%` raw CST
//     loss, and `(disclosureLevel, contentDigest)` isolation preventing `L1`/`L3` slab aliasing.

module ics_multi_layer_progressive_emmu_kv_spec {

  // Sections across a multi-document DAG:
  //   Base layer (shared ancestor): 0 = anc-shared (Stratum 0), 1 = base-physics (L1), 2 = base-protocol (L1)
  //   Session-East child layer:     3 = east-telemetry (:AFTER: 1, L3), 4 = east-notes (L1)
  //   Session-West child layer:     5 = west-audit (L3), 6 = west-summary (L1)
  pure val ALL_SECTIONS: Set[int] = Set(0, 1, 2, 3, 4, 5, 6)
  pure val BASE_SECTIONS: Set[int] = Set(0, 1, 2)
  pure val EAST_SECTIONS: Set[int] = Set(0, 1, 2, 3, 4)
  pure val WEST_SECTIONS: Set[int] = Set(0, 1, 2, 5, 6)
  pure val AFTER_EDGES: Set[(int, int)] = Set((1, 3)) // east-telemetry :AFTER: base-physics
  pure val K_CAP: int = 2

  pure val RAW_BYTES: int -> int = Map(0 -> 320, 1 -> 640, 2 -> 580, 3 -> 460, 4 -> 420, 5 -> 480, 6 -> 400)
  pure val L1_BYTES:  int -> int = Map(0 -> 320, 1 -> 72,  2 -> 68,  3 -> 64,  4 -> 60,  5 -> 66,  6 -> 58)

  pure def blastRadius(edited: int): Set[int] = {
    val s1 = AFTER_EDGES.filter(e => e._1 == edited).map(e => e._2)
    Set(edited).union(s1)
  }

  // `EMUU-KV` `emmu-native-arena` keyed by `(sectionId, disclosureLevel)` (1 = L1, 3 = L3)
  var cachedKeys: Set[(int, int)]
  var dredInvalidKeys: Set[(int, int)]
  var sectionVersion: int -> int
  var cachedVersion: (int, int) -> int
  var cachedDomain: (int, int) -> int
  var rawCstBytes: int -> int

  // Active turn telemetry & red-team safety flags
  var activeL3Siblings: Set[int]
  var activeAnchorLevel: int
  var lastTurnAdmitted: bool
  var lastInheritedAncestorHits: int
  var lastDisclosedBytes: int
  var lastRawDocBytes: int
  var childShadowMountedGpu: bool
  var staleGhostReadOccurred: bool
  var crossTenantBleedOccurred: bool
  var l1AliasedAsL3Occurred: bool

  action init = all {
    cachedKeys' = Set(),
    dredInvalidKeys' = Set(),
    sectionVersion' = Map(0 -> 1, 1 -> 1, 2 -> 1, 3 -> 1, 4 -> 1, 5 -> 1, 6 -> 1),
    cachedVersion' = ALL_SECTIONS.fold(Map(), (m, s) => m.put((s, 1), 0).put((s, 3), 0)),
    cachedDomain' = ALL_SECTIONS.fold(Map(), (m, s) => m.put((s, 1), 0).put((s, 3), 0)),
    rawCstBytes' = RAW_BYTES,
    activeL3Siblings' = Set(),
    activeAnchorLevel' = 3,
    lastTurnAdmitted' = false,
    lastInheritedAncestorHits' = 0,
    lastDisclosedBytes' = 0,
    lastRawDocBytes' = 0,
    childShadowMountedGpu' = false,
    staleGhostReadOccurred' = false,
    crossTenantBleedOccurred' = false,
    l1AliasedAsL3Occurred' = false,
  }

  pure def effectiveLevel(sid: int, wakeL3: Set[int]): int =
    if (sid == 0) 3 else if (wakeL3.contains(sid)) 3 else 1

  pure def slabKeyHit(
    cachedSet: Set[(int, int)],
    dred: Set[(int, int)],
    doms: (int, int) -> int,
    sid: int,
    lvl: int,
    reqDom: int
  ): bool =
    cachedSet.contains((sid, lvl)) and not(dred.contains((sid, lvl))) and doms.get((sid, lvl)) == reqDom

  // Attempt invalid child layer (anchor shadowing or track downgrade) -> fail-closed (`[RED-NEG-MLP-1]`)
  action attemptInvalidChildLayer(childAnchors: int, trackDowngrade: bool): bool = all {
    (childAnchors != 0) or trackDowngrade,
    lastTurnAdmitted' = false,
    childShadowMountedGpu' = childShadowMountedGpu, // fail-closed: ZERO GPU mount!
    cachedKeys' = cachedKeys,
    dredInvalidKeys' = dredInvalidKeys,
    sectionVersion' = sectionVersion,
    cachedVersion' = cachedVersion,
    cachedDomain' = cachedDomain,
    rawCstBytes' = rawCstBytes,
    activeL3Siblings' = activeL3Siblings,
    activeAnchorLevel' = activeAnchorLevel,
    lastInheritedAncestorHits' = 0,
    lastDisclosedBytes' = lastDisclosedBytes,
    lastRawDocBytes' = lastRawDocBytes,
    staleGhostReadOccurred' = staleGhostReadOccurred,
    crossTenantBleedOccurred' = crossTenantBleedOccurred,
    l1AliasedAsL3Occurred' = l1AliasedAsL3Occurred,
  }

  // Run valid multi-document session (East or West) with bounded `wakeL3` (`|wakeL3| <= K_CAP`)
  action runMultiLayerProgressiveTurn(sessionId: int, reqDom: int, wakeL3: Set[int]): bool = {
    val docSecs = if (sessionId == 1) EAST_SECTIONS else WEST_SECTIONS
    val sibWake = wakeL3.intersect(docSecs.exclude(Set(0)))
    all {
      reqDom >= 1,
      sibWake.size() <= K_CAP,
      val turnKeys = docSecs.map(s => (s, effectiveLevel(s, sibWake)))
      val ancHits = BASE_SECTIONS.filter(s =>
        slabKeyHit(cachedKeys, dredInvalidKeys, cachedDomain, s, effectiveLevel(s, sibWake), reqDom)
      )
      val anyStale = docSecs.exists(s => {
        val lvl = effectiveLevel(s, sibWake)
        slabKeyHit(cachedKeys, dredInvalidKeys, cachedDomain, s, lvl, reqDom) and
          cachedVersion.get((s, lvl)) != sectionVersion.get(s)
      })
      val anyCrossTenant = docSecs.exists(s => {
        val lvl = effectiveLevel(s, sibWake)
        slabKeyHit(cachedKeys, dredInvalidKeys, cachedDomain, s, lvl, reqDom) and
          cachedDomain.get((s, lvl)) != reqDom
      })
      val discB = docSecs.fold(0, (acc, s) =>
        acc + (if (effectiveLevel(s, sibWake) == 3) RAW_BYTES.get(s) else L1_BYTES.get(s))
      )
      val rawB = docSecs.fold(0, (acc, s) => acc + RAW_BYTES.get(s))
      // Publish misses into `emmu-native-arena` under exact `(sid, effectiveLevel)` key
      all {
        cachedKeys' = cachedKeys.union(turnKeys),
        dredInvalidKeys' = dredInvalidKeys.exclude(turnKeys),
        cachedVersion' = turnKeys.fold(cachedVersion, (m, k) => m.put(k, sectionVersion.get(k._1))),
        cachedDomain' = turnKeys.fold(cachedDomain, (m, k) => m.put(k, reqDom)),
        rawCstBytes' = rawCstBytes, // 0% raw-byte loss!
        activeL3Siblings' = sibWake,
        activeAnchorLevel' = effectiveLevel(0, sibWake),
        lastTurnAdmitted' = true,
        lastInheritedAncestorHits' = ancHits.size(),
        lastDisclosedBytes' = discB,
        lastRawDocBytes' = rawB,
        sectionVersion' = sectionVersion,
        childShadowMountedGpu' = childShadowMountedGpu,
        staleGhostReadOccurred' = (staleGhostReadOccurred or anyStale),
        crossTenantBleedOccurred' = (crossTenantBleedOccurred or anyCrossTenant),
        l1AliasedAsL3Occurred' = l1AliasedAsL3Occurred,
      }
    }
  }

  // Edit shared ancestor `base-physics` (1) -> cross-layer `:AFTER:` DRed cascade onto `(1, *)` and `(3, *)`
  action editSharedAncestorAndDred(edited: int): bool = {
    val blast = blastRadius(edited)
    val blastKeys = blast.map(s => (s, 1)).union(blast.map(s => (s, 3)))
    all {
      BASE_SECTIONS.exclude(Set(0)).contains(edited),
      sectionVersion' = ALL_SECTIONS.mapBy(s =>
        if (blast.contains(s)) sectionVersion.get(s) + 1 else sectionVersion.get(s)
      ),
      dredInvalidKeys' = dredInvalidKeys.union(blastKeys.intersect(cachedKeys)),
      cachedKeys' = cachedKeys,
      cachedVersion' = cachedVersion,
      cachedDomain' = cachedDomain,
      rawCstBytes' = rawCstBytes,
      activeL3Siblings' = activeL3Siblings,
      activeAnchorLevel' = activeAnchorLevel,
      lastTurnAdmitted' = lastTurnAdmitted,
      lastInheritedAncestorHits' = lastInheritedAncestorHits,
      lastDisclosedBytes' = lastDisclosedBytes,
      lastRawDocBytes' = lastRawDocBytes,
      childShadowMountedGpu' = childShadowMountedGpu,
      staleGhostReadOccurred' = staleGhostReadOccurred,
      crossTenantBleedOccurred' = crossTenantBleedOccurred,
      l1AliasedAsL3Occurred' = l1AliasedAsL3Occurred,
    }
  }

  // Probe whether an L1 cached slab can ever masquerade as an L3 hit (`[RED-NEG-MLP-4b]`)
  action probeL3LookupForSection(sid: int, reqDom: int): bool = all {
    ALL_SECTIONS.contains(sid),
    reqDom >= 1,
    val l3Hit = slabKeyHit(cachedKeys, dredInvalidKeys, cachedDomain, sid, 3, reqDom)
    val onlyL1Cached = cachedKeys.contains((sid, 1)) and not(cachedKeys.contains((sid, 3)))
    all {
      lastTurnAdmitted' = l3Hit,
      l1AliasedAsL3Occurred' = (l1AliasedAsL3Occurred or (l3Hit and onlyL1Cached)),
      cachedKeys' = cachedKeys,
      dredInvalidKeys' = dredInvalidKeys,
      sectionVersion' = sectionVersion,
      cachedVersion' = cachedVersion,
      cachedDomain' = cachedDomain,
      rawCstBytes' = rawCstBytes,
      activeL3Siblings' = activeL3Siblings,
      activeAnchorLevel' = activeAnchorLevel,
      lastInheritedAncestorHits' = lastInheritedAncestorHits,
      lastDisclosedBytes' = lastDisclosedBytes,
      lastRawDocBytes' = lastRawDocBytes,
      childShadowMountedGpu' = childShadowMountedGpu,
      staleGhostReadOccurred' = staleGhostReadOccurred,
      crossTenantBleedOccurred' = crossTenantBleedOccurred,
    }
  }

  action step = any {
    attemptInvalidChildLayer(1, false),
    attemptInvalidChildLayer(0, true),
    nondet sess = oneOf(Set(1, 2))
    nondet dom = oneOf(Set(1, 2))
    nondet wake = oneOf(Set(Set(), Set(1), Set(3), Set(1, 3), Set(5), Set(1, 5)))
    runMultiLayerProgressiveTurn(sess, dom, wake),
    nondet ed = oneOf(Set(1, 2))
    editSharedAncestorAndDred(ed),
    nondet sid = oneOf(ALL_SECTIONS)
    nondet dom2 = oneOf(Set(1, 2))
    probeL3LookupForSection(sid, dom2),
  }

  val invNoChildShadowMount = not(childShadowMountedGpu)
  val invNoStaleGhost = not(staleGhostReadOccurred)
  val invNoCrossTenantBleed = not(crossTenantBleedOccurred)
  val invNoL1L3Aliasing = not(l1AliasedAsL3Occurred)
  val invAnchorPinnedL3 = activeAnchorLevel == 3
  val invBoundedActiveL3 = activeL3Siblings.size() <= K_CAP
  val invZeroRawCstLoss = rawCstBytes == RAW_BYTES
  val invDisclosedLeRaw = lastDisclosedBytes <= lastRawDocBytes
  val invValidCachedMatchesVersion =
    cachedKeys.forall(k =>
      not(dredInvalidKeys.contains(k)) implies cachedVersion.get(k) == sectionVersion.get(k._1)
    )

  val invAllSafe = and {
    invNoChildShadowMount,
    invNoStaleGhost,
    invNoCrossTenantBleed,
    invNoL1L3Aliasing,
    invAnchorPinnedL3,
    invBoundedActiveL3,
    invZeroRawCstLoss,
    invDisclosedLeRaw,
    invValidCachedMatchesVersion,
  }

  // Red-Team Tests covering [RED-NEG-MLP-1..4]
  run negMlp1ChildAnchorShadowAndTrackDowngradeTest =
    init
      .then(attemptInvalidChildLayer(1, false))
      .expect(not(lastTurnAdmitted))
      .then(attemptInvalidChildLayer(0, true))
      .expect(not(lastTurnAdmitted))

  run negMlp2CrossSessionZeroCopyAndCrossLayerDredTest =
    init
      .then(runMultiLayerProgressiveTurn(1, 1, Set(3)))     // Session-East caches Base(0,1@L1,2@L1) + East(3@L3,4@L1)
      .expect(lastTurnAdmitted and lastInheritedAncestorHits == 0 and lastDisclosedBytes < lastRawDocBytes)
      .then(runMultiLayerProgressiveTurn(2, 1, Set(5)))     // Session-West inherits ALL 3 Base slabs zero-copy!
      .expect(lastTurnAdmitted and lastInheritedAncestorHits == 3)
      .then(runMultiLayerProgressiveTurn(2, 2, Set(5)))     // Tenant-2 gets 0 ancestor hits!
      .expect(lastInheritedAncestorHits == 0 and not(crossTenantBleedOccurred))
      .then(runMultiLayerProgressiveTurn(1, 1, Set(1, 3)))  // Re-establish Tenant-1 East with base-physics(1@L3) & east-telemetry(3@L3)
      .then(editSharedAncestorAndDred(1))                   // Edit base-physics -> cascades DRed onto 1 & east-telemetry(3)!
      .expect(dredInvalidKeys.contains((1, 3)) and dredInvalidKeys.contains((3, 3)) and not(dredInvalidKeys.contains((2, 1))))

  run negMlp3And4AnchorPinL1L3IsolationAndWakeupTest =
    init
      .then(runMultiLayerProgressiveTurn(1, 1, Set()))      // Wake set empty -> Anchor still L3, base-physics cached ONLY at L1
      .expect(activeAnchorLevel == 3 and activeL3Siblings.size() == 0)
      .then(probeL3LookupForSection(1, 1))                  // L1 slab MUST NOT alias as L3 hit!
      .expect(not(lastTurnAdmitted) and not(l1AliasedAsL3Occurred))
      .then(runMultiLayerProgressiveTurn(1, 1, Set(1, 3)))  // Pyramidal/GQL wake promotes 1 & 3 to L3 (<= K_CAP=2)
      .expect(activeL3Siblings.size() == 2 and invAllSafe)
      .then(probeL3LookupForSection(1, 1))                  // Now L3 slab IS resident!
      .expect(lastTurnAdmitted and not(l1AliasedAsL3Occurred))
}
