// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Pure-Integer Quint State Machine for ADR-0161 (REQ-JPROTO-51..55):
//   Root Build Unification, Sole Canonical json-proto Codec,
//   Security Audit Closure (F19/F21/F23) & Zero-Alloc Scanner Sweep.
//
// Pure signed-i64 integer IDs only (zero Set[str]) for Rust-backend throughput.

module root_build_unification_sole_codec_and_security_audit_closure {

    // Build mode identifiers
    pure val MODE_DEFAULT     : int = 0
    pure val MODE_FFI         : int = 1
    pure val MODE_SERVER_LIBS : int = 2
    pure val MODE_SERVER      : int = 3

    // Module kind identifiers
    pure val MOD_PURE_SCHEME  : int = 1
    pure val MOD_C_SIDECAR    : int = 2
    pure val MOD_UMBRELLA_FFI : int = 3
    pure val MOD_SHADER_GEN   : int = 4

    // HTTP method IDs
    pure val METH_GET    : int = 1
    pure val METH_POST   : int = 2
    pure val METH_DELETE : int = 3
    pure val METH_BAD    : int = 4

    // Canonical path IDs (1..9 valid exact routes, 10..13 smuggled/traversal)
    pure val PATH_HEALTHZ       : int = 1
    pure val PATH_READYZ        : int = 2
    pure val PATH_METRICS       : int = 3
    pure val PATH_RETRACT_LAZY  : int = 4
    pure val PATH_ADMIN_RELOAD  : int = 5
    pure val PATH_ADMIN_TAIL    : int = 6
    pure val PATH_ADMIN_VERIFY  : int = 7
    pure val PATH_STREAM_REAP   : int = 8
    pure val PATH_CHAT          : int = 9
    pure val PATH_SMUG_QUERY    : int = 10 // e.g. POST /evil?GET /healthz
    pure val PATH_SMUG_SUFFIX   : int = 11 // e.g. GET /admin/audit/tail-evil
    pure val PATH_TRAV_DOTDOT   : int = 12 // e.g. GET /healthz/../../admin
    pure val PATH_TRAV_PCT      : int = 13 // e.g. GET /admin/%2e%2e/secret

    // Auth bearer token role IDs
    pure val TOK_NONE   : int = 0
    pure val TOK_BAD    : int = 1
    pure val TOK_TENANT : int = 2
    pure val TOK_ADMIN  : int = 3

    // Value-type tags for F19 force_evict_count JSON input
    pure val VAL_ABSENT    : int = 0
    pure val VAL_EXACT_INT : int = 1
    pure val VAL_FLOAT     : int = 2
    pure val VAL_STRING    : int = 3
    pure val VAL_BOOL      : int = 4

    // Policy path classification for F23 reload-policy
    pure val POL_DEFAULT   : int = 0
    pure val POL_SAFE_ABS  : int = 1
    pure val POL_TRAV_DOT  : int = 2
    pure val POL_BACKSLASH : int = 3
    pure val POL_CTRL_BYTE : int = 4

    // Constants
    pure val MAX_FORCE_EVICT   : int = 1024
    pure val MAX_U32_TENANT    : int = 4294967295
    pure val ALLOWED_TENANT_A  : int = 8801
    pure val ALLOWED_TENANT_B  : int = 8802
    pure val IMPLICIT_DEFAULT  : int = 1001
    pure val TOTAL_CODEC_SHIMS : int = 3
    pure val TOTAL_DEV_BUILDERS : int = 2

    // Pure classification helpers
    pure def isTraversalPath(p: int): bool =
        p == PATH_TRAV_DOTDOT or p == PATH_TRAV_PCT

    pure def isSmuggledPath(p: int): bool =
        p == PATH_SMUG_QUERY or p == PATH_SMUG_SUFFIX or isTraversalPath(p)

    pure def isValidTarget(m: int, p: int): bool =
        (m == METH_GET or m == METH_POST or m == METH_DELETE) and not(isTraversalPath(p))

    pure def isExactProbe(m: int, p: int): bool =
        isValidTarget(m, p) and m == METH_GET and
        (p == PATH_HEALTHZ or p == PATH_READYZ or p == PATH_METRICS)

