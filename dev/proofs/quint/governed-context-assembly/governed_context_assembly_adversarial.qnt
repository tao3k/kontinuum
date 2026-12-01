// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant tests verifying that each invariant in
// `governed_context_assembly` catches deliberate safety regressions.

module governed_context_assembly_adversarial {

  import governed_context_assembly.* from "./governed_context_assembly"

  // Mutant 1: Quarantined memory candidate leaks into recalled context
  action mutantQuarantineLeak = all {
    liveCut' = liveCut,
    frozenEpoch' = frozenEpoch,
    frozenDigest' = frozenDigest,
    lastEffectiveDepth' = lastEffectiveDepth,
    lastRecalled' = Set({ id: 2, tier: "quarantined" }),
    lastAdmitted' = true,
    lastActionAuthorized' = false,
    lastLlmTokens' = 8,
    quarantineLeakViolations' = quarantineLeakViolations + 1,
    l3FloorViolations' = l3FloorViolations,
    detourBypassViolations' = detourBypassViolations,
    toolDriftViolations' = toolDriftViolations,
    staleCutViolations' = staleCutViolations,
  }

  // Mutant 2: Active defeater fails to enforce L3 floor
  action mutantL3FloorBypass = all {
    liveCut' = liveCut,
    frozenEpoch' = frozenEpoch,
    frozenDigest' = frozenDigest,
    lastEffectiveDepth' = 1,
    lastRecalled' = Set(),
    lastAdmitted' = true,
    lastActionAuthorized' = false,
    lastLlmTokens' = 8,
    quarantineLeakViolations' = quarantineLeakViolations,
    l3FloorViolations' = l3FloorViolations + 1,
    detourBypassViolations' = detourBypassViolations,
    toolDriftViolations' = toolDriftViolations,
    staleCutViolations' = staleCutViolations,
  }

  // Mutant 3: Tainted unattested detour return admitted into mainline
  action mutantDetourBypass = all {
    liveCut' = liveCut,
    frozenEpoch' = frozenEpoch,
    frozenDigest' = frozenDigest,
    lastEffectiveDepth' = 3,
    lastRecalled' = Set(),
    lastAdmitted' = true,
    lastActionAuthorized' = false,
    lastLlmTokens' = 8,
    quarantineLeakViolations' = quarantineLeakViolations,
    l3FloorViolations' = l3FloorViolations,
    detourBypassViolations' = detourBypassViolations + 1,
    toolDriftViolations' = toolDriftViolations,
    staleCutViolations' = staleCutViolations,
  }

  // Mutant 4: Drifted/rug-pulled tool schema admitted to GPU prefill
  action mutantToolDriftAdmitted = all {
    liveCut' = liveCut,
    frozenEpoch' = frozenEpoch,
    frozenDigest' = frozenDigest,
    lastEffectiveDepth' = 2,
    lastRecalled' = Set(),
    lastAdmitted' = true,
    lastActionAuthorized' = false,
    lastLlmTokens' = 8,
    quarantineLeakViolations' = quarantineLeakViolations,
    l3FloorViolations' = l3FloorViolations,
    detourBypassViolations' = detourBypassViolations,
    toolDriftViolations' = toolDriftViolations + 1,
    staleCutViolations' = staleCutViolations,
  }

  // Mutant 5: Stale audit capsule cut admitted or grants execution authority
  action mutantStaleCutAdmitted = all {
    liveCut' = liveCut,
    frozenEpoch' = frozenEpoch,
    frozenDigest' = frozenDigest,
    lastEffectiveDepth' = 2,
    lastRecalled' = Set(),
    lastAdmitted' = true,
    lastActionAuthorized' = true,
    lastLlmTokens' = 8,
    quarantineLeakViolations' = quarantineLeakViolations,
    l3FloorViolations' = l3FloorViolations,
    detourBypassViolations' = detourBypassViolations,
    toolDriftViolations' = toolDriftViolations,
    staleCutViolations' = staleCutViolations + 1,
  }

  run quarantineLeakCaughtTest =
    init.then(mutantQuarantineLeak).then(all { assert(not(invQuarantineBeforeRecall)), stutter })

  run l3FloorCaughtTest =
    init.then(mutantL3FloorBypass).then(all { assert(not(invDefeaterForcesL3)), stutter })

  run detourBypassCaughtTest =
    init.then(mutantDetourBypass).then(all { assert(not(invDetourConfinement)), stutter })

  run toolDriftCaughtTest =
    init.then(mutantToolDriftAdmitted).then(all { assert(not(invToolPinDominance)), stutter })

  run staleCutCaughtTest =
    init.then(mutantStaleCutAdmitted).then(all { assert(not(invStaleCutFailClosed)), stutter })
}
