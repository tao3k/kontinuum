// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Pure-Integer Quint State Machine for ADR-0155 (REQ-JPROTO-46..50):
//   5-Hop Bloom Inventory Child POO Overlay, Zero-Legacy Fallback & MTL Codec
//   Shim Purge, Single-Probe 6-Bucket Static Dispatch & Zero-Alloc String Scanners.
//
// Zero Set[str], strictly signed i64 integers, verified with --backend=rust.

module inventory_overlay_mtl_codec_purge_and_zero_alloc_scanners {
  // Bucket IDs: 0=protocol (default), 1=handoff, 2=quorum, 3=reconcile, 4=topology, 5=inventory
  pure val BUCKET_PROTOCOL  : int = 0
  pure val BUCKET_HANDOFF   : int = 1
  pure val BUCKET_QUORUM    : int = 2
  pure val BUCKET_RECONCILE : int = 3
  pure val BUCKET_TOPOLOGY  : int = 4
  pure val BUCKET_INVENTORY : int = 5

  // Route milestone constants
  pure val BASE_PRIMARY      : int = 7
  pure val FALLBACK_COUNT    : int = 3
  pure val QUORUM_DELTA      : int = 5
  pure val RECONCILE_DELTA   : int = 4
  pure val TOPOLOGY_DELTA    : int = 4
  pure val INVENTORY_DELTA   : int = 4
  pure val FINAL_PRIMARY     : int = 24
  pure val FINAL_TOTAL       : int = 27
  pure val FINAL_ORDERS      : int = 23
  pure val FINAL_CTRL_ROUTES : int = 17

  // Codec shim & DAG constants
  pure val INITIAL_BASE_LIBS : int = 16
  pure val FINAL_BASE_LIBS   : int = 15
  pure val INITIAL_MTL_REFS  : int = 10
  pure val INITIAL_SUBSTR    : int = 15

  // Canonical JSON counts: 18 manifests + 6 platforms + 36 inference = 60
  pure val MANIFEST_JSONS_BASE  : int = 17
  pure val MANIFEST_JSONS_FINAL : int = 18
  pure val PLATFORM_JSONS       : int = 6
  pure val INFERENCE_JSONS      : int = 36
  pure val MAX_MODULE_LOC       : int = 800

  // Overlay hop stage: 0=base(7p), 1=quorum(12p), 2=reconcile(16p), 3=topology(20p), 4=inventory(24p)
  var hopStage          : int
  var activePrimary     : int
  var activeFallback    : int
  var activeOrders      : int
  var activeBuckets     : int  // non-default role bucket count (3 -> 4 -> 5)
  var parentTopoPrimary : int  // immutable milestone once hopStage >= 3
  var ctrlProjected     : int  // projected routes in topology-governor (13 -> 17)
  var tempInvRoutes     : int  // temporary hardcoded inventory routes (4 -> 0)
  var serverFallbacks   : int  // fallback symbols in 3 server hot-path modules (3 -> 0)
  var staticCalls       : int  // distinct static __% dispatch calls (5 -> 6)
  var mtlShimPresent    : int  // 1 -> 0
  var mtlShimRefs       : int  // 10 -> 0
  var baseLibCount      : int  // 16 -> 15
  var hotSubstrAllocs   : int  // 15 -> 0
  var manifestJsons     : int  // 17 -> 18
  var verifyLoc         : int  // 244 -> 272
  var indexLoc          : int  // 567
  var protoLoc          : int  // 639 -> 647
  var idwrMeshTouched   : int  // always 0
  var cFilesTouched     : int  // always 0
  var lastBucketHit     : int  // 0..5
  var lastHttpStatus    : int  // 200 or 404 or 403
  var dispatchAllocs    : int  // always 0 after scanner cleanup
  var steps             : int

  pure def bucketOfRoute(rid: int): int =
    if (rid >= 0 and rid <= 2) BUCKET_PROTOCOL
    else if (rid >= 3 and rid <= 6) BUCKET_HANDOFF
    else if (rid >= 7 and rid <= 11) BUCKET_QUORUM
    else if (rid >= 12 and rid <= 15) BUCKET_RECONCILE
    else if (rid >= 16 and rid <= 19) BUCKET_TOPOLOGY
    else if (rid >= 20 and rid <= 23) BUCKET_INVENTORY
    else BUCKET_PROTOCOL

