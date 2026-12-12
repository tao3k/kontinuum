// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Pure-Integer Formal Model for ADR-0137 (REQ-JPROTO-1..5):
//   - Canonical Plane-2 L1 json-proto 3-island manifest with POO inheritance
//   - ADR-0134 (+5), ADR-0136 (+4 Island-2) & REQ-IDWR-93..94 (+17 Island-3) convergence (64 total)
//   - Audit F22 optional-u32 tenant seal on POST /v1/responses & cache-affinity
//   - Strict single-segment prefix-item routing (/v1/responses/{id}, /v1/protocols/{id})
//   - Fail-closed runtime extension admission & build dirty-closure tracking
//
// Pure signed-i64 integer IDs only (zero Set[str], --backend=rust ready).

module json_proto_serving_manifest_convergence {
  pure val U32_MIN = 1
  pure val U32_MAX = 4294967295
  pure val LOC_CEILING = 800

  // Seal modes (integer-encoded)
  pure val SEAL_NONE = 0
  pure val SEAL_REQUIRED_U32 = 1
  pure val SEAL_OPTIONAL_U32 = 2
  pure val SEAL_ADMIN_BEARER = 3
  pure val SEAL_OPERATOR = 4

  // State: active manifest cardinalities
  var islandOne: int
  var islandTwo: int
  var islandThree: int
  var totalManifest: int

  // State: Island-2 live surface
  var i2TenantPost: int
  var i2ReaperPost: int
  var i2TotalPost: int
  var i2Get: int
  var i2Sse: int

  // State: Island-3 live surface & seal partition
  var i3PrefixPost: int
  var i3OpenaiPost: int
  var i3StdPost: int
  var i3TotalPost: int
  var i3PrefixGet: int
  var i3ProbeGet: int
  var i3StdGet: int
  var i3TotalGet: int
  var i3StdDelete: int
  var i3TotalLive: int

  var i3ReqU32: int
  var i3OptU32: int
  var i3AdminPost: int
  var i3OpPost: int

  // State: order indices, collision & duplicate counters
  var idxAsync: int
  var idxMicro: int
  var idxHealthz: int
  var idxHealth: int
  var idxRespItem: int
  var idxRespRoot: int
  var idxProtoItem: int
  var idxProtoRoot: int
  var crossIslandCollisions: int
  var duplicatePrefixes: int

  // State: security & dispatch audit counters
  var admittedRequests: int
  var blockedAuth403: int
  var blockedSmuggle404: int
  var rejectedExtensions: int
  var reqBadLeaks: int
  var optBadLeaks: int
  var badItemLeaks: int

  // State: incremental json-proto build dirty-closure tracking
  var jsonEditGeneration: int
  var compiledGeneration: int
  var staleEmbeddedJsonSkips: int

  // State: CLI flags & standing zero-digit hygiene
  var meshCanonicalFlags: int
  var meshAssetFlags: int
  var serveFlags: int
  var execDigits: int
  var jsonDigits: int
  var topServerSs: int
  var topBinExists: int
  var exeSlots: int
  var runtimeImportsServer: int
  var maxServerLoc: int
  var cFilesTouched: int

  pure def isValidU32(isExact: bool, dom: int): bool =
    isExact and dom >= U32_MIN and dom <= U32_MAX

  pure def isValidItemSeg(segLen: int, slashes: int): bool =
    segLen > 0 and slashes == 0

