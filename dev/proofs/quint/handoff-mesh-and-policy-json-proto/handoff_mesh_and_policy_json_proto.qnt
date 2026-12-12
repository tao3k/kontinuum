// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0144 (REQ-JPROTO-21..25) Pure-Integer State-Space Safety Model:
//   1. Table-driven ADR-0139 + ADR-0141 distributed protocol bridge & handoff
//      mesh dispatch (7 primary + 3 fallback = 10 routes; single-segment guard
//      blocking embedded-slash traversal on /v1/protocols/{id}).
//   2. REQ-IDWR-98..99 cluster-router (22 entries / 23 live routes) and
//      cluster-state-handoff (6 routes incl. /v1/cluster/state/evict)
//      admin-bearer fail-closed admission gate.
//   3. Plane-1 headroom-overclock L1 json-proto ratio conservation (sum <= 100)
//      and integer floor-division allocation budget safety (alloc <= headroom).
//   4. Plane-1 concurrency & memory-envelope L1 json-proto strict watermark
//      monotonicity (soft < hard < crit) and fail-closed overlay rejection.
//   5. Canonical 50-file zero-digit catalog & core 3-island disjointness (64).

module handoff_mesh_and_policy_json_proto {
  // Route IDs for distributed-protocol-bridge (0..9)
  // 0: GET  /v1/protocols/telemetry           (primary, none)
  // 1: POST /v1/protocols/load                (primary, required-u32)
  // 2: POST /v1/protocols/negotiate           (primary, required-u32)
  // 3: GET  /v1/protocols/handoff/telemetry   (primary-handoff, none)
  // 4: POST /v1/protocols/handoff/export      (primary-handoff, required-u32)
  // 5: POST /v1/protocols/handoff/accept      (primary-handoff, required-u32)
  // 6: POST /v1/protocols/handoff/select-peer (primary-handoff, required-u32)
  // 7: GET  /v1/protocols/{id}                (fallback prefix-item, none)
  // 8: GET  /v1/protocols                     (fallback exact, none)
  // 9: POST /v1/routing/cache-affinity        (fallback exact, none)
  pure val CORE_PRIMARY_ROUTES = 3
  pure val HANDOFF_PRIMARY_ROUTES = 4
  pure val BRIDGE_PRIMARY_COUNT = 7
  pure val BRIDGE_FALLBACK_COUNT = 3
  pure val BRIDGE_TOTAL_COUNT = 10
  pure val BRIDGE_ORDER_COUNT = 6

  // Cluster router & state-handoff manifest totals
  pure val ROUTER_ENTRIES = 22
  pure val ROUTER_POST = 12
  pure val ROUTER_GET = 10
  pure val ROUTER_DEL = 1
  pure val ROUTER_LIVE = 23
  pure val HANDOFF_ENTRIES = 6
  pure val HANDOFF_POST = 4
  pure val HANDOFF_GET = 2

  // Core 3-island counts (unchanged)
  pure val CORE_I1 = 7
  pure val CORE_I2 = 32
  pure val CORE_I3 = 25
  pure val CORE_TOTAL = 64

  // Canonical JSON catalog counts
  pure val MANIFEST_JSONS = 12
  pure val PLATFORM_JSONS = 6
  pure val PRIOR_INF_JSONS = 24
  pure val HEADROOM_JSONS = 4
  pure val CONCURRENCY_JSONS = 4
  pure val TOTAL_JSONS = 50

  // Dispatch outcomes (pure integers)
  // 0 = idle, 200 = admitted, 403 = seal/admin rejected, 404 = not found / traversal blocked
  pure val STATUS_IDLE = 0
  pure val STATUS_OK = 200
  pure val STATUS_FORBIDDEN = 403
  pure val STATUS_NOT_FOUND = 404

  // Target planes: 0 = none, 2 = island-two-protocol, 3 = island-three-mesh, 4 = island-two-handoff
  pure val TARGET_NONE = 0
  pure val TARGET_I2_PROTO = 2
  pure val TARGET_I3_MESH = 3
  pure val TARGET_I2_HANDOFF = 4

