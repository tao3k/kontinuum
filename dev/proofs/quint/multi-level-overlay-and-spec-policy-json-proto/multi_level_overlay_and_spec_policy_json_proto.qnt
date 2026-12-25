// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0146 (REQ-JPROTO-26..30) Pure-Integer State-Space Safety Model:
//   1. Lossless multi-level POO overlay accumulation (`compose-island-overlay`):
//      extending an already-extended island prototype accumulates `extra-routes`
//      across arbitrary depth without mutating parent prototypes, unless the child
//      explicitly overrides the base `routes` slot.
//   2. Protocol-bridge primary-before-fallback ordering invariant and disjoint
//      path classification across protocol (1), handoff (2), and quorum (3) sets.
//   3. Lazy per-instance index memoization for Island-2, Island-3, router, and
//      bridge prototypes: child `.extend` mutations never taint parent caches.
//   4. 3-level delta speculation policy inheritance (`base -> hybrid-ssm ->
//      {moe, tight-mem}`) with Lean Thm 9 sparse SSM checkpoint ring bounds.
//   5. Strict zero-digit / layering / boundary governance (`IDWR_MESH=0`, `C=0`,
//      `README=0`, `56` canonical zero-digit JSON prototypes, `0` orphans).

module multi_level_overlay_and_spec_policy_json_proto {
  // Pure integer constants (i64-safe for `--backend=rust`, zero Set[str])
  pure val ROUTER_BASE_ENTRIES = 22
  pure val ROUTER_ROLLOUT_OV   = 5
  pure val BRIDGE_BASE_PRIMARY = 7
  pure val BRIDGE_BASE_HANDOFF = 4
  pure val BRIDGE_BASE_FALL    = 3
  pure val BRIDGE_QUORUM_OV    = 5
  pure val CORE_MANIFEST_TOTAL = 64

  pure val TAG_PROTOCOL = 1
  pure val TAG_HANDOFF  = 2
  pure val TAG_QUORUM   = 3

  pure val SPEC_TOTAL_FIELDS = 25
  pure val SPEC_MAX_W_ABI    = 63
  pure val SSM_SLOT_BYTES    = 44826624
  pure val MIB_BYTES         = 1048576

  pure val CANON_MANIFEST = 14
  pure val CANON_PLATFORM = 6
  pure val CANON_INFER    = 36
  pure val CANON_TOTAL    = 56

  pure val MAX_OVERLAY_DEPTH = 6

  // State variables (all pure integers / integer maps / booleans)
  var parentRouterCount: int
  var routerRolloutCount: int
  var activeRouterDepth: int
  var activeRouterBase: int
  var activeRouterExtra: int
  var activeRouterCacheCount: int
  var activeRouterCacheDirty: bool

  var parentBridgePrimary: int
  var parentBridgeFallback: int
  var bridgeHandoffCount: int
  var bridgeQuorumCount: int
  var bridgeExtraPrimary: int
  var bridgeOrderCount: int
  var bridgePrimaryBeforeFallback: bool
  var idwrDispatcherPresent: bool

  var i2ParentRoutes: int
  var i2ChildExtra: int
  var i3ParentRoutes: int
  var i3ChildExtra: int

  // Active route classification counters (route IDs 1..15)
  var routeTagMap: int -> int

  // Speculation policy 3-level delta inheritance state
  // presetId: 0=gqa-base, 1=hybrid-ssm, 2=hybrid-ssm-moe, 3=tight-mem
  var activeSpecPreset: int
  var activeSpecMaxW: int
  var activeSpecStrideLow: int
  var activeSpecStrideHigh: int
  var activeSpecRingMib: int
  var activeSpecDeltaFields: int
  var activeSpecInheritedFields: int
  var rejectedBadSpecs: int
  var rejectedTraversedPaths: int
  var rejectedUnsealedQuorumPosts: int

  // Governance counters
  var canonicalJsonCount: int
  var orphanJsonCount: int
  var idwrMeshEdited: int
  var cFilesEdited: int
  var readmeEdited: int
  var hardcodedQuorumBranches: int

  pure def ceilDiv(w: int, s: int): int =
    if (w <= 0) 0 else ((w + s - 1) / s)

  pure def strideForW(w: int, sLow: int, sHigh: int, thresh: int): int =
    if (1 + w > thresh) sHigh else sLow

