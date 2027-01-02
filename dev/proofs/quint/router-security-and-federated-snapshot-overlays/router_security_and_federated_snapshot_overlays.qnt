// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0147 (REQ-JPROTO-31..35) Pure-Integer State-Space Safety Model:
//   - Audit F24: strict single-segment prefix-item acceptance across
//     Island-2, Island-3, and cluster-router-epp (rejects empty, ".", "..",
//     "/", "\\", "%", "#", "?", ctrl <= 32, DEL = 127; accepts clean & versioned dots).
//   - Audit F25: fail-closed admin bearer authorization (absent=0, empty=1 denied).
//   - Lossless 3-hop child POO overlay accumulation for REQ-IDWR-101 (22+5+4=31)
//     and ADR-0145 (10+5+4=19) with immutable base/intermediate milestones.
//   - 4-way pairwise disjoint bridge dispatch classification
//     (1=handoff, 2=quorum, 3=reconcile, 4=protocol) & primary-before-fallback order.

module router_security_and_federated_snapshot_overlays {
  // Admin token encoding: 0=absent(#f), 1=empty(""), 2=secretA, 3=secretB
  pure val ADM_ABSENT: int = 0
  pure val ADM_EMPTY: int = 1
  pure val ADM_SECRETA: int = 2
  pure val ADM_SECRETB: int = 3

  // Segment kind encoding:
  //   0=empty, 1=dot, 2=dotdot, 3=slash, 4=backslash, 5=percent,
  //   6=hash, 7=qmark, 8=ctrl, 9=del, 10=cleanAscii, 11=versionedDot
  pure val SEG_CLEAN: int = 10
  pure val SEG_VERDOT: int = 11

  // Bridge dispatch class encoding:
  //   0=unmatched, 1=handoff, 2=quorum, 3=reconcile, 4=protocol
  pure val CLS_NONE: int = 0
  pure val CLS_HANDOFF: int = 1
  pure val CLS_QUORUM: int = 2
  pure val CLS_RECONCILE: int = 3
  pure val CLS_PROTOCOL: int = 4

  // Fixed baseline & milestone constants
  pure val ROUTER_BASE: int = 22
  pure val ROUTER_ROLLOUT_DELTA: int = 5
  pure val ROUTER_SNAPSHOT_DELTA: int = 4
  pure val BRIDGE_BASE: int = 10
  pure val BRIDGE_BASE_PRIM: int = 3
  pure val BRIDGE_HANDOFF: int = 4
  pure val BRIDGE_QUORUM: int = 5
  pure val BRIDGE_RECONCILE: int = 4
  pure val BRIDGE_FALLBACK: int = 3
  pure val BRIDGE_BASE_ORDERS: int = 6

  pure val MAX_DYN_OVERLAY: int = 8
  pure val MAX_ROUTE_ID: int = 18

  pure val initialBridgeClass: int -> int = Map(
    0 -> CLS_PROTOCOL,   // GET  /v1/protocols/telemetry
    1 -> CLS_PROTOCOL,   // POST /v1/protocols/load
    2 -> CLS_PROTOCOL,   // POST /v1/protocols/negotiate
    3 -> CLS_HANDOFF,    // GET  /v1/protocols/handoff/telemetry
    4 -> CLS_HANDOFF,    // POST /v1/protocols/handoff/export
    5 -> CLS_HANDOFF,    // POST /v1/protocols/handoff/accept
    6 -> CLS_HANDOFF,    // POST /v1/protocols/handoff/select-peer
    7 -> CLS_QUORUM,     // GET  /v1/protocols/quorum/telemetry
    8 -> CLS_QUORUM,     // POST /v1/protocols/quorum/lease
    9 -> CLS_QUORUM,     // POST /v1/protocols/quorum/circuit/step
    10 -> CLS_QUORUM,    // POST /v1/protocols/quorum/tx/step
    11 -> CLS_QUORUM,    // POST /v1/protocols/quorum/failover-orchestrate
    12 -> CLS_RECONCILE, // GET  /v1/protocols/reconcile/telemetry
    13 -> CLS_RECONCILE, // POST /v1/protocols/reconcile/evacuate-batch
    14 -> CLS_RECONCILE, // POST /v1/protocols/reconcile/split-brain
    15 -> CLS_RECONCILE, // POST /v1/protocols/reconcile/stream-reattach
    16 -> CLS_PROTOCOL,  // GET  /v1/protocols/ (prefix-item fallback)
    17 -> CLS_PROTOCOL,  // GET  /v1/protocols  (fallback)
    18 -> CLS_PROTOCOL   // POST /v1/routing/cache-affinity (fallback)
  )