  var idwrPresent: bool
  var lastStatus: int
  var lastTarget: int
  var lastRouteKind: int       // 0=none, 1=bridge, 2=router-admin, 3=state-handoff-admin
  var traversalBlocked: int
  var unauthBlocked: int
  var sealBlocked: int
  var admittedCount: int
  var stepCount: int

  // Active headroom-overclock preset ratios & allocated MiB
  var usableRamPct: int
  var hotPct: int
  var amxPct: int
  var specPct: int
  var cowPct: int
  var lookaheadPct: int
  var cooldownEpochs: int
  var rollingColdLayers: int
  var usableMib: int
  var floorMib: int
  var allocMib: int

  // Active memory-envelope watermarks & concurrency workers
  var poolWorkers: int
  var kvSliceSlabs: int
  var softPct: int
  var hardPct: int
  var critPct: int
  var probeMs: int
  var invalidOverlaysRejected: int

  // Security violation detectors (must remain 0 forever)
  var traversalLeakCount: int
  var unauthAdminLeakCount: int
  var unsealedPostLeakCount: int
  var fallbackWhileIdwrLeakCount: int
  var budgetOverflowCount: int
  var watermarkInversionCount: int

  pure def isPrimaryBridge(rid: int): bool =
    rid >= 0 and rid <= 6

  pure def isHandoffBridge(rid: int): bool =
    rid >= 3 and rid <= 6

  pure def bridgeNeedsU32Seal(rid: int): bool =
    rid == 1 or rid == 2 or rid == 4 or rid == 5 or rid == 6

  pure def isPrefixItemBridge(rid: int): bool =
    rid == 7

  pure def ratioSum(h: int, a: int, s: int, c: int, l: int): int =
    h + a + s + c + l

  pure def validHeadroomPreset(up: int, h: int, a: int, s: int, c: int, l: int, cd: int, rc: int): bool =
    up >= 1 and up <= 100
    and h >= 0 and a >= 0 and s >= 0 and c >= 0 and l >= 0
    and ratioSum(h, a, s, c, l) <= 100
    and cd >= 1 and rc >= 0

  pure def validWatermarks(so: int, ha: int, cr: int, pm: int): bool =
    so >= 50 and so <= 95
    and ha >= 51 and ha <= 98
    and cr >= 52 and cr <= 100
    and so < ha and ha < cr
    and pm >= 10 and pm <= 5000

  pure def validConcurrency(pw: int, kv: int): bool =
    pw >= 1 and pw <= 32 and kv >= 0 and kv <= 2048

  pure def pctShare(total: int, pct: int): int =
    if (total <= 0 or pct <= 0) 0 else (total * pct) / 100

  pure def computeAlloc(u: int, f: int, h: int, a: int, s: int, c: int, l: int): int = {
    val hdr = u - f
    pctShare(hdr, h) + pctShare(hdr, a) + pctShare(hdr, s) + pctShare(hdr, c) + pctShare(hdr, l)
  }

  action init = all {
    idwrPresent' = false,
    lastStatus' = STATUS_IDLE,
    lastTarget' = TARGET_NONE,
    lastRouteKind' = 0,
    traversalBlocked' = 0,
    unauthBlocked' = 0,
    sealBlocked' = 0,
    admittedCount' = 0,
    stepCount' = 0,
    // headroom-overclock-base.json (25+25+18+18+14 = 100)
    usableRamPct' = 88,
    hotPct' = 25,
    amxPct' = 25,
    specPct' = 18,
    cowPct' = 18,
    lookaheadPct' = 14,
    cooldownEpochs' = 4,
    rollingColdLayers' = 0,
    usableMib' = 28000,
    floorMib' = 5120,
    allocMib' = computeAlloc(28000, 5120, 25, 25, 18, 18, 14),
    // concurrency-default.json & memory-envelope-unbounded.json
    poolWorkers' = 4,
    kvSliceSlabs' = 192,
    softPct' = 80,
    hardPct' = 92,
    critPct' = 98,
    probeMs' = 250,
    invalidOverlaysRejected' = 0,
    traversalLeakCount' = 0,
    unauthAdminLeakCount' = 0,
    unsealedPostLeakCount' = 0,
    fallbackWhileIdwrLeakCount' = 0,
    budgetOverflowCount' = 0,
    watermarkInversionCount' = 0,
  }

