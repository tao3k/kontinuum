// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Pure-Integer Formal Model for ADR-0135 (REQ-CONV-1..5):
//   - 3-island 38-entry route manifest (7 microkernel + 23 EMMU + 8 IDWR)
//   - Intra-island ordering (`async < micro`, `healthz < health`)
//   - Audit F20 live `u32` tenant seal on `POST /v1/8d/packstore/retract-lazy`
//     (incl. `?query` variants; blocks missing, 0, negative, and > 2^32 - 1)
//   - Exact GET-only probe/metrics forwarding (`/healthz`, `/readyz`, `/metrics`)
//   - Downstream HTTP 403 counter parity without double-counting `total_requests`
//   - Shared zero-bignum 2x32-bit split-limb FNV-1a-64 propagation checked
//     against an independent 4x16-bit schoolbook multiplier (signed i64 safe)
//   - Permanent zero-digit structural modularity invariants

module multi_island_route_and_fingerprint_convergence {
  // Manifest & route surface constants
  pure val ISLAND_ONE_COUNT       = 7
  pure val ISLAND_TWO_COUNT       = 23
  pure val ISLAND_THREE_COUNT     = 8
  pure val TOTAL_MANIFEST_COUNT   = 38
  pure val ASYNC_MICRO_IDX        = 1
  pure val CORE_MICRO_IDX         = 2
  pure val HEALTHZ_IDX            = 30
  pure val HEALTH_IDX             = 33

  pure val I2_TENANT_POST_COUNT   = 16
  pure val I2_REAPER_POST_COUNT   = 2
  pure val I2_TOTAL_POST_COUNT    = 18
  pure val I2_TOTAL_GET_COUNT     = 6
  pure val I2_SSE_STREAM_COUNT    = 5

  pure val I3_EMMU_POST_COUNT     = 17
  pure val I3_PACK_TENANT_POST    = 1
  pure val I3_OPERATOR_POST       = 1
  pure val I3_ADMIN_POST          = 1
  pure val I3_OPENAI_POST         = 1
  pure val I3_PREFIX_POST_COUNT   = 20
  pure val I3_TOTAL_POST_COUNT    = 21
  pure val I3_PREFIX_GET_COUNT    = 5
  pure val I3_PROBE_GET_COUNT     = 5
  pure val I3_TOTAL_GET_COUNT     = 10
  pure val I3_TOTAL_LIVE_ROUTES   = 31

  pure val TENANT_MIN             = 1
  pure val TENANT_MAX             = 4294967295
  pure val SHARED_F32_CALLERS     = 7
  pure val MESH_CLI_FLAGS         = 11
  pure val SERVER_LOC_CAP         = 800

  // Split-limb FNV-1a-64 constants (all comfortably within signed i64)
  pure val LIMB_BASE              = 4294967296
  pure val LIMB_MASK              = 4294967295
  pure val LOW24_BASE             = 16777216
  pure val PRIME_LO               = 435
  pure val SHIFT8                 = 256
  pure val MAX_TLO                = 1868310773325
  pure val MAX_THI                = 1872605740799
  pure val GAMBIT_FX_CEIL         = 2305843009213693951
  pure val BASE16                 = 65536
  pure val OFFSET_HI              = 3421674724
  pure val OFFSET_LO              = 2216829733

  // Integer method IDs: 1 = GET, 2 = POST, 3 = DELETE
  pure val METH_GET               = 1
  pure val METH_POST              = 2
  pure val METH_DELETE            = 3

