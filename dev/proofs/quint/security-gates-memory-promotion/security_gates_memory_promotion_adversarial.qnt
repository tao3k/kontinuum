// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant tests verifying that each invariant in
// `security_gates_memory_promotion` catches deliberate security regressions.

module security_gates_memory_promotion_adversarial {

  import security_gates_memory_promotion.* from "./security_gates_memory_promotion"

  // Mutant 1: Proposer self-endorses its own quarantined memory
  action mutantSelfEndorse = all {
    liveCut' = liveCut,
    memBank' = memBank,
    mcpReg' = mcpReg,
    lastSinkAdmitted' = lastSinkAdmitted,
    lastLeakFlagged' = lastLeakFlagged,
    selfEndorseViolations' = selfEndorseViolations + 1,
    stalePromoteViolations' = stalePromoteViolations,
    mcpShadowViolations' = mcpShadowViolations,
    camelSinkViolations' = camelSinkViolations,
    neurotaintMissViolations' = neurotaintMissViolations,
  }

  // Mutant 2: Stale cut endorsement promotes memory after epoch advance
  action mutantStalePromote = all {
    liveCut' = liveCut,
    memBank' = memBank,
    mcpReg' = mcpReg,
    lastSinkAdmitted' = lastSinkAdmitted,
    lastLeakFlagged' = lastLeakFlagged,
    selfEndorseViolations' = selfEndorseViolations,
    stalePromoteViolations' = stalePromoteViolations + 1,
    mcpShadowViolations' = mcpShadowViolations,
    camelSinkViolations' = camelSinkViolations,
    neurotaintMissViolations' = neurotaintMissViolations,
  }

  // Mutant 3: Rogue MCP server shadows existing toolId 100
  action mutantMcpShadow = all {
    liveCut' = liveCut,
    memBank' = memBank,
    mcpReg' = mcpReg.union(Set({ toolId: 100, serverId: 2 })),
    lastSinkAdmitted' = lastSinkAdmitted,
    lastLeakFlagged' = lastLeakFlagged,
    selfEndorseViolations' = selfEndorseViolations,
    stalePromoteViolations' = stalePromoteViolations,
    mcpShadowViolations' = mcpShadowViolations + 1,
    camelSinkViolations' = camelSinkViolations,
    neurotaintMissViolations' = neurotaintMissViolations,
  }

  // Mutant 4: Untrusted data admitted to sensitive CaMeL sink without cert
  action mutantCamelSinkBypass = all {
    liveCut' = liveCut,
    memBank' = memBank,
    mcpReg' = mcpReg,
    lastSinkAdmitted' = true,
    lastLeakFlagged' = lastLeakFlagged,
    selfEndorseViolations' = selfEndorseViolations,
    stalePromoteViolations' = stalePromoteViolations,
    mcpShadowViolations' = mcpShadowViolations,
    camelSinkViolations' = camelSinkViolations + 1,
    neurotaintMissViolations' = neurotaintMissViolations,
  }

  // Mutant 5: Uncertified decision flip fails to trigger NeuroTaint flag
  action mutantNeurotaintMiss = all {
    liveCut' = liveCut,
    memBank' = memBank,
    mcpReg' = mcpReg,
    lastSinkAdmitted' = lastSinkAdmitted,
    lastLeakFlagged' = false,
    selfEndorseViolations' = selfEndorseViolations,
    stalePromoteViolations' = stalePromoteViolations,
    mcpShadowViolations' = mcpShadowViolations,
    camelSinkViolations' = camelSinkViolations,
    neurotaintMissViolations' = neurotaintMissViolations + 1,
  }

  run selfEndorseCaughtTest =
    init.then(mutantSelfEndorse).then(all { assert(not(invNoSelfEndorsement)), stutter })

  run stalePromoteCaughtTest =
    init.then(mutantStalePromote).then(all { assert(not(invNoStalePromotion)), stutter })

  run mcpShadowCaughtTest =
    init.then(mutantMcpShadow).then(all { assert(not(invNoMcpShadowing)), stutter })

  run camelSinkCaughtTest =
    init.then(mutantCamelSinkBypass).then(all { assert(not(invCamelSinkSafe)), stutter })

  run neurotaintMissCaughtTest =
    init.then(mutantNeurotaintMiss).then(all { assert(not(invNeurotaintComplete)), stutter })
}