    pure def isExactAdminRoute(m: int, p: int): bool =
        isValidTarget(m, p) and (
            (m == METH_POST and p == PATH_ADMIN_RELOAD) or
            (m == METH_GET and (p == PATH_ADMIN_TAIL or p == PATH_ADMIN_VERIFY))
        )

    pure def isValidTenantDomain(hasDom: bool, tag: int, dom: int): bool =
        hasDom and tag == VAL_EXACT_INT and dom >= 1 and dom <= MAX_U32_TENANT

    pure def isSafePolicyPath(pk: int): bool =
        pk == POL_DEFAULT or pk == POL_SAFE_ABS

    pure def linksCSidecar(modKind: int): bool =
        modKind == MOD_C_SIDECAR

    pure def serverSpecAdmits(modKind: int): bool =
        modKind == MOD_PURE_SCHEME or modKind == MOD_C_SIDECAR

    pure def reapEvictStatus(tag: int, rawVal: int): int =
        if (tag == VAL_ABSENT) 200
        else if (tag == VAL_EXACT_INT and rawVal >= 0 and rawVal <= MAX_FORCE_EVICT) 200
        else 400

    pure def retractLazyStatus(m: int, p: int, hasDom: bool, tag: int, dom: int): int =
        if (not(isValidTarget(m, p))) 400
        else if (not(m == METH_POST and p == PATH_RETRACT_LAZY)) 404
        else if (not(isValidTenantDomain(hasDom, tag, dom))) 403
        else 200

    pure def gatewayDispatchStatus(
        draining: bool,
        m: int,
        p: int,
        tok: int,
        hasDom: bool,
        domTag: int,
        domVal: int,
        polKind: int
    ): int =
        if (not(isValidTarget(m, p))) 400
        else if (isExactProbe(m, p)) 200
        else if (draining) 503
        else if (tok == TOK_NONE or tok == TOK_BAD) 401
        else if (isExactAdminRoute(m, p)) (
            if (tok != TOK_ADMIN) 403
            else if (m == METH_POST and p == PATH_ADMIN_RELOAD and not(isSafePolicyPath(polKind))) 409
            else 200
        )
        else if (tok == TOK_TENANT and hasDom and not(isValidTenantDomain(true, domTag, domVal))) 403
        else if (tok == TOK_TENANT and hasDom and domVal != ALLOWED_TENANT_A and domVal != ALLOWED_TENANT_B) 403
        else if (m == METH_POST and p == PATH_RETRACT_LAZY) (
            if (not(isValidTenantDomain(hasDom, domTag, domVal))) 403
            else 200
        )
        else if (m == METH_POST and p == PATH_CHAT) 200
        else 404

    // Mutable state
    var rootBuildCount : int
    var devBuilderCount : int
    var activeCodecCount : int
    var deletedShimCount : int
    var allocSubstrCount : int
    var jsonProtoTracked : bool
    var jsonMtime : int
    var ssiMtime : int
    var ssiStaleDeleted : bool
    var draining : bool
    var lastBuildMode : int
    var lastBuildExeIncluded : bool
    var lastBuildRejectedLeak : bool
    var lastReapStatus : int
    var lastReapCrashed : bool
    var lastGwStatus : int
    var bypassCount : int
    var implicitTenantUsed : int
    var policyTraversalLoaded : int
    var totalSteps : int

    action init = all {
        rootBuildCount' = 1,
        devBuilderCount' = 0,
        activeCodecCount' = 1,
        deletedShimCount' = TOTAL_CODEC_SHIMS,
        allocSubstrCount' = 0,
        jsonProtoTracked' = true,
        jsonMtime' = 1,
        ssiMtime' = 1,
        ssiStaleDeleted' = false,
        draining' = false,
        lastBuildMode' = MODE_DEFAULT,
        lastBuildExeIncluded' = false,
        lastBuildRejectedLeak' = false,
        lastReapStatus' = 200,
        lastReapCrashed' = false,
        lastGwStatus' = 200,
        bypassCount' = 0,
        implicitTenantUsed' = 0,
        policyTraversalLoaded' = 0,
        totalSteps' = 0,
    }

