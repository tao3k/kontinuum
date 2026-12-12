// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0142 (REQ-JPROTO-16..20) Pure-Integer State-Space Safety Model:
//   - Unified diamond dependency REV cohort (agentic-ai-lab -> core/yuanxu,
//     gerbil-ascent, orgize -> gerbil-parser -> single gerbil-poo revision)
//   - RFC 169 21-module inference-boundary cache rebuild & legacy funs eviction
//   - Plane-1 :clan/poo/type algebraic codec unification (zero :clan/poo/mop,
//     strict finite-real rejection, dual Record/ProtoRecord decoding)
//   - Table-driven ADR-0139 distributed protocol bridge (primary always Island 2
//     with required-u32 POST seal; fallback strictly when Island 3 absent;
//     strict single-segment prefix-item match)
//   - REQ-IDWR-97 cluster router (16 entries / 17 live) & REQ-IDWR-96 state
//     handoff (5 entries) plus 42 canonical zero-digit JSON prototypes.

module agentic_lab_rev_and_typed_json_proto {

  // Pure integer constants (zero Set[str], signed i64 safe)
  pure val REV_OLD_POO: int = 1
  pure val REV_UNIFIED_POO: int = 2
  pure val REV_FUTURE_POO: int = 3

  pure val TARGET_CLOSED_MODS: int = 21
  pure val CORE_ISLAND_TOTAL: int = 64
  pure val CR_ENTRIES: int = 16
  pure val CR_POST: int = 6
  pure val CR_GET: int = 10
  pure val CR_DEL: int = 1
  pure val BRIDGE_PRIMARY: int = 3
  pure val BRIDGE_FALLBACK: int = 3
  pure val HANDOFF_ENTRIES: int = 5
  pure val MANIFEST_JSONS: int = 12
  pure val PLATFORM_JSONS: int = 6
  pure val INFERENCE_JSONS: int = 24
  pure val MAX_SERVER_LOC_BOUND: int = 800

  // Route class IDs
  pure val RT_BRIDGE_PRIM_GET: int = 10   // GET /v1/protocols/telemetry
  pure val RT_BRIDGE_PRIM_POST: int = 11  // POST /v1/protocols/{load,negotiate}
  pure val RT_BRIDGE_FALL_EXACT: int = 12 // GET /v1/protocols, POST /v1/routing/cache-affinity
  pure val RT_BRIDGE_FALL_ITEM: int = 13  // GET /v1/protocols/{id} (1 segment)
  pure val RT_BRIDGE_SMUGGLE: int = 14    // GET /v1/protocols/a/b or empty id

  // Outcome IDs
  pure val OUT_ISLAND_TWO: int = 2
  pure val OUT_ISLAND_THREE: int = 3
  pure val OUT_REJECT_403: int = 403
  pure val OUT_REJECT_404: int = 404

  // State variables
  var pooRev: int
  var yuanxuPooRev: int
  var ascentPooRev: int
  var parserPooRev: int
  var orgizePooRev: int
  var labSynced: bool

  var compiledMods: int
  var funcBeforeObjects: bool
  var prototypesBuilt: bool
  var legacyGhostFuns: int
  var storeUsesFunc: bool

  var mopImports: int
  var nonFiniteAccepted: int
  var nonFiniteRejected: int
  var dualRecordDecoded: int
  var unknownSlotRejected: int

  var idwrPresent: bool
  var lastRoute: int
  var lastTenantValid: bool
  var lastOutcome: int
  var bridgeSmuggleAllowed: int
  var unsealedPrimPostAllowed: int

  var canonicalJsons: int
  var orphanJsons: int
  var profilesImpRt: int
  var rtImpSrv: int
  var execDigits: int
  var maxServerLoc: int
  var cFilesChanged: int

  pure def evalBridgeDispatch(rt: int, hasIdwr: bool, tenantOk: bool): int =
    if (rt == RT_BRIDGE_PRIM_GET) OUT_ISLAND_TWO
    else if (rt == RT_BRIDGE_PRIM_POST) (if (tenantOk) OUT_ISLAND_TWO else OUT_REJECT_403)
    else if (rt == RT_BRIDGE_FALL_EXACT or rt == RT_BRIDGE_FALL_ITEM)
      (if (hasIdwr) OUT_ISLAND_THREE else OUT_ISLAND_TWO)
    else OUT_REJECT_404

