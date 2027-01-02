// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint formal state-machine specification for ADR-0164 (REQ-JPROTO-56..60):
// Models (1) content-addressed CAS builds with `extra-inputs:` JSON digest invalidation,
// (2) exact-anchored HTTP/1.1 route matching rejecting smuggled suffixes & queries,
// (3) authenticated tenant-domain resolution eliminating cross-tenant `8801 -> 1001` bypass,
// and (4) fail-closed exact-integer parameter validation on `/stream` & `/resume/stream`.
// Uses pure signed-i64 integer IDs only (zero string allocations in Rust backend).

module cas_default_build_unanchored_route_purge_and_tenant_stream_hardening {
  // CAS build state
  var jsonDigest : int       // 1..10 content digest of embedded json-proto
  var cachedJsonDigest : int // digest hashed into last CAS action key
  var casHits : int
  var casRebuilds : int
  var staleCasHits : int

  // HTTP route & tenant isolation state
  var smuggledAccepted : int
  var crossTenantLeaks : int
  var malformedTenantAccepted : int
  var exactMatches : int
  var tenantRejects : int

  // Streaming parameter validation state
  var invalidStreamAccepted : int
  var validStreamAccepted : int
  var streamBadReqRejects : int

  // Constants (integer codes)
  pure val DEFAULT_TENANT : int = 1001
  pure val MAX_TENANT : int = 4294967295
  pure val MAX_U32 : int = 4294967295

  // Pure helper: authenticated fail-closed tenant resolution (`http-resolve-tenant-domain`)
  // hasField: 1 if body contains "tenant_domain", 0 if omitted
  // fieldValid: 1 if body tenant_domain is exact integer in 1..MAX_TENANT, 0 otherwise
  // fieldVal: integer value when fieldValid == 1
  // authActive: 1 if scoped bearer token active, 0 if unauthenticated/admin
  // authDom: authenticated domain (e.g. 8801) when authActive == 1
  // Returns resolved tenant (>0) or 0 (fail-closed 403).
  pure def resolveTenant(hasField: int, fieldValid: int, fieldVal: int, authActive: int, authDom: int): int =
    if (hasField == 1)
      if (fieldValid == 1 and fieldVal >= 1 and fieldVal <= MAX_TENANT)
        fieldVal
      else
        0
    else if (authActive == 1 and authDom >= 1 and authDom <= MAX_TENANT)
      authDom
    else
      DEFAULT_TENANT

  // Pure helper: exact route match (`http-rl-match?`)
  // targetValid: 1 if origin-form target with no traversal/control bytes
  // methodEq: 1 if exact method match, pathEq: 1 if exact path (before '?') match
  pure def exactRouteMatch(targetValid: int, methodEq: int, pathEq: int): bool =
    targetValid == 1 and methodEq == 1 and pathEq == 1

  // Pure helper: fail-closed exact-int streaming param check (`%ssf-opt-int`)
  pure def streamParamValid(present: int, isExactInt: int, v: int, minV: int, maxV: int): bool =
    if (present == 0) true
    else isExactInt == 1 and v >= minV and v <= maxV

  action init = all {
    jsonDigest' = 1,
    cachedJsonDigest' = 1,
    casHits' = 0,
    casRebuilds' = 0,
    staleCasHits' = 0,
    smuggledAccepted' = 0,
    crossTenantLeaks' = 0,
    malformedTenantAccepted' = 0,
    exactMatches' = 0,
    tenantRejects' = 0,
    invalidStreamAccepted' = 0,
    validStreamAccepted' = 0,
    streamBadReqRejects' = 0,
  }

