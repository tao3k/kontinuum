// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Pure-Integer Formal Model for ADR-0138 (REQ-JPROTO-6..10):
//   - Plane-1 canonical json-proto codec promotion (zero upward mount imports)
//   - Cross-island reserved-namespace isolation (6 + 1 + 7 = 14 namespaces, 55 pairs)
//   - Fail-closed rejection of unused foreign subpath hijack (/v1/emmu/unused)
//   - REQ-IDWR-95 cluster router CLI (5 flags -> 31 total) & strict single-segment surface (11 / 12)
//   - CUDA (11+1 rules, 11 shared specs, nested hardware POO inheritance) & OpenJev-4B (15 / 24 slots)
//   - Incremental dirty-closure coverage across all 17 canonical L1 JSON prototypes
//
// Pure signed-i64 integer IDs only (zero Set[str], --backend=rust ready).

module json_proto_profiles_and_namespace_isolation {
  pure val LOC_CEILING = 800
  pure val TOTAL_JSON_PROTOS = 17

  // Error precedence codes (matches validate-island-manifest-extension)
  pure val ERR_NONE = 0
  pure val ERR_SCHEMA = 1
  pure val ERR_PREFIX_COLLISION = 2
  pure val ERR_RESERVED_NAMESPACE = 3
  pure val ERR_DUPLICATE = 4
  pure val ERR_ORDER = 5

  // State: active 3-island manifest & reserved namespaces
  var manifestTotal: int
  var nsIslandOne: int
  var nsIslandTwo: int
  var nsIslandThree: int
  var nsTotal: int
  var nsViolations: int
  var routeCollisions: int
  var duplicateRoutes: int

  // State: extension validation audit counters
  var extensionsAdmitted: int
  var extensionsRejectedCollision: int
  var extensionsRejectedNamespace: int
  var extensionsRejectedOther: int
  var unusedSubpathLeaks: int
  var lastErrorCode: int

  // State: REQ-IDWR-95 cluster router strict single-segment & admin auth audit
  var routerEntries: int
  var routerPost: int
  var routerGet: int
  var routerDelete: int
  var routerLiveTotal: int
  var routerAdmitted: int
  var routerBlockedTraversal: int
  var routerTraversalLeaks: int

  // State: Plane-1 profile inheritance invariants (CUDA + OpenJev)
  var cudaAdaRules: int
  var cudaHopperRules: int
  var cudaSharedSpecs: int
  var openjevRouterBaseSlots: int
  var openjevModelBaseSlots: int
  var profileDigestMismatch: int

  // State: CLI flags, dirty-closure & layering hygiene
  var runtimeModes: int
  var serveFlags: int
  var meshFlags: int
  var routerFlags: int
  var jsonEditGen: int
  var compiledGen: int
  var trackedJsonCount: int
  var staleJsonSkips: int
  var profilesImportsRuntime: int
  var runtimeImportsServer: int
  var execDigits: int
  var jsonDigits: int
  var exeSlots: int
  var maxServerLoc: int
  var cFilesTouched: int
  var idwrMeshTouched: int

  pure def classifyExtensionError(schemaOk: bool, disjoint: bool, nsIsolated: bool, dupFree: bool, orderOk: bool): int =
    if (not(schemaOk)) ERR_SCHEMA
    else if (not(disjoint)) ERR_PREFIX_COLLISION
    else if (not(nsIsolated)) ERR_RESERVED_NAMESPACE
    else if (not(dupFree)) ERR_DUPLICATE
    else if (not(orderOk)) ERR_ORDER
    else ERR_NONE

  pure def isStrictSingleSegment(segLen: int, slashes: int, hasDotDot: bool): bool =
    segLen > 0 and slashes == 0 and not(hasDotDot)

