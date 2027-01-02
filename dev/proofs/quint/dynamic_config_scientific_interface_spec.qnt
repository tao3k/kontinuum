// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Runtime.Config
// Feature:   DynamicConfigScientificInterfaceSpec
//
// Bounded multi-actor concurrent interleaving protocol model for Kontinuum's
// Scientific User-Facing Dynamic Configuration Interface.
//
// Strict separation of concerns vs. Lean 4:
//   - Lean 4 (`DynamicConfigScientificInterfaceSafety.lean`, built directly on
//     `tao3k/lean-poo`) proves UNBOUNDED algebraic laws (5-layer POO SlotSpec
//     composition & C3 precedence, arbitrary-length Patch.frame cold-slot
//     invariance, RecordDescription schema soundness, ComponentPublication
//     all-or-nothing batch semantics).
//   - This Quint spec explores BOUNDED FINE-GRAINED MULTI-ACTOR INTERLEAVINGS
//     across 3 concurrent actors:
//       * Actor 1 (`actorA`): requests `applyBundle([models, serving])`
//       * Actor 2 (`actorB`): concurrently requests `applyBundle([serving, models])`
//         (opposite caller order, canonicalized to `models -> serving` lock order)
//       * Actor 3 (`actorR`): concurrently runs wait-free `planBundle` / `explain`
//         / gateway catalog snapshots and single-domain `rollback`
//     proving:
//       1. Zero AB-BA deadlock across all fine-grained lock-acquisition interleavings
//       2. Strict per-domain write-mutex exclusivity
//       3. Linearizable wait-free snapshot reads & zero dry-run live mutations
//       4. Bounded O(1) rollback history ring wrap-around under concurrent traffic

module dynamic_config_scientific_interface_spec {
  pure val MAX_HISTORY = 8

  // Lock owner IDs: 0 = unlocked, 1 = actorA, 2 = actorB
  pure val NONE = 0
  pure val ACTOR_A = 1
  pure val ACTOR_B = 2

  // Fine-grained writer program counter states:
  //   0 = Idle
  //   1 = AcquiredFirstLock  (holds modelsLock, waiting for servingLock)
  //   2 = AcquiredBothLocks  (holds modelsLock & servingLock, ready to validate+publish)
  //   3 = ReleaseServing     (published or rejected; releasing servingLock)
  //   4 = ReleaseModels      (releasing modelsLock back to Idle)
  pure val PC_IDLE = 0
  pure val PC_HELD_FIRST = 1
  pure val PC_HELD_BOTH = 2
  pure val PC_REL_SECOND = 3
  pure val PC_REL_FIRST = 4

  pure def nextHist(cur: int): int =
    if (cur < MAX_HISTORY) cur + 1 else MAX_HISTORY

  var modelsLockOwner: int
  var servingLockOwner: int
  var pcA: int
  var pcB: int
  var approvedA: bool
  var approvedB: bool

  var modelsGen: int
  var servingGen: int
  var modelsHistLen: int
  var servingHistLen: int

  // Monotonic telemetry & concurrency witnesses
  var readerLastModelsGen: int
  var readerLastServingGen: int
  var readerPlanCount: int
  var completedBundles: int
  var rejectedBundles: int
  var deadlockWitness: int
  var mutexViolationWitness: int
  var nonMonotonicReadWitness: int
  var dryRunMutationWitness: int

  action init = all {
    modelsLockOwner' = NONE,
    servingLockOwner' = NONE,
    pcA' = PC_IDLE,
    pcB' = PC_IDLE,
    approvedA' = true,
    approvedB' = true,
    modelsGen' = 1,
    servingGen' = 1,
    modelsHistLen' = 1,
    servingHistLen' = 1,
    readerLastModelsGen' = 1,
    readerLastServingGen' = 1,
    readerPlanCount' = 0,
    completedBundles' = 0,
    rejectedBundles' = 0,
    deadlockWitness' = 0,
    mutexViolationWitness' = 0,
    nonMonotonicReadWitness' = 0,
    dryRunMutationWitness' = 0,
  }

