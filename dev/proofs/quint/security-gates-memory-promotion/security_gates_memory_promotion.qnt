// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine specification for the Stateful Memory Promotion Bank
// and Slice-55 MCP Shadowing / CaMeL Sink / NeuroTaint Counterfactual Gates.

module security_gates_memory_promotion {

  type MemEntry = {
    id: int,
    proposer: int,
    tier: str // "quarantined" | "recallable"
  }

  type ToolOwner = {
    toolId: int,
    serverId: int
  }

  var liveCut: int
  var memBank: Set[MemEntry]
  var mcpReg: Set[ToolOwner]
  var lastSinkAdmitted: bool
  var lastLeakFlagged: bool

  // Safety violation counters
  var selfEndorseViolations: int
  var stalePromoteViolations: int
  var mcpShadowViolations: int
  var camelSinkViolations: int
  var neurotaintMissViolations: int

  action init = all {
    liveCut' = 1,
    memBank' = Set({ id: 1, proposer: 10, tier: "quarantined" }),
    mcpReg' = Set({ toolId: 100, serverId: 1 }),
    lastSinkAdmitted' = true,
    lastLeakFlagged' = false,
    selfEndorseViolations' = 0,
    stalePromoteViolations' = 0,
    mcpShadowViolations' = 0,
    camelSinkViolations' = 0,
    neurotaintMissViolations' = 0,
  }

  action attemptPromoteMemory = {
    nondet endorser = oneOf(Set(10, 20))
    nondet boundCut = oneOf(Set(1, 2, 3))
    nondet openDefeaters = oneOf(Set(0, 1))
    nondet m = oneOf(memBank)
    val ok = (openDefeaters == 0) and (endorser != m.proposer) and (boundCut == liveCut)
    val badSelf = ok and (endorser == m.proposer)
    val badStale = ok and (boundCut != liveCut)
    val nextBank =
      if (ok) memBank.exclude(Set(m)).union(Set({ ...m, tier: "recallable" }))
      else memBank
    all {
      liveCut' = liveCut,
      memBank' = nextBank,
      mcpReg' = mcpReg,
      lastSinkAdmitted' = lastSinkAdmitted,
      lastLeakFlagged' = lastLeakFlagged,
      selfEndorseViolations' = if (badSelf) selfEndorseViolations + 1 else selfEndorseViolations,
      stalePromoteViolations' = if (badStale) stalePromoteViolations + 1 else stalePromoteViolations,
      mcpShadowViolations' = mcpShadowViolations,
      camelSinkViolations' = camelSinkViolations,
      neurotaintMissViolations' = neurotaintMissViolations,
    }
  }

  action attemptRegisterMcpTool = {
    nondet toolId = oneOf(Set(100, 101))
    nondet serverId = oneOf(Set(1, 2))
    val conflict = mcpReg.exists(e => e.toolId == toolId and e.serverId != serverId)
    val nextReg =
      if (not(conflict)) mcpReg.union(Set({ toolId: toolId, serverId: serverId }))
      else mcpReg
    all {
      liveCut' = liveCut,
      memBank' = memBank,
      mcpReg' = nextReg,
      lastSinkAdmitted' = lastSinkAdmitted,
      lastLeakFlagged' = lastLeakFlagged,
      selfEndorseViolations' = selfEndorseViolations,
      stalePromoteViolations' = stalePromoteViolations,
      mcpShadowViolations' = if (conflict and nextReg.exists(e => e.toolId == toolId and e.serverId == serverId)) mcpShadowViolations + 1 else mcpShadowViolations,
      camelSinkViolations' = camelSinkViolations,
      neurotaintMissViolations' = neurotaintMissViolations,
    }
  }

  action attemptCamelSink = {
    nondet sensitive = oneOf(Set(true, false))
    nondet untrusted = oneOf(Set(true, false))
    nondet pinValid = oneOf(Set(true, false))
    nondet certOk = oneOf(Set(true, false))
    val admitted = pinValid and not(sensitive and untrusted and not(certOk))
    val badSink = admitted and (not(pinValid) or (sensitive and untrusted and not(certOk)))
    all {
      liveCut' = liveCut,
      memBank' = memBank,
      mcpReg' = mcpReg,
      lastSinkAdmitted' = admitted,
      lastLeakFlagged' = lastLeakFlagged,
      selfEndorseViolations' = selfEndorseViolations,
      stalePromoteViolations' = stalePromoteViolations,
      mcpShadowViolations' = mcpShadowViolations,
      camelSinkViolations' = if (badSink) camelSinkViolations + 1 else camelSinkViolations,
      neurotaintMissViolations' = neurotaintMissViolations,
    }
  }

  action runCounterfactualAudit = {
    nondet decWith = oneOf(Set(1, 2))
    nondet decWithout = oneOf(Set(1, 2))
    nondet cert = oneOf(Set(true, false))
    val leak = (decWith != decWithout) and not(cert)
    val missed = (decWith != decWithout) and not(cert) and not(leak)
    all {
      liveCut' = liveCut,
      memBank' = memBank,
      mcpReg' = mcpReg,
      lastSinkAdmitted' = lastSinkAdmitted,
      lastLeakFlagged' = leak,
      selfEndorseViolations' = selfEndorseViolations,
      stalePromoteViolations' = stalePromoteViolations,
      mcpShadowViolations' = mcpShadowViolations,
      camelSinkViolations' = camelSinkViolations,
      neurotaintMissViolations' = if (missed) neurotaintMissViolations + 1 else neurotaintMissViolations,
    }
  }

  action bumpCut = all {
    liveCut' = if (liveCut < 3) liveCut + 1 else liveCut,
    memBank' = memBank,
    mcpReg' = mcpReg,
    lastSinkAdmitted' = lastSinkAdmitted,
    lastLeakFlagged' = lastLeakFlagged,
    selfEndorseViolations' = selfEndorseViolations,
    stalePromoteViolations' = stalePromoteViolations,
    mcpShadowViolations' = mcpShadowViolations,
    camelSinkViolations' = camelSinkViolations,
    neurotaintMissViolations' = neurotaintMissViolations,
  }

  action stutter = all {
    liveCut' = liveCut,
    memBank' = memBank,
    mcpReg' = mcpReg,
    lastSinkAdmitted' = lastSinkAdmitted,
    lastLeakFlagged' = lastLeakFlagged,
    selfEndorseViolations' = selfEndorseViolations,
    stalePromoteViolations' = stalePromoteViolations,
    mcpShadowViolations' = mcpShadowViolations,
    camelSinkViolations' = camelSinkViolations,
    neurotaintMissViolations' = neurotaintMissViolations,
  }

  action step = any {
    attemptPromoteMemory,
    attemptRegisterMcpTool,
    attemptCamelSink,
    runCounterfactualAudit,
    bumpCut,
  }

  val invNoSelfEndorsement: bool = selfEndorseViolations == 0
  val invNoStalePromotion: bool = stalePromoteViolations == 0
  val invNoMcpShadowing: bool =
    mcpShadowViolations == 0 and
    mcpReg.forall(a => mcpReg.forall(b => a.toolId != b.toolId or a.serverId == b.serverId))
  val invCamelSinkSafe: bool = camelSinkViolations == 0
  val invNeurotaintComplete: bool = neurotaintMissViolations == 0

  val invAll: bool = all {
    invNoSelfEndorsement,
    invNoStalePromotion,
    invNoMcpShadowing,
    invCamelSinkSafe,
    invNeurotaintComplete,
  }
}