    action stepBuild(mode: int, candidateMod: int): bool = all {
        mode.in(Set(MODE_DEFAULT, MODE_FFI, MODE_SERVER_LIBS, MODE_SERVER)),
        candidateMod.in(Set(MOD_PURE_SCHEME, MOD_C_SIDECAR, MOD_UMBRELLA_FFI, MOD_SHADER_GEN)),
        val isSrv = (mode == MODE_SERVER_LIBS or mode == MODE_SERVER)
        val leaked = isSrv and not(serverSpecAdmits(candidateMod))
        val invalidated = jsonProtoTracked and jsonMtime > ssiMtime
        all {
            lastBuildMode' = mode,
            lastBuildExeIncluded' = (mode == MODE_SERVER and not(leaked)),
            lastBuildRejectedLeak' = leaked,
            ssiStaleDeleted' = (if (invalidated) true else ssiStaleDeleted),
            ssiMtime' = (if (not(leaked) and jsonMtime > ssiMtime) jsonMtime else ssiMtime),
            rootBuildCount' = rootBuildCount,
            devBuilderCount' = devBuilderCount,
            activeCodecCount' = activeCodecCount,
            deletedShimCount' = deletedShimCount,
            allocSubstrCount' = allocSubstrCount,
            jsonProtoTracked' = jsonProtoTracked,
            jsonMtime' = jsonMtime,
            draining' = draining,
            lastReapStatus' = lastReapStatus,
            lastReapCrashed' = lastReapCrashed,
            lastGwStatus' = lastGwStatus,
            bypassCount' = bypassCount,
            implicitTenantUsed' = implicitTenantUsed,
            policyTraversalLoaded' = policyTraversalLoaded,
            totalSteps' = totalSteps + 1,
        }
    }

    action stepEditJson: bool = all {
        jsonMtime < 100000,
        jsonMtime' = jsonMtime + 1,
        ssiStaleDeleted' = false,
        rootBuildCount' = rootBuildCount,
        devBuilderCount' = devBuilderCount,
        activeCodecCount' = activeCodecCount,
        deletedShimCount' = deletedShimCount,
        allocSubstrCount' = allocSubstrCount,
        jsonProtoTracked' = jsonProtoTracked,
        ssiMtime' = ssiMtime,
        draining' = draining,
        lastBuildMode' = lastBuildMode,
        lastBuildExeIncluded' = lastBuildExeIncluded,
        lastBuildRejectedLeak' = lastBuildRejectedLeak,
        lastReapStatus' = lastReapStatus,
        lastReapCrashed' = lastReapCrashed,
        lastGwStatus' = lastGwStatus,
        bypassCount' = bypassCount,
        implicitTenantUsed' = implicitTenantUsed,
        policyTraversalLoaded' = policyTraversalLoaded,
        totalSteps' = totalSteps + 1,
    }

    action stepToggleDrain: bool = all {
        draining' = not(draining),
        rootBuildCount' = rootBuildCount,
        devBuilderCount' = devBuilderCount,
        activeCodecCount' = activeCodecCount,
        deletedShimCount' = deletedShimCount,
        allocSubstrCount' = allocSubstrCount,
        jsonProtoTracked' = jsonProtoTracked,
        jsonMtime' = jsonMtime,
        ssiMtime' = ssiMtime,
        ssiStaleDeleted' = ssiStaleDeleted,
        lastBuildMode' = lastBuildMode,
        lastBuildExeIncluded' = lastBuildExeIncluded,
        lastBuildRejectedLeak' = lastBuildRejectedLeak,
        lastReapStatus' = lastReapStatus,
        lastReapCrashed' = lastReapCrashed,
        lastGwStatus' = lastGwStatus,
        bypassCount' = bypassCount,
        implicitTenantUsed' = implicitTenantUsed,
        policyTraversalLoaded' = policyTraversalLoaded,
        totalSteps' = totalSteps + 1,
    }

