// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine model for ADR-0172 (REQ-JPROTO-76..80):
// Compiler-safe zero-alloc substring scanning, anchored HTTP/1.1 routing & query
// extraction, fail-closed delta-strata proof-audit/incremental-witness tenant scoping,
// and pre-admission strict JSON validation across delimited-control HTTP handlers.

module compiler_safe_substring_primitives_and_remaining_http_hardening {

  type BodyKind =
    | BEmpty
    | BValidObject
    | BMalformed
    | BNonObject

  type RouteLineKind =
    | RLMethodAndExactPath
    | RLMethodAndPathWithQuery
    | RLSuffixSmuggle
    | RLQueryTokenSmuggle
    | RLMethodMismatch

  type QueryKind =
    | QAbsent
    | QExactParam
    | QSiblingPrefixKey
    | QPreQuestionPath
    | QEmptyVal

  type FieldKind =
    | FAbsent
    | FValid
    | FBoolFalseBypass
    | FInexactFlonum
    | FStringCoercion
    | FMalformedOther

  pure def evalAnchoredRoute(rl: RouteLineKind): bool =
    rl == RLMethodAndExactPath or rl == RLMethodAndPathWithQuery

  pure def evalAnchoredQuery(q: QueryKind): str =
    if (q == QExactParam) "matched"
    else "default"

  pure def evalStrictBody(b: BodyKind): bool =
    b == BEmpty or b == BValidObject

  pure def evalDomainTag(k: FieldKind): str =
    if (k == FAbsent) "all"
    else if (k == FValid) "scoped"
    else "invalid"

  pure def evalRequiredPath(k: FieldKind): str =
    if (k == FValid) "valid"
    else "invalid"

  pure def evalStrictBool(k: FieldKind): str =
    if (k == FAbsent) "default"
    else if (k == FValid) "valid"
    else "invalid"

  var lastRouteKind: RouteLineKind
  var lastRouteMatched: bool
  var lastQueryKind: QueryKind
  var lastQueryResult: str
  var lastBodyKind: BodyKind
  var lastDomainKind: FieldKind
  var lastPathKind: FieldKind
  var lastBoolKind: FieldKind
  var lastStatus: int
  var lastWorkerAdmitted: bool
  var lastSubstrFoundIndex: int
  var lastSubstrExpectedMatch: bool
  var totalEvents: int
  var blockedFourZeroFour: int
  var blockedFourZeroZero: int
  var admittedTwoZeroZero: int

  action init = all {
    lastRouteKind' = RLMethodAndExactPath,
    lastRouteMatched' = true,
    lastQueryKind' = QAbsent,
    lastQueryResult' = "default",
    lastBodyKind' = BValidObject,
    lastDomainKind' = FValid,
    lastPathKind' = FValid,
    lastBoolKind' = FValid,
    lastStatus' = 200,
    lastWorkerAdmitted' = false,
    lastSubstrFoundIndex' = 0,
    lastSubstrExpectedMatch' = true,
    totalEvents' = 0,
    blockedFourZeroFour' = 0,
    blockedFourZeroZero' = 0,
    admittedTwoZeroZero' = 0,
  }

  action stepSubstringScan(hasMatch: bool, matchIdx: int): bool = all {
    matchIdx >= 0,
    matchIdx <= 64,
    lastRouteKind' = lastRouteKind,
    lastRouteMatched' = lastRouteMatched,
    lastQueryKind' = lastQueryKind,
    lastQueryResult' = lastQueryResult,
    lastBodyKind' = lastBodyKind,
    lastDomainKind' = lastDomainKind,
    lastPathKind' = lastPathKind,
    lastBoolKind' = lastBoolKind,
    lastStatus' = lastStatus,
    lastWorkerAdmitted' = false,
    lastSubstrExpectedMatch' = hasMatch,
    lastSubstrFoundIndex' = if (hasMatch) matchIdx else -1,
    totalEvents' = totalEvents + 1,
    blockedFourZeroFour' = blockedFourZeroFour,
    blockedFourZeroZero' = blockedFourZeroZero,
    admittedTwoZeroZero' = admittedTwoZeroZero,
  }

  action stepDelimitedControlRequest(
    rl: RouteLineKind,
    q: QueryKind,
    b: BodyKind,
    bk: FieldKind,
    ik: FieldKind
  ): bool = {
    val matched = evalAnchoredRoute(rl)
    val qres = evalAnchoredQuery(q)
    val bodyOk = evalStrictBody(b)
    val boolRes = evalStrictBool(bk)
    val intOk = (ik == FAbsent or ik == FValid)
    val status =
      if (not(matched)) 404
      else if (not(bodyOk) or boolRes == "invalid" or not(intOk)) 400
      else 200
    all {
      lastRouteKind' = rl,
      lastRouteMatched' = matched,
      lastQueryKind' = q,
      lastQueryResult' = qres,
      lastBodyKind' = b,
      lastDomainKind' = FValid,
      lastPathKind' = FValid,
      lastBoolKind' = bk,
      lastStatus' = status,
      lastWorkerAdmitted' = (status == 200),
      lastSubstrFoundIndex' = lastSubstrFoundIndex,
      lastSubstrExpectedMatch' = lastSubstrExpectedMatch,
      totalEvents' = totalEvents + 1,
      blockedFourZeroFour' = blockedFourZeroFour + (if (status == 404) 1 else 0),
      blockedFourZeroZero' = blockedFourZeroZero + (if (status == 400) 1 else 0),
      admittedTwoZeroZero' = admittedTwoZeroZero + (if (status == 200) 1 else 0),
    }
  }