  pure def isControlBucket(b: int): bool =
    b == BUCKET_QUORUM or b == BUCKET_RECONCILE or b == BUCKET_TOPOLOGY or b == BUCKET_INVENTORY

  pure def bucketNeedsPostSeal(rid: int): bool =
    rid == 21 or rid == 22 or rid == 23 or
    rid == 17 or rid == 18 or rid == 19 or
    rid == 13 or rid == 14 or rid == 15

  action init = all {
    hopStage'          = 0,
    activePrimary'     = BASE_PRIMARY,
    activeFallback'    = FALLBACK_COUNT,
    activeOrders'      = 6,
    activeBuckets'     = 3,
    parentTopoPrimary' = 20,
    ctrlProjected'     = 13,
    tempInvRoutes'     = 4,
    serverFallbacks'   = 3,
    staticCalls'       = 5,
    mtlShimPresent'    = 1,
    mtlShimRefs'       = INITIAL_MTL_REFS,
    baseLibCount'      = INITIAL_BASE_LIBS,
    hotSubstrAllocs'   = INITIAL_SUBSTR,
    manifestJsons'     = MANIFEST_JSONS_BASE,
    verifyLoc'         = 244,
    indexLoc'          = 567,
    protoLoc'          = 639,
    idwrMeshTouched'   = 0,
    cFilesTouched'     = 0,
    lastBucketHit'     = BUCKET_PROTOCOL,
    lastHttpStatus'    = 200,
    dispatchAllocs'    = 0,
    steps'             = 0,
  }

  action composeQuorumHop = all {
    hopStage == 0,
    hopStage'          = 1,
    activePrimary'     = activePrimary + QUORUM_DELTA,
    activeFallback'    = activeFallback,
    activeOrders'      = activeOrders + QUORUM_DELTA,
    activeBuckets'     = activeBuckets,
    parentTopoPrimary' = parentTopoPrimary,
    ctrlProjected'     = ctrlProjected,
    tempInvRoutes'     = tempInvRoutes,
    serverFallbacks'   = serverFallbacks,
    staticCalls'       = staticCalls,
    mtlShimPresent'    = mtlShimPresent,
    mtlShimRefs'       = mtlShimRefs,
    baseLibCount'      = baseLibCount,
    hotSubstrAllocs'   = hotSubstrAllocs,
    manifestJsons'     = manifestJsons,
    verifyLoc'         = verifyLoc,
    indexLoc'          = indexLoc,
    protoLoc'          = protoLoc,
    idwrMeshTouched'   = idwrMeshTouched,
    cFilesTouched'     = cFilesTouched,
    lastBucketHit'     = BUCKET_QUORUM,
    lastHttpStatus'    = 200,
    dispatchAllocs'    = 0,
    steps'             = steps + 1,
  }

  action composeReconcileHop = all {
    hopStage == 1,
    hopStage'          = 2,
    activePrimary'     = activePrimary + RECONCILE_DELTA,
    activeFallback'    = activeFallback,
    activeOrders'      = activeOrders + RECONCILE_DELTA,
    activeBuckets'     = activeBuckets,
    parentTopoPrimary' = parentTopoPrimary,
    ctrlProjected'     = ctrlProjected,
    tempInvRoutes'     = tempInvRoutes,
    serverFallbacks'   = serverFallbacks,
    staticCalls'       = staticCalls,
    mtlShimPresent'    = mtlShimPresent,
    mtlShimRefs'       = mtlShimRefs,
    baseLibCount'      = baseLibCount,
    hotSubstrAllocs'   = hotSubstrAllocs,
    manifestJsons'     = manifestJsons,
    verifyLoc'         = verifyLoc,
    indexLoc'          = indexLoc,
    protoLoc'          = protoLoc,
    idwrMeshTouched'   = idwrMeshTouched,
    cFilesTouched'     = cFilesTouched,
    lastBucketHit'     = BUCKET_RECONCILE,
    lastHttpStatus'    = 200,
    dispatchAllocs'    = 0,
    steps'             = steps + 1,
  }