  action init = all {
    pooRev' = REV_UNIFIED_POO,
    yuanxuPooRev' = REV_UNIFIED_POO,
    ascentPooRev' = REV_UNIFIED_POO,
    parserPooRev' = REV_UNIFIED_POO,
    orgizePooRev' = REV_UNIFIED_POO,
    labSynced' = true,

    compiledMods' = TARGET_CLOSED_MODS,
    funcBeforeObjects' = true,
    prototypesBuilt' = true,
    legacyGhostFuns' = 0,
    storeUsesFunc' = true,

    mopImports' = 0,
    nonFiniteAccepted' = 0,
    nonFiniteRejected' = 0,
    dualRecordDecoded' = 0,
    unknownSlotRejected' = 0,

    idwrPresent' = false,
    lastRoute' = RT_BRIDGE_PRIM_GET,
    lastTenantValid' = true,
    lastOutcome' = OUT_ISLAND_TWO,
    bridgeSmuggleAllowed' = 0,
    unsealedPrimPostAllowed' = 0,

    canonicalJsons' = MANIFEST_JSONS + PLATFORM_JSONS + INFERENCE_JSONS,
    orphanJsons' = 0,
    profilesImpRt' = 0,
    rtImpSrv' = 0,
    execDigits' = 0,
    maxServerLoc' = 797,
    cFilesChanged' = 0,
  }

  // Atomic diamond bump to a newer unified POO revision
  action bumpUnifiedCohort(nextRev: int): bool = all {
    nextRev >= pooRev,
    nextRev <= REV_FUTURE_POO,
    pooRev' = nextRev,
    yuanxuPooRev' = nextRev,
    ascentPooRev' = nextRev,
    parserPooRev' = nextRev,
    orgizePooRev' = nextRev,
    labSynced' = true,
    compiledMods' = TARGET_CLOSED_MODS,
    funcBeforeObjects' = true,
    prototypesBuilt' = true,
    legacyGhostFuns' = 0,
    storeUsesFunc' = true,
    mopImports' = mopImports,
    nonFiniteAccepted' = nonFiniteAccepted,
    nonFiniteRejected' = nonFiniteRejected,
    dualRecordDecoded' = dualRecordDecoded,
    unknownSlotRejected' = unknownSlotRejected,
    idwrPresent' = idwrPresent,
    lastRoute' = lastRoute,
    lastTenantValid' = lastTenantValid,
    lastOutcome' = lastOutcome,
    bridgeSmuggleAllowed' = bridgeSmuggleAllowed,
    unsealedPrimPostAllowed' = unsealedPrimPostAllowed,
    canonicalJsons' = canonicalJsons,
    orphanJsons' = orphanJsons,
    profilesImpRt' = profilesImpRt,
    rtImpSrv' = rtImpSrv,
    execDigits' = execDigits,
    maxServerLoc' = maxServerLoc,
    cFilesChanged' = cFilesChanged,
  }

  // Simulate a stale transient un-synced state before rebuild (labSynced = false)
  action stageUpstreamRebuild: bool = all {
    labSynced,
    pooRev' = pooRev,
    yuanxuPooRev' = yuanxuPooRev,
    ascentPooRev' = ascentPooRev,
    parserPooRev' = parserPooRev,
    orgizePooRev' = orgizePooRev,
    labSynced' = false,
    compiledMods' = 0,
    funcBeforeObjects' = false,
    prototypesBuilt' = false,
    legacyGhostFuns' = 0,
    storeUsesFunc' = true,
    mopImports' = mopImports,
    nonFiniteAccepted' = nonFiniteAccepted,
    nonFiniteRejected' = nonFiniteRejected,
    dualRecordDecoded' = dualRecordDecoded,
    unknownSlotRejected' = unknownSlotRejected,
    idwrPresent' = idwrPresent,
    lastRoute' = lastRoute,
    lastTenantValid' = lastTenantValid,
    lastOutcome' = lastOutcome,
    bridgeSmuggleAllowed' = bridgeSmuggleAllowed,
    unsealedPrimPostAllowed' = unsealedPrimPostAllowed,
    canonicalJsons' = canonicalJsons,
    orphanJsons' = orphanJsons,
    profilesImpRt' = profilesImpRt,
    rtImpSrv' = rtImpSrv,
    execDigits' = execDigits,
    maxServerLoc' = maxServerLoc,
    cFilesChanged' = cFilesChanged,
  }

  // Complete RFC 169 rebuild (evicts ghosts, builds func before objects + prototypes)
  action finishRfcRebuild: bool = all {
    not(labSynced),
    pooRev' = pooRev,
    yuanxuPooRev' = pooRev,
    ascentPooRev' = pooRev,
    parserPooRev' = pooRev,
    orgizePooRev' = pooRev,
    labSynced' = true,
    compiledMods' = TARGET_CLOSED_MODS,
    funcBeforeObjects' = true,
    prototypesBuilt' = true,
    legacyGhostFuns' = 0,
    storeUsesFunc' = true,
    mopImports' = mopImports,
    nonFiniteAccepted' = nonFiniteAccepted,
    nonFiniteRejected' = nonFiniteRejected,
    dualRecordDecoded' = dualRecordDecoded,
    unknownSlotRejected' = unknownSlotRejected,
    idwrPresent' = idwrPresent,
    lastRoute' = lastRoute,
    lastTenantValid' = lastTenantValid,
    lastOutcome' = lastOutcome,
    bridgeSmuggleAllowed' = bridgeSmuggleAllowed,
    unsealedPrimPostAllowed' = unsealedPrimPostAllowed,
    canonicalJsons' = canonicalJsons,
    orphanJsons' = orphanJsons,
    profilesImpRt' = profilesImpRt,
    rtImpSrv' = rtImpSrv,
    execDigits' = execDigits,
    maxServerLoc' = maxServerLoc,
    cFilesChanged' = cFilesChanged,
  }