  action toggleIdwr: bool = all {
    idwrPresent' = not(idwrPresent),
    lastStatus' = lastStatus,
    lastTarget' = lastTarget,
    lastRouteKind' = lastRouteKind,
    traversalBlocked' = traversalBlocked,
    unauthBlocked' = unauthBlocked,
    sealBlocked' = sealBlocked,
    admittedCount' = admittedCount,
    stepCount' = stepCount + 1,
    usableRamPct' = usableRamPct,
    hotPct' = hotPct,
    amxPct' = amxPct,
    specPct' = specPct,
    cowPct' = cowPct,
    lookaheadPct' = lookaheadPct,
    cooldownEpochs' = cooldownEpochs,
    rollingColdLayers' = rollingColdLayers,
    usableMib' = usableMib,
    floorMib' = floorMib,
    allocMib' = allocMib,
    poolWorkers' = poolWorkers,
    kvSliceSlabs' = kvSliceSlabs,
    softPct' = softPct,
    hardPct' = hardPct,
    critPct' = critPct,
    probeMs' = probeMs,
    invalidOverlaysRejected' = invalidOverlaysRejected,
    traversalLeakCount' = traversalLeakCount,
    unauthAdminLeakCount' = unauthAdminLeakCount,
    unsealedPostLeakCount' = unsealedPostLeakCount,
    fallbackWhileIdwrLeakCount' = fallbackWhileIdwrLeakCount,
    budgetOverflowCount' = budgetOverflowCount,
    watermarkInversionCount' = watermarkInversionCount,
  }

  // Dispatch a bridge/handoff request (rid in 0..9, segCount in 0..3, sealOk bool)
  action dispatchBridge(rid: int, segCount: int, sealOk: bool): bool = {
    val prim = isPrimaryBridge(rid)
    val hoff = isHandoffBridge(rid)
    val needSeal = bridgeNeedsU32Seal(rid)
    val isItem = isPrefixItemBridge(rid)
    val itemBad = isItem and segCount != 1
    val status =
      if (prim) (if (needSeal and not(sealOk)) STATUS_FORBIDDEN else STATUS_OK)
      else if (idwrPresent) STATUS_OK
      else if (itemBad) STATUS_NOT_FOUND
      else STATUS_OK
    val target =
      if (status != STATUS_OK) TARGET_NONE
      else if (hoff) TARGET_I2_HANDOFF
      else if (prim) TARGET_I2_PROTO
      else if (idwrPresent) TARGET_I3_MESH
      else TARGET_I2_PROTO
    all {
      idwrPresent' = idwrPresent,
      lastStatus' = status,
      lastTarget' = target,
      lastRouteKind' = 1,
      traversalBlocked' = if (not(prim) and not(idwrPresent) and itemBad) traversalBlocked + 1 else traversalBlocked,
      unauthBlocked' = unauthBlocked,
      sealBlocked' = if (prim and needSeal and not(sealOk)) sealBlocked + 1 else sealBlocked,
      admittedCount' = if (status == STATUS_OK) admittedCount + 1 else admittedCount,
      stepCount' = stepCount + 1,
      usableRamPct' = usableRamPct,
      hotPct' = hotPct,
      amxPct' = amxPct,
      specPct' = specPct,
      cowPct' = cowPct,
      lookaheadPct' = lookaheadPct,
      cooldownEpochs' = cooldownEpochs,
      rollingColdLayers' = rollingColdLayers,
      usableMib' = usableMib,
      floorMib' = floorMib,
      allocMib' = allocMib,
      poolWorkers' = poolWorkers,
      kvSliceSlabs' = kvSliceSlabs,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
      probeMs' = probeMs,
      invalidOverlaysRejected' = invalidOverlaysRejected,
      traversalLeakCount' =
        if (itemBad and target == TARGET_I2_PROTO) traversalLeakCount + 1 else traversalLeakCount,
      unauthAdminLeakCount' = unauthAdminLeakCount,
      unsealedPostLeakCount' =
        if (prim and needSeal and not(sealOk) and status == STATUS_OK) unsealedPostLeakCount + 1 else unsealedPostLeakCount,
      fallbackWhileIdwrLeakCount' =
        if (not(prim) and idwrPresent and (target == TARGET_I2_PROTO or target == TARGET_I2_HANDOFF))
          fallbackWhileIdwrLeakCount + 1
        else fallbackWhileIdwrLeakCount,
      budgetOverflowCount' = budgetOverflowCount,
      watermarkInversionCount' = watermarkInversionCount,
    }
  }

