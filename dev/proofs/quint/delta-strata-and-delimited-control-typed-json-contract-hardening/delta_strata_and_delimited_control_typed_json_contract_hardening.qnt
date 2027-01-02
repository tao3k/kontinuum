// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine model for ADR-0170 (REQ-JPROTO-71..75):
// Fail-closed typed JSON contract hardening across all server/http-plane/features/microkernel-gateway/
// HTTP dispatchers and server/http-plane/features/delimited-gateway/http-sse.ss.

module delta_strata_and_delimited_control_typed_json_contract_hardening {

  type JsonKind =
    | JAbsent
    | JExactInt
    | JInexactFloat
    | JBoolTrue
    | JBoolFalse
    | JString
    | JNonFinite
    | JOther

  type RouteKind =
    | RServingAuth
    | RMicrokernel
    | RLookaheadTrap
    | RTimelineAdapter
    | RSseChat

  pure def evalOptExactInt(k: JsonKind, inRange: bool): str =
    if (k == JAbsent) "default"
    else if (k == JExactInt and inRange) "valid"
    else "invalid"

  pure def evalOptBool(k: JsonKind): str =
    if (k == JAbsent) "default"
    else if (k == JBoolTrue or k == JBoolFalse) "valid"
    else "invalid"

  pure def evalOptString(k: JsonKind): str =
    if (k == JAbsent) "default"
    else if (k == JString) "valid"
    else "invalid"

  pure def evalOptFiniteFloat(k: JsonKind, inRange: bool): str =
    if (k == JAbsent) "default"
    else if ((k == JExactInt or k == JInexactFloat) and inRange) "valid"
    else "invalid"

  var lastRoute: RouteKind
  var lastTenantValid: bool
  var lastIntKind: JsonKind
  var lastIntInRange: bool
  var lastBoolKind: JsonKind
  var lastStrKind: JsonKind
  var lastFloatKind: JsonKind
  var lastFloatInRange: bool
  var lastStatus: int
  var lastWorkerAdmitted: bool
  var totalRequests: int
  var blockedFourZeroThree: int
  var blockedFourZeroZero: int
  var admittedTwoZeroZero: int

  action init = all {
    lastRoute' = RServingAuth,
    lastTenantValid' = true,
    lastIntKind' = JAbsent,
    lastIntInRange' = true,
    lastBoolKind' = JAbsent,
    lastStrKind' = JAbsent,
    lastFloatKind' = JAbsent,
    lastFloatInRange' = true,
    lastStatus' = 200,
    lastWorkerAdmitted' = false,
    totalRequests' = 0,
    blockedFourZeroThree' = 0,
    blockedFourZeroZero' = 0,
    admittedTwoZeroZero' = 0,
  }

  action handleServingAuthRequest(tenantOk: bool, intK: JsonKind, intRange: bool, boolK: JsonKind): bool = {
    val intRes = evalOptExactInt(intK, intRange)
    val boolRes = evalOptBool(boolK)
    val badFields = (intRes == "invalid" or boolRes == "invalid")
    val st = if (not(tenantOk)) 403 else if (badFields) 400 else 200
    all {
      lastRoute' = RServingAuth,
      lastTenantValid' = tenantOk,
      lastIntKind' = intK,
      lastIntInRange' = intRange,
      lastBoolKind' = boolK,
      lastStrKind' = JAbsent,
      lastFloatKind' = JAbsent,
      lastFloatInRange' = true,
      lastStatus' = st,
      lastWorkerAdmitted' = (st == 200),
      totalRequests' = totalRequests + 1,
      blockedFourZeroThree' = blockedFourZeroThree + (if (st == 403) 1 else 0),
      blockedFourZeroZero' = blockedFourZeroZero + (if (st == 400) 1 else 0),
      admittedTwoZeroZero' = admittedTwoZeroZero + (if (st == 200) 1 else 0),
    }
  }

  action handleDeltaStrataRequest(r: RouteKind, intK: JsonKind, intRange: bool, boolK: JsonKind, strK: JsonKind): bool = {
    val intRes = evalOptExactInt(intK, intRange)
    val boolRes = evalOptBool(boolK)
    val strRes = evalOptString(strK)
    val badFields = (intRes == "invalid" or boolRes == "invalid" or strRes == "invalid")
    val st = if (badFields) 400 else 200
    all {
      lastRoute' = r,
      lastTenantValid' = true,
      lastIntKind' = intK,
      lastIntInRange' = intRange,
      lastBoolKind' = boolK,
      lastStrKind' = strK,
      lastFloatKind' = JAbsent,
      lastFloatInRange' = true,
      lastStatus' = st,
      lastWorkerAdmitted' = (st == 200),
      totalRequests' = totalRequests + 1,
      blockedFourZeroThree' = blockedFourZeroThree,
      blockedFourZeroZero' = blockedFourZeroZero + (if (st == 400) 1 else 0),
      admittedTwoZeroZero' = admittedTwoZeroZero + (if (st == 200) 1 else 0),
    }
  }

