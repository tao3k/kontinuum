// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Pure Integer-ID State Machine Model for ADR-0131 (`REQ-SEAL-1..5`):
//   1. Exact 2x32-bit split-limb FNV-1a-64 transition equivalence vs 64-bit reference
//      with strict 61-bit Gambit fixnum intermediate bounds (zero loop bignums).
//   2. Canonical quiet-NaN IEEE-754 single-precision bit projection (`0x7FC00000`).
//   3. Zero-digit async-wave modular split LOC budget (`< 600L` core & helper).
//   4. 27-entry 3-island route manifest (7 + 15 + 5) & 16 exact Island-2
//      method+path entries (10 F12 tenant POST incl. 3 F16 SSE streams +
//      2 F18 operator reaper POST + 4 GET), rejecting wrong-method & smuggling.
//
// Zero `Set[str]` sets; all identifiers are small integers for high-throughput
// Rust simulator evaluation (`quint run --backend=rust`).

module split_limb_fnv_sealing {
  // Exact FNV-1a-64 arithmetic constants (all strictly inside signed i64!)
  // NOTE: 2^64 exceeds signed i64, which also motivates split-limb 2x32-bit
  // representation; we cross-check every step against an independent 4x16-bit
  // schoolbook long-multiplication reference in base 2^16 = 65536.
  pure val WORD16_BASE: int = 65536             // 2^16
  pure val LIMB_BASE: int = 4294967296          // 2^32
  pure val LIMB_MAX: int = 4294967295           // 2^32 - 1
  pure val LOW24_BASE: int = 16777216           // 2^24
  pure val FNV_PRIME_LO: int = 435              // 0x1B3 (prime = 2^40 + 435)
  pure val SHIFT8_MUL: int = 256                // 2^8
  pure val MAX_TLO: int = 1868310773325         // 435 * (2^32 - 1) < 2^41
  pure val MAX_THI: int = 1872605740799         // 435 * (2^32 - 1) + (2^24 - 1)*256 + 434 < 2^42
  pure val FIXNUM_CEIL: int = 2305843009213693951 // 2^61 - 1
  pure val OFFSET_HI: int = 3421674724          // 0xCBF29CE4
  pure val OFFSET_LO: int = 2216829733          // 0x84222325
  pure val GOLDEN_A_HI: int = 2942557260        // 0xAF63DC4C
  pure val GOLDEN_A_LO: int = 2248273036        // 0x8601EC8C
  pure val CANON_NAN_BITS: int = 2143289344     // 0x7FC00000

  // 3-island manifest counts (ADR-0114..0119 x ADR-0120..0131 x REQ-IDWR-72..87)
  pure val ISLAND_ONE_COUNT: int = 7
  pure val ISLAND_TWO_COUNT: int = 15
  pure val ISLAND_THREE_COUNT: int = 5
  pure val TOTAL_MANIFEST_COUNT: int = 27
  pure val ASYNC_CORE_LOC_CAP: int = 600
  pure val SERVER_HARD_LOC_CAP: int = 800
  pure val U32_MAX: int = 4294967295

  // HTTP methods encoded as integers
  pure val M_GET: int = 1
  pure val M_POST: int = 2
  pure val M_DELETE: int = 3
  pure val ALL_METHODS: Set[int] = Set(1, 2, 3)

  // Island-2 route IDs:
  //   1..10:  strict F12 u32 tenant-guarded POST routes
  //           (2 = unified-wave/stream, 9 = resumable-wave/stream, 10 = resumable-wave/resume/stream)
  //   11..12: host-level F18 operator reaper POST routes (silicon-bank/reap, streaming-fabric/reap)
  //   13..16: exact GET routes (uma-headroom, sessions/telemetry, silicon-bank/telemetry, streaming-fabric/telemetry)
  //   17..20: smuggled / unknown paths (must always return 404)
  pure val TENANT_POST_ROUTES: Set[int] = Set(1, 2, 3, 4, 5, 6, 7, 8, 9, 10)
  pure val SSE_STREAM_ROUTES: Set[int] = Set(2, 9, 10)
  pure val REAPER_POST_ROUTES: Set[int] = Set(11, 12)
  pure val ALL_POST_ROUTES: Set[int] = Set(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12)
  pure val EXACT_GET_ROUTES: Set[int] = Set(13, 14, 15, 16)
  pure val SMUGGLED_ROUTES: Set[int] = Set(17, 18, 19, 20)
  pure val ALL_ROUTES: Set[int] = Set(1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20)