  action composeTopologyHop = all {
    hopStage == 2,
    hopStage'          = 3,
    activePrimary'     = activePrimary + TOPOLOGY_DELTA,
    activeFallback'    = activeFallback,
    activeOrders'      = activeOrders + TOPOLOGY_DELTA,
    activeBuckets'     = 4,
    parentTopoPrimary' = activePrimary + TOPOLOGY_DELTA,
    ctrlProjected'     = 13,
    tempInvRoutes'     = tempInvRoutes,
    serverFallbacks'   = serverFallbacks,
    staticCalls'       = 5,
    mtlShimPresent'    = mtlShimPresent,
    mtlShimRefs'       = mtlShimRefs,
    baseLibCount'      = baseLibCount,
    hotSubstrAllocs'   = hotSubstrAllocs,
    manifestJsons'     = manifestJsons,
    verifyLoc'         = verifyLoc,
    indexLoc'          = indexLoc,
    protoLoc'          = protoLoc,
    idwrMeshTouched'   = idwrMeshTouched,
    cFilesTouched'     = cFilesTouched,
    lastBucketHit'     = BUCKET_TOPOLOGY,
    lastHttpStatus'    = 200,
    dispatchAllocs'    = 0,
    steps'             = steps + 1,
  }

  action composeInventoryHop = all {
    hopStage == 3,
    hopStage'          = 4,
    activePrimary'     = activePrimary + INVENTORY_DELTA,
    activeFallback'    = activeFallback,
    activeOrders'      = activeOrders + INVENTORY_DELTA,
    activeBuckets'     = 5,
    parentTopoPrimary' = parentTopoPrimary, // strictly immutable 20p!
    ctrlProjected'     = FINAL_CTRL_ROUTES,
    tempInvRoutes'     = 0,
    serverFallbacks'   = serverFallbacks,
    staticCalls'       = 6,
    mtlShimPresent'    = mtlShimPresent,
    mtlShimRefs'       = mtlShimRefs,
    baseLibCount'      = baseLibCount,
    hotSubstrAllocs'   = hotSubstrAllocs,
    manifestJsons'     = MANIFEST_JSONS_FINAL,
    verifyLoc'         = verifyLoc,
    indexLoc'          = indexLoc,
    protoLoc'          = 647,
    idwrMeshTouched'   = idwrMeshTouched,
    cFilesTouched'     = cFilesTouched,
    lastBucketHit'     = BUCKET_INVENTORY,
    lastHttpStatus'    = 200,
    dispatchAllocs'    = 0,
    steps'             = steps + 1,
  }

  action dropServerFallback = all {
    hopStage == 4,
    serverFallbacks > 0,
    hopStage'          = hopStage,
    activePrimary'     = activePrimary,
    activeFallback'    = activeFallback,
    activeOrders'      = activeOrders,
    activeBuckets'     = activeBuckets,
    parentTopoPrimary' = parentTopoPrimary,
    ctrlProjected'     = ctrlProjected,
    tempInvRoutes'     = tempInvRoutes,
    serverFallbacks'   = serverFallbacks - 1,
    staticCalls'       = staticCalls,
    mtlShimPresent'    = mtlShimPresent,
    mtlShimRefs'       = mtlShimRefs,
    baseLibCount'      = baseLibCount,
    hotSubstrAllocs'   = hotSubstrAllocs,
    manifestJsons'     = manifestJsons,
    verifyLoc'         = verifyLoc,
    indexLoc'          = indexLoc,
    protoLoc'          = protoLoc,
    idwrMeshTouched'   = idwrMeshTouched,
    cFilesTouched'     = cFilesTouched,
    lastBucketHit'     = lastBucketHit,
    lastHttpStatus'    = 200,
    dispatchAllocs'    = 0,
    steps'             = steps + 1,
  }

  action migrateMtlCaller = all {
    mtlShimRefs > 0,
    hopStage'          = hopStage,
    activePrimary'     = activePrimary,
    activeFallback'    = activeFallback,
    activeOrders'      = activeOrders,
    activeBuckets'     = activeBuckets,
    parentTopoPrimary' = parentTopoPrimary,
    ctrlProjected'     = ctrlProjected,
    tempInvRoutes'     = tempInvRoutes,
    serverFallbacks'   = serverFallbacks,
    staticCalls'       = staticCalls,
    mtlShimPresent'    = mtlShimPresent,
    mtlShimRefs'       = mtlShimRefs - 1,
    baseLibCount'      = baseLibCount,
    hotSubstrAllocs'   = hotSubstrAllocs,
    manifestJsons'     = manifestJsons,
    verifyLoc'         = verifyLoc,
    indexLoc'          = indexLoc,
    protoLoc'          = protoLoc,
    idwrMeshTouched'   = idwrMeshTouched,
    cFilesTouched'     = cFilesTouched,
    lastBucketHit'     = lastBucketHit,
    lastHttpStatus'    = 200,
    dispatchAllocs'    = 0,
    steps'             = steps + 1,
  }