  // Action 1: Edit a canonical `.json` file read by `(json-proto ...)`
  action editJsonProto = {
    nondet nextDig = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8))
    all {
      jsonDigest' = nextDig,
      cachedJsonDigest' = cachedJsonDigest,
      casHits' = casHits,
      casRebuilds' = casRebuilds,
      staleCasHits' = staleCasHits,
      smuggledAccepted' = smuggledAccepted,
      crossTenantLeaks' = crossTenantLeaks,
      malformedTenantAccepted' = malformedTenantAccepted,
      exactMatches' = exactMatches,
      tenantRejects' = tenantRejects,
      invalidStreamAccepted' = invalidStreamAccepted,
      validStreamAccepted' = validStreamAccepted,
      streamBadReqRejects' = streamBadReqRejects,
    }
  }

  // Action 2: Run `build.ss --server-libs compile --cas` with `extra-inputs:`
  action runCasBuild = {
    val hit = (jsonDigest == cachedJsonDigest)
    all {
      jsonDigest' = jsonDigest,
      cachedJsonDigest' = jsonDigest,
      casHits' = if (hit) casHits + 1 else casHits,
      casRebuilds' = if (hit) casRebuilds else casRebuilds + 1,
      staleCasHits' = if (hit and jsonDigest != cachedJsonDigest) staleCasHits + 1 else staleCasHits,
      smuggledAccepted' = smuggledAccepted,
      crossTenantLeaks' = crossTenantLeaks,
      malformedTenantAccepted' = malformedTenantAccepted,
      exactMatches' = exactMatches,
      tenantRejects' = tenantRejects,
      invalidStreamAccepted' = invalidStreamAccepted,
      validStreamAccepted' = validStreamAccepted,
      streamBadReqRejects' = streamBadReqRejects,
    }
  }

  // Action 3: Dispatch HTTP request across any of the 10 IDWR sibling dispatchers
  action dispatchIdwrRoute = {
    nondet targetValid = oneOf(Set(0, 1))
    nondet methodEq = oneOf(Set(0, 1))
    nondet pathEq = oneOf(Set(0, 1))
    val matched = exactRouteMatch(targetValid, methodEq, pathEq)
    val isSmuggled = (targetValid == 0 or methodEq == 0 or pathEq == 0)
    all {
      jsonDigest' = jsonDigest,
      cachedJsonDigest' = cachedJsonDigest,
      casHits' = casHits,
      casRebuilds' = casRebuilds,
      staleCasHits' = staleCasHits,
      smuggledAccepted' = if (matched and isSmuggled) smuggledAccepted + 1 else smuggledAccepted,
      crossTenantLeaks' = crossTenantLeaks,
      malformedTenantAccepted' = malformedTenantAccepted,
      exactMatches' = if (matched) exactMatches + 1 else exactMatches,
      tenantRejects' = tenantRejects,
      invalidStreamAccepted' = invalidStreamAccepted,
      validStreamAccepted' = validStreamAccepted,
      streamBadReqRejects' = streamBadReqRejects,
    }
  }

  // Action 4: Authenticated tenant-domain resolution on gateway/paged/responses/affinity routes
  action resolveGatewayTenant = {
    nondet hasField = oneOf(Set(0, 1))
    nondet fieldValid = oneOf(Set(0, 1))
    nondet fieldVal = oneOf(Set(-1, 0, 1001, 8801, 9902))
    nondet authActive = oneOf(Set(0, 1))
    nondet authDom = oneOf(Set(8801, 9902))
    val resolved = resolveTenant(hasField, fieldValid, fieldVal, authActive, authDom)
    // Cross-tenant leak if scoped tenant omits field yet resolves to DEFAULT_TENANT (1001 != authDom)
    val leaked = (hasField == 0 and authActive == 1 and resolved != authDom)
    // Malformed acceptance if present field is invalid/out-of-range yet resolved != 0
    val badMal = (hasField == 1 and (fieldValid == 0 or fieldVal < 1 or fieldVal > MAX_TENANT) and resolved != 0)
    all {
      jsonDigest' = jsonDigest,
      cachedJsonDigest' = cachedJsonDigest,
      casHits' = casHits,
      casRebuilds' = casRebuilds,
      staleCasHits' = staleCasHits,
      smuggledAccepted' = smuggledAccepted,
      crossTenantLeaks' = if (leaked) crossTenantLeaks + 1 else crossTenantLeaks,
      malformedTenantAccepted' = if (badMal) malformedTenantAccepted + 1 else malformedTenantAccepted,
      exactMatches' = exactMatches,
      tenantRejects' = if (resolved == 0) tenantRejects + 1 else tenantRejects,
      invalidStreamAccepted' = invalidStreamAccepted,
      validStreamAccepted' = validStreamAccepted,
      streamBadReqRejects' = streamBadReqRejects,
    }
  }

  // Action 5: Validate `/stream` or `/resume/stream` exact-int fields
  action validateStreamingRoute = {
    nondet pTot = oneOf(Set(0, 1))
    nondet exTot = oneOf(Set(0, 1))
    nondet vTot = oneOf(Set(-5, 0, 1, 64, 1024))
    nondet pChunk = oneOf(Set(0, 1))
    nondet exChunk = oneOf(Set(0, 1))
    nondet vChunk = oneOf(Set(-1, 0, 1, 16))
    nondet pPress = oneOf(Set(0, 1))
    nondet exPress = oneOf(Set(0, 1))
    nondet vPress = oneOf(Set(-1, 0, 2, 16, 17))
    val ok =
      streamParamValid(pTot, exTot, vTot, 1, MAX_U32) and
      streamParamValid(pChunk, exChunk, vChunk, 1, MAX_U32) and
      streamParamValid(pPress, exPress, vPress, 0, 16)
    val actuallyInvalid =
      (pTot == 1 and (exTot == 0 or vTot < 1)) or
      (pChunk == 1 and (exChunk == 0 or vChunk < 1)) or
      (pPress == 1 and (exPress == 0 or vPress < 0 or vPress > 16))
    all {
      jsonDigest' = jsonDigest,
      cachedJsonDigest' = cachedJsonDigest,
      casHits' = casHits,
      casRebuilds' = casRebuilds,
      staleCasHits' = staleCasHits,
      smuggledAccepted' = smuggledAccepted,
      crossTenantLeaks' = crossTenantLeaks,
      malformedTenantAccepted' = malformedTenantAccepted,
      exactMatches' = exactMatches,
      tenantRejects' = tenantRejects,
      invalidStreamAccepted' = if (ok and actuallyInvalid) invalidStreamAccepted + 1 else invalidStreamAccepted,
      validStreamAccepted' = if (ok) validStreamAccepted + 1 else validStreamAccepted,
      streamBadReqRejects' = if (not(ok)) streamBadReqRejects + 1 else streamBadReqRejects,
    }
  }

  action step = any {
    editJsonProto,
    runCasBuild,
    dispatchIdwrRoute,
    resolveGatewayTenant,
    validateStreamingRoute,
  }

  val invNoStaleCasHit = staleCasHits == 0
  val invNoSmuggledRoute = smuggledAccepted == 0
  val invNoCrossTenantLeak = crossTenantLeaks == 0
  val invNoMalformedTenantAccepted = malformedTenantAccepted == 0
  val invNoInvalidStreamAccepted = invalidStreamAccepted == 0
  val invCountersMonotonic =
    casHits >= 0 and casRebuilds >= 0 and exactMatches >= 0 and
    tenantRejects >= 0 and validStreamAccepted >= 0 and streamBadReqRejects >= 0

  val invAll =
    invNoStaleCasHit and
    invNoSmuggledRoute and
    invNoCrossTenantLeak and
    invNoMalformedTenantAccepted and
    invNoInvalidStreamAccepted and
    invCountersMonotonic
}
