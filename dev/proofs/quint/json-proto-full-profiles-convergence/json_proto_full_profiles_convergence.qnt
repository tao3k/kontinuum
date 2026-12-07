// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0140 (REQ-JPROTO-11..15) Pure-Integer State-Space Safety Model:
//   Models:
//     1. Complete Plane-1 json-proto catalog (40 canonical zero-digit JSONs:
//        10 runtime manifests + 6 platform specs + 24 inference specs).
//     2. Two-tier POO inheritance (nested hardware partial override for
//        Apple Silicon Pro -> Max & CUDA Ada -> Hopper; absent-slot `.has?`
//        isolation between Gemma-4 MoE and Dense branches).
//     3. Apple Silicon kernel overlay & semantic kernel-family SRAM/batch admission.
//     4. REQ-IDWR-96 cluster-router surface synchronization (12 entries / 13 live routes)
//        and Island-3 `/v1/cluster/` reserved-namespace containment for state handoff.
//     5. Physical mtime `touch` dirty-closure rebuild soundness and topological
//        `json-proto-codec < openjev-compact` ordering in `dev/build-kontinuum.ss`.
//     6. Mount layering DAG (`Profiles=1 <= Runtime=2 <= Server=3`) and zero-digit gate.

module json_proto_full_profiles_convergence {
  // Mount plane ranks
  pure val PLANE_PROFILES: int = 1
  pure val PLANE_RUNTIME: int  = 2
  pure val PLANE_SERVER: int   = 3

  // Owner module IDs (0..7 = 8 json-proto owners)
  pure val OWN_MANIFEST: int = 0  // 10 jsons (Plane 2)
  pure val OWN_CUDA: int     = 1  //  2 jsons (Plane 1)
  pure val OWN_APPLE: int    = 2  //  4 jsons (Plane 1)
  pure val OWN_OPENJEV: int  = 3  //  5 jsons (Plane 1)
  pure val OWN_DEEPSEEK: int = 4  //  4 jsons (Plane 1)
  pure val OWN_LLAMA: int    = 5  //  4 jsons (Plane 1)
  pure val OWN_QWEN: int     = 6  //  4 jsons (Plane 1)
  pure val OWN_GEMMA: int    = 7  //  7 jsons (Plane 1)

  pure val TOTAL_CANONICAL_JSONS: int = 40
  pure val OWNER_COUNT: int = 8

  pure def ownerJsonCount(o: int): int =
    if (o == OWN_MANIFEST) 10
    else if (o == OWN_CUDA) 2
    else if (o == OWN_APPLE) 4
    else if (o == OWN_OPENJEV) 5
    else if (o == OWN_DEEPSEEK) 4
    else if (o == OWN_LLAMA) 4
    else if (o == OWN_QWEN) 4
    else if (o == OWN_GEMMA) 7
    else 0

  pure def ownerPlane(o: int): int =
    if (o == OWN_MANIFEST) PLANE_RUNTIME else PLANE_PROFILES

  pure def ownerCompiledInServeBundle(o: int): bool =
    o == OWN_MANIFEST or o == OWN_CUDA or o == OWN_APPLE or o == OWN_OPENJEV

  // Bitmask slots for Gemma optional slot preservation:
  // bit 0: n-routed-experts, bit 1: ffn-dim, bit 2: rolling-cold-layers, bit 3: moe-ffn-dim
  pure val SLOT_ROUTED_EXPERTS: int = 0
  pure val SLOT_DENSE_FFN_DIM: int  = 1
  pure val SLOT_ROLLING_COLD: int   = 2
  pure val SLOT_MOE_FFN_DIM: int    = 3

  // Apple Silicon nested hardware fields (0..8)
  // Pro defines 0..8; Max overrides {0,2,4,5,6,7,8}, inherits {1=backend, 3=max-sram-bytes}
  pure val HW_BACKEND_SLOT: int = 1
  pure val HW_SRAM_SLOT: int    = 3
  pure val APPLE_MAX_OVERRIDES: Set[int] = Set(0, 2, 4, 5, 6, 7, 8)
  pure val APPLE_PRO_SLOTS: Set[int]     = Set(0, 1, 2, 3, 4, 5, 6, 7, 8)

  // Mutable state
  var jsonMtime: int -> int        // owner id -> latest json mtime epoch
  var artifactMtime: int -> int    // owner id -> compiled artifact mtime epoch
  var dirtyOwners: Set[int]        // owners pending incremental rebuild
  var tick: int

  // Cluster router route counts (REQ-IDWR-96 synced)
  var routerEntries: int
  var routerPost: int
  var routerGet: int
  var routerDelete: int
  var routerHasInterfaceRoute: bool
  var handoffInsideClusterNs: bool