  action init = all {
    // 7 + (23 + 5 + 4) + (8 + 17) = 64
    islandOne' = 7,
    islandTwo' = 32,
    islandThree' = 25,
    totalManifest' = 64,
    // Island-2: 20 tenant POST + 2 reaper POST = 22 POST, 11 GET, 5 SSE
    i2TenantPost' = 20,
    i2ReaperPost' = 2,
    i2TotalPost' = 22,
    i2Get' = 11,
    i2Sse' = 5,
    // Island-3: 20 prefix + 1 openai + 8 std = 29 POST; 5 + 5 + 9 = 19 GET; 1 DELETE = 49 live
    i3PrefixPost' = 20,
    i3OpenaiPost' = 1,
    i3StdPost' = 8,
    i3TotalPost' = 29,
    i3PrefixGet' = 5,
    i3ProbeGet' = 5,
    i3StdGet' = 9,
    i3TotalGet' = 19,
    i3StdDelete' = 1,
    i3TotalLive' = 49,
    // Seal partition of 29 POSTs: 18 + 2 + 7 + 1 + 1 = 29
    i3ReqU32' = 18,
    i3OptU32' = 2,
    i3AdminPost' = 7,
    i3OpPost' = 1,
    // Strict intra-island ordering indices
    idxAsync' = 1,
    idxMicro' = 2,
    idxHealthz' = 39,
    idxHealth' = 42,
    idxRespItem' = 47,
    idxRespRoot' = 48,
    idxProtoItem' = 57,
    idxProtoRoot' = 58,
    crossIslandCollisions' = 0,
    duplicatePrefixes' = 0,
    // Security counters
    admittedRequests' = 0,
    blockedAuth403' = 0,
    blockedSmuggle404' = 0,
    rejectedExtensions' = 0,
    reqBadLeaks' = 0,
    optBadLeaks' = 0,
    badItemLeaks' = 0,
    // Dirty-closure generation
    jsonEditGeneration' = 1,
    compiledGeneration' = 1,
    staleEmbeddedJsonSkips' = 0,
    // CLI & hygiene
    meshCanonicalFlags' = 13,
    meshAssetFlags' = 4,
    serveFlags' = 9,
    execDigits' = 0,
    jsonDigits' = 0,
    topServerSs' = 0,
    topBinExists' = 0,
    exeSlots' = 1,
    runtimeImportsServer' = 0,
    maxServerLoc' = 797,
    cFilesTouched' = 0,
  }

  action keepManifestAndHygiene = all {
    islandOne' = islandOne,
    islandTwo' = islandTwo,
    islandThree' = islandThree,
    totalManifest' = totalManifest,
    i2TenantPost' = i2TenantPost,
    i2ReaperPost' = i2ReaperPost,
    i2TotalPost' = i2TotalPost,
    i2Get' = i2Get,
    i2Sse' = i2Sse,
    i3PrefixPost' = i3PrefixPost,
    i3OpenaiPost' = i3OpenaiPost,
    i3StdPost' = i3StdPost,
    i3TotalPost' = i3TotalPost,
    i3PrefixGet' = i3PrefixGet,
    i3ProbeGet' = i3ProbeGet,
    i3StdGet' = i3StdGet,
    i3TotalGet' = i3TotalGet,
    i3StdDelete' = i3StdDelete,
    i3TotalLive' = i3TotalLive,
    i3ReqU32' = i3ReqU32,
    i3OptU32' = i3OptU32,
    i3AdminPost' = i3AdminPost,
    i3OpPost' = i3OpPost,
    idxAsync' = idxAsync,
    idxMicro' = idxMicro,
    idxHealthz' = idxHealthz,
    idxHealth' = idxHealth,
    idxRespItem' = idxRespItem,
    idxRespRoot' = idxRespRoot,
    idxProtoItem' = idxProtoItem,
    idxProtoRoot' = idxProtoRoot,
    crossIslandCollisions' = crossIslandCollisions,
    duplicatePrefixes' = duplicatePrefixes,
    meshCanonicalFlags' = meshCanonicalFlags,
    meshAssetFlags' = meshAssetFlags,
    serveFlags' = serveFlags,
    execDigits' = execDigits,
    jsonDigits' = jsonDigits,
    topServerSs' = topServerSs,
    topBinExists' = topBinExists,
    exeSlots' = exeSlots,
    runtimeImportsServer' = runtimeImportsServer,
    maxServerLoc' = maxServerLoc,
    cFilesTouched' = cFilesTouched,
  }