  // Codec probes: finite dual-record decode, non-finite real rejection, unknown slot rejection
  action probeCodec(kind: int): bool = all {
    kind >= 0 and kind <= 2,
    pooRev' = pooRev,
    yuanxuPooRev' = yuanxuPooRev,
    ascentPooRev' = ascentPooRev,
    parserPooRev' = parserPooRev,
    orgizePooRev' = orgizePooRev,
    labSynced' = labSynced,
    compiledMods' = compiledMods,
    funcBeforeObjects' = funcBeforeObjects,
    prototypesBuilt' = prototypesBuilt,
    legacyGhostFuns' = legacyGhostFuns,
    storeUsesFunc' = storeUsesFunc,
    mopImports' = mopImports,
    nonFiniteAccepted' = nonFiniteAccepted,
    nonFiniteRejected' = if (kind == 1 and nonFiniteRejected < 1000) nonFiniteRejected + 1 else nonFiniteRejected,
    dualRecordDecoded' = if (kind == 0 and dualRecordDecoded < 1000) dualRecordDecoded + 1 else dualRecordDecoded,
    unknownSlotRejected' = if (kind == 2 and unknownSlotRejected < 1000) unknownSlotRejected + 1 else unknownSlotRejected,
    idwrPresent' = idwrPresent,
    lastRoute' = lastRoute,
    lastTenantValid' = lastTenantValid,
    lastOutcome' = lastOutcome,
    bridgeSmuggleAllowed' = bridgeSmuggleAllowed,
    unsealedPrimPostAllowed' = unsealedPrimPostAllowed,
    canonicalJsons' = canonicalJsons,
    orphanJsons' = orphanJsons,
    profilesImpRt' = profilesImpRt,
    rtImpSrv' = rtImpSrv,
    execDigits' = execDigits,
    maxServerLoc' = maxServerLoc,
    cFilesChanged' = cFilesChanged,
  }

  action toggleIdwrDispatcher: bool = all {
    pooRev' = pooRev,
    yuanxuPooRev' = yuanxuPooRev,
    ascentPooRev' = ascentPooRev,
    parserPooRev' = parserPooRev,
    orgizePooRev' = orgizePooRev,
    labSynced' = labSynced,
    compiledMods' = compiledMods,
    funcBeforeObjects' = funcBeforeObjects,
    prototypesBuilt' = prototypesBuilt,
    legacyGhostFuns' = legacyGhostFuns,
    storeUsesFunc' = storeUsesFunc,
    mopImports' = mopImports,
    nonFiniteAccepted' = nonFiniteAccepted,
    nonFiniteRejected' = nonFiniteRejected,
    dualRecordDecoded' = dualRecordDecoded,
    unknownSlotRejected' = unknownSlotRejected,
    idwrPresent' = not(idwrPresent),
    lastRoute' = lastRoute,
    lastTenantValid' = lastTenantValid,
    lastOutcome' = evalBridgeDispatch(lastRoute, not(idwrPresent), lastTenantValid),
    bridgeSmuggleAllowed' = bridgeSmuggleAllowed,
    unsealedPrimPostAllowed' = unsealedPrimPostAllowed,
    canonicalJsons' = canonicalJsons,
    orphanJsons' = orphanJsons,
    profilesImpRt' = profilesImpRt,
    rtImpSrv' = rtImpSrv,
    execDigits' = execDigits,
    maxServerLoc' = maxServerLoc,
    cFilesChanged' = cFilesChanged,
  }

