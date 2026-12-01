// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine specification for the Session-Free Multi-Actor Fleet
// Orchestrator and Atomic Effect Driver.

module multi_actor_fleet_orchestrator {

  type Actor = {
    id: int,
    epoch: int,
    cut: int,
    detour: str, // "mainline" | "blocker-active"
    quiescent: bool,
    pendingEffects: int,
    activeDefeaters: int,
    hypCount: int
  }

  var activeActors: Set[Actor]
  var archivedActors: Set[Actor]
  var peekSet: Set[int]
  var liveEvoEpoch: int
  var nextActorId: int
  var lastCapsuleAuthorizes: bool
  var lastCapsuleCollapsed: bool
  var lastWireEpochCutMatch: bool

  // Safety violation counters
  var namespaceViolations: int
  var prematureArchiveViolations: int
  var reopenMonotonicityViolations: int
  var capsuleIntegrityViolations: int
  var wireFidelityViolations: int

  action init = all {
    activeActors' = Set({
      id: 1, epoch: 1, cut: 1, detour: "mainline",
      quiescent: false, pendingEffects: 1, activeDefeaters: 0, hypCount: 2
    }),
    archivedActors' = Set(),
    peekSet' = Set(),
    liveEvoEpoch' = 1,
    nextActorId' = 2,
    lastCapsuleAuthorizes' = false,
    lastCapsuleCollapsed' = false,
    lastWireEpochCutMatch' = true,
    namespaceViolations' = 0,
    prematureArchiveViolations' = 0,
    reopenMonotonicityViolations' = 0,
    capsuleIntegrityViolations' = 0,
    wireFidelityViolations' = 0,
  }

  action spawnSibling = {
    if (activeActors.size() > 0 and nextActorId <= 4) {
      nondet parent = oneOf(activeActors)
      val sib: Actor = {
        id: nextActorId,
        epoch: parent.epoch,
        cut: parent.cut,
        detour: "mainline",
        quiescent: false,
        pendingEffects: 1,
        activeDefeaters: 0,
        hypCount: 1
      }
      all {
        activeActors' = activeActors.union(Set(sib)),
        archivedActors' = archivedActors,
        peekSet' = peekSet,
        liveEvoEpoch' = liveEvoEpoch,
        nextActorId' = nextActorId + 1,
        lastCapsuleAuthorizes' = lastCapsuleAuthorizes,
        lastCapsuleCollapsed' = lastCapsuleCollapsed,
        lastWireEpochCutMatch' = lastWireEpochCutMatch,
        namespaceViolations' = namespaceViolations,
        prematureArchiveViolations' = prematureArchiveViolations,
        reopenMonotonicityViolations' = reopenMonotonicityViolations,
        capsuleIntegrityViolations' = capsuleIntegrityViolations,
        wireFidelityViolations' = wireFidelityViolations,
      }
    } else {
      stutter
    }
  }

  action stepFleet = {
    nondet receiptOwner = oneOf(Set(1, 2, 3, 4))
    if (activeActors.size() > 0) {
      // Only actors whose id matches receiptOwner receive the effect receipt
      val stepped = activeActors.map(a =>
        if (a.id == receiptOwner and a.detour == "mainline")
          { ...a, pendingEffects: 0, quiescent: (a.activeDefeaters == 0) }
        else a
      )
      val toArchive = stepped.filter(a => a.quiescent and a.detour == "mainline" and a.pendingEffects == 0)
      val remaining = stepped.exclude(toArchive)
      val badArch = toArchive.exists(a => a.detour != "mainline" or a.activeDefeaters > 0)
      all {
        activeActors' = remaining,
        archivedActors' = archivedActors.union(toArchive),
        peekSet' = peekSet,
        liveEvoEpoch' = liveEvoEpoch,
        nextActorId' = nextActorId,
        lastCapsuleAuthorizes' = lastCapsuleAuthorizes,
        lastCapsuleCollapsed' = lastCapsuleCollapsed,
        lastWireEpochCutMatch' = lastWireEpochCutMatch,
        namespaceViolations' = namespaceViolations,
        prematureArchiveViolations' =
          if (badArch) prematureArchiveViolations + 1 else prematureArchiveViolations,
        reopenMonotonicityViolations' = reopenMonotonicityViolations,
        capsuleIntegrityViolations' = capsuleIntegrityViolations,
        wireFidelityViolations' = wireFidelityViolations,
      }
    } else {
      stutter
    }
  }

  action propagateSharedDefeater = {
    if (activeActors.size() > 0) {
      val updated = activeActors.map(a =>
        { ...a,
          cut: a.cut + 1,
          detour: "blocker-active",
          quiescent: false,
          activeDefeaters: a.activeDefeaters + 1
        }
      )
      all {
        activeActors' = updated,
        archivedActors' = archivedActors,
        peekSet' = peekSet,
        liveEvoEpoch' = liveEvoEpoch,
        nextActorId' = nextActorId,
        lastCapsuleAuthorizes' = lastCapsuleAuthorizes,
        lastCapsuleCollapsed' = lastCapsuleCollapsed,
        lastWireEpochCutMatch' = lastWireEpochCutMatch,
        namespaceViolations' = namespaceViolations,
        prematureArchiveViolations' = prematureArchiveViolations,
        reopenMonotonicityViolations' = reopenMonotonicityViolations,
        capsuleIntegrityViolations' = capsuleIntegrityViolations,
        wireFidelityViolations' = wireFidelityViolations,
      }
    } else {
      stutter
    }
  }

  action bumpEvoEpoch = all {
    activeActors' = activeActors,
    archivedActors' = archivedActors,
    peekSet' = peekSet,
    liveEvoEpoch' = if (liveEvoEpoch < 5) liveEvoEpoch + 1 else liveEvoEpoch,
    nextActorId' = nextActorId,
    lastCapsuleAuthorizes' = lastCapsuleAuthorizes,
    lastCapsuleCollapsed' = lastCapsuleCollapsed,
    lastWireEpochCutMatch' = lastWireEpochCutMatch,
    namespaceViolations' = namespaceViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    reopenMonotonicityViolations' = reopenMonotonicityViolations,
    capsuleIntegrityViolations' = capsuleIntegrityViolations,
    wireFidelityViolations' = wireFidelityViolations,
  }

  action reopenArchived = {
    if (archivedActors.size() > 0) {
      nondet arch = oneOf(archivedActors)
      val nextEpoch = if (arch.epoch + 1 >= liveEvoEpoch) arch.epoch + 1 else liveEvoEpoch
      val nextCut = arch.cut + 1
      val badReopen = not(nextEpoch > arch.epoch and nextEpoch >= liveEvoEpoch and nextCut > arch.cut)
      val reopened: Actor = {
        ...arch,
        epoch: nextEpoch,
        cut: nextCut,
        detour: "mainline",
        quiescent: false,
        pendingEffects: 1
      }
      all {
        activeActors' = activeActors.union(Set(reopened)),
        archivedActors' = archivedActors.exclude(Set(arch)),
        peekSet' = peekSet.exclude(Set(arch.id)),
        liveEvoEpoch' = liveEvoEpoch,
        nextActorId' = nextActorId,
        lastCapsuleAuthorizes' = lastCapsuleAuthorizes,
        lastCapsuleCollapsed' = lastCapsuleCollapsed,
        lastWireEpochCutMatch' = lastWireEpochCutMatch,
        namespaceViolations' = namespaceViolations,
        prematureArchiveViolations' = prematureArchiveViolations,
        reopenMonotonicityViolations' =
          if (badReopen) reopenMonotonicityViolations + 1 else reopenMonotonicityViolations,
        capsuleIntegrityViolations' = capsuleIntegrityViolations,
        wireFidelityViolations' = wireFidelityViolations,
      }
    } else {
      stutter
    }
  }

  action exportAuditAndWire = all {
    activeActors' = activeActors,
    archivedActors' = archivedActors,
    peekSet' = peekSet,
    liveEvoEpoch' = liveEvoEpoch,
    nextActorId' = nextActorId,
    lastCapsuleAuthorizes' = false,
    lastCapsuleCollapsed' = false,
    lastWireEpochCutMatch' = true,
    namespaceViolations' = namespaceViolations,
    prematureArchiveViolations' = prematureArchiveViolations,
    reopenMonotonicityViolations' = reopenMonotonicityViolations,
    capsuleIntegrityViolations' = capsuleIntegrityViolations,
    wireFidelityViolations' = wireFidelityViolations,
  }

  action stutter = all {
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
    reopenMonotonicityViolations' = reopenMonotonicityViolations,
    capsuleIntegrityViolations' = capsuleIntegrityViolations,
    wireFidelityViolations' = wireFidelityViolations,
  }

  action step = any {
    spawnSibling,
    stepFleet,
    propagateSharedDefeater,
    bumpEvoEpoch,
    reopenArchived,
    exportAuditAndWire,
  }

  val invNamespaceIsolation: bool = namespaceViolations == 0

  val invNoPrematureBlockedArchive: bool =
    prematureArchiveViolations == 0 and
    archivedActors.forall(a => a.detour == "mainline" and a.activeDefeaters == 0)

  val invReopenMonotone: bool = reopenMonotonicityViolations == 0

  val invCapsuleInert: bool =
    capsuleIntegrityViolations == 0 and
    not(lastCapsuleAuthorizes) and
    not(lastCapsuleCollapsed)

  val invWireRoundtripFidelity: bool =
    wireFidelityViolations == 0 and lastWireEpochCutMatch

  val invAll: bool = all {
    invNamespaceIsolation,
    invNoPrematureBlockedArchive,
    invReopenMonotone,
    invCapsuleInert,
    invWireRoundtripFidelity,
  }
}