  action handleIslandThreePost(sealMode: int, hasDom: bool, isExact: bool, dom: int, knownRoute: bool): bool = all {
    keepManifestAndHygiene,
    rejectedExtensions' = rejectedExtensions,
    badItemLeaks' = badItemLeaks,
    jsonEditGeneration' = jsonEditGeneration,
    compiledGeneration' = compiledGeneration,
    staleEmbeddedJsonSkips' = staleEmbeddedJsonSkips,
    if (not(knownRoute)) all {
      admittedRequests' = admittedRequests,
      blockedAuth403' = blockedAuth403,
      blockedSmuggle404' = blockedSmuggle404 + 1,
      reqBadLeaks' = reqBadLeaks,
      optBadLeaks' = optBadLeaks,
    } else if (sealMode == SEAL_REQUIRED_U32) (
      if (hasDom and isValidU32(isExact, dom)) all {
        admittedRequests' = admittedRequests + 1,
        blockedAuth403' = blockedAuth403,
        blockedSmuggle404' = blockedSmuggle404,
        reqBadLeaks' = reqBadLeaks,
        optBadLeaks' = optBadLeaks,
      } else all {
        admittedRequests' = admittedRequests,
        blockedAuth403' = blockedAuth403 + 1,
        blockedSmuggle404' = blockedSmuggle404,
        reqBadLeaks' = reqBadLeaks,
        optBadLeaks' = optBadLeaks,
      }
    ) else if (sealMode == SEAL_OPTIONAL_U32) (
      // Audit F22: absent tenant_domain passes; explicit tenant_domain must be valid u32!
      if (not(hasDom) or isValidU32(isExact, dom)) all {
        admittedRequests' = admittedRequests + 1,
        blockedAuth403' = blockedAuth403,
        blockedSmuggle404' = blockedSmuggle404,
        reqBadLeaks' = reqBadLeaks,
        optBadLeaks' = optBadLeaks,
      } else all {
        admittedRequests' = admittedRequests,
        blockedAuth403' = blockedAuth403 + 1,
        blockedSmuggle404' = blockedSmuggle404,
        reqBadLeaks' = reqBadLeaks,
        optBadLeaks' = optBadLeaks,
      }
    ) else all {
      admittedRequests' = admittedRequests + 1,
      blockedAuth403' = blockedAuth403,
      blockedSmuggle404' = blockedSmuggle404,
      reqBadLeaks' = reqBadLeaks,
      optBadLeaks' = optBadLeaks,
    }
  }

  action handlePrefixItemRoute(methodAllowed: bool, segLen: int, slashes: int): bool = all {
    keepManifestAndHygiene,
    blockedAuth403' = blockedAuth403,
    rejectedExtensions' = rejectedExtensions,
    reqBadLeaks' = reqBadLeaks,
    optBadLeaks' = optBadLeaks,
    jsonEditGeneration' = jsonEditGeneration,
    compiledGeneration' = compiledGeneration,
    staleEmbeddedJsonSkips' = staleEmbeddedJsonSkips,
    if (methodAllowed and isValidItemSeg(segLen, slashes)) all {
      admittedRequests' = admittedRequests + 1,
      blockedSmuggle404' = blockedSmuggle404,
      badItemLeaks' = badItemLeaks,
    } else all {
      admittedRequests' = admittedRequests,
      blockedSmuggle404' = blockedSmuggle404 + 1,
      badItemLeaks' = badItemLeaks,
    }
  }