  // Optional POO slot sets (exact `.has?` tracking)
  var gemmaMoeSlots: Set[int]
  var gemmaDenseSlots: Set[int]

  // Apple semantic kernel family specialization counter & reject log
  var admittedFamilies: int
  var rejectedBadFamilies: int
  var appleProfileDigestsMatched: int

  // Rejected bad schema / layering / digit / build-order probes
  var rejectedUnknownKey: int
  var rejectedUpwardImport: int
  var rejectedDigitFilename: int
  var rejectedBadBuildOrder: int

  // Build order indices in `dev/build-kontinuum.ss`
  var codecBuildIdx: int
  var openjevBuildIdx: int

  // Track whether lean server bundle ever pulls `:clan/poo/mop`
  var serveBundlePullsMop: bool

  action init = all {
    jsonMtime' = 0.to(OWNER_COUNT - 1).mapBy(_ => 1),
    artifactMtime' = 0.to(OWNER_COUNT - 1).mapBy(_ => 1),
    dirtyOwners' = Set(),
    tick' = 1,
    routerEntries' = 12,
    routerPost' = 2,
    routerGet' = 10,
    routerDelete' = 1,
    routerHasInterfaceRoute' = true,
    handoffInsideClusterNs' = true,
    gemmaMoeSlots' = Set(SLOT_ROUTED_EXPERTS, SLOT_MOE_FFN_DIM),
    gemmaDenseSlots' = Set(SLOT_DENSE_FFN_DIM, SLOT_ROLLING_COLD),
    admittedFamilies' = 19,
    rejectedBadFamilies' = 0,
    appleProfileDigestsMatched' = 10,
    rejectedUnknownKey' = 0,
    rejectedUpwardImport' = 0,
    rejectedDigitFilename' = 0,
    rejectedBadBuildOrder' = 0,
    codecBuildIdx' = 0,
    openjevBuildIdx' = 1,
    serveBundlePullsMop' = false,
  }

  // Physical `touch` of a canonical JSON prototype marks its owner (and dependents) dirty
  action touchCanonicalJson(ownerId: int): bool = all {
    ownerId >= 0,
    ownerId < OWNER_COUNT,
    tick < 1000,
    val nextTick = tick + 1
    all {
      tick' = nextTick,
      jsonMtime' = jsonMtime.set(ownerId, nextTick),
      artifactMtime' = artifactMtime,
      dirtyOwners' = dirtyOwners.union(Set(ownerId)),
      routerEntries' = routerEntries,
      routerPost' = routerPost,
      routerGet' = routerGet,
      routerDelete' = routerDelete,
      routerHasInterfaceRoute' = routerHasInterfaceRoute,
      handoffInsideClusterNs' = handoffInsideClusterNs,
      gemmaMoeSlots' = gemmaMoeSlots,
      gemmaDenseSlots' = gemmaDenseSlots,
      admittedFamilies' = admittedFamilies,
      rejectedBadFamilies' = rejectedBadFamilies,
      appleProfileDigestsMatched' = appleProfileDigestsMatched,
      rejectedUnknownKey' = rejectedUnknownKey,
      rejectedUpwardImport' = rejectedUpwardImport,
      rejectedDigitFilename' = rejectedDigitFilename,
      rejectedBadBuildOrder' = rejectedBadBuildOrder,
      codecBuildIdx' = codecBuildIdx,
      openjevBuildIdx' = openjevBuildIdx,
      serveBundlePullsMop' = serveBundlePullsMop,
    }
  }

  // Incremental rebuild compiles a dirty owner and clears it from dirty set
  action rebuildDirtyOwner(ownerId: int): bool = all {
    dirtyOwners.contains(ownerId),
    tick < 1000,
    val nextTick = tick + 1
    all {
      tick' = nextTick,
      jsonMtime' = jsonMtime,
      artifactMtime' = artifactMtime.set(ownerId, nextTick),
      dirtyOwners' = dirtyOwners.exclude(Set(ownerId)),
      routerEntries' = routerEntries,
      routerPost' = routerPost,
      routerGet' = routerGet,
      routerDelete' = routerDelete,
      routerHasInterfaceRoute' = routerHasInterfaceRoute,
      handoffInsideClusterNs' = handoffInsideClusterNs,
      gemmaMoeSlots' = gemmaMoeSlots,
      gemmaDenseSlots' = gemmaDenseSlots,
      admittedFamilies' = admittedFamilies,
      rejectedBadFamilies' = rejectedBadFamilies,
      appleProfileDigestsMatched' = appleProfileDigestsMatched,
      rejectedUnknownKey' = rejectedUnknownKey,
      rejectedUpwardImport' = rejectedUpwardImport,
      rejectedDigitFilename' = rejectedDigitFilename,
      rejectedBadBuildOrder' = rejectedBadBuildOrder,
      codecBuildIdx' = codecBuildIdx,
      openjevBuildIdx' = openjevBuildIdx,
      serveBundlePullsMop' = serveBundlePullsMop,
    }
  }