  pure val initialBridgeTags: int -> int =
    // 1..3: ADR-0139 primary protocol; 4..7: ADR-0141 handoff;
    // 8..12: ADR-0143 quorum; 13..15: ADR-0139 fallback protocol
    1.to(15).mapBy(i =>
      if (i >= 4 and i <= 7) TAG_HANDOFF
      else if (i >= 8 and i <= 12) TAG_QUORUM
      else TAG_PROTOCOL
    )

  action init = all {
    parentRouterCount' = ROUTER_BASE_ENTRIES,
    routerRolloutCount' = ROUTER_BASE_ENTRIES + ROUTER_ROLLOUT_OV,
    activeRouterDepth' = 1,
    activeRouterBase' = ROUTER_BASE_ENTRIES,
    activeRouterExtra' = ROUTER_ROLLOUT_OV,
    activeRouterCacheCount' = ROUTER_BASE_ENTRIES + ROUTER_ROLLOUT_OV,
    activeRouterCacheDirty' = false,

    parentBridgePrimary' = BRIDGE_BASE_PRIMARY,
    parentBridgeFallback' = BRIDGE_BASE_FALL,
    bridgeHandoffCount' = BRIDGE_BASE_HANDOFF,
    bridgeQuorumCount' = BRIDGE_QUORUM_OV,
    bridgeExtraPrimary' = BRIDGE_QUORUM_OV,
    bridgeOrderCount' = 6 + BRIDGE_QUORUM_OV,
    bridgePrimaryBeforeFallback' = true,
    idwrDispatcherPresent' = true,

    i2ParentRoutes' = 32,
    i2ChildExtra' = 0,
    i3ParentRoutes' = 25,
    i3ChildExtra' = 0,

    routeTagMap' = initialBridgeTags,

    activeSpecPreset' = 0,
    activeSpecMaxW' = 63,
    activeSpecStrideLow' = 1,
    activeSpecStrideHigh' = 1,
    activeSpecRingMib' = 512,
    activeSpecDeltaFields' = 25,
    activeSpecInheritedFields' = 0,
    rejectedBadSpecs' = 0,
    rejectedTraversedPaths' = 0,
    rejectedUnsealedQuorumPosts' = 0,

    canonicalJsonCount' = CANON_TOTAL,
    orphanJsonCount' = 0,
    idwrMeshEdited' = 0,
    cFilesEdited' = 0,
    readmeEdited' = 0,
    hardcodedQuorumBranches' = 0,
  }

  // Action 1: Extend active cluster router prototype with `k` extra routes (lossless accumulation)
  action extendRouterOverlay(k: int): bool = all {
    activeRouterDepth < MAX_OVERLAY_DEPTH,
    k >= 1 and k <= 3,
    activeRouterDepth' = activeRouterDepth + 1,
    activeRouterExtra' = activeRouterExtra + k,
    activeRouterCacheDirty' = true,
    // Parent prototypes remain completely untouched!
    parentRouterCount' = parentRouterCount,
    routerRolloutCount' = routerRolloutCount,
    activeRouterBase' = activeRouterBase,
    activeRouterCacheCount' = activeRouterCacheCount,
    parentBridgePrimary' = parentBridgePrimary,
    parentBridgeFallback' = parentBridgeFallback,
    bridgeHandoffCount' = bridgeHandoffCount,
    bridgeQuorumCount' = bridgeQuorumCount,
    bridgeExtraPrimary' = bridgeExtraPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgePrimaryBeforeFallback' = bridgePrimaryBeforeFallback,
    idwrDispatcherPresent' = idwrDispatcherPresent,
    i2ParentRoutes' = i2ParentRoutes,
    i2ChildExtra' = i2ChildExtra,
    i3ParentRoutes' = i3ParentRoutes,
    i3ChildExtra' = i3ChildExtra,
    routeTagMap' = routeTagMap,
    activeSpecPreset' = activeSpecPreset,
    activeSpecMaxW' = activeSpecMaxW,
    activeSpecStrideLow' = activeSpecStrideLow,
    activeSpecStrideHigh' = activeSpecStrideHigh,
    activeSpecRingMib' = activeSpecRingMib,
    activeSpecDeltaFields' = activeSpecDeltaFields,
    activeSpecInheritedFields' = activeSpecInheritedFields,
    rejectedBadSpecs' = rejectedBadSpecs,
    rejectedTraversedPaths' = rejectedTraversedPaths,
    rejectedUnsealedQuorumPosts' = rejectedUnsealedQuorumPosts,
    canonicalJsonCount' = canonicalJsonCount,
    orphanJsonCount' = orphanJsonCount,
    idwrMeshEdited' = idwrMeshEdited,
    cFilesEdited' = cFilesEdited,
    readmeEdited' = readmeEdited,
    hardcodedQuorumBranches' = hardcodedQuorumBranches,
  }

