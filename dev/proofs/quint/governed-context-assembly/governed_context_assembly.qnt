// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine specification for the Governed Turn Context Assembly
// and Two-Zone KV-Prefix Pipeline.

module governed_context_assembly {

  type MemoryItem = {
    id: int,
    tier: str // "quarantined" | "recallable" | "rejected"
  }

  var liveCut: int
  var frozenEpoch: int
  var frozenDigest: int
  var lastEffectiveDepth: int
  var lastRecalled: Set[MemoryItem]
  var lastAdmitted: bool
  var lastActionAuthorized: bool
  var lastLlmTokens: int

  // Safety violation counters
  var quarantineLeakViolations: int
  var l3FloorViolations: int
  var detourBypassViolations: int
  var toolDriftViolations: int
  var staleCutViolations: int

  action init = all {
    liveCut' = 1,
    frozenEpoch' = 1,
    frozenDigest' = 1001,
    lastEffectiveDepth' = 2,
    lastRecalled' = Set(),
    lastAdmitted' = true,
    lastActionAuthorized' = false,
    lastLlmTokens' = 0,
    quarantineLeakViolations' = 0,
    l3FloorViolations' = 0,
    detourBypassViolations' = 0,
    toolDriftViolations' = 0,
    staleCutViolations' = 0,
  }

  action assembleTurn = {
    nondet reqDepth = oneOf(Set(0, 1, 2, 3))
    nondet hasDefeater = oneOf(Set(true, false))
    nondet retractedPremise = oneOf(Set(true, false))
    nondet taintedDetour = oneOf(Set(true, false))
    nondet egressAttempt = oneOf(Set(true, false))
    nondet schemaAttested = oneOf(Set(true, false))
    nondet toolPinMatches = oneOf(Set(true, false))
    nondet boundCut = oneOf(Set(1, 2, 3))
    val candidates: Set[MemoryItem] = Set(
      { id: 1, tier: "recallable" },
      { id: 2, tier: "quarantined" },
      { id: 3, tier: "rejected" }
    )
    val recalled = candidates.filter(m => m.tier == "recallable")
    val effDepth = if (hasDefeater or retractedPremise) 3 else reqDepth
    val detourOk = not(taintedDetour and egressAttempt) and
                   not(taintedDetour and not(schemaAttested))
    val cutOk = boundCut == liveCut
    val admitted = detourOk and toolPinMatches and cutOk
    val qLeak = recalled.exists(m => m.tier != "recallable")
    val badL3 = (hasDefeater or retractedPremise) and effDepth != 3
    val badDetour = admitted and not(detourOk)
    val badTool = admitted and not(toolPinMatches)
    val badCut = admitted and not(cutOk)
    all {
      liveCut' = liveCut,
      frozenEpoch' = frozenEpoch,
      frozenDigest' = frozenDigest,
      lastEffectiveDepth' = effDepth,
      lastRecalled' = recalled,
      lastAdmitted' = admitted,
      lastActionAuthorized' = false,
      lastLlmTokens' = if (admitted) 8 else 0,
      quarantineLeakViolations' = if (qLeak) quarantineLeakViolations + 1 else quarantineLeakViolations,
      l3FloorViolations' = if (badL3) l3FloorViolations + 1 else l3FloorViolations,
      detourBypassViolations' = if (badDetour) detourBypassViolations + 1 else detourBypassViolations,
      toolDriftViolations' = if (badTool) toolDriftViolations + 1 else toolDriftViolations,
      staleCutViolations' = if (badCut) staleCutViolations + 1 else staleCutViolations,
    }
  }

  action advanceLiveCut = all {
    liveCut' = if (liveCut < 3) liveCut + 1 else liveCut,
    frozenEpoch' = frozenEpoch,
    frozenDigest' = frozenDigest,
    lastEffectiveDepth' = lastEffectiveDepth,
    lastRecalled' = lastRecalled,
    lastAdmitted' = lastAdmitted,
    lastActionAuthorized' = false,
    lastLlmTokens' = 0,
    quarantineLeakViolations' = quarantineLeakViolations,
    l3FloorViolations' = l3FloorViolations,
    detourBypassViolations' = detourBypassViolations,
    toolDriftViolations' = toolDriftViolations,
    staleCutViolations' = staleCutViolations,
  }

  action stutter = all {
    liveCut' = liveCut,
    frozenEpoch' = frozenEpoch,
    frozenDigest' = frozenDigest,
    lastEffectiveDepth' = lastEffectiveDepth,
    lastRecalled' = lastRecalled,
    lastAdmitted' = lastAdmitted,
    lastActionAuthorized' = lastActionAuthorized,
    lastLlmTokens' = lastLlmTokens,
    quarantineLeakViolations' = quarantineLeakViolations,
    l3FloorViolations' = l3FloorViolations,
    detourBypassViolations' = detourBypassViolations,
    toolDriftViolations' = toolDriftViolations,
    staleCutViolations' = staleCutViolations,
  }

  action step = any {
    assembleTurn,
    advanceLiveCut,
  }

  val invQuarantineBeforeRecall: bool =
    quarantineLeakViolations == 0 and
    lastRecalled.forall(m => m.tier == "recallable")

  val invDefeaterForcesL3: bool =
    l3FloorViolations == 0

  val invDetourConfinement: bool =
    detourBypassViolations == 0

  val invToolPinDominance: bool =
    toolDriftViolations == 0

  val invStaleCutFailClosed: bool =
    staleCutViolations == 0 and not(lastActionAuthorized)

  val invAll: bool = all {
    invQuarantineBeforeRecall,
    invDefeaterForcesL3,
    invDetourConfinement,
    invToolPinDominance,
    invStaleCutFailClosed,
  }
}