  // Dispatch any of the 7 new REQ-IDWR-98..99 admin-bearer POST routes
  // kindId 0..2: REQ-IDWR-98 router, 3..5: REQ-IDWR-99 router, 6: REQ-IDWR-98 state/evict
  action dispatchClusterAdmin(kindId: int, adminBearerOk: bool): bool = {
    val st = if (adminBearerOk) STATUS_OK else STATUS_FORBIDDEN
    val tgt = if (adminBearerOk) TARGET_I3_MESH else TARGET_NONE
    val rk = if (kindId == 6) 3 else 2
    all {
      idwrPresent' = idwrPresent,
      lastStatus' = st,
      lastTarget' = tgt,
      lastRouteKind' = rk,
      traversalBlocked' = traversalBlocked,
      unauthBlocked' = if (not(adminBearerOk)) unauthBlocked + 1 else unauthBlocked,
      sealBlocked' = sealBlocked,
      admittedCount' = if (adminBearerOk) admittedCount + 1 else admittedCount,
      stepCount' = stepCount + 1,
      usableRamPct' = usableRamPct,
      hotPct' = hotPct,
      amxPct' = amxPct,
      specPct' = specPct,
      cowPct' = cowPct,
      lookaheadPct' = lookaheadPct,
      cooldownEpochs' = cooldownEpochs,
      rollingColdLayers' = rollingColdLayers,
      usableMib' = usableMib,
      floorMib' = floorMib,
      allocMib' = allocMib,
      poolWorkers' = poolWorkers,
      kvSliceSlabs' = kvSliceSlabs,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
      probeMs' = probeMs,
      invalidOverlaysRejected' = invalidOverlaysRejected,
      traversalLeakCount' = traversalLeakCount,
      unauthAdminLeakCount' =
        if (not(adminBearerOk) and st == STATUS_OK) unauthAdminLeakCount + 1 else unauthAdminLeakCount,
      unsealedPostLeakCount' = unsealedPostLeakCount,
      fallbackWhileIdwrLeakCount' = fallbackWhileIdwrLeakCount,
      budgetOverflowCount' = budgetOverflowCount,
      watermarkInversionCount' = watermarkInversionCount,
    }
  }

  // Apply or fail-closed reject a headroom-overclock JSON preset overlay
  action tryHeadroomOverlay(up: int, h: int, a: int, s: int, c: int, l: int, cd: int, rc: int, uMib: int, fMib: int): bool = {
    val ok = validHeadroomPreset(up, h, a, s, c, l, cd, rc) and uMib > 0 and fMib > 0 and fMib <= uMib
    val nextAlloc = if (ok) computeAlloc(uMib, fMib, h, a, s, c, l) else allocMib
    val nextHdr = if (ok) (uMib - fMib) else (usableMib - floorMib)
    all {
      idwrPresent' = idwrPresent,
      lastStatus' = if (ok) STATUS_OK else STATUS_FORBIDDEN,
      lastTarget' = TARGET_NONE,
      lastRouteKind' = 0,
      traversalBlocked' = traversalBlocked,
      unauthBlocked' = unauthBlocked,
      sealBlocked' = sealBlocked,
      admittedCount' = admittedCount,
      stepCount' = stepCount + 1,
      usableRamPct' = if (ok) up else usableRamPct,
      hotPct' = if (ok) h else hotPct,
      amxPct' = if (ok) a else amxPct,
      specPct' = if (ok) s else specPct,
      cowPct' = if (ok) c else cowPct,
      lookaheadPct' = if (ok) l else lookaheadPct,
      cooldownEpochs' = if (ok) cd else cooldownEpochs,
      rollingColdLayers' = if (ok) rc else rollingColdLayers,
      usableMib' = if (ok) uMib else usableMib,
      floorMib' = if (ok) fMib else floorMib,
      allocMib' = nextAlloc,
      poolWorkers' = poolWorkers,
      kvSliceSlabs' = kvSliceSlabs,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
      probeMs' = probeMs,
      invalidOverlaysRejected' = if (ok) invalidOverlaysRejected else invalidOverlaysRejected + 1,
      traversalLeakCount' = traversalLeakCount,
      unauthAdminLeakCount' = unauthAdminLeakCount,
      unsealedPostLeakCount' = unsealedPostLeakCount,
      fallbackWhileIdwrLeakCount' = fallbackWhileIdwrLeakCount,
      budgetOverflowCount' =
        if (nextAlloc > nextHdr) budgetOverflowCount + 1 else budgetOverflowCount,
      watermarkInversionCount' = watermarkInversionCount,
    }
  }