  // Action 2: Explicitly replace base `routes` slot (resets prior accumulated `extra-routes`)
  action replaceRouterBase(newBase: int, addExtra: int): bool = all {
    activeRouterDepth < MAX_OVERLAY_DEPTH,
    newBase >= 5 and newBase <= 30,
    addExtra >= 0 and addExtra <= 2,
    activeRouterDepth' = activeRouterDepth + 1,
    activeRouterBase' = newBase,
    activeRouterExtra' = addExtra,
    activeRouterCacheDirty' = true,
    // Immutable parent prototypes stay untouched!
    parentRouterCount' = parentRouterCount,
    routerRolloutCount' = routerRolloutCount,
    activeRouterCacheCount' = activeRouterCacheCount,
    parentBridgePrimary' = parentBridgePrimary,
    parentBridgeFallback' = parentBridgeFallback,
    bridgeHandoffCount' = bridgeHandoffCount,
    bridgeQuorumCount' = bridgeQuorumCount,
    bridgeExtraPrimary' = bridgeExtraPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgePrimaryBeforeFallback' = bridgePrimaryBeforeFallback,
    idwrDispatcherPresent' = idwrDispatcherPresent,
    i2ParentRoutes' = i2ParentRoutes,
    i2ChildExtra' = i2ChildExtra,
    i3ParentRoutes' = i3ParentRoutes,
    i3ChildExtra' = i3ChildExtra,
    routeTagMap' = routeTagMap,
    activeSpecPreset' = activeSpecPreset,
    activeSpecMaxW' = activeSpecMaxW,
    activeSpecStrideLow' = activeSpecStrideLow,
    activeSpecStrideHigh' = activeSpecStrideHigh,
    activeSpecRingMib' = activeSpecRingMib,
    activeSpecDeltaFields' = activeSpecDeltaFields,
    activeSpecInheritedFields' = activeSpecInheritedFields,
    rejectedBadSpecs' = rejectedBadSpecs,
    rejectedTraversedPaths' = rejectedTraversedPaths,
    rejectedUnsealedQuorumPosts' = rejectedUnsealedQuorumPosts,
    canonicalJsonCount' = canonicalJsonCount,
    orphanJsonCount' = orphanJsonCount,
    idwrMeshEdited' = idwrMeshEdited,
    cFilesEdited' = cFilesEdited,
    readmeEdited' = readmeEdited,
    hardcodedQuorumBranches' = hardcodedQuorumBranches,
  }

  // Action 3: Force lazy `compiled-surface` memoization on child router prototype
  action forceRouterLazyCache = all {
    activeRouterCacheDirty,
    activeRouterCacheCount' = activeRouterBase + activeRouterExtra,
    activeRouterCacheDirty' = false,
    parentRouterCount' = parentRouterCount,
    routerRolloutCount' = routerRolloutCount,
    activeRouterDepth' = activeRouterDepth,
    activeRouterBase' = activeRouterBase,
    activeRouterExtra' = activeRouterExtra,
    parentBridgePrimary' = parentBridgePrimary,
    parentBridgeFallback' = parentBridgeFallback,
    bridgeHandoffCount' = bridgeHandoffCount,
    bridgeQuorumCount' = bridgeQuorumCount,
    bridgeExtraPrimary' = bridgeExtraPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgePrimaryBeforeFallback' = bridgePrimaryBeforeFallback,
    idwrDispatcherPresent' = idwrDispatcherPresent,
    i2ParentRoutes' = i2ParentRoutes,
    i2ChildExtra' = i2ChildExtra,
    i3ParentRoutes' = i3ParentRoutes,
    i3ChildExtra' = i3ChildExtra,
    routeTagMap' = routeTagMap,
    activeSpecPreset' = activeSpecPreset,
    activeSpecMaxW' = activeSpecMaxW,
    activeSpecStrideLow' = activeSpecStrideLow,
    activeSpecStrideHigh' = activeSpecStrideHigh,
    activeSpecRingMib' = activeSpecRingMib,
    activeSpecDeltaFields' = activeSpecDeltaFields,
    activeSpecInheritedFields' = activeSpecInheritedFields,
    rejectedBadSpecs' = rejectedBadSpecs,
    rejectedTraversedPaths' = rejectedTraversedPaths,
    rejectedUnsealedQuorumPosts' = rejectedUnsealedQuorumPosts,
    canonicalJsonCount' = canonicalJsonCount,
    orphanJsonCount' = orphanJsonCount,
    idwrMeshEdited' = idwrMeshEdited,
    cFilesEdited' = cFilesEdited,
    readmeEdited' = readmeEdited,
    hardcodedQuorumBranches' = hardcodedQuorumBranches,
  }