  action deleteMtlShim = all {
    mtlShimPresent == 1,
    mtlShimRefs == 0,
    hopStage'          = hopStage,
    activePrimary'     = activePrimary,
    activeFallback'    = activeFallback,
    activeOrders'      = activeOrders,
    activeBuckets'     = activeBuckets,
    parentTopoPrimary' = parentTopoPrimary,
    ctrlProjected'     = ctrlProjected,
    tempInvRoutes'     = tempInvRoutes,
    serverFallbacks'   = serverFallbacks,
    staticCalls'       = staticCalls,
    mtlShimPresent'    = 0,
    mtlShimRefs'       = 0,
    baseLibCount'      = FINAL_BASE_LIBS,
    hotSubstrAllocs'   = hotSubstrAllocs,
    manifestJsons'     = manifestJsons,
    verifyLoc'         = verifyLoc,
    indexLoc'          = indexLoc,
    protoLoc'          = protoLoc,
    idwrMeshTouched'   = idwrMeshTouched,
    cFilesTouched'     = cFilesTouched,
    lastBucketHit'     = lastBucketHit,
    lastHttpStatus'    = 200,
    dispatchAllocs'    = 0,
    steps'             = steps + 1,
  }

  action eliminateHotSubstr = all {
    hotSubstrAllocs > 0,
    hopStage'          = hopStage,
    activePrimary'     = activePrimary,
    activeFallback'    = activeFallback,
    activeOrders'      = activeOrders,
    activeBuckets'     = activeBuckets,
    parentTopoPrimary' = parentTopoPrimary,
    ctrlProjected'     = ctrlProjected,
    tempInvRoutes'     = tempInvRoutes,
    serverFallbacks'   = serverFallbacks,
    staticCalls'       = staticCalls,
    mtlShimPresent'    = mtlShimPresent,
    mtlShimRefs'       = mtlShimRefs,
    baseLibCount'      = baseLibCount,
    hotSubstrAllocs'   = hotSubstrAllocs - 1,
    manifestJsons'     = manifestJsons,
    verifyLoc'         = 272,
    indexLoc'          = indexLoc,
    protoLoc'          = protoLoc,
    idwrMeshTouched'   = idwrMeshTouched,
    cFilesTouched'     = cFilesTouched,
    lastBucketHit'     = lastBucketHit,
    lastHttpStatus'    = 200,
    dispatchAllocs'    = 0,
    steps'             = steps + 1,
  }

  action dispatchRoute(rid: int, tenantDomain: int, dotdotSmuggle: bool): bool = all {
    rid >= 0 and rid <= 26,
    tenantDomain >= 0 and tenantDomain <= 1001,
    val live = rid < activePrimary or (rid >= 24 and rid <= 26)
    val b    = bucketOfRoute(rid)
    val sealedOk = not(bucketNeedsPostSeal(rid)) or tenantDomain >= 1
    val status =
      if (dotdotSmuggle) 404
      else if (not(live)) 404
      else if (not(sealedOk)) 403
      else 200
    all {
      hopStage'          = hopStage,
      activePrimary'     = activePrimary,
      activeFallback'    = activeFallback,
      activeOrders'      = activeOrders,
      activeBuckets'     = activeBuckets,
      parentTopoPrimary' = parentTopoPrimary,
      ctrlProjected'     = ctrlProjected,
      tempInvRoutes'     = tempInvRoutes,
      serverFallbacks'   = serverFallbacks,
      staticCalls'       = staticCalls,
      mtlShimPresent'    = mtlShimPresent,
      mtlShimRefs'       = mtlShimRefs,
      baseLibCount'      = baseLibCount,
      hotSubstrAllocs'   = hotSubstrAllocs,
      manifestJsons'     = manifestJsons,
      verifyLoc'         = verifyLoc,
      indexLoc'          = indexLoc,
      protoLoc'          = protoLoc,
      idwrMeshTouched'   = idwrMeshTouched,
      cFilesTouched'     = cFilesTouched,
      lastBucketHit'     = b,
      lastHttpStatus'    = status,
      dispatchAllocs'    = if (hotSubstrAllocs == 0) 0 else 1,
      steps'             = steps + 1,
    }
  }

