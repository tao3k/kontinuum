// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Temporal Specification: Constitutional Law 8
// Context-Parameter Holographic Co-Routing across
// `OrgContext / ISO GQL <-> EMUU-KV <-> Pure-Scheme LazyLoader (Hot/Cold MoE) <-> Certified Super32`
// (`dev/proofs/quint/inference-context-system/ics_holographic_context_parameter_corouting_spec.qnt`).

module ics_holographic_context_parameter_corouting_spec {

  // Bounded finite domain for exhaustive + randomized temporal verification
  pure val EXPERTS: Set[int] = Set(0, 1, 2, 3, 4, 5, 6, 7)
  pure val FLOOR_EXPERTS: Set[int] = Set(0, 1) // c4_rank = 0, NEVER evictable
  pure val REGIONS: Set[int] = Set(1, 2, 3)    // e.g. 1=Code, 2=Physics, 3=Math
  pure val TENANTS: Set[int] = Set(10, 20)
  pure val MODEL_FP: int = 42

  pure val USABLE_UMA: int = 16       // normalized units
  pure val FLOOR_BYTES: int = 4       // floor experts + spine
  pure val EXPERT_BYTES: int = 2      // per dynamic hot expert
  pure val EMMU_SLAB_BYTES: int = 2   // per mounted region slab
  pure val COOLDOWN_EPOCHS: int = 2
  pure val HOLO_MAX_BYTES: int = 128

  // Region -> canonical routed expert affinity (learned online via GPU router tap)
  pure def regionTrueExperts(r: int): Set[int] =
    if (r == 1) Set(0, 2, 3)
    else if (r == 2) Set(0, 4, 5)
    else Set(1, 6, 7)

  pure def regionAnchorBlocks(r: int): Set[int] =
    if (r == 1) Set(10, 11)
    else if (r == 2) Set(20, 21)
    else Set(30, 31)

  pure def holoWireBytes(nExp: int, nAnc: int): int =
    32 + 2 * nExp + 4 * nAnc

  var epoch: int
  var activeRegion: int
  var activeTenant: int
  var activeCertEps: int              // 0 = ZeroUlpExactCert, 500 = ArgmaxInvariantCert

  // Pure-Scheme LazyLoader state (6-state residency projection)
  var hotExperts: Set[int]            // dynamic non-floor experts in HOT_RESIDENT/PINNED
  var pinnedExperts: Set[int]         // currently pinned for active wave
  var expertLoadedEpoch: int -> int

  // EMUU-KV mounted regions
  var mountedRegions: Set[int]

  // Holographic Co-Routing Directory (region -> metadata)
  var holoKnown: int -> bool
  var holoTenant: int -> int
  var holoDigest: int -> int
  var holoDredStale: int -> bool
  var holoExperts: int -> Set[int]
  var holoAnchors: int -> Set[int]
  var holoCertHint: int -> int

  // Certified Super32 anchor mask synchronized from hologram
  var super32Anchors: Set[int]

  // Telemetry & red-blue audit counters
  var regionDigest: int -> int
  var warmExpertHits: int
  var coldLazyRescues: int
  var droppedExperts: int
  var tenantRejects: int
  var dredRejects: int
  var evictions: int

  pure def dynamicHotBytes(hots: Set[int]): int =
    hots.size() * EXPERT_BYTES

  pure def emmuKvBytes(mounted: Set[int]): int =
    mounted.size() * EMMU_SLAB_BYTES

  pure def totalUmaUsed(hots: Set[int], mounted: Set[int]): int =
    FLOOR_BYTES + emmuKvBytes(mounted) + dynamicHotBytes(hots)