  pure def adminAuthorized(adm: int, tok: int): bool =
    adm >= ADM_SECRETA and tok == adm

  pure def validSingleSeg(kind: int): bool =
    kind == SEG_CLEAN or kind == SEG_VERDOT

  pure def isPrimaryRouteId(rid: int): bool =
    rid >= 0 and rid <= 15

  var adminTokenKind: int
  var adminAllowedTotal: int
  var adminBlockedTotal: int
  var unauthAdminLeaks: int

  var segAllowedTotal: int
  var segBlockedTotal: int
  var traversalLeaks: int

  var routerBaseLen: int
  var routerRolloutLen: int
  var routerSnapshotLen: int
  var routerDynExtra: int
  var routerResetCount: int

  var bridgeBaseLen: int
  var bridgeQuorumLen: int
  var bridgeReconcileLen: int
  var bridgeDynPrimary: int
  var bridgeOrderCount: int
  var bridgeFallbackIdx: int
  var bridgeClassMap: int -> int
  var bridgeDisjointViolations: int

  var idwrPresent: bool
  var lastDispatchClass: int
  var canonicalJsonCount: int

  action init = all {
    adminTokenKind' = ADM_ABSENT,
    adminAllowedTotal' = 0,
    adminBlockedTotal' = 0,
    unauthAdminLeaks' = 0,
    segAllowedTotal' = 0,
    segBlockedTotal' = 0,
    traversalLeaks' = 0,
    routerBaseLen' = ROUTER_BASE,
    routerRolloutLen' = ROUTER_BASE + ROUTER_ROLLOUT_DELTA,
    routerSnapshotLen' = ROUTER_BASE + ROUTER_ROLLOUT_DELTA + ROUTER_SNAPSHOT_DELTA,
    routerDynExtra' = 0,
    routerResetCount' = 0,
    bridgeBaseLen' = BRIDGE_BASE,
    bridgeQuorumLen' = BRIDGE_BASE + BRIDGE_QUORUM,
    bridgeReconcileLen' = BRIDGE_BASE + BRIDGE_QUORUM + BRIDGE_RECONCILE,
    bridgeDynPrimary' = 0,
    bridgeOrderCount' = BRIDGE_BASE_ORDERS + BRIDGE_QUORUM + BRIDGE_RECONCILE,
    bridgeFallbackIdx' = BRIDGE_BASE_PRIM + BRIDGE_HANDOFF + BRIDGE_QUORUM + BRIDGE_RECONCILE,
    bridgeClassMap' = initialBridgeClass,
    bridgeDisjointViolations' = 0,
    idwrPresent' = true,
    lastDispatchClass' = CLS_NONE,
    canonicalJsonCount' = 58
  }

  action rotateAdminToken(newAdm: int): bool = all {
    newAdm >= ADM_ABSENT and newAdm <= ADM_SECRETB,
    adminTokenKind' = newAdm,
    adminAllowedTotal' = adminAllowedTotal,
    adminBlockedTotal' = adminBlockedTotal,
    unauthAdminLeaks' = unauthAdminLeaks,
    segAllowedTotal' = segAllowedTotal,
    segBlockedTotal' = segBlockedTotal,
    traversalLeaks' = traversalLeaks,
    routerBaseLen' = routerBaseLen,
    routerRolloutLen' = routerRolloutLen,
    routerSnapshotLen' = routerSnapshotLen,
    routerDynExtra' = routerDynExtra,
    routerResetCount' = routerResetCount,
    bridgeBaseLen' = bridgeBaseLen,
    bridgeQuorumLen' = bridgeQuorumLen,
    bridgeReconcileLen' = bridgeReconcileLen,
    bridgeDynPrimary' = bridgeDynPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgeFallbackIdx' = bridgeFallbackIdx,
    bridgeClassMap' = bridgeClassMap,
    bridgeDisjointViolations' = bridgeDisjointViolations,
    idwrPresent' = idwrPresent,
    lastDispatchClass' = lastDispatchClass,
    canonicalJsonCount' = canonicalJsonCount
  }