  // Attempt to specialize a KernelFamilySpec. with candidate tile/batch/SRAM values
  action probeKernelFamily(tileM: int, maxBatch: int, sramBytes: int, sramCap: int): bool = {
    val valid = tileM > 0 and sramBytes >= 0 and sramBytes <= sramCap and maxBatch >= tileM
    all {
      admittedFamilies' = if (valid and admittedFamilies < 64) admittedFamilies + 1 else admittedFamilies,
      rejectedBadFamilies' = if (not(valid)) rejectedBadFamilies + 1 else rejectedBadFamilies,
      jsonMtime' = jsonMtime,
      artifactMtime' = artifactMtime,
      dirtyOwners' = dirtyOwners,
      tick' = tick,
      routerEntries' = routerEntries,
      routerPost' = routerPost,
      routerGet' = routerGet,
      routerDelete' = routerDelete,
      routerHasInterfaceRoute' = routerHasInterfaceRoute,
      handoffInsideClusterNs' = handoffInsideClusterNs,
      gemmaMoeSlots' = gemmaMoeSlots,
      gemmaDenseSlots' = gemmaDenseSlots,
      appleProfileDigestsMatched' = appleProfileDigestsMatched,
      rejectedUnknownKey' = rejectedUnknownKey,
      rejectedUpwardImport' = rejectedUpwardImport,
      rejectedDigitFilename' = rejectedDigitFilename,
      rejectedBadBuildOrder' = rejectedBadBuildOrder,
      codecBuildIdx' = codecBuildIdx,
      openjevBuildIdx' = openjevBuildIdx,
      serveBundlePullsMop' = serveBundlePullsMop,
    }
  }

  // Fail-closed schema / mount-layering / digit-filename / build-order probes
  action probeFailClosed(kind: int, srcPlane: int, dstPlane: int): bool = all {
    rejectedUnknownKey' = if (kind == 0) rejectedUnknownKey + 1 else rejectedUnknownKey,
    rejectedUpwardImport' = if (kind == 1 and srcPlane < dstPlane) rejectedUpwardImport + 1 else rejectedUpwardImport,
    rejectedDigitFilename' = if (kind == 2) rejectedDigitFilename + 1 else rejectedDigitFilename,
    rejectedBadBuildOrder' = if (kind == 3) rejectedBadBuildOrder + 1 else rejectedBadBuildOrder,
    jsonMtime' = jsonMtime,
    artifactMtime' = artifactMtime,
    dirtyOwners' = dirtyOwners,
    tick' = tick,
    routerEntries' = routerEntries,
    routerPost' = routerPost,
    routerGet' = routerGet,
    routerDelete' = routerDelete,
    routerHasInterfaceRoute' = routerHasInterfaceRoute,
    handoffInsideClusterNs' = handoffInsideClusterNs,
    gemmaMoeSlots' = gemmaMoeSlots,
    gemmaDenseSlots' = gemmaDenseSlots,
    admittedFamilies' = admittedFamilies,
    rejectedBadFamilies' = rejectedBadFamilies,
    appleProfileDigestsMatched' = appleProfileDigestsMatched,
    codecBuildIdx' = codecBuildIdx,
    openjevBuildIdx' = openjevBuildIdx,
    serveBundlePullsMop' = serveBundlePullsMop,
  }

  // Derive a Gemma quantization variant (overrides only profile-id & weight-dtype, preserves optional slot sets)
  action deriveQuantVariant(isMoe: bool): bool = all {
    gemmaMoeSlots' = gemmaMoeSlots,
    gemmaDenseSlots' = gemmaDenseSlots,
    jsonMtime' = jsonMtime,
    artifactMtime' = artifactMtime,
    dirtyOwners' = dirtyOwners,
    tick' = tick,
    routerEntries' = routerEntries,
    routerPost' = routerPost,
    routerGet' = routerGet,
    routerDelete' = routerDelete,
    routerHasInterfaceRoute' = routerHasInterfaceRoute,
    handoffInsideClusterNs' = handoffInsideClusterNs,
    admittedFamilies' = admittedFamilies,
    rejectedBadFamilies' = rejectedBadFamilies,
    appleProfileDigestsMatched' = appleProfileDigestsMatched,
    rejectedUnknownKey' = rejectedUnknownKey,
    rejectedUpwardImport' = rejectedUpwardImport,
    rejectedDigitFilename' = rejectedDigitFilename,
    rejectedBadBuildOrder' = rejectedBadBuildOrder,
    codecBuildIdx' = codecBuildIdx,
    openjevBuildIdx' = openjevBuildIdx,
    serveBundlePullsMop' = serveBundlePullsMop,
  }

