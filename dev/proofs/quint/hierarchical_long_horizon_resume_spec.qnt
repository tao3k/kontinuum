// -*- mode: quint -*-
// Ceiling XXII: Hierarchical Multi-Scale Milestone Folding & Crash-Resumable
// Infinite-Horizon Memory (Alternating A/B Bank Atomic Checkpoints).
//
// Proves across arbitrary append, radix fold, mid-write power loss, and atomic
// resume traces:
//   1. activeSlots <= MAX_SLOTS (strictly constant O(1) RAM ceiling)
//   2. durableMilestones == activeSlots + foldedMilestones (exact conservation)
//   3. lostMilestones == 0 and corruptRecoveries == 0 across crashes
//   4. committedEpoch and durableMilestones are monotonically non-decreasing

module hierarchical_long_horizon_resume_spec {
  pure val MAX_SLOTS: int = 8
  pure val SLOT_BYTES: int = 256

  var activeSlots: int
  var foldedMilestones: int
  var durableMilestones: int
  var committedEpoch: int
  var activeBank: int
  var bankAMilestones: int
  var bankBMilestones: int
  var bankAEpoch: int
  var bankBEpoch: int
  var lostMilestones: int
  var corruptRecoveries: int
  var crashCount: int
  var compactionCount: int

  action init = all {
    activeSlots' = 0,
    foldedMilestones' = 0,
    durableMilestones' = 0,
    committedEpoch' = 1,
    activeBank' = 0,
    bankAMilestones' = 0,
    bankBMilestones' = 0,
    bankAEpoch' = 1,
    bankBEpoch' = 0,
    lostMilestones' = 0,
    corruptRecoveries' = 0,
    crashCount' = 0,
    compactionCount' = 0,
  }

  action appendAndCommit(verified: bool): bool = all {
    if (verified) {
      val nextActive = if (activeSlots < MAX_SLOTS) activeSlots + 1 else 1
      val nextFolded = if (activeSlots < MAX_SLOTS) foldedMilestones else foldedMilestones + activeSlots
      val nextDurable = durableMilestones + 1
      val nextEpoch = committedEpoch + 1
      val didCompact = activeSlots >= MAX_SLOTS
      all {
        activeSlots' = nextActive,
        foldedMilestones' = nextFolded,
        durableMilestones' = nextDurable,
        committedEpoch' = nextEpoch,
        activeBank' = if (activeBank == 0) 1 else 0,
        bankAMilestones' = if (activeBank == 0) bankAMilestones else nextDurable,
        bankBMilestones' = if (activeBank == 0) nextDurable else bankBMilestones,
        bankAEpoch' = if (activeBank == 0) bankAEpoch else nextEpoch,
        bankBEpoch' = if (activeBank == 0) nextEpoch else bankBEpoch,
        lostMilestones' = lostMilestones,
        corruptRecoveries' = corruptRecoveries,
        crashCount' = crashCount,
        compactionCount' = if (didCompact) compactionCount + 1 else compactionCount,
      }
    } else {
      all {
        activeSlots' = activeSlots,
        foldedMilestones' = foldedMilestones,
        durableMilestones' = durableMilestones,
        committedEpoch' = committedEpoch,
        activeBank' = activeBank,
        bankAMilestones' = bankAMilestones,
        bankBMilestones' = bankBMilestones,
        bankAEpoch' = bankAEpoch,
        bankBEpoch' = bankBEpoch,
        lostMilestones' = lostMilestones,
        corruptRecoveries' = corruptRecoveries,
        crashCount' = crashCount,
        compactionCount' = compactionCount,
      }
    }
  }

  action hierarchicalFold(radix: int): bool = all {
    if (radix >= 1 and radix <= activeSlots) {
      val nextActive = activeSlots - radix
      val nextFolded = foldedMilestones + radix
      val nextEpoch = committedEpoch + 1
      all {
        activeSlots' = nextActive,
        foldedMilestones' = nextFolded,
        durableMilestones' = durableMilestones,
        committedEpoch' = nextEpoch,
        activeBank' = if (activeBank == 0) 1 else 0,
        bankAMilestones' = if (activeBank == 0) bankAMilestones else durableMilestones,
        bankBMilestones' = if (activeBank == 0) durableMilestones else bankBMilestones,
        bankAEpoch' = if (activeBank == 0) bankAEpoch else nextEpoch,
        bankBEpoch' = if (activeBank == 0) nextEpoch else bankBEpoch,
        lostMilestones' = lostMilestones,
        corruptRecoveries' = corruptRecoveries,
        crashCount' = crashCount,
        compactionCount' = compactionCount + 1,
      }
    } else {
      all {
        activeSlots' = activeSlots,
        foldedMilestones' = foldedMilestones,
        durableMilestones' = durableMilestones,
        committedEpoch' = committedEpoch,
        activeBank' = activeBank,
        bankAMilestones' = bankAMilestones,
        bankBMilestones' = bankBMilestones,
        bankAEpoch' = bankAEpoch,
        bankBEpoch' = bankBEpoch,
        lostMilestones' = lostMilestones,
        corruptRecoveries' = corruptRecoveries,
        crashCount' = crashCount,
        compactionCount' = compactionCount,
      }
    }
  }