  action stepTimelineProofRequest(
    b: BodyKind,
    dk: FieldKind,
    pk: FieldKind
  ): bool = {
    val bodyOk = evalStrictBody(b)
    val dRes = evalDomainTag(dk)
    val pRes = evalRequiredPath(pk)
    val status =
      if (not(bodyOk) or dRes == "invalid" or pRes == "invalid") 400
      else 200
    all {
      lastRouteKind' = RLMethodAndExactPath,
      lastRouteMatched' = true,
      lastQueryKind' = QAbsent,
      lastQueryResult' = "default",
      lastBodyKind' = b,
      lastDomainKind' = dk,
      lastPathKind' = pk,
      lastBoolKind' = FAbsent,
      lastStatus' = status,
      lastWorkerAdmitted' = false,
      lastSubstrFoundIndex' = lastSubstrFoundIndex,
      lastSubstrExpectedMatch' = lastSubstrExpectedMatch,
      totalEvents' = totalEvents + 1,
      blockedFourZeroFour' = blockedFourZeroFour,
      blockedFourZeroZero' = blockedFourZeroZero + (if (status == 400) 1 else 0),
      admittedTwoZeroZero' = admittedTwoZeroZero + (if (status == 200) 1 else 0),
    }
  }

  action step = any {
    nondet hasMatch = oneOf(Set(true, false))
    nondet idx = oneOf(Set(0, 3, 12, 42))
    stepSubstringScan(hasMatch, idx),

    nondet rl = oneOf(Set(RLMethodAndExactPath, RLMethodAndPathWithQuery, RLSuffixSmuggle, RLQueryTokenSmuggle, RLMethodMismatch))
    nondet q = oneOf(Set(QAbsent, QExactParam, QSiblingPrefixKey, QPreQuestionPath, QEmptyVal))
    nondet b = oneOf(Set(BEmpty, BValidObject, BMalformed, BNonObject))
    nondet bk = oneOf(Set(FAbsent, FValid, FStringCoercion, FInexactFlonum, FMalformedOther))
    nondet ik = oneOf(Set(FAbsent, FValid, FBoolFalseBypass, FInexactFlonum, FMalformedOther))
    stepDelimitedControlRequest(rl, q, b, bk, ik),

    nondet b2 = oneOf(Set(BValidObject, BMalformed, BNonObject))
    nondet dk = oneOf(Set(FAbsent, FValid, FBoolFalseBypass, FInexactFlonum, FStringCoercion))
    nondet pk = oneOf(Set(FAbsent, FValid, FBoolFalseBypass, FMalformedOther))
    stepTimelineProofRequest(b2, dk, pk),
  }

  val invSubstringIndexPreserved =
    if (lastSubstrExpectedMatch) lastSubstrFoundIndex >= 0
    else lastSubstrFoundIndex == -1

  val invSmuggledRoutesNeverAdmitted =
    ((lastRouteKind == RLSuffixSmuggle or lastRouteKind == RLQueryTokenSmuggle or lastRouteKind == RLMethodMismatch)
      implies (not(lastRouteMatched) and lastStatus == 404 and not(lastWorkerAdmitted)))

  val invSiblingQueryNeverHijacks =
    ((lastQueryKind == QSiblingPrefixKey or lastQueryKind == QPreQuestionPath or lastQueryKind == QEmptyVal)
      implies lastQueryResult == "default")

  val invMalformedBodyNeverAdmitted =
    ((lastBodyKind == BMalformed or lastBodyKind == BNonObject)
      implies (lastStatus == 400 or lastStatus == 404) and not(lastWorkerAdmitted))

  val invDomainTagFalseOrFlonumBlocked =
    ((lastDomainKind == FBoolFalseBypass or lastDomainKind == FInexactFlonum or lastDomainKind == FStringCoercion)
      implies lastStatus == 400)

  val invNonStringPathBlocked =
    ((lastPathKind != FValid)
      implies lastStatus == 400)

  val invInvalidBoolBlockedPreAdmission =
    ((lastBoolKind == FStringCoercion or lastBoolKind == FInexactFlonum or lastBoolKind == FMalformedOther)
      implies (lastStatus == 400 or lastStatus == 404) and not(lastWorkerAdmitted))

  val invAccountingExact =
    blockedFourZeroFour + blockedFourZeroZero + admittedTwoZeroZero <= totalEvents

  val invAll = all {
    invSubstringIndexPreserved,
    invSmuggledRoutesNeverAdmitted,
    invSiblingQueryNeverHijacks,
    invMalformedBodyNeverAdmitted,
    invDomainTagFalseOrFlonumBlocked,
    invNonStringPathBlocked,
    invInvalidBoolBlockedPreAdmission,
    invAccountingExact,
  }
}