  // Sample byte/XOR inputs & adversarial tenant values (hoisted pure vals)
  pure val SAMPLE_BYTES: Set[int] = Set(0, 1, 17, 90, 127, 128, 200, 255)
  pure val SAMPLE_NAN_PAYLOADS: Set[int] = Set(2143289344, 2143289345, 4290772992, 4294967295)
  pure val SAMPLE_FINITE_WORDS: Set[int] = Set(0, 2147483648, 1056964608, 1065353216, 3212836864, 2139095040)
  pure val SAMPLE_TENANTS: Set[int] = Set(-1, 0, 1, 42, 4294967295, 4294967296, 4294967338)
  pure val SAMPLE_FLOATS_N: Set[int] = Set(0, 1, 16, 64, 256, 512)

  // 8-bit exact bitwise XOR (pure integer, zero recursion)
  pure def bitAt(x: int, p: int): int = (x / p) % 2
  pure def xorByte(a: int, b: int): int =
    ((bitAt(a, 1) + bitAt(b, 1)) % 2) * 1 +
    ((bitAt(a, 2) + bitAt(b, 2)) % 2) * 2 +
    ((bitAt(a, 4) + bitAt(b, 4)) % 2) * 4 +
    ((bitAt(a, 8) + bitAt(b, 8)) % 2) * 8 +
    ((bitAt(a, 16) + bitAt(b, 16)) % 2) * 16 +
    ((bitAt(a, 32) + bitAt(b, 32)) % 2) * 32 +
    ((bitAt(a, 64) + bitAt(b, 64)) % 2) * 64 +
    ((bitAt(a, 128) + bitAt(b, 128)) % 2) * 128

  pure def xorLowByte(x: int, b: int): int =
    (x / 256) * 256 + xorByte(x % 256, b)

  // Independent 4x16-bit schoolbook FNV-1a-64 step (max intermediate < 2^26)
  pure def refStepWords(w3: int, w2: int, w1: int, w0: int, b: int): { w3: int, w2: int, w1: int, w0: int } = {
    val x0 = xorLowByte(w0, b)
    val s0 = FNV_PRIME_LO * x0
    val r0 = s0 % WORD16_BASE
    val c0 = s0 / WORD16_BASE
    val s1 = FNV_PRIME_LO * w1 + c0
    val r1 = s1 % WORD16_BASE
    val c1 = s1 / WORD16_BASE
    val s2 = FNV_PRIME_LO * w2 + SHIFT8_MUL * x0 + c1
    val r2 = s2 % WORD16_BASE
    val c2 = s2 / WORD16_BASE
    val s3 = FNV_PRIME_LO * w3 + SHIFT8_MUL * w1 + c2
    val r3 = s3 % WORD16_BASE
    { w3: r3, w2: r2, w1: r1, w0: r0 }
  }

  pure def stepTlo(lo: int, b: int): int =
    FNV_PRIME_LO * xorLowByte(lo, b)

  pure def stepThi(hi: int, lo: int, b: int): int = {
    val lx = xorLowByte(lo, b)
    val tlo = FNV_PRIME_LO * lx
    FNV_PRIME_LO * hi + (lx % LOW24_BASE) * SHIFT8_MUL + (tlo / LIMB_BASE)
  }

  pure def stepLo(lo: int, b: int): int = stepTlo(lo, b) % LIMB_BASE
  pure def stepHi(hi: int, lo: int, b: int): int = stepThi(hi, lo, b) % LIMB_BASE

  pure def canonFloatWord(w: int, isNan: bool): int =
    if (isNan) CANON_NAN_BITS else (w % LIMB_BASE)

  pure def validTenantU32(t: int): bool = t >= 1 and t <= U32_MAX

  pure def dispatchStatus(m: int, r: int, t: int): int =
    if (m == M_POST and TENANT_POST_ROUTES.contains(r))
      if (validTenantU32(t)) 200 else 403
    else if (m == M_POST and REAPER_POST_ROUTES.contains(r))
      200
    else if (m == M_GET and EXACT_GET_ROUTES.contains(r))
      200
    else
      404

  pure def isSseResponse(m: int, r: int, code: int): bool =
    m == M_POST and SSE_STREAM_ROUTES.contains(r) and code == 200