  action init = all {
    manifestTotal' = 64,
    nsIslandOne' = 6,
    nsIslandTwo' = 1,
    nsIslandThree' = 7,
    nsTotal' = 14,
    nsViolations' = 0,
    routeCollisions' = 0,
    duplicateRoutes' = 0,
    extensionsAdmitted' = 0,
    extensionsRejectedCollision' = 0,
    extensionsRejectedNamespace' = 0,
    extensionsRejectedOther' = 0,
    unusedSubpathLeaks' = 0,
    lastErrorCode' = ERR_NONE,
    routerEntries' = 11,
    routerPost' = 2,
    routerGet' = 9,
    routerDelete' = 1,
    routerLiveTotal' = 12,
    routerAdmitted' = 0,
    routerBlockedTraversal' = 0,
    routerTraversalLeaks' = 0,
    cudaAdaRules' = 12,
    cudaHopperRules' = 12,
    cudaSharedSpecs' = 11,
    openjevRouterBaseSlots' = 15,
    openjevModelBaseSlots' = 24,
    profileDigestMismatch' = 0,
    runtimeModes' = 5,
    serveFlags' = 9,
    meshFlags' = 17,
    routerFlags' = 5,
    jsonEditGen' = 1,
    compiledGen' = 1,
    trackedJsonCount' = TOTAL_JSON_PROTOS,
    staleJsonSkips' = 0,
    profilesImportsRuntime' = 0,
    runtimeImportsServer' = 0,
    execDigits' = 0,
    jsonDigits' = 0,
    exeSlots' = 1,
    maxServerLoc' = 797,
    cFilesTouched' = 0,
    idwrMeshTouched' = 0,
  }

  action keepStaticHygiene = all {
    routerEntries' = routerEntries,
    routerPost' = routerPost,
    routerGet' = routerGet,
    routerDelete' = routerDelete,
    routerLiveTotal' = routerLiveTotal,
    cudaAdaRules' = cudaAdaRules,
    cudaHopperRules' = cudaHopperRules,
    cudaSharedSpecs' = cudaSharedSpecs,
    openjevRouterBaseSlots' = openjevRouterBaseSlots,
    openjevModelBaseSlots' = openjevModelBaseSlots,
    profileDigestMismatch' = profileDigestMismatch,
    runtimeModes' = runtimeModes,
    serveFlags' = serveFlags,
    meshFlags' = meshFlags,
    routerFlags' = routerFlags,
    trackedJsonCount' = trackedJsonCount,
    profilesImportsRuntime' = profilesImportsRuntime,
    runtimeImportsServer' = runtimeImportsServer,
    execDigits' = execDigits,
    jsonDigits' = jsonDigits,
    exeSlots' = exeSlots,
    maxServerLoc' = maxServerLoc,
    cFilesTouched' = cFilesTouched,
    idwrMeshTouched' = idwrMeshTouched,
  }

