// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Pure-Integer Quint State Machine for ADR-0152 (REQ-JPROTO-41..45):
//   1. Comment-invariant S-exp AST scanning vs raw substring false positives
//   2. Zero-allocation two-level (path -> method -> seal) table refinement
//   3. 4-hop POO bridge overlay accumulation (base -> quorum -> reconcile -> topology)
//   4. 3-module serving-manifest-{verify,index,proto} split & 4-module DAG order

module sexp_ast_test_kit_and_topology_overlay {
  // Pure integer constants (no Set[str], strictly i64-safe)
  pure val LOC_CEILING = 800
  pure val SPLIT_HEADROOM_CAP = 680

  // Method IDs
  pure val METH_GET = 1
  pure val METH_POST = 2

  // Seal IDs
  pure val SEAL_NONE = 1
  pure val SEAL_REQ_U32 = 2

  // Bucket IDs (0 = reserved default 'protocol)
  pure val BKT_PROTOCOL = 0
  pure val BKT_HANDOFF = 1
  pure val BKT_QUORUM = 2
  pure val BKT_RECONCILE = 3
  pure val BKT_TOPOLOGY = 4
  pure val BKT_LEASE = 5
  pure val BKT_ATTEST = 6

  // Canonical route path IDs (bounded domain 1..28)
  pure val BASE_PRIM_COUNT = 7
  pure val FALLBACK_COUNT = 3
  pure val QUORUM_DELTA = 5
  pure val RECONCILE_DELTA = 4
  pure val TOPOLOGY_DELTA = 4

  // State variables
  var realJsonProtoCount: int
  var commentJsonProtoNoise: int
  var astJsonProtoCount: int
  var rawSubstrJsonProtoCount: int
  var realMopImport: bool
  var commentMopNoise: bool
  var astMopImport: bool
  var rawSubstrMopImport: bool

  // Flat (path * 10 + method -> seal) vs two-level (path -> (method -> seal))
  var flatTbl: int -> int
  var twoLvlTbl: int -> (int -> int)
  var allocCountOnLookup: int
  var lookupMismatchCount: int

  // Overlay hop state (0=base, 1=quorum, 2=reconcile, 3=topology, 4=lease, 5=attest)
  var hopLevel: int
  var activeBuckets: Set[int]
  var pathBucket: int -> int
  var primaryCount: int
  var orderConstraintCount: int
  var emmuControlCount: int
  var conflictRejectedCount: int

  // 3-module split & 4-module DAG positions
  var verifyLoc: int
  var indexLoc: int
  var protoLoc: int
  var posCodec: int
  var posVerify: int
  var posIndex: int
  var posProto: int
  var manifestJsons: int

  pure def flatKey(p: int, m: int): int = p * 10 + m

  pure def flatGet(tbl: int -> int, p: int, m: int): int =
    if (tbl.keys().contains(flatKey(p, m))) tbl.get(flatKey(p, m)) else 0

  pure def twoLvlGet(tbl: int -> (int -> int), p: int, m: int): int =
    if (tbl.keys().contains(p))
      if (tbl.get(p).keys().contains(m)) tbl.get(p).get(m) else 0
    else 0

  pure def twoLvlPut(tbl: int -> (int -> int), p: int, m: int, s: int): int -> (int -> int) =
    if (tbl.keys().contains(p))
      tbl.set(p, tbl.get(p).put(m, s))
    else
      tbl.put(p, Map(m -> s))