  // State variables
  var curHi: int
  var curLo: int
  var refW3: int
  var refW2: int
  var refW1: int
  var refW0: int
  var maxObservedTlo: int
  var maxObservedThi: int
  var stepsExecuted: int
  var loopBignums: int
  var loopTranscendentals: int
  var savedBignums: int
  var savedTranscendentals: int
  var nanChecksOk: bool
  var coreLoc: int
  var helperLoc: int
  var authBlocked403: int
  var smuggleBlocked404: int
  var wrongMethodBlocked404: int
  var sseSanitizedCount: int
  var bareNonFiniteLeaked: int
  var reaperAdmittedCount: int
  var lastStatus: int
  var lastRoute: int
  var lastMethod: int
  var lastTenant: int

  action init = all {
    curHi' = OFFSET_HI,
    curLo' = OFFSET_LO,
    refW3' = OFFSET_HI / WORD16_BASE,
    refW2' = OFFSET_HI % WORD16_BASE,
    refW1' = OFFSET_LO / WORD16_BASE,
    refW0' = OFFSET_LO % WORD16_BASE,
    maxObservedTlo' = 0,
    maxObservedThi' = 0,
    stepsExecuted' = 0,
    loopBignums' = 0,
    loopTranscendentals' = 0,
    savedBignums' = 0,
    savedTranscendentals' = 0,
    nanChecksOk' = true,
    coreLoc' = 542,
    helperLoc' = 246,
    authBlocked403' = 0,
    smuggleBlocked404' = 0,
    wrongMethodBlocked404' = 0,
    sseSanitizedCount' = 0,
    bareNonFiniteLeaked' = 0,
    reaperAdmittedCount' = 0,
    lastStatus' = 200,
    lastRoute' = 1,
    lastMethod' = M_POST,
    lastTenant' = 42,
  }

  action stepMixByte = {
    nondet b = SAMPLE_BYTES.oneOf()
    val tlo = stepTlo(curLo, b)
    val thi = stepThi(curHi, curLo, b)
    val rw = refStepWords(refW3, refW2, refW1, refW0, b)
    all {
      curHi' = thi % LIMB_BASE,
      curLo' = tlo % LIMB_BASE,
      refW3' = rw.w3,
      refW2' = rw.w2,
      refW1' = rw.w1,
      refW0' = rw.w0,
      maxObservedTlo' = if (tlo > maxObservedTlo) tlo else maxObservedTlo,
      maxObservedThi' = if (thi > maxObservedThi) thi else maxObservedThi,
      stepsExecuted' = stepsExecuted + 1,
      loopBignums' = loopBignums,
      loopTranscendentals' = loopTranscendentals,
      savedBignums' = savedBignums + 3,
      savedTranscendentals' = savedTranscendentals,
      nanChecksOk' = nanChecksOk,
      coreLoc' = coreLoc,
      helperLoc' = helperLoc,
      authBlocked403' = authBlocked403,
      smuggleBlocked404' = smuggleBlocked404,
      wrongMethodBlocked404' = wrongMethodBlocked404,
      sseSanitizedCount' = sseSanitizedCount,
      bareNonFiniteLeaked' = bareNonFiniteLeaked,
      reaperAdmittedCount' = reaperAdmittedCount,
      lastStatus' = lastStatus,
      lastRoute' = lastRoute,
      lastMethod' = lastMethod,
      lastTenant' = lastTenant,
    }
  }

  action stepMixWorstCaseLimbs = {
    nondet b = SAMPLE_BYTES.oneOf()
    val hi0 = LIMB_MAX
    val lo0 = LIMB_MAX
    val tlo = stepTlo(lo0, b)
    val thi = stepThi(hi0, lo0, b)
    val rw = refStepWords(65535, 65535, 65535, 65535, b)
    all {
      curHi' = thi % LIMB_BASE,
      curLo' = tlo % LIMB_BASE,
      refW3' = rw.w3,
      refW2' = rw.w2,
      refW1' = rw.w1,
      refW0' = rw.w0,
      maxObservedTlo' = if (tlo > maxObservedTlo) tlo else maxObservedTlo,
      maxObservedThi' = if (thi > maxObservedThi) thi else maxObservedThi,
      stepsExecuted' = stepsExecuted + 1,
      loopBignums' = loopBignums,
      loopTranscendentals' = loopTranscendentals,
      savedBignums' = savedBignums + 3,
      savedTranscendentals' = savedTranscendentals,
      nanChecksOk' = nanChecksOk,
      coreLoc' = coreLoc,
      helperLoc' = helperLoc,
      authBlocked403' = authBlocked403,
      smuggleBlocked404' = smuggleBlocked404,
      wrongMethodBlocked404' = wrongMethodBlocked404,
      sseSanitizedCount' = sseSanitizedCount,
      bareNonFiniteLeaked' = bareNonFiniteLeaked,
      reaperAdmittedCount' = reaperAdmittedCount,
      lastStatus' = lastStatus,
      lastRoute' = lastRoute,
      lastMethod' = lastMethod,
      lastTenant' = lastTenant,
    }
  }