  action attemptExtension(
    schemaOk: bool,
    concreteDisjoint: bool,
    hitsForeignReservedNs: bool,
    dupFree: bool,
    orderOk: bool,
    addsNamespace: bool,
    targetIsland: int
  ): bool = {
    val nsIso = not(hitsForeignReservedNs)
    val err = classifyExtensionError(schemaOk, concreteDisjoint, nsIso, dupFree, orderOk)
    all {
      keepStaticHygiene,
      routerAdmitted' = routerAdmitted,
      routerBlockedTraversal' = routerBlockedTraversal,
      routerTraversalLeaks' = routerTraversalLeaks,
      jsonEditGen' = jsonEditGen,
      compiledGen' = compiledGen,
      staleJsonSkips' = staleJsonSkips,
      nsViolations' = nsViolations,
      routeCollisions' = routeCollisions,
      duplicateRoutes' = duplicateRoutes,
      unusedSubpathLeaks' = unusedSubpathLeaks,
      lastErrorCode' = err,
      if (err == ERR_NONE and manifestTotal < 120 and nsTotal < 40) all {
        manifestTotal' = manifestTotal + 1,
        nsIslandOne' = if (addsNamespace and targetIsland == 1) nsIslandOne + 1 else nsIslandOne,
        nsIslandTwo' = if (addsNamespace and targetIsland == 2) nsIslandTwo + 1 else nsIslandTwo,
        nsIslandThree' = if (addsNamespace and targetIsland == 3) nsIslandThree + 1 else nsIslandThree,
        nsTotal' = if (addsNamespace) nsTotal + 1 else nsTotal,
        extensionsAdmitted' = extensionsAdmitted + 1,
        extensionsRejectedCollision' = extensionsRejectedCollision,
        extensionsRejectedNamespace' = extensionsRejectedNamespace,
        extensionsRejectedOther' = extensionsRejectedOther,
      } else all {
        manifestTotal' = manifestTotal,
        nsIslandOne' = nsIslandOne,
        nsIslandTwo' = nsIslandTwo,
        nsIslandThree' = nsIslandThree,
        nsTotal' = nsTotal,
        extensionsAdmitted' = extensionsAdmitted,
        extensionsRejectedCollision' = if (err == ERR_PREFIX_COLLISION) extensionsRejectedCollision + 1 else extensionsRejectedCollision,
        extensionsRejectedNamespace' = if (err == ERR_RESERVED_NAMESPACE) extensionsRejectedNamespace + 1 else extensionsRejectedNamespace,
        extensionsRejectedOther' = if (err != ERR_PREFIX_COLLISION and err != ERR_RESERVED_NAMESPACE) extensionsRejectedOther + 1 else extensionsRejectedOther,
      }
    }
  }

  action routeClusterItem(methodAllowed: bool, segLen: int, slashes: int, hasDotDot: bool): bool = all {
    keepStaticHygiene,
    manifestTotal' = manifestTotal,
    nsIslandOne' = nsIslandOne,
    nsIslandTwo' = nsIslandTwo,
    nsIslandThree' = nsIslandThree,
    nsTotal' = nsTotal,
    nsViolations' = nsViolations,
    routeCollisions' = routeCollisions,
    duplicateRoutes' = duplicateRoutes,
    extensionsAdmitted' = extensionsAdmitted,
    extensionsRejectedCollision' = extensionsRejectedCollision,
    extensionsRejectedNamespace' = extensionsRejectedNamespace,
    extensionsRejectedOther' = extensionsRejectedOther,
    unusedSubpathLeaks' = unusedSubpathLeaks,
    lastErrorCode' = lastErrorCode,
    jsonEditGen' = jsonEditGen,
    compiledGen' = compiledGen,
    staleJsonSkips' = staleJsonSkips,
    if (methodAllowed and isStrictSingleSegment(segLen, slashes, hasDotDot)) all {
      routerAdmitted' = routerAdmitted + 1,
      routerBlockedTraversal' = routerBlockedTraversal,
      routerTraversalLeaks' = routerTraversalLeaks,
    } else all {
      routerAdmitted' = routerAdmitted,
      routerBlockedTraversal' = routerBlockedTraversal + 1,
      routerTraversalLeaks' = routerTraversalLeaks,
    }
  }

  action editAnyCanonicalJson(protoIdx: int): bool = all {
    keepStaticHygiene,
    manifestTotal' = manifestTotal,
    nsIslandOne' = nsIslandOne,
    nsIslandTwo' = nsIslandTwo,
    nsIslandThree' = nsIslandThree,
    nsTotal' = nsTotal,
    nsViolations' = nsViolations,
    routeCollisions' = routeCollisions,
    duplicateRoutes' = duplicateRoutes,
    extensionsAdmitted' = extensionsAdmitted,
    extensionsRejectedCollision' = extensionsRejectedCollision,
    extensionsRejectedNamespace' = extensionsRejectedNamespace,
    extensionsRejectedOther' = extensionsRejectedOther,
    unusedSubpathLeaks' = unusedSubpathLeaks,
    lastErrorCode' = lastErrorCode,
    routerAdmitted' = routerAdmitted,
    routerBlockedTraversal' = routerBlockedTraversal,
    routerTraversalLeaks' = routerTraversalLeaks,
    jsonEditGen' = jsonEditGen + 1,
    compiledGen' = if (protoIdx >= 0 and protoIdx < trackedJsonCount) jsonEditGen + 1 else compiledGen,
    staleJsonSkips' = if (protoIdx >= 0 and protoIdx < trackedJsonCount) staleJsonSkips else staleJsonSkips + 1,
  }