  // Action 4: Extend protocol bridge with primary overlay route (partition keeps primary < fallback)
  action extendBridgePrimary(k: int): bool = all {
    bridgeExtraPrimary + k <= 12,
    k >= 1 and k <= 2,
    bridgeExtraPrimary' = bridgeExtraPrimary + k,
    bridgeOrderCount' = bridgeOrderCount + k,
    bridgePrimaryBeforeFallback' = true,
    parentRouterCount' = parentRouterCount,
    routerRolloutCount' = routerRolloutCount,
    activeRouterDepth' = activeRouterDepth,
    activeRouterBase' = activeRouterBase,
    activeRouterExtra' = activeRouterExtra,
    activeRouterCacheCount' = activeRouterCacheCount,
    activeRouterCacheDirty' = activeRouterCacheDirty,
    parentBridgePrimary' = parentBridgePrimary,
    parentBridgeFallback' = parentBridgeFallback,
    bridgeHandoffCount' = bridgeHandoffCount,
    bridgeQuorumCount' = bridgeQuorumCount,
    idwrDispatcherPresent' = idwrDispatcherPresent,
    i2ParentRoutes' = i2ParentRoutes,
    i2ChildExtra' = i2ChildExtra,
    i3ParentRoutes' = i3ParentRoutes,
    i3ChildExtra' = i3ChildExtra,
    routeTagMap' = routeTagMap,
    activeSpecPreset' = activeSpecPreset,
    activeSpecMaxW' = activeSpecMaxW,
    activeSpecStrideLow' = activeSpecStrideLow,
    activeSpecStrideHigh' = activeSpecStrideHigh,
    activeSpecRingMib' = activeSpecRingMib,
    activeSpecDeltaFields' = activeSpecDeltaFields,
    activeSpecInheritedFields' = activeSpecInheritedFields,
    rejectedBadSpecs' = rejectedBadSpecs,
    rejectedTraversedPaths' = rejectedTraversedPaths,
    rejectedUnsealedQuorumPosts' = rejectedUnsealedQuorumPosts,
    canonicalJsonCount' = canonicalJsonCount,
    orphanJsonCount' = orphanJsonCount,
    idwrMeshEdited' = idwrMeshEdited,
    cFilesEdited' = cFilesEdited,
    readmeEdited' = readmeEdited,
    hardcodedQuorumBranches' = hardcodedQuorumBranches,
  }

  // Action 5: Toggle Island-3 dispatcher presence & probe unsealed POST / multi-segment traversal
  action probeBridgeSecurity(present: bool, unsealed: bool, multiSeg: bool): bool = all {
    idwrDispatcherPresent' = present,
    rejectedUnsealedQuorumPosts' =
      if (unsealed and rejectedUnsealedQuorumPosts < 1000) rejectedUnsealedQuorumPosts + 1
      else rejectedUnsealedQuorumPosts,
    rejectedTraversedPaths' =
      if (multiSeg and rejectedTraversedPaths < 1000) rejectedTraversedPaths + 1
      else rejectedTraversedPaths,
    parentRouterCount' = parentRouterCount,
    routerRolloutCount' = routerRolloutCount,
    activeRouterDepth' = activeRouterDepth,
    activeRouterBase' = activeRouterBase,
    activeRouterExtra' = activeRouterExtra,
    activeRouterCacheCount' = activeRouterCacheCount,
    activeRouterCacheDirty' = activeRouterCacheDirty,
    parentBridgePrimary' = parentBridgePrimary,
    parentBridgeFallback' = parentBridgeFallback,
    bridgeHandoffCount' = bridgeHandoffCount,
    bridgeQuorumCount' = bridgeQuorumCount,
    bridgeExtraPrimary' = bridgeExtraPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgePrimaryBeforeFallback' = bridgePrimaryBeforeFallback,
    i2ParentRoutes' = i2ParentRoutes,
    i2ChildExtra' = i2ChildExtra,
    i3ParentRoutes' = i3ParentRoutes,
    i3ChildExtra' = i3ChildExtra,
    routeTagMap' = routeTagMap,
    activeSpecPreset' = activeSpecPreset,
    activeSpecMaxW' = activeSpecMaxW,
    activeSpecStrideLow' = activeSpecStrideLow,
    activeSpecStrideHigh' = activeSpecStrideHigh,
    activeSpecRingMib' = activeSpecRingMib,
    activeSpecDeltaFields' = activeSpecDeltaFields,
    activeSpecInheritedFields' = activeSpecInheritedFields,
    rejectedBadSpecs' = rejectedBadSpecs,
    canonicalJsonCount' = canonicalJsonCount,
    orphanJsonCount' = orphanJsonCount,
    idwrMeshEdited' = idwrMeshEdited,
    cFilesEdited' = cFilesEdited,
    readmeEdited' = readmeEdited,
    hardcodedQuorumBranches' = hardcodedQuorumBranches,
  }

