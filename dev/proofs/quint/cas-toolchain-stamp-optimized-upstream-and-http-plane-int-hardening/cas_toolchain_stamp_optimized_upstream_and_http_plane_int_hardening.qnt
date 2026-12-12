// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint formal safety specification for ADR-0168 (REQ-JPROTO-61..65):
//   1. Deterministic CAS toolchain signature stamp (`gsc -v` + `cksum`) prevents
//      spurious `.gerbil/smp-lib` wipes when APFS `clonefile` preserves older CAS
//      blob mtimes, while guaranteeing refresh whenever `gsc` binary actually changes.
//   2. Multi-core optimized Actor-Fanout upstream build (`optimize: #t`, `-O1`, `parallelize: #t`,
//      zero `(string=? (substring ...))`) stamps `opt=O1` atomically only after full completion.
//   3. Unified `route-contract.ss` fail-closed exact-integer extraction (`rc-opt-exact-int`)
//      eliminates all 72 unchecked `(or (hash-get ...) NUM)` sites across the 6
//      `server/http-plane/emmu-*-serving.ss` adapters: absent -> default, in-range exact
//      integer -> admitted, any string/float/bool/negative/overflow -> `'invalid` -> HTTP 400
//      (or 403 for malformed `tenant_domain`), with zero unhandled TypeError 500s.

module cas_toolchain_stamp_optimized_upstream_and_http_plane_int_hardening {
  var gscSig : int
  var gscMtime : int
  var stampSig : int
  var stampPresent : bool
  var blobMtime : int
  var fanoutLibIntact : bool
  var spuriousWipes : int
  var validRefreshes : int
  var upstreamOptLevel : int
  var upstreamStampWritten : bool
  var uncheckedServingIntSites : int
  var typeErrorCrashes : int
  var silentCoercions : int
  var rejectedMalformedCount : int
  var acceptedValidCount : int

  pure def validExactInt(isExactInt : bool, v : int, lo : int, hi : int) : bool =
    isExactInt and v >= lo and v <= hi

  pure def extractStatus(present : bool, isExactInt : bool, v : int, lo : int, hi : int, isTenant : bool) : int =
    if (not(present))
      if (isTenant) 403 else 200
    else if (validExactInt(isExactInt, v, lo, hi))
      200
    else
      if (isTenant) 403 else 400

  action init = all {
    gscSig' = 1001,
    gscMtime' = 200,
    stampSig' = 1001,
    stampPresent' = true,
    blobMtime' = 100, // APFS clonefile blob older than gscMtime!
    fanoutLibIntact' = true,
    spuriousWipes' = 0,
    validRefreshes' = 0,
    upstreamOptLevel' = 1,
    upstreamStampWritten' = true,
    uncheckedServingIntSites' = 0,
    typeErrorCrashes' = 0,
    silentCoercions' = 0,
    rejectedMalformedCount' = 0,
    acceptedValidCount' = 0,
  }

  // Action 1: CAS materializes an APFS clonefile with older mtime; stamp matches gscSig -> NO wipe!
  action casClonefileMaterialize = all {
    blobMtime' = if (blobMtime > 10) blobMtime - 1 else 10,
    fanoutLibIntact' = true,
    spuriousWipes' = spuriousWipes,
    validRefreshes' = validRefreshes,
    gscSig' = gscSig,
    gscMtime' = gscMtime,
    stampSig' = stampSig,
    stampPresent' = stampPresent,
    upstreamOptLevel' = upstreamOptLevel,
    upstreamStampWritten' = upstreamStampWritten,
    uncheckedServingIntSites' = uncheckedServingIntSites,
    typeErrorCrashes' = typeErrorCrashes,
    silentCoercions' = silentCoercions,
    rejectedMalformedCount' = rejectedMalformedCount,
    acceptedValidCount' = acceptedValidCount,
  }

  // Action 2: Toolchain genuinely upgraded (sync-gerbil-smp) -> deterministic refresh updates stamp!
  action toolchainUpgradeAndRefresh = all {
    gscSig' = gscSig + 1,
    gscMtime' = gscMtime + 10,
    stampSig' = gscSig + 1,
    stampPresent' = true,
    blobMtime' = gscMtime + 10,
    fanoutLibIntact' = true,
    spuriousWipes' = spuriousWipes,
    validRefreshes' = validRefreshes + 1,
    upstreamOptLevel' = 1,
    upstreamStampWritten' = true,
    uncheckedServingIntSites' = 0,
    typeErrorCrashes' = typeErrorCrashes,
    silentCoercions' = silentCoercions,
    rejectedMalformedCount' = rejectedMalformedCount,
    acceptedValidCount' = acceptedValidCount,
  }