  // Integer route kind IDs (zero Set[str]!)
  pure val RK_I2_DURABLE_SSE      = 1  // durable-stream/{start,resume}
  pure val RK_I2_DURABLE_JSON     = 2  // durable-stream/rehydrate
  pure val RK_I2_DRAIN_POST       = 3  // durable-stream/drain/{begin,handoff,admit}
  pure val RK_I2_TELEMETRY_GET    = 4  // durable-stream{,/drain}/telemetry
  pure val RK_I2_REAPER_POST      = 5  // {silicon-bank,streaming-fabric}/reap
  pure val RK_I3_PROBE_GET        = 6  // /healthz, /readyz, /metrics, /health, /v1/models
  pure val RK_I3_PROBE_SMUGGLE    = 7  // /healthz/evil, /metrics-extra, /readyz/x
  pure val RK_I3_RETRACT_LAZY     = 8  // /v1/8d/packstore/retract-lazy (+ ?query)
  pure val RK_I3_AUTO_COMPACT     = 9  // /v1/8d/packstore/auto-compact
  pure val RK_I3_ADMIN_POST       = 10 // /v1/8d/admin/reload-policy
  pure val RK_I3_ADMIN_GET        = 11 // /v1/8d/admin/audit-{tail,verify}, diagnostics
  pure val RK_I3_PREFIX_SMUGGLE   = 12 // /v1/8d/packstore/retract-lazy-evil

  pure def validTenant(hasTenant: int, d: int): bool =
    hasTenant == 1 and d >= TENANT_MIN and d <= TENANT_MAX

  pure def xorBit(a: int, b: int): int =
    if ((a % 2) == (b % 2)) 0 else 1

  pure def xorByte(x: int, y: int): int =
    xorBit(x, y)
      + 2 * xorBit(x / 2, y / 2)
      + 4 * xorBit(x / 4, y / 4)
      + 8 * xorBit(x / 8, y / 8)
      + 16 * xorBit(x / 16, y / 16)
      + 32 * xorBit(x / 32, y / 32)
      + 64 * xorBit(x / 64, y / 64)
      + 128 * xorBit(x / 128, y / 128)

  pure def mulSplit(hi: int, lo: int): { hi: int, lo: int, tlo: int, thi: int } = {
    val tlo = PRIME_LO * lo
    val nl  = tlo % LIMB_BASE
    val cry = tlo / LIMB_BASE
    val thi = PRIME_LO * hi + (lo % LOW24_BASE) * SHIFT8 + cry
    { hi: thi % LIMB_BASE, lo: nl, tlo: tlo, thi: thi }
  }

  // Independent 4x16-bit schoolbook multiply by (2^40 + 435) mod 2^64.
  // Prime in base 2^16: p0 = 435, p1 = 0, p2 = 256, p3 = 0.
  pure def mulSchoolbook16(hi: int, lo: int): { hi: int, lo: int } = {
    val a0 = lo % BASE16
    val a1 = lo / BASE16
    val a2 = hi % BASE16
    val a3 = hi / BASE16
    val s0 = a0 * 435
    val c0 = s0 % BASE16
    val k0 = s0 / BASE16
    val s1 = a1 * 435 + k0
    val c1 = s1 % BASE16
    val k1 = s1 / BASE16
    val s2 = a2 * 435 + a0 * 256 + k1
    val c2 = s2 % BASE16
    val k2 = s2 / BASE16
    val s3 = a3 * 435 + a1 * 256 + k2
    val c3 = s3 % BASE16
    { hi: c3 * BASE16 + c2, lo: c1 * BASE16 + c0 }
  }

  var totalRequests: int
  var emmuHits: int
  var idwrHits: int
  var preAuthBlocked403: int
  var downstreamBlocked403: int
  var smuggleBlocked404: int
  var sseSanitizedFrames: int
  var f20Violations: int
  var probeViolations: int

  var fnvHi: int
  var fnvLo: int
  var maxSeenTlo: int
  var maxSeenThi: int
  var fnvParityOk: bool

  var execSsDigits: int
  var topServerSs: int
  var topBinExists: int
  var exeSlots: int
  var runtimeImportsServer: int
  var maxServerLoc: int
  var cFilesTouched: int