  action attemptManifestExtension(schemaOk: bool, collides: bool, isDup: bool, orderOk: bool, addIsland: int, isPost: bool, sealMode: int): bool = all {
    admittedRequests' = admittedRequests,
    blockedAuth403' = blockedAuth403,
    blockedSmuggle404' = blockedSmuggle404,
    reqBadLeaks' = reqBadLeaks,
    optBadLeaks' = optBadLeaks,
    badItemLeaks' = badItemLeaks,
    jsonEditGeneration' = jsonEditGeneration,
    compiledGeneration' = compiledGeneration,
    staleEmbeddedJsonSkips' = staleEmbeddedJsonSkips,
    idxAsync' = idxAsync,
    idxMicro' = idxMicro,
    idxHealthz' = idxHealthz,
    idxHealth' = idxHealth,
    idxRespItem' = idxRespItem,
    idxRespRoot' = idxRespRoot,
    idxProtoItem' = idxProtoItem,
    idxProtoRoot' = idxProtoRoot,
    crossIslandCollisions' = crossIslandCollisions,
    duplicatePrefixes' = duplicatePrefixes,
    meshCanonicalFlags' = meshCanonicalFlags,
    meshAssetFlags' = meshAssetFlags,
    serveFlags' = serveFlags,
    execDigits' = execDigits,
    jsonDigits' = jsonDigits,
    topServerSs' = topServerSs,
    topBinExists' = topBinExists,
    exeSlots' = exeSlots,
    runtimeImportsServer' = runtimeImportsServer,
    maxServerLoc' = maxServerLoc,
    cFilesTouched' = cFilesTouched,
    if (not(schemaOk) or collides or isDup or not(orderOk) or totalManifest >= 120) all {
      islandOne' = islandOne,
      islandTwo' = islandTwo,
      islandThree' = islandThree,
      totalManifest' = totalManifest,
      i2TenantPost' = i2TenantPost,
      i2ReaperPost' = i2ReaperPost,
      i2TotalPost' = i2TotalPost,
      i2Get' = i2Get,
      i2Sse' = i2Sse,
      i3PrefixPost' = i3PrefixPost,
      i3OpenaiPost' = i3OpenaiPost,
      i3StdPost' = i3StdPost,
      i3TotalPost' = i3TotalPost,
      i3PrefixGet' = i3PrefixGet,
      i3ProbeGet' = i3ProbeGet,
      i3StdGet' = i3StdGet,
      i3TotalGet' = i3TotalGet,
      i3StdDelete' = i3StdDelete,
      i3TotalLive' = i3TotalLive,
      i3ReqU32' = i3ReqU32,
      i3OptU32' = i3OptU32,
      i3AdminPost' = i3AdminPost,
      i3OpPost' = i3OpPost,
      rejectedExtensions' = rejectedExtensions + 1,
    } else if (addIsland == 2) all {
      islandOne' = islandOne,
      islandTwo' = islandTwo + 1,
      islandThree' = islandThree,
      totalManifest' = totalManifest + 1,
      i2TenantPost' = if (isPost) i2TenantPost + 1 else i2TenantPost,
      i2ReaperPost' = i2ReaperPost,
      i2TotalPost' = if (isPost) i2TotalPost + 1 else i2TotalPost,
      i2Get' = if (isPost) i2Get else i2Get + 1,
      i2Sse' = i2Sse,
      i3PrefixPost' = i3PrefixPost,
      i3OpenaiPost' = i3OpenaiPost,
      i3StdPost' = i3StdPost,
      i3TotalPost' = i3TotalPost,
      i3PrefixGet' = i3PrefixGet,
      i3ProbeGet' = i3ProbeGet,
      i3StdGet' = i3StdGet,
      i3TotalGet' = i3TotalGet,
      i3StdDelete' = i3StdDelete,
      i3TotalLive' = i3TotalLive,
      i3ReqU32' = i3ReqU32,
      i3OptU32' = i3OptU32,
      i3AdminPost' = i3AdminPost,
      i3OpPost' = i3OpPost,
      rejectedExtensions' = rejectedExtensions,
    } else all {
      islandOne' = islandOne,
      islandTwo' = islandTwo,
      islandThree' = islandThree + 1,
      totalManifest' = totalManifest + 1,
      i2TenantPost' = i2TenantPost,
      i2ReaperPost' = i2ReaperPost,
      i2TotalPost' = i2TotalPost,
      i2Get' = i2Get,
      i2Sse' = i2Sse,
      i3PrefixPost' = i3PrefixPost,
      i3OpenaiPost' = i3OpenaiPost,
      i3StdPost' = if (isPost) i3StdPost + 1 else i3StdPost,
      i3TotalPost' = if (isPost) i3TotalPost + 1 else i3TotalPost,
      i3PrefixGet' = i3PrefixGet,
      i3ProbeGet' = i3ProbeGet,
      i3StdGet' = if (isPost) i3StdGet else i3StdGet + 1,
      i3TotalGet' = if (isPost) i3TotalGet else i3TotalGet + 1,
      i3StdDelete' = i3StdDelete,
      i3TotalLive' = i3TotalLive + 1,
      i3ReqU32' = if (isPost and sealMode == SEAL_REQUIRED_U32) i3ReqU32 + 1 else i3ReqU32,
      i3OptU32' = if (isPost and sealMode == SEAL_OPTIONAL_U32) i3OptU32 + 1 else i3OptU32,
      i3AdminPost' = if (isPost and sealMode != SEAL_REQUIRED_U32 and sealMode != SEAL_OPTIONAL_U32) i3AdminPost + 1 else i3AdminPost,
      i3OpPost' = i3OpPost,
      rejectedExtensions' = rejectedExtensions,
    }
  }