  // Action 6: Extend Island-2 or Island-3 child prototype without mutating parent
  action extendCoreIslandChild(isI2: bool, k: int): bool = all {
    k >= 1 and k <= 2,
    if (isI2) i2ChildExtra + k <= 8 else i3ChildExtra + k <= 8,
    i2ChildExtra' = if (isI2) i2ChildExtra + k else i2ChildExtra,
    i3ChildExtra' = if (not(isI2)) i3ChildExtra + k else i3ChildExtra,
    i2ParentRoutes' = i2ParentRoutes,
    i3ParentRoutes' = i3ParentRoutes,
    parentRouterCount' = parentRouterCount,
    routerRolloutCount' = routerRolloutCount,
    activeRouterDepth' = activeRouterDepth,
    activeRouterBase' = activeRouterBase,
    activeRouterExtra' = activeRouterExtra,
    activeRouterCacheCount' = activeRouterCacheCount,
    activeRouterCacheDirty' = activeRouterCacheDirty,
    parentBridgePrimary' = parentBridgePrimary,
    parentBridgeFallback' = parentBridgeFallback,
    bridgeHandoffCount' = bridgeHandoffCount,
    bridgeQuorumCount' = bridgeQuorumCount,
    bridgeExtraPrimary' = bridgeExtraPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgePrimaryBeforeFallback' = bridgePrimaryBeforeFallback,
    idwrDispatcherPresent' = idwrDispatcherPresent,
    routeTagMap' = routeTagMap,
    activeSpecPreset' = activeSpecPreset,
    activeSpecMaxW' = activeSpecMaxW,
    activeSpecStrideLow' = activeSpecStrideLow,
    activeSpecStrideHigh' = activeSpecStrideHigh,
    activeSpecRingMib' = activeSpecRingMib,
    activeSpecDeltaFields' = activeSpecDeltaFields,
    activeSpecInheritedFields' = activeSpecInheritedFields,
    rejectedBadSpecs' = rejectedBadSpecs,
    rejectedTraversedPaths' = rejectedTraversedPaths,
    rejectedUnsealedQuorumPosts' = rejectedUnsealedQuorumPosts,
    canonicalJsonCount' = canonicalJsonCount,
    orphanJsonCount' = orphanJsonCount,
    idwrMeshEdited' = idwrMeshEdited,
    cFilesEdited' = cFilesEdited,
    readmeEdited' = readmeEdited,
    hardcodedQuorumBranches' = hardcodedQuorumBranches,
  }