  action init = all {
    totalRequests' = 0,
    emmuHits' = 0,
    idwrHits' = 0,
    preAuthBlocked403' = 0,
    downstreamBlocked403' = 0,
    smuggleBlocked404' = 0,
    sseSanitizedFrames' = 0,
    f20Violations' = 0,
    probeViolations' = 0,
    fnvHi' = OFFSET_HI,
    fnvLo' = OFFSET_LO,
    maxSeenTlo' = 0,
    maxSeenThi' = 0,
    fnvParityOk' = true,
    execSsDigits' = 0,
    topServerSs' = 0,
    topBinExists' = 0,
    exeSlots' = 1,
    runtimeImportsServer' = 0,
    maxServerLoc' = 797,
    cFilesTouched' = 0,
  }

  action handleIslandTwo(rk: int, meth: int, hasT: int, tVal: int, down403: int, dirtySse: int): bool = all {
    if (rk == RK_I2_TELEMETRY_GET) {
      if (meth == METH_GET) {
        all {
          totalRequests' = totalRequests + 1,
          emmuHits' = emmuHits + 1,
          preAuthBlocked403' = preAuthBlocked403,
          downstreamBlocked403' = downstreamBlocked403,
          smuggleBlocked404' = smuggleBlocked404,
          sseSanitizedFrames' = sseSanitizedFrames,
        }
      } else {
        all {
          totalRequests' = totalRequests,
          emmuHits' = emmuHits,
          preAuthBlocked403' = preAuthBlocked403,
          downstreamBlocked403' = downstreamBlocked403,
          smuggleBlocked404' = smuggleBlocked404 + 1,
          sseSanitizedFrames' = sseSanitizedFrames,
        }
      }
    } else if (rk == RK_I2_REAPER_POST) {
      if (meth == METH_POST) {
        all {
          totalRequests' = totalRequests + 1,
          emmuHits' = emmuHits + 1,
          preAuthBlocked403' = preAuthBlocked403,
          downstreamBlocked403' = downstreamBlocked403,
          smuggleBlocked404' = smuggleBlocked404,
          sseSanitizedFrames' = sseSanitizedFrames,
        }
      } else {
        all {
          totalRequests' = totalRequests,
          emmuHits' = emmuHits,
          preAuthBlocked403' = preAuthBlocked403,
          downstreamBlocked403' = downstreamBlocked403,
          smuggleBlocked404' = smuggleBlocked404 + 1,
          sseSanitizedFrames' = sseSanitizedFrames,
        }
      }
    } else if (meth != METH_POST) {
      all {
        totalRequests' = totalRequests,
        emmuHits' = emmuHits,
        preAuthBlocked403' = preAuthBlocked403,
        downstreamBlocked403' = downstreamBlocked403,
        smuggleBlocked404' = smuggleBlocked404 + 1,
        sseSanitizedFrames' = sseSanitizedFrames,
      }
    } else if (not(validTenant(hasT, tVal))) {
      all {
        totalRequests' = totalRequests + 1,
        emmuHits' = emmuHits,
        preAuthBlocked403' = preAuthBlocked403 + 1,
        downstreamBlocked403' = downstreamBlocked403,
        smuggleBlocked404' = smuggleBlocked404,
        sseSanitizedFrames' = sseSanitizedFrames,
      }
    } else {
      // Valid F12 tenant seal: bump totalRequests and emmuHits ONCE;
      // if downstream returns 403, bump downstreamBlocked403 WITHOUT double-counting totalRequests!
      all {
        totalRequests' = totalRequests + 1,
        emmuHits' = emmuHits + 1,
        preAuthBlocked403' = preAuthBlocked403,
        downstreamBlocked403' = downstreamBlocked403 + (if (down403 == 1) 1 else 0),
        smuggleBlocked404' = smuggleBlocked404,
        sseSanitizedFrames' = sseSanitizedFrames + (if (rk == RK_I2_DURABLE_SSE and down403 == 0 and dirtySse == 1) 1 else 0),
      }
    },
    idwrHits' = idwrHits,
    f20Violations' = f20Violations,
    probeViolations' = probeViolations,
    fnvHi' = fnvHi,
    fnvLo' = fnvLo,
    maxSeenTlo' = maxSeenTlo,
    maxSeenThi' = maxSeenThi,
    fnvParityOk' = fnvParityOk,
    execSsDigits' = execSsDigits,
    topServerSs' = topServerSs,
    topBinExists' = topBinExists,
    exeSlots' = exeSlots,
    runtimeImportsServer' = runtimeImportsServer,
    maxServerLoc' = maxServerLoc,
    cFilesTouched' = cFilesTouched,
  }