  action init = all {
    realJsonProtoCount' = 16,
    commentJsonProtoNoise' = 0,
    astJsonProtoCount' = 16,
    rawSubstrJsonProtoCount' = 16,
    realMopImport' = false,
    commentMopNoise' = false,
    astMopImport' = false,
    rawSubstrMopImport' = false,
    flatTbl' = Map(
      flatKey(1, METH_GET) -> SEAL_NONE,
      flatKey(2, METH_POST) -> SEAL_REQ_U32
    ),
    twoLvlTbl' = Map(
      1 -> Map(METH_GET -> SEAL_NONE),
      2 -> Map(METH_POST -> SEAL_REQ_U32)
    ),
    allocCountOnLookup' = 0,
    lookupMismatchCount' = 0,
    hopLevel' = 0,
    activeBuckets' = Set(BKT_HANDOFF, BKT_QUORUM, BKT_RECONCILE),
    pathBucket' = Map(
      1 -> BKT_PROTOCOL,
      2 -> BKT_PROTOCOL,
      3 -> BKT_HANDOFF
    ),
    primaryCount' = BASE_PRIM_COUNT,
    orderConstraintCount' = 6,
    emmuControlCount' = 0,
    conflictRejectedCount' = 0,
    verifyLoc' = 236,
    indexLoc' = 580,
    protoLoc' = 653,
    posCodec' = 2,
    posVerify' = 3,
    posIndex' = 4,
    posProto' = 5,
    manifestJsons' = 16,
  }

  // Inject `(json-proto ...)` inside a `;`, `#|...|#`, or `#;` comment
  action injectCommentJsonProto = all {
    commentJsonProtoNoise < 20,
    commentJsonProtoNoise' = commentJsonProtoNoise + 1,
    rawSubstrJsonProtoCount' = rawSubstrJsonProtoCount + 1,
    astJsonProtoCount' = astJsonProtoCount,
    realJsonProtoCount' = realJsonProtoCount,
    realMopImport' = realMopImport,
    commentMopNoise' = commentMopNoise,
    astMopImport' = astMopImport,
    rawSubstrMopImport' = rawSubstrMopImport,
    flatTbl' = flatTbl,
    twoLvlTbl' = twoLvlTbl,
    allocCountOnLookup' = allocCountOnLookup,
    lookupMismatchCount' = lookupMismatchCount,
    hopLevel' = hopLevel,
    activeBuckets' = activeBuckets,
    pathBucket' = pathBucket,
    primaryCount' = primaryCount,
    orderConstraintCount' = orderConstraintCount,
    emmuControlCount' = emmuControlCount,
    conflictRejectedCount' = conflictRejectedCount,
    verifyLoc' = verifyLoc,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    posCodec' = posCodec,
    posVerify' = posVerify,
    posIndex' = posIndex,
    posProto' = posProto,
    manifestJsons' = manifestJsons,
  }

  // Inject `:clan/poo/mop` inside a comment (breaks raw substring, never AST)
  action injectCommentMop = all {
    commentMopNoise' = true,
    rawSubstrMopImport' = true,
    astMopImport' = astMopImport,
    realMopImport' = realMopImport,
    realJsonProtoCount' = realJsonProtoCount,
    commentJsonProtoNoise' = commentJsonProtoNoise,
    astJsonProtoCount' = astJsonProtoCount,
    rawSubstrJsonProtoCount' = rawSubstrJsonProtoCount,
    flatTbl' = flatTbl,
    twoLvlTbl' = twoLvlTbl,
    allocCountOnLookup' = allocCountOnLookup,
    lookupMismatchCount' = lookupMismatchCount,
    hopLevel' = hopLevel,
    activeBuckets' = activeBuckets,
    pathBucket' = pathBucket,
    primaryCount' = primaryCount,
    orderConstraintCount' = orderConstraintCount,
    emmuControlCount' = emmuControlCount,
    conflictRejectedCount' = conflictRejectedCount,
    verifyLoc' = verifyLoc,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    posCodec' = posCodec,
    posVerify' = posVerify,
    posIndex' = posIndex,
    posProto' = posProto,
    manifestJsons' = manifestJsons,
  }

  // Insert or update an exact route in both flat and two-level tables
  action registerExactRoute(p: int, m: int, s: int): bool = all {
    p >= 1 and p <= 12,
    (m == METH_GET or m == METH_POST),
    (s == SEAL_NONE or s == SEAL_REQ_U32),
    flatTbl' = flatTbl.put(flatKey(p, m), s),
    twoLvlTbl' = twoLvlPut(twoLvlTbl, p, m, s),
    realJsonProtoCount' = realJsonProtoCount,
    commentJsonProtoNoise' = commentJsonProtoNoise,
    astJsonProtoCount' = astJsonProtoCount,
    rawSubstrJsonProtoCount' = rawSubstrJsonProtoCount,
    realMopImport' = realMopImport,
    commentMopNoise' = commentMopNoise,
    astMopImport' = astMopImport,
    rawSubstrMopImport' = rawSubstrMopImport,
    allocCountOnLookup' = allocCountOnLookup,
    lookupMismatchCount' = lookupMismatchCount,
    hopLevel' = hopLevel,
    activeBuckets' = activeBuckets,
    pathBucket' = pathBucket,
    primaryCount' = primaryCount,
    orderConstraintCount' = orderConstraintCount,
    emmuControlCount' = emmuControlCount,
    conflictRejectedCount' = conflictRejectedCount,
    verifyLoc' = verifyLoc,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    posCodec' = posCodec,
    posVerify' = posVerify,
    posIndex' = posIndex,
    posProto' = posProto,
    manifestJsons' = manifestJsons,
  }

  // Probe lookup in zero-alloc two-level index vs flat reference
  action probeLookup(p: int, m: int): bool = all {
    p >= 1 and p <= 14,
    (m == METH_GET or m == METH_POST),
    allocCountOnLookup' = allocCountOnLookup,
    lookupMismatchCount' =
      if (twoLvlGet(twoLvlTbl, p, m) == flatGet(flatTbl, p, m))
        lookupMismatchCount
      else
        lookupMismatchCount + 1,
    realJsonProtoCount' = realJsonProtoCount,
    commentJsonProtoNoise' = commentJsonProtoNoise,
    astJsonProtoCount' = astJsonProtoCount,
    rawSubstrJsonProtoCount' = rawSubstrJsonProtoCount,
    realMopImport' = realMopImport,
    commentMopNoise' = commentMopNoise,
    astMopImport' = astMopImport,
    rawSubstrMopImport' = rawSubstrMopImport,
    flatTbl' = flatTbl,
    twoLvlTbl' = twoLvlTbl,
    hopLevel' = hopLevel,
    activeBuckets' = activeBuckets,
    pathBucket' = pathBucket,
    primaryCount' = primaryCount,
    orderConstraintCount' = orderConstraintCount,
    emmuControlCount' = emmuControlCount,
    conflictRejectedCount' = conflictRejectedCount,
    verifyLoc' = verifyLoc,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    posCodec' = posCodec,
    posVerify' = posVerify,
    posIndex' = posIndex,
    posProto' = posProto,
    manifestJsons' = manifestJsons,
  }

  // Stack quorum (hop 1), reconcile (hop 2), topology (hop 3)
  action applyQuorumHop = all {
    hopLevel == 0,
    hopLevel' = 1,
    primaryCount' = primaryCount + QUORUM_DELTA,
    orderConstraintCount' = orderConstraintCount + QUORUM_DELTA,
    emmuControlCount' = emmuControlCount + QUORUM_DELTA,
    pathBucket' = pathBucket.put(4, BKT_QUORUM),
    activeBuckets' = activeBuckets,
    realJsonProtoCount' = realJsonProtoCount,
    commentJsonProtoNoise' = commentJsonProtoNoise,
    astJsonProtoCount' = astJsonProtoCount,
    rawSubstrJsonProtoCount' = rawSubstrJsonProtoCount,
    realMopImport' = realMopImport,
    commentMopNoise' = commentMopNoise,
    astMopImport' = astMopImport,
    rawSubstrMopImport' = rawSubstrMopImport,
    flatTbl' = flatTbl,
    twoLvlTbl' = twoLvlTbl,
    allocCountOnLookup' = allocCountOnLookup,
    lookupMismatchCount' = lookupMismatchCount,
    conflictRejectedCount' = conflictRejectedCount,
    verifyLoc' = verifyLoc,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    posCodec' = posCodec,
    posVerify' = posVerify,
    posIndex' = posIndex,
    posProto' = posProto,
    manifestJsons' = manifestJsons,
  }

  action applyReconcileHop = all {
    hopLevel == 1,
    hopLevel' = 2,
    primaryCount' = primaryCount + RECONCILE_DELTA,
    orderConstraintCount' = orderConstraintCount + RECONCILE_DELTA,
    emmuControlCount' = emmuControlCount + RECONCILE_DELTA,
    pathBucket' = pathBucket.put(5, BKT_RECONCILE),
    activeBuckets' = activeBuckets,
    realJsonProtoCount' = realJsonProtoCount,
    commentJsonProtoNoise' = commentJsonProtoNoise,
    astJsonProtoCount' = astJsonProtoCount,
    rawSubstrJsonProtoCount' = rawSubstrJsonProtoCount,
    realMopImport' = realMopImport,
    commentMopNoise' = commentMopNoise,
    astMopImport' = astMopImport,
    rawSubstrMopImport' = rawSubstrMopImport,
    flatTbl' = flatTbl,
    twoLvlTbl' = twoLvlTbl,
    allocCountOnLookup' = allocCountOnLookup,
    lookupMismatchCount' = lookupMismatchCount,
    conflictRejectedCount' = conflictRejectedCount,
    verifyLoc' = verifyLoc,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    posCodec' = posCodec,
    posVerify' = posVerify,
    posIndex' = posIndex,
    posProto' = posProto,
    manifestJsons' = manifestJsons,
  }

  action applyTopologyHop = all {
    hopLevel == 2,
    not(activeBuckets.contains(BKT_TOPOLOGY)),
    hopLevel' = 3,
    activeBuckets' = activeBuckets.union(Set(BKT_TOPOLOGY)),
    primaryCount' = primaryCount + TOPOLOGY_DELTA,
    orderConstraintCount' = orderConstraintCount + TOPOLOGY_DELTA,
    emmuControlCount' = emmuControlCount + TOPOLOGY_DELTA,
    pathBucket' = pathBucket.put(6, BKT_TOPOLOGY),
    manifestJsons' = manifestJsons + 1,
    realJsonProtoCount' = realJsonProtoCount + 1,
    astJsonProtoCount' = astJsonProtoCount + 1,
    rawSubstrJsonProtoCount' = rawSubstrJsonProtoCount + 1,
    commentJsonProtoNoise' = commentJsonProtoNoise,
    realMopImport' = realMopImport,
    commentMopNoise' = commentMopNoise,
    astMopImport' = astMopImport,
    rawSubstrMopImport' = rawSubstrMopImport,
    flatTbl' = flatTbl,
    twoLvlTbl' = twoLvlTbl,
    allocCountOnLookup' = allocCountOnLookup,
    lookupMismatchCount' = lookupMismatchCount,
    conflictRejectedCount' = conflictRejectedCount,
    verifyLoc' = verifyLoc,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    posCodec' = posCodec,
    posVerify' = posVerify,
    posIndex' = posIndex,
    posProto' = posProto,
  }

  action applyDynamicBucketHop(bid: int, pid: int, delta: int): bool = all {
    hopLevel >= 3 and hopLevel < 5,
    (bid == BKT_LEASE or bid == BKT_ATTEST),
    not(activeBuckets.contains(bid)),
    (pid == 7 or pid == 8),
    not(pathBucket.keys().contains(pid)),
    (delta == 1 or delta == 2),
    hopLevel' = hopLevel + 1,
    activeBuckets' = activeBuckets.union(Set(bid)),
    pathBucket' = pathBucket.put(pid, bid),
    primaryCount' = primaryCount + delta,
    orderConstraintCount' = orderConstraintCount + delta,
    emmuControlCount' = emmuControlCount,
    realJsonProtoCount' = realJsonProtoCount,
    commentJsonProtoNoise' = commentJsonProtoNoise,
    astJsonProtoCount' = astJsonProtoCount,
    rawSubstrJsonProtoCount' = rawSubstrJsonProtoCount,
    realMopImport' = realMopImport,
    commentMopNoise' = commentMopNoise,
    astMopImport' = astMopImport,
    rawSubstrMopImport' = rawSubstrMopImport,
    flatTbl' = flatTbl,
    twoLvlTbl' = twoLvlTbl,
    allocCountOnLookup' = allocCountOnLookup,
    lookupMismatchCount' = lookupMismatchCount,
    conflictRejectedCount' = conflictRejectedCount,
    verifyLoc' = verifyLoc,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    posCodec' = posCodec,
    posVerify' = posVerify,
    posIndex' = posIndex,
    posProto' = posProto,
    manifestJsons' = manifestJsons,
  }

  // Attempt invalid bucket or cross-bucket path conflict -> fail-closed no-op
  action rejectInvalidExtension(bid: int, pid: int): bool = all {
    (bid == BKT_PROTOCOL or activeBuckets.contains(bid) or
      (pathBucket.keys().contains(pid) and pathBucket.get(pid) != bid)),
    conflictRejectedCount' = conflictRejectedCount + 1,
    realJsonProtoCount' = realJsonProtoCount,
    commentJsonProtoNoise' = commentJsonProtoNoise,
    astJsonProtoCount' = astJsonProtoCount,
    rawSubstrJsonProtoCount' = rawSubstrJsonProtoCount,
    realMopImport' = realMopImport,
    commentMopNoise' = commentMopNoise,
    astMopImport' = astMopImport,
    rawSubstrMopImport' = rawSubstrMopImport,
    flatTbl' = flatTbl,
    twoLvlTbl' = twoLvlTbl,
    allocCountOnLookup' = allocCountOnLookup,
    lookupMismatchCount' = lookupMismatchCount,
    hopLevel' = hopLevel,
    activeBuckets' = activeBuckets,
    pathBucket' = pathBucket,
    primaryCount' = primaryCount,
    orderConstraintCount' = orderConstraintCount,
    emmuControlCount' = emmuControlCount,
    verifyLoc' = verifyLoc,
    indexLoc' = indexLoc,
    protoLoc' = protoLoc,
    posCodec' = posCodec,
    posVerify' = posVerify,
    posIndex' = posIndex,
    posProto' = posProto,
    manifestJsons' = manifestJsons,
  }

  action step = any {
    injectCommentJsonProto,
    injectCommentMop,
    nondet p = 1.to(12).oneOf()
    nondet m = Set(METH_GET, METH_POST).oneOf()
    nondet s = Set(SEAL_NONE, SEAL_REQ_U32).oneOf()
    registerExactRoute(p, m, s),
    nondet p2 = 1.to(14).oneOf()
    nondet m2 = Set(METH_GET, METH_POST).oneOf()
    probeLookup(p2, m2),
    applyQuorumHop,
    applyReconcileHop,
    applyTopologyHop,
    nondet bid = Set(BKT_LEASE, BKT_ATTEST).oneOf()
    nondet pid = Set(7, 8).oneOf()
    nondet d = Set(1, 2).oneOf()
    applyDynamicBucketHop(bid, pid, d),
    nondet rbid = 0.to(4).oneOf()
    nondet rpid = 1.to(6).oneOf()
    rejectInvalidExtension(rbid, rpid),
  }

  // 10 Safety Invariants
  val invAstJsonProtoExact = astJsonProtoCount == realJsonProtoCount
  val invRawSubstrGapExact = rawSubstrJsonProtoCount == realJsonProtoCount + commentJsonProtoNoise
  val invAstMopCommentInvariant = astMopImport == realMopImport
  val invRawMopFalsePositiveTracked = rawSubstrMopImport == (realMopImport or commentMopNoise)
  val invTwoLevelRefinesFlat =
    1.to(14).forall(p =>
      Set(METH_GET, METH_POST).forall(m =>
        twoLvlGet(twoLvlTbl, p, m) == flatGet(flatTbl, p, m)))
  val invZeroAllocAndZeroMismatch = allocCountOnLookup == 0 and lookupMismatchCount == 0
  val invReservedProtocolExcluded = not(activeBuckets.contains(BKT_PROTOCOL))
  val invTopologyHopExactCounts =
    (hopLevel == 0 implies (primaryCount == 7 and orderConstraintCount == 6 and emmuControlCount == 0)) and
    (hopLevel == 1 implies (primaryCount == 12 and orderConstraintCount == 11 and emmuControlCount == 5)) and
    (hopLevel == 2 implies (primaryCount == 16 and orderConstraintCount == 15 and emmuControlCount == 9)) and
    (hopLevel == 3 implies (primaryCount == 20 and orderConstraintCount == 19 and emmuControlCount == 13 and manifestJsons == 17)) and
    (hopLevel >= 3 implies (primaryCount >= 20 and emmuControlCount == 13 and activeBuckets.contains(BKT_TOPOLOGY)))
  val invThreeModuleHeadroom =
    verifyLoc < 300 and indexLoc < 620 and protoLoc < SPLIT_HEADROOM_CAP and
    verifyLoc < LOC_CEILING and indexLoc < LOC_CEILING and protoLoc < LOC_CEILING
  val invFourModuleDagOrder =
    posCodec < posVerify and posVerify < posIndex and posIndex < posProto and
    primaryCount + FALLBACK_COUNT == orderConstraintCount + 4

  val invAll =
    invAstJsonProtoExact and
    invRawSubstrGapExact and
    invAstMopCommentInvariant and
    invRawMopFalsePositiveTracked and
    invTwoLevelRefinesFlat and
    invZeroAllocAndZeroMismatch and
    invReservedProtocolExcluded and
    invTopologyHopExactCounts and
    invThreeModuleHeadroom and
    invFourModuleDagOrder
}
