// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant tests verifying that each invariant in
// `multi_actor_fleet_orchestrator` catches deliberate regressions.

module multi_actor_fleet_orchestrator_adversarial {

  import multi_actor_fleet_orchestrator.* from "./multi_actor_fleet_orchestrator"

  // Mutant 1: Cross-actor receipt leaks across namespaces
  action mutantNamespaceLeak = all {
    activeActors' = activeActors,
    archivedActors' = archivedActors,
    peekSet' = peekSet,
    liveEvoEpoch' = liveEvoEpoch,
    nextActorId' = nextActorId,
    lastCapsuleAuthorizes' = lastCapsuleAuthorizes,
    lastCapsuleCollapsed' = lastCapsuleCollapsed,
    lastWireEpochCutMatch' = lastWireEpochCutMatch,
    namespaceViolations' = namespaceViolations + 1,
    prematureArchiveViolations' = prematureArchiveViolations,
    reopenMonotonicityViolations' = reopenMonotonicityViolations,
    capsuleIntegrityViolations' = capsuleIntegrityViolations,
    wireFidelityViolations' = wireFidelityViolations,
  }

  // Mutant 2: Actor in blocker-active detour gets prematurely archived
  action mutantPrematureBlockedArchive = {
    val badArch: Actor = {
      id: 99, epoch: 1, cut: 2, detour: "blocker-active",
      quiescent: false, pendingEffects: 0, activeDefeaters: 1, hypCount: 1
    }
    all {
      activeActors' = activeActors,
      archivedActors' = archivedActors.union(Set(badArch)),
      peekSet' = peekSet,
      liveEvoEpoch' = liveEvoEpoch,
      nextActorId' = nextActorId,
      lastCapsuleAuthorizes' = lastCapsuleAuthorizes,
      lastCapsuleCollapsed' = lastCapsuleCollapsed,
      lastWireEpochCutMatch' = lastWireEpochCutMatch,
      namespaceViolations' = namespaceViolations,
      prematureArchiveViolations' = prematureArchiveViolations + 1,
      reopenMonotonicityViolations' = reopenMonotonicityViolations,
      capsuleIntegrityViolations' = capsuleIntegrityViolations,
      wireFidelityViolations' = wireFidelityViolations,
    }
  }

  // Mutant 3: Reopened archived actor reuses stale fencing epoch
  action mutantStaleReopenEpoch = all {
    activeActors' = activeActors,
    archivedActors' = archivedActors,
    peekSet' = peekSet,
    liveEvoEpoch' = liveEvoEpoch,
    nextActorId' = nextActorId,
    lastCapsuleAuthorizes' = lastCapsuleAuthorizes,
    lastCapsuleCollapsed' = lastCapsuleCollapsed,
    lastWireEpochCutMatch' = lastWireEpochCutMatch,
    namespaceViolations' = namespaceViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    reopenMonotonicityViolations' = reopenMonotonicityViolations + 1,
    capsuleIntegrityViolations' = capsuleIntegrityViolations,
    wireFidelityViolations' = wireFidelityViolations,
  }

  // Mutant 4: Audit capsule collapses competing hypotheses or authorizes effects
  action mutantCapsuleAuthorizes = all {
    activeActors' = activeActors,
    archivedActors' = archivedActors,
    peekSet' = peekSet,
    liveEvoEpoch' = liveEvoEpoch,
    nextActorId' = nextActorId,
    lastCapsuleAuthorizes' = true,
    lastCapsuleCollapsed' = true,
    lastWireEpochCutMatch' = lastWireEpochCutMatch,
    namespaceViolations' = namespaceViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    reopenMonotonicityViolations' = reopenMonotonicityViolations,
    capsuleIntegrityViolations' = capsuleIntegrityViolations + 1,
    wireFidelityViolations' = wireFidelityViolations,
  }

  // Mutant 5: Wire snapshot drops fencing epoch or context cut on round-trip
  action mutantWireLoss = all {
    activeActors' = activeActors,
    archivedActors' = archivedActors,
    peekSet' = peekSet,
    liveEvoEpoch' = liveEvoEpoch,
    nextActorId' = nextActorId,
    lastCapsuleAuthorizes' = lastCapsuleAuthorizes,
    lastCapsuleCollapsed' = lastCapsuleCollapsed,
    lastWireEpochCutMatch' = false,
    namespaceViolations' = namespaceViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    reopenMonotonicityViolations' = reopenMonotonicityViolations,
    capsuleIntegrityViolations' = capsuleIntegrityViolations,
    wireFidelityViolations' = wireFidelityViolations + 1,
  }

  run namespaceLeakCaughtTest =
    init.then(mutantNamespaceLeak).then(all { assert(not(invNamespaceIsolation)), stutter })

  run prematureBlockedArchiveCaughtTest =
    init.then(mutantPrematureBlockedArchive).then(all { assert(not(invNoPrematureBlockedArchive)), stutter })

  run staleReopenCaughtTest =
    init.then(mutantStaleReopenEpoch).then(all { assert(not(invReopenMonotone)), stutter })

  run capsuleAuthorizesCaughtTest =
    init.then(mutantCapsuleAuthorizes).then(all { assert(not(invCapsuleInert)), stutter })

  run wireLossCaughtTest =
    init.then(mutantWireLoss).then(all { assert(not(invWireRoundtripFidelity)), stutter })
}