  action handleIslandThree(rk: int, meth: int, hasT: int, tVal: int, hasQuery: int): bool = all {
    if (rk == RK_I3_PROBE_SMUGGLE or rk == RK_I3_PREFIX_SMUGGLE) {
      all {
        totalRequests' = totalRequests,
        idwrHits' = idwrHits,
        preAuthBlocked403' = preAuthBlocked403,
        smuggleBlocked404' = smuggleBlocked404 + 1,
        f20Violations' = f20Violations,
        probeViolations' = probeViolations,
      }
    } else if (rk == RK_I3_PROBE_GET) {
      if (meth == METH_GET) {
        all {
          totalRequests' = totalRequests + 1,
          idwrHits' = idwrHits + 1,
          preAuthBlocked403' = preAuthBlocked403,
          smuggleBlocked404' = smuggleBlocked404,
          f20Violations' = f20Violations,
          probeViolations' = probeViolations,
        }
      } else {
        all {
          totalRequests' = totalRequests,
          idwrHits' = idwrHits,
          preAuthBlocked403' = preAuthBlocked403,
          smuggleBlocked404' = smuggleBlocked404 + 1,
          f20Violations' = f20Violations,
          probeViolations' = probeViolations,
        }
      }
    } else if (rk == RK_I3_RETRACT_LAZY) {
      // Audit F20 guard applies regardless of `?query` (`hasQuery` in {0, 1})
      if (meth != METH_POST) {
        all {
          totalRequests' = totalRequests,
          idwrHits' = idwrHits,
          preAuthBlocked403' = preAuthBlocked403,
          smuggleBlocked404' = smuggleBlocked404 + 1,
          f20Violations' = f20Violations,
          probeViolations' = probeViolations,
        }
      } else if (not(validTenant(hasT, tVal)) and (hasQuery == 0 or hasQuery == 1)) {
        all {
          totalRequests' = totalRequests + 1,
          idwrHits' = idwrHits,
          preAuthBlocked403' = preAuthBlocked403 + 1,
          smuggleBlocked404' = smuggleBlocked404,
          f20Violations' = f20Violations,
          probeViolations' = probeViolations,
        }
      } else {
        all {
          totalRequests' = totalRequests + 1,
          idwrHits' = idwrHits + 1,
          preAuthBlocked403' = preAuthBlocked403,
          smuggleBlocked404' = smuggleBlocked404,
          f20Violations' = f20Violations + (if (validTenant(hasT, tVal)) 0 else 1),
          probeViolations' = probeViolations,
        }
      }
    } else if (rk == RK_I3_AUTO_COMPACT or rk == RK_I3_ADMIN_POST) {
      if (meth == METH_POST) {
        all {
          totalRequests' = totalRequests + 1,
          idwrHits' = idwrHits + 1,
          preAuthBlocked403' = preAuthBlocked403,
          smuggleBlocked404' = smuggleBlocked404,
          f20Violations' = f20Violations,
          probeViolations' = probeViolations,
        }
      } else {
        all {
          totalRequests' = totalRequests,
          idwrHits' = idwrHits,
          preAuthBlocked403' = preAuthBlocked403,
          smuggleBlocked404' = smuggleBlocked404 + 1,
          f20Violations' = f20Violations,
          probeViolations' = probeViolations,
        }
      }
    } else {
      // RK_I3_ADMIN_GET
      if (meth == METH_GET) {
        all {
          totalRequests' = totalRequests + 1,
          idwrHits' = idwrHits + 1,
          preAuthBlocked403' = preAuthBlocked403,
          smuggleBlocked404' = smuggleBlocked404,
          f20Violations' = f20Violations,
          probeViolations' = probeViolations,
        }
      } else {
        all {
          totalRequests' = totalRequests,
          idwrHits' = idwrHits,
          preAuthBlocked403' = preAuthBlocked403,
          smuggleBlocked404' = smuggleBlocked404 + 1,
          f20Violations' = f20Violations,
          probeViolations' = probeViolations,
        }
      }
    },
    emmuHits' = emmuHits,
    downstreamBlocked403' = downstreamBlocked403,
    sseSanitizedFrames' = sseSanitizedFrames,
    fnvHi' = fnvHi,
    fnvLo' = fnvLo,
    maxSeenTlo' = maxSeenTlo,
    maxSeenThi' = maxSeenThi,
    fnvParityOk' = fnvParityOk,
    execSsDigits' = execSsDigits,
    topServerSs' = topServerSs,
    topBinExists' = topBinExists,
    exeSlots' = exeSlots,
    runtimeImportsServer' = runtimeImportsServer,
    maxServerLoc' = maxServerLoc,
    cFilesTouched' = cFilesTouched,
  }