  // Apply or fail-closed reject a concurrency / memory-envelope JSON preset overlay
  action tryEnvelopeOverlay(pw: int, kv: int, so: int, ha: int, cr: int, pm: int): bool = {
    val ok = validConcurrency(pw, kv) and validWatermarks(so, ha, cr, pm)
    val nSo = if (ok) so else softPct
    val nHa = if (ok) ha else hardPct
    val nCr = if (ok) cr else critPct
    all {
      idwrPresent' = idwrPresent,
      lastStatus' = if (ok) STATUS_OK else STATUS_FORBIDDEN,
      lastTarget' = TARGET_NONE,
      lastRouteKind' = 0,
      traversalBlocked' = traversalBlocked,
      unauthBlocked' = unauthBlocked,
      sealBlocked' = sealBlocked,
      admittedCount' = admittedCount,
      stepCount' = stepCount + 1,
      usableRamPct' = usableRamPct,
      hotPct' = hotPct,
      amxPct' = amxPct,
      specPct' = specPct,
      cowPct' = cowPct,
      lookaheadPct' = lookaheadPct,
      cooldownEpochs' = cooldownEpochs,
      rollingColdLayers' = rollingColdLayers,
      usableMib' = usableMib,
      floorMib' = floorMib,
      allocMib' = allocMib,
      poolWorkers' = if (ok) pw else poolWorkers,
      kvSliceSlabs' = if (ok) kv else kvSliceSlabs,
      softPct' = nSo,
      hardPct' = nHa,
      critPct' = nCr,
      probeMs' = if (ok) pm else probeMs,
      invalidOverlaysRejected' = if (ok) invalidOverlaysRejected else invalidOverlaysRejected + 1,
      traversalLeakCount' = traversalLeakCount,
      unauthAdminLeakCount' = unauthAdminLeakCount,
      unsealedPostLeakCount' = unsealedPostLeakCount,
      fallbackWhileIdwrLeakCount' = fallbackWhileIdwrLeakCount,
      budgetOverflowCount' = budgetOverflowCount,
      watermarkInversionCount' =
        if (not(nSo < nHa and nHa < nCr)) watermarkInversionCount + 1 else watermarkInversionCount,
    }
  }