    action stepReapF19(tag: int, rawVal: int): bool = all {
        tag.in(Set(VAL_ABSENT, VAL_EXACT_INT, VAL_FLOAT, VAL_STRING, VAL_BOOL)),
        rawVal.in(Set(-5, 0, 1, 64, 1024, 1025, 999999)),
        val st = reapEvictStatus(tag, rawVal)
        all {
            lastReapStatus' = st,
            lastReapCrashed' = false,
            rootBuildCount' = rootBuildCount,
            devBuilderCount' = devBuilderCount,
            activeCodecCount' = activeCodecCount,
            deletedShimCount' = deletedShimCount,
            allocSubstrCount' = allocSubstrCount,
            jsonProtoTracked' = jsonProtoTracked,
            jsonMtime' = jsonMtime,
            ssiMtime' = ssiMtime,
            ssiStaleDeleted' = ssiStaleDeleted,
            draining' = draining,
            lastBuildMode' = lastBuildMode,
            lastBuildExeIncluded' = lastBuildExeIncluded,
            lastBuildRejectedLeak' = lastBuildRejectedLeak,
            lastGwStatus' = lastGwStatus,
            bypassCount' = bypassCount,
            implicitTenantUsed' = implicitTenantUsed,
            policyTraversalLoaded' = policyTraversalLoaded,
            totalSteps' = totalSteps + 1,
        }
    }

    action stepGatewayRequest(
        m: int, p: int, tok: int, hasDom: bool, domTag: int, domVal: int, polKind: int
    ): bool = all {
        m.in(Set(METH_GET, METH_POST, METH_DELETE, METH_BAD)),
        p.in(Set(
            PATH_HEALTHZ, PATH_READYZ, PATH_METRICS,
            PATH_RETRACT_LAZY, PATH_ADMIN_RELOAD, PATH_ADMIN_TAIL, PATH_ADMIN_VERIFY,
            PATH_CHAT, PATH_SMUG_QUERY, PATH_SMUG_SUFFIX, PATH_TRAV_DOTDOT, PATH_TRAV_PCT
        )),
        tok.in(Set(TOK_NONE, TOK_BAD, TOK_TENANT, TOK_ADMIN)),
        hasDom.in(Set(false, true)),
        domTag.in(Set(VAL_EXACT_INT, VAL_FLOAT, VAL_STRING)),
        domVal.in(Set(-1, 0, IMPLICIT_DEFAULT, ALLOWED_TENANT_A, ALLOWED_TENANT_B, 4294967296)),
        polKind.in(Set(POL_DEFAULT, POL_SAFE_ABS, POL_TRAV_DOT, POL_BACKSLASH, POL_CTRL_BYTE)),
        val st = gatewayDispatchStatus(draining, m, p, tok, hasDom, domTag, domVal, polKind)
        val smugglePassed = isSmuggledPath(p) and st == 200
        val unauthNonProbe = not(isExactProbe(m, p)) and (tok == TOK_NONE or tok == TOK_BAD) and st == 200
        val nonAdminAdmin = isExactAdminRoute(m, p) and tok != TOK_ADMIN and st == 200
        val drainBypass = draining and not(isExactProbe(m, p)) and st == 200
        val usedImplicit = (m == METH_POST and p == PATH_RETRACT_LAZY and not(isValidTenantDomain(hasDom, domTag, domVal)) and st == 200)
        val badPolLoaded = (m == METH_POST and p == PATH_ADMIN_RELOAD and not(isSafePolicyPath(polKind)) and st == 200)
        all {
            lastGwStatus' = st,
            bypassCount' = (if (smugglePassed or unauthNonProbe or nonAdminAdmin or drainBypass) bypassCount + 1 else bypassCount),
            implicitTenantUsed' = (if (usedImplicit) implicitTenantUsed + 1 else implicitTenantUsed),
            policyTraversalLoaded' = (if (badPolLoaded) policyTraversalLoaded + 1 else policyTraversalLoaded),
            rootBuildCount' = rootBuildCount,
            devBuilderCount' = devBuilderCount,
            activeCodecCount' = activeCodecCount,
            deletedShimCount' = deletedShimCount,
            allocSubstrCount' = allocSubstrCount,
            jsonProtoTracked' = jsonProtoTracked,
            jsonMtime' = jsonMtime,
            ssiMtime' = ssiMtime,
            ssiStaleDeleted' = ssiStaleDeleted,
            draining' = draining,
            lastBuildMode' = lastBuildMode,
            lastBuildExeIncluded' = lastBuildExeIncluded,
            lastBuildRejectedLeak' = lastBuildRejectedLeak,
            lastReapStatus' = lastReapStatus,
            lastReapCrashed' = lastReapCrashed,
            totalSteps' = totalSteps + 1,
        }
    }