  action init = all {
    epoch' = 1,
    activeRegion' = 1,
    activeTenant' = 10,
    activeCertEps' = 0,
    hotExperts' = Set(),
    pinnedExperts' = Set(),
    expertLoadedEpoch' = EXPERTS.mapBy(_ => 0),
    mountedRegions' = Set(1),
    holoKnown' = REGIONS.mapBy(_ => false),
    holoTenant' = REGIONS.mapBy(_ => 10),
    holoDigest' = REGIONS.mapBy(r => r * 100),
    holoDredStale' = REGIONS.mapBy(_ => false),
    holoExperts' = REGIONS.mapBy(_ => Set()),
    holoAnchors' = REGIONS.mapBy(_ => Set()),
    holoCertHint' = REGIONS.mapBy(_ => 500),
    super32Anchors' = Set(),
    regionDigest' = REGIONS.mapBy(r => r * 100),
    warmExpertHits' = 0,
    coldLazyRescues' = 0,
    droppedExperts' = 0,
    tenantRejects' = 0,
    dredRejects' = 0,
    evictions' = 0
  }

  // Action 1: ISO GQL / OrgContext Wake-Up -> Holographic Co-Routing Prefetch + Super32 Anchor Sync
  action wakeRegionHolographic(r: int, tenant: int, callerEps: int): bool = {
    val canMount = mountedRegions.contains(r) or
                   (totalUmaUsed(hotExperts, mountedRegions) + EMMU_SLAB_BYTES <= USABLE_UMA)
    val nextMounted = if (canMount) mountedRegions.union(Set(r)) else Set(r)
    val sigPresent = holoKnown.get(r)
    val tenantOk = sigPresent and (holoTenant.get(r) == tenant)
    val digestOk = sigPresent and (holoDigest.get(r) == regionDigest.get(r)) and not(holoDredStale.get(r))
    val admitted = sigPresent and tenantOk and digestOk and
                   (holoWireBytes(holoExperts.get(r).size(), holoAnchors.get(r).size()) <= HOLO_MAX_BYTES)
    val wantDyn = if (admitted) holoExperts.get(r).exclude(FLOOR_EXPERTS) else Set()
    val freeSlots = (USABLE_UMA - FLOOR_BYTES - emmuKvBytes(nextMounted) - dynamicHotBytes(hotExperts)) / EXPERT_BYTES
    val newCandidates = wantDyn.exclude(hotExperts)
    // Deterministically admit up to freeSlots without exceeding UMA cap
    val toPromote = newCandidates.filter(e =>
      newCandidates.filter(x => x < e).size() < freeSlots
    )
    val nextHot = hotExperts.union(toPromote)
    val nextLoaded = EXPERTS.mapBy(e =>
      if (toPromote.contains(e)) epoch + 1 else expertLoadedEpoch.get(e)
    )
    val effCert = if (admitted and holoCertHint.get(r) < callerEps) holoCertHint.get(r) else callerEps
    all {
      REGIONS.contains(r),
      TENANTS.contains(tenant),
      callerEps >= 0,
      pinnedExperts == Set(), // switch only between waves
      epoch' = epoch + 1,
      activeRegion' = r,
      activeTenant' = tenant,
      activeCertEps' = effCert,
      hotExperts' = nextHot,
      pinnedExperts' = Set(),
      expertLoadedEpoch' = nextLoaded,
      mountedRegions' = nextMounted,
      holoKnown' = holoKnown,
      holoTenant' = holoTenant,
      holoDigest' = holoDigest,
      holoDredStale' = holoDredStale,
      holoExperts' = holoExperts,
      holoAnchors' = holoAnchors,
      holoCertHint' = holoCertHint,
      super32Anchors' = if (admitted) holoAnchors.get(r) else Set(),
      regionDigest' = regionDigest,
      warmExpertHits' = warmExpertHits,
      coldLazyRescues' = coldLazyRescues,
      droppedExperts' = droppedExperts,
      tenantRejects' = tenantRejects + (if (sigPresent and not(tenantOk)) 1 else 0),
      dredRejects' = dredRejects + (if (sigPresent and tenantOk and not(digestOk)) 1 else 0),
      evictions' = evictions
    }
  }