  action step = any {
    toggleIdwr,
    nondet rid = 0.to(9).oneOf()
    nondet segs = 0.to(3).oneOf()
    nondet seal = Set(false, true).oneOf()
    dispatchBridge(rid, segs, seal),
    nondet kid = 0.to(6).oneOf()
    nondet adm = Set(false, true).oneOf()
    dispatchClusterAdmin(kid, adm),
    // Mix valid presets (base/moe/dense/partial) with adversarial overflow/negative ratios
    any {
      tryHeadroomOverlay(88, 25, 25, 18, 18, 14, 4, 0, 28000, 5120),
      tryHeadroomOverlay(88, 26, 26, 18, 17, 13, 4, 0, 28160, 4096),
      tryHeadroomOverlay(88, 0, 35, 18, 25, 22, 6, 6, 16384, 5120),
      tryHeadroomOverlay(75, 20, 20, 10, 10, 10, 2, 3, 9999, 3333),
      tryHeadroomOverlay(88, 30, 30, 20, 20, 5, 4, 0, 28000, 5120),  // sum=105 rejected
      tryHeadroomOverlay(0, 25, 25, 18, 18, 14, 4, 0, 28000, 5120),  // usablePct=0 rejected
      tryHeadroomOverlay(88, 25, 25, 18, 18, 14, 0, 0, 28000, 5120), // cooldown=0 rejected
      tryHeadroomOverlay(88, 25, 25, 18, 18, 14, 4, 0, 4096, 5120),  // floor > usable rejected
    },
    any {
      tryEnvelopeOverlay(4, 192, 80, 92, 98, 250),   // unbounded
      tryEnvelopeOverlay(8, 256, 80, 92, 98, 150),   // tight-low
      tryEnvelopeOverlay(12, 512, 82, 92, 98, 200),  // tight-high
      tryEnvelopeOverlay(4, 192, 92, 92, 98, 200),   // soft == hard rejected
      tryEnvelopeOverlay(4, 192, 85, 98, 95, 200),   // hard > crit rejected
      tryEnvelopeOverlay(0, 192, 80, 92, 98, 200),   // poolWorkers=0 rejected
      tryEnvelopeOverlay(64, 192, 80, 92, 98, 200),  // poolWorkers=64 rejected
      tryEnvelopeOverlay(4, 192, 40, 92, 98, 200),   // soft < 50 rejected
    },
  }

  // 10 Safety Invariants
  val invCatalogTotals: bool =
    MANIFEST_JSONS + PLATFORM_JSONS + PRIOR_INF_JSONS + HEADROOM_JSONS + CONCURRENCY_JSONS == TOTAL_JSONS
    and CORE_I1 + CORE_I2 + CORE_I3 == CORE_TOTAL
    and CORE_PRIMARY_ROUTES + HANDOFF_PRIMARY_ROUTES == BRIDGE_PRIMARY_COUNT
    and BRIDGE_PRIMARY_COUNT + BRIDGE_FALLBACK_COUNT == BRIDGE_TOTAL_COUNT
    and BRIDGE_ORDER_COUNT == 6
    and ROUTER_POST + ROUTER_GET + ROUTER_DEL == ROUTER_LIVE
    and ROUTER_LIVE == ROUTER_ENTRIES + 1
    and HANDOFF_POST + HANDOFF_GET == HANDOFF_ENTRIES

  val invZeroTraversalLeak: bool =
    traversalLeakCount == 0

  val invZeroUnauthAdminLeak: bool =
    unauthAdminLeakCount == 0

  val invZeroUnsealedPostLeak: bool =
    unsealedPostLeakCount == 0

  val invZeroFallbackWhileIdwrLeak: bool =
    fallbackWhileIdwrLeakCount == 0

  val invHeadroomRatioConservation: bool =
    validHeadroomPreset(usableRamPct, hotPct, amxPct, specPct, cowPct, lookaheadPct, cooldownEpochs, rollingColdLayers)

  val invHeadroomBudgetConservation: bool =
    usableMib > 0 and floorMib > 0 and floorMib <= usableMib
    and allocMib >= 0 and allocMib <= (usableMib - floorMib)
    and budgetOverflowCount == 0

  val invWatermarksMonotonic: bool =
    validWatermarks(softPct, hardPct, critPct, probeMs)
    and watermarkInversionCount == 0

  val invConcurrencyBounds: bool =
    validConcurrency(poolWorkers, kvSliceSlabs)

  val invCountersMonotonic: bool =
    stepCount >= 0
    and admittedCount >= 0
    and traversalBlocked >= 0
    and unauthBlocked >= 0
    and sealBlocked >= 0
    and invalidOverlaysRejected >= 0

  val invAll: bool =
    invCatalogTotals
    and invZeroTraversalLeak
    and invZeroUnauthAdminLeak
    and invZeroUnsealedPostLeak
    and invZeroFallbackWhileIdwrLeak
    and invHeadroomRatioConservation
    and invHeadroomBudgetConservation
    and invWatermarksMonotonic
    and invConcurrencyBounds
    and invCountersMonotonic
}