  // Action 7: Switch among the 4 canonical 3-level delta speculation policy prototypes
  action selectSpecPreset(pid: int): bool = all {
    pid >= 0 and pid <= 3,
    activeSpecPreset' = pid,
    activeSpecMaxW' = if (pid == 2) 6 else if (pid == 3) 15 else 63,
    activeSpecStrideLow' = if (pid == 0) 1 else 4,
    activeSpecStrideHigh' = if (pid == 0) 1 else 8,
    activeSpecRingMib' = if (pid >= 2) 256 else 512,
    activeSpecDeltaFields' = if (pid == 0) 25 else if (pid == 1) 9 else 5,
    activeSpecInheritedFields' = if (pid == 0) 0 else if (pid == 1) 16 else 20,
    parentRouterCount' = parentRouterCount,
    routerRolloutCount' = routerRolloutCount,
    activeRouterDepth' = activeRouterDepth,
    activeRouterBase' = activeRouterBase,
    activeRouterExtra' = activeRouterExtra,
    activeRouterCacheCount' = activeRouterCacheCount,
    activeRouterCacheDirty' = activeRouterCacheDirty,
    parentBridgePrimary' = parentBridgePrimary,
    parentBridgeFallback' = parentBridgeFallback,
    bridgeHandoffCount' = bridgeHandoffCount,
    bridgeQuorumCount' = bridgeQuorumCount,
    bridgeExtraPrimary' = bridgeExtraPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgePrimaryBeforeFallback' = bridgePrimaryBeforeFallback,
    idwrDispatcherPresent' = idwrDispatcherPresent,
    i2ParentRoutes' = i2ParentRoutes,
    i2ChildExtra' = i2ChildExtra,
    i3ParentRoutes' = i3ParentRoutes,
    i3ChildExtra' = i3ChildExtra,
    routeTagMap' = routeTagMap,
    rejectedBadSpecs' = rejectedBadSpecs,
    rejectedTraversedPaths' = rejectedTraversedPaths,
    rejectedUnsealedQuorumPosts' = rejectedUnsealedQuorumPosts,
    canonicalJsonCount' = canonicalJsonCount,
    orphanJsonCount' = orphanJsonCount,
    idwrMeshEdited' = idwrMeshEdited,
    cFilesEdited' = cFilesEdited,
    readmeEdited' = readmeEdited,
    hardcodedQuorumBranches' = hardcodedQuorumBranches,
  }

  // Action 8: Fail-closed rejection of invalid speculation delta overlay (ABI or Lean Thm 9 breach)
  action rejectInvalidSpecOverlay(candW: int, candStride: int, candRingMib: int): bool = all {
    rejectedBadSpecs < 1000,
    (candW <= 0 or candW > SPEC_MAX_W_ABI or candStride <= 0 or
      (ceilDiv(candW, candStride) * SSM_SLOT_BYTES > candRingMib * MIB_BYTES)),
    rejectedBadSpecs' = rejectedBadSpecs + 1,
    activeSpecPreset' = activeSpecPreset,
    activeSpecMaxW' = activeSpecMaxW,
    activeSpecStrideLow' = activeSpecStrideLow,
    activeSpecStrideHigh' = activeSpecStrideHigh,
    activeSpecRingMib' = activeSpecRingMib,
    activeSpecDeltaFields' = activeSpecDeltaFields,
    activeSpecInheritedFields' = activeSpecInheritedFields,
    parentRouterCount' = parentRouterCount,
    routerRolloutCount' = routerRolloutCount,
    activeRouterDepth' = activeRouterDepth,
    activeRouterBase' = activeRouterBase,
    activeRouterExtra' = activeRouterExtra,
    activeRouterCacheCount' = activeRouterCacheCount,
    activeRouterCacheDirty' = activeRouterCacheDirty,
    parentBridgePrimary' = parentBridgePrimary,
    parentBridgeFallback' = parentBridgeFallback,
    bridgeHandoffCount' = bridgeHandoffCount,
    bridgeQuorumCount' = bridgeQuorumCount,
    bridgeExtraPrimary' = bridgeExtraPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgePrimaryBeforeFallback' = bridgePrimaryBeforeFallback,
    idwrDispatcherPresent' = idwrDispatcherPresent,
    i2ParentRoutes' = i2ParentRoutes,
    i2ChildExtra' = i2ChildExtra,
    i3ParentRoutes' = i3ParentRoutes,
    i3ChildExtra' = i3ChildExtra,
    routeTagMap' = routeTagMap,
    rejectedTraversedPaths' = rejectedTraversedPaths,
    rejectedUnsealedQuorumPosts' = rejectedUnsealedQuorumPosts,
    canonicalJsonCount' = canonicalJsonCount,
    orphanJsonCount' = orphanJsonCount,
    idwrMeshEdited' = idwrMeshEdited,
    cFilesEdited' = cFilesEdited,
    readmeEdited' = readmeEdited,
    hardcodedQuorumBranches' = hardcodedQuorumBranches,
  }