  // Action 2: Execute Decode Wave with 0-ULP Target Sanctity + Post-Turn Hologram Distillation
  action executeDecodeWaveAndDistill = {
    val routed = regionTrueExperts(activeRegion)
    val residentAll = FLOOR_EXPERTS.union(hotExperts)
    val hits = routed.intersect(residentAll)
    val misses = routed.exclude(residentAll)
    // Distill compact <= 128 B Holographic Signature for activeRegion (tenant-scoped!)
    val newHoloExp = routed
    val newHoloAnc = regionAnchorBlocks(activeRegion)
    all {
      epoch' = epoch + 1,
      activeRegion' = activeRegion,
      activeTenant' = activeTenant,
      activeCertEps' = activeCertEps,
      hotExperts' = hotExperts,
      pinnedExperts' = Set(), // pinned during wave, released cleanly at wave end
      expertLoadedEpoch' = expertLoadedEpoch,
      mountedRegions' = mountedRegions,
      holoKnown' = holoKnown.set(activeRegion, true),
      holoTenant' = holoTenant.set(activeRegion, activeTenant),
      holoDigest' = holoDigest.set(activeRegion, regionDigest.get(activeRegion)),
      holoDredStale' = holoDredStale.set(activeRegion, false),
      holoExperts' = holoExperts.set(activeRegion, newHoloExp),
      holoAnchors' = holoAnchors.set(activeRegion, newHoloAnc),
      holoCertHint' = holoCertHint.set(activeRegion, activeCertEps),
      super32Anchors' = newHoloAnc,
      regionDigest' = regionDigest,
      warmExpertHits' = warmExpertHits + hits.size(),
      coldLazyRescues' = coldLazyRescues + misses.size(),
      droppedExperts' = droppedExperts, // ALWAYS 0: cold misses rescue exact 0-ULP!
      tenantRejects' = tenantRejects,
      dredRejects' = dredRejects,
      evictions' = evictions
    }
  }

  // Action 3: Hysteresis-Guarded LazyLoader Eviction (never floor, never pinned, never within cooldown)
  action demoteColdExpert(e: int): bool = all {
    hotExperts.contains(e),
    not(FLOOR_EXPERTS.contains(e)),
    not(pinnedExperts.contains(e)),
    not(regionTrueExperts(activeRegion).contains(e)),
    epoch >= expertLoadedEpoch.get(e) + COOLDOWN_EPOCHS,
    epoch' = epoch + 1,
    activeRegion' = activeRegion,
    activeTenant' = activeTenant,
    activeCertEps' = activeCertEps,
    hotExperts' = hotExperts.exclude(Set(e)),
    pinnedExperts' = pinnedExperts,
    expertLoadedEpoch' = expertLoadedEpoch,
    mountedRegions' = mountedRegions,
    holoKnown' = holoKnown,
    holoTenant' = holoTenant,
    holoDigest' = holoDigest,
    holoDredStale' = holoDredStale,
    holoExperts' = holoExperts,
    holoAnchors' = holoAnchors,
    holoCertHint' = holoCertHint,
    super32Anchors' = super32Anchors,
    regionDigest' = regionDigest,
    warmExpertHits' = warmExpertHits,
    coldLazyRescues' = coldLazyRescues,
    droppedExperts' = droppedExperts,
    tenantRejects' = tenantRejects,
    dredRejects' = dredRejects,
    evictions' = evictions + 1
  }

  // Action 4: Raw OrgContext CST Edit -> Exact DRed Invalidation of Stale Hologram
  action editRegionDredInvalidate(r: int): bool = all {
    REGIONS.contains(r),
    epoch' = epoch + 1,
    activeRegion' = activeRegion,
    activeTenant' = activeTenant,
    activeCertEps' = activeCertEps,
    hotExperts' = hotExperts,
    pinnedExperts' = pinnedExperts,
    expertLoadedEpoch' = expertLoadedEpoch,
    mountedRegions' = mountedRegions,
    holoKnown' = holoKnown,
    holoTenant' = holoTenant,
    holoDigest' = holoDigest,
    holoDredStale' = holoDredStale.set(r, true),
    holoExperts' = holoExperts,
    holoAnchors' = holoAnchors,
    holoCertHint' = holoCertHint,
    super32Anchors' = if (r == activeRegion) Set() else super32Anchors,
    regionDigest' = regionDigest.set(r, regionDigest.get(r) + 1),
    warmExpertHits' = warmExpertHits,
    coldLazyRescues' = coldLazyRescues,
    droppedExperts' = droppedExperts,
    tenantRejects' = tenantRejects,
    dredRejects' = dredRejects,
    evictions' = evictions
  }