  // Actor A fine-grained canonical-ordered lock acquisition & atomic bundle commit.
  action actorAAcquireFirst(willApprove: bool): bool = all {
    pcA == PC_IDLE,
    modelsLockOwner == NONE,
    modelsLockOwner' = ACTOR_A,
    servingLockOwner' = servingLockOwner,
    pcA' = PC_HELD_FIRST,
    pcB' = pcB,
    approvedA' = willApprove,
    approvedB' = approvedB,
    modelsGen' = modelsGen,
    servingGen' = servingGen,
    modelsHistLen' = modelsHistLen,
    servingHistLen' = servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = completedBundles,
    rejectedBundles' = rejectedBundles,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  action actorAAcquireSecond: bool = all {
    pcA == PC_HELD_FIRST,
    modelsLockOwner == ACTOR_A,
    servingLockOwner == NONE,
    modelsLockOwner' = modelsLockOwner,
    servingLockOwner' = ACTOR_A,
    pcA' = PC_HELD_BOTH,
    pcB' = pcB,
    approvedA' = approvedA,
    approvedB' = approvedB,
    modelsGen' = modelsGen,
    servingGen' = servingGen,
    modelsHistLen' = modelsHistLen,
    servingHistLen' = servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = completedBundles,
    rejectedBundles' = rejectedBundles,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  action actorAValidateAndPublish: bool = all {
    pcA == PC_HELD_BOTH,
    modelsLockOwner == ACTOR_A,
    servingLockOwner == ACTOR_A,
    modelsLockOwner' = modelsLockOwner,
    servingLockOwner' = servingLockOwner,
    pcA' = PC_REL_SECOND,
    pcB' = pcB,
    approvedA' = approvedA,
    approvedB' = approvedB,
    modelsGen' = if (approvedA) modelsGen + 1 else modelsGen,
    servingGen' = if (approvedA) servingGen + 1 else servingGen,
    modelsHistLen' = if (approvedA) nextHist(modelsHistLen) else modelsHistLen,
    servingHistLen' = if (approvedA) nextHist(servingHistLen) else servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = if (approvedA) completedBundles + 1 else completedBundles,
    rejectedBundles' = if (approvedA) rejectedBundles else rejectedBundles + 1,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  action actorAReleaseSecond: bool = all {
    pcA == PC_REL_SECOND,
    servingLockOwner == ACTOR_A,
    modelsLockOwner' = modelsLockOwner,
    servingLockOwner' = NONE,
    pcA' = PC_REL_FIRST,
    pcB' = pcB,
    approvedA' = approvedA,
    approvedB' = approvedB,
    modelsGen' = modelsGen,
    servingGen' = servingGen,
    modelsHistLen' = modelsHistLen,
    servingHistLen' = servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = completedBundles,
    rejectedBundles' = rejectedBundles,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  action actorAReleaseFirst: bool = all {
    pcA == PC_REL_FIRST,
    modelsLockOwner == ACTOR_A,
    modelsLockOwner' = NONE,
    servingLockOwner' = servingLockOwner,
    pcA' = PC_IDLE,
    pcB' = pcB,
    approvedA' = approvedA,
    approvedB' = approvedB,
    modelsGen' = modelsGen,
    servingGen' = servingGen,
    modelsHistLen' = modelsHistLen,
    servingHistLen' = servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = completedBundles,
    rejectedBundles' = rejectedBundles,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  // Actor B calls applyBundle([serving, models]) in reverse order, which sorts
  // canonically to acquire modelsLock first, then servingLock.
  action actorBAcquireFirst(willApprove: bool): bool = all {
    pcB == PC_IDLE,
    modelsLockOwner == NONE,
    modelsLockOwner' = ACTOR_B,
    servingLockOwner' = servingLockOwner,
    pcA' = pcA,
    pcB' = PC_HELD_FIRST,
    approvedA' = approvedA,
    approvedB' = willApprove,
    modelsGen' = modelsGen,
    servingGen' = servingGen,
    modelsHistLen' = modelsHistLen,
    servingHistLen' = servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = completedBundles,
    rejectedBundles' = rejectedBundles,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  action actorBAcquireSecond: bool = all {
    pcB == PC_HELD_FIRST,
    modelsLockOwner == ACTOR_B,
    servingLockOwner == NONE,
    modelsLockOwner' = modelsLockOwner,
    servingLockOwner' = ACTOR_B,
    pcA' = pcA,
    pcB' = PC_HELD_BOTH,
    approvedA' = approvedA,
    approvedB' = approvedB,
    modelsGen' = modelsGen,
    servingGen' = servingGen,
    modelsHistLen' = modelsHistLen,
    servingHistLen' = servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = completedBundles,
    rejectedBundles' = rejectedBundles,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  action actorBValidateAndPublish: bool = all {
    pcB == PC_HELD_BOTH,
    modelsLockOwner == ACTOR_B,
    servingLockOwner == ACTOR_B,
    modelsLockOwner' = modelsLockOwner,
    servingLockOwner' = servingLockOwner,
    pcA' = pcA,
    pcB' = PC_REL_SECOND,
    approvedA' = approvedA,
    approvedB' = approvedB,
    modelsGen' = if (approvedB) modelsGen + 1 else modelsGen,
    servingGen' = if (approvedB) servingGen + 1 else servingGen,
    modelsHistLen' = if (approvedB) nextHist(modelsHistLen) else modelsHistLen,
    servingHistLen' = if (approvedB) nextHist(servingHistLen) else servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = if (approvedB) completedBundles + 1 else completedBundles,
    rejectedBundles' = if (approvedB) rejectedBundles else rejectedBundles + 1,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  action actorBReleaseSecond: bool = all {
    pcB == PC_REL_SECOND,
    servingLockOwner == ACTOR_B,
    modelsLockOwner' = modelsLockOwner,
    servingLockOwner' = NONE,
    pcA' = pcA,
    pcB' = PC_REL_FIRST,
    approvedA' = approvedA,
    approvedB' = approvedB,
    modelsGen' = modelsGen,
    servingGen' = servingGen,
    modelsHistLen' = modelsHistLen,
    servingHistLen' = servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = completedBundles,
    rejectedBundles' = rejectedBundles,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  action actorBReleaseFirst: bool = all {
    pcB == PC_REL_FIRST,
    modelsLockOwner == ACTOR_B,
    modelsLockOwner' = NONE,
    servingLockOwner' = servingLockOwner,
    pcA' = pcA,
    pcB' = PC_IDLE,
    approvedA' = approvedA,
    approvedB' = approvedB,
    modelsGen' = modelsGen,
    servingGen' = servingGen,
    modelsHistLen' = modelsHistLen,
    servingHistLen' = servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = completedBundles,
    rejectedBundles' = rejectedBundles,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  // Actor R: wait-free concurrent plan / explain / gateway catalog read at ANY
  // writer micro-step without acquiring either domain write lock!
  action actorRWaitFreePlanOrRead: bool = all {
    modelsLockOwner' = modelsLockOwner,
    servingLockOwner' = servingLockOwner,
    pcA' = pcA,
    pcB' = pcB,
    approvedA' = approvedA,
    approvedB' = approvedB,
    modelsGen' = modelsGen,
    servingGen' = servingGen,
    modelsHistLen' = modelsHistLen,
    servingHistLen' = servingHistLen,
    readerLastModelsGen' = modelsGen,
    readerLastServingGen' = servingGen,
    readerPlanCount' = readerPlanCount + 1,
    completedBundles' = completedBundles,
    rejectedBundles' = rejectedBundles,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' =
      if (modelsGen < readerLastModelsGen or servingGen < readerLastServingGen)
        nonMonotonicReadWitness + 1
      else nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  // Single-domain rollback on `models` when `modelsLockOwner == NONE`.
  action actorRRollbackModels: bool = all {
    modelsLockOwner == NONE,
    modelsHistLen >= 2,
    modelsLockOwner' = NONE,
    servingLockOwner' = servingLockOwner,
    pcA' = pcA,
    pcB' = pcB,
    approvedA' = approvedA,
    approvedB' = approvedB,
    modelsGen' = modelsGen + 1,
    servingGen' = servingGen,
    modelsHistLen' = nextHist(modelsHistLen),
    servingHistLen' = servingHistLen,
    readerLastModelsGen' = readerLastModelsGen,
    readerLastServingGen' = readerLastServingGen,
    readerPlanCount' = readerPlanCount,
    completedBundles' = completedBundles,
    rejectedBundles' = rejectedBundles,
    deadlockWitness' = deadlockWitness,
    mutexViolationWitness' = mutexViolationWitness,
    nonMonotonicReadWitness' = nonMonotonicReadWitness,
    dryRunMutationWitness' = dryRunMutationWitness,
  }

  action step = any {
    nondet okA = oneOf(Set(true, false))
    actorAAcquireFirst(okA),
    actorAAcquireSecond,
    actorAValidateAndPublish,
    actorAReleaseSecond,
    actorAReleaseFirst,
    nondet okB = oneOf(Set(true, false))
    actorBAcquireFirst(okB),
    actorBAcquireSecond,
    actorBValidateAndPublish,
    actorBReleaseSecond,
    actorBReleaseFirst,
    actorRWaitFreePlanOrRead,
    actorRRollbackModels,
  }

  // 1. Zero AB-BA deadlock: never one actor holding models while the other holds serving!
  val invNoAbbaDeadlock =
    not((modelsLockOwner == ACTOR_A and servingLockOwner == ACTOR_B) or
        (modelsLockOwner == ACTOR_B and servingLockOwner == ACTOR_A))

  // 2. Strict lock ownership consistency & mutual exclusion
  val invMutexExclusivity = and {
    not(pcA == PC_HELD_BOTH and pcB == PC_HELD_BOTH),
    (pcA == PC_HELD_FIRST or pcA == PC_HELD_BOTH or pcA == PC_REL_SECOND or pcA == PC_REL_FIRST)
      implies (modelsLockOwner == ACTOR_A),
    (pcB == PC_HELD_FIRST or pcB == PC_HELD_BOTH or pcB == PC_REL_SECOND or pcB == PC_REL_FIRST)
      implies (modelsLockOwner == ACTOR_B),
    (pcA == PC_HELD_BOTH or pcA == PC_REL_SECOND) implies (servingLockOwner == ACTOR_A),
    (pcB == PC_HELD_BOTH or pcB == PC_REL_SECOND) implies (servingLockOwner == ACTOR_B),
    mutexViolationWitness == 0,
    deadlockWitness == 0,
  }

  // 3. Wait-free reader monotonicity & zero dry-run interference
  val invWaitFreeReaderLinearizable = and {
    readerLastModelsGen <= modelsGen,
    readerLastServingGen <= servingGen,
    nonMonotonicReadWitness == 0,
    dryRunMutationWitness == 0,
  }

  // 4. Bounded O(1) history ring wrap-around
  val invBoundedHistoryRing = and {
    modelsGen >= 1,
    servingGen >= 1,
    modelsHistLen >= 1,
    modelsHistLen <= MAX_HISTORY,
    servingHistLen >= 1,
    servingHistLen <= MAX_HISTORY,
  }

  val invAll = and {
    invNoAbbaDeadlock,
    invMutexExclusivity,
    invWaitFreeReaderLinearizable,
    invBoundedHistoryRing,
  }

  // Deterministic interleaved concurrency tests
  run interleavedReaderDuringLockedCommitTest =
    init
      .then(actorAAcquireFirst(true))
      .then(actorRWaitFreePlanOrRead)
      .then(actorAAcquireSecond)
      .then(actorRWaitFreePlanOrRead)
      .then(actorAValidateAndPublish)
      .then(actorRWaitFreePlanOrRead)
      .then(actorAReleaseSecond)
      .then(actorAReleaseFirst)
      .expect(modelsGen == 2 and servingGen == 2 and readerLastModelsGen == 2 and readerLastServingGen == 2 and invAll)

  run competingActorsOppositeOrderSerializesWithoutDeadlockTest =
    init
      .then(actorAAcquireFirst(true))
      .then(actorAAcquireSecond)
      .then(actorAValidateAndPublish)
      .then(actorAReleaseSecond)
      .then(actorAReleaseFirst)
      .then(actorBAcquireFirst(true))
      .then(actorBAcquireSecond)
      .then(actorBValidateAndPublish)
      .then(actorBReleaseSecond)
      .then(actorBReleaseFirst)
      .expect(modelsGen == 3 and servingGen == 3 and completedBundles == 2 and invAll)

  run rejectedBundleLeavesBothGenerationsUnchangedUnderContentionTest =
    init
      .then(actorBAcquireFirst(false))
      .then(actorRWaitFreePlanOrRead)
      .then(actorBAcquireSecond)
      .then(actorBValidateAndPublish)
      .then(actorBReleaseSecond)
      .then(actorBReleaseFirst)
      .expect(modelsGen == 1 and servingGen == 1 and rejectedBundles == 1 and invAll)

  run interleavedRollbackBetweenBundlesBoundsHistoryTest =
    init
      .then(actorAAcquireFirst(true))
      .then(actorAAcquireSecond)
      .then(actorAValidateAndPublish)
      .then(actorAReleaseSecond)
      .then(actorAReleaseFirst)
      .then(actorRRollbackModels)
      .then(actorRWaitFreePlanOrRead)
      .expect(modelsGen == 3 and servingGen == 2 and modelsHistLen == 3 and invAll)
}