  action handleSseChatRequest(floatK: JsonKind, floatRange: bool): bool = {
    val floatRes = evalOptFiniteFloat(floatK, floatRange)
    val st = if (floatRes == "invalid") 400 else 200
    all {
      lastRoute' = RSseChat,
      lastTenantValid' = true,
      lastIntKind' = JAbsent,
      lastIntInRange' = true,
      lastBoolKind' = JAbsent,
      lastStrKind' = JAbsent,
      lastFloatKind' = floatK,
      lastFloatInRange' = floatRange,
      lastStatus' = st,
      lastWorkerAdmitted' = (st == 200),
      totalRequests' = totalRequests + 1,
      blockedFourZeroThree' = blockedFourZeroThree,
      blockedFourZeroZero' = blockedFourZeroZero + (if (st == 400) 1 else 0),
      admittedTwoZeroZero' = admittedTwoZeroZero + (if (st == 200) 1 else 0),
    }
  }

  val allKinds = Set(JAbsent, JExactInt, JInexactFloat, JBoolTrue, JBoolFalse, JString, JNonFinite, JOther)

  action step = any {
    nondet tenantOk = oneOf(Set(true, false))
    nondet intK = oneOf(allKinds)
    nondet intR = oneOf(Set(true, false))
    nondet boolK = oneOf(allKinds)
    handleServingAuthRequest(tenantOk, intK, intR, boolK),

    nondet r = oneOf(Set(RMicrokernel, RLookaheadTrap, RTimelineAdapter))
    nondet intK = oneOf(allKinds)
    nondet intR = oneOf(Set(true, false))
    nondet boolK = oneOf(allKinds)
    nondet strK = oneOf(allKinds)
    handleDeltaStrataRequest(r, intK, intR, boolK, strK),

    nondet floatK = oneOf(allKinds)
    nondet floatR = oneOf(Set(true, false))
    handleSseChatRequest(floatK, floatR),
  }

  val invStatusConservation =
    totalRequests == blockedFourZeroThree + blockedFourZeroZero + admittedTwoZeroZero

  val invAuthPrecedesFieldValidation =
    (lastRoute == RServingAuth and not(lastTenantValid)) implies (lastStatus == 403 and not(lastWorkerAdmitted))

  val invNoFalseIntDefaultBypass =
    (lastIntKind == JBoolFalse or lastIntKind == JInexactFloat or lastIntKind == JString or lastIntKind == JNonFinite)
      implies (lastStatus == 400 or lastStatus == 403)

  val invNoTruthyStringBoolCoercion =
    (lastBoolKind == JString or lastBoolKind == JExactInt or lastBoolKind == JOther)
      implies (lastStatus == 400 or lastStatus == 403)

  val invNoFalseStringBypass =
    (lastStrKind == JBoolFalse or lastStrKind == JExactInt or lastStrKind == JOther)
      implies (lastStatus == 400 or lastStatus == 403)

  val invNoNonFiniteSseAdmission =
    (lastRoute == RSseChat and (lastFloatKind == JNonFinite or lastFloatKind == JString or lastFloatKind == JBoolFalse or (lastFloatKind != JAbsent and not(lastFloatInRange))))
      implies (lastStatus == 400 and not(lastWorkerAdmitted))

  val invAdmittedMeansAllClean =
    lastWorkerAdmitted implies (
      lastStatus == 200 and
      lastTenantValid and
      evalOptExactInt(lastIntKind, lastIntInRange) != "invalid" and
      evalOptBool(lastBoolKind) != "invalid" and
      evalOptString(lastStrKind) != "invalid" and
      evalOptFiniteFloat(lastFloatKind, lastFloatInRange) != "invalid"
    )

  val invAll = all {
    invStatusConservation,
    invAuthPrecedesFieldValidation,
    invNoFalseIntDefaultBypass,
    invNoTruthyStringBoolCoercion,
    invNoFalseStringBypass,
    invNoNonFiniteSseAdmission,
    invAdmittedMeansAllClean,
  }
}