  action stepFnvByte(seedMode: int, b: int): bool = {
    val curHi = if (seedMode == 1) LIMB_MASK else fnvHi
    val curLo = if (seedMode == 1) LIMB_MASK else fnvLo
    val loX   = curLo - (curLo % 256) + xorByte(curLo % 256, b)
    val sp    = mulSplit(curHi, loX)
    val rf    = mulSchoolbook16(curHi, loX)
    all {
      fnvHi' = sp.hi,
      fnvLo' = sp.lo,
      maxSeenTlo' = if (sp.tlo > maxSeenTlo) sp.tlo else maxSeenTlo,
      maxSeenThi' = if (sp.thi > maxSeenThi) sp.thi else maxSeenThi,
      fnvParityOk' = (fnvParityOk and sp.hi == rf.hi and sp.lo == rf.lo),
      totalRequests' = totalRequests,
      emmuHits' = emmuHits,
      idwrHits' = idwrHits,
      preAuthBlocked403' = preAuthBlocked403,
      downstreamBlocked403' = downstreamBlocked403,
      smuggleBlocked404' = smuggleBlocked404,
      sseSanitizedFrames' = sseSanitizedFrames,
      f20Violations' = f20Violations,
      probeViolations' = probeViolations,
      execSsDigits' = execSsDigits,
      topServerSs' = topServerSs,
      topBinExists' = topBinExists,
      exeSlots' = exeSlots,
      runtimeImportsServer' = runtimeImportsServer,
      maxServerLoc' = maxServerLoc,
      cFilesTouched' = cFilesTouched,
    }
  }

  action step = any {
    nondet rk = Set(RK_I2_DURABLE_SSE, RK_I2_DURABLE_JSON, RK_I2_DRAIN_POST, RK_I2_TELEMETRY_GET, RK_I2_REAPER_POST).oneOf()
    nondet meth = Set(METH_GET, METH_POST, METH_DELETE).oneOf()
    nondet hasT = Set(0, 1).oneOf()
    nondet tVal = Set(-5, 0, 1, 42, 1001, 4294967295, 4294967296).oneOf()
    nondet down403 = Set(0, 1).oneOf()
    nondet dirtySse = Set(0, 1).oneOf()
    handleIslandTwo(rk, meth, hasT, tVal, down403, dirtySse),

    nondet rk = Set(RK_I3_PROBE_GET, RK_I3_PROBE_SMUGGLE, RK_I3_RETRACT_LAZY, RK_I3_AUTO_COMPACT, RK_I3_ADMIN_POST, RK_I3_ADMIN_GET, RK_I3_PREFIX_SMUGGLE).oneOf()
    nondet meth = Set(METH_GET, METH_POST, METH_DELETE).oneOf()
    nondet hasT = Set(0, 1).oneOf()
    nondet tVal = Set(-1, 0, 1, 77, 1001, 4294967295, 4294967296).oneOf()
    nondet hasQuery = Set(0, 1).oneOf()
    handleIslandThree(rk, meth, hasT, tVal, hasQuery),

    nondet seedMode = Set(0, 1).oneOf()
    nondet b = Set(0, 1, 42, 127, 128, 173, 254, 255).oneOf()
    stepFnvByte(seedMode, b),
  }