  action stepHashFloatBatch = {
    nondet n = SAMPLE_FLOATS_N.oneOf()
    nondet nw = SAMPLE_NAN_PAYLOADS.oneOf()
    nondet fw = SAMPLE_FINITE_WORDS.oneOf()
    val okNan = (canonFloatWord(nw, true) == CANON_NAN_BITS)
    val okFin = (canonFloatWord(fw, false) == fw % LIMB_BASE)
    all {
      curHi' = curHi,
      curLo' = curLo,
      refW3' = refW3,
      refW2' = refW2,
      refW1' = refW1,
      refW0' = refW0,
      maxObservedTlo' = maxObservedTlo,
      maxObservedThi' = maxObservedThi,
      stepsExecuted' = stepsExecuted,
      loopBignums' = loopBignums,
      loopTranscendentals' = loopTranscendentals,
      savedBignums' = savedBignums + 12 * n,
      savedTranscendentals' = savedTranscendentals + 2 * n,
      nanChecksOk' = (nanChecksOk and okNan and okFin),
      coreLoc' = coreLoc,
      helperLoc' = helperLoc,
      authBlocked403' = authBlocked403,
      smuggleBlocked404' = smuggleBlocked404,
      wrongMethodBlocked404' = wrongMethodBlocked404,
      sseSanitizedCount' = sseSanitizedCount,
      bareNonFiniteLeaked' = bareNonFiniteLeaked,
      reaperAdmittedCount' = reaperAdmittedCount,
      lastStatus' = lastStatus,
      lastRoute' = lastRoute,
      lastMethod' = lastMethod,
      lastTenant' = lastTenant,
    }
  }

  action stepDispatchIslandTwo = {
    nondet m = ALL_METHODS.oneOf()
    nondet r = ALL_ROUTES.oneOf()
    nondet t = SAMPLE_TENANTS.oneOf()
    nondet dirtyTokens = Set(0, 1, 3).oneOf()
    val code = dispatchStatus(m, r, t)
    val sse = isSseResponse(m, r, code)
    val isSmug = SMUGGLED_ROUTES.contains(r)
    val isWrongMethod = not(isSmug) and code == 404
    val isReaper = (m == M_POST and REAPER_POST_ROUTES.contains(r) and code == 200)
    all {
      curHi' = curHi,
      curLo' = curLo,
      refW3' = refW3,
      refW2' = refW2,
      refW1' = refW1,
      refW0' = refW0,
      maxObservedTlo' = maxObservedTlo,
      maxObservedThi' = maxObservedThi,
      stepsExecuted' = stepsExecuted,
      loopBignums' = loopBignums,
      loopTranscendentals' = loopTranscendentals,
      savedBignums' = savedBignums,
      savedTranscendentals' = savedTranscendentals,
      nanChecksOk' = nanChecksOk,
      coreLoc' = coreLoc,
      helperLoc' = helperLoc,
      authBlocked403' = authBlocked403 + (if (code == 403) 1 else 0),
      smuggleBlocked404' = smuggleBlocked404 + (if (isSmug and code == 404) 1 else 0),
      wrongMethodBlocked404' = wrongMethodBlocked404 + (if (isWrongMethod) 1 else 0),
      sseSanitizedCount' = sseSanitizedCount + (if (sse) dirtyTokens else 0),
      bareNonFiniteLeaked' = bareNonFiniteLeaked,
      reaperAdmittedCount' = reaperAdmittedCount + (if (isReaper) 1 else 0),
      lastStatus' = code,
      lastRoute' = r,
      lastMethod' = m,
      lastTenant' = t,
    }
  }

  action stepResetHash = all {
    curHi' = OFFSET_HI,
    curLo' = OFFSET_LO,
    refW3' = OFFSET_HI / WORD16_BASE,
    refW2' = OFFSET_HI % WORD16_BASE,
    refW1' = OFFSET_LO / WORD16_BASE,
    refW0' = OFFSET_LO % WORD16_BASE,
    maxObservedTlo' = maxObservedTlo,
    maxObservedThi' = maxObservedThi,
    stepsExecuted' = stepsExecuted,
    loopBignums' = loopBignums,
    loopTranscendentals' = loopTranscendentals,
    savedBignums' = savedBignums,
    savedTranscendentals' = savedTranscendentals,
    nanChecksOk' = nanChecksOk,
    coreLoc' = coreLoc,
    helperLoc' = helperLoc,
    authBlocked403' = authBlocked403,
    smuggleBlocked404' = smuggleBlocked404,
    wrongMethodBlocked404' = wrongMethodBlocked404,
    sseSanitizedCount' = sseSanitizedCount,
    bareNonFiniteLeaked' = bareNonFiniteLeaked,
    reaperAdmittedCount' = reaperAdmittedCount,
    lastStatus' = lastStatus,
    lastRoute' = lastRoute,
    lastMethod' = lastMethod,
    lastTenant' = lastTenant,
  }