  action step = any {
    nondet o = 0.to(OWNER_COUNT - 1).oneOf()
    touchCanonicalJson(o),
    nondet o = 0.to(OWNER_COUNT - 1).oneOf()
    rebuildDirtyOwner(o),
    nondet tm = Set(0, 32, 64, 128, 256).oneOf()
    nondet mb = Set(16, 32, 1024, 4096).oneOf()
    nondet sb = Set(256, 12800, 16384, 16385, 32768).oneOf()
    probeKernelFamily(tm, mb, sb, 16384),
    nondet k = Set(0, 1, 2, 3).oneOf()
    nondet sp = Set(1, 2, 3).oneOf()
    nondet dp = Set(1, 2, 3).oneOf()
    probeFailClosed(k, sp, dp),
    nondet isMoe = Set(true, false).oneOf()
    deriveQuantVariant(isMoe),
  }

  // 10 Safety Invariants
  val invCanonicalJsonTotal: bool =
    0.to(OWNER_COUNT - 1).fold(0, (acc, o) => acc + ownerJsonCount(o)) == TOTAL_CANONICAL_JSONS

  val invDirtyClosureSound: bool =
    0.to(OWNER_COUNT - 1).forall(o =>
      jsonMtime.get(o) <= artifactMtime.get(o) or dirtyOwners.contains(o))

  val invCleanArtifactFresh: bool =
    0.to(OWNER_COUNT - 1).forall(o =>
      not(dirtyOwners.contains(o)) implies artifactMtime.get(o) >= jsonMtime.get(o))

  val invAppleNestedHwInheritance: bool =
    not(APPLE_MAX_OVERRIDES.contains(HW_BACKEND_SLOT)) and
    not(APPLE_MAX_OVERRIDES.contains(HW_SRAM_SLOT)) and
    APPLE_MAX_OVERRIDES.union(Set(HW_BACKEND_SLOT, HW_SRAM_SLOT)) == APPLE_PRO_SLOTS

  val invGemmaAbsentSlotIsolation: bool =
    gemmaMoeSlots.contains(SLOT_ROUTED_EXPERTS) and
    not(gemmaMoeSlots.contains(SLOT_DENSE_FFN_DIM)) and
    gemmaDenseSlots.contains(SLOT_DENSE_FFN_DIM) and
    not(gemmaDenseSlots.contains(SLOT_ROUTED_EXPERTS)) and
    gemmaMoeSlots.intersect(gemmaDenseSlots) == Set()

  val invClusterRouterSynced: bool =
    routerEntries == 12 and
    routerPost == 2 and
    routerGet == 10 and
    routerDelete == 1 and
    (routerPost + routerGet + routerDelete) == 13 and
    routerHasInterfaceRoute and
    handoffInsideClusterNs

  val invBuildOrderTopological: bool =
    codecBuildIdx >= 0 and codecBuildIdx < openjevBuildIdx

  val invServeBundleLeanNoMop: bool =
    not(serveBundlePullsMop) and
    ownerCompiledInServeBundle(OWN_APPLE) and
    ownerCompiledInServeBundle(OWN_CUDA) and
    ownerCompiledInServeBundle(OWN_OPENJEV) and
    not(ownerCompiledInServeBundle(OWN_DEEPSEEK)) and
    not(ownerCompiledInServeBundle(OWN_LLAMA)) and
    not(ownerCompiledInServeBundle(OWN_QWEN)) and
    not(ownerCompiledInServeBundle(OWN_GEMMA))

  val invAppleDigestAndFamiliesBounded: bool =
    appleProfileDigestsMatched == 10 and
    admittedFamilies >= 19 and
    admittedFamilies <= 64

  val invMountPlanesOrdered: bool =
    0.to(OWNER_COUNT - 1).forall(o =>
      PLANE_PROFILES <= ownerPlane(o) and ownerPlane(o) <= PLANE_RUNTIME)

  val invAll: bool =
    invCanonicalJsonTotal and
    invDirtyClosureSound and
    invCleanArtifactFresh and
    invAppleNestedHwInheritance and
    invGemmaAbsentSlotIsolation and
    invClusterRouterSynced and
    invBuildOrderTopological and
    invServeBundleLeanNoMop and
    invAppleDigestAndFamiliesBounded and
    invMountPlanesOrdered
}