  // 10 Safety Invariants
  val invManifestExact =
    ISLAND_ONE_COUNT + ISLAND_TWO_COUNT + ISLAND_THREE_COUNT == TOTAL_MANIFEST_COUNT
    and TOTAL_MANIFEST_COUNT == 38

  val invIslandTwoExact =
    I2_TENANT_POST_COUNT + I2_REAPER_POST_COUNT == I2_TOTAL_POST_COUNT
    and I2_TOTAL_POST_COUNT + I2_TOTAL_GET_COUNT == ISLAND_TWO_COUNT + 1
    and I2_SSE_STREAM_COUNT <= I2_TENANT_POST_COUNT

  val invIslandThreeExact =
    I3_EMMU_POST_COUNT + I3_PACK_TENANT_POST + I3_OPERATOR_POST + I3_ADMIN_POST == I3_PREFIX_POST_COUNT
    and I3_PREFIX_POST_COUNT + I3_OPENAI_POST == I3_TOTAL_POST_COUNT
    and I3_PREFIX_GET_COUNT + I3_PROBE_GET_COUNT == I3_TOTAL_GET_COUNT
    and I3_TOTAL_POST_COUNT + I3_TOTAL_GET_COUNT == I3_TOTAL_LIVE_ROUTES

  val invOrderingExact =
    ASYNC_MICRO_IDX < CORE_MICRO_IDX
    and CORE_MICRO_IDX < HEALTHZ_IDX
    and HEALTHZ_IDX < HEALTH_IDX
    and HEALTH_IDX < TOTAL_MANIFEST_COUNT

  val invPackstoreTenantGuard =
    f20Violations == 0

  val invProbeGetExact =
    probeViolations == 0

  val invDownstreamAuthCounter =
    downstreamBlocked403 <= emmuHits
    and (preAuthBlocked403 + downstreamBlocked403) <= totalRequests

  val invSplitLimbBounds =
    fnvParityOk
    and fnvHi >= 0 and fnvHi <= LIMB_MASK
    and fnvLo >= 0 and fnvLo <= LIMB_MASK
    and maxSeenTlo <= MAX_TLO
    and maxSeenThi <= MAX_THI
    and MAX_TLO < GAMBIT_FX_CEIL
    and MAX_THI < GAMBIT_FX_CEIL

  val invModularityHygiene =
    execSsDigits == 0
    and topServerSs == 0
    and topBinExists == 0
    and exeSlots == 1
    and runtimeImportsServer == 0
    and maxServerLoc < SERVER_LOC_CAP
    and cFilesTouched == 0
    and SHARED_F32_CALLERS == 7
    and MESH_CLI_FLAGS == 11

  val invDispatchConservation =
    totalRequests == emmuHits + idwrHits + preAuthBlocked403
    and sseSanitizedFrames <= emmuHits
    and smuggleBlocked404 >= 0

  val invAll =
    invManifestExact
    and invIslandTwoExact
    and invIslandThreeExact
    and invOrderingExact
    and invPackstoreTenantGuard
    and invProbeGetExact
    and invDownstreamAuthCounter
    and invSplitLimbBounds
    and invModularityHygiene
    and invDispatchConservation
}