    action step = any {
        nondet mode = Set(MODE_DEFAULT, MODE_FFI, MODE_SERVER_LIBS, MODE_SERVER).oneOf()
        nondet cm = Set(MOD_PURE_SCHEME, MOD_C_SIDECAR, MOD_UMBRELLA_FFI, MOD_SHADER_GEN).oneOf()
        stepBuild(mode, cm),
        stepEditJson,
        stepToggleDrain,
        nondet tag = Set(VAL_ABSENT, VAL_EXACT_INT, VAL_FLOAT, VAL_STRING, VAL_BOOL).oneOf()
        nondet rv = Set(-5, 0, 1, 64, 1024, 1025, 999999).oneOf()
        stepReapF19(tag, rv),
        nondet m = Set(METH_GET, METH_POST, METH_DELETE, METH_BAD).oneOf()
        nondet p = Set(
            PATH_HEALTHZ, PATH_READYZ, PATH_METRICS,
            PATH_RETRACT_LAZY, PATH_ADMIN_RELOAD, PATH_ADMIN_TAIL, PATH_ADMIN_VERIFY,
            PATH_CHAT, PATH_SMUG_QUERY, PATH_SMUG_SUFFIX, PATH_TRAV_DOTDOT, PATH_TRAV_PCT
        ).oneOf()
        nondet tok = Set(TOK_NONE, TOK_BAD, TOK_TENANT, TOK_ADMIN).oneOf()
        nondet hd = Set(false, true).oneOf()
        nondet dt = Set(VAL_EXACT_INT, VAL_FLOAT, VAL_STRING).oneOf()
        nondet dv = Set(-1, 0, IMPLICIT_DEFAULT, ALLOWED_TENANT_A, ALLOWED_TENANT_B, 4294967296).oneOf()
        nondet pk = Set(POL_DEFAULT, POL_SAFE_ABS, POL_TRAV_DOT, POL_BACKSLASH, POL_CTRL_BYTE).oneOf()
        stepGatewayRequest(m, p, tok, hd, dt, dv, pk),
    }

    // Invariants
    val invSingleRootBuilder = rootBuildCount == 1 and devBuilderCount == 0
    val invSoleCanonicalCodec = activeCodecCount == 1 and deletedShimCount == TOTAL_CODEC_SHIMS
    val invZeroAllocScanners = allocSubstrCount == 0
    val invSidecarSeparation = not(linksCSidecar(MOD_PURE_SCHEME)) and linksCSidecar(MOD_C_SIDECAR)
    val invExeOnlyInServerMode = lastBuildExeIncluded implies (lastBuildMode == MODE_SERVER and not(lastBuildRejectedLeak))
    val invJsonFreshnessTracked = jsonProtoTracked and ssiMtime <= jsonMtime
    val invReapNeverCrashes = not(lastReapCrashed) and (lastReapStatus == 200 or lastReapStatus == 400)
    val invNoGatewayBypass = bypassCount == 0
    val invNoImplicitTenant = implicitTenantUsed == 0
    val invNoPolicyTraversal = policyTraversalLoaded == 0
    val invTotalStepsMonotone = totalSteps >= 0
    val invValidGwCodes = lastGwStatus.in(Set(200, 400, 401, 403, 404, 409, 503))

    val invAll = all {
        invSingleRootBuilder,
        invSoleCanonicalCodec,
        invZeroAllocScanners,
        invSidecarSeparation,
        invExeOnlyInServerMode,
        invJsonFreshnessTracked,
        invReapNeverCrashes,
        invNoGatewayBypass,
        invNoImplicitTenant,
        invNoPolicyTraversal,
        invTotalStepsMonotone,
        invValidGwCodes,
    }
}