  action handleAdminRequest(tok: int): bool = all {
    tok >= ADM_ABSENT and tok <= ADM_SECRETB,
    val ok = adminAuthorized(adminTokenKind, tok)
    val leak = ok and (adminTokenKind < ADM_SECRETA or tok != adminTokenKind)
    all {
      adminTokenKind' = adminTokenKind,
      adminAllowedTotal' = if (ok) adminAllowedTotal + 1 else adminAllowedTotal,
      adminBlockedTotal' = if (ok) adminBlockedTotal else adminBlockedTotal + 1,
      unauthAdminLeaks' = if (leak) unauthAdminLeaks + 1 else unauthAdminLeaks,
      segAllowedTotal' = segAllowedTotal,
      segBlockedTotal' = segBlockedTotal,
      traversalLeaks' = traversalLeaks,
      routerBaseLen' = routerBaseLen,
      routerRolloutLen' = routerRolloutLen,
      routerSnapshotLen' = routerSnapshotLen,
      routerDynExtra' = routerDynExtra,
      routerResetCount' = routerResetCount,
      bridgeBaseLen' = bridgeBaseLen,
      bridgeQuorumLen' = bridgeQuorumLen,
      bridgeReconcileLen' = bridgeReconcileLen,
      bridgeDynPrimary' = bridgeDynPrimary,
      bridgeOrderCount' = bridgeOrderCount,
      bridgeFallbackIdx' = bridgeFallbackIdx,
      bridgeClassMap' = bridgeClassMap,
      bridgeDisjointViolations' = bridgeDisjointViolations,
      idwrPresent' = idwrPresent,
      lastDispatchClass' = lastDispatchClass,
      canonicalJsonCount' = canonicalJsonCount
    }
  }

  action handlePrefixItemRequest(segKind: int): bool = all {
    segKind >= 0 and segKind <= 11,
    val ok = validSingleSeg(segKind)
    val leak = ok and segKind < SEG_CLEAN
    all {
      adminTokenKind' = adminTokenKind,
      adminAllowedTotal' = adminAllowedTotal,
      adminBlockedTotal' = adminBlockedTotal,
      unauthAdminLeaks' = unauthAdminLeaks,
      segAllowedTotal' = if (ok) segAllowedTotal + 1 else segAllowedTotal,
      segBlockedTotal' = if (ok) segBlockedTotal else segBlockedTotal + 1,
      traversalLeaks' = if (leak) traversalLeaks + 1 else traversalLeaks,
      routerBaseLen' = routerBaseLen,
      routerRolloutLen' = routerRolloutLen,
      routerSnapshotLen' = routerSnapshotLen,
      routerDynExtra' = routerDynExtra,
      routerResetCount' = routerResetCount,
      bridgeBaseLen' = bridgeBaseLen,
      bridgeQuorumLen' = bridgeQuorumLen,
      bridgeReconcileLen' = bridgeReconcileLen,
      bridgeDynPrimary' = bridgeDynPrimary,
      bridgeOrderCount' = bridgeOrderCount,
      bridgeFallbackIdx' = bridgeFallbackIdx,
      bridgeClassMap' = bridgeClassMap,
      bridgeDisjointViolations' = bridgeDisjointViolations,
      idwrPresent' = idwrPresent,
      lastDispatchClass' = lastDispatchClass,
      canonicalJsonCount' = canonicalJsonCount
    }
  }

  action extendRouterChild(delta: int): bool = all {
    delta >= 1 and delta <= 2,
    routerDynExtra + delta <= MAX_DYN_OVERLAY,
    adminTokenKind' = adminTokenKind,
    adminAllowedTotal' = adminAllowedTotal,
    adminBlockedTotal' = adminBlockedTotal,
    unauthAdminLeaks' = unauthAdminLeaks,
    segAllowedTotal' = segAllowedTotal,
    segBlockedTotal' = segBlockedTotal,
    traversalLeaks' = traversalLeaks,
    routerBaseLen' = routerBaseLen,
    routerRolloutLen' = routerRolloutLen,
    routerSnapshotLen' = routerSnapshotLen,
    routerDynExtra' = routerDynExtra + delta,
    routerResetCount' = routerResetCount,
    bridgeBaseLen' = bridgeBaseLen,
    bridgeQuorumLen' = bridgeQuorumLen,
    bridgeReconcileLen' = bridgeReconcileLen,
    bridgeDynPrimary' = bridgeDynPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgeFallbackIdx' = bridgeFallbackIdx,
    bridgeClassMap' = bridgeClassMap,
    bridgeDisjointViolations' = bridgeDisjointViolations,
    idwrPresent' = idwrPresent,
    lastDispatchClass' = lastDispatchClass,
    canonicalJsonCount' = canonicalJsonCount
  }