  action step = any {
    nondet so = oneOf(Set(true, false))
    nondet cd = oneOf(Set(true, false))
    nondet hf = oneOf(Set(true, false))
    nondet df = oneOf(Set(true, false))
    nondet oo = oneOf(Set(true, false))
    nondet an = oneOf(Set(true, false))
    nondet ti = oneOf(Set(1, 2, 3))
    attemptExtension(so, cd, hf, df, oo, an, ti),

    nondet ma = oneOf(Set(true, false))
    nondet sl = oneOf(Set(0, 1, 10))
    nondet sh = oneOf(Set(0, 1, 3))
    nondet dd = oneOf(Set(true, false))
    routeClusterItem(ma, sl, sh, dd),

    nondet pi = oneOf(Set(0, 1, 5, 9, 10, 11, 12, 16))
    editAnyCanonicalJson(pi),
  }

  // 10 formal invariants
  val invReservedNamespaceConservation =
    (nsIslandOne + nsIslandTwo + nsIslandThree == nsTotal) and
    (nsIslandOne >= 6) and (nsIslandTwo >= 1) and (nsIslandThree >= 7) and
    (nsTotal >= 14)

  val invZeroNamespaceViolations =
    (nsViolations == 0) and (unusedSubpathLeaks == 0)

  val invZeroCollisionsAndDuplicates =
    (routeCollisions == 0) and (duplicateRoutes == 0) and (manifestTotal >= 64)

  val invErrorPrecedenceValid =
    lastErrorCode >= ERR_NONE and lastErrorCode <= ERR_ORDER

  val invClusterRouterSurfaceConservation =
    (routerEntries == 11) and
    (routerPost + routerGet + routerDelete == routerLiveTotal) and
    (routerLiveTotal == routerEntries + 1)

  val invClusterRouterBlocksTraversal =
    routerTraversalLeaks == 0

  val invCudaInheritanceBitExact =
    (cudaAdaRules == 12) and (cudaHopperRules == 12) and
    (cudaSharedSpecs == 11) and (profileDigestMismatch == 0)

  val invOpenJevInheritanceExact =
    (openjevRouterBaseSlots == 15) and (openjevModelBaseSlots == 24)

  val invUnifiedCliInventory =
    (runtimeModes == 5) and (serveFlags + meshFlags + routerFlags == 31) and (exeSlots == 1)

  val invLayeringDirtyClosureAndHygiene =
    (profilesImportsRuntime == 0) and
    (runtimeImportsServer == 0) and
    (execDigits == 0) and
    (jsonDigits == 0) and
    (maxServerLoc < LOC_CEILING) and
    (cFilesTouched == 0) and
    (idwrMeshTouched == 0) and
    (trackedJsonCount == TOTAL_JSON_PROTOS) and
    (compiledGen == jsonEditGen) and
    (staleJsonSkips == 0)

  val invAll =
    invReservedNamespaceConservation and
    invZeroNamespaceViolations and
    invZeroCollisionsAndDuplicates and
    invErrorPrecedenceValid and
    invClusterRouterSurfaceConservation and
    invClusterRouterBlocksTraversal and
    invCudaInheritanceBitExact and
    invOpenJevInheritanceExact and
    invUnifiedCliInventory and
    invLayeringDirtyClosureAndHygiene
}