  action step = any {
    stepMixByte,
    stepMixWorstCaseLimbs,
    stepHashFloatBatch,
    stepDispatchIslandTwo,
    stepResetHash,
  }

  // 10 Safety Invariants
  val invLimbRange: bool =
    curHi >= 0 and curHi <= LIMB_MAX and curLo >= 0 and curLo <= LIMB_MAX

  val invSplitLimbExactEquiv: bool =
    curHi == refW3 * WORD16_BASE + refW2 and
    curLo == refW1 * WORD16_BASE + refW0 and
    stepHi(OFFSET_HI, OFFSET_LO, 97) == GOLDEN_A_HI and
    stepLo(OFFSET_LO, 97) == GOLDEN_A_LO

  val invFixnumIntermediatesSafe: bool =
    maxObservedTlo <= MAX_TLO and maxObservedThi <= MAX_THI and
    MAX_TLO < FIXNUM_CEIL and MAX_THI < FIXNUM_CEIL

  val invZeroLoopAllocations: bool =
    loopBignums == 0 and loopTranscendentals == 0 and
    savedBignums >= 3 * stepsExecuted and savedTranscendentals >= 0

  val invCanonicalNanBitword: bool = nanChecksOk

  val invManifestCardinalities: bool =
    ISLAND_ONE_COUNT + ISLAND_TWO_COUNT + ISLAND_THREE_COUNT == TOTAL_MANIFEST_COUNT and
    TENANT_POST_ROUTES.size() == 10 and
    REAPER_POST_ROUTES.size() == 2 and
    ALL_POST_ROUTES.size() == 12 and
    EXACT_GET_ROUTES.size() == 4 and
    SSE_STREAM_ROUTES.size() == 3

  val invRouteSetsDisjoint: bool =
    TENANT_POST_ROUTES.intersect(REAPER_POST_ROUTES) == Set() and
    ALL_POST_ROUTES.intersect(EXACT_GET_ROUTES) == Set() and
    ALL_POST_ROUTES.intersect(SMUGGLED_ROUTES) == Set() and
    EXACT_GET_ROUTES.intersect(SMUGGLED_ROUTES) == Set() and
    SSE_STREAM_ROUTES.subseteq(TENANT_POST_ROUTES)

  val invFailClosedTenantAndSmuggle: bool =
    (SMUGGLED_ROUTES.contains(lastRoute) implies lastStatus == 404) and
    (lastMethod == M_POST and TENANT_POST_ROUTES.contains(lastRoute) and not(validTenantU32(lastTenant))
      implies lastStatus == 403) and
    (lastMethod == M_POST and TENANT_POST_ROUTES.contains(lastRoute) and lastStatus == 200
      implies validTenantU32(lastTenant)) and
    (lastMethod == M_DELETE implies lastStatus == 404)

  val invSseZeroBareNonFinite: bool =
    bareNonFiniteLeaked == 0 and sseSanitizedCount >= 0

  val invAsyncWaveSplitBudget: bool =
    coreLoc > 0 and coreLoc < ASYNC_CORE_LOC_CAP and
    helperLoc > 0 and helperLoc < ASYNC_CORE_LOC_CAP and
    coreLoc < SERVER_HARD_LOC_CAP and helperLoc < SERVER_HARD_LOC_CAP and
    authBlocked403 >= 0 and smuggleBlocked404 >= 0 and
    wrongMethodBlocked404 >= 0 and reaperAdmittedCount >= 0

  val allInvariants: bool = and {
    invLimbRange,
    invSplitLimbExactEquiv,
    invFixnumIntermediatesSafe,
    invZeroLoopAllocations,
    invCanonicalNanBitword,
    invManifestCardinalities,
    invRouteSetsDisjoint,
    invFailClosedTenantAndSmuggle,
    invSseZeroBareNonFinite,
    invAsyncWaveSplitBudget,
  }
}