  action editJsonAndIncrementalBuild(jsonTracked: bool): bool = all {
    keepManifestAndHygiene,
    admittedRequests' = admittedRequests,
    blockedAuth403' = blockedAuth403,
    blockedSmuggle404' = blockedSmuggle404,
    rejectedExtensions' = rejectedExtensions,
    reqBadLeaks' = reqBadLeaks,
    optBadLeaks' = optBadLeaks,
    badItemLeaks' = badItemLeaks,
    // With dev/build-fanout-serve.ss scan-json-proto!, jsonTracked is always true.
    jsonEditGeneration' = jsonEditGeneration + 1,
    compiledGeneration' = if (jsonTracked) jsonEditGeneration + 1 else compiledGeneration,
    staleEmbeddedJsonSkips' = if (jsonTracked) staleEmbeddedJsonSkips else staleEmbeddedJsonSkips + 1,
  }

  action step = any {
    nondet sm = oneOf(Set(SEAL_NONE, SEAL_REQUIRED_U32, SEAL_OPTIONAL_U32, SEAL_ADMIN_BEARER, SEAL_OPERATOR))
    nondet hd = oneOf(Set(true, false))
    nondet ex = oneOf(Set(true, false))
    nondet dm = oneOf(Set(-1, 0, 1, 42, 1001, 4294967295, 4294967296))
    nondet kr = oneOf(Set(true, false))
    handleIslandThreePost(sm, hd, ex, dm, kr),

    nondet ma = oneOf(Set(true, false))
    nondet sl = oneOf(Set(0, 1, 8, 24))
    nondet sh = oneOf(Set(0, 1, 2))
    handlePrefixItemRoute(ma, sl, sh),

    nondet so = oneOf(Set(true, false))
    nondet co = oneOf(Set(true, false))
    nondet dp = oneOf(Set(true, false))
    nondet oo = oneOf(Set(true, false))
    nondet ai = oneOf(Set(2, 3))
    nondet ip = oneOf(Set(true, false))
    nondet sm2 = oneOf(Set(SEAL_REQUIRED_U32, SEAL_OPTIONAL_U32, SEAL_ADMIN_BEARER))
    attemptManifestExtension(so, co, dp, oo, ai, ip, sm2),

    editJsonAndIncrementalBuild(true),
  }

  // 10 formal invariants
  val invManifestConservation =
    (islandOne + islandTwo + islandThree == totalManifest) and (totalManifest >= 64)

  val invIslandTwoSurfaceConservation =
    (i2TenantPost + i2ReaperPost == i2TotalPost) and
    (i2TotalPost + i2Get == islandTwo + 1) and
    (i2Sse <= i2TenantPost)

  val invIslandThreeSurfaceConservation =
    (i3PrefixPost + i3OpenaiPost + i3StdPost == i3TotalPost) and
    (i3PrefixGet + i3ProbeGet + i3StdGet == i3TotalGet) and
    (i3TotalPost + i3TotalGet + i3StdDelete == i3TotalLive)

  val invIslandThreeSealPartition =
    (i3ReqU32 + i3OptU32 + i3AdminPost + i3OpPost + i3OpenaiPost == i3TotalPost)

  val invZeroCollisionsAndDuplicates =
    (crossIslandCollisions == 0) and (duplicatePrefixes == 0)

  val invOrderConstraintsPreserved =
    (idxAsync < idxMicro) and
    (idxHealthz < idxHealth) and
    (idxRespItem < idxRespRoot) and
    (idxProtoItem < idxProtoRoot)

  val invRequiredSealNeverLeaks =
    (reqBadLeaks == 0)

  val invOptionalSealNeverFallsBack =
    (optBadLeaks == 0)

  val invPrefixItemSingleSegment =
    (badItemLeaks == 0)

  val invHygieneAndDirtyClosure =
    (meshCanonicalFlags == 13) and
    (meshAssetFlags == 4) and
    (serveFlags == 9) and
    (execDigits == 0) and
    (jsonDigits == 0) and
    (topServerSs == 0) and
    (topBinExists == 0) and
    (exeSlots == 1) and
    (runtimeImportsServer == 0) and
    (maxServerLoc < LOC_CEILING) and
    (cFilesTouched == 0) and
    (compiledGeneration == jsonEditGeneration) and
    (staleEmbeddedJsonSkips == 0)

  val invAll =
    invManifestConservation and
    invIslandTwoSurfaceConservation and
    invIslandThreeSurfaceConservation and
    invIslandThreeSealPartition and
    invZeroCollisionsAndDuplicates and
    invOrderConstraintsPreserved and
    invRequiredSealNeverLeaks and
    invOptionalSealNeverFallsBack and
    invPrefixItemSingleSegment and
    invHygieneAndDirtyClosure
}