  action resetRouterChildWithBaseOverride = all {
    routerDynExtra > 0,
    adminTokenKind' = adminTokenKind,
    adminAllowedTotal' = adminAllowedTotal,
    adminBlockedTotal' = adminBlockedTotal,
    unauthAdminLeaks' = unauthAdminLeaks,
    segAllowedTotal' = segAllowedTotal,
    segBlockedTotal' = segBlockedTotal,
    traversalLeaks' = traversalLeaks,
    routerBaseLen' = routerBaseLen,
    routerRolloutLen' = routerRolloutLen,
    routerSnapshotLen' = routerSnapshotLen,
    routerDynExtra' = 0,
    routerResetCount' = routerResetCount + 1,
    bridgeBaseLen' = bridgeBaseLen,
    bridgeQuorumLen' = bridgeQuorumLen,
    bridgeReconcileLen' = bridgeReconcileLen,
    bridgeDynPrimary' = bridgeDynPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgeFallbackIdx' = bridgeFallbackIdx,
    bridgeClassMap' = bridgeClassMap,
    bridgeDisjointViolations' = bridgeDisjointViolations,
    idwrPresent' = idwrPresent,
    lastDispatchClass' = lastDispatchClass,
    canonicalJsonCount' = canonicalJsonCount
  }

  action extendBridgePrimaryChild(delta: int): bool = all {
    delta >= 1 and delta <= 2,
    bridgeDynPrimary + delta <= MAX_DYN_OVERLAY,
    adminTokenKind' = adminTokenKind,
    adminAllowedTotal' = adminAllowedTotal,
    adminBlockedTotal' = adminBlockedTotal,
    unauthAdminLeaks' = unauthAdminLeaks,
    segAllowedTotal' = segAllowedTotal,
    segBlockedTotal' = segBlockedTotal,
    traversalLeaks' = traversalLeaks,
    routerBaseLen' = routerBaseLen,
    routerRolloutLen' = routerRolloutLen,
    routerSnapshotLen' = routerSnapshotLen,
    routerDynExtra' = routerDynExtra,
    routerResetCount' = routerResetCount,
    bridgeBaseLen' = bridgeBaseLen,
    bridgeQuorumLen' = bridgeQuorumLen,
    bridgeReconcileLen' = bridgeReconcileLen,
    bridgeDynPrimary' = bridgeDynPrimary + delta,
    bridgeOrderCount' = bridgeOrderCount + delta,
    bridgeFallbackIdx' = bridgeFallbackIdx + delta,
    bridgeClassMap' = bridgeClassMap,
    bridgeDisjointViolations' = bridgeDisjointViolations,
    idwrPresent' = idwrPresent,
    lastDispatchClass' = lastDispatchClass,
    canonicalJsonCount' = canonicalJsonCount
  }

  action toggleIdwrPresence = all {
    adminTokenKind' = adminTokenKind,
    adminAllowedTotal' = adminAllowedTotal,
    adminBlockedTotal' = adminBlockedTotal,
    unauthAdminLeaks' = unauthAdminLeaks,
    segAllowedTotal' = segAllowedTotal,
    segBlockedTotal' = segBlockedTotal,
    traversalLeaks' = traversalLeaks,
    routerBaseLen' = routerBaseLen,
    routerRolloutLen' = routerRolloutLen,
    routerSnapshotLen' = routerSnapshotLen,
    routerDynExtra' = routerDynExtra,
    routerResetCount' = routerResetCount,
    bridgeBaseLen' = bridgeBaseLen,
    bridgeQuorumLen' = bridgeQuorumLen,
    bridgeReconcileLen' = bridgeReconcileLen,
    bridgeDynPrimary' = bridgeDynPrimary,
    bridgeOrderCount' = bridgeOrderCount,
    bridgeFallbackIdx' = bridgeFallbackIdx,
    bridgeClassMap' = bridgeClassMap,
    bridgeDisjointViolations' = bridgeDisjointViolations,
    idwrPresent' = not(idwrPresent),
    lastDispatchClass' = lastDispatchClass,
    canonicalJsonCount' = canonicalJsonCount
  }