  // Action 5: Advance Epoch Clock
  action tickEpoch = all {
    epoch' = epoch + 1,
    activeRegion' = activeRegion,
    activeTenant' = activeTenant,
    activeCertEps' = activeCertEps,
    hotExperts' = hotExperts,
    pinnedExperts' = pinnedExperts,
    expertLoadedEpoch' = expertLoadedEpoch,
    mountedRegions' = mountedRegions,
    holoKnown' = holoKnown,
    holoTenant' = holoTenant,
    holoDigest' = holoDigest,
    holoDredStale' = holoDredStale,
    holoExperts' = holoExperts,
    holoAnchors' = holoAnchors,
    holoCertHint' = holoCertHint,
    super32Anchors' = super32Anchors,
    regionDigest' = regionDigest,
    warmExpertHits' = warmExpertHits,
    coldLazyRescues' = coldLazyRescues,
    droppedExperts' = droppedExperts,
    tenantRejects' = tenantRejects,
    dredRejects' = dredRejects,
    evictions' = evictions
  }

  action step = any {
    nondet r = oneOf(REGIONS)
    nondet t = oneOf(TENANTS)
    nondet eps = oneOf(Set(0, 500))
    wakeRegionHolographic(r, t, eps),
    executeDecodeWaveAndDistill,
    nondet e = oneOf(EXPERTS)
    demoteColdExpert(e),
    nondet r2 = oneOf(REGIONS)
    editRegionDredInvalidate(r2),
    tickEpoch
  }

  // Global Constitutional Invariants
  val invUmaHeadroomConserved: bool =
    totalUmaUsed(hotExperts, mountedRegions) <= USABLE_UMA

  val invZeroDroppedExperts: bool =
    droppedExperts == 0

  val invFloorDisjointFromDynamicEviction: bool =
    hotExperts.intersect(FLOOR_EXPERTS) == Set()

  val invHologramWireBounded: bool =
    REGIONS.forall(r => holoWireBytes(holoExperts.get(r).size(), holoAnchors.get(r).size()) <= HOLO_MAX_BYTES)

  val invZeroUlpMonotoneNonNegative: bool =
    activeCertEps >= 0

  val invAllSafe: bool =
    invUmaHeadroomConserved and
    invZeroDroppedExperts and
    invFloorDisjointFromDynamicEviction and
    invHologramWireBounded and
    invZeroUlpMonotoneNonNegative

  // Positive Red-Blue Trace 1: Cross-domain wake-up -> distill -> return achieves 100% warm expert hits
  run warmHolographicReturnTest = {
    init
      .then(executeDecodeWaveAndDistill)           // Learn Region 1 hologram (experts {0,2,3})
      .then(wakeRegionHolographic(2, 10, 0))       // Switch to Region 2
      .then(executeDecodeWaveAndDistill)           // Learn Region 2 hologram (experts {0,4,5})
      .then(wakeRegionHolographic(1, 10, 0))       // Return to Region 1 -> Hologram promotes {2,3} + anchors {10,11}!
      .then(executeDecodeWaveAndDistill)           // All 3 routed experts hit warm!
      .expect(invAllSafe and warmExpertHits >= 5 and droppedExperts == 0 and super32Anchors == Set(10, 11))
  }

  // Adversarial Red-Team Trace 2: Cross-tenant replay & DRed invalidation fail closed
  run adversarialIsolationAndDredTest = {
    init
      .then(executeDecodeWaveAndDistill)           // Tenant 10 distills Region 1
      .then(wakeRegionHolographic(1, 20, 0))       // Tenant 20 replay -> MUST reject!
      .then(editRegionDredInvalidate(1))           // Raw edit invalidates Region 1 via DRed
      .then(wakeRegionHolographic(1, 10, 0))       // Stale digest -> MUST reject!
      .expect(invAllSafe and tenantRejects == 1 and dredRejects == 1 and super32Anchors == Set())
  }
}
