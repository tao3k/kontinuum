// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for EMMU Closed-Loop Escape-Velocity Engine
// (`REQ-EMMU-15`) & Marlin Agent Core Protocol Contract (`REQ-EMMU-16`).

module epistemic_mmu_escape_protocol {
  pure val RAW_SPEEDS: Set[int] = Set(60, 145, 180, 240, 320)
  pure val DRAFT_WS: Set[int] = Set(1, 6, 12, 16, 32, 63)

  var quarantined: bool
  var verifiedMilestone: bool
  var dredClean: bool
  var tenantOk: bool
  var reqCognitiveFast: bool
  var effCognitiveFast: bool
  var planeBUsed: bool
  var planeAUsed: bool
  var draftW: int
  var rawTokS: int
  var totalTokens: int
  var residualTokens: int
  var effTaskTokS: int
  var protocolAdmitted: bool

  action init = all {
    quarantined' = false,
    verifiedMilestone' = true,
    dredClean' = true,
    tenantOk' = true,
    reqCognitiveFast' = true,
    effCognitiveFast' = true,
    planeBUsed' = false,
    planeAUsed' = false,
    draftW' = 12,
    rawTokS' = 240,
    totalTokens' = 1000,
    residualTokens' = 1000,
    effTaskTokS' = 240,
    protocolAdmitted' = true,
  }

  action runEscapeTurn = {
    nondet raw = oneOf(RAW_SPEEDS)
    nondet w = oneOf(DRAFT_WS)
    nondet ver = oneOf(Set(true, false))
    nondet dred = oneOf(Set(true, false))
    nondet ten = oneOf(Set(true, false))
    nondet reqFast = oneOf(Set(true, false))
    val effFast = reqFast and not(quarantined)
    val canB = ver and not(quarantined) and dred and ten and effFast
    val canA = dred and ten and (w >= 1) and (w <= 63)
    val thinkElided = if (canB) 580 else 0
    val jumpFwd = if (canA) 250 else 0
    val res = 1000 - thinkElided - jumpFwd
    all {
      quarantined' = quarantined,
      verifiedMilestone' = ver,
      dredClean' = dred,
      tenantOk' = ten,
      reqCognitiveFast' = reqFast,
      effCognitiveFast' = effFast,
      planeBUsed' = canB,
      planeAUsed' = canA,
      draftW' = w,
      rawTokS' = raw,
      totalTokens' = 1000,
      residualTokens' = res,
      effTaskTokS' = (raw * 1000) / res,
      protocolAdmitted' = ten,
    }
  }

  action toggleQuarantine = {
    val nextFast = reqCognitiveFast and quarantined
    all {
      quarantined' = not(quarantined),
      verifiedMilestone' = verifiedMilestone,
      dredClean' = dredClean,
      tenantOk' = tenantOk,
      reqCognitiveFast' = reqCognitiveFast,
      effCognitiveFast' = nextFast,
      planeBUsed' = false,
      planeAUsed' = false,
      draftW' = draftW,
      rawTokS' = rawTokS,
      totalTokens' = totalTokens,
      residualTokens' = totalTokens,
      effTaskTokS' = rawTokS,
      protocolAdmitted' = protocolAdmitted,
    }
  }

  action step = any {
    runEscapeTurn,
    toggleQuarantine,
  }

  val invEscapeProtocolAll: bool =
    draftW >= 1 and draftW <= 63 and
    totalTokens > 0 and
    residualTokens >= 1 and residualTokens <= totalTokens and
    effTaskTokS == (rawTokS * totalTokens) / residualTokens and
    (not(planeBUsed) or (verifiedMilestone and not(quarantined) and dredClean and tenantOk and effCognitiveFast)) and
    (not(planeAUsed) or (dredClean and tenantOk)) and
    (not(effCognitiveFast) or (reqCognitiveFast and not(quarantined)))
}