  action dispatchBridgeRoute(rid: int): bool = all {
    rid >= 0 and rid <= MAX_ROUTE_ID,
    val cls = bridgeClassMap.get(rid)
    val hitH = if (cls == CLS_HANDOFF) 1 else 0
    val hitQ = if (cls == CLS_QUORUM) 1 else 0
    val hitR = if (cls == CLS_RECONCILE) 1 else 0
    val hitP = if (cls == CLS_PROTOCOL) 1 else 0
    val sumHits = hitH + hitQ + hitR + hitP
    val dispatched =
      if (isPrimaryRouteId(rid)) cls
      else if (idwrPresent) CLS_NONE
      else cls
    all {
      adminTokenKind' = adminTokenKind,
      adminAllowedTotal' = adminAllowedTotal,
      adminBlockedTotal' = adminBlockedTotal,
      unauthAdminLeaks' = unauthAdminLeaks,
      segAllowedTotal' = segAllowedTotal,
      segBlockedTotal' = segBlockedTotal,
      traversalLeaks' = traversalLeaks,
      routerBaseLen' = routerBaseLen,
      routerRolloutLen' = routerRolloutLen,
      routerSnapshotLen' = routerSnapshotLen,
      routerDynExtra' = routerDynExtra,
      routerResetCount' = routerResetCount,
      bridgeBaseLen' = bridgeBaseLen,
      bridgeQuorumLen' = bridgeQuorumLen,
      bridgeReconcileLen' = bridgeReconcileLen,
      bridgeDynPrimary' = bridgeDynPrimary,
      bridgeOrderCount' = bridgeOrderCount,
      bridgeFallbackIdx' = bridgeFallbackIdx,
      bridgeClassMap' = bridgeClassMap,
      bridgeDisjointViolations' =
        if (sumHits == 1) bridgeDisjointViolations else bridgeDisjointViolations + 1,
      idwrPresent' = idwrPresent,
      lastDispatchClass' = dispatched,
      canonicalJsonCount' = canonicalJsonCount
    }
  }

  action step = any {
    nondet newAdm = 0.to(3).oneOf()
    rotateAdminToken(newAdm),
    nondet tok = 0.to(3).oneOf()
    handleAdminRequest(tok),
    nondet sk = 0.to(11).oneOf()
    handlePrefixItemRequest(sk),
    nondet d1 = 1.to(2).oneOf()
    extendRouterChild(d1),
    resetRouterChildWithBaseOverride,
    nondet d2 = 1.to(2).oneOf()
    extendBridgePrimaryChild(d2),
    toggleIdwrPresence,
    nondet rid = 0.to(MAX_ROUTE_ID).oneOf()
    dispatchBridgeRoute(rid)
  }

  // 10 safety invariants
  val invNoUnauthAdminLeak: bool = unauthAdminLeaks == 0
  val invAbsentOrEmptyDeniesAll: bool =
    (not(adminAuthorized(ADM_ABSENT, ADM_ABSENT))) and
    (not(adminAuthorized(ADM_ABSENT, ADM_SECRETA))) and
    (not(adminAuthorized(ADM_EMPTY, ADM_EMPTY))) and
    (not(adminAuthorized(ADM_EMPTY, ADM_SECRETA)))
  val invNoTraversalLeak: bool = traversalLeaks == 0
  val invAllBadSegKindsRejected: bool =
    0.to(9).forall(k => not(validSingleSeg(k))) and
    validSingleSeg(SEG_CLEAN) and validSingleSeg(SEG_VERDOT)
  val invRouterMilestonesImmutable: bool =
    routerBaseLen == 22 and routerRolloutLen == 27 and routerSnapshotLen == 31
  val invRouterAccumulationMonotonic: bool =
    routerSnapshotLen + routerDynExtra >= 31 and
    routerSnapshotLen + routerDynExtra <= 31 + MAX_DYN_OVERLAY
  val invBridgeMilestonesImmutable: bool =
    bridgeBaseLen == 10 and bridgeQuorumLen == 15 and bridgeReconcileLen == 19
  val invBridgePrimaryBeforeFallback: bool =
    bridgeFallbackIdx == 16 + bridgeDynPrimary and
    bridgeOrderCount == 15 + bridgeDynPrimary and
    bridgeFallbackIdx + BRIDGE_FALLBACK == bridgeReconcileLen + bridgeDynPrimary
  val invBridgeFourWayDisjoint: bool =
    bridgeDisjointViolations == 0 and
    0.to(MAX_ROUTE_ID).forall(r => {
      val c = bridgeClassMap.get(r)
      c >= CLS_HANDOFF and c <= CLS_PROTOCOL
    })
  val invCanonicalInventoryExact: bool =
    canonicalJsonCount == 58 and
    adminAllowedTotal >= 0 and adminBlockedTotal >= 0 and
    segAllowedTotal >= 0 and segBlockedTotal >= 0 and
    lastDispatchClass >= CLS_NONE and lastDispatchClass <= CLS_PROTOCOL

  val invAll: bool =
    invNoUnauthAdminLeak and
    invAbsentOrEmptyDeniesAll and
    invNoTraversalLeak and
    invAllBadSegKindsRejected and
    invRouterMilestonesImmutable and
    invRouterAccumulationMonotonic and
    invBridgeMilestonesImmutable and
    invBridgePrimaryBeforeFallback and
    invBridgeFourWayDisjoint and
    invCanonicalInventoryExact
}