  action step = any {
    composeQuorumHop,
    composeReconcileHop,
    composeTopologyHop,
    composeInventoryHop,
    dropServerFallback,
    migrateMtlCaller,
    deleteMtlShim,
    eliminateHotSubstr,
    nondet rid = 0.to(26).oneOf()
    nondet td  = Set(0, 1, 23, 1001).oneOf()
    nondet smg = Set(false, true).oneOf()
    dispatchRoute(rid, td, smg),
  }

  // 10 Safety Invariants
  val invHopConservation: bool =
    (hopStage == 0 implies activePrimary == 7 and activeOrders == 6 and activeBuckets == 3) and
    (hopStage == 1 implies activePrimary == 12 and activeOrders == 11 and activeBuckets == 3) and
    (hopStage == 2 implies activePrimary == 16 and activeOrders == 15 and activeBuckets == 3) and
    (hopStage == 3 implies activePrimary == 20 and activeOrders == 19 and activeBuckets == 4) and
    (hopStage == 4 implies activePrimary == FINAL_PRIMARY and activeOrders == FINAL_ORDERS and activeBuckets == 5)

  val invFallbackAndTotal: bool =
    activeFallback == FALLBACK_COUNT and
    activePrimary + activeFallback <= FINAL_TOTAL and
    (hopStage == 4 implies activePrimary + activeFallback == FINAL_TOTAL)

  val invParentTopologyImmutable: bool =
    parentTopoPrimary == 20

  val invControlRouteConservation: bool =
    ctrlProjected + tempInvRoutes == FINAL_CTRL_ROUTES and
    (hopStage == 4 implies (ctrlProjected == FINAL_CTRL_ROUTES and tempInvRoutes == 0))

  val invFallbackPurgeSafe: bool =
    serverFallbacks >= 0 and serverFallbacks <= 3 and
    (serverFallbacks < 3 implies hopStage == 4)

  val invStaticDispatchMatchesBuckets: bool =
    (hopStage < 4 implies staticCalls == 5) and
    (hopStage == 4 implies staticCalls == activeBuckets + 1 and staticCalls == 6)

  val invMtlShimSafeDeletion: bool =
    (mtlShimPresent == 0 implies (mtlShimRefs == 0 and baseLibCount == FINAL_BASE_LIBS)) and
    (mtlShimPresent == 1 implies baseLibCount == INITIAL_BASE_LIBS) and
    mtlShimRefs >= 0 and mtlShimRefs <= INITIAL_MTL_REFS

  val invZeroAllocAfterCleanup: bool =
    hotSubstrAllocs >= 0 and hotSubstrAllocs <= INITIAL_SUBSTR and
    (hotSubstrAllocs == 0 implies dispatchAllocs == 0)

  val invCanonicalJsonAndHeadroom: bool =
    (hopStage == 4 implies manifestJsons + PLATFORM_JSONS + INFERENCE_JSONS == 60) and
    (hopStage < 4 implies manifestJsons + PLATFORM_JSONS + INFERENCE_JSONS == 59) and
    verifyLoc < 300 and indexLoc < 620 and protoLoc < 680 and
    verifyLoc < MAX_MODULE_LOC and indexLoc < MAX_MODULE_LOC and protoLoc < MAX_MODULE_LOC

  val invBoundariesAndStatus: bool =
    idwrMeshTouched == 0 and cFilesTouched == 0 and
    lastBucketHit >= 0 and lastBucketHit <= 5 and
    (lastHttpStatus == 200 or lastHttpStatus == 403 or lastHttpStatus == 404) and
    isControlBucket(BUCKET_INVENTORY) and not(isControlBucket(BUCKET_HANDOFF)) and
    not(isControlBucket(BUCKET_PROTOCOL))

  val invAll: bool = all {
    invHopConservation,
    invFallbackAndTotal,
    invParentTopologyImmutable,
    invControlRouteConservation,
    invFallbackPurgeSafe,
    invStaticDispatchMatchesBuckets,
    invMtlShimSafeDeletion,
    invZeroAllocAfterCleanup,
    invCanonicalJsonAndHeadroom,
    invBoundariesAndStatus,
  }
}