  action dispatchBridge(rt: int, tenantOk: bool): bool = {
    val out = evalBridgeDispatch(rt, idwrPresent, tenantOk)
    all {
      rt >= RT_BRIDGE_PRIM_GET and rt <= RT_BRIDGE_SMUGGLE,
      pooRev' = pooRev,
      yuanxuPooRev' = yuanxuPooRev,
      ascentPooRev' = ascentPooRev,
      parserPooRev' = parserPooRev,
      orgizePooRev' = orgizePooRev,
      labSynced' = labSynced,
      compiledMods' = compiledMods,
      funcBeforeObjects' = funcBeforeObjects,
      prototypesBuilt' = prototypesBuilt,
      legacyGhostFuns' = legacyGhostFuns,
      storeUsesFunc' = storeUsesFunc,
      mopImports' = mopImports,
      nonFiniteAccepted' = nonFiniteAccepted,
      nonFiniteRejected' = nonFiniteRejected,
      dualRecordDecoded' = dualRecordDecoded,
      unknownSlotRejected' = unknownSlotRejected,
      idwrPresent' = idwrPresent,
      lastRoute' = rt,
      lastTenantValid' = tenantOk,
      lastOutcome' = out,
      bridgeSmuggleAllowed' =
        if (rt == RT_BRIDGE_SMUGGLE and out != OUT_REJECT_404) bridgeSmuggleAllowed + 1
        else bridgeSmuggleAllowed,
      unsealedPrimPostAllowed' =
        if (rt == RT_BRIDGE_PRIM_POST and not(tenantOk) and out != OUT_REJECT_403)
          unsealedPrimPostAllowed + 1
        else unsealedPrimPostAllowed,
      canonicalJsons' = canonicalJsons,
      orphanJsons' = orphanJsons,
      profilesImpRt' = profilesImpRt,
      rtImpSrv' = rtImpSrv,
      execDigits' = execDigits,
      maxServerLoc' = maxServerLoc,
      cFilesChanged' = cFilesChanged,
    }
  }

  action step = any {
    nondet r = Set(REV_UNIFIED_POO, REV_FUTURE_POO).oneOf()
    bumpUnifiedCohort(r),
    stageUpstreamRebuild,
    finishRfcRebuild,
    nondet k = Set(0, 1, 2).oneOf()
    probeCodec(k),
    toggleIdwrDispatcher,
    nondet rt = Set(RT_BRIDGE_PRIM_GET, RT_BRIDGE_PRIM_POST, RT_BRIDGE_FALL_EXACT, RT_BRIDGE_FALL_ITEM, RT_BRIDGE_SMUGGLE).oneOf()
    nondet tok = Set(true, false).oneOf()
    dispatchBridge(rt, tok),
  }

  // 10 Safety Invariants
  val invDiamondUnified: bool =
    pooRev >= REV_UNIFIED_POO and
    yuanxuPooRev == pooRev and
    ascentPooRev == pooRev and
    parserPooRev == pooRev and
    orgizePooRev == pooRev

  val invRfcDagClosed: bool =
    (not(labSynced)) or
    (compiledMods == TARGET_CLOSED_MODS and funcBeforeObjects and prototypesBuilt and storeUsesFunc)

  val invNoLegacyGhostFuns: bool =
    legacyGhostFuns == 0

  val invZeroMopOverhead: bool =
    mopImports == 0

  val invFiniteRealFailClosed: bool =
    nonFiniteAccepted == 0 and nonFiniteRejected >= 0 and dualRecordDecoded >= 0 and unknownSlotRejected >= 0

  val invBridgePrimaryPrecedence: bool =
    (lastRoute != RT_BRIDGE_PRIM_GET or lastOutcome == OUT_ISLAND_TWO) and
    (lastRoute != RT_BRIDGE_PRIM_POST or
      (if (lastTenantValid) lastOutcome == OUT_ISLAND_TWO else lastOutcome == OUT_REJECT_403))

  val invBridgeFallbackExclusive: bool =
    (lastRoute != RT_BRIDGE_FALL_EXACT and lastRoute != RT_BRIDGE_FALL_ITEM) or
    (if (idwrPresent) lastOutcome == OUT_ISLAND_THREE else lastOutcome == OUT_ISLAND_TWO)

  val invBridgeNoSmuggling: bool =
    bridgeSmuggleAllowed == 0 and unsealedPrimPostAllowed == 0 and
    (lastRoute != RT_BRIDGE_SMUGGLE or lastOutcome == OUT_REJECT_404)

  val invCanonicalPrototypesAndRoutes: bool =
    canonicalJsons == 42 and orphanJsons == 0 and
    CORE_ISLAND_TOTAL == 64 and
    CR_ENTRIES == 16 and (CR_POST + CR_GET + CR_DEL == 17) and
    (BRIDGE_PRIMARY + BRIDGE_FALLBACK == 6) and
    HANDOFF_ENTRIES == 5

  val invStandingModularityGates: bool =
    profilesImpRt == 0 and rtImpSrv == 0 and execDigits == 0 and
    maxServerLoc < MAX_SERVER_LOC_BOUND and cFilesChanged == 0

  val invAll: bool =
    invDiamondUnified and
    invRfcDagClosed and
    invNoLegacyGhostFuns and
    invZeroMopOverhead and
    invFiniteRealFailClosed and
    invBridgePrimaryPrecedence and
    invBridgeFallbackExclusive and
    invBridgeNoSmuggling and
    invCanonicalPrototypesAndRoutes and
    invStandingModularityGates
}