  action step = any {
    nondet k = oneOf(1.to(3))
    extendRouterOverlay(k),
    nondet nb = oneOf(Set(5, 12, 22, 30))
    nondet ae = oneOf(0.to(2))
    replaceRouterBase(nb, ae),
    forceRouterLazyCache,
    nondet bk = oneOf(1.to(2))
    extendBridgePrimary(bk),
    nondet pr = oneOf(Set(false, true))
    nondet us = oneOf(Set(false, true))
    nondet ms = oneOf(Set(false, true))
    probeBridgeSecurity(pr, us, ms),
    nondet i2 = oneOf(Set(false, true))
    nondet ik = oneOf(1.to(2))
    extendCoreIslandChild(i2, ik),
    nondet pid = oneOf(0.to(3))
    selectSpecPreset(pid),
    nondet cw = oneOf(Set(0, 63, 64))
    nondet cs = oneOf(Set(0, 1, 2))
    nondet cm = oneOf(Set(64, 256, 512))
    rejectInvalidSpecOverlay(cw, cs, cm),
  }

  // 10 Safety Invariants
  val invParentsImmutable =
    parentRouterCount == ROUTER_BASE_ENTRIES and
    routerRolloutCount == ROUTER_BASE_ENTRIES + ROUTER_ROLLOUT_OV and
    parentBridgePrimary == BRIDGE_BASE_PRIMARY and
    parentBridgeFallback == BRIDGE_BASE_FALL and
    i2ParentRoutes == 32 and
    i3ParentRoutes == 25

  val invRouterCacheConsistent =
    activeRouterDepth >= 1 and
    activeRouterDepth <= MAX_OVERLAY_DEPTH and
    activeRouterExtra >= 0 and
    (not(activeRouterCacheDirty) implies (activeRouterCacheCount == activeRouterBase + activeRouterExtra))

  val invBridgeOrderAndCounts =
    bridgePrimaryBeforeFallback and
    bridgeHandoffCount == 4 and
    bridgeQuorumCount == 5 and
    bridgeExtraPrimary >= BRIDGE_QUORUM_OV and
    bridgeOrderCount == 6 + bridgeExtraPrimary

  val invBridgeTagsDisjoint =
    1.to(15).forall(i =>
      val t = routeTagMap.get(i)
      (t == TAG_PROTOCOL or t == TAG_HANDOFF or t == TAG_QUORUM) and
      not(t == TAG_HANDOFF and t == TAG_QUORUM) and
      not(t == TAG_PROTOCOL and t == TAG_QUORUM) and
      not(t == TAG_PROTOCOL and t == TAG_HANDOFF)
    ) and
    4.to(7).forall(i => routeTagMap.get(i) == TAG_HANDOFF) and
    8.to(12).forall(i => routeTagMap.get(i) == TAG_QUORUM)

  val invCoreDisjointTotal =
    7 + i2ParentRoutes + i3ParentRoutes == CORE_MANIFEST_TOTAL

  val invChildIslandsBounded =
    i2ChildExtra >= 0 and i2ChildExtra <= 8 and
    i3ChildExtra >= 0 and i3ChildExtra <= 8

  val invSpecFieldConservation =
    activeSpecDeltaFields + activeSpecInheritedFields == SPEC_TOTAL_FIELDS and
    activeSpecMaxW >= 1 and activeSpecMaxW <= SPEC_MAX_W_ABI

  val invSpecSsmRingFits =
    (activeSpecPreset >= 1) implies (
      val s = strideForW(activeSpecMaxW, activeSpecStrideLow, activeSpecStrideHigh, 32)
      ceilDiv(activeSpecMaxW, s) * SSM_SLOT_BYTES <= activeSpecRingMib * MIB_BYTES
    )

  val invRejectCountersMonotone =
    rejectedBadSpecs >= 0 and
    rejectedTraversedPaths >= 0 and
    rejectedUnsealedQuorumPosts >= 0

  val invGovernanceBoundaries =
    canonicalJsonCount == CANON_MANIFEST + CANON_PLATFORM + CANON_INFER and
    canonicalJsonCount == 56 and
    orphanJsonCount == 0 and
    idwrMeshEdited == 0 and
    cFilesEdited == 0 and
    readmeEdited == 0 and
    hardcodedQuorumBranches == 0

  val invAll =
    invParentsImmutable and
    invRouterCacheConsistent and
    invBridgeOrderAndCounts and
    invBridgeTagsDisjoint and
    invCoreDisjointTotal and
    invChildIslandsBounded and
    invSpecFieldConservation and
    invSpecSsmRingFits and
    invRejectCountersMonotone and
    invGovernanceBoundaries
}