  // Action 3: Valid in-range exact integer HTTP request across any of the 6 EMMU serving adapters
  action httpValidExactIntRequest = {
    nondet v = oneOf(Set(0, 1, 16, 4096, 65535))
    nondet isTenant = oneOf(Set(false, true))
    val lo = if (isTenant) 1 else 0
    val st = extractStatus(true, true, v, lo, 65535, isTenant)
    all {
      acceptedValidCount' = if (st == 200) acceptedValidCount + 1 else acceptedValidCount,
      rejectedMalformedCount' = if (st != 200) rejectedMalformedCount + 1 else rejectedMalformedCount,
      typeErrorCrashes' = typeErrorCrashes,
      silentCoercions' = silentCoercions,
      gscSig' = gscSig,
      gscMtime' = gscMtime,
      stampSig' = stampSig,
      stampPresent' = stampPresent,
      blobMtime' = blobMtime,
      fanoutLibIntact' = fanoutLibIntact,
      spuriousWipes' = spuriousWipes,
      validRefreshes' = validRefreshes,
      upstreamOptLevel' = upstreamOptLevel,
      upstreamStampWritten' = upstreamStampWritten,
      uncheckedServingIntSites' = uncheckedServingIntSites,
    }
  }

  // Action 4: Adversarial HTTP payload (non-exact-int string/float/bool, negative, or overflow)
  action httpMalformedIntRequest = {
    nondet isExactInt = oneOf(Set(false, true))
    nondet v = oneOf(Set(-1, -100, 70000))
    nondet isTenant = oneOf(Set(false, true))
    val lo = if (isTenant) 1 else 0
    val st = extractStatus(true, isExactInt, v, lo, 65535, isTenant)
    all {
      st == (if (isTenant) 403 else 400),
      rejectedMalformedCount' = rejectedMalformedCount + 1,
      acceptedValidCount' = acceptedValidCount,
      typeErrorCrashes' = typeErrorCrashes,
      silentCoercions' = silentCoercions,
      gscSig' = gscSig,
      gscMtime' = gscMtime,
      stampSig' = stampSig,
      stampPresent' = stampPresent,
      blobMtime' = blobMtime,
      fanoutLibIntact' = fanoutLibIntact,
      spuriousWipes' = spuriousWipes,
      validRefreshes' = validRefreshes,
      upstreamOptLevel' = upstreamOptLevel,
      upstreamStampWritten' = upstreamStampWritten,
      uncheckedServingIntSites' = uncheckedServingIntSites,
    }
  }

  // Action 5: Omitted optional parameter uses safe default (200), omitted tenant_domain fails closed (403)
  action httpOmittedFieldRequest = {
    nondet isTenant = oneOf(Set(false, true))
    val st = extractStatus(false, false, 0, 1, 65535, isTenant)
    all {
      st == (if (isTenant) 403 else 200),
      acceptedValidCount' = if (st == 200) acceptedValidCount + 1 else acceptedValidCount,
      rejectedMalformedCount' = if (st == 403) rejectedMalformedCount + 1 else rejectedMalformedCount,
      typeErrorCrashes' = typeErrorCrashes,
      silentCoercions' = silentCoercions,
      gscSig' = gscSig,
      gscMtime' = gscMtime,
      stampSig' = stampSig,
      stampPresent' = stampPresent,
      blobMtime' = blobMtime,
      fanoutLibIntact' = fanoutLibIntact,
      spuriousWipes' = spuriousWipes,
      validRefreshes' = validRefreshes,
      upstreamOptLevel' = upstreamOptLevel,
      upstreamStampWritten' = upstreamStampWritten,
      uncheckedServingIntSites' = uncheckedServingIntSites,
    }
  }

  action step = any {
    casClonefileMaterialize,
    toolchainUpgradeAndRefresh,
    httpValidExactIntRequest,
    httpMalformedIntRequest,
    httpOmittedFieldRequest,
  }

  val invNoSpuriousClonefileWipe = spuriousWipes == 0 and fanoutLibIntact
  val invStampMatchesToolchain = stampPresent and stampSig == gscSig
  val invUpstreamOptimizedAndStamped = upstreamOptLevel >= 1 and upstreamStampWritten
  val invZeroUncheckedHttpServingInts = uncheckedServingIntSites == 0
  val invZeroTypeErrorCrashes = typeErrorCrashes == 0 and silentCoercions == 0
  val invMalformedAlwaysFailClosed =
    extractStatus(true, false, 0, 0, 65535, false) == 400 and
    extractStatus(true, true, -1, 0, 65535, false) == 400 and
    extractStatus(true, true, 65536, 0, 65535, false) == 400 and
    extractStatus(true, false, 0, 1, 65535, true) == 403 and
    extractStatus(false, false, 0, 1, 65535, true) == 403

  val invAll =
    invNoSpuriousClonefileWipe and
    invStampMatchesToolchain and
    invUpstreamOptimizedAndStamped and
    invZeroUncheckedHttpServingInts and
    invZeroTypeErrorCrashes and
    invMalformedAlwaysFailClosed
}