  // Power loss while writing standby bank: activeBank stays completely intact.
  action crashMidWrite(corruptDelta: int): bool = all {
    activeSlots' = activeSlots,
    foldedMilestones' = foldedMilestones,
    durableMilestones' = durableMilestones,
    committedEpoch' = committedEpoch,
    activeBank' = activeBank,
    bankAMilestones' = if (activeBank == 0) bankAMilestones else durableMilestones + corruptDelta,
    bankBMilestones' = if (activeBank == 0) durableMilestones + corruptDelta else bankBMilestones,
    bankAEpoch' = if (activeBank == 0) bankAEpoch else 0,
    bankBEpoch' = if (activeBank == 0) 0 else bankBEpoch,
    lostMilestones' = lostMilestones,
    corruptRecoveries' = corruptRecoveries,
    crashCount' = crashCount + 1,
    compactionCount' = compactionCount,
  }

  action atomicResume: bool = all {
    val recM = if (activeBank == 0) bankAMilestones else bankBMilestones
    val recE = if (activeBank == 0) bankAEpoch else bankBEpoch
    all {
      activeSlots' = activeSlots,
      foldedMilestones' = foldedMilestones,
      durableMilestones' = recM,
      committedEpoch' = recE,
      activeBank' = activeBank,
      bankAMilestones' = bankAMilestones,
      bankBMilestones' = bankBMilestones,
      bankAEpoch' = bankAEpoch,
      bankBEpoch' = bankBEpoch,
      lostMilestones' = if (recM < durableMilestones) lostMilestones + (durableMilestones - recM) else lostMilestones,
      corruptRecoveries' = if (recE != committedEpoch) corruptRecoveries + 1 else corruptRecoveries,
      crashCount' = crashCount,
      compactionCount' = compactionCount,
    }
  }

  action step = any {
    nondet v = oneOf(Set(true, false))
    appendAndCommit(v),
    nondet r = oneOf(Set(1, 2, 4))
    hierarchicalFold(r),
    nondet d = oneOf(Set(1, 7, 99))
    crashMidWrite(d),
    atomicResume,
  }

  val invConstantRamCeiling: bool =
    activeSlots >= 0 and activeSlots <= MAX_SLOTS and
    activeSlots * SLOT_BYTES <= MAX_SLOTS * SLOT_BYTES

  val invConservation: bool =
    durableMilestones == activeSlots + foldedMilestones

  val invActiveBankIntegrity: bool =
    (activeBank == 0 or activeBank == 1) and
    (activeBank == 0 implies (bankAMilestones == durableMilestones and bankAEpoch == committedEpoch)) and
    (activeBank == 1 implies (bankBMilestones == durableMilestones and bankBEpoch == committedEpoch))

  val invZeroCrashLoss: bool =
    lostMilestones == 0 and corruptRecoveries == 0 and committedEpoch >= 1

  val safetyInv: bool = all {
    invConstantRamCeiling,
    invConservation,
    invActiveBankIntegrity,
    invZeroCrashLoss,
  }

  run autoCompactionKeepsConstantSlotsTest =
    init
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .expect(activeSlots == MAX_SLOTS and compactionCount == 0)
      .then(appendAndCommit(true))
      .expect(activeSlots == 1 and foldedMilestones == 8 and durableMilestones == 9 and compactionCount == 1 and safetyInv)

  run midWriteCrashThenResumeZeroLossTest =
    init
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(crashMidWrite(777))
      .then(atomicResume)
      .expect(durableMilestones == 3 and committedEpoch == 4 and lostMilestones == 0 and corruptRecoveries == 0 and safetyInv)

  run unverifiedAppendIsNoOpTest =
    init
      .then(appendAndCommit(true))
      .then(appendAndCommit(false))
      .expect(durableMilestones == 1 and committedEpoch == 2 and safetyInv)

  run explicitRadixFoldPreservesConservationTest =
    init
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(hierarchicalFold(4))
      .expect(activeSlots == 0 and foldedMilestones == 4 and durableMilestones == 4 and safetyInv)

  run alternatingBanksSurviveRepeatedCrashStormTest =
    init
      .then(appendAndCommit(true))
      .then(crashMidWrite(13))
      .then(atomicResume)
      .then(appendAndCommit(true))
      .then(crashMidWrite(42))
      .then(atomicResume)
      .then(appendAndCommit(true))
      .then(crashMidWrite(99))
      .then(atomicResume)
      .expect(durableMilestones == 3 and crashCount == 3 and lostMilestones == 0 and safetyInv)

  run multiEpochCompactionAndCrashResilienceTest =
    init
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(appendAndCommit(true))
      .then(hierarchicalFold(2))
      .then(crashMidWrite(55))
      .then(atomicResume)
      .then(appendAndCommit(true))
      .expect(activeSlots == 3 and foldedMilestones == 2 and durableMilestones == 5 and safetyInv)
}
